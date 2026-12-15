import XCTest
import UIKit
@testable import Sajin

final class CaptureWriterTests: XCTestCase {
    /// 4000×3000 source, left half red / right half blue → 2048 long edge, mirrored (blue on the left), plus a 600 px thumb.
    func testWriteDownsamplesAndMirrors() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 2000, height: 3000))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 2000, y: 0, width: 2000, height: 3000))
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("capture-01.jpg"), thumb = dir.appendingPathComponent("capture-01-thumb.jpg")

        try CaptureWriter.write(source.jpegData(compressionQuality: 0.9)!, mirror: true, maxDimension: 2048,
                                quality: 0.9, to: file, thumbnail: thumb)

        let full = try XCTUnwrap(UIImage(contentsOfFile: file.path)?.cgImage)
        XCTAssertEqual(full.width, 2048)
        XCTAssertEqual(full.height, 1536)
        let small = try XCTUnwrap(UIImage(contentsOfFile: thumb.path)?.cgImage)
        XCTAssertEqual(max(small.width, small.height), 600)

        // Sample the left edge: should be blue after mirroring.
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(full, in: CGRect(x: -10, y: -768, width: 2048, height: 1536))
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(px[2], 200, "blue channel")
        XCTAssertLessThan(px[0], 60, "red channel")
    }
}
