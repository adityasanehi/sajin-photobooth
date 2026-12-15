import SwiftUI
import UIKit
import CoreText

// Seoul Editorial tokens. Owned by the design agent; names are a contract (see DESIGN.md §Tokens).

enum Palette {
    static let paper = Color(hex: 0xF5F1E8)        // warm ivory, every guest screen background
    static let paperDeep = Color(hex: 0xEAE4D7)    // recessed areas: contact sheet bed, empty slots
    static let ink = Color(hex: 0x12110F)          // type, primary button, frames
    static let inkSoft = Color(hex: 0x12110F).opacity(0.64)  // secondary copy, ≈5.2:1 on paper (HIG: 4.5:1 ≤17 pt)
    static let rule = Color(hex: 0x12110F).opacity(0.14)     // hairlines, 1 pt
    static let accent = Color(hex: 0xD9412E)       // safelight red: selection order, REC, countdown 1
    /// Camera / darkroom surface. Use instead of pure black so the mirrored preview reads as a print.
    static let night = Color(hex: 0x0E0D0B)
    /// Text on `ink` / `night`.
    static let onInk = Color(hex: 0xF5F1E8)
    static let onInkSoft = Color(hex: 0xF5F1E8).opacity(0.6)
}

enum Typo {
    // Sizes are points at iPad 1180×820 landscape; portrait uses the same sizes except `hero` (≈ 0.9×).
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black, design: .default) }
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .default) }
    static func body(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .regular, design: .default) }
    /// Photographic numbering, step counters, film-edge text. DM Mono (OFL), falls back to SF Mono.
    static func mono(_ size: CGFloat = 14) -> Font { bundled("DMMono-Medium", size, fallback: .system(size: size, weight: .medium, design: .monospaced)) }
    /// Editorial accent: one or two words per screen, never body copy. Instrument Serif Italic (OFL).
    static func serif(_ size: CGFloat) -> Font { bundled("InstrumentSerif-Italic", size, fallback: .system(size: size, weight: .regular, design: .serif).italic()) }

    // Named scale (see DESIGN.md §Typography).
    static let hero = display(120)      // Welcome headline
    static let headline = display(72)   // screen headline ("Pick your strip.")
    static let countdown = display(360) // camera countdown numeral
    static let label = title(20)        // InkButton / TextAction labels
    static let caption = body(15)

    private static func bundled(_ name: String, _ size: CGFloat, fallback: Font) -> Font {
        UIFont(name: name, size: size) != nil ? .custom(name, fixedSize: size) : fallback
    }
}

/// 8 pt grid. Screen margins are `xl` landscape, `l` portrait.
enum Spacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 16
    static let m: CGFloat = 24
    static let l: CGFloat = 40
    static let xl: CGFloat = 64
    static let xxl: CGFloat = 96
}

/// Kiosk guests stand at arm's length; Apple's 44 pt minimum is too small here.
enum Touch {
    static let minimum: CGFloat = 64   // any tappable thing
    static let primary: CGFloat = 76   // primary ink bar height (InkButton)
    static let tile: CGFloat = 120     // smallest frame/photo tile edge
}

enum Motion {
    static let screen = Animation.easeInOut(duration: 0.45)
    /// Screen change: fade + 24 pt rise; fade only under Reduce Motion.
    static var screenTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 24))
    }
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Taps, selection, reorder. Settles in ~0.35 s without visible bounce.
    static let snap = Animation.spring(response: 0.35, dampingFraction: 0.86)
    /// Strip reveal, QR arrival. Slow and confident.
    static let reveal = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.8)   // ease-out-expo
    /// Countdown numeral: punch in from 1.25× then hold.
    static let tick = Animation.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.32)
    /// Shutter flash: in 0.06 s, out `flashOut`.
    static let flashIn = Animation.linear(duration: 0.06)
    static let flashOut = Animation.easeOut(duration: 0.5)
    /// Attract-loop drift for sample strips (Welcome). Disabled under Reduce Motion.
    static let drift = Animation.linear(duration: 40).repeatForever(autoreverses: false)

    /// Use for any non-essential animation: returns nil (instant) under Reduce Motion.
    static func gentle(_ animation: Animation) -> Animation? { reduceMotion ? nil : animation }
}

// MARK: - Primitives
// Buttons (InkButton, TextAction, PressScale), Eyebrow and Haptic live in GuestExperience/GuestShared.swift.

/// "02 / 06" with a short rule. `current` is 1-based.
struct StepIndicator: View {
    let current: Int
    var total: Int = 6
    var color: Color = Palette.ink
    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(String(format: "%02d", current)).foregroundColor(color)
            Rectangle().fill(color.opacity(0.3)).frame(width: 24, height: 1)
            Text(String(format: "%02d", total)).foregroundColor(color.opacity(0.45))
        }
        .font(Typo.mono(14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current) of \(total)")
    }
}

/// Film-rebate numbering, e.g. FilmEdge(frame: 3) → "▸ 3A   SAJIN 400   ▸ 4". Decorative.
struct FilmEdge: View {
    var frame: Int
    var stock = "SAJIN 400"
    var color: Color = Palette.accent
    var body: some View {
        Text("▸ \(frame)A   \(stock)   ▸ \(frame + 1)")
            .font(Typo.mono(11))
            .tracking(1.5)
            .foregroundColor(color.opacity(0.8))
            .lineLimit(1)
            .accessibilityHidden(true)
    }
}

/// Selection-order badge for the contact sheet: red circle, mono numeral. Empty when `order` is nil.
struct OrderBadge: View {
    let order: Int?
    var body: some View {
        ZStack {
            Circle().fill(order == nil ? Color.clear : Palette.accent)
            Circle().strokeBorder(order == nil ? Palette.onInk : Palette.accent, lineWidth: 2)
            if let order = order {
                Text("\(order)").font(Typo.mono(20)).foregroundColor(Palette.onInk)
            }
        }
        .frame(width: 40, height: 40)
        .animation(Motion.snap, value: order)
    }
}

/// 1 pt hairline.
struct Hairline: View {
    var color: Color = Palette.rule
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum FontRegistry {
    /// Registers every .ttf/.otf in the bundle so Info.plist UIAppFonts needn't be kept in sync.
    static func registerBundledFonts() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil) ?? [])
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }
}
