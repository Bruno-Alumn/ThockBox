import AppKit
import CoreAudio
import XCTest
@testable import Thockbox

/// What only macOS can answer: whether it gives ThockBox a shortcut and
/// monitors, and takes them back, says when the display sleeps, and what a
/// sound device is called. They take the shortcut from every other app,
/// hear what's typed and clicked and turn the display off, if only for a
/// moment, so they run where nobody is using the Mac: on GitHub's, for
/// every pull request.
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

    /// Where macOS lets the tests have a tap, it's on from the start, and on
    /// again when asked after being off. Where it doesn't, monitors stand in.
    func testMacOSGivesATapOrMonitorsStandIn() throws {
        let listener = KeyListener()
        listener.start(hearing: SystemInput())
        let hasTap = listener.usesKeyTap
        listener.stop()
        XCTAssertFalse(listener.usesKeyTap)
        XCTAssertEqual(hasTap, CGPreflightListenEventAccess())

        let input = SystemInput()
        var nothing = 0
        let tap = input.makeKeyTap(1 << CGEventType.keyDown.rawValue, { _, _, event, _ in .passUnretained(event) }, &nothing)
        XCTAssertEqual(tap != nil, hasTap)
        guard let tap else { return print("LiveInputTests: no tap for the tests on this Mac") }
        print("LiveInputTests: macOS gave a tap")
        defer { CFMachPortInvalidate(tap) }
        XCTAssertTrue(CGEvent.tapIsEnabled(tap: tap))
        input.enableKeyTap(tap, false)
        XCTAssertFalse(CGEvent.tapIsEnabled(tap: tap))
        input.enableKeyTap(tap, true)
        XCTAssertTrue(CGEvent.tapIsEnabled(tap: tap))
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

    /// On Bluetooth the engine pauses only while the display is asleep, so
    /// that the Mac can go to sleep by itself: for that macOS has to say
    /// that the display is, and when it no longer is.
    func testTheEngineFollowsTheDisplaysSleep() throws {
        #if arch(x86_64)
        try XCTSkipIf(true, "the display of GitHub's Intel Macs never sleeps")
        #endif
        func run(_ tool: String, _ arguments: String...) throws {
            try Process.run(URL(fileURLWithPath: tool), arguments: arguments).waitUntilExit()
        }
        func wait(until done: () -> Bool) {
            let end = Date().addingTimeInterval(20)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.latencyInstead = 0.2
        try engine.start()
        defer { engine.stop() }
        func look() { engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1)) }
        look()
        XCTAssertTrue(engine.isRunning, "the display is on")

        try run("/usr/bin/pmset", "displaysleepnow")
        wait { engine.displayIsAsleep() }
        XCTAssertTrue(engine.displayIsAsleep())
        look()
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        XCTAssertFalse(engine.isRunning)

        try run("/usr/bin/caffeinate", "-u", "-t", "1")
        wait { engine.isRunning }
        XCTAssertTrue(engine.isRunning, "as the display wakes")
        XCTAssertFalse(engine.displayIsAsleep())
    }

    /// A display's speakers are known by their name, as the device has it:
    /// one made for the test, which only this process sees.
    func testASoundDeviceIsKnownByItsName() {
        for (name, isSpeaker) in [("Studio Display Speakers", true), ("USB Headset", false)] {
            var id = AudioDeviceID(kAudioObjectUnknown)
            let device: [String: Any] = [kAudioAggregateDeviceNameKey: name, kAudioAggregateDeviceIsPrivateKey: 1,
                                         kAudioAggregateDeviceUIDKey: UUID().uuidString]
            XCTAssertEqual(AudioHardwareCreateAggregateDevice(device as CFDictionary, &id), noErr)
            XCTAssertEqual(AudioDevices.isSpeaker(id), isSpeaker, name)
            AudioHardwareDestroyAggregateDevice(id)
        }
    }
}
