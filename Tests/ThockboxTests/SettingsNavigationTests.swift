import AppKit
import XCTest
@testable import Thockbox

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testOpensOnTheLastPageUsed() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SettingsNavigation(defaults: defaults).page, .sound, "first time: Sound")
        SettingsNavigation(defaults: defaults).page = .activity
        XCTAssertEqual(SettingsNavigation(defaults: defaults).page, .activity)
        defaults.set(99, forKey: SettingsNavigation.lastPageKey)
        XCTAssertEqual(SettingsNavigation(defaults: defaults).page, .sound, "an unknown page falls back")
    }

    /// Settings looks again at what changes outside ThockBox when its window
    /// comes back to the front, not only when a page opens: with the window
    /// left open, Calendars access allowed in System Settings (as the Muting
    /// page asks) still read "can't see your calendars" on coming back.
    func testComingBackToTheWindowLooksAgain() {
        let window = MainWindow()
        var looked = 0
        window.refresh = { looked += 1 }
        window.followCounts = { _ in }
        window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertEqual(looked, 1)
    }

    /// The window is kept after it closes, with its page. On Activity that
    /// page follows the keystroke counts, which it only should while the
    /// window is open: closing says so, and so does the window coming back.
    func testTheCountsAreFollowedOnlyWhileTheWindowIsOpen() {
        // Closing asks the app which of its windows are left.
        _ = NSApplication.shared
        let window = MainWindow()
        var following: [Bool] = []
        window.followCounts = { following.append($0) }
        window.refresh = {}
        window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertEqual(following, [true])
        var seen = 0
        window.problemsSeen = { seen += 1 }
        window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(following, [true, false])
        XCTAssertEqual(seen, 1, "what went wrong isn't shown again the next time")
        window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertEqual(following, [true, false, true])
    }
}
