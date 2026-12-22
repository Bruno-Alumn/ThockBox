import XCTest
@testable import Thockbox

@MainActor
final class MenuStatsItemTests: XCTestCase {
    func testText() {
        XCTAssertEqual(MenuStatsItem.text(today: 0, wordsPerMinute: nil), "Today: no typing yet")
        XCTAssertEqual(MenuStatsItem.text(today: 1, wordsPerMinute: nil), "Today: \(1.formatted()) key")
        XCTAssertEqual(MenuStatsItem.text(today: 6850, wordsPerMinute: 62),
                       "Today: \(6850.formatted()) keys · \(62.formatted()) wpm")
    }

    /// One key, many keys and the speed are all written in the region's
    /// digits. Only the count of many keys was: "Today: ٦٬٨٥٠ keys · 62 wpm",
    /// and "Today: 1 key" on the same line a moment earlier.
    func testEveryNumberIsInTheSameDigits() {
        XCTAssertDigitsOfTheRegion(MenuStatsItem.text(today: 1, wordsPerMinute: nil))
        XCTAssertDigitsOfTheRegion(MenuStatsItem.text(today: 6850, wordsPerMinute: 62))
    }

    /// What VoiceOver is given for the line: words, where the line itself
    /// has "·" and "wpm".
    func testSpokenText() {
        XCTAssertEqual(MenuStatsItem.spoken(today: 0, wordsPerMinute: nil), "Today: no typing yet")
        XCTAssertEqual(MenuStatsItem.spoken(today: 1, wordsPerMinute: nil), "Today: \(1.formatted()) key")
        XCTAssertEqual(MenuStatsItem.spoken(today: 6850, wordsPerMinute: nil), "Today: \(6850.formatted()) keys")
        XCTAssertEqual(MenuStatsItem.spoken(today: 6850, wordsPerMinute: 62),
                       "Today: \(6850.formatted()) keys, \(62.formatted()) words per minute")
        XCTAssertDigitsOfTheRegion(MenuStatsItem.spoken(today: 6850, wordsPerMinute: 62))
    }

    /// The line in the menu carries the spoken text, as both its title and
    /// its label for VoiceOver, and still shows the short one.
    func testTheMenuLineIsReadAsWords() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // A minute of typing today, 310 keys: 62 words a minute.
        var hours = Array(repeating: 0, count: 24)
        hours[9] = 310
        defaults.set(KeystrokeStats.dayStamp(Date()), forKey: "statsTodayStamp")
        defaults.set(310, forKey: "statsToday")
        defaults.set(hours, forKey: "statsTodayByHour")
        defaults.set(60.0, forKey: "statsTypingSeconds")
        let state = AppState(defaults: defaults)
        MenuStatsItem.shared.install(state: state)

        // The menu bar menu, as far as the line cares: a status, a divider
        // to go above, and the two items that say which menu this is.
        let menu = NSMenu()
        menu.addItem(withTitle: "Playing Cream", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        defer { NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu) }

        let line = try XCTUnwrap(menu.items.first { $0.title.hasPrefix("Today:") })
        let spoken = "Today: \(310.formatted()) keys, \(62.formatted()) words per minute"
        XCTAssertEqual(line.title, "Today: \(310.formatted()) keys · \(62.formatted()) wpm")
        XCTAssertEqual(line.accessibilityTitle(), spoken)
        XCTAssertEqual(line.accessibilityLabel(), spoken)
    }
}
