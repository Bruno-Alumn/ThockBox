import XCTest
@testable import Thockbox

@MainActor
final class MenuStatsItemTests: XCTestCase {
    func testText() {
        XCTAssertEqual(MenuStatsItem.text(today: 0, wordsPerMinute: nil), "Today: no typing yet")
        XCTAssertEqual(MenuStatsItem.text(today: 1, wordsPerMinute: nil), "Today: \(1.formatted()) key")
        XCTAssertEqual(MenuStatsItem.text(today: 6850, wordsPerMinute: 62),
                       "Today: \(6850.formatted()) keys · \(62.formatted()) wpm")
    }

    /// One key, many keys and the speed are all written in the region's
    /// digits. Only the count of many keys was: "Today: ٦٬٨٥٠ keys · 62 wpm",
    /// and "Today: 1 key" on the same line a moment earlier.
    func testEveryNumberIsInTheSameDigits() {
        XCTAssertDigitsOfTheRegion(MenuStatsItem.text(today: 1, wordsPerMinute: nil))
        XCTAssertDigitsOfTheRegion(MenuStatsItem.text(today: 6850, wordsPerMinute: 62))
    }
}
