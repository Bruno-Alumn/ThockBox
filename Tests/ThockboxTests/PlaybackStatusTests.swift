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

    /// A timed off that ends more than a day from now says which day. A
    /// script can set any date (`set off until to …`), and three days
    /// ahead the status read "Sounds off until 9:00 AM", as if that were
    /// tomorrow morning. Within a day, which is all the menu's Turn Off For
    /// sets, the time alone is enough.
    func testATimedOffMoreThanADayAheadSaysTheDay() {
        let now = Date()
        let soon = now.addingTimeInterval(4 * 3600)
        let far = now.addingTimeInterval(3 * 86_400)
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let dayAndTime = Date.FormatStyle(date: .abbreviated, time: .shortened)
        XCTAssertEqual(PlaybackStatus.off(shortcut: "⌃⌘K", until: soon).title, "Sounds off until \(soon.formatted(time))")
        XCTAssertEqual(PlaybackStatus.off(shortcut: "⌃⌘K", until: far).title, "Sounds off until \(far.formatted(dayAndTime))")
        XCTAssertNotEqual(far.formatted(dayAndTime), far.formatted(time), "the day is part of it")
        // A day ahead to the second, as "for 1440 minutes" in Shortcuts sets it.
        XCTAssertEqual(PlaybackStatus.time(of: now.addingTimeInterval(86_400 - 1), now: now),
                       now.addingTimeInterval(86_400 - 1).formatted(time))
        XCTAssertEqual(PlaybackStatus.time(of: now.addingTimeInterval(86_400), now: now),
                       now.addingTimeInterval(86_400).formatted(dayAndTime))
    }

    func testWording() {
        XCTAssertEqual(status(mute: .app("Safari")).title, "Muted in Safari")
        XCTAssertEqual(status(enabled: false).detail, "Turn it on here or with ⌃⌘K.")
        XCTAssertNil(status().detail)
    }
}
