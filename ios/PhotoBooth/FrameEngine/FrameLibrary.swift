import UIKit
import os

/// Loads frame packs from the bundle (`Frames/<id>/`) and from `Paths.frames/<id>/` (runtime installs).
/// A runtime pack replaces a bundled one with the same id when its version is higher or equal.
@MainActor
final class FrameLibrary: ObservableObject {
    @Published private(set) var frames: [FrameDefinition] = []

    private let bundleRoot: URL?
    private let runtimeRoot: URL
    private let previews = NSCache<NSString, UIImage>()
    nonisolated private static let log = Logger(subsystem: "app.sajin.booth", category: "frames")
    /// Gallery order; unknown collections follow alphabetically.
    private static let collectionOrder = ["Essentials", "Festive", "Film Club", "Pop Club", "Occasions", "Venue"]

    init(bundleRoot: URL? = Bundle.main.url(forResource: "Frames", withExtension: nil),
         runtimeRoot: URL = Paths.frames) {
        self.bundleRoot = bundleRoot
        self.runtimeRoot = runtimeRoot
        previews.countLimit = 40
    }

    func reload() {
        var byID: [String: FrameDefinition] = [:]
        // Runtime packs get their generated frame.json / preview.png written once; the bundle is read-only.
        for (root, persist) in [(bundleRoot, false), (runtimeRoot, true)] {
            guard let root else { continue }
            for pack in Self.loadPacks(in: root, persist: persist) {
                if let existing = byID[pack.id], pack.version < existing.version { continue }
                byID[pack.id] = pack
            }
        }
        frames = byID.values.sorted { a, b in
            let ra = Self.collectionRank(a.collection), rb = Self.collectionRank(b.collection)
            if ra != rb { return ra < rb }
            if a.collection != b.collection { return a.collection < b.collection }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        previews.removeAllObjects()
    }

    /// Gallery thumbnail: the pack's preview.png, else a render with sample photos. Cached.
    func previewImage(for frame: FrameDefinition) -> UIImage? {
        let key = "\(frame.id)@\(frame.version)@\(frame.baseURL?.path ?? "")" as NSString
        if let cached = previews.object(forKey: key) { return cached }
        var image: UIImage?
        if let url = frame.assetURL(frame.preview), let cg = Compositor.downsample(url, maxPixel: 900) {
            image = UIImage(cgImage: cg)
        } else {
            image = try? Compositor.renderPreview(frame: frame, photoURLs: Self.samplePhotoURLs(count: frame.requiredPhotos),
                                                  filter: .original, targetHeight: 600)
        }
        if let image { previews.setObject(image, forKey: key) }
        return image
    }

    /// Installs a picked pack folder, or a bare overlay PNG, into `Paths.frames/<id>/`.
    /// Missing frame.json / slots are detected from the overlay's transparent holes and written into the copy,
    /// along with a preview.png if the pack has none. Returns the installed frame.
    @discardableResult
    func install(from source: URL) throws -> FrameDefinition {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let staging = runtimeRoot.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
        do {
            if source.pathExtension.lowercased() == "png" {
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: staging.appendingPathComponent("overlay.png"))
            } else {
                try fm.copyItem(at: source, to: staging)
            }
            let frame = try Self.loadPack(at: staging, persist: true,
                                          defaultName: source.deletingPathExtension().lastPathComponent)
            let destination = runtimeRoot.appendingPathComponent(frame.id, isDirectory: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: staging, to: destination)
            reload()
            return frames.first { $0.id == frame.id } ?? frame
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Deletes a runtime pack. Bundled packs can't be removed (disable them in config instead).
    func remove(id: String) throws {
        guard Self.isValidID(id) else { return }
        let url = runtimeRoot.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        reload()
    }

    func isRuntimeInstalled(_ frame: FrameDefinition) -> Bool {
        frame.baseURL?.standardizedFileURL.deletingLastPathComponent().path == runtimeRoot.standardizedFileURL.path
    }

    // MARK: - Loading & validation

    nonisolated static func loadPacks(in root: URL, persist: Bool = false) -> [FrameDefinition] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            do { return try loadPack(at: folder, persist: persist) } catch {
                log.error("Skipping frame pack \(folder.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    /// Loads a pack. Without frame.json, or with one that has no slots, the definition is built from the overlay
    /// (`detectSlots`). With `persist`, the generated frame.json and a missing preview.png are written into `folder`.
    nonisolated static func loadPack(at folder: URL, persist: Bool = false, defaultName: String? = nil) throws -> FrameDefinition {
        var json: [String: Any] = [:]
        if let data = try? Data(contentsOf: folder.appendingPathComponent("frame.json")) {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw PackError("frame.json is not valid JSON")
            }
            json = object
        }
        let generated = (json["slots"] as? [Any])?.isEmpty ?? true
        if generated {
            json = try detectedDefinition(in: folder, overrides: json, name: defaultName ?? folder.lastPathComponent)
        }
        var frame: FrameDefinition
        do { frame = try JSONDecoder().decode(FrameDefinition.self, from: withDefaults(JSONSerialization.data(withJSONObject: json))) } catch {
            throw PackError("frame.json is not valid: \(error)")
        }
        frame.baseURL = folder
        try validate(frame)
        guard persist else { return frame }

        var changed = generated
        if frame.assetURL(frame.preview).map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
            let height = min(600, 900 * CGFloat(frame.canvas.height) / CGFloat(frame.canvas.width))
            if let png = try? Compositor.renderPreview(frame: frame, photoURLs: samplePhotoURLs(count: frame.requiredPhotos),
                                                       filter: .original, targetHeight: height).pngData(),
               (try? png.write(to: folder.appendingPathComponent("preview.png"), options: .atomic)) != nil {
                frame.preview = "preview.png"
                changed = true
            }
        }
        if changed {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(frame).write(to: folder.appendingPathComponent("frame.json"), options: .atomic)
        }
        return frame
    }

    /// frame.json keys for an overlay-only pack: detected slots + defaults, with any keys from `overrides` kept.
    nonisolated static func detectedDefinition(in folder: URL, overrides: [String: Any], name: String) throws -> [String: Any] {
        let overlayName = overrides["overlay"] as? String ?? "overlay.png"
        guard !overlayName.contains("/"), !overlayName.hasPrefix(".") else { throw PackError("\(overlayName) must be a file in the pack") }
        let url = folder.appendingPathComponent(overlayName)
        guard let size = Compositor.pixelSize(of: url), let small = Compositor.downsample(url, maxPixel: 512) else {
            throw PackError("no frame.json and no readable \(overlayName)")
        }
        let slots = detectSlots(overlay: small)
        guard !slots.isEmpty else { throw PackError("\(overlayName) has no transparent photo holes") }
        let id = slug(name)
        var json = overrides
        json["id"] = json["id"] ?? id
        json["name"] = json["name"] ?? id.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        json["collection"] = json["collection"] ?? "Custom"
        json["background"] = json["background"] ?? "#FFFFFF"
        json["version"] = json["version"] ?? 1
        json["canvas"] = ["width": Int(size.width), "height": Int(size.height)]
        json["overlay"] = overlayName
        json["layout"] = json["layout"] ?? "detected"
        json["slots"] = slots.map { ["x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height, "rotation": $0.rotation] }
        return json
    }

    /// "My Frame (v2)" → "my-frame-v2".
    nonisolated static func slug(_ name: String) -> String {
        let parts = name.lowercased().components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").inverted)
        let slug = parts.filter { !$0.isEmpty }.joined(separator: "-")
        return slug.isEmpty ? "frame" : String(slug.prefix(64))
    }

    /// Synthesized Decodable ignores property defaults, so optional-by-spec keys are filled in here.
    /// ponytail: delete once FrameDefinition/FrameSlot decode tolerantly (requested in docs/REQUESTS.md).
    nonisolated static func withDefaults(_ data: Data) throws -> Data {
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PackError("frame.json must be an object") }
        json["version"] = json["version"] ?? 1
        json["enabled"] = json["enabled"] ?? true
        json["background"] = json["background"] ?? "#FFFFFF"
        if let slots = json["slots"] as? [[String: Any]] {
            json["slots"] = slots.map { slot -> [String: Any] in
                var slot = slot
                slot["rotation"] = slot["rotation"] ?? 0
                return slot
            }
        }
        return try JSONSerialization.data(withJSONObject: json)
    }

    nonisolated static func validate(_ frame: FrameDefinition) throws {
        guard isValidID(frame.id) else { throw PackError("id must be lowercase letters, digits, - or _") }
        guard !frame.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw PackError("name is empty") }
        guard (100...10_000).contains(frame.canvas.width), (100...10_000).contains(frame.canvas.height) else {
            throw PackError("canvas must be 100…10000 px per side")
        }
        guard Compositor.color(hex: frame.background) != nil else { throw PackError("background must be #RRGGBB or #RRGGBBAA") }
        guard !frame.slots.isEmpty, frame.slots.count <= 16 else { throw PackError("needs 1…16 slots") }
        let eps = 0.001
        for (i, s) in frame.slots.enumerated() {
            let values = [s.x, s.y, s.width, s.height, s.rotation]
            guard values.allSatisfy(\.isFinite), s.width > 0, s.height > 0, s.x >= -eps, s.y >= -eps,
                  s.x + s.width <= 1 + eps, s.y + s.height <= 1 + eps else {
                throw PackError("slot \(i + 1) is outside the canvas")
            }
            if let p = s.photoIndex, !(0..<16).contains(p) { throw PackError("slot \(i + 1) photoIndex out of range") }
        }
        for name in [frame.overlay, frame.preview].compactMap({ $0 }) {
            guard !name.contains("/"), !name.hasPrefix("."), name.lowercased().hasSuffix(".png") else {
                throw PackError("\(name) must be a PNG file name inside the pack")
            }
        }
        if let overlay = frame.assetURL(frame.overlay) {
            guard let size = Compositor.pixelSize(of: overlay) else { throw PackError("overlay \(frame.overlay!) missing or unreadable") }
            guard Int(size.width) == frame.canvas.width, Int(size.height) == frame.canvas.height else {
                throw PackError("overlay is \(Int(size.width))×\(Int(size.height)), canvas is \(frame.canvas.width)×\(frame.canvas.height)")
            }
        }
    }

    nonisolated static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && !id.hasPrefix(".")
            && id.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_").contains($0) }
    }

    nonisolated static func samplePhotoURLs(count: Int) -> [URL] {
        guard let dir = Bundle.main.url(forResource: "SamplePhotos", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return Array(files.filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.prefix(count))
    }

    private static func collectionRank(_ name: String) -> Int {
        collectionOrder.firstIndex(of: name) ?? collectionOrder.count
    }

    struct PackError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
