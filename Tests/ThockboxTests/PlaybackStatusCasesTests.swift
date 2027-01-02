import AppKit
import XCTest
@testable import Thockbox

/// Every status the menu and Settings can show, and every reason for a
/// mute: each has its words and its symbol, and the status is picked right
/// from whatever is going on at once.
final class PlaybackStatusCasesTests: XCTestCase {
    /// One of every reason for a mute, with and without a name where it
    /// can have one. The switch has no default: a new reason doesn't
    /// compile until it's listed here, and so tested below.
    private let mutes: [AutomaticMute] = {
        let all: [AutomaticMute] = [.call, .meeting, .screenLocked, .media("Music"), .media(nil), .screenShared,
                                    .speakers, .keyboard("Keychron K2"), .app("Safari"), .game("Portal"), .quietHours, .place("Office"),
                                    .place(nil), .idle]
        for mute in all {
            switch mute {
            case .call, .meeting, .screenLocked, .media, .screenShared, .speakers, .keyboard, .app, .game, .quietHours,
                 .place, .idle: break
            }
        }
        return all
    }()

    private let later = Date(timeIntervalSince1970: 2_000_000_000)

    /// One of every status. No default here either.
    private var statuses: [PlaybackStatus] {
        let all: [PlaybackStatus] = [.needsAccess, .off(shortcut: "⌃⌘K"), .off(shortcut: "⌃⌘K", until: later),
                                     .blocked(app: "Terminal"), .playing(pack: "Cream")] + mutes.map { .muted($0) }
        for status in all {
            switch status {
            case .needsAccess, .off, .blocked, .muted, .playing: break
            }
        }
        return all
    }

    /// The first thing that stops sound is the one shown, for every
    /// combination of what can be going on: no access, then turned off,
    /// then another app's secure input, then a mute. Only with none of
    /// them is it playing.
    func testTheStatusIsPickedFromEveryCombination() {
        for trusted in [true, false] {
            for enabled in [true, false] {
                for secure in [nil, "Terminal"] {
                    for mute in [nil, AutomaticMute.call, .idle] {
                        for until in [nil, later] {
                            let status = PlaybackStatus.from(trusted: trusted, enabled: enabled, offUntil: until,
                                                             shortcut: "⌥⌘S", secureInputApp: secure, mute: mute,
                                                             pack: "Oreo")
                            let expected: PlaybackStatus
                            if !trusted {
                                expected = .needsAccess
                            } else if !enabled {
                                expected = .off(shortcut: "⌥⌘S", until: until)
                            } else if secure != nil {
                                expected = .blocked(app: "Terminal")
                            } else if let mute {
                                expected = .muted(mute)
                            } else {
                                expected = .playing(pack: "Oreo")
                            }
                            XCTAssertEqual(status, expected, "\(trusted) \(enabled) \(secure ?? "-") \(String(describing: mute))")
                            XCTAssertEqual(status.isPlaying, trusted && enabled && secure == nil && mute == nil)
                        }
                    }
                }
            }
        }
    }

    /// Every status has a title of its own, and a title names what it's
    /// about: the app, the game, the place, the set.
    func testEveryStatusHasATitleOfItsOwn() {
        let titles = statuses.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count, "\(titles)")
        for title in titles {
            XCTAssertFalse(title.isEmpty)
            XCTAssertFalse(title.hasSuffix("."), "a title, not a sentence: \(title)")
        }
        XCTAssertEqual(PlaybackStatus.needsAccess.title, "Needs Accessibility access")
        XCTAssertEqual(PlaybackStatus.off(shortcut: "⌃⌘K").title, "Sounds off")
        XCTAssertTrue(PlaybackStatus.off(shortcut: "⌃⌘K", until: later).title.hasPrefix("Sounds off until "))
        XCTAssertEqual(PlaybackStatus.blocked(app: "Terminal").title, "Paused by Terminal")
        XCTAssertEqual(PlaybackStatus.playing(pack: "Cream").title, "Playing Cream")
        XCTAssertEqual(mutes.map { PlaybackStatus.muted($0).title }, [
            "Muted during a call", "Muted during a calendar event", "Muted while locked",
            "Muted while Music plays", "Muted while media plays", "Muted while sharing", "Muted on speakers",
            "Muted while Keychron K2 is connected", "Muted in Safari", "Muted while playing Portal", "Muted during quiet hours", "Muted at Office",
            "Muted away from your places", "Muted after inactivity",
        ])
    }

    /// Every status and every reason has a symbol that macOS can draw. A
    /// name it doesn't know shows as an empty space beside the title.
    func testEverySymbolIsOneMacOSHas() {
        for status in statuses {
            XCTAssertNotNil(NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil),
                            "\(status.symbol) for \(status.title)")
        }
        for mute in mutes {
            XCTAssertEqual(PlaybackStatus.muted(mute).symbol, mute.symbol, "a mute shows its reason's symbol")
        }
        // Each kind of reason has a symbol of its own, so two mutes can be
        // told apart at a glance.
        let kinds: [AutomaticMute] = [.call, .meeting, .screenLocked, .media(nil), .screenShared, .speakers,
                                      .keyboard("K"), .app("A"), .game("G"), .quietHours, .place(nil), .idle]
        XCTAssertEqual(Set(kinds.map(\.symbol)).count, kinds.count)
        XCTAssertEqual(Set(statuses.filter { if case .muted = $0 { false } else { true } }.map(\.symbol)).count, 4,
                       "no access, off, blocked and playing")
    }

    /// The statuses that need a sentence of explanation have one, and it
    /// says what to press or which app; the others have none, so the menu
    /// shows no empty line.
    func testOnlyTheStatusesThatNeedExplainingHaveADetail() throws {
        for status in statuses {
            switch status {
            case .needsAccess:
                XCTAssertTrue(try XCTUnwrap(status.detail).contains("System Settings"))
            case .off:
                XCTAssertEqual(status.detail, "Turn it on here or with ⌃⌘K.")
            case .blocked:
                XCTAssertTrue(try XCTUnwrap(status.detail).hasPrefix("Terminal has secure input on"))
                XCTAssertTrue(try XCTUnwrap(status.detail).hasSuffix("quit and reopen Terminal."))
            case .muted(.idle):
                XCTAssertEqual(status.detail, "Press any key to wake it.")
            case .muted(.speakers):
                XCTAssertTrue(try XCTUnwrap(status.detail).contains("Connect headphones"))
            case .muted, .playing:
                XCTAssertNil(status.detail, status.title)
            }
        }
    }

    /// Only what the user has to do something about asks for attention, and
    /// only playing counts as playing.
    func testAttentionAndPlayingForEveryStatus() {
        for status in statuses {
            switch status {
            case .needsAccess, .blocked:
                XCTAssertTrue(status.needsAttention, status.title)
                XCTAssertFalse(status.isPlaying, status.title)
            case .off, .muted:
                XCTAssertFalse(status.needsAttention, status.title)
                XCTAssertFalse(status.isPlaying, status.title)
            case .playing:
                XCTAssertFalse(status.needsAttention, status.title)
                XCTAssertTrue(status.isPlaying, status.title)
            }
        }
    }

    /// Every reason says why in a sentence (AppleScript's `mute reason`
    /// and the Shortcuts actions read it), naming the app or the place
    /// when there is one.
    func testEveryReasonSaysWhyInASentence() {
        let messages = mutes.map(\.message)
        XCTAssertEqual(Set(messages).count, messages.count, "\(messages)")
        for message in messages {
            XCTAssertTrue(message.hasPrefix("Muted "), message)
            XCTAssertTrue(message.hasSuffix("."), message)
        }
        XCTAssertEqual(AutomaticMute.media("Music").message, "Muted while Music plays sound.")
        XCTAssertEqual(AutomaticMute.media(nil).message, "Muted while another app plays sound.")
        XCTAssertEqual(AutomaticMute.keyboard("Keychron K2").message, "Muted while Keychron K2 is connected.")
        XCTAssertEqual(AutomaticMute.app("Safari").message, "Muted in Safari.")
        XCTAssertEqual(AutomaticMute.game("Portal").message, "Muted while playing Portal.")
        XCTAssertEqual(AutomaticMute.place("Office").message, "Muted at Office.")
        XCTAssertEqual(AutomaticMute.place(nil).message, "Muted away from your places.")
    }

    /// For Play Anyway, a reason is the same reason while it lasts: any
    /// place is still "a place", any media still "media" and any keyboard
    /// still "a keyboard", so renaming a place, or a second app starting to
    /// play or keyboard plugged in, doesn't mute again. Another
    /// app or another game in front is another reason.
    func testWhichReasonsCountAsTheSameForPlayAnyway() {
        for (i, a) in mutes.enumerated() {
            for (j, b) in mutes.enumerated() {
                let bothPlaces = [a, b].allSatisfy { if case .place = $0 { true } else { false } }
                let bothMedia = [a, b].allSatisfy { if case .media = $0 { true } else { false } }
                XCTAssertEqual(a.isSame(as: b), i == j || bothPlaces || bothMedia, "\(a) and \(b)")
            }
        }
        XCTAssertTrue(AutomaticMute.place("Home").isSame(as: .place("Home, renamed")))
        XCTAssertTrue(AutomaticMute.media("Music").isSame(as: .media(nil)))
        XCTAssertTrue(AutomaticMute.keyboard("Keychron K2").isSame(as: .keyboard("HHKB")))
        XCTAssertFalse(AutomaticMute.app("Safari").isSame(as: .app("Mail")))
        XCTAssertFalse(AutomaticMute.game("Portal").isSame(as: .game("Hades")))
        XCTAssertFalse(AutomaticMute.app("Portal").isSame(as: .game("Portal")))
    }
}
