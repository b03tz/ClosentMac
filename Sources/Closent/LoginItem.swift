import Foundation
import ServiceManagement

/// "Launch at login", with a fallback for unsigned builds.
///
/// `SMAppService` is the modern path: it needs no admin rights and shows up in
/// System Settings › General › Login Items. It does, however, require the app bundle
/// to be code signed, which a locally built `.app` may not be. When registration
/// fails we drop back to a plain LaunchAgent plist, which launchd honours regardless.
enum LoginItem {
    private static let label = "com.b03tz.closent"

    private static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled { return true }
        return FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    /// Returns nil on success, or a message explaining what went wrong.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> String? {
        if enabled {
            do {
                try SMAppService.mainApp.register()
                try? FileManager.default.removeItem(at: launchAgentURL)
                return nil
            } catch {
                return writeLaunchAgent()
            }
        } else {
            try? SMAppService.mainApp.unregister()
            try? FileManager.default.removeItem(at: launchAgentURL)
            return nil
        }
    }

    private static func writeLaunchAgent() -> String? {
        // Bundle.main.bundlePath is the .app when bundled, the binary when run bare.
        let bundlePath = Bundle.main.bundlePath
        let program: String = bundlePath.hasSuffix(".app")
            ? Bundle.main.executableURL?.path ?? bundlePath
            : bundlePath

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]

        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        ) else { return "Couldn't build the launch agent." }

        let directory = launchAgentURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: launchAgentURL, options: .atomic)
        } catch {
            return "Couldn't write \(launchAgentURL.path): \(error.localizedDescription)"
        }
        // Registering with launchd now means it also works this session, but a failure
        // here is harmless, since the plist is picked up at the next login either way.
        bootstrap()
        return nil
    }

    private static func bootstrap() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["bootstrap", "gui/\(getuid())", launchAgentURL.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }
}
