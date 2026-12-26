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
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 987, wordsPerMinute: 62),
                       "ThockBox, sounds on, \(987.formatted()) keystrokes today, \(62.formatted()) words per minute")
        // As much of the count as is shown: "1.2K" is about 1,200. What's
        // shown is given here: a language that writes its thousands out
        // shows 1234, and the count is then said as it is.
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 1_234, wordsPerMinute: nil, shown: "1.2K"),
                       "ThockBox, sounds on, about \(1_200.formatted()) keystrokes today")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 1_200, wordsPerMinute: nil, shown: "1.2K"),
                       "ThockBox, sounds on, about \(1_200.formatted()) keystrokes today", "the same at 1,200 itself")
        XCTAssertEqual(MenuBarText.spoken(name: "ThockBox, sounds off or muted", today: 1, wordsPerMinute: nil),
                       "ThockBox, sounds off or muted, \(1.formatted()) keystroke today")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: nil, wordsPerMinute: 1),
                       "ThockBox, sounds on, \(1.formatted()) word per minute")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 0, wordsPerMinute: nil),
                       "ThockBox, sounds on, \(0.formatted()) keystrokes today")
        XCTAssertEqual(MenuBarText.spoken(name: on, today: nil, wordsPerMinute: nil), on, "no speed yet")
        // As a number, not as it's shown: "1.2M" is read out letter by letter.
        XCTAssertEqual(MenuBarText.spoken(name: on, today: 1_234_567, wordsPerMinute: nil, shown: "1.2M"),
                       "ThockBox, sounds on, about \(1_200_000.formatted()) keystrokes today")
        XCTAssertDigitsOfTheRegion(MenuBarText.spoken(name: "", today: 12, wordsPerMinute: 62))
    }

    /// The item's name changes when the text beside its icon does, and not
    /// between. With the count in full it changed twice a second while
    /// you typed, for an item that looked the same: "1.2K" all the while.
    func testTheSpokenCountChangesWhenTheShownOneDoes() {
        XCTAssertEqual([999, 1_000, 1_049, 1_050, 1_051, 1_150, 1_250, 9_949, 9_950, 10_500, 10_501, 11_500,
                        99_499, 99_500, 999_499, 999_500, 1_050_000, 1_234_567, 12_345_678, -5].map(MenuBarText.shownCount),
                       [999, 1_000, 1_000, 1_000, 1_100, 1_200, 1_200, 9_900, 10_000, 10_000, 11_000, 12_000,
                        99_000, 100_000, 999_000, 1_000_000, 1_000_000, 1_200_000, 12_000_000, -5])
        // Past the T it's "1,234T", and so on up to the most a count can
        // be, which has no number past it to round up to.
        XCTAssertEqual(MenuBarText.shownCount(999_499_999_999_999), 999_000_000_000_000)
        XCTAssertEqual(MenuBarText.shownCount(1_234_499_999_999_999), 1_234_000_000_000_000)
        XCTAssertEqual(MenuBarText.shownCount(1_234_500_000_000_001), 1_235_000_000_000_000)
        XCTAssertEqual(MenuBarText.shownCount(.max), 9_223_372_000_000_000_000)

        // Against the text itself, as it's written in English, at every
        // count a day comes to and around the first million.
        let english = IntegerFormatStyle<Int>.number.notation(.compactName).locale(Locale(identifier: "en_US"))
        var text = 0.formatted(english), count = MenuBarText.shownCount(0)
        var apart: [Int] = []
        let large = Array(stride(from: 999_999_000_000_000, through: 1_000_003_000_000_000, by: 250_000_000_000))
            + Array(stride(from: 1_233_000_000_000_000, through: 1_236_000_000_000_000, by: 250_000_000_000))
        for typed in Array(1...120_000) + Array(990_000...1_060_000) + large {
            let nextText = typed.formatted(english), nextCount = MenuBarText.shownCount(typed)
            if (nextText != text) != (nextCount != count) { apart.append(typed) }
            (text, count) = (nextText, nextCount)
        }
        XCTAssertEqual(apart, [], "counts where one changed and the other didn't")
    }

    /// "About" is for a count the text beside the icon cuts short. Where
    /// it's written out (in German up to a million, in Japanese up to ten
    /// thousand, and below a thousand anywhere) the count is said as it is.
    func testACountWrittenOutIsSaidAsItIs() {
        func shown(_ count: Int, _ language: String) -> String {
            count.formatted(.number.notation(.compactName).locale(Locale(identifier: language)))
        }
        for (count, language) in [(999, "en_US"), (1_234, "de_DE"), (12_345, "de_DE"), (123_456, "de_DE"),
                                  (1_234, "ja_JP"), (999, "ar_EG"), (0, "en_US")] {
            XCTAssertTrue(MenuBarText.showsEveryDigit(of: count, in: shown(count, language)),
                          "\(shown(count, language)) in \(language)")
        }
        for (count, language) in [(1_234, "en_US"), (1_000, "en_US"), (1_234_567, "de_DE"), (12_345, "ja_JP"),
                                  (1_234, "es_ES"), (1_234, "ar_EG"), (123_456, "hi_IN")] {
            XCTAssertFalse(MenuBarText.showsEveryDigit(of: count, in: shown(count, language)),
                           "\(shown(count, language)) in \(language)")
        }
        XCTAssertFalse(MenuBarText.showsEveryDigit(of: 1_234, in: ""))
        XCTAssertFalse(MenuBarText.showsEveryDigit(of: 1_234, in: "4321"), "the same digits in another order")

        // What's said goes by what's shown, in this Mac's own language.
        let text = MenuBarText.text(today: 1_234, wordsPerMinute: nil)
        let said = MenuBarText.spoken(name: "ThockBox", today: 1_234, wordsPerMinute: nil)
        XCTAssertEqual(said.contains("about"), !MenuBarText.showsEveryDigit(of: 1_234, in: text))
        XCTAssertEqual(MenuBarText.spoken(name: "ThockBox", today: 1_234, wordsPerMinute: nil, shown: "1234"),
                       "ThockBox, \(1_234.formatted()) keystrokes today")
        XCTAssertEqual(MenuBarText.spoken(name: "ThockBox", today: 1_234, wordsPerMinute: nil, shown: "1.2K"),
                       "ThockBox, about \(1_200.formatted()) keystrokes today")
    }

    /// The count and the speed are written in the same digits. The count
    /// followed the region and the speed didn't: "١٢ · 62 wpm".
    func testCountAndSpeedAreInTheSameDigits() {
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: 12, wordsPerMinute: 62))
        XCTAssertDigitsOfTheRegion(MenuBarText.text(today: nil, wordsPerMinute: 62))
    }
}
