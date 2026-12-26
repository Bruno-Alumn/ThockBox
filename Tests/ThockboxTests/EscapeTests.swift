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

    /// What the window does with the message macOS sends for Escape (and
    /// for Command-period).
    func testEscapeClosesWhatsNew() {
        let closed = Closed()
        let window = WhatsNewWindow.window(showing: content(), delegate: closed)
        XCTAssertEqual(closed.times, 0)
        window.cancelOperation(nil)
        XCTAssertEqual(closed.times, 1, "closed, as Done closes it")
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertFalse(window.isReleasedWhenClosed, "it's kept, and asked whether it's up")
    }

    /// A plain window does nothing with it: that's what had to change.
    func testAPlainWindowPassesEscapeBy() {
        let closed = Closed()
        let window = NSWindow(contentViewController: content())
        window.isReleasedWhenClosed = false
        window.delegate = closed
        window.cancelOperation(nil)
        XCTAssertEqual(closed.times, 0)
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
