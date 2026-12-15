import XCTest
@testable import Sajin

/// Real end-to-end against a local backend (`cd backend && docker compose up -d`). Skips when it isn't running.
/// Uses the app's real Keychain, SessionStore, UploadQueue and RemoteSync inside the simulator.
@MainActor
final class BackendE2ETests: XCTestCase {
    static let base = ProcessInfo.processInfo.environment["SAJIN_E2E_URL"] ?? "http://localhost:8787"
    static let key = ProcessInfo.processInfo.environment["SAJIN_E2E_KEY"] ?? "dev-device-key-change-me"

    override func setUp() async throws {
        let up = try? await URLSession.shared.data(from: URL(string: "\(Self.base)/healthz")!)
        try XCTSkipIf(up == nil, "backend not running at \(Self.base)")
    }

    func testUploadDeliversLiveDownloadPage() async throws {
        let app = AppModel.shared
        let saved = (app.config, Keychain.deviceKey)
        defer { app.config = saved.0; Keychain.deviceKey = saved.1 }
        app.config.backendURL = Self.base
        Keychain.deviceKey = Self.key

        let id = try TestStrip.makeSession(store: app.sessions, venue: "E2E")
        var states: [DeliveryState] = []
        let ready = expectation(description: "ready")
        app.uploads.enqueue(sessionID: id) { state in
            states.append(state)
            if case .ready = state { ready.fulfill() }
        }
        await fulfillment(of: [ready], timeout: 60)

        XCTAssertEqual(states.first, .uploading)
        guard case .ready(let url) = states.last else { return XCTFail("\(states)") }
        let manifest = try XCTUnwrap(SessionStore.manifest(id))
        XCTAssertEqual(manifest.status, .uploaded)
        XCTAssertEqual(manifest.downloadURL, url)

        // The QR target is live right now.
        let (page, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: page, as: UTF8.self).contains("strip.jpg"))

        // Idempotent retry (e.g. app killed after the server stored it but before the manifest was saved).
        var again = manifest
        again.status = .complete
        let repeatURL = try await UploadQueue.upload(again, base: UploadQueue.endpoint(Self.base)!, deviceKey: Self.key,
                                                     retentionHours: 24, session: .shared)
        XCTAssertEqual(repeatURL, url)
    }

    func testWrongKeyQueuesWithoutQR() async throws {
        let app = AppModel.shared
        let saved = (app.config, Keychain.deviceKey)
        defer { app.config = saved.0; Keychain.deviceKey = saved.1 }
        app.config.backendURL = Self.base
        Keychain.deviceKey = "wrong-key"

        let id = try TestStrip.makeSession(store: app.sessions, venue: "E2E")
        let queued = expectation(description: "queued")
        var last: DeliveryState?
        app.uploads.enqueue(sessionID: id) { state in
            last = state
            if case .queued = state { queued.fulfill() }
        }
        await fulfillment(of: [queued], timeout: 30)
        XCTAssertEqual(last, .queued(reason: "Delivery is temporarily unavailable"))
        XCTAssertEqual(SessionStore.manifest(id)?.status, .complete)
        XCTAssertEqual(SessionStore.manifest(id)?.attempts, 1)
        XCTAssertTrue(app.uploads.pending.contains(id))
        app.sessions.discard(id: id)   // don't leave it retrying
    }

    /// Needs the backend seeded with config {"countdownSeconds":3} and a frame pack "e2e-remote" (see docs/handoff/platform.md).
    func testRemoteSyncAppliesConfigAndFrames() async throws {
        let app = AppModel.shared
        let saved = (app.config, Keychain.deviceKey)
        defer {
            app.config = saved.0; Keychain.deviceKey = saved.1
            try? app.frames.remove(id: "e2e-remote")
        }
        app.config.backendURL = Self.base
        app.config.countdownSeconds = 5
        Keychain.deviceKey = Self.key

        let deadline = Date().addingTimeInterval(60)
        while RemoteSync.shared.isSyncing, Date() < deadline { try await Task.sleep(nanoseconds: 200_000_000) }   // launch sync
        RemoteSync.shared.syncNow()
        while RemoteSync.shared.isSyncing, Date() < deadline { try await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertNil(RemoteSync.shared.lastError)
        XCTAssertEqual(app.config.countdownSeconds, 3)
        XCTAssertEqual(app.config.backendURL, Self.base)   // remote backendURL ignored
        let frame = try XCTUnwrap(app.frames.frames.first { $0.id == "e2e-remote" })
        XCTAssertEqual(frame.version, 3)
        XCTAssertTrue(app.frames.isRuntimeInstalled(frame))
    }
}
