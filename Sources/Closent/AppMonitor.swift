import AppKit
import Foundation
import Observation
import UserNotifications

/// Watches pinned apps and brings them back when they go away.
///
/// Two sources of truth, deliberately overlapping:
///  1. `didTerminateApplicationNotification`, for instant reaction to a quit or crash.
///  2. A periodic sweep, which catches anything missed while Closent was starting up
///     and covers apps that vanished without a notification.
///
/// Both funnel into `evaluate(pin:)`, which only ever asks one question: is this app
/// running right now? That keeps the logic honest regardless of how we got woken up.
@MainActor
@Observable
final class AppMonitor {
    struct Status {
        var isRunning = false
        /// Consecutive relaunches that didn't stick.
        var attempts = 0
        var nextRelaunchAt: Date?
        var gaveUpReason: String?
        var lastLaunchedByUs: Date?
        var lastError: String?
    }

    private(set) var status: [UUID: Status] = [:]

    private let store: ConfigStore
    private var observers: [NSObjectProtocol] = []
    private var sweepTimer: Timer?
    private var pending: [UUID: Task<Void, Never>] = [:]

    /// Relaunch backoff never exceeds this, no matter how many failures pile up.
    private let maxBackoff: TimeInterval = 300
    /// An app that stays up this long is considered healthy; the failure count resets.
    private let stableUptime: TimeInterval = 60

    init(store: ConfigStore) {
        self.store = store
    }

    // MARK: - Lifecycle

    func start() {
        let center = NSWorkspace.shared.notificationCenter

        // A terminating app gives us the fastest possible signal. We don't try to match
        // the NSRunningApplication in the payload, because after termination its bundleURL
        // can already be nil. Instead we re-check every pin, which is cheap and never stale.
        observers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Small grace period: LaunchServices needs a beat to drop the app from
                // runningApplications, and a "quit" is sometimes really a restart.
                try? await Task.sleep(for: .milliseconds(400))
                self?.sweep()
            }
        })

        observers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sweep() }
        })

        // Waking from sleep is a common way to miss termination notifications.
        observers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sweep() }
        })

        let interval = max(5, store.config.sweepInterval)
        sweepTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sweep() }
        }

        sweep()
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        sweepTimer?.invalidate()
        sweepTimer = nil
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
    }

    // MARK: - Core loop

    func sweep() {
        let live = runningIdentity()
        for pin in store.config.pins {
            var state = status[pin.id] ?? Status()
            let running = isRunning(pin, in: live)
            let wasRunning = state.isRunning
            state.isRunning = running

            if running {
                state.nextRelaunchAt = nil
                // Healthy for long enough? Forget the failure history, including a
                // previous give-up, since the user may have fixed whatever was wrong.
                let since = state.lastLaunchedByUs ?? .distantPast
                if Date().timeIntervalSince(since) > stableUptime {
                    state.attempts = 0
                    state.gaveUpReason = nil
                }
                if let task = pending[pin.id] {
                    task.cancel()
                    pending[pin.id] = nil
                }
            }

            status[pin.id] = state

            if !running {
                // Only act on a transition or a steady-state absence; either way
                // `evaluate` re-checks the guards before scheduling anything.
                _ = wasRunning
                evaluate(pin)
            }
        }

        // Drop status for pins that no longer exist.
        let ids = Set(store.config.pins.map(\.id))
        status = status.filter { ids.contains($0.key) }
        pending = pending.filter { ids.contains($0.key) }
    }

    private func evaluate(_ pin: PinnedApp) {
        guard !store.config.globallyPaused else { return }
        guard pin.enabled, !pin.isPaused else { return }
        guard pending[pin.id] == nil else { return }

        var state = status[pin.id] ?? Status()
        guard state.gaveUpReason == nil else { return }

        if pin.maxRetries > 0 && state.attempts >= pin.maxRetries {
            state.gaveUpReason = "Quit \(state.attempts) times right after launching."
            state.nextRelaunchAt = nil
            status[pin.id] = state
            notifyGaveUp(pin, reason: state.gaveUpReason!)
            return
        }

        // Exponential backoff guards against an app that dies instantly on launch.
        // Without it, a broken pin would spin up processes as fast as the CPU allows.
        let delay = min(pin.relaunchDelay * pow(2, Double(state.attempts)), maxBackoff)
        state.nextRelaunchAt = Date().addingTimeInterval(delay)
        status[pin.id] = state

        pending[pin.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.pending[pin.id] = nil
            self?.performLaunch(pin.id, countsAsRetry: true)
        }
    }

    // MARK: - Launching

    /// Launch now, bypassing backoff. Used by the "Launch now" menu item.
    func launchNow(_ id: UUID) {
        pending[id]?.cancel()
        pending[id] = nil
        status[id]?.gaveUpReason = nil
        status[id]?.attempts = 0
        performLaunch(id, countsAsRetry: false)
    }

    private func performLaunch(_ id: UUID, countsAsRetry: Bool) {
        guard let pin = store.pin(id) else { return }
        guard let url = AppCatalog.resolveURL(for: pin) else {
            var state = status[id] ?? Status()
            state.gaveUpReason = "Can't find \(pin.name) on disk any more."
            state.nextRelaunchAt = nil
            status[id] = state
            notifyGaveUp(pin, reason: state.gaveUpReason!)
            return
        }

        var state = status[id] ?? Status()
        state.lastLaunchedByUs = Date()
        state.nextRelaunchAt = nil
        if countsAsRetry { state.attempts += 1 }
        state.lastError = nil
        status[id] = state

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !pin.launchInBackground
        configuration.addsToRecentItems = false

        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                self?.status[id]?.lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Matching

    /// Snapshot of what's running, keyed both ways so matching is a dictionary hit
    /// rather than a linear scan per pin.
    private struct RunningIdentity {
        var bundleIDs: Set<String> = []
        var paths: Set<String> = []
    }

    private func runningIdentity() -> RunningIdentity {
        var identity = RunningIdentity()
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            if let bundleID = app.bundleIdentifier { identity.bundleIDs.insert(bundleID) }
            if let url = app.bundleURL { identity.paths.insert(url.standardizedFileURL.path) }
        }
        return identity
    }

    private func isRunning(_ pin: PinnedApp, in identity: RunningIdentity) -> Bool {
        if let bundleID = pin.bundleIdentifier { return identity.bundleIDs.contains(bundleID) }
        return identity.paths.contains(pin.bundleURL.standardizedFileURL.path)
    }

    // MARK: - Pausing

    func pause(_ id: UUID, for duration: TimeInterval?) {
        store.update(id) { pin in
            pin.pausedUntil = duration.map { Date().addingTimeInterval($0) } ?? .distantFuture
        }
        pending[id]?.cancel()
        pending[id] = nil
        status[id]?.nextRelaunchAt = nil
    }

    func resume(_ id: UUID) {
        store.update(id) { $0.pausedUntil = nil }
        status[id]?.gaveUpReason = nil
        status[id]?.attempts = 0
        sweep()
    }

    func clearGaveUp(_ id: UUID) {
        status[id]?.gaveUpReason = nil
        status[id]?.attempts = 0
        sweep()
    }

    // MARK: - Notifications

    private func notifyGaveUp(_ pin: PinnedApp, reason: String) {
        let content = UNMutableNotificationContent()
        content.title = "Closent stopped watching \(pin.name)"
        content.body = reason
        let request = UNNotificationRequest(
            identifier: "gaveup-\(pin.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

extension AppMonitor {
    /// One-line description of what a pin is doing, for the menu and the list.
    func summary(for pin: PinnedApp) -> String {
        let state = status[pin.id] ?? Status()
        if let reason = state.gaveUpReason { return "Gave up: \(reason)" }
        if store.config.globallyPaused { return "Monitoring paused" }
        if pin.isPaused {
            if pin.pausedUntil == .distantFuture { return "Paused" }
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            return "Paused, resumes \(formatter.localizedString(for: pin.pausedUntil!, relativeTo: Date()))"
        }
        if !pin.enabled { return "Not watched" }
        if state.isRunning { return "Running" }
        if let next = state.nextRelaunchAt {
            let seconds = max(0, Int(next.timeIntervalSinceNow.rounded()))
            return "Relaunching in \(seconds)s"
        }
        if let error = state.lastError { return "Launch failed: \(error)" }
        return "Not running"
    }

    func symbol(for pin: PinnedApp) -> String {
        let state = status[pin.id] ?? Status()
        if state.gaveUpReason != nil { return "exclamationmark.triangle.fill" }
        if !pin.enabled || pin.isPaused || store.config.globallyPaused { return "pause.circle" }
        if state.isRunning { return "checkmark.circle.fill" }
        return "arrow.clockwise.circle"
    }
}
