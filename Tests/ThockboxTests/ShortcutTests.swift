import AppKit
import XCTest
@testable import Thockbox

final class ShortcutTests: XCTestCase {
    private func event(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
    }

    /// A key press recorded where the keyboard layout can't be asked: the
    /// key is named by the event's own character, on any Mac's layout.
    private func recorded(_ event: NSEvent) -> Shortcut? {
        Shortcut(event: event, keyName: { _, _ in nil })
    }

    /// The keys of a Dvorak layout that the tests press.
    private func dvorak(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
        [40: "t", 17: "y", 18: "1", 44: "z"][keyCode]
    }

    func testRecordsCombinationsWithACommandKey() {
        XCTAssertEqual(recorded(event(40, "k", [.command, .control]))?.display, "⌃⌘K")
        XCTAssertEqual(recorded(event(49, " ", [.control, .option]))?.display, "⌃⌥Space")
        XCTAssertEqual(recorded(event(40, "k", [.command, .option]))?.display, "⌥⌘K")
        XCTAssertEqual(recorded(event(40, "k", [.command, .control])), .standard)
        // Whatever layout this Mac has, a real recording has a name to show.
        let real = Shortcut(event: event(40, "k", [.command, .control]))
        XCTAssertEqual(real, .standard)
        XCTAssertEqual(real?.display.hasPrefix("⌃⌘"), true)
        XCTAssertGreaterThan(real?.key.count ?? 0, 0)
    }

    /// With ⇧ held the event carries the shifted character. The shortcut is
    /// named for the key, as menus do: ⌃⇧1 used to be recorded as ⌃⇧!, and
    /// ⌥⇧⌘/ as ⌥⇧⌘?.
    func testAShiftedKeyIsNamedForTheKey() {
        func us(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? { [18: "1", 44: "/", 40: "k"][keyCode] }
        XCTAssertEqual(Shortcut(event: event(18, "!", [.control, .shift]), keyName: us)?.display, "⌃⇧1")
        XCTAssertEqual(Shortcut(event: event(44, "?", [.option, .shift, .command]), keyName: us)?.display, "⌥⇧⌘/")
        XCTAssertEqual(Shortcut(event: event(40, "K", [.control, .shift]), keyName: us)?.display, "⌃⇧K")
        XCTAssertEqual(recorded(event(18, "!", [.control, .shift]))?.display, "⌃⇧!", "only when the layout can't be asked")
    }

    /// The layout is asked with ⌘ held when the shortcut has ⌘: a Russian
    /// layout then types K where it types Л alone, and that's the letter
    /// menus show for it.
    func testAKeyIsNamedAsItTypesWithCommand() {
        func russian(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
            keyCode == 40 ? (flags.contains(.command) ? "k" : "л") : nil
        }
        XCTAssertEqual(Shortcut(event: event(40, "л", [.control, .command]), keyName: russian)?.display, "⌃⌘K")
        XCTAssertEqual(Shortcut(event: event(40, "л", [.control, .shift]), keyName: russian)?.display, "⌃⇧Л")
        XCTAssertEqual(Shortcut.standard(keyName: russian).display, "⌃⌘K")
    }

    /// The standard shortcut is named as the layout names its key: ⌃⌘T on
    /// Dvorak, where "⌃⌘K" meant a key that does nothing. It's still the
    /// same shortcut.
    func testTheStandardShortcutIsNamedByTheLayout() {
        XCTAssertEqual(Shortcut.standard(keyName: dvorak).display, "⌃⌘T")
        XCTAssertEqual(Shortcut.standard(keyName: dvorak), .standard)
        XCTAssertEqual(Shortcut.standard(keyName: { _, _ in nil }).display, "⌃⌘K", "when the layout can't be asked")
        XCTAssertEqual(Shortcut.standard(keyName: { _, _ in " " }).display, "⌃⌘K", "or has nothing to show for it")
        XCTAssertEqual(Shortcut.standard.keyCode, 40)
        XCTAssertEqual(Shortcut.standard.display.hasPrefix("⌃⌘"), true)
        XCTAssertGreaterThan(Shortcut.standard.key.count, 0)
        // Off the main thread the layout can't be asked, and isn't.
        let asked = expectation(description: "asked off the main thread")
        DispatchQueue.global().async {
            XCTAssertNil(Shortcut.layoutKeyName(40, [.command]))
            asked.fulfill()
        }
        wait(for: [asked], timeout: 5)
    }

    /// A key is shown in capitals, unless it has no single capital (ß), and
    /// not at all if it types nothing to see.
    func testWhatAKeyShowsAs() {
        XCTAssertEqual(Shortcut.shown("k"), "K")
        XCTAssertEqual(Shortcut.shown("л"), "Л")
        XCTAssertEqual(Shortcut.shown("ß"), "ß", "not SS")
        XCTAssertEqual(Shortcut.shown("1"), "1")
        for nothing in ["", " ", "\u{3}", "\u{F739}", "\t"] { XCTAssertNil(Shortcut.shown(nothing)) }
        XCTAssertNil(Shortcut.shown(nil))
    }

    /// Keypad Enter, Clear and Help carry codes with no glyph, like F13:
    /// a shortcut on one showed its modifiers and nothing after them.
    func testKeysWithoutACharacterHaveNames() {
        XCTAssertEqual(recorded(event(76, "\u{3}", [.control]))?.display, "⌃Enter")
        XCTAssertEqual(recorded(event(71, "\u{F739}", [.control, .command]))?.display, "⌃⌘Clear")
        XCTAssertEqual(recorded(event(114, "\u{F746}", [.control]))?.display, "⌃Help")
        XCTAssertEqual(recorded(event(102, "", [.control]))?.display, "⌃Key 102", "a key nothing names")
        XCTAssertEqual(recorded(event(10, "\u{F8FF}", [.control]))?.display, "⌃Key 10")
    }

    func testRejectsKeysThatWouldFireWhileTyping() {
        XCTAssertNil(recorded(event(40, "k", [])))
        XCTAssertNil(recorded(event(40, "K", [.shift])))
        XCTAssertNil(recorded(event(14, "e", [.option])), "types an accent")
        XCTAssertNil(recorded(event(49, " ", [.option, .shift])), "types a character")
        XCTAssertNil(recorded(event(8, "c", [.command])), "copy")
        XCTAssertNil(recorded(event(1, "S", [.command, .shift])), "save as")
    }

    /// A shortcut is its keys, not their name. The name comes from the
    /// keyboard layout: the key of the standard ⌃⌘K is T on Dvorak and Л on
    /// a Russian layout, and recorded there for another shortcut it has to
    /// count as taken. It didn't, and the second shortcut never worked.
    func testTheSameKeysAreTheSameShortcutUnderAnyName() throws {
        let onDvorak = try XCTUnwrap(Shortcut(event: event(40, "t", [.command, .control]), keyName: dvorak))
        XCTAssertEqual(onDvorak.display, "⌃⌘T")
        XCTAssertEqual(onDvorak, .standard)
        XCTAssertNotEqual(recorded(event(17, "t", [.command, .control])), onDvorak, "T on a US keyboard is another key")
        XCTAssertNotEqual(recorded(event(40, "k", [.command, .option])), .standard, "other modifiers")

        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(AppState(defaults: defaults).allShortcuts.contains(onDvorak), "what the recorder asks")
    }

    /// F13 to F20 (a full-size keyboard) are named like F1 to F12. The
    /// character their events carry is a private code with no glyph.
    func testTheUpperFunctionKeysHaveNames() {
        XCTAssertEqual(recorded(event(105, "\u{F710}", [.control]))?.display, "⌃F13")
        XCTAssertEqual(recorded(event(80, "\u{F716}", [.control, .command]))?.display, "⌃⌘F19")
        XCTAssertEqual(recorded(event(90, "\u{F717}", [.control]))?.spoken, "Control F20")
    }

    func testIgnoresNonModifierFlags() {
        XCTAssertTrue(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .capsLock, .numericPad]))
        XCTAssertFalse(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .option]))
    }
}
