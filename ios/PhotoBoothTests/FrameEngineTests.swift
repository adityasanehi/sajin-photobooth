import XCTest
@testable import Sajin

final class FrameEngineTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private var bundledFrames: URL { Bundle.main.url(forResource: "Frames", withExtension: nil)! }

    // MARK: Geometry

    func testAspectFillCoversSlotAndKeepsAspect() {
        let slot = CGRect(x: -50, y: -50, width: 100, height: 100)
        let fill = Compositor.aspectFillRect(imageSize: CGSize(width: 400, height: 300), in: slot)
        XCTAssertEqual(fill.height, 100, accuracy: 0.001)
        XCTAssertEqual(fill.width, 133.333, accuracy: 0.01)
        XCTAssertEqual(fill.midX, slot.midX, accuracy: 0.001)
        XCTAssertEqual(fill.midY, slot.midY, accuracy: 0.001)
    }

    func testRotatedSlotIsDrawnRotatedAboutItsCentre() throws {
        let photo = temp.appendingPathComponent("red.jpg")
        try Compositor.writeJPEG(solidImage(width: 400, height: 300, rgb: (255, 0, 0)), to: photo, quality: 0.9)
        let frame = FrameDefinition(id: "rot", name: "Rot", collection: "Test", canvas: CanvasSize(width: 400, height: 400),
                                    background: "#000000",
                                    slots: [FrameSlot(x: 0.25, y: 0.25, width: 0.5, height: 0.5, rotation: 45)])
        let image = try Compositor.render(frame: frame, photoURLs: [photo], filter: .original, scale: 1)
        let pixels = rgba(image)
        XCTAssertGreaterThan(pixels.red(200, 200), 200, "centre is photo")
        XCTAssertLessThan(pixels.red(105, 105), 30, "unrotated corner is background after a 45° turn")
        XCTAssertGreaterThan(pixels.red(200, 70), 200, "rotated tip reaches above the unrotated rect")
    }

    // MARK: Packs

    func testValidationRejectsBadPacks() {
        let good = FrameDefinition(id: "ok-1", name: "OK", collection: "C", canvas: CanvasSize(width: 1200, height: 1800),
                                   slots: [FrameSlot(x: 0.1, y: 0.1, width: 0.8, height: 0.5)])
        XCTAssertNoThrow(try FrameLibrary.validate(good))
        var outside = good; outside.slots = [FrameSlot(x: 0.5, y: 0.1, width: 0.6, height: 0.5)]
        XCTAssertThrowsError(try FrameLibrary.validate(outside))
        var badID = good; badID.id = "../evil"
        XCTAssertThrowsError(try FrameLibrary.validate(badID))
        var tiny = good; tiny.canvas = CanvasSize(width: 10, height: 10)
        XCTAssertThrowsError(try FrameLibrary.validate(tiny))
        var color = good; color.background = "red"
        XCTAssertThrowsError(try FrameLibrary.validate(color))
        var noSlots = good; noSlots.slots = []
        XCTAssertThrowsError(try FrameLibrary.validate(noSlots))
        var traversal = good; traversal.overlay = "../overlay.png"
        XCTAssertThrowsError(try FrameLibrary.validate(traversal))
    }

    func testMinimalFrameJSONGetsSpecDefaults() throws {
        let folder = temp.appendingPathComponent("minimal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"id":"minimal","name":"Minimal","collection":"C","canvas":{"width":1200,"height":1800},"slots":[{"x":0,"y":0,"width":1,"height":0.5}]}"#.utf8)
            .write(to: folder.appendingPathComponent("frame.json"))
        let frame = try FrameLibrary.loadPack(at: folder)
        XCTAssertEqual(frame.version, 1)
        XCTAssertTrue(frame.enabled)
        XCTAssertEqual(frame.background, "#FFFFFF")
        XCTAssertEqual(frame.slots[0].rotation, 0)
        XCTAssertEqual(frame.requiredPhotos, 1)
    }

    @MainActor
    func testBundledPacksLoadSortedAndFitDefaultSelection() {
        let library = FrameLibrary(bundleRoot: bundledFrames, runtimeRoot: temp)
        library.reload()
        let frames = library.frames
        XCTAssertGreaterThanOrEqual(frames.count, 9)
        XCTAssertEqual(frames.first?.collection, "Essentials")
        XCTAssertTrue(frames.allSatisfy { $0.requiredPhotos <= AppConfig.default.selectionCount })
        XCTAssertEqual(frames.first { $0.id == "twin-cut" }?.requiredPhotos, 4)
        XCTAssertEqual(frames.first { $0.id == "postcard-seoul" }?.requiredPhotos, 1)
        XCTAssertTrue(frames.contains { $0.slots.contains { $0.rotation != 0 } })
        let collections = frames.map(\.collection).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        XCTAssertEqual(collections, ["Essentials", "Festive", "Film Club", "Pop Club", "Occasions", "Venue"])
        for frame in frames { XCTAssertNotNil(library.previewImage(for: frame), frame.id) }
    }

    @MainActor
    func testInstallOverridesBundledAndRemoveRestoresIt() throws {
        let library = FrameLibrary(bundleRoot: bundledFrames, runtimeRoot: temp.appendingPathComponent("runtime"))
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("runtime"), withIntermediateDirectories: true)
        let picked = temp.appendingPathComponent("picked")
        try FileManager.default.copyItem(at: bundledFrames.appendingPathComponent("classic-mono"), to: picked)
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: picked.appendingPathComponent("frame.json"))) as! [String: Any]
        json["version"] = 2
        json["name"] = "Classic Mono v2"
        json["preview"] = nil // forces the sample-photo render path
        try JSONSerialization.data(withJSONObject: json).write(to: picked.appendingPathComponent("frame.json"))

        let installed = try library.install(from: picked)
        XCTAssertEqual(installed.version, 2)
        XCTAssertEqual(library.frames.first { $0.id == "classic-mono" }?.name, "Classic Mono v2")
        XCTAssertTrue(library.isRuntimeInstalled(installed))
        let preview = try XCTUnwrap(library.previewImage(for: installed))
        XCTAssertEqual(preview.size.height, 600, accuracy: 1)

        try library.remove(id: "classic-mono")
        XCTAssertEqual(library.frames.first { $0.id == "classic-mono" }?.version, 1)

        // An invalid pack is refused and nothing is copied.
        json["slots"] = [["x": 0.9, "y": 0, "width": 0.5, "height": 0.5]]
        try JSONSerialization.data(withJSONObject: json).write(to: picked.appendingPathComponent("frame.json"))
        XCTAssertThrowsError(try library.install(from: picked))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.appendingPathComponent("runtime").path), [])
    }

    // MARK: Rendering

    func testRenderFinalWritesCanvasSizedStripAndFilteredPhotos() throws {
        let frame = try FrameLibrary.loadPack(at: bundledFrames.appendingPathComponent("vintage-film"))
        let photos = FrameLibrary.samplePhotoURLs(count: 4).map { CapturedPhoto(id: UUID(), fileURL: $0, thumbnailURL: $0) }
        XCTAssertEqual(photos.count, 4)
        for filter in PhotoFilter.allCases {
            let folder = temp.appendingPathComponent(filter.rawValue)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = try Compositor.renderFinal(frame: frame, photos: photos, filter: filter, into: folder, jpegQuality: 0.9)
            XCTAssertEqual(Compositor.pixelSize(of: output.strip), CGSize(width: frame.canvas.width, height: frame.canvas.height))
            XCTAssertEqual(output.photos.map(\.lastPathComponent), ["photo-1.jpg", "photo-2.jpg", "photo-3.jpg", "photo-4.jpg"])
            XCTAssertEqual(Compositor.pixelSize(of: output.photos[0]), Compositor.pixelSize(of: photos[0].fileURL))
            // Kept for eyeballing filters: <app tmp>/frames-review/<filter>.jpg
            let review = FileManager.default.temporaryDirectory.appendingPathComponent("frames-review")
            try? FileManager.default.createDirectory(at: review, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: review.appendingPathComponent("\(filter.rawValue).jpg"))
            try? FileManager.default.copyItem(at: output.strip, to: review.appendingPathComponent("\(filter.rawValue).jpg"))
        }
    }

    func testPreviewRendersAtTargetHeightWithMissingPhotos() throws {
        let frame = try FrameLibrary.loadPack(at: bundledFrames.appendingPathComponent("pastel-grid"))
        let image = try Compositor.renderPreview(frame: frame, photoURLs: FrameLibrary.samplePhotoURLs(count: 2),
                                                 filter: .soft, targetHeight: 400)
        XCTAssertEqual(image.size.height, 400, accuracy: 1)
        XCTAssertEqual(image.size.width, 600, accuracy: 1)
    }

    // MARK: Helpers

    private func solidImage(width: Int, height: Int, rgb: (UInt8, UInt8, UInt8)) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private struct Pixels {
        let data: [UInt8], width: Int
        /// Red channel at top-left-origin coordinates.
        func red(_ x: Int, _ y: Int) -> UInt8 { data[(y * width + x) * 4] }
    }

    private func rgba(_ image: CGImage) -> Pixels {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixels(data: data, width: image.width)
    }
}
