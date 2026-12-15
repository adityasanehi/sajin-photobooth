import UIKit

/// Renders frames + photos. Stub: the compositor agent implements it with Core Graphics / Core Image.
enum Compositor {
    struct FinalOutput {
        /// Full-resolution finished strip (JPEG).
        let strip: URL
        /// Selected photos with the filter applied (JPEG), in slot order.
        let photos: [URL]
    }

    /// Fast on-screen preview from thumbnails. Safe to call off the main thread.
    /// `photoURLs` are in slot order (may be fewer than the frame needs: empty slots render as paper).
    static func renderPreview(frame: FrameDefinition, photoURLs: [URL], filter: PhotoFilter,
                              targetHeight: CGFloat) throws -> UIImage {
        throw NSError(domain: "Compositor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not implemented"])
    }

    static func renderFinal(frame: FrameDefinition, photos: [CapturedPhoto], filter: PhotoFilter,
                            into folder: URL, jpegQuality: Double) throws -> FinalOutput {
        throw NSError(domain: "Compositor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not implemented"])
    }
}
