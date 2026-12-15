import XCTest
import SwiftUI
@testable import Sajin

/// Renders admin screens to docs/screenshots/admin-*.png for review.
/// Opt-in: `TEST_RUNNER_SAJIN_SNAPSHOTS=1 xcodebuild test -only-testing:SajinTests/AdminSnapshotTests …`
@MainActor
final class AdminSnapshotTests: XCTestCase {
    func testRenderAdminScreens() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SAJIN_SNAPSHOTS"] == "1")
        let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../docs/screenshots").standardized
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)

        func shot<V: View>(_ name: String, _ view: V) async throws {
            window.rootViewController = UIHostingController(rootView: view.environmentObject(AppModel.shared))
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("admin-\(name).png"))
        }

        try await shot("pin", ZStack { Palette.paper.ignoresSafeArea(); PINPad(onUnlock: {}, onCancel: {}) })
        for s in [AdminConsole.Section.frames, .capture, .delivery, .diagnostics, .security] {
            try await shot(s.rawValue.lowercased(), ZStack { Palette.paper.ignoresSafeArea(); AdminConsole(section: s) })
        }
        window.isHidden = true
    }
}
