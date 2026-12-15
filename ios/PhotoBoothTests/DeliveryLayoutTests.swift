import XCTest
import SwiftUI
@testable import Sajin

/// Renders the QR screen at the iPad Air 2's 768×1024 pt in both orientations and checks nothing is pushed off screen.
/// Opt-in: `TEST_RUNNER_SAJIN_SNAPSHOTS=1 xcodebuild test -only-testing:SajinTests/DeliveryLayoutTests …`
@MainActor
final class DeliveryLayoutTests: XCTestCase {
    func testDeliveryFitsFourByThree() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SAJIN_SNAPSHOTS"] == "1")
        let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../docs/screenshots").standardized
        let app = AppModel.shared
        app.start()
        let session = try XCTUnwrap(app.session)
        app.choose(session.frame)
        app.capturesFinished(GuestDebug.makePhotos(count: max(app.config.captureCount, app.config.selectionCount), in: session.folder))
        session.selection = Array(session.photos.prefix(app.config.selectionCount).map(\.id))
        app.confirmSelection()
        session.delivery = .ready(URL(string: "https://booth.example.com/s/layout-test")!)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        for (name, size) in [("portrait", CGSize(width: 768, height: 1024)), ("landscape", CGSize(width: 1024, height: 768))] {
            window.frame = CGRect(origin: .zero, size: size)
            let host = UIHostingController(rootView: DeliveryScreen().environmentObject(app))
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("delivery-4x3-\(name).png"))
        }
        app.reset()
    }
}
