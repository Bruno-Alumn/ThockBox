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
        XCTAssertFalse(window.isVisible)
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
