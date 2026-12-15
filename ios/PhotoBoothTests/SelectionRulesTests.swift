import XCTest
@testable import Sajin

final class SelectionRulesTests: XCTestCase {
    func testToggleOrderLimitAndSwap() {
        var s: [Int] = []
        for id in [3, 1, 4, 5, 9] { s = SelectionRules.toggle(id, in: s, limit: 4) }
        XCTAssertEqual(s, [3, 1, 4, 5])                       // fifth pick ignored at the limit
        s = SelectionRules.toggle(1, in: s, limit: 4)
        XCTAssertEqual(s, [3, 4, 5])                          // deselect compacts later picks
        XCTAssertEqual(SelectionRules.swap(0, 2, in: s), [5, 4, 3])
        XCTAssertEqual(SelectionRules.swap(0, 7, in: s), s)   // out of range is a no-op
    }
}
