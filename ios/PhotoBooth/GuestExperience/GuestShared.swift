import SwiftUI
import UIKit
import ImageIO

// Small pieces shared by the guest screens. Visual tokens come from DesignSystem.

enum GuestImages {
    private static let cache = NSCache<NSString, UIImage>()

    /// ImageIO downsample: never decodes the full-resolution bitmap. Safe off the main thread.
    static func downsample(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        let key = "\(url.path)#\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key)
        return image
    }

    static func color(hex: String) -> Color {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let v = UInt64(s, radix: 16), s.count == 6 || s.count == 8 else { return .white }
        let rgba = s.count == 6 ? (v << 8) | 0xFF : v
        return Color(.sRGB,
                     red: Double((rgba >> 24) & 0xFF) / 255, green: Double((rgba >> 16) & 0xFF) / 255,
                     blue: Double((rgba >> 8) & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
    }
}

/// A downsampled photo, decoded off the main thread, aspect-filled into whatever box it is given.
struct GuestPhoto: View {
    let url: URL?
    var maxPixel: CGFloat = 600
    @State private var image: UIImage?

    var body: some View {
        Rectangle().fill(Palette.paperDeep)
            .overlay(image.map { Image(uiImage: $0).resizable().scaledToFill() })
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                let px = maxPixel
                image = await Task.detached(priority: .userInitiated) { GuestImages.downsample(url, maxPixel: px) }.value
            }
    }
}

/// Live strip preview: debounced, rendered off the main thread by the Compositor.
/// `failed` lets screens fall back to `FrameSketch` so the guest always sees their photos.
@MainActor
final class StripRenderer: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var failed = false
    private var task: Task<Void, Never>?

    func render(frame: FrameDefinition, urls: [URL], filter: PhotoFilter, height: CGFloat, debounce: Double = 0.15) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(debounce * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try? Compositor.renderPreview(frame: frame, photoURLs: urls, filter: filter, targetHeight: height)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let result { self.image = result }
            self.failed = result == nil
        }
    }
}

/// SwiftUI layout of a frame (background, photos in slots, overlay). Used when the compositor can't render.
struct FrameSketch: View {
    let frame: FrameDefinition
    let urls: [URL]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GuestImages.color(hex: frame.background)
                ForEach(Array(frame.slots.enumerated()), id: \.offset) { i, slot in
                    let r = slot.rect(in: geo.size)
                    let index = slot.photoIndex ?? i
                    GuestPhoto(url: index < urls.count ? urls[index] : nil, maxPixel: 400)
                        .frame(width: r.width, height: r.height)
                        .rotationEffect(.degrees(slot.rotation))
                        .offset(x: r.minX, y: r.minY)
                }
                if let overlay = frame.assetURL(frame.overlay) {
                    GuestOverlay(url: overlay).frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .aspectRatio(frame.aspectRatio, contentMode: .fit)
    }
}

private struct GuestOverlay: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Color.clear
            .overlay(image.map { Image(uiImage: $0).resizable() })
            .task(id: url) {
                image = await Task.detached { GuestImages.downsample(url, maxPixel: 1200) }.value
            }
    }
}

/// A strip: the rendered image when available, else the SwiftUI sketch. Hairline edge, no shadow (A8X).
struct StripView: View {
    let frame: FrameDefinition
    let image: UIImage?
    var urls: [URL] = []

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                FrameSketch(frame: frame, urls: urls)
            }
        }
        .overlay(Rectangle().stroke(Palette.ink.opacity(0.08), lineWidth: 1))
    }
}

/// Primary action: a full-bleed ink bar with an arrow. ≥ 72pt tall.
struct InkButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: { Haptic.confirm(); action() }) {
            HStack {
                Text(title).font(Typo.label)
                Spacer(minLength: 24)
                Text("→").font(Typo.title(30))
            }
            .padding(.horizontal, 28)
            .frame(minHeight: Touch.primary)
            .foregroundColor(Palette.paper)
            .background(enabled ? Palette.ink : Palette.ink.opacity(0.18))
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
    }
}

/// Secondary action: underlined text with a 60pt hit area.
struct TextAction: View {
    let title: String
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: { Haptic.tap(); action() }) {
            HStack(spacing: 10) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 18, weight: .bold)) }
                Text(title).font(Typo.label).underline(true, color: Palette.ink.opacity(0.35))
            }
            .foregroundColor(Palette.ink)
            .frame(minHeight: Touch.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Mono eyebrow like a contact-sheet margin: "02 — CHOOSE A FRAME".
struct Eyebrow: View {
    var step: Int?
    let text: String
    var color: Color = Palette.ink
    var body: some View {
        HStack(spacing: 10) {
            if let step {
                Text(String(format: "%02d", step)).foregroundColor(Palette.accent)
                Rectangle().fill(color).frame(width: 28, height: 1.5).padding(.horizontal, 2)
            }
            Text(text.uppercased()).kerning(1.5).foregroundColor(color)
        }
        .font(Typo.mono(15))
        .accessibilityElement(children: .combine)
    }
}

/// Editorial headline: black display type with the last word set in the serif italic accent ("Pick your *strip.*").
/// One Text per line so leading can be tighter than the font's (iOS 15 has no negative lineSpacing).
struct Headline: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: -size * 0.16) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                styled(line, accentLastWord: i == lines.count - 1)
                    .lineLimit(1).minimumScaleFactor(0.4)
            }
        }
        .foregroundColor(Palette.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.replacingOccurrences(of: "\n", with: " "))
        .accessibilityAddTraits(.isHeader)
    }

    private func styled(_ line: String, accentLastWord: Bool) -> Text {
        let plain = Text(line).font(Typo.display(size)).kerning(-size * 0.03)
        guard accentLastWord, let cut = line.lastIndex(of: " ") else {
            return accentLastWord && !line.contains(" ") && text.contains("\n")
                ? Text(line).font(Typo.serif(size * 1.12)) : plain
        }
        return Text(line[...cut]).font(Typo.display(size)).kerning(-size * 0.03)
            + Text(line[line.index(after: cut)...]).font(Typo.serif(size * 1.12))
    }
}

/// Number words for headlines ("Pick four.").
func spelled(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .spellOut
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}

enum Haptic {
    static func tap() { UISelectionFeedbackGenerator().selectionChanged() }
    static func confirm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

extension GeometryProxy {
    var isLandscape: Bool { size.width > size.height }
}
