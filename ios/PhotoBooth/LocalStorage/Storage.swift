import Foundation

enum Paths {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let appSupport: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static var sessions: URL { dir(appSupport.appendingPathComponent("Sessions")) }
    /// Frame packs installed at runtime (admin upload / backend sync). Bundled packs live in Bundle/Frames.
    static var frames: URL { dir(appSupport.appendingPathComponent("Frames")) }
    static var config: URL { appSupport.appendingPathComponent("config.json") }

    private static func dir(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum ConfigStore {
    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: Paths.config),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else { return .default }
        return config
    }

    static func save(_ config: AppConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        try? data.write(to: Paths.config, options: .atomic)
    }
}

enum StatsStore {
    static func record(sessionCompleted: Bool) {
        let key = sessionCompleted ? "stats.completed" : "stats.abandoned"
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }
}
