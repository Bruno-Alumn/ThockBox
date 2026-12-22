import XCTest
@testable import Thockbox

final class MenuBarTextTests: XCTestCase {
    func testTextBesideTheIcon() {
        XCTAssertEqual(MenuBarText.text(today: 1_234, wordsPerMinute: nil), 1_234.formatted(.number.notation(.compactName)))
        XCTAssertEqual(MenuBarText.text(today: nil, wordsPerMinute: 62), 62.formatted() + " wpm")
        // Both in the Mac's own digits, as above: "١٢" and "٦٢" where the region is set to Arabic.
        XCTAssertEqual(MenuBarText.text(today: 12, wordsPerMinute: 62),
                       12.formatted(.number.notation(.compactName)) + " · " + 62.formatted() + " wpm")
        XCTAssertEqual(MenuBarText.text(today: nil, wordsPerMinute: nil), "", "no speed yet: just the icon")
    }

    /// The count and the speed are written in the same digits. The count
    /// followed the region and the speed didn't: "١٢ · 62 wpm".
    func testCountAndSpeedAreInTheSameDigits() {
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: 12, wordsPerMinute: 62))
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: nil, wordsPerMinute: 62))
    }
}
