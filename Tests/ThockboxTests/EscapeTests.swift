import AppKit
import XCTest
@testable import Thockbox

/// Escape closes what there is nothing more to do in than close. Nothing
/// here is put on screen.
@MainActor
final class EscapeTests: XCTestCase {
    private final class Closed: NSObject, NSWindowDelegate {
        var times = 0
        func windowWillClose(_ notification: Notification) { times += 1 }
    }

    private func content() -> NSViewController {
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        return controller
    }

    private func key(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [],
                     in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: keyCode))
    }

    /// The Escape key, as it reaches a window with nothing in it that
    /// takes keys: sent to the window, which hands it to whatever has the
    /// keyboard, itself.
    func testEscapeClosesWhatsNew() throws {
        let closed = Closed()
        let window = WhatsNewWindow.window(showing: content(), delegate: closed)
        XCTAssertEqual(closed.times, 0)
        window.sendEvent(try key(53, "\u{1b}", in: window))
        XCTAssertEqual(closed.times, 1, "closed, as Done closes it")
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertFalse(window.isReleasedWhenClosed, "it's kept, and asked whether it's up")
    }

    /// And the message Escape and Command-period become where keys are
    /// read as commands.
    func testCancelClosesWhatsNew() {
        let closed = Closed()
        let window = WhatsNewWindow.window(showing: content(), delegate: closed)
        window.cancelOperation(nil)
        XCTAssertEqual(closed.times, 1)
    }

    /// Only Escape on its own. (Another key isn't pressed here: a window
    /// answers one it has no use for with the alert sound.)
    func testOnlyEscapeOnItsOwnCloses() {
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 53, flags: []))
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 53, flags: [.capsLock, .function]),
                      "what's set without a key being held")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 53, flags: [.command, .option]), "Force Quit")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 53, flags: .shift))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 53, flags: .control))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 36, flags: []), "Return is Done's already")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 49, flags: []))
    }

    /// Command-period is the other key that means Cancel, and What's New
    /// answered it with the alert sound. By its character, not its key:
    /// the period is another key on other layouts, and takes Shift on a
    /// French one.
    func testCommandPeriodCloses() {
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: .command))
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 43, typed: ".", plain: ".", flags: [.command, .shift]), "French")
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: [.command, .capsLock]))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: []), "a period")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: .shift))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: [.command, .option]))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", flags: [.command, .control]))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ">", flags: [.command, .shift]), "U.S.")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: nil, flags: [.command, .shift]))
        // Where the layout says what Command alone types with the key,
        // that settles it: Shift is the period's if that's something else.
        let both: NSEvent.ModifierFlags = [.command, .shift]
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 43, typed: ".", plain: ">", alone: ";", flags: both), "Tifinagh – AZERTY")
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 43, typed: ".", plain: ".", alone: ";", flags: both), "French")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ">", alone: ".", flags: both), "U.S.")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", alone: ".", flags: both), "Shift adds nothing")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 43, typed: ";", plain: ".", alone: ";", flags: .command), "Tifinagh – AZERTY")
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: ".", alone: ",", flags: .command), "not asked without Shift")
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 47, typed: ".", plain: nil, flags: .command))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 43, typed: ",", plain: ",", flags: .command), "Settings")
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 13, typed: "w", plain: "w", flags: .command))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 47, typed: nil, plain: ".", flags: .command))
        // Escape is Escape whatever its character.
        XCTAssertTrue(ClosedByEscape.closes(keyCode: 53, typed: "\u{1b}", plain: "\u{1b}", flags: []))
        XCTAssertFalse(ClosedByEscape.closes(keyCode: 53, typed: ".", plain: ".", flags: .command))
    }

    /// A key with Command held is offered as a command before it's a key:
    /// that's where the window takes Command-period. (Only the key it
    /// takes is sent here, and never as a key press: one it has no use
    /// for gets the alert sound.)
    func testCommandPeriodIsTakenAsACommand() throws {
        let closed = Closed()
        let window = WhatsNewWindow.window(showing: content(), delegate: closed)
        let period = try key(47, ".", .command, in: window)
        // Sent only once that's known: a key the window doesn't take is
        // passed on, and what happens to it then isn't for a test to find out.
        guard ClosedByEscape.takesAsCommand(period) else { return XCTFail("Command-period isn't taken") }
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(53, "\u{1b}", in: window)), "Escape comes as a key")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(13, "w", .command, in: window)))
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try XCTUnwrap(NSEvent.keyEvent(
            with: .keyUp, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47))),
                       "not as the key comes up")
        XCTAssertTrue(window.performKeyEquivalent(with: period), "taken, so nothing else is asked")
        XCTAssertEqual(closed.times, 1)
    }

    /// The period is the one Command types. With Command held a Russian
    /// or Hebrew layout types Latin, and "Dvorak – QWERTY ⌘" types QWERTY:
    /// going by what the key types without it, Command-period did nothing
    /// on the first two, and on the third Command-E closed the window.
    func testCommandPeriodGoesByWhatCommandTypes() throws {
        let window = WhatsNewWindow.window(showing: content(), delegate: nil)
        func key(_ code: UInt16, typed: String, plain: String, shift: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? [.command, .shift] : .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: typed, charactersIgnoringModifiers: plain,
                isARepeat: false, keyCode: code))
        }
        // What each layout types, as the layouts themselves say (asked of
        // each with Command, and with Shift, for these keys).
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: ".")), "U.S.")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: "ю")), "Russian")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: "ץ")), "Hebrew")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(14, typed: "e", plain: ".")), "Dvorak – QWERTY ⌘: that's Command-E")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: "v")), "Dvorak – QWERTY ⌘")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(14, typed: ".", plain: ".")), "Dvorak")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(44, typed: ".", plain: ".")), "Turkish")
        // With Shift it's the period where the period takes Shift, as on a
        // French layout. Command drops Shift on a U.S., British or Spanish
        // one, so the key for ">" or ":" types "." with both held.
        // The layout is asked what Command alone types with the key: on
        // a Tifinagh layout the period needs no Shift without Command and
        // needs it with, so what the key types with Shift alone is ">".
        func alone(_ typed: String?) -> Shortcut.KeyName { { _, _ in typed } }
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(43, typed: ".", plain: ".", shift: true), keyName: alone(";")), "French")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(43, typed: ";", plain: ";"), keyName: alone(";")), "French, without Shift")
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(43, typed: ".", plain: ">", shift: true), keyName: alone(";")),
                      "Tifinagh – AZERTY")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(43, typed: ";", plain: "."), keyName: alone(";")),
                       "Tifinagh – AZERTY: that's Command-;")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: ">", shift: true), keyName: alone(".")),
                       "U.S.: Command->")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: ":", shift: true), keyName: alone(".")), "Spanish")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(47, typed: ">", plain: "Ю", shift: true), keyName: alone(".")), "Russian")
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(47, typed: ":", plain: ":", shift: true), keyName: alone(".")), "German")
        // Where the layout can't say, it goes by what Shift alone types.
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(43, typed: ".", plain: ".", shift: true), keyName: alone(nil)))
        XCTAssertFalse(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: ">", shift: true), keyName: alone(nil)))
        // It's asked about the key pressed, with Command and nothing else,
        // and only when Shift is held.
        var asked: [UInt16: NSEvent.ModifierFlags] = [:]
        let noting: Shortcut.KeyName = { asked[$0] = $1; return ";" }
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(47, typed: ".", plain: "."), keyName: noting))
        XCTAssertEqual(asked, [:])
        XCTAssertTrue(ClosedByEscape.takesAsCommand(try key(43, typed: ".", plain: ">", shift: true), keyName: noting))
        XCTAssertEqual(asked, [43: .command])
    }

    /// A plain window does nothing with it: that's what had to change.
    func testAPlainWindowPassesEscapeBy() {
        let closed = Closed()
        let window = NSWindow(contentViewController: content())
        window.isReleasedWhenClosed = false
        window.delegate = closed
        window.cancelOperation(nil)
        XCTAssertEqual(closed.times, 0)
        XCTAssertFalse(window is ClosedByEscape)
    }

    /// The alert about opening at login: Return for the button that does
    /// something about it, Escape for the one that only closes.
    func testTheLoginItemAlertTakesReturnAndEscape() {
        for turningOn in [true, false] {
            let alert = AppState.loginItemAlert(turningOn: turningOn, reason: "Operation not permitted.")
            XCTAssertEqual(alert.buttons.map(\.title), ["Open Login Items Settings", "OK"])
            XCTAssertEqual(alert.buttons[0].keyEquivalent, "\r")
            XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}")
            XCTAssertEqual(alert.buttons[1].keyEquivalentModifierMask, [])
            XCTAssertEqual(alert.messageText, turningOn ? "Couldn't Set ThockBox to Open at Login"
                                                        : "Couldn't Stop ThockBox Opening at Login")
            XCTAssertEqual(alert.informativeText, AppState.loginItemProblemText(reason: "Operation not permitted."))
        }
    }
}
