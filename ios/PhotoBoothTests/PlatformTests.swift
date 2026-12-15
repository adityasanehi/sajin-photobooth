import XCTest
@testable import Sajin

final class PlatformTests: XCTestCase {
    func testManifestRoundTrip() throws {
        let m = SessionManifest(id: UUID(), createdAt: Date(timeIntervalSince1970: 1_760_000_000), frameID: "classic-mono",
                                filter: "film", status: .uploaded, strip: "strip.jpg", photos: ["photo-1.jpg", "photo-2.jpg"],
                                downloadURL: URL(string: "https://b.example/s/abc"), attempts: 2, lastError: "HTTP 503",
                                uploadedAt: Date(timeIntervalSince1970: 1_760_000_100))
        let data = try SessionManifest.encoder.encode(m)
        XCTAssertEqual(try SessionManifest.decoder.decode(SessionManifest.self, from: data), m)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["status"] as? String, "uploaded")
        XCTAssertEqual(json["createdAt"] as? String, "2025-10-09T08:53:20Z")
    }

    func testRecoveryClassification() {
        let now = Date()
        func m(_ s: SessionManifest.Status, age: TimeInterval, uploadedAge: TimeInterval? = nil) -> SessionManifest {
            SessionManifest(id: UUID(), createdAt: now - age, status: s, uploadedAt: uploadedAge.map { now - $0 })
        }
        func action(_ x: SessionManifest?, folderAge: TimeInterval = 0, lowDisk: Bool = false) -> SessionStore.Action {
            SessionStore.action(for: x, folderDate: now - folderAge, now: now, retentionHours: 24, lowDisk: lowDisk)
        }
        XCTAssertEqual(action(m(.capturing, age: 600)), .keep)          // guest may still be in the booth
        XCTAssertEqual(action(m(.capturing, age: 7200)), .delete)       // abandoned / app killed
        XCTAssertEqual(action(m(.complete, age: 99_999)), .upload)      // never lose a finished strip
        XCTAssertEqual(action(m(.complete, age: 10), lowDisk: true), .upload)
        XCTAssertEqual(action(m(.uploaded, age: 30 * 3600, uploadedAge: 3600)), .keep)
        XCTAssertEqual(action(m(.uploaded, age: 30 * 3600, uploadedAge: 25 * 3600)), .delete)
        XCTAssertEqual(action(m(.uploaded, age: 60, uploadedAge: 60), lowDisk: true), .delete)
        XCTAssertEqual(action(nil, folderAge: 60), .keep)
        XCTAssertEqual(action(nil, folderAge: 7200), .delete)
    }

    func testBackoffSchedule() {
        XCTAssertEqual(UploadQueue.backoff(attempt: 1, random: 1), 5)
        XCTAssertEqual(UploadQueue.backoff(attempt: 2, random: 1), 10)
        XCTAssertEqual(UploadQueue.backoff(attempt: 4, random: 1), 40)
        XCTAssertEqual(UploadQueue.backoff(attempt: 4, random: 0), 20)     // jitter floor is half the step
        XCTAssertEqual(UploadQueue.backoff(attempt: 30, random: 1), 600)   // capped
        XCTAssertNil(UploadQueue.endpoint(""))
        XCTAssertNil(UploadQueue.endpoint("ftp://x"))
        XCTAssertEqual(UploadQueue.endpoint(" http://10.0.0.2:8000 ")?.absoluteString, "http://10.0.0.2:8000/")
    }

    func testEndpointRequiresHTTPSUnlessLocal() {
        XCTAssertNotNil(UploadQueue.endpoint("https://booth.example.com"))
        XCTAssertNil(UploadQueue.endpoint("http://booth.example.com"))
        XCTAssertNotNil(UploadQueue.endpoint("http://localhost:8787"))
        XCTAssertNotNil(UploadQueue.endpoint("http://192.168.1.20:8787"))
        XCTAssertNotNil(UploadQueue.endpoint("http://mac-mini.local:8787"))
        XCTAssertNil(UploadQueue.endpoint("http://172.32.0.1"))
        XCTAssertNil(UploadQueue.endpoint("http://8.8.8.8"))
    }

    func testFrameDownloadsStayOnBackendAndUsePlainNames() {
        let base = URL(string: "https://booth.example.com/")!
        func link(_ s: String) -> URL { URL(string: s, relativeTo: base)!.absoluteURL }
        XCTAssertTrue(RemoteSync.isSameOrigin(link("/api/v1/frames/a/1/frame.json"), base))
        XCTAssertTrue(RemoteSync.isSameOrigin(link("https://booth.example.com:443/x.png"), base))
        XCTAssertFalse(RemoteSync.isSameOrigin(link("https://evil.example/x.png"), base))
        XCTAssertFalse(RemoteSync.isSameOrigin(link("http://booth.example.com/x.png"), base))
        XCTAssertFalse(RemoteSync.isSameOrigin(link("https://booth.example.com:8443/x.png"), base))
        XCTAssertFalse(RemoteSync.isSameOrigin(link("//evil.example/x.png"), base))

        XCTAssertTrue(RemoteSync.isPackFileName("frame.json"))
        XCTAssertTrue(RemoteSync.isPackFileName("overlay.png"))
        XCTAssertFalse(RemoteSync.isPackFileName("../frame.json"))
        XCTAssertFalse(RemoteSync.isPackFileName("a/overlay.png"))
        XCTAssertFalse(RemoteSync.isPackFileName("..png"))
        XCTAssertFalse(RemoteSync.isPackFileName(".hidden.png"))
        XCTAssertFalse(RemoteSync.isPackFileName("evil.sh"))
    }

    func testPINHashingAndLockout() {
        let record = AdminPIN.makeRecord("2580")
        XCTAssertTrue(AdminPIN.matches("2580", record))
        XCTAssertFalse(AdminPIN.matches("2581", record))
        XCTAssertNotEqual(AdminPIN.makeRecord("2580").salt, record.salt)

        let t0 = Date()
        var l = AdminPIN.Lockout()
        for _ in 0..<4 { l.record(success: false, now: t0) }
        XCTAssertEqual(l.remaining(now: t0), 0)
        l.record(success: false, now: t0)
        XCTAssertEqual(l.remaining(now: t0), 60)
        XCTAssertEqual(l.remaining(now: t0 + 61), 0)
        l.record(success: false, now: t0 + 61)
        XCTAssertEqual(l.failures, 1)
        for _ in 0..<4 { l.record(success: false, now: t0 + 62) }
        XCTAssertEqual(l.remaining(now: t0 + 62), 120)                  // second lockout doubles
        l.record(success: true, now: t0 + 200)
        XCTAssertEqual(l, AdminPIN.Lockout())
    }

    func testRecentListsLiveLinksAndQueuedOnly() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func m(_ status: SessionManifest.Status, ageHours: Double, uploadedHoursAgo: Double? = nil, link: Bool = true) -> SessionManifest {
            var x = SessionManifest(id: UUID(), createdAt: now.addingTimeInterval(-ageHours * 3600), status: status)
            x.uploadedAt = uploadedHoursAgo.map { now.addingTimeInterval(-$0 * 3600) }
            x.downloadURL = status == .uploaded && link ? URL(string: "https://b.example/s/t") : nil
            return x
        }
        let live = m(.uploaded, ageHours: 5, uploadedHoursAgo: 4)        // 20 h left
        let expired = m(.uploaded, ageHours: 30, uploadedHoursAgo: 25)   // past 24 h
        let noLink = m(.uploaded, ageHours: 1, uploadedHoursAgo: 1, link: false)
        let queued = m(.complete, ageHours: 48)                          // still waiting: always listed
        let capturing = m(.capturing, ageHours: 0.1)
        let out = SessionStore.recent([expired, queued, capturing, live, noLink], now: now, retentionHours: 24)
        XCTAssertEqual(out.map(\.id), [live.id, queued.id])             // newest first
        XCTAssertEqual(SessionStore.linkExpiry(live, retentionHours: 24), now.addingTimeInterval(20 * 3600))
        XCTAssertTrue(SessionStore.recent([live], now: now.addingTimeInterval(20 * 3600 + 1), retentionHours: 24).isEmpty)
    }

    func testConfigMerge() throws {
        var base = AppConfig()
        base.backendURL = "https://mine.example"
        base.venueName = "Local"
        let remote = Data(#"{"countdownSeconds":3,"venueName":"Seongsu","backendURL":"https://evil.example","unknownKey":1}"#.utf8)
        let merged = try ConfigStore.merged(base, overrides: remote)
        XCTAssertEqual(merged.countdownSeconds, 3)
        XCTAssertEqual(merged.venueName, "Seongsu")
        XCTAssertEqual(merged.backendURL, "https://mine.example")
        XCTAssertEqual(merged.captureCount, base.captureCount)
        let wrapped = try ConfigStore.merged(base, overrides: Data(#"{"config":{"qrTimeout":30}}"#.utf8))
        XCTAssertEqual(wrapped.qrTimeout, 30)
    }

    func testMultipartBody() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = dir.appendingPathComponent("strip.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: jpeg)
        let out = dir.appendingPathComponent("body")
        try UploadQueue.writeMultipart(to: out, boundary: "B", fields: [("client_id", "abc")], files: [("strip", jpeg)])
        let body = try Data(contentsOf: out)
        let expected = Data("--B\r\nContent-Disposition: form-data; name=\"client_id\"\r\n\r\nabc\r\n--B\r\nContent-Disposition: form-data; name=\"strip\"; filename=\"strip.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
            + Data([0xFF, 0xD8, 0xFF]) + Data("\r\n--B--\r\n".utf8)
        XCTAssertEqual(body, expected)
    }
}
