import Foundation
import Observation

/// Loads and persists `~/Library/Application Support/Closent/config.json`.
///
/// Writes are debounced and atomic so a burst of UI edits doesn't thrash the disk
/// and a crash mid-write can't leave a truncated config behind.
@MainActor
@Observable
final class ConfigStore {
    var config: Config {
        didSet { scheduleSave() }
    }

    private var saveTask: Task<Void, Never>?

    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Closent", isDirectory: true)
    }()

    static let fileURL = directory.appendingPathComponent("config.json")

    init() {
        config = Self.load()
    }

    private static func load() -> Config {
        guard let data = try? Data(contentsOf: fileURL) else { return .current }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let loaded = try? decoder.decode(Config.self, from: data) else {
            // Keep the unreadable file around rather than silently overwriting it.
            let backup = fileURL.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            return .current
        }
        return loaded
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [config] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            Self.write(config)
        }
    }

    /// Force an immediate write, used on quit where the debounce would never fire.
    func flush() {
        saveTask?.cancel()
        Self.write(config)
    }

    private static func write(_ config: Config) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(config) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Mutations

    func add(_ pin: PinnedApp) {
        guard !config.pins.contains(where: { $0.matchesSameApp(as: pin) }) else { return }
        config.pins.append(pin)
    }

    func remove(_ id: UUID) {
        config.pins.removeAll { $0.id == id }
    }

    func update(_ id: UUID, _ mutate: (inout PinnedApp) -> Void) {
        guard let index = config.pins.firstIndex(where: { $0.id == id }) else { return }
        mutate(&config.pins[index])
    }

    func pin(_ id: UUID) -> PinnedApp? {
        config.pins.first { $0.id == id }
    }
}

extension PinnedApp {
    func matchesSameApp(as other: PinnedApp) -> Bool {
        if let a = bundleIdentifier, let b = other.bundleIdentifier { return a == b }
        return bundlePath == other.bundlePath
    }
}
