import AppKit
import XCTest
@testable import Thockbox

/// What each key pressed while a shortcut is recorded comes to, what's
/// shown for it and what VoiceOver is told. No key is pressed and nothing
/// is spoken here.
final class ShortcutRecordingTests: XCTestCase {
    private func event(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags,
                       held: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: held, keyCode: keyCode)!
    }

    /// Named by the event's own character, on any Mac's layout.
    private func outcome(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags,
                         current: Shortcut? = nil, taken: [Shortcut] = [.standard]) -> Recording {
        Recording.outcome(of: event(keyCode, characters, flags), current: current, taken: taken,
                          keyName: { _, _ in nil })
    }

    private let next = Shortcut(keyCode: 45, flags: [.control, .command], key: "N")

    /// A key kept down arrives again and again, some thirty times a
    /// second. Each was taken as a new press: a key that's refused beeped
    /// for as long as it was held, and VoiceOver was told why each time,
    /// one telling cutting off the last. So did the Space that started the
    /// recording from the keyboard, if it was held a moment.
    func testAKeyHeldDownIsOnePress() {
        func held(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> Recording {
            Recording.outcome(of: event(keyCode, characters, flags, held: true), current: nil, taken: [.standard],
                              keyName: { _, _ in nil })
        }
        XCTAssertEqual(held(40, "k", [.command]), .held)
        XCTAssertEqual(held(49, " ", []), .held)
        XCTAssertEqual(held(45, "n", [.control, .command]), .held, "one that would be recorded, too")
        XCTAssertEqual(held(53, "\u{1b}", []), .held)
        XCTAssertNil(Recording.held.spoken, "nothing new to say")
        XCTAssertEqual(outcome(40, "k", [.command]).spoken,
                       "Use Control, or Command with Option, so it doesn't clash with typing or app commands. "
                       + "Press other keys, or Escape to cancel.", "the first press says it")
    }

    func testEscapeCancels() {
        XCTAssertEqual(outcome(53, "\u{1b}", []), .cancelled)
        XCTAssertEqual(outcome(53, "\u{1b}", [.control, .command]), .cancelled, "with anything held")
        XCTAssertEqual(Recording.cancelled.spoken, "Cancelled.")
    }

    func testKeysThatWorkAreRecorded() {
        XCTAssertEqual(outcome(45, "n", [.control, .command]), .recorded(next))
        XCTAssertEqual(outcome(45, "n", [.control, .command]).spoken, "Recorded Control Command N.")
        XCTAssertEqual(outcome(49, " ", [.option, .command]).spoken, "Recorded Option Command Space.")
    }

    /// Two shortcuts can't be the same keys, but a shortcut can be
    /// recorded again as what it is.
    func testKeysOfAnotherShortcutAreRefused() {
        let taken = [Shortcut.standard, next]
        XCTAssertEqual(outcome(45, "n", [.control, .command], current: .standard, taken: taken),
                       .refused(shown: "⌃⌘N is already another ThockBox shortcut.",
                                spoken: "Control Command N is already another ThockBox shortcut."))
        XCTAssertEqual(outcome(45, "n", [.control, .command], current: nil, taken: taken),
                       .refused(shown: "⌃⌘N is already another ThockBox shortcut.",
                                spoken: "Control Command N is already another ThockBox shortcut."),
                       "a shortcut that isn't set yet")
        XCTAssertEqual(outcome(45, "n", [.control, .command], current: next, taken: taken), .recorded(next),
                       "its own keys again")
        XCTAssertEqual(outcome(45, "n", [.control, .command], current: .standard, taken: taken).spoken,
                       "Control Command N is already another ThockBox shortcut. Press other keys, or Escape to cancel.")
    }

    /// ⌘K would clash with an app's command: what works is shown and spoken.
    func testKeysThatWouldClashAreRefusedWithWhatWorks() {
        for flags in [NSEvent.ModifierFlags.command, .option, [.command, .shift], [.option, .shift]] {
            XCTAssertEqual(outcome(40, "k", flags),
                           .refused(shown: Shortcut.requirement, spoken: Shortcut.spokenRequirement))
        }
        XCTAssertEqual(outcome(40, "k", .command).spoken,
                       "Use Control, or Command with Option, so it doesn't clash with typing or app commands. "
                       + "Press other keys, or Escape to cancel.")
    }

    /// A key on its own shows nothing new, as before. Spoken, it gets the
    /// same answer as any other: Tab pressed to move on used to get a beep
    /// and nothing else, with every key still held by the recorder.
    func testAKeyOnItsOwnIsRefusedInWordsOnly() {
        XCTAssertEqual(outcome(40, "k", []), .refused(shown: nil, spoken: Shortcut.spokenRequirement))
        XCTAssertEqual(outcome(48, "\t", []), .refused(shown: nil, spoken: Shortcut.spokenRequirement))
        XCTAssertEqual(outcome(40, "K", .shift), .refused(shown: nil, spoken: Shortcut.spokenRequirement))
    }

    /// A voice says a symbol as it likes, or not at all.
    func testNothingSpokenHasAModifiersSymbol() {
        let said = [Recording.startedSpoken, Recording.cancelled.spoken, Recording.recorded(next).spoken,
                    outcome(40, "k", .command).spoken, outcome(40, "k", []).spoken,
                    outcome(45, "n", [.control, .command], taken: [next]).spoken]
        XCTAssertEqual(said.count, 6)
        XCTAssertEqual(said.compactMap { $0 }.count, 6, "each of them says something")
        for words in said.compactMap({ $0 }) {
            XCTAssertNil(words.rangeOfCharacter(from: CharacterSet(charactersIn: "⌃⌥⇧⌘…")), words)
            XCTAssertFalse(words.contains("Esc "), "the key's whole name: \(words)")
        }
        XCTAssertTrue(Recording.startedSpoken.contains("Escape to cancel"))
    }

    /// The line under the shortcuts.
    func testWhatIsShownUnderTheShortcuts() {
        let old = Shortcut(keyCode: 40, flags: [.command, .shift], key: "K")
        XCTAssertNil(Recording.footer(refusal: nil, recording: false, toggle: .standard))
        XCTAssertEqual(Recording.footer(refusal: nil, recording: true, toggle: .standard),
                       "Press the new keys, or Esc to cancel.")
        XCTAssertEqual(Recording.footer(refusal: Shortcut.requirement, recording: true, toggle: .standard),
                       "Use ⌃, or ⌘ with ⌥, so it doesn't clash with typing or app commands. Press other keys, or Esc to cancel.")
        XCTAssertEqual(Recording.footer(refusal: nil, recording: false, toggle: old),
                       "The app in front also gets ⇧⌘K. Record one with ⌃, or ⌘ with ⌥, to keep it to ThockBox.")
        XCTAssertEqual(Recording.footer(refusal: nil, recording: true, toggle: old),
                       "Press the new keys, or Esc to cancel.", "while recording, how to get out comes first")
        XCTAssertEqual(Recording.footer(refusal: "No.", recording: false, toggle: old), "No.")
    }

    /// The same line as VoiceOver is given it: the keys by name, where the
    /// line shown has their symbols and "Esc".
    func testWhatIsSaidUnderTheShortcuts() {
        let old = Shortcut(keyCode: 43, flags: [.command, .shift], key: ",")
        XCTAssertNil(Recording.spokenFooter(refusal: nil, recording: false, toggle: .standard))
        XCTAssertEqual(Recording.spokenFooter(refusal: nil, recording: true, toggle: .standard),
                       "Press the new keys, or Escape to cancel.")
        XCTAssertEqual(Recording.spokenFooter(refusal: Shortcut.spokenRequirement, recording: true, toggle: .standard),
                       "Use Control, or Command with Option, so it doesn't clash with typing or app commands. "
                       + "Press other keys, or Escape to cancel.")
        XCTAssertEqual(Recording.spokenFooter(refusal: nil, recording: false, toggle: old),
                       "The app in front also gets Shift Command Comma. Record one with Control, or Command with Option, "
                       + "to keep it to ThockBox.")
        XCTAssertEqual(Recording.spokenFooter(refusal: nil, recording: true, toggle: old), "Press the new keys, or Escape to cancel.")
        XCTAssertEqual(Recording.spokenFooter(refusal: "No.", recording: false, toggle: old), "No.")
        // Whatever is under the shortcuts, there's something said for it,
        // and nothing said has a symbol in it.
        for refusal in [nil, Recording.Refusal(shown: Shortcut.requirement, spoken: Shortcut.spokenRequirement)] {
            for recording in [false, true] {
                for toggle in [Shortcut.standard, old] {
                    let shown = Recording.footer(refusal: refusal?.shown, recording: recording, toggle: toggle)
                    let said = Recording.spokenFooter(refusal: refusal?.spoken, recording: recording, toggle: toggle)
                    XCTAssertEqual(shown == nil, said == nil)
                    XCTAssertFalse((said ?? "").contains(where: { "⌃⌥⇧⌘".contains($0) }), said ?? "")
                    XCTAssertFalse((said ?? "").contains("Esc "), said ?? "")
                }
            }
        }
        // And the button that puts a shortcut back.
        XCTAssertEqual(ShortcutRecorder.resetHelp(Shortcut(keyCode: 40, flags: [.control, .command], key: "K")).shown, "Reset to ⌃⌘K")
        XCTAssertEqual(ShortcutRecorder.resetHelp(Shortcut(keyCode: 40, flags: [.control, .command], key: "K")).spoken,
                       "Reset to Control Command K")
        XCTAssertEqual(ShortcutRecorder.resetHelp(nil).shown, "Clear")
        XCTAssertEqual(ShortcutRecorder.resetHelp(nil).spoken, "Clear")
    }
}
