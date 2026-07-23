import AppKit
import SwiftUI

@main
struct ClosentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: AppState.shared)
        } label: {
            Image(systemName: AppState.shared.menuBarSymbol)
        }
        .menuBarExtraStyle(.menu)

        Window("Closent", id: "pins") {
            PinsWindow(state: AppState.shared)
        }
        .defaultSize(width: 760, height: 480)
        .commandsRemoved()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.store.flush()
        AppState.shared.monitor.stop()
    }
}

struct MenuContent: View {
    @Bindable var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle("Watch pinned apps", isOn: Binding(
            get: { !state.store.config.globallyPaused },
            set: { _ in state.togglePaused() }
        ))

        Divider()

        if state.store.config.pins.isEmpty {
            Text("No pinned apps yet")
        }

        ForEach(state.store.config.pins) { pin in
            Menu {
                Button("Launch Now") { state.monitor.launchNow(pin.id) }
                Toggle("Watch This App", isOn: Binding(
                    get: { pin.enabled },
                    set: { value in
                        state.store.update(pin.id) { $0.enabled = value }
                        state.monitor.sweep()
                    }
                ))

                Divider()

                if pin.isPaused {
                    Button("Resume") { state.monitor.resume(pin.id) }
                } else {
                    Button("Pause for 15 Minutes") { state.monitor.pause(pin.id, for: 15 * 60) }
                    Button("Pause for 1 Hour") { state.monitor.pause(pin.id, for: 60 * 60) }
                    Button("Pause Until Resumed") { state.monitor.pause(pin.id, for: nil) }
                }

                if state.monitor.status[pin.id]?.gaveUpReason != nil {
                    Button("Try Again") { state.monitor.clearGaveUp(pin.id) }
                }

                Divider()

                Button("Show in Finder") {
                    if let url = AppCatalog.resolveURL(for: pin) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                Button("Unpin") { state.store.remove(pin.id) }
            } label: {
                Label(
                    "\(pin.name): \(state.monitor.summary(for: pin))",
                    systemImage: state.monitor.symbol(for: pin)
                )
            }
        }

        Divider()

        Button("Manage Pins…") {
            openWindow(id: "pins")
            NSApp.activate()
        }
        .keyboardShortcut(",")

        Toggle("Launch at Login", isOn: Binding(
            get: { state.launchAtLogin },
            set: { state.setLaunchAtLogin($0) }
        ))

        Divider()

        Button("Quit Closent") {
            state.store.flush()
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
