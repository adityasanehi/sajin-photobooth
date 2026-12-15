import Foundation

/// `Sessions/<uuid>/session.json`. The manifest on disk is the source of truth for the upload queue.
struct SessionManifest: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case capturing, complete, uploaded }

    var id: UUID
    var createdAt: Date
    var frameID: String?
    var filter: String?
    var status: Status
    var strip: String?
    var photos: [String] = []
    var downloadURL: URL?
    var attempts = 0
    var lastError: String?
    var uploadedAt: Date?

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// Owns session folders on disk: manifests, launch recovery, retention and the disk-space guard.
@MainActor
final class SessionStore {
    /// Below this, uploaded sessions are purged regardless of age.
    static let lowDiskBytes: Int64 = 1_000_000_000
    /// Below this, a new guest session should not start (see docs/REQUESTS.md).
    static let criticalDiskBytes: Int64 = 300_000_000
    nonisolated static let staleCaptureAge: TimeInterval = 3600

    var isDiskCritical: Bool { Paths.freeDiskBytes < Self.criticalDiskBytes }

    func makeFolder(for id: UUID) -> URL {
        let url = Self.folder(id)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        Self.save(SessionManifest(id: id, createdAt: Date(), status: .capturing))
        return url
    }

    func markComplete(session: BoothSession, output: Compositor.FinalOutput) {
        var m = Self.manifest(session.id) ?? SessionManifest(id: session.id, createdAt: session.startedAt, status: .capturing)
        m.status = .complete
        m.frameID = session.frame.id
        m.filter = session.filter.rawValue
        m.strip = output.strip.lastPathComponent
        m.photos = output.photos.map(\.lastPathComponent)
        Self.save(m)
    }

    func discard(id: UUID) {
        try? FileManager.default.removeItem(at: Self.folder(id))
    }

    // MARK: Recovery & retention

    enum Action: Equatable { case keep, upload, delete }

    /// What to do with a session folder found on disk. Pure, so it is unit-tested.
    nonisolated static func action(for m: SessionManifest?, folderDate: Date, now: Date,
                                   retentionHours: Int, lowDisk: Bool) -> Action {
        guard let m else { return now.timeIntervalSince(folderDate) > staleCaptureAge ? .delete : .keep }
        switch m.status {
        case .capturing:
            return now.timeIntervalSince(m.createdAt) > staleCaptureAge ? .delete : .keep
        case .complete:
            return .upload
        case .uploaded:
            if lowDisk { return .delete }
            let age = now.timeIntervalSince(m.uploadedAt ?? m.createdAt)
            return age > Double(retentionHours) * 3600 ? .delete : .keep
        }
    }

    /// Deletes stale captures and expired uploads. Returns ids still waiting for upload (oldest first).
    @discardableResult
    func purge(retentionHours: Int, protecting current: UUID? = nil) -> [UUID] {
        let fm = FileManager.default
        let now = Date()
        let lowDisk = Paths.freeDiskBytes < Self.lowDiskBytes
        let folders = (try? fm.contentsOfDirectory(at: Paths.sessions, includingPropertiesForKeys: [.creationDateKey],
                                                   options: .skipsHiddenFiles)) ?? []
        var pending: [SessionManifest] = []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), id != current else { continue }
            let m = Self.manifest(id)
            let date = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now
            switch Self.action(for: m, folderDate: date, now: now, retentionHours: retentionHours, lowDisk: lowDisk) {
            case .delete: try? fm.removeItem(at: folder)
            case .upload: if let m { pending.append(m) }
            case .keep: break
            }
        }
        return pending.sorted { $0.createdAt < $1.createdAt }.map(\.id)
    }

    // MARK: Recent (Admin › Recent)

    /// When the guest's download link stops working (the server deletes after `retentionHours`).
    nonisolated static func linkExpiry(_ m: SessionManifest, retentionHours: Int) -> Date {
        (m.uploadedAt ?? m.createdAt).addingTimeInterval(Double(retentionHours) * 3600)
    }

    /// Sessions staff can still hand to a guest: waiting to upload, or uploaded with a live link. Newest first.
    nonisolated static func recent(_ manifests: [SessionManifest], now: Date, retentionHours: Int) -> [SessionManifest] {
        manifests.filter { m in
            switch m.status {
            case .capturing: return false
            case .complete: return true
            case .uploaded: return m.downloadURL != nil && linkExpiry(m, retentionHours: retentionHours) > now
            }
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Manifests on this iPad's disk only; nothing is fetched from the server.
    nonisolated static func allManifests() -> [SessionManifest] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Paths.sessions, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles)) ?? []
        return folders.compactMap { UUID(uuidString: $0.lastPathComponent).flatMap(manifest) }
    }

    // MARK: Manifest I/O (used by UploadQueue too)

    nonisolated static func folder(_ id: UUID) -> URL { Paths.sessions.appendingPathComponent(id.uuidString) }

    nonisolated static func manifest(_ id: UUID) -> SessionManifest? {
        guard let data = try? Data(contentsOf: folder(id).appendingPathComponent("session.json")) else { return nil }
        return try? SessionManifest.decoder.decode(SessionManifest.self, from: data)
    }

    nonisolated static func save(_ m: SessionManifest) {
        guard FileManager.default.fileExists(atPath: folder(m.id).path),
              let data = try? SessionManifest.encoder.encode(m) else { return }
        try? data.write(to: folder(m.id).appendingPathComponent("session.json"), options: .atomic)
    }
}
