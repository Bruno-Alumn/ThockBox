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
        let english = IntegerFormatStyle<Int>.number.notation(.compactName).locale(Locale(identifier: "en_US"))
        func shownCount(_ count: Int) -> Int { MenuBarText.shownCount(count, in: count.formatted(english)) }
        XCTAssertEqual([999, 1_000, 1_049, 1_050, 1_051, 1_150, 1_250, 9_949, 9_950, 10_500, 10_501, 11_500,
                        99_499, 99_500, 999_499, 999_500, 1_050_000, 1_234_567, 12_345_678, -5].map(shownCount),
                       [999, 1_000, 1_000, 1_000, 1_100, 1_200, 1_200, 9_900, 10_000, 10_000, 11_000, 12_000,
                        99_000, 100_000, 999_000, 1_000_000, 1_000_000, 1_200_000, 12_000_000, -5])
        // Past the T it's "1,234T", and so on up to the most a count can
        // be, which has no number past it to round up to.
        XCTAssertEqual(shownCount(999_499_999_999_999), 999_000_000_000_000)
        XCTAssertEqual(shownCount(1_234_499_999_999_999), 1_234_000_000_000_000)
        XCTAssertEqual(shownCount(1_234_500_000_000_001), 1_235_000_000_000_000)
        XCTAssertEqual(shownCount(.max), 9_223_372_000_000_000_000)

        // Against the text itself, as it's written in English, at every
        // count a day comes to and around the first million.
        var text = 0.formatted(english), count = shownCount(0)
        var apart: [Int] = []
        let large = Array(stride(from: 999_999_000_000_000, through: 1_000_003_000_000_000, by: 250_000_000_000))
            + Array(stride(from: 1_233_000_000_000_000, through: 1_236_000_000_000_000, by: 250_000_000_000))
        for typed in Array(1...120_000) + Array(990_000...1_060_000) + large {
            let nextText = typed.formatted(english), nextCount = shownCount(typed)
            if (nextText != text) != (nextCount != count) { apart.append(typed) }
            (text, count) = (nextText, nextCount)
        }
        XCTAssertEqual(apart, [], "counts where one changed and the other didn't")
    }

    /// As much of the count as is shown, however it's shown. ThockBox
    /// speaks English, and writes a count the way the region does: with
    /// India's, 123,456 is "1.2L" (lakhs) and was said as "about 123,000",
    /// a digit more than is there to see. Read from the text, it holds
    /// for what other languages write as well: Japanese counts in ten
    /// thousands, where "12万" would have been said the same way.
    func testTheSpokenCountIsAsMuchAsIsShownInAnyLanguage() {
        func said(_ count: Int, _ shown: String) -> String {
            MenuBarText.spoken(name: "ThockBox", today: count, wordsPerMinute: nil, shown: shown)
        }
        func about(_ count: Int) -> String { "ThockBox, about \(count.formatted()) keystrokes today" }
        XCTAssertEqual(said(123_456, "1.2L"), about(120_000))
        XCTAssertEqual(said(123_456_789, "12Cr"), about(120_000_000))
        // Texts of the kind other languages write; what each really
        // writes on this Mac is gone through below.
        XCTAssertEqual(said(12_345, "1.2万"), about(12_000))
        XCTAssertEqual(said(123_456, "12万"), about(120_000))
        XCTAssertEqual(said(1_234_567, "123万"), about(1_230_000))
        XCTAssertEqual(said(123_456_789, "1.2億"), about(120_000_000))
        XCTAssertEqual(said(1_234, "1.2 हज़ार"), about(1_200))
        XCTAssertEqual(said(123_456, "1.2\u{A0}लाख"), about(120_000))
        XCTAssertEqual(said(12_345_678, "1.2 क॰"), about(12_000_000))
        XCTAssertEqual(said(1_234_567, "1,2 Mio."), about(1_200_000))
        XCTAssertEqual(said(1_234, "١٫٢ ألف"), about(1_200))
        XCTAssertEqual(said(999_500, "1M"), about(1_000_000))
        XCTAssertEqual(said(1_234_500_000_000_001, "1,235T"), about(1_235_000_000_000_000))
        XCTAssertEqual(said(.max, "9,223,372T"), about(9_223_372_000_000_000_000))
        // A text with no number in it says nothing about the count.
        XCTAssertEqual(said(1_234, "many"), about(1_234))
        XCTAssertEqual(said(1_234, "0K"), about(1_234))
        XCTAssertEqual(said(1_234, "99999999999999999999K"), about(1_234), "more digits than a count has")
        // Digits that aren't decimal digits to Unicode: the Han ones a
        // region can be set to write. The whole count was said, and said
        // anew at every key, under a text that stayed as it was.
        XCTAssertEqual(said(12_345, "一二K"), about(12_000))
        XCTAssertEqual(said(12_346, "一二K"), about(12_000))
        XCTAssertEqual(said(1_050_000, "一〇五万"), about(1_050_000))
        XCTAssertTrue(MenuBarText.showsEveryDigit(of: 1_234, in: "一二三四"))
        XCTAssertFalse(MenuBarText.showsEveryDigit(of: 1_234, in: "一二K"))
        XCTAssertTrue(MenuBarText.showsEveryDigit(of: 1, in: "1½"), "a half is no digit")
        // Nor is what only has a digit's value: a number written small
        // or in a ring, a Roman numeral, the numerals of a cheque.
        for other in ["²", "①", "Ⅷ", "⑴", "壹", "貳", "零", "₃"] {
            XCTAssertTrue(MenuBarText.showsEveryDigit(of: 12, in: "12" + other), other)
            XCTAssertEqual(MenuBarText.shownCount(1_234, in: "1.2K" + other), 1_200, other)
        }
        XCTAssertEqual(MenuBarText.shownCount(1_234, in: "一.二K"), 1_200)
        XCTAssertEqual(MenuBarText.shownCount(1_234, in: "〇一.二K"), 1_200)
        XCTAssertEqual(MenuBarText.shownCount(1_234, in: "١٫٢K"), 1_200, "a region's own digits")

        for language in ["en_US", "ja_JP", "hi_IN", "de_DE", "ar_EG", "zh_CN", "ko_KR", "fr_FR", "en_IN", "en_US@numbers=hanidec",
                         "gu_IN", "my_MM"] {
            let style = IntegerFormatStyle<Int>.number.notation(.compactName).locale(Locale(identifier: language))
            var apart: [Int] = [], far: [Int] = []
            var text = 0.formatted(style), count = 0
            let counts = Array(stride(from: 1, through: 130_000, by: 7)) + Array(stride(from: 990_000, through: 1_060_000, by: 13))
                + [1_234_567, 12_345_678, 123_456_789, 1_234_567_890, 999_499_999_999_999, 1_234_500_000_000_001, .max - 1, .max]
            for typed in counts {
                let nextText = typed.formatted(style)
                let nextCount = MenuBarText.showsEveryDigit(of: typed, in: nextText) ? typed : MenuBarText.shownCount(typed, in: nextText)
                // Said anew when the text changes, and never while it stays.
                if nextText == text, nextCount != count, !MenuBarText.showsEveryDigit(of: typed, in: nextText) { apart.append(typed) }
                // And never further from the count than a text of two digits is.
                if abs(Double(nextCount) - Double(typed)) > Double(typed) * 0.051 { far.append(typed) }
                (text, count) = (nextText, nextCount)
            }
            XCTAssertEqual(apart.prefix(5), [], "\(language): the text stayed and the count said changed")
            XCTAssertEqual(far.prefix(5), [], "\(language): said further from the count than its text is")
        }
        // A text rounded up past the most a count can be stands for no
        // count there is: the most one can be is said, not a tenth of it.
        XCTAssertEqual(MenuBarText.shownCount(.max, in: "92,234 જલધિ"), .max)
        XCTAssertEqual(MenuBarText.shownCount(.max - 1_000, in: "92,234 જલધિ"), .max)
        XCTAssertEqual(MenuBarText.shownCount(.max, in: "9,223,372T"), 9_223_372_000_000_000_000)
        XCTAssertEqual(MenuBarText.shownCount(.max, in: "9.2Qi"), 9_200_000_000_000_000_000)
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
