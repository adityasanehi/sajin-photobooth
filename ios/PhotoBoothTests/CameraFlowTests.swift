import XCTest
import SwiftUI
@testable import Sajin

/// Opt-in end-to-end run of screen 03 in the simulator (sample-photo feed). Drives the real app UI:
/// `TEST_RUNNER_SAJIN_CAMERA_DEMO=1 xcodebuild test -only-testing:SajinTests/CameraFlowTests`
/// Set `TEST_RUNNER_SAJIN_SHOTS_DIR` to also render the camera-problem state as PNGs there.
@MainActor
final class CameraFlowTests: XCTestCase {
    func testFullCaptureSequence() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SAJIN_CAMERA_DEMO"] == "1")
        let app = AppModel.shared
        let saved = app.config
        defer { app.config = saved }
        app.config.captureCount = 3     // short run: other agents relaunch the shared simulator
        app.config.countdownSeconds = 2
        app.reset()
        app.start()
        let frame = try XCTUnwrap(app.availableFrames.first)
        app.choose(frame)
        XCTAssertEqual(app.screen, .camera)

        let deadline = Date().addingTimeInterval(Double(app.config.captureCount * (app.config.countdownSeconds + 4) + 20))
        let shots = ProcessInfo.processInfo.environment["SAJIN_SHOTS_DIR"].map(URL.init(fileURLWithPath:))
        var n = 0
        while app.screen == .camera, Date() < deadline {
            try await Task.sleep(nanoseconds: 450_000_000)
            n += 1
            if let shots { try? snapshot().write(to: shots.appendingPathComponent(String(format: "flow-%03d.png", n))) }
            if n == 14, #available(iOS 16.0, *) { // rotate mid-sequence: preview + capture must follow
                (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
                    .requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
            }
        }

        XCTAssertEqual(app.screen, .select)
        let photos = try XCTUnwrap(app.session?.photos)
        XCTAssertEqual(photos.count, app.config.captureCount)
        for (i, photo) in photos.enumerated() {
            XCTAssertEqual(photo.fileURL.lastPathComponent, String(format: "capture-%02d.jpg", i + 1))
            let full = try XCTUnwrap(UIImage(contentsOfFile: photo.fileURL.path))
            let thumb = try XCTUnwrap(UIImage(contentsOfFile: photo.thumbnailURL.path))
            XCTAssertLessThanOrEqual(max(full.size.width, full.size.height), CGFloat(app.config.captureMaxDimension))
            XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 600)
        }
    }

    private func snapshot() -> Data {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first!
        return UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    func testRenderProblemStates() throws {
        let path = ProcessInfo.processInfo.environment["SAJIN_SHOTS_DIR"] ?? ""
        try XCTSkipIf(path.isEmpty, "set TEST_RUNNER_SAJIN_SHOTS_DIR")
        let dir = URL(fileURLWithPath: path)
        for (name, problem) in [("denied", CameraProblemView.Problem.denied), ("failed", .failed)] {
            let host = UIHostingController(rootView: CameraProblemView(problem: problem, retry: {}, startOver: {}))
            let size = UIScreen.main.bounds.size
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            let bounds = host.view.bounds
            let png = UIGraphicsImageRenderer(bounds: bounds).pngData { _ in
                host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            try png.write(to: dir.appendingPathComponent("camera-problem-\(name).png"))
            window.isHidden = true
        }
    }
}
