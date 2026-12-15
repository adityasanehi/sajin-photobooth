import UIKit

/// Renders frames + photos. Stub: the compositor agent implements it with Core Graphics / Core Image.
enum Compositor {
    struct FinalOutput {
        /// Full-resolution finished strip (JPEG).
        let strip: URL
        /// Selected photos with the filter applied (JPEG), in slot order.
        let photos: [URL]
    }

    static func renderFinal(frame: FrameDefinition, photos: [CapturedPhoto], filter: PhotoFilter,
                            into folder: URL, jpegQuality: Double) throws -> FinalOutput {
        throw NSError(domain: "Compositor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not implemented"])
    }
}
