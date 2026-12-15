import Foundation
import Network

/// Persistent upload queue. The queue *is* the set of `complete` manifests on disk, so it survives
/// termination: on launch `start()` re-reads them. One upload at a time, exponential backoff with jitter,
/// and an immediate retry when the network comes back.
@MainActor
final class UploadQueue: ObservableObject {
    @Published private(set) var pending: [UUID] = []
    @Published private(set) var isUploading = false
    @Published private(set) var isOnline = true
    @Published private(set) var lastError: String?
    @Published private(set) var lastSuccess: Date?

    private var listeners: [UUID: (DeliveryState) -> Void] = [:]
    private var nextAttempt: [UUID: Date] = [:]
    private var wakeTask: Task<Void, Never>?
    private var monitor: NWPathMonitor?
    private let urlSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30      // stalled connection
        c.timeoutIntervalForResource = 180    // whole upload on a slow venue network
        c.waitsForConnectivity = false
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    var queueLength: Int { pending.count }

    /// Called once at launch after recovery.
    func start(recovered: [UUID]) {
        add(recovered)
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "sajin.network"))
        self.monitor = monitor
        kick()
    }

    /// Adds sessions found on disk (recovery / maintenance) behind anything already queued.
    func add(_ ids: [UUID]) {
        for id in ids where !pending.contains(id) { pending.append(id) }
    }

    func enqueue(sessionID: UUID, onChange: @escaping (DeliveryState) -> Void) {
        if !pending.contains(sessionID) { pending.insert(sessionID, at: 0) }   // guest waiting: goes first
        nextAttempt[sessionID] = nil
        guard Self.endpoint(AppModel.shared.config.backendURL) != nil else {
            onChange(.queued(reason: "Delivery not configured"))
            return
        }
        listeners[sessionID] = onChange
        onChange(.uploading)
        kick()
    }

    /// Drops the guest-facing callback (the upload itself carries on).
    func forget(listener sessionID: UUID) { listeners[sessionID] = nil }

    /// Retry everything now (backend settings changed, admin pressed retry, periodic maintenance).
    func retryNow() {
        nextAttempt.removeAll()
        kick()
    }

    private func networkChanged(online: Bool) {
        let cameBack = online && !isOnline
        isOnline = online
        if cameBack { nextAttempt.removeAll(); kick() }
    }

    /// Uploads due sessions one at a time; schedules a wake-up for the next backoff deadline.
    private func kick() {
        guard !isUploading else { return }
        wakeTask?.cancel()
        guard let base = Self.endpoint(AppModel.shared.config.backendURL), !pending.isEmpty else { return }
        let now = Date()
        guard let id = pending.first(where: { (nextAttempt[$0] ?? .distantPast) <= now }) else {
            if let soonest = pending.compactMap({ nextAttempt[$0] }).min() {
                let delay = max(1, soonest.timeIntervalSinceNow)
                wakeTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if !Task.isCancelled { self?.kick() }
                }
            }
            return
        }
        guard var manifest = SessionStore.manifest(id), manifest.status == .complete else {
            pending.removeAll { $0 == id }   // deleted, or already uploaded
            kick()
            return
        }
        isUploading = true
        let key = Keychain.deviceKey
        let retention = AppModel.shared.config.retentionHours
        let session = urlSession
        Task {
            let result: Result<URL, UploadError>
            do { result = .success(try await Self.upload(manifest, base: base, deviceKey: key, retentionHours: retention, session: session)) }
            catch let e as UploadError { result = .failure(e) }
            catch { result = .failure(.network(error.localizedDescription)) }

            switch result {
            case .success(let url):
                manifest.status = .uploaded
                manifest.downloadURL = url
                manifest.uploadedAt = Date()
                manifest.lastError = nil
                SessionStore.save(manifest)
                pending.removeAll { $0 == id }
                nextAttempt[id] = nil
                lastSuccess = Date()
                lastError = nil
                listeners.removeValue(forKey: id)?(.ready(url))
            case .failure(let error):
                manifest.attempts += 1
                manifest.lastError = error.detail
                SessionStore.save(manifest)
                nextAttempt[id] = Date().addingTimeInterval(Self.backoff(attempt: manifest.attempts))
                lastError = error.detail
                listeners[id]?(.queued(reason: error.guestReason))
            }
            isUploading = false
            kick()
        }
    }

    // MARK: Pure helpers

    /// Exponential backoff: 5 s, 10 s, 20 s … capped at 10 min, with "equal jitter" (50–100 % of the step)
    /// so a fleet of kiosks coming back online doesn't stampede the server.
    nonisolated static func backoff(attempt: Int, random: Double = Double.random(in: 0...1)) -> TimeInterval {
        let step = min(600, 5 * pow(2, Double(max(0, attempt - 1))))
        return step * (0.5 + 0.5 * random)
    }

    /// `https://host` → `https://host/`; nil when unset or invalid. Plain http only for local dev hosts,
    /// so the device key and guest photos never cross the internet unencrypted.
    nonisolated static func endpoint(_ backendURL: String) -> URL? {
        var s = backendURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.hasSuffix("/") { s += "/" }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return scheme == "https" || (scheme == "http" && isLocalHost(host)) ? url : nil
    }

    /// localhost, loopback, mDNS `.local`, or a private-range IPv4 address.
    nonisolated static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4, host.split(separator: ".").count == 4, o.allSatisfy({ (0...255).contains($0) }) else { return false }
        return o[0] == 127 || o[0] == 10 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && (16...31).contains(o[1]))
    }

    // MARK: Network

    enum UploadError: Error {
        case network(String), server(Int, String), missingFiles, badResponse

        var detail: String {
            switch self {
            case .network(let m): return m
            case .server(let code, let body): return "HTTP \(code) \(body.prefix(120))"
            case .missingFiles: return "Session files missing"
            case .badResponse: return "Unexpected server response"
            }
        }
        var guestReason: String {
            switch self {
            case .network: return "No connection right now"
            default: return "Delivery is temporarily unavailable"
            }
        }
    }

    /// POST /api/v1/sessions (multipart). Returns the download URL once the server confirms storage.
    nonisolated static func upload(_ m: SessionManifest, base: URL, deviceKey: String, retentionHours: Int,
                                   session: URLSession) async throws -> URL {
        let folder = SessionStore.folder(m.id)
        guard let strip = m.strip else { throw UploadError.missingFiles }
        let boundary = "sajin-\(UUID().uuidString)"
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(m.id.uuidString).multipart")
        defer { try? FileManager.default.removeItem(at: body) }
        try writeMultipart(to: body, boundary: boundary,
                           fields: [("client_id", m.id.uuidString.lowercased()), ("retention_hours", String(retentionHours))],
                           files: [("strip", folder.appendingPathComponent(strip))]
                                + m.photos.map { ("photos", folder.appendingPathComponent($0)) })

        var request = URLRequest(url: base.appendingPathComponent("api/v1/sessions"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !deviceKey.isEmpty { request.setValue("Bearer \(deviceKey)", forHTTPHeaderField: "Authorization") }

        let (data, response) = try await session.upload(for: request, fromFile: body)
        guard let http = response as? HTTPURLResponse else { throw UploadError.badResponse }
        guard http.statusCode == 200 || http.statusCode == 201 else {
            throw UploadError.server(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = json["url"] as? String, let url = URL(string: s, relativeTo: base)?.absoluteURL else {
            throw UploadError.badResponse
        }
        return url
    }

    /// Streams the body to disk so a ~10 MB session never sits in memory twice.
    nonisolated static func writeMultipart(to url: URL, boundary: String, fields: [(String, String)], files: [(String, URL)]) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        func w(_ s: String) { out.write(Data(s.utf8)) }
        for (name, value) in fields {
            w("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        for (name, file) in files {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw UploadError.missingFiles }
            w("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(file.lastPathComponent)\"\r\nContent-Type: image/jpeg\r\n\r\n")
            out.write(data)
            w("\r\n")
        }
        w("--\(boundary)--\r\n")
    }
}
