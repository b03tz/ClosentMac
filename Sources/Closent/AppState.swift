import AppKit
import Foundation
import Observation
import UserNotifications

/// Everything the UI reads from, in one place.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    let store: ConfigStore
    let monitor: AppMonitor
    var launchAtLogin: Bool
    var loginItemError: String?

    private init() {
        let store = ConfigStore()
        self.store = store
        self.monitor = AppMonitor(store: store)
        self.launchAtLogin = LoginItem.isEnabled
    }

    func start() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        monitor.start()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = LoginItem.setEnabled(enabled)
        launchAtLogin = LoginItem.isEnabled
    }

    var menuBarSymbol: String {
        if store.config.globallyPaused { return "pin.slash" }
        let troubled = store.config.pins.contains { monitor.status[$0.id]?.gaveUpReason != nil }
        return troubled ? "pin.badge.xmark" : "pin.fill"
    }

    func togglePaused() {
        store.config.globallyPaused.toggle()
        monitor.sweep()
    }
}
