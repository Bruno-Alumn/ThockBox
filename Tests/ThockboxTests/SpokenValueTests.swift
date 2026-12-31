import AppKit
import XCTest
@testable import Thockbox

final class SpokenValueTests: XCTestCase {
    func testPercentages() {
        XCTAssertEqual(SpokenValue.percent(0.55), "55%")
        XCTAssertEqual(SpokenValue.percent(60, of: 150), "40%")
    }

    /// A -1...1 slider says which way and how far, not "50%" at the middle.
    func testDirections() {
        XCTAssertEqual(SpokenValue.direction(0, up: "brighter", down: "darker"), "Neutral")
        XCTAssertEqual(SpokenValue.direction(0.3, up: "brighter", down: "darker"), "30% brighter")
        XCTAssertEqual(SpokenValue.direction(-0.2, up: "higher", down: "lower"), "20% lower")
    }

    func testShortcutsAsWords() {
        XCTAssertEqual(Shortcut(keyCode: 40, flags: [.control, .command], key: "K").spoken, "Control Command K")
        XCTAssertEqual(Shortcut(keyCode: 49, flags: [.option, .command], key: "Space").spoken, "Option Command Space")
        XCTAssertEqual(Shortcut(keyCode: 123, flags: [.command], key: "←").spoken, "Command Left Arrow")
    }

    /// A punctuation key is named too. A comma or a period is a pause to a
    /// speaking voice, so ⌃⌘, came out as "Control Command" and no key.
    func testPunctuationKeysAreSpokenByName() {
        XCTAssertEqual(Shortcut(keyCode: 43, flags: [.control, .command], key: ",").spoken, "Control Command Comma")
        XCTAssertEqual(Shortcut(keyCode: 47, flags: [.control], key: ".").spoken, "Control Period")
        XCTAssertEqual(Shortcut(keyCode: 44, flags: [.option, .command], key: "/").spoken, "Option Command Slash")
        XCTAssertEqual(Shortcut(keyCode: 44, flags: [.control, .shift], key: "?").spoken, "Control Shift Question Mark")
        // Every key that types punctuation on a U.S. keyboard, with and
        // without Shift, has a name made of letters.
        for key in "`-=[]\\;',./~!@#$%^&*()_+{}|:\"<>?" {
            let spoken = Shortcut(keyCode: 0, flags: [.control], key: String(key)).spoken
            XCTAssertTrue(spoken.allSatisfy { $0.isLetter || $0 == " " }, "\(key) is spoken as \(spoken)")
            XCTAssertGreaterThan(spoken.count, "Control ".count, "\(key) has a name")
        }
    }

    /// The same for the keys of other layouts: § on a British keyboard, ´
    /// and ¨ on a German or a Nordic one, ¡ on a Spanish one, ¥ on a
    /// Japanese one. They went to the voice as they were. Each has a name
    /// in Unicode, and that is what's said.
    func testPunctuationOfOtherLayoutsIsSpokenByName() {
        let names = ["§": "Section Sign", "´": "Acute Accent", "¨": "Diaeresis", "¡": "Inverted Exclamation Mark",
                     "¥": "Yen Sign", "€": "Euro Sign", "£": "Pound Sign", "¿": "Inverted Question Mark", "°": "Degree Sign",
                     "«": "Left Pointing Double Angle Quotation Mark", "·": "Middle Dot", "¬": "Not Sign"]
        for (key, name) in names {
            XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control], key: key).spoken, "Control \(name)")
        }
        // The names already given stay as they were, and letters, digits
        // and keys with names of their own are said as they are.
        XCTAssertEqual(Shortcut(keyCode: 47, flags: [.control], key: ".").spoken, "Control Period")
        XCTAssertEqual(Shortcut(keyCode: 27, flags: [.control], key: "-").spoken, "Control Hyphen")
        for key in ["K", "Л", "ς", "ß", "5", "٣", "F12", "Space", "Enter", "Key 50", "あ", "ǅ", "ʷ", "Ⅷ", "²"] {
            XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control], key: key).spoken, "Control \(key)")
        }
    }

    func testWhereToGoIsSpokenWithCommas() {
        XCTAssertEqual(SpokenValue.path("Allow it in System Settings › Privacy & Security › Calendars."),
                       "Allow it in System Settings, Privacy & Security, Calendars.")
        XCTAssertEqual(SpokenValue.path("Connect headphones."), "Connect headphones.")
    }

    /// An accent with a width of its own, which the dead keys of many
    /// layouts type alone (ˇ on a Czech one, ˆ on a French one), and the
    /// apostrophe that is a letter on a Ukrainian one. To Unicode they
    /// are letters, so they went to the voice as they were, and it said
    /// nothing for them: "Control Command" and no key. The letters
    /// written small and high (ʷ), and the ones that lengthen a sound
    /// (ー), are still for the voice to read.
    func testAccentsWithAWidthOfTheirOwnAreSpokenByName() {
        let names = ["ˇ": "Caron", "ˆ": "Circumflex Accent", "ˉ": "Macron", "ˊ": "Acute Accent", "ˋ": "Grave Accent",
                     "ʼ": "Apostrophe", "ʻ": "Turned Comma", "ʹ": "Prime", "ˮ": "Double Apostrophe",
                     "˘": "Breve", "˙": "Dot Above", "˚": "Ring Above", "˛": "Ogonek", "˜": "Small Tilde",
                     "˝": "Double Acute Accent"]
        for (key, name) in names {
            XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control, .command], key: key).spoken, "Control Command \(name)")
        }
        for key in ["ʷ", "ʰ", "ー", "ـ", "ๆ", "々", "ː", "ˑ", "ˠ", "ˡ", "ˢ", "ˣ", "ˤ"] {
            XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control], key: key).spoken, "Control \(key)")
        }
    }
}
