import XCTest
import UIKit
@testable import Sajin

final class DesignSystemTests: XCTestCase {
    /// Typo.mono / Typo.serif silently fall back to system fonts if these names stop resolving.
    func testBundledFontsRegisterUnderExpectedNames() {
        FontRegistry.registerBundledFonts()
        XCTAssertNotNil(UIFont(name: "DMMono-Medium", size: 12))
        XCTAssertNotNil(UIFont(name: "InstrumentSerif-Italic", size: 12))
    }
}
