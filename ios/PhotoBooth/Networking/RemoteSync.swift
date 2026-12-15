import UIKit

/// Periodic pull of remote config + frame packs, and a health heartbeat. Everything is optional:
/// with no backend configured, or offline, the booth keeps working on local state.
@MainActor
final class RemoteSync: ObservableObject {
    static let shared = RemoteSync()
    static let interval: TimeInterval = 300

    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isSyncing = false

    private var timer: Timer?
    private let urlSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 120
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
            Task { @MainActor in RemoteSync.shared.syncNow() }
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        syncNow()
    }

    func syncNow() {
        guard !isSyncing, let base = UploadQueue.endpoint(AppModel.shared.config.backendURL) else { return }
        isSyncing = true
        Task {
            do {
                try await sendHealth(base)
                try await pullConfig(base)
                try await pullFrames(base)
                lastSync = Date()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            isSyncing = false
        }
    }

    // MARK: Requests

    private func request(_ base: URL, _ path: String, absolute: URL? = nil) -> URLRequest {
        var r = URLRequest(url: absolute ?? base.appendingPathComponent(path))
        let key = Keychain.deviceKey
        if !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return r
    }

    private func fetch(_ r: URLRequest) async throws -> Data {
        let (data, response) = try await urlSession.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw NSError(domain: "RemoteSync", code: code, userInfo: [NSLocalizedDescriptionKey: "\(r.url?.path ?? "") → HTTP \(code)"])
        }
        return data
    }

    private func pullConfig(_ base: URL) async throws {
        let data = try await fetch(request(base, "api/v1/config"))
        let app = AppModel.shared
        let merged = try ConfigStore.merged(app.config, overrides: data)
        if merged != app.config { app.config = merged }
    }

    private struct RemoteFrames: Decodable {
        struct Pack: Decodable { var id: String; var version: Int; var files: [String: String] }
        var frames: [Pack]
    }

    /// Downloads packs that are new or newer than what's installed, file by file (iOS has no public unzip),
    /// into a temp folder, then hands it to `FrameLibrary.install`.
    private func pullFrames(_ base: URL) async throws {
        let list = try JSONDecoder().decode(RemoteFrames.self, from: try await fetch(request(base, "api/v1/frames")))
        let library = AppModel.shared.frames
        var firstError: Error?
        for pack in list.frames where Self.isSafeName(pack.id) {
            if let installed = library.frames.first(where: { $0.id == pack.id }), installed.version >= pack.version { continue }
            do { try await download(pack, base: base, into: library) } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }   // one bad pack doesn't block the others
    }

    private func download(_ pack: RemoteFrames.Pack, base: URL, into library: FrameLibrary) async throws {
        do {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString)/\(pack.id)")
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }
            for (name, link) in pack.files where Self.isPackFileName(name) {
                // Never send the device key to another host: skip links outside the configured backend.
                guard let url = URL(string: link, relativeTo: base)?.absoluteURL, Self.isSameOrigin(url, base) else { continue }
                try await fetch(request(base, "", absolute: url)).write(to: tmp.appendingPathComponent(name))
            }
            try library.install(from: tmp)   // validates, swaps in, reloads
        }
    }

    /// Only plain pack file names from the server manifest: `frame.json` or `*.png`, no paths.
    nonisolated static func isPackFileName(_ s: String) -> Bool {
        isSafeName(s) && !s.contains("..") && (s == "frame.json" || s.lowercased().hasSuffix(".png"))
    }

    nonisolated static func isSameOrigin(_ url: URL, _ base: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : u.scheme?.lowercased() == "http" ? 80 : nil) }
        return url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && port(url) != nil && port(url) == port(base)
    }

    nonisolated static func isSafeName(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix(".") && !s.contains("/") && !s.contains("\\")
    }

    private func sendHealth(_ base: URL) async throws {
        var r = request(base, "api/v1/health")
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: Self.healthReport())
        _ = try await fetch(r)
    }

    static func healthReport() -> [String: Any] {
        let app = AppModel.shared
        let device = UIDevice.current
        let battery: String = {
            switch device.batteryState {
            case .charging: return "charging"
            case .full: return "full"
            case .unplugged: return "unplugged"
            default: return "unknown"
            }
        }()
        var report: [String: Any] = [
            "deviceID": device.identifierForVendor?.uuidString ?? "unknown",
            "deviceName": app.config.venueName.isEmpty ? device.name : "\(app.config.venueName) · \(device.name)",
            "deviceModel": hardwareModel,
            "osVersion": "\(device.systemName) \(device.systemVersion)",
            "appVersion": appVersion,
            "batteryLevel": device.batteryLevel < 0 ? NSNull() : Double(device.batteryLevel),
            "batteryState": battery,
            "freeDiskBytes": Paths.freeDiskBytes,
            "queueLength": app.uploads.queueLength,
            "lastError": (app.uploads.lastError ?? RemoteSync.shared.lastError) as Any? ?? NSNull(),
            "lastUploadAt": app.uploads.lastSuccess.map { ISO8601DateFormatter().string(from: $0) } as Any? ?? NSNull(),
            "uptimeSeconds": Int(Date().timeIntervalSince(app.kiosk.launchedAt)),
            "guidedAccess": app.kiosk.isGuidedAccessEnabled,
            "uncleanShutdowns": app.kiosk.uncleanShutdowns,
            "sessionsCompleted": StatsStore.completed,
            "sessionsAbandoned": StatsStore.abandoned,
        ]
        #if TROLLSTORE
        report["trollStore"] = TrollStoreSupport.isInstalledViaTrollStore
        if let h = TrollStoreSupport.batteryHealth() {
            report["batteryTemperatureC"] = h.temperatureCelsius as Any? ?? NSNull()
            report["batteryCycles"] = h.cycleCount as Any? ?? NSNull()
            report["batteryCapacityPercent"] = h.capacityPercent as Any? ?? NSNull()
        }
        #endif
        return report
    }

    static var hardwareModel: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Admin "Test connection": liveness, then an authenticated call to prove the device key works.
    func testConnection() async -> String {
        guard let base = UploadQueue.endpoint(AppModel.shared.config.backendURL) else { return "Enter a backend URL (https://…)" }
        do {
            _ = try await fetch(URLRequest(url: base.appendingPathComponent("healthz")))
        } catch {
            return "Server unreachable: \(error.localizedDescription)"
        }
        do {
            _ = try await fetch(request(base, "api/v1/config"))
            syncNow()
            return "Connected. Device key accepted."
        } catch {
            let code = (error as NSError).code
            return code == 401 || code == 403 ? "Server reachable, but the device key was rejected." : "Server reachable, config failed: \(error.localizedDescription)"
        }
    }
}
