import SwiftUI
import UIKit
import CoreText

// Baseline Seoul Editorial tokens. Owned by the design agent; keep names stable, refine values.

enum Palette {
    static let paper = Color(red: 0.965, green: 0.949, blue: 0.918)   // warm ivory
    static let paperDeep = Color(red: 0.925, green: 0.902, blue: 0.859)
    static let ink = Color(red: 0.067, green: 0.063, blue: 0.059)      // near-black
    static let inkSoft = Color(red: 0.067, green: 0.063, blue: 0.059).opacity(0.55)
    static let rule = Color(red: 0.067, green: 0.063, blue: 0.059).opacity(0.12)
    static let accent = Color(red: 0.851, green: 0.255, blue: 0.180)   // film-safelight red
}

enum Typo {
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black, design: .default) }
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .default) }
    static func body(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .regular, design: .default) }
    static func mono(_ size: CGFloat = 14) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}

enum Motion {
    static let screen = Animation.easeInOut(duration: 0.45)
    static var screenTransition: AnyTransition { .opacity }
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
}

enum FontRegistry {
    /// Registers every .ttf/.otf in the bundle so Info.plist UIAppFonts needn't be kept in sync.
    static func registerBundledFonts() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil) ?? [])
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }
}
