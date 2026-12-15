import Foundation
import Security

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

    /// Bytes available for important (non-purgeable) writes on the data volume.
    static var freeDiskBytes: Int64 {
        let values = try? appSupport.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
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

    /// Applies a partial remote config (keys as in `AppConfig`) on top of `base`.
    /// `backendURL` is never taken from the server: a bad value would cut the kiosk off for good.
    static func merged(_ base: AppConfig, overrides: Data) throws -> AppConfig {
        guard var dict = try JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any],
              var remote = try JSONSerialization.jsonObject(with: overrides) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        if let nested = remote["config"] as? [String: Any] { remote = nested }
        for (key, value) in remote where key != "backendURL" && !(value is NSNull) { dict[key] = value }
        return try JSONDecoder().decode(AppConfig.self, from: JSONSerialization.data(withJSONObject: dict))
    }
}

enum StatsStore {
    static func record(sessionCompleted: Bool) {
        let key = sessionCompleted ? "stats.completed" : "stats.abandoned"
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }
    static var completed: Int { UserDefaults.standard.integer(forKey: "stats.completed") }
    static var abandoned: Int { UserDefaults.standard.integer(forKey: "stats.abandoned") }
}

/// Generic-password Keychain items, device-only (never synced or backed up to another device).
enum Keychain {
    static func data(_ account: String) -> Data? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    @discardableResult
    static func set(_ data: Data?, for account: String) -> Bool {
        SecItemDelete(base(account) as CFDictionary)
        guard let data else { return true }
        var item = base(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func string(_ account: String) -> String? { data(account).flatMap { String(data: $0, encoding: .utf8) } }
    static func setString(_ value: String?, for account: String) {
        set(value.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: account)
    }

    /// Backend device key (Bearer token for /api/v1 device endpoints).
    static var deviceKey: String {
        get { string("deviceKey") ?? "" }
        set { setString(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "deviceKey") }
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.sajin.booth",
         kSecAttrAccount as String: account]
    }
}
