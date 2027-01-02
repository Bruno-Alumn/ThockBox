import AppKit
import Combine
import SwiftUI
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

    /// The same keys on a U.S. layout.
    private func qwerty(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
        [40: "k", 17: "t", 18: "1", 44: "/"][keyCode]
    }

    /// A shortcut is its keys, and it kept the name it was recorded under
    /// for good. Recorded on a Dvorak layout as ⌃⌘Y, it was shown and read
    /// out as ⌃⌘Y on a U.S. one, where those keys are ⌃⌘T and ⌃⌘Y does
    /// nothing. It's named by the layout in use.
    func testAShortcutIsNamedByTheLayoutInUse() throws {
        let saved = try XCTUnwrap(Shortcut(event: event(17, "y", [.control, .command]), keyName: dvorak))
        XCTAssertEqual(saved.display, "⌃⌘Y")
        let here = saved.named(by: qwerty)
        XCTAssertEqual(here.display, "⌃⌘T")
        XCTAssertEqual(here.spoken, "Control Command T")
        XCTAssertEqual(here, saved, "the same keys")
        XCTAssertEqual(here.keyCode, 17)
        XCTAssertEqual(here.flags, [.control, .command])
        XCTAssertEqual(here.named(by: dvorak).key, "Y", "and back")

        // A key with one name on every layout keeps it, and so does one
        // the layout can't name, or has nothing to show for.
        let space = Shortcut(keyCode: 49, flags: [.control], key: "Space")
        XCTAssertEqual(space.named(by: { _, _ in "x" }).key, "Space")
        XCTAssertEqual(saved.named(by: { _, _ in nil }).key, "Y")
        XCTAssertEqual(saved.named(by: { _, _ in " " }).key, "Y")
        // The layout is asked about the shortcut's own keys.
        var asked: [UInt16: NSEvent.ModifierFlags] = [:]
        _ = saved.named(by: { asked[$0] = $1; return "t" })
        XCTAssertEqual(asked, [17: [.control, .command]])
        // And it's saved as it always was.
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(here)) as? [String: Any]
        XCTAssertEqual(written?.keys.sorted(), ["key", "keyCode", "modifiers"])
        XCTAssertEqual(written?["key"] as? String, "T")
    }

    /// Decoding a saved or imported shortcut strips modifier bits outside
    /// ⌃ ⌥ ⇧ ⌘ so duplicate detection and key-monitor matching keep working.
    func testDecodingMasksIrrelevantModifierBits() throws {
        let dirty = NSEvent.ModifierFlags([.control, .command, .capsLock, .numericPad]).rawValue
        let json = Data(#"{"keyCode":40,"modifiers":\#(dirty),"key":"K"}"#.utf8)
        let decoded = try JSONDecoder().decode(Shortcut.self, from: json)
        XCTAssertEqual(decoded.flags, [.control, .command])
        XCTAssertEqual(decoded, Shortcut.standard)
        XCTAssertTrue(decoded.matches(keyCode: 40, flags: [.control, .command]))
    }

    /// Settings can come from a Mac on another layout, and the layout can
    /// change while ThockBox runs: its shortcuts are named again at each
    /// start and at each change. Settings and the menu went on naming keys
    /// that did nothing.
    func testShortcutsAreNamedAgainAtLaunchAndWhenTheLayoutChanges() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (setting, code) in [("toggleShortcut", 40), ("nextSetShortcut", 17), ("volumeUpShortcut", 18), ("volumeDownShortcut", 44)] {
            let shortcut = try XCTUnwrap(Shortcut(event: event(UInt16(code), "x", [.control, .command]), keyName: dvorak))
            defaults.set(try JSONEncoder().encode(shortcut), forKey: setting)
        }
        let state = AppState(defaults: defaults, keyName: qwerty)
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘K", "⌃⌘T", "⌃⌘1", "⌃⌘/"], "as this Mac's layout names them")

        var published = 0
        let watching = state.objectWillChange.sink { published += 1 }
        defer { watching.cancel() }
        state.keyboardLayoutChanged()
        XCTAssertEqual(published, 0, "the same layout: nothing to say")

        state.keyName = dvorak
        state.keyboardLayoutChanged()
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘T", "⌃⌘Y", "⌃⌘1", "⌃⌘Z"])
        XCTAssertEqual(published, 3, "the three whose names changed, and not the 1")
        let kept = try JSONDecoder().decode(Shortcut.self, from: try XCTUnwrap(defaults.data(forKey: "nextSetShortcut")))
        XCTAssertEqual(kept.key, "Y", "saved under the name it has now")

        // The system's word that the layout changed gets here, and at
        // once: held back until ThockBox is next the active app, as such
        // words are by default, it left the menu with the old names.
        state.keyName = qwerty
        XCTAssertEqual(state.layoutObserver?.name, "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")
        try XCTUnwrap(state.layoutObserver).heard()
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘K", "⌃⌘T", "⌃⌘1", "⌃⌘/"])
        XCTAssertEqual(kept.keyCode, 17)

        // With none saved, the usual one is named by the layout too.
        let fresh = TestStore.name()
        let none = try XCTUnwrap(UserDefaults(suiteName: fresh))
        defer { none.removePersistentDomain(forName: fresh) }
        XCTAssertEqual(AppState(defaults: none, keyName: dvorak).toggleShortcut.display, "⌃⌘T")
        // On no Mac's own layout is that key this one.
        XCTAssertEqual(AppState(defaults: none, keyName: { _, _ in "ж" }).toggleShortcut.display, "⌃⌘Ж")
    }

    /// A layout that renames the usual keys and none of the shortcuts in
    /// use is news too: the Reset button says which keys it goes back to,
    /// and went on naming the ones of the layout before.
    func testALayoutThatRenamesOnlyTheUsualKeysIsNews() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let one = try XCTUnwrap(Shortcut(event: event(18, "1", [.control, .command]), keyName: qwerty))
        defaults.set(try JSONEncoder().encode(one), forKey: "toggleShortcut")
        let state = AppState(defaults: defaults, keyName: qwerty)
        XCTAssertEqual(ShortcutRecorder.resetHelp(Shortcut.standard.named(by: state.keyName)).shown, "Reset to ⌃⌘K")

        var published = 0
        let watching = state.objectWillChange.sink { published += 1 }
        defer { watching.cancel() }
        state.keyName = dvorak
        state.keyboardLayoutChanged()
        XCTAssertEqual(state.toggleShortcut.display, "⌃⌘1", "the same name on both")
        XCTAssertEqual(published, 1, "what Reset goes back to has another")
        XCTAssertEqual(ShortcutRecorder.resetHelp(Shortcut.standard.named(by: state.keyName)).shown, "Reset to ⌃⌘T")
        XCTAssertEqual(ShortcutRecorder.resetHelp(Shortcut.standard.named(by: state.keyName)).spoken, "Reset to Control Command T")
        state.keyboardLayoutChanged()
        XCTAssertEqual(published, 1, "said once")
        state.keyName = qwerty
        state.keyboardLayoutChanged()
        XCTAssertEqual(published, 2)
    }

    /// Reset after another layout was chosen: the usual keys, under the
    /// name they have now, taken from whichever shortcut was recorded on
    /// them since, and VoiceOver is told both. The button is gone once
    /// it's pressed, and nothing was said.
    func testResetUnderALayoutChosenSince() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults, keyName: qwerty)
        state.toggleShortcut = try XCTUnwrap(Shortcut(event: event(18, "1", [.control, .command]), keyName: qwerty))
        state.nextSetShortcut = try XCTUnwrap(Shortcut(event: event(40, "k", [.control, .command]), keyName: qwerty))
        state.volumeUpShortcut = try XCTUnwrap(Shortcut(event: event(17, "t", [.control, .command]), keyName: qwerty))
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘1", "⌃⌘K", "⌃⌘T"])

        state.keyName = dvorak
        state.keyboardLayoutChanged()
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘1", "⌃⌘T", "⌃⌘Y"])
        let said = ShortcutRecorder.reset(nil, to: .standard, in: state)
        XCTAssertEqual(state.toggleShortcut.keyCode, 40)
        XCTAssertEqual(state.toggleShortcut.display, "⌃⌘T", "the key K is on a U.S. layout, by its name here")
        XCTAssertNil(state.nextSetShortcut, "which had those keys")
        XCTAssertEqual(state.volumeUpShortcut?.display, "⌃⌘Y", "and not the one that has the name they had: other keys")
        XCTAssertEqual(said, "Reset to Control Command T. Next switch set has no shortcut now.")
        let saved = try JSONDecoder().decode(Shortcut.self, from: try XCTUnwrap(defaults.data(forKey: "toggleShortcut")))
        XCTAssertEqual(saved.key, "T")
        XCTAssertEqual(saved.keyCode, 40)
        XCTAssertNil(defaults.data(forKey: "nextSetShortcut"))
        XCTAssertEqual(state.toggleShortcut, .standard, "the usual one, whatever it's called")

        // And the layout before again.
        state.keyName = qwerty
        state.keyboardLayoutChanged()
        XCTAssertEqual(state.allShortcuts.map(\.display), ["⌃⌘K", "⌃⌘T"])

        // Two that had the usual keys can't be, but each is asked.
        state.toggleShortcut = try XCTUnwrap(Shortcut(event: event(18, "1", [.control, .command]), keyName: qwerty))
        state.volumeDownShortcut = .standard
        XCTAssertEqual(ShortcutRecorder.reset(nil, to: .standard, in: state),
                       "Reset to Control Command K. Volume down has no shortcut now.")
        XCTAssertNil(state.volumeDownShortcut)
        state.toggleShortcut = try XCTUnwrap(Shortcut(event: event(18, "1", [.control, .command]), keyName: qwerty))
        state.volumeUpShortcut = .standard
        XCTAssertEqual(ShortcutRecorder.reset(nil, to: .standard, in: state),
                       "Reset to Control Command K. Volume up has no shortcut now.")
        state.toggleShortcut = try XCTUnwrap(Shortcut(event: event(18, "1", [.control, .command]), keyName: qwerty))
        XCTAssertEqual(ShortcutRecorder.reset(nil, to: .standard, in: state), "Reset to Control Command K.")

        // A shortcut that has no usual keys is cleared.
        state.volumeUpShortcut = try XCTUnwrap(Shortcut(event: event(17, "t", [.control, .command]), keyName: qwerty))
        let up = Binding(get: { state.volumeUpShortcut }, set: { state.volumeUpShortcut = $0 })
        XCTAssertEqual(ShortcutRecorder.reset(up, to: nil, in: state), "Shortcut cleared.")
        XCTAssertNil(state.volumeUpShortcut)
        XCTAssertEqual(state.toggleShortcut, .standard, "and no other with it")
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

    /// Two keys with the same capital are still two keys. A Greek layout
    /// has ς on one and σ on another, and a Turkish one ı and i: each pair
    /// was shown as one letter (Σ, I), so two shortcuts looked the same and
    /// neither said which key it was. (What the layouts type, as they say
    /// themselves: Greek without Command, Turkish with it too.)
    func testKeysThatShareACapitalKeepTheirOwnNames() {
        XCTAssertEqual(Shortcut.shown("σ"), "Σ")
        XCTAssertEqual(Shortcut.shown("ς"), "ς")
        XCTAssertEqual(Shortcut.shown("i"), "I")
        XCTAssertEqual(Shortcut.shown("ı"), "ı")
        XCTAssertEqual(Shortcut.shown("µ"), "µ", "the micro sign, whose capital is a Greek letter's")
        for same in ["K", "Л", "Σ", "İ", "5"] { XCTAssertEqual(Shortcut.shown(same), same) }
        XCTAssertEqual(Shortcut.shown("ά"), "Ά")
        XCTAssertEqual(Shortcut.shown("ǆ"), "Ǆ")

        let greek: Shortcut.KeyName = { code, _ in [13: "ς", 1: "σ"][code] }
        XCTAssertEqual(Shortcut(event: event(13, "ς", [.control]), keyName: greek)?.display, "⌃ς")
        XCTAssertEqual(Shortcut(event: event(1, "σ", [.control]), keyName: greek)?.display, "⌃Σ")
        let turkish: Shortcut.KeyName = { code, _ in [34: "ı", 39: "i"][code] }
        XCTAssertEqual(Shortcut(event: event(34, "ı", [.control, .command]), keyName: turkish)?.display, "⌃⌘ı")
        XCTAssertEqual(Shortcut(event: event(39, "i", [.control, .command]), keyName: turkish)?.display, "⌃⌘I")
    }

    /// The number pad's keys type what the main ones do, and were named
    /// like them: ⌃ with the pad's 1 and ⌃1 are two shortcuts, both could
    /// be recorded, and both showed as ⌃1. By the key and not the event's
    /// number pad flag, which the arrow keys carry too.
    func testTheNumberPadsKeysAreNamedApartFromTheMainOnes() {
        let us: Shortcut.KeyName = { code, _ in [83: "1", 18: "1", 65: ".", 47: ".", 67: "*", 81: "=", 78: "-"][code] }
        XCTAssertEqual(Shortcut(event: event(83, "1", [.control, .numericPad]), keyName: us)?.display, "⌃Keypad 1")
        XCTAssertEqual(Shortcut(event: event(83, "1", [.control]), keyName: us)?.display, "⌃Keypad 1", "whatever the flag")
        XCTAssertEqual(Shortcut(event: event(18, "1", [.control]), keyName: us)?.display, "⌃1")
        XCTAssertEqual(Shortcut(event: event(18, "1", [.control, .numericPad]), keyName: us)?.display, "⌃1")
        XCTAssertEqual(recorded(event(123, "\u{F702}", [.control, .numericPad, .function]))?.display, "⌃←")
        // Named by the event where the layout can't be asked.
        XCTAssertEqual(recorded(event(83, "1", [.control, .numericPad]))?.display, "⌃Keypad 1")
        // Its period is a comma on a German layout.
        XCTAssertEqual(Shortcut(event: event(65, ",", [.control]), keyName: { _, _ in "," })?.display, "⌃Keypad ,")
        // The two that had names keep them.
        XCTAssertEqual(recorded(event(76, "\u{3}", [.control]))?.key, "Enter")
        XCTAssertEqual(recorded(event(71, "\u{F739}", [.control]))?.key, "Clear")
        // Every key of the pad that types something.
        for code: UInt16 in [65, 67, 69, 75, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 95] {
            XCTAssertEqual(Shortcut(event: event(code, "x", [.control]), keyName: { _, _ in "x" })?.key, "Keypad X", "\(code)")
        }
        for code: UInt16 in [18, 47, 0, 50, 10, 93, 94] {
            XCTAssertEqual(Shortcut(event: event(code, "x", [.control]), keyName: { _, _ in "x" })?.key, "X", "\(code)")
        }

        // One saved under the main key's name is named again at the next
        // start, as for a change of layout.
        let saved = Shortcut(keyCode: 83, flags: [.control], key: "1")
        XCTAssertEqual(saved.named(by: us).key, "Keypad 1")
        XCTAssertEqual(saved.named(by: us), saved, "the same keys")
        XCTAssertEqual(Shortcut(keyCode: 95, flags: [.control], key: "Keypad ,").named(by: us).key, "Keypad ,", "no such key here")

        // And said so.
        XCTAssertEqual(saved.named(by: us).spoken, "Control Keypad 1")
        XCTAssertEqual(Shortcut(keyCode: 65, flags: [.control], key: "1").named(by: us).spoken, "Control Keypad Period")
        XCTAssertEqual(Shortcut(keyCode: 67, flags: [.control, .command], key: "1").named(by: us).spoken, "Control Command Keypad Asterisk")
        XCTAssertEqual(Shortcut(keyCode: 78, flags: [.control], key: "1").named(by: us).spoken, "Control Keypad Hyphen")
    }

    /// A key can type a mark that joins the letter before it: the vowel
    /// signs of a Thai or a Devanagari layout have keys of their own. In a
    /// shortcut the mark joined the last modifier's symbol, and ⌃ with it
    /// was one character with no key to see. It's shown on the dotted
    /// circle that stands for the letter such a mark goes on.
    func testAMarkIsShownOnADottedCircle() throws {
        XCTAssertEqual(Shortcut.shown("\u{0E31}"), "\u{25CC}\u{0E31}", "Thai, a mark above")
        XCTAssertEqual(Shortcut.shown("\u{094B}"), "\u{25CC}\u{094B}", "Devanagari, a mark beside")
        XCTAssertEqual(Shortcut.shown("\u{094D}"), "\u{25CC}\u{094D}")
        XCTAssertEqual(Shortcut.shown("\u{20DD}"), "\u{25CC}\u{20DD}", "one that goes around")
        XCTAssertEqual(Shortcut.shown("e\u{301}"), "E\u{301}", "a letter with its own mark is a letter")
        let thai: Shortcut.KeyName = { code, _ in [16: "\u{0E31}"][code] }
        let shortcut = try XCTUnwrap(Shortcut(event: event(16, "\u{0E31}", [.control]), keyName: thai))
        XCTAssertEqual(shortcut.display.count, 2, "⌃ and the key")
        XCTAssertEqual(shortcut.display, "⌃\u{25CC}\u{0E31}")
        XCTAssertEqual(shortcut.named(by: thai).key, shortcut.key, "named the same again")
        XCTAssertEqual(shortcut.spoken, "Control Thai Character Mai Han Akat")

        // Two that join the letter before them are letters by their class,
        // not marks: Thai's and Lao's "am". And a key can type several
        // marks at once (Myanmar's "aw" with its killer).
        for (code, am) in [(14, "\u{0E33}"), (14, "\u{0EB3}"), (30, "\u{1031}\u{102C}\u{103A}")] {
            let layout: Shortcut.KeyName = { asked, _ in asked == UInt16(code) ? am : nil }
            let joined = try XCTUnwrap(Shortcut(event: event(UInt16(code), am, [.control]), keyName: layout))
            XCTAssertEqual(joined.display, "⌃\u{25CC}" + am)
            XCTAssertEqual(joined.display.count, 1 + joined.key.count, "the key stands apart from the ⌃")
            XCTAssertEqual(joined.spoken, "Control " + am, "said without the circle it's shown on")
        }
        // A mark by its class is one too, whether or not it joins: three
        // of a Myanmar layout's signs stand apart from what's before them,
        // and were shown bare.
        for mark in ["\u{102B}", "\u{102C}", "\u{1038}"] {
            XCTAssertEqual(Shortcut.shown(mark), "\u{25CC}" + mark)
        }
        XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control], key: "\u{25CC}\u{102C}").spoken, "Control Myanmar Vowel Sign Aa")
        // What only looks like one stays as it is: a letter, a symbol, an
        // accent with a width of its own.
        for alone in ["ก", "ˇ", "´", "🇩", "ᅡ"] { XCTAssertEqual(Shortcut.shown(alone), alone) }
        XCTAssertEqual(Shortcut(keyCode: 0, flags: [.control], key: "\u{25CC}").spoken, "Control Dotted Circle",
                       "a key that types the circle itself")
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

    /// A name with nothing to see in it, saved by a version that kept
    /// whatever the key typed, stayed where the layout can't name the key
    /// either: ⌃ and an empty box. It's the key's number then, as for a
    /// key recorded now. A name there is to see is kept.
    func testANameWithNothingToSeeIsntKept() {
        let unnamed: Shortcut.KeyName = { _, _ in nil }
        XCTAssertEqual(Shortcut(keyCode: 110, flags: [.control], key: "\u{10}").named(by: unnamed).display, "⌃Key 110")
        XCTAssertEqual(Shortcut(keyCode: 10, flags: [.control], key: "\u{F8FF}").named(by: unnamed).display, "⌃Key 10")
        XCTAssertEqual(Shortcut(keyCode: 10, flags: [.control], key: "").named(by: unnamed).display, "⌃Key 10")
        XCTAssertEqual(Shortcut(keyCode: 10, flags: [.control], key: " ").named(by: unnamed).display, "⌃Key 10")
        for kept in ["K", "Keypad 1", "Key 50", "§", "\u{25CC}\u{0E31}", "ß", "क\u{200D}", "x\u{AD}", "👨\u{200D}👩", "₹"] {
            XCTAssertEqual(Shortcut(keyCode: 10, flags: [.control], key: kept).named(by: unnamed).key, kept)
        }
        XCTAssertEqual(Shortcut(keyCode: 110, flags: [.control], key: "\u{10}").named(by: { _, _ in "x" }).display, "⌃X",
                       "and the layout's name comes first")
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

        // One saved before they had names is given its name too, whatever
        // the layout says: it stayed ⌃ and an empty box.
        for (code, saved, name) in [(105, "\u{F710}", "F13"), (76, "\u{3}", "Enter"), (71, "\u{F739}", "Clear"),
                                    (114, "\u{F746}", "Help")] {
            let old = Shortcut(keyCode: UInt16(code), flags: [.control], key: saved)
            XCTAssertEqual(old.named(by: { _, _ in nil }).key, name)
            XCTAssertEqual(old.named(by: { _, _ in "x" }).key, name)
            XCTAssertEqual(old.named(by: { _, _ in nil }), old, "the same keys")
        }
    }

    func testIgnoresNonModifierFlags() {
        XCTAssertTrue(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .capsLock, .numericPad]))
        XCTAssertFalse(Shortcut.standard.matches(keyCode: 40, flags: [.command, .control, .option]))
    }
}
