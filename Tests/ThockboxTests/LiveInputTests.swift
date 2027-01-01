import AppKit
import XCTest
@testable import Thockbox

/// What only macOS can answer: whether it gives ThockBox a shortcut and
/// monitors, and takes them back. They take the shortcut from every other
/// app and hear what's typed and clicked, if only for a moment, so they
/// run where nobody is using the Mac: on GitHub's, for every pull request.
final class LiveInputTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
                          "someone may be typing on this Mac")
    }

    func testMacOSGivesAShortcutAndTakesItBack() {
        let centre = SystemHotKeys()
        let shortcut = Shortcut(keyCode: 111, flags: [.control, .option, .shift, .command], key: "F12")
        var hotKey = GlobalHotKey(shortcut, from: centre) {}
        XCTAssertNotNil(hotKey)
        hotKey = nil
        XCTAssertNotNil(GlobalHotKey(shortcut, from: centre) {}, "free again once released")
    }

    func testMacOSGivesMonitorsAndTakesThemBack() {
        let listener = KeyListener()
        listener.start(hearing: SystemInput())
        defer { listener.stop() }
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "off by default")
        listener.listensToMouse = true
        XCTAssertFalse(listener.mouseMonitors.isEmpty)
        listener.listensToMouse = false
        XCTAssertTrue(listener.mouseMonitors.isEmpty)
    }
}
