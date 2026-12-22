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
}
