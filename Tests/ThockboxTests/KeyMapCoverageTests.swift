import Carbon.HIToolbox
import XCTest
@testable import Thockbox

/// Every key a Mac keyboard has, by the name macOS gives its key code: which
/// sound it plays and where on the board it sounds from. The table in
/// KeyMap is all numbers, and one mistyped is a key that sounds like another
/// row or from the wrong side.
final class KeyMapCoverageTests: XCTestCase {
    private func info(_ code: Int) -> Thockbox.KeyMap.KeyInfo { Thockbox.KeyMap.info(for: UInt16(code), iso: false) }

    /// The five rows of an ANSI keyboard, left to right.
    private let rows: [(KeyClass, [Int])] = [
        (.row0, [kVK_Escape, kVK_ANSI_Grave, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0, kVK_ANSI_Minus, kVK_ANSI_Equal]),
        (.row1, [kVK_Tab, kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_T, kVK_ANSI_Y, kVK_ANSI_U,
                 kVK_ANSI_I, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket,
                 kVK_ANSI_Backslash]),
        (.row2, [kVK_CapsLock, kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
                 kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_Semicolon, kVK_ANSI_Quote]),
        (.row3, [kVK_Shift, kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_B, kVK_ANSI_N,
                 kVK_ANSI_M, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash, kVK_RightShift]),
        (.row4, [kVK_Function, kVK_Control, kVK_Option, kVK_Command, kVK_RightCommand, kVK_RightOption,
                 kVK_RightControl, kVK_LeftArrow, kVK_DownArrow, kVK_UpArrow, kVK_RightArrow]),
    ]

    private let functionRow = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                               kVK_F11, kVK_F12]
    /// On a keyboard with a number pad, right of F12: over the navigation
    /// keys and the pad.
    private let farFunctionKeys = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private let navigation = [kVK_Help, kVK_Home, kVK_PageUp, kVK_End, kVK_PageDown]
    private let numberPad = [kVK_ANSI_KeypadClear, kVK_ANSI_KeypadEquals, kVK_ANSI_KeypadDivide,
                             kVK_ANSI_KeypadMultiply, kVK_ANSI_KeypadMinus, kVK_ANSI_KeypadPlus,
                             kVK_ANSI_KeypadDecimal, kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2,
                             kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6,
                             kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]

    /// Each key of the five rows plays its row's sound, from a place that
    /// moves from the left edge to the right edge along the row.
    func testEveryKeyOfTheFiveRowsPlaysItsRowFromItsPlace() {
        for (row, codes) in rows {
            XCTAssertEqual(codes.map { info($0).keyClass }, Array(repeating: row, count: codes.count), "\(row)")
            let places = codes.map { info($0).x }
            XCTAssertEqual(places, places.sorted(), "\(row) runs left to right")
            XCTAssertEqual(Set(places).count, codes.count, "\(row): each key has its own place")
            XCTAssertEqual(places.first, 0, "\(row) starts at the left edge")
            XCTAssertEqual(places.last, 1, "\(row) ends at the right edge")
        }
    }

    /// Space, Return, Enter and the two delete keys have sounds of their
    /// own, the space bar in the middle and the others at the right.
    func testTheLargeKeysHaveTheirOwnSounds() {
        XCTAssertEqual(info(kVK_Space).keyClass, .space)
        XCTAssertEqual(info(kVK_Space).x, 0.5)
        XCTAssertEqual(info(kVK_Return).keyClass, .enter)
        XCTAssertEqual(info(kVK_ANSI_KeypadEnter).keyClass, .enter)
        XCTAssertEqual(info(kVK_Delete).keyClass, .backspace)
        XCTAssertEqual(info(kVK_ForwardDelete).keyClass, .backspace)
        for code in [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Delete, kVK_ForwardDelete] {
            XCTAssertGreaterThanOrEqual(info(code).x, 0.9, "\(code) is at the right")
        }
    }

    /// The whole function row plays the top row's sound: F1 to F12 from
    /// left to right, and F13 to F20 from the right, where they sit on a
    /// keyboard with a number pad. F13 to F20 used to be left out of the
    /// table, and played a different sound from the middle.
    func testTheWholeFunctionRowPlaysTheTopRowsSound() {
        XCTAssertEqual((functionRow + farFunctionKeys).map { info($0).keyClass },
                       Array(repeating: .row0, count: 20))
        let places = functionRow.map { info($0).x }
        XCTAssertEqual(places, places.sorted())
        XCTAssertEqual(Set(places).count, 12)
        XCTAssertEqual([places.first, places.last], [0, 1])
        XCTAssertEqual(farFunctionKeys.map { info($0).x }, Array(repeating: 1, count: 8))
    }

    /// The navigation keys and the number pad are at the far right.
    func testNavigationKeysAndTheNumberPadSoundFromTheRight() {
        XCTAssertEqual(navigation.map { info($0).keyClass }, Array(repeating: .row1, count: navigation.count))
        XCTAssertEqual(numberPad.map { info($0).keyClass }, Array(repeating: .row2, count: numberPad.count))
        XCTAssertEqual((navigation + numberPad).map { info($0).x },
                       Array(repeating: 1, count: navigation.count + numberPad.count))
    }

    /// The extra keys of ISO keyboards (most of Europe) and JIS keyboards
    /// (Japan) play like their neighbours. Key code 50 is two keys: ` at
    /// the left of the number row on ANSI, and the key between left Shift
    /// and Z on ISO, which reports its § key as 10.
    func testTheExtraKeysOfISOAndJISKeyboards() {
        let section = Thockbox.KeyMap.info(for: UInt16(kVK_ISO_Section))
        XCTAssertEqual(section.keyClass, .row0)
        XCTAssertEqual(section.x, 0)
        let besideShift = Thockbox.KeyMap.info(for: UInt16(kVK_ANSI_Grave), iso: true)
        XCTAssertEqual(besideShift.keyClass, .row3)
        XCTAssertGreaterThan(besideShift.x, info(kVK_Shift).x, "right of left Shift")
        XCTAssertLessThan(besideShift.x, info(kVK_ANSI_Z).x, "left of Z")
        XCTAssertEqual(info(kVK_ANSI_Grave).keyClass, .row0, "on ANSI")
        // Asked without saying which keyboard, it's one of the two.
        XCTAssertTrue([.row0, .row3].contains(Thockbox.KeyMap.info(for: UInt16(kVK_ANSI_Grave)).keyClass))

        XCTAssertEqual(info(kVK_JIS_Yen).keyClass, .row0)
        XCTAssertGreaterThan(info(kVK_JIS_Yen).x, info(kVK_ANSI_Minus).x, "¥ is at the right of the number row")
        XCTAssertEqual(info(kVK_JIS_Underscore).keyClass, .row3)
        XCTAssertGreaterThan(info(kVK_JIS_Underscore).x, info(kVK_ANSI_Slash).x, "_ is right of /")
        XCTAssertEqual(info(kVK_JIS_Eisu).keyClass, .row4)
        XCTAssertEqual(info(kVK_JIS_Kana).keyClass, .row4)
        XCTAssertLessThan(info(kVK_JIS_Eisu).x, 0.5, "英数 is left of the space bar")
        XCTAssertGreaterThan(info(kVK_JIS_Kana).x, 0.5, "かな is right of it")
        XCTAssertEqual(info(kVK_JIS_KeypadComma).keyClass, .row2)
        XCTAssertEqual(info(kVK_JIS_KeypadComma).x, 1)
    }

    /// No key of a Mac keyboard is left to the sound for keys ThockBox
    /// doesn't know: each has a row, or a sound of its own.
    func testNoKeyOfAMacKeyboardIsUnknown() {
        let all = rows.flatMap(\.1) + functionRow + farFunctionKeys + navigation + numberPad
            + [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Delete, kVK_ForwardDelete, kVK_ISO_Section,
               kVK_JIS_Yen, kVK_JIS_Underscore, kVK_JIS_Eisu, kVK_JIS_Kana, kVK_JIS_KeypadComma]
        XCTAssertEqual(Set(all).count, all.count, "each key listed once")
        XCTAssertEqual(all.count, 116)
        for code in all {
            XCTAssertNotEqual(info(code).keyClass, .default, "key code \(code)")
        }
    }

    /// A key code no Mac keyboard sends plays the set's default sound from
    /// the middle: the menu key of a PC keyboard, the old codes for the
    /// volume keys, and numbers that are no key at all.
    func testAKeyCodeNoMacKeyboardSendsPlaysTheDefaultSoundFromTheMiddle() {
        for code in [kVK_ContextualMenu, kVK_VolumeUp, kVK_VolumeDown, kVK_Mute, 52, 66, 108, 127, 128, 200, 999,
                     Int(UInt16.max)] {
            XCTAssertEqual(info(code).keyClass, .default, "\(code)")
            XCTAssertEqual(info(code).x, 0.5, "\(code)")
        }
        // Whichever keyboard is attached, every number is answered.
        for code in UInt16.min...UInt16.max {
            XCTAssertTrue((0...1).contains(Thockbox.KeyMap.info(for: code).x), "\(code)")
        }
    }

    /// "Mute modifier keys" silences these ten and no others.
    func testTheModifierKeysAreTheTenModifiers() {
        XCTAssertEqual(Thockbox.KeyMap.modifierKeycodes,
                       Set([kVK_Shift, kVK_RightShift, kVK_Control, kVK_RightControl, kVK_Option, kVK_RightOption,
                            kVK_Command, kVK_RightCommand, kVK_CapsLock, kVK_Function].map(UInt16.init)))
    }

    /// "Function keys audible" off silences F1 to F20 and no others.
    func testTheFunctionKeysAreF1ToF20() {
        XCTAssertEqual(Thockbox.KeyMap.functionKeycodes, Set((functionRow + farFunctionKeys).map(UInt16.init)))
    }

    /// The ding plays on Return and on the number pad's Enter.
    func testTheDingKeysAreReturnAndEnter() {
        XCTAssertEqual(Thockbox.KeyMap.returnKeycodes, Set([kVK_Return, kVK_ANSI_KeypadEnter].map(UInt16.init)))
    }
}
