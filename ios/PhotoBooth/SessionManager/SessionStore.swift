import Foundation

/// Owns session folders on disk. Stub: the session/networking agent completes manifests, recovery and retention.
@MainActor
final class SessionStore {
    func makeFolder(for id: UUID) -> URL {
        let url = Paths.sessions.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func markComplete(session: BoothSession, output: Compositor.FinalOutput) {}

    func discard(id: UUID) {
        try? FileManager.default.removeItem(at: Paths.sessions.appendingPathComponent(id.uuidString))
    }
}
