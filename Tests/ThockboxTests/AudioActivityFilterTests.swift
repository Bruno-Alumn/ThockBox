import XCTest
@testable import Thockbox

final class AudioActivityFilterTests: XCTestCase {
    private func counts(recording: Bool = true, pid: pid_t = 500, bundleID: String? = "us.zoom.xos") -> Bool {
        AudioActivityMonitor.countsAsCall(recording: recording, pid: pid, ownPID: 100, bundleID: bundleID)
    }

    func testAnotherAppRecordingIsACall() {
        XCTAssertTrue(counts())
        XCTAssertTrue(counts(bundleID: nil), "an app without a bundle ID still counts")
    }

    func testNotRecordingIsNot() {
        XCTAssertFalse(counts(recording: false))
    }

    func testThockBoxItselfIsNot() {
        XCTAssertFalse(counts(pid: 100))
    }

    /// "Hey Siri" and Voice Control listen all the time; counting them would
    /// keep sounds muted for good.
    func testAlwaysListeningServicesAreNot() {
        for id in AudioActivityMonitor.alwaysListening {
            XCTAssertFalse(counts(bundleID: id), id)
        }
        XCTAssertTrue(AudioActivityMonitor.alwaysListening.contains("com.apple.CoreSpeech"), "the one seen on a real Mac")
    }

    func testBundleIDIsOnlyLookedUpWhenNeeded() {
        var lookedUp = false
        func lookup() -> String? { lookedUp = true; return "us.zoom.xos" }
        _ = AudioActivityMonitor.countsAsCall(recording: false, pid: 500, ownPID: 100, bundleID: lookup())
        XCTAssertFalse(lookedUp, "skipped for processes that aren't recording")
    }

    private func media(playing: Bool = true, pid: pid_t = 500, bundleID: String? = "com.spotify.client") -> Bool {
        AudioActivityMonitor.countsAsMedia(playing: playing, pid: pid, ownPID: 100, bundleID: bundleID)
    }

    func testAnotherAppPlayingIsMedia() {
        XCTAssertTrue(media())
        XCTAssertFalse(media(playing: false))
        XCTAssertFalse(media(pid: 100), "ThockBox's own sound")
    }

    /// Alerts and spoken feedback aren't media; VoiceOver in particular
    /// would otherwise mute keys for a screen reader user.
    func testSystemSoundsAreNotMedia() {
        for id in AudioActivityMonitor.systemSounds {
            XCTAssertFalse(media(bundleID: id), id)
        }
        XCTAssertTrue(AudioActivityMonitor.systemSounds.contains("systemsoundserverd"), "the one seen on a real Mac")
        XCTAssertFalse(media(bundleID: "com.apple.CoreSpeech"), "Siri's listener holds output open")
    }

    // MARK: - Helpers

    /// A web page's sound is played by a process of WebKit's, for whichever
    /// app shows the page. Under Playing now it was "com.apple.WebKit.GPU",
    /// a name nobody knows an app by; seen with a browser playing a video.
    func testAHelpersSoundCountsAsItsApps() {
        XCTAssertEqual(AudioActivityMonitor.countedAs(bundleID: "com.apple.WebKit.GPU", isApp: false,
                                                      owner: "com.apple.Safari"), "com.apple.Safari")
        XCTAssertEqual(AudioActivityMonitor.countedAs(bundleID: "com.example.browser.helper", isApp: false,
                                                      owner: "com.example.browser"), "com.example.browser")
    }

    /// A game started by its launcher is the launcher's to macOS, and
    /// still the game to whoever is playing it.
    func testAnAppKeepsItsOwnNameWhoeverStartedIt() {
        XCTAssertEqual(AudioActivityMonitor.countedAs(bundleID: "com.example.game", isApp: true,
                                                      owner: "com.example.launcher"), "com.example.game")
    }

    /// With nobody else responsible for it, or no way to ask, it goes by
    /// its own ID as before.
    func testAProcessOnItsOwnKeepsItsName() {
        XCTAssertEqual(AudioActivityMonitor.countedAs(bundleID: "com.example.agent", isApp: false, owner: nil),
                       "com.example.agent")
        XCTAssertEqual(AudioActivityMonitor.countedAs(bundleID: "com.example.agent", isApp: false,
                                                      owner: "com.example.agent"), "com.example.agent")
    }

    /// "afplay" run in Terminal stays afplay (the caller names it by its
    /// process): unchecking Terminal would ignore everything played there.
    func testACommandLinePlayerIsNotItsTerminal() {
        var asked = 0
        func terminal() -> String? { asked += 1; return "com.apple.Terminal" }
        func isApp() -> Bool { asked += 1; return false }
        XCTAssertNil(AudioActivityMonitor.countedAs(bundleID: nil, isApp: isApp(), owner: terminal()))
        XCTAssertEqual(asked, 0, "and nothing is looked up for it")
    }

    func testAnAppsOwnerIsNotLookedUp() {
        var asked = 0
        func owner() -> String? { asked += 1; return "com.example.launcher" }
        _ = AudioActivityMonitor.countedAs(bundleID: "com.example.game", isApp: true, owner: owner())
        XCTAssertEqual(asked, 0)
    }

    /// macOS has no public call for this. If one of its versions stops
    /// answering, helpers go back to their own names, and this says so.
    func testMacOSCanBeAskedWhoAHelperWorksFor() {
        XCTAssertTrue(AudioActivityMonitor.namesHelpersByApp)
        // Nobody else answers for the first process on the Mac, and this
        // one isn't an app with a Dock icon.
        XCTAssertNil(AudioActivityMonitor.responsibleApp(for: 1))
        XCTAssertFalse(AudioActivityMonitor.isRegularApp(1))
    }
}
