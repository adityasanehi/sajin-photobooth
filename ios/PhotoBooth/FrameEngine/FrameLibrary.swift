import UIKit

/// Loads frame packs from the bundle and from Paths.frames. Stub: the frame agent completes it.
@MainActor
final class FrameLibrary: ObservableObject {
    @Published private(set) var frames: [FrameDefinition] = []

    /// Gallery thumbnail: the pack's preview.png, else a render with sample photos. Cached.
    func previewImage(for frame: FrameDefinition) -> UIImage? { nil }

    func reload() {
        let fallback = FrameDefinition(id: "fallback", name: "Classic", collection: "Essentials",
                                       canvas: CanvasSize(width: 1200, height: 3600), background: "#FFFFFF",
                                       slots: (0..<4).map { i in FrameSlot(x: 0.06, y: 0.04 + Double(i) * 0.215, width: 0.88, height: 0.2) })
        frames = [fallback]
    }
}
