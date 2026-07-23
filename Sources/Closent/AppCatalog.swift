import AppKit
import Foundation

/// A candidate the user can pin: either currently running, or installed on disk.
struct DiscoveredApp: Identifiable, Hashable {
    var id: String { bundleIdentifier ?? bundlePath }
    var name: String
    var bundleIdentifier: String?
    var bundlePath: String
    var kind: AppKind
    var isRunning: Bool

    func asPin() -> PinnedApp {
        PinnedApp(
            name: name,
            bundleIdentifier: bundleIdentifier,
            bundlePath: bundlePath,
            kind: kind
        )
    }
}

enum AppCatalog {
    /// Directories that browsers use for installed web apps (PWAs).
    ///
    /// Chrome, Edge and Brave each drop a real `.app` bundle here whose executable is
    /// `app_mode_loader`. The shim registers with LaunchServices under its own stable
    /// bundle id (`com.google.Chrome.app.<extension-id>`), so from our side a PWA is
    /// indistinguishable from any other app and needs no window-title matching.
    static var webAppDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let userApps = home.appendingPathComponent("Applications", isDirectory: true)
        return [
            userApps.appendingPathComponent("Chrome Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("Edge Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("Brave Browser Apps.localized", isDirectory: true),
            userApps.appendingPathComponent("Chromium Apps.localized", isDirectory: true),
        ]
    }

    static var applicationDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    // MARK: - Running

    /// Apps the user could plausibly want to pin: ones with a Dock presence.
    /// Background agents and our own process are excluded.
    @MainActor
    static func running() -> [DiscoveredApp] {
        let ownBundleID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app -> DiscoveredApp? in
            guard app.activationPolicy == .regular,
                  !app.isTerminated,
                  let url = app.bundleURL,
                  app.bundleIdentifier != ownBundleID
            else { return nil }
            return DiscoveredApp(
                name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: url.standardizedFileURL.path,
                kind: kind(forBundleAt: url),
                isRunning: true
            )
        }
        .uniqued()
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Installed

    /// Scans the standard application folders plus the browser web-app folders.
    /// Runs off the main actor because it touches the filesystem.
    static func installed() -> [DiscoveredApp] {
        var results: [DiscoveredApp] = []
        for directory in applicationDirectories + webAppDirectories {
            results.append(contentsOf: scan(directory))
        }
        return results
            .uniqued()
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func scan(_ directory: URL) -> [DiscoveredApp] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        return entries.compactMap { url -> DiscoveredApp? in
            guard url.pathExtension == "app",
                  let bundle = Bundle(url: url)
            else { return nil }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            return DiscoveredApp(
                name: name,
                bundleIdentifier: bundle.bundleIdentifier,
                bundlePath: url.standardizedFileURL.path,
                kind: kind(forBundleAt: url),
                isRunning: false
            )
        }
    }

    private static func kind(forBundleAt url: URL) -> AppKind {
        let parent = url.deletingLastPathComponent().lastPathComponent
        if parent.hasSuffix("Apps.localized") || parent.hasSuffix("Apps") { return .webApp }
        // Safari's "Add to Dock" web apps live loose in ~/Applications.
        if let bundle = Bundle(url: url), bundle.bundleIdentifier?.contains(".WebApp.") == true {
            return .webApp
        }
        return .app
    }

    // MARK: - Resolution

    /// Finds the current on-disk location of a pinned app.
    ///
    /// LaunchServices is asked first because browsers regenerate PWA bundles on update
    /// and the path can shift while the bundle id stays put. Falls back to the recorded
    /// path, then to a rescan of the web-app folders.
    static func resolveURL(for pin: PinnedApp) -> URL? {
        if let bundleID = pin.bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        if !pin.bundlePath.isEmpty, FileManager.default.fileExists(atPath: pin.bundlePath) {
            return pin.bundleURL
        }
        if let bundleID = pin.bundleIdentifier {
            for directory in webAppDirectories {
                if let match = scan(directory).first(where: { $0.bundleIdentifier == bundleID }) {
                    return URL(fileURLWithPath: match.bundlePath)
                }
            }
        }
        return nil
    }

    @MainActor
    static func icon(for pin: PinnedApp) -> NSImage? {
        guard let url = resolveURL(for: pin) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

private extension Array where Element == DiscoveredApp {
    func uniqued() -> [DiscoveredApp] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}
