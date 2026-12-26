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

    /// What VoiceOver calls the item when there's text beside the icon:
    /// the icon's own name first, then the numbers with what they count.
    /// It was called by the text alone, "1.2K".
    func testTheItemsSpokenNameWithTextBesideTheIcon() {
        let on = "ThockBox, sounds on"
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 1_234, wordsPerMinute: 62),
                       "ThockBox, sounds on, \(1_234.formatted()) keystrokes today, \(62.formatted()) words per minute")
        XCTAssertEqual(MenuBarText.spoken(name: "ThockBox, sounds off or muted", today: 1, wordsPerMinute: nil),
                       "ThockBox, sounds off or muted, \(1.formatted()) keystroke today")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: nil, wordsPerMinute: 1), "ThockBox, sounds on, 1 word per minute")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 0, wordsPerMinute: nil),
                       "ThockBox, sounds on, \(0.formatted()) keystrokes today")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: nil, wordsPerMinute: nil), on, "no speed yet")
        // In full, not as it's shown: "1.2K" is read out letter by letter.
        XCTAssertFalse(MenuBarText.spoken(name: on, today: 1_234_567, wordsPerMinute: nil).contains("M"))
        XCTAssertDigitsOfTheRegion(MenuBarText.spoken(name: "", today: 12, wordsPerMinute: 62))
    }

    /// The count and the speed are written in the same digits. The count
    /// followed the region and the speed didn't: "١٢ · 62 wpm".
    func testCountAndSpeedAreInTheSameDigits() {
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: 12, wordsPerMinute: 62))
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: nil, wordsPerMinute: 62))
    }
}
