import UIKit
import ImageIO
import CoreImage
import UniformTypeIdentifiers

/// Renders frames + photos. Draw order: background → aspect-filled photos (slot rotation) → overlay.
/// Memory: inputs are downsampled with ImageIO to the size they occupy on the canvas, one at a time.
enum Compositor {
    struct FinalOutput {
        /// Full-resolution finished strip (JPEG).
        let strip: URL
        /// Selected photos with the filter applied (JPEG), in slot order.
        let photos: [URL]
    }

    enum RenderError: LocalizedError {
        case context, encode(String)
        var errorDescription: String? {
            switch self {
            case .context: return "Not enough memory to render"
            case .encode(let name): return "Couldn't write \(name)"
            }
        }
    }

    /// One shared context; CIContext is thread-safe and expensive to create.
    static let ciContext = CIContext(options: [.cacheIntermediates: false,
                                               .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Fast on-screen preview from thumbnails. Safe to call off the main thread.
    /// `photoURLs` are in slot order (may be fewer than the frame needs: empty slots render as paper).
    static func renderPreview(frame: FrameDefinition, photoURLs: [URL], filter: PhotoFilter,
                              targetHeight: CGFloat) throws -> UIImage {
        let scale = min(1, max(targetHeight, 1) / CGFloat(frame.canvas.height))
        return UIImage(cgImage: try render(frame: frame, photoURLs: photoURLs, filter: filter, scale: scale))
    }

    static func renderFinal(frame: FrameDefinition, photos: [CapturedPhoto], filter: PhotoFilter,
                            into folder: URL, jpegQuality: Double) throws -> FinalOutput {
        let stripURL = folder.appendingPathComponent("strip.jpg")
        try autoreleasepool {
            let strip = try render(frame: frame, photoURLs: photos.map(\.fileURL), filter: filter, scale: 1)
            try writeJPEG(strip, to: stripURL, quality: jpegQuality)
        }
        var photoURLs: [URL] = []
        for (i, photo) in photos.enumerated() {
            let url = folder.appendingPathComponent("photo-\(i + 1).jpg")
            try autoreleasepool {
                guard let image = downsample(photo.fileURL, maxPixel: 4096) else { return }
                try writeJPEG(apply(filter, to: image), to: url, quality: jpegQuality)
                photoURLs.append(url)
            }
        }
        return FinalOutput(strip: stripURL, photos: photoURLs)
    }

    // MARK: - Rendering

    static func render(frame: FrameDefinition, photoURLs: [URL], filter: PhotoFilter, scale: CGFloat) throws -> CGImage {
        let size = CGSize(width: (CGFloat(frame.canvas.width) * scale).rounded(),
                          height: (CGFloat(frame.canvas.height) * scale).rounded())
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: sRGB,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RenderError.context }
        // Work in top-left coordinates like the frame format; positive rotation is then clockwise.
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high

        let background = color(hex: frame.background) ?? UIColor.white.cgColor
        ctx.setFillColor(background)
        ctx.fill(CGRect(origin: .zero, size: size))

        for (i, slot) in frame.slots.enumerated() {
            autoreleasepool {
                let rect = slot.rect(in: size)
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: CGFloat(slot.rotation) * .pi / 180)
                let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
                ctx.clip(to: local)
                let index = slot.photoIndex ?? i
                if index < photoURLs.count, let pixel = pixelSize(of: photoURLs[index]) {
                    let fill = aspectFillRect(imageSize: pixel, in: local)
                    if let image = downsample(photoURLs[index], maxPixel: max(fill.width, fill.height).rounded(.up)) {
                        draw(apply(filter, to: image), in: fill, ctx: ctx)
                    }
                } else {
                    // Empty slot: a quiet paper tone so the layout still reads.
                    ctx.setFillColor(isDark(background) ? UIColor(white: 1, alpha: 0.12).cgColor
                                                        : UIColor(white: 0, alpha: 0.06).cgColor)
                    ctx.fill(local)
                }
                ctx.restoreGState()
            }
        }

        if let overlayURL = frame.assetURL(frame.overlay) {
            autoreleasepool {
                if let overlay = downsample(overlayURL, maxPixel: max(size.width, size.height)) {
                    draw(overlay, in: CGRect(origin: .zero, size: size), ctx: ctx)
                }
            }
        }
        guard let image = ctx.makeImage() else { throw RenderError.context }
        return image
    }

    /// Rect (in the slot's coordinate space) that covers `rect` while keeping the image's aspect ratio, centred.
    static func aspectFillRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let s = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let w = imageSize.width * s, h = imageSize.height * s
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// Draws upright in the flipped (top-left origin) context.
    private static func draw(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: - ImageIO

    /// Oriented pixel size, read from the header without decoding.
    static func pixelSize(of url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// Decodes at most `maxPixel` on the long edge, orientation applied.
    static func downsample(_ url: URL, maxPixel: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixel)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.encode(url.lastPathComponent)
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw RenderError.encode(url.lastPathComponent) }
    }

    // MARK: - Filters

    static func apply(_ filter: PhotoFilter, to image: CGImage) -> CGImage {
        guard filter != .original else { return image }
        let input = CIImage(cgImage: image)
        let output: CIImage
        switch filter {
        case .original:
            return image
        case .mono:
            // Rich black and white: luminance with a gentle S-curve.
            output = input
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.08])
                .applyingFilter("CIToneCurve", parameters: curve([0, 0.01], [0.25, 0.22], [0.5, 0.5], [0.75, 0.79], [1, 1]))
        case .film:
            // Warm, faded blacks, soft highlight roll-off, fine grain.
            let graded = input
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0),
                                                                     "inputTargetNeutral": CIVector(x: 5700, y: -6)])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.9, kCIInputContrastKey: 1.0])
                .applyingFilter("CIToneCurve", parameters: curve([0, 0.06], [0.25, 0.26], [0.5, 0.52], [0.75, 0.77], [1, 0.96]))
            output = addGrain(to: graded, amount: 0.08)
        case .soft:
            // Lifted shadows, slightly brighter skin, a little less saturation.
            output = input
                .applyingFilter("CIToneCurve", parameters: curve([0, 0.035], [0.25, 0.3], [0.5, 0.56], [0.75, 0.8], [1, 0.99]))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.92, kCIInputContrastKey: 0.97])
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0),
                                                                     "inputTargetNeutral": CIVector(x: 6100, y: -3)])
        }
        return ciContext.createCGImage(output.cropped(to: input.extent), from: input.extent) ?? image
    }

    private static func curve(_ p0: [CGFloat], _ p1: [CGFloat], _ p2: [CGFloat], _ p3: [CGFloat], _ p4: [CGFloat]) -> [String: Any] {
        ["inputPoint0": CIVector(x: p0[0], y: p0[1]), "inputPoint1": CIVector(x: p1[0], y: p1[1]),
         "inputPoint2": CIVector(x: p2[0], y: p2[1]), "inputPoint3": CIVector(x: p3[0], y: p3[1]),
         "inputPoint4": CIVector(x: p4[0], y: p4[1])]
    }

    /// Monochrome noise soft-light blended over the image. One generator, no extra passes.
    private static func addGrain(to image: CIImage, amount: CGFloat) -> CIImage {
        // The generator emits values outside 0…1 (bright speckles) unless clamped.
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                         "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: amount, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: amount, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: amount, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - amount / 2, y: 0.5 - amount / 2, z: 0.5 - amount / 2, w: 1),
            ])
            .cropped(to: image.extent)
        return noise.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    // MARK: - Colour

    /// `#RRGGBB` or `#RRGGBBAA`.
    static func color(hex: String) -> CGColor? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let rgba = s.count == 6 ? (v << 8) | 0xFF : v
        func c(_ shift: UInt64) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
        return CGColor(colorSpace: sRGB, components: [c(24), c(16), c(8), c(0)])
    }

    private static func isDark(_ color: CGColor) -> Bool {
        guard let c = color.components, c.count >= 3 else { return false }
        return 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] < 0.5
    }
}
