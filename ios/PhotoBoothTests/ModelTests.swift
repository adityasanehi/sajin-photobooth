import XCTest
@testable import Sajin

final class ModelTests: XCTestCase {
    func testRequiredPhotosHonoursPhotoIndex() {
        var slots = (0..<8).map { _ in FrameSlot(x: 0, y: 0, width: 0.1, height: 0.1) }
        for i in 0..<8 { slots[i].photoIndex = i % 4 }
        let frame = FrameDefinition(id: "d", name: "d", collection: "c", canvas: CanvasSize(width: 10, height: 10), slots: slots)
        XCTAssertEqual(frame.requiredPhotos, 4)
    }

    func testShotsFollowFrameWithSameSpares() {
        func frame(_ n: Int) -> FrameDefinition {
            FrameDefinition(id: "f\(n)", name: "f", collection: "c", canvas: CanvasSize(width: 10, height: 10),
                            slots: (0..<n).map { _ in FrameSlot(x: 0, y: 0, width: 0.1, height: 0.1) })
        }
        var config = AppConfig()                      // 6 taken, 4 kept: 2 spares
        XCTAssertEqual(config.shots(for: frame(4)), 6)
        XCTAssertEqual(config.shots(for: frame(1)), 3)
        config.captureCount = 4; config.selectionCount = 4
        XCTAssertEqual(config.shots(for: frame(1)), 1)
        config.captureCount = 10; config.selectionCount = 2
        XCTAssertEqual(config.shots(for: frame(2)), 10)
    }

    func testConfigDecodesMissingKeysAsDefaults() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"captureCount":8}"#.utf8))
        XCTAssertEqual(config.captureCount, 8)
        XCTAssertEqual(config.selectionCount, 4)
    }
}
