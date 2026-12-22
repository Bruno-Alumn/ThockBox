import AppKit
import XCTest
@testable import Thockbox

final class ShortcutTests: XCTestCase {
    private func event(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
    }

    func testRecordsCombinationsWithACommandKey() {
        XCTAssertEqual(Shortcut(event: event(40, "k", [.command, .control]))?.display, "⌃⌘K")
        XCTAssertEqual(Shortcut(event: event(49, " ", [.control, .option]))?.display, "⌃⌥Space")
        XCTAssertEqual(Shortcut(event: event(40, "k", [.command, .option]))?.display, "⌥⌘K")
        XCTAssertEqual(Shortcut(event: event(40, "k", [.command, .control])), .standard)
    }

    func testRejectsKeysThatWouldFireWhileTyping() {
        XCTAssertNil(Shortcut(event: event(40, "k", [])))
        XCTAssertNil(Shortcut(event: event(40, "K", [.shift])))
        XCTAssertNil(Shortcut(event: event(14, "e", [.option])), "types an accent")
        XCTAssertNil(Shortcut(event: event(49, " ", [.option, .shift])), "types a character")
        XCTAssertNil(Shortcut(event: event(8, "c", [.command])), "copy")
        XCTAssertNil(Shortcut(event: event(1, "S", [.command, .shift])), "save as")
    }

    /// A shortcut is its keys, not their name. The name comes from the
    /// keyboard layout: the key of the standard ⌃⌘K is T on Dvorak and Л on
    /// a Russian layout, and recorded there for another shortcut it has to
    /// count as taken. It didn't, and the second shortcut never worked.
    func testTheSameKeysAreTheSameShortcutUnderAnyName() throws {
        let onDvorak = try XCTUnwrap(Shortcut(event: event(40, "t", [.command, .control])))
        XCTAssertEqual(onDvorak.display, "⌃⌘T")
        XCTAssertEqual(onDvorak, .standard)
        XCTAssertNotEqual(Shortcut(event: event(17, "t", [.command, .control])), onDvorak, "T on a US keyboard is another key")
        XCTAssertNotEqual(Shortcut(event: event(40, "k", [.command, .option])), .standard, "other modifiers")

        let suite = "ThockboxTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(AppState(defaults: defaults).allShortcuts.contains(onDvorak), "what the recorder asks")
    }

    /// F13 to F20 (a full-size keyboard) are named like F1 to F12. The
    /// character their events carry is a private code with no glyph.
    func testTheUpperFunctionKeysHaveNames() {
        XCTAssertEqual(Shortcut(event: event(105, "\u{F710}", [.control]))?.display, "⌃F13")
        XCTAssertEqual(Shortcut(event: event(80, "\u{F716}", [.control, .command]))?.display, "⌃⌘F19")
        XCTAssertEqual(Shortcut(event: event(90, "\u{F717}", [.control]))?.spoken, "Control F20")
    }

    func testIgnoresNonModifierFlags() {
        XCTAssertTrue(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .capsLock, .numericPad]))
        XCTAssertFalse(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .option]))
    }
}
