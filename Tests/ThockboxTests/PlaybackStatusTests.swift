import XCTest
@testable import Thockbox

final class PlaybackStatusTests: XCTestCase {
    private func status(trusted: Bool = true, enabled: Bool = true, secure: String? = nil,
                        mute: AutomaticMute? = nil) -> PlaybackStatus {
        .from(trusted: trusted, enabled: enabled, shortcut: "⌃⌘K", secureInputApp: secure, mute: mute, pack: "Cream")
    }

    /// The first thing that stops sound is the one shown.
    func testPriority() {
        XCTAssertEqual(status(), .playing(pack: "Cream"))
        XCTAssertEqual(status(mute: .idle), .muted(.idle))
        XCTAssertEqual(status(secure: "Terminal", mute: .idle), .blocked(app: "Terminal"))
        XCTAssertEqual(status(enabled: false, secure: "Terminal"), .off(shortcut: "⌃⌘K", until: nil))
        XCTAssertEqual(status(trusted: false, enabled: false), .needsAccess)
    }

    func testOnlyProblemsAskForAttention() {
        XCTAssertTrue(status(trusted: false).needsAttention)
        XCTAssertTrue(status(secure: "Terminal").needsAttention)
        XCTAssertFalse(status(enabled: false).needsAttention, "turning sounds off is a choice")
        XCTAssertFalse(status(mute: .call).needsAttention)
        // What asks for attention has nothing in it that's said another
        // way (a day, a time, a shortcut): its title is read as it is.
        for problem in [status(trusted: false), status(secure: "Terminal")] {
            XCTAssertEqual(problem.spokenTitle(), problem.title)
        }
    }

    /// The menu bar icon only looks "on" when keys actually make a sound.
    func testIconIsOnOnlyWhilePlaying() {
        XCTAssertTrue(status().isPlaying)
        XCTAssertFalse(status(trusted: false).isPlaying, "no access, nothing plays")
        XCTAssertFalse(status(secure: "Terminal").isPlaying, "blocked by secure input")
        XCTAssertFalse(status(enabled: false).isPlaying)
        XCTAssertFalse(status(mute: .idle).isPlaying)
    }

    /// The icon without its waves is what muted sounds show too, not only
    /// sounds turned off, and what describes it says both. During a call
    /// the menu bar icon was described to VoiceOver as "sounds off", over
    /// a menu whose Sounds On was still ticked.
    func testTheOffIconIsDescribedAsOffOrMuted() {
        XCTAssertEqual(MenuBarIcon.on.accessibilityDescription, "ThockBox, sounds on")
        XCTAssertEqual(MenuBarIcon.off.accessibilityDescription, "ThockBox, sounds off or muted")
        XCTAssertEqual(MenuBarIcon.offDimmed.accessibilityDescription, "ThockBox, sounds off or muted")
        // The Dock icon that follows sounds goes gray in the same states.
        XCTAssertTrue(DockIconStyle.followsSounds.isGraphite(soundsPlaying: status(mute: .call).isPlaying))
        XCTAssertEqual(DockIconStyle.followsSounds.title, "Graphite while sounds are off or muted")
    }

    /// When a timed off ends: the time alone while that says it, the day
    /// too once it wouldn't. "Sounds off until 2:30 PM" at 2:30 PM was what
    /// the Shortcuts action's 24 hours showed, and a script's date days
    /// ahead looked like later today.
    func testATimedOffSaysTheDayWhenTheTimeAloneWouldMislead() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // June 1, 2027 is a Tuesday.
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 6, year: Int = 2027) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
        }
        // The space before AM and PM is a narrow one on newer systems.
        func text(_ until: Date, at now: Date, prefix: String = "") -> String {
            PlaybackStatus.resumeTime(until, now: now, calendar: calendar, bareTimePrefix: prefix)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let afternoon = try date(1, 14, 30)
        XCTAssertEqual(text(try date(1, 15, 30), at: afternoon), "3:30 PM", "1 Hour")
        XCTAssertEqual(text(try date(1, 23, 59), at: afternoon), "11:59 PM", "later today")
        XCTAssertEqual(text(try date(2, 8), at: try date(1, 23)), "8:00 AM", "Until 8 AM, chosen in the evening")
        XCTAssertEqual(text(try date(2, 0, 30), at: try date(1, 23, 30)), "12:30 AM", "1 Hour, just before midnight")
        XCTAssertEqual(text(try date(1, 15, 30), at: afternoon, prefix: "at "), "at 3:30 PM")

        let aDayOn = text(try date(2, 14, 30), at: afternoon, prefix: "at ")
        XCTAssertTrue(aDayOn.hasPrefix("Wed") && aDayOn.hasSuffix("2:30 PM"), "Shortcuts' 24 hours: \(aDayOn)")
        let morning = text(try date(2, 8), at: try date(1, 9))
        XCTAssertTrue(morning.hasPrefix("Wed") && morning.hasSuffix("8:00 AM"), "Until 8 AM, chosen in the morning: \(morning)")
        let sixDaysOn = text(try date(7, 9), at: afternoon)
        XCTAssertTrue(sixDaysOn.hasPrefix("Mon"), sixDaysOn)
        let aWeekOn = text(try date(8, 9), at: afternoon)
        XCTAssertTrue(aWeekOn.contains("Jun 8") && aWeekOn.hasSuffix("9:00 AM"), "Tuesday again: the date says which. \(aWeekOn)")
        XCTAssertFalse(aWeekOn.contains("2027"), "this year goes without saying")
        let nextYear = text(try date(3, 9, month: 1, year: 2028), at: afternoon)
        XCTAssertTrue(nextYear.contains("Jan 3") && nextYear.contains("2028"), nextYear)

        // As VoiceOver is given it: the day and the month in full. "Wed"
        // and "Jun" are for the eye, and a voice reads them as they are.
        func said(_ until: Date, at now: Date, prefix: String = "") -> String {
            PlaybackStatus.resumeTime(until, now: now, calendar: calendar, bareTimePrefix: prefix, spoken: true)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(said(try date(1, 15, 30), at: afternoon, prefix: "at "), "at 3:30 PM", "a time is a time")
        let saidADayOn = said(try date(2, 14, 30), at: afternoon, prefix: "at ")
        XCTAssertTrue(saidADayOn.hasPrefix("Wednesday") && saidADayOn.hasSuffix("2:30 PM"), saidADayOn)
        XCTAssertTrue(said(try date(7, 9), at: afternoon).hasPrefix("Monday"))
        let saidAWeekOn = said(try date(8, 9), at: afternoon)
        XCTAssertTrue(saidAWeekOn.contains("June 8") && saidAWeekOn.hasSuffix("9:00 AM") && !saidAWeekOn.contains("2027"), saidAWeekOn)
        let saidNextYear = said(try date(3, 9, month: 1, year: 2028), at: afternoon)
        XCTAssertTrue(saidNextYear.contains("January 3") && saidNextYear.contains("2028"), saidNextYear)
        let off = PlaybackStatus.off(shortcut: "⌃⌘K", until: try date(2, 14, 30))
        XCTAssertEqual(off.spokenTitle(now: afternoon, calendar: calendar).replacingOccurrences(of: "\u{202F}", with: " "),
                       "Sounds off until \(saidADayOn)")
        // The rest is said as it's shown.
        for other in [PlaybackStatus.needsAccess, .off(shortcut: "⌃⌘K"), .blocked(app: "Terminal"), .muted(.call), .playing(pack: "Cream")] {
            XCTAssertEqual(other.spokenTitle(), other.title)
        }

        // What the menu and the sidebar show.
        let now = Date()
        XCTAssertEqual(PlaybackStatus.off(shortcut: "⌃⌘K", until: now.addingTimeInterval(60)).title,
                       "Sounds off until \(PlaybackStatus.resumeTime(now.addingTimeInterval(60), now: now))")
    }

    func testWording() {
        XCTAssertEqual(status(mute: .app("Safari")).title, "Muted in Safari")
        XCTAssertEqual(status(enabled: false).detail, "Turn it on here or with ⌃⌘K.")
        XCTAssertNil(status().detail)
    }
}
