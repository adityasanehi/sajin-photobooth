import XCTest
import UIKit
@testable import Sajin

final class SlotDetectorTests: XCTestCase {
    /// One detection pixel of bleed per side at 512 px, plus resampling slack.
    private func tolerance(_ canvas: CGSize) -> Double { 3.5 / (512 * Double(min(canvas.width, canvas.height)) / Double(max(canvas.width, canvas.height))) }

    // MARK: Synthetic overlays

    func testFourVerticalHolesInReadingOrderIgnoringSpeck() {
        let canvas = CGSize(width: 1200, height: 3600)
        let holes = (0..<4).map { CGRect(x: 72, y: 72 + CGFloat($0) * 824, width: 1056, height: 792) }
        let speck = CGRect(x: 20, y: 3500, width: 12, height: 12) // far below 0.5 % of the canvas
        let slots = detectSlots(overlay: overlay(canvas, holes: holes + [speck]))
        XCTAssertEqual(slots.count, 4)
        assert(slots, match: holes, canvas: canvas)
    }

    func testTwoByTwoGridReadsRowByRow() {
        let canvas = CGSize(width: 1800, height: 1200)
        let holes = [CGRect(x: 60, y: 60, width: 680, height: 510), CGRect(x: 776, y: 60, width: 680, height: 510),
                     CGRect(x: 60, y: 606, width: 680, height: 510), CGRect(x: 776, y: 606, width: 680, height: 510)]
        // Feed them shuffled to prove ordering comes from geometry.
        let slots = detectSlots(overlay: overlay(canvas, holes: [holes[3], holes[0], holes[2], holes[1]]))
        XCTAssertEqual(slots.count, 4)
        assert(slots, match: holes, canvas: canvas)
    }

    func testRotatedHole() {
        let canvas = CGSize(width: 1200, height: 1800)
        let hole = CGRect(x: 300, y: 500, width: 600, height: 450)
        let slots = detectSlots(overlay: overlay(canvas, holes: [hole], rotation: 8))
        XCTAssertEqual(slots.count, 1)
        let s = slots[0]
        XCTAssertEqual(s.rotation, 8, accuracy: 1)
        XCTAssertEqual((s.x + s.width / 2), Double(hole.midX / canvas.width), accuracy: 0.01)
        XCTAssertEqual((s.y + s.height / 2), Double(hole.midY / canvas.height), accuracy: 0.01)
        XCTAssertEqual(s.width, Double(hole.width / canvas.width), accuracy: 0.02)
        XCTAssertEqual(s.height, Double(hole.height / canvas.height), accuracy: 0.02)
    }

    func testFullBleedHoleTouchingEdgesIsKept() {
        let canvas = CGSize(width: 1800, height: 1200)
        let hole = CGRect(x: 0, y: 0, width: 1260, height: 1200) // opaque panel only on the right
        let slots = detectSlots(overlay: overlay(canvas, holes: [hole]))
        XCTAssertEqual(slots.count, 1)
        assert(slots, match: [hole], canvas: canvas)
        XCTAssertNoThrow(try FrameLibrary.validate(FrameDefinition(id: "bleed", name: "Bleed", collection: "C",
                                                                   canvas: CanvasSize(width: 1800, height: 1200), slots: slots)))
    }

    func testOutsideBackgroundIsDroppedWhenBorderIsFullyTransparent() {
        // A floating opaque card with a window, on a fully transparent canvas.
        let canvas = CGSize(width: 1200, height: 1800)
        let ctx = context(canvas)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 200, y: 300, width: 800, height: 900))
        let window = CGRect(x: 260, y: 360, width: 680, height: 510)
        ctx.clear(window)
        let slots = detectSlots(overlay: ctx.makeImage()!)
        XCTAssertEqual(slots.count, 1)
        assert(slots, match: [window], canvas: canvas)
    }

    // MARK: Bundled packs

    func testDetectionMatchesHandWrittenBundledPacks() throws {
        let root = Bundle.main.url(forResource: "Frames", withExtension: nil)!
        let packs = FrameLibrary.loadPacks(in: root)
        XCTAssertGreaterThanOrEqual(packs.count, 11)
        var report: [String] = []
        for frame in packs {
            let url = try XCTUnwrap(frame.assetURL(frame.overlay))
            let detected = detectSlots(overlay: try XCTUnwrap(Compositor.downsample(url, maxPixel: 512)))
            XCTAssertEqual(detected.count, frame.slots.count, frame.id)
            var worst = 0.0, worstRotation = 0.0
            for s in frame.slots {
                let m = detected.min { distance($0, s) < distance($1, s) }!
                worst = max(worst, abs(s.x - m.x), abs(s.y - m.y), abs(s.width - m.width), abs(s.height - m.height))
                worstRotation = max(worstRotation, abs(s.rotation - m.rotation))
            }
            let canvas = CGSize(width: frame.canvas.width, height: frame.canvas.height)
            XCTAssertLessThanOrEqual(worst, tolerance(canvas), frame.id)
            XCTAssertLessThanOrEqual(worstRotation, 1, frame.id)
            report.append(String(format: "%@ %.2f%% %.2f°", frame.id, worst * 100, worstRotation))
        }
        print("Slot detection vs frame.json: " + report.joined(separator: ", "))
    }

    // MARK: Install

    @MainActor
    func testInstallBarePNGCreatesPackWithFrameJSONAndPreview() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("detect-\(UUID().uuidString)")
        let runtime = temp.appendingPathComponent("runtime")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let canvas = CGSize(width: 1200, height: 3600)
        let holes = (0..<4).map { CGRect(x: 72, y: 72 + CGFloat($0) * 824, width: 1056, height: 792) }
        let png = temp.appendingPathComponent("Summer Night.png")
        try UIImage(cgImage: overlay(canvas, holes: holes)).pngData()!.write(to: png)

        let library = FrameLibrary(bundleRoot: nil, runtimeRoot: runtime)
        let frame = try library.install(from: png)
        XCTAssertEqual(frame.id, "summer-night")
        XCTAssertEqual(frame.name, "Summer Night")
        XCTAssertEqual(frame.collection, "Custom")
        XCTAssertEqual(frame.background, "#FFFFFF")
        XCTAssertEqual(frame.canvas, CanvasSize(width: 1200, height: 3600))
        XCTAssertEqual(frame.slots.count, 4)
        let folder = runtime.appendingPathComponent("summer-night")
        for file in ["frame.json", "overlay.png", "preview.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path), file)
        }
        XCTAssertEqual(Compositor.pixelSize(of: folder.appendingPathComponent("preview.png"))?.height, 600)
        // Written frame.json now has slots, so the next load doesn't detect again and gives the same frame.
        let reloaded = try FrameLibrary.loadPack(at: folder)
        XCTAssertEqual(reloaded.slots, frame.slots)
        XCTAssertEqual(library.frames.map(\.id), ["summer-night"])
    }

    @MainActor
    func testFolderWithPartialFrameJSONKeepsOverridesAndDetectsSlots() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("detect-\(UUID().uuidString)")
        let runtime = temp.appendingPathComponent("runtime"), picked = temp.appendingPathComponent("Cafe Pack")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let canvas = CGSize(width: 1800, height: 1200)
        try UIImage(cgImage: overlay(canvas, holes: [CGRect(x: 60, y: 60, width: 1440, height: 1080)])).pngData()!
            .write(to: picked.appendingPathComponent("overlay.png"))
        try Data(##"{"name":"Café Postcard","collection":"Venue","background":"#F4EFE6"}"##.utf8)
            .write(to: picked.appendingPathComponent("frame.json"))

        let library = FrameLibrary(bundleRoot: nil, runtimeRoot: runtime)
        let frame = try library.install(from: picked)
        XCTAssertEqual(frame.id, "cafe-pack")
        XCTAssertEqual(frame.name, "Café Postcard")
        XCTAssertEqual(frame.collection, "Venue")
        XCTAssertEqual(frame.background, "#F4EFE6")
        XCTAssertEqual(frame.requiredPhotos, 1)
    }

    @MainActor
    func testOpaquePNGWithoutHolesIsRejected() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("detect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let png = temp.appendingPathComponent("solid.png")
        try UIImage(cgImage: overlay(CGSize(width: 1200, height: 1800), holes: [])).pngData()!.write(to: png)
        let library = FrameLibrary(bundleRoot: nil, runtimeRoot: temp)
        XCTAssertThrowsError(try library.install(from: png))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.path), ["solid.png"])
    }

    // MARK: Helpers

    private func context(_ size: CGSize) -> CGContext {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height) // top-left origin, like the frame format
        ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    /// Opaque ink everywhere, fully transparent `holes`, each optionally rotated clockwise about its centre.
    private func overlay(_ size: CGSize, holes: [CGRect], rotation: CGFloat = 0) -> CGImage {
        let ctx = context(size)
        ctx.setFillColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        for hole in holes {
            ctx.saveGState()
            ctx.translateBy(x: hole.midX, y: hole.midY)
            ctx.rotate(by: rotation * .pi / 180)
            ctx.clear(CGRect(x: -hole.width / 2, y: -hole.height / 2, width: hole.width, height: hole.height))
            ctx.restoreGState()
        }
        return ctx.makeImage()!
    }

    private func assert(_ slots: [FrameSlot], match holes: [CGRect], canvas: CGSize, line: UInt = #line) {
        let tol = tolerance(canvas)
        for (s, hole) in zip(slots, holes) {
            XCTAssertEqual(s.rotation, 0, line: line)
            XCTAssertEqual(s.x, Double(hole.minX / canvas.width), accuracy: tol, line: line)
            XCTAssertEqual(s.y, Double(hole.minY / canvas.height), accuracy: tol, line: line)
            XCTAssertEqual(s.width, Double(hole.width / canvas.width), accuracy: tol, line: line)
            XCTAssertEqual(s.height, Double(hole.height / canvas.height), accuracy: tol, line: line)
        }
    }

    private func distance(_ a: FrameSlot, _ b: FrameSlot) -> Double {
        let dx = (a.x + a.width / 2) - (b.x + b.width / 2), dy = (a.y + a.height / 2) - (b.y + b.height / 2)
        return dx * dx + dy * dy
    }
}
