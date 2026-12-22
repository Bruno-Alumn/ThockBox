import AppKit
import XCTest
@testable import Thockbox

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testOpensOnTheLastPageUsed() {
        let suite = "ThockboxTests.\(UUID().uuidString)"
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
        window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertEqual(looked, 1)
    }
}
