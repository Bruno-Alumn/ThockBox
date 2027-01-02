import AVFoundation
import CoreAudio
import XCTest
@testable import Thockbox

/// Output devices that come and go, and a default that changes, on a Mac
/// whose devices are the test's: the engine is pointed at the right one
/// once each time, keeps playing, and stays where it is while nothing
/// changed. The engine renders in memory, so nothing is heard and no
/// sound device is needed.
final class OutputHotPlugTests: XCTestCase {
    private static let sounds = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds")
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // Numbers no real device has.
    private let speakers = AudioDevices.Device(id: 900_001, uid: "speakers", name: "Speakers")
    private let headphones = AudioDevices.Device(id: 900_002, uid: "headphones", name: "Headphones")
    /// The same headphones plugged in again: a device gets a new number each time.
    private let headphonesAgain = AudioDevices.Device(id: 900_003, uid: "headphones", name: "Headphones")
    private let display = AudioDevices.Device(id: 900_004, uid: "display", name: "Display")

    /// What the system would say of its sound devices.
    private final class Mac {
        var devices: [AudioDevices.Device]
        var defaultOutput: AudioDeviceID
        init(_ devices: [AudioDevices.Device]) {
            self.devices = devices
            defaultOutput = devices[0].id
        }
    }

    /// An app on `mac` with sounds on and Cream loaded, as after launch.
    private func state(on mac: Mac) throws -> AppState {
        let state = AppState(defaults: defaults) { _, _ in true }
        state.tracksHead = false
        let loud = [speakers.id, display.id]
        state.listOutputs = { mac.devices }
        state.defaultOutput = { mac.defaultOutput }
        state.playsOutLoud = { loud.contains($0) }
        try state.engine.renderInMemory()
        state.reloadPacks(bundled: Self.sounds, added: FileManager.default.temporaryDirectory
            .appendingPathComponent("OutputHotPlugTests-no-sets-\(UUID().uuidString)"))
        state.selectedPackID = "cream"
        // The app's own start points the engine and starts it.
        state.outputRouteChanged()
        state.enabled = false
        state.enabled = true
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here")
        return state
    }

    /// Whether a key is heard.
    private func plays(_ state: AppState) throws -> Bool {
        guard state.engine.isRunning, state.engine.playKey(keyClass: .space, up: false, x: 0.5) else { return false }
        let out = try state.engine.renderSound(frames: 4_800)
        for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
        return zip(out.left, out.right).contains { $0.0 != 0 || $0.1 != 0 }
    }

    /// How often the engine is pointed at a device while `change` runs.
    private func pointings(_ state: AppState, during change: () -> Void) -> Int {
        let before = state.engine.outputDeviceChanges
        change()
        return state.engine.outputDeviceChanges - before
    }

    /// With System Default chosen, sound follows the default: headphones
    /// plugged in get it, and the speakers get it back. Each change
    /// restarts the engine once, and the notifications that come in a
    /// burst with it restart nothing.
    func testSoundFollowsTheDefaultOutput() throws {
        let mac = Mac([speakers])
        let state = try state(on: mac)
        defer { state.enabled = false }
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(state.outputIsSpeaker)
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers, headphones]
        XCTAssertEqual(pointings(state) { state.outputRouteChanged() }, 0, "plugged in, but not the default")
        mac.defaultOutput = headphones.id
        XCTAssertEqual(pointings(state) { state.outputRouteChanged() }, 1)
        XCTAssertEqual(pointings(state) { for _ in 0..<5 { state.outputRouteChanged() } }, 0, "nothing changed since")
        XCTAssertEqual(state.activeOutputUID, "headphones")
        XCTAssertNil(state.engine.outputDeviceID, "the engine is given the default, not a device of its own")
        XCTAssertFalse(state.outputIsSpeaker)
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        XCTAssertEqual(pointings(state) { for _ in 0..<5 { state.outputRouteChanged() } }, 1)
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(try plays(state))
        XCTAssertNil(state.outputDeviceUID, "still System Default")
    }

    /// A picked device that is unplugged hands the sound to the default,
    /// and gets it back when it's plugged in again, under its new number.
    /// It stays the picked one all along.
    func testAPickedDeviceLeavesAndComesBack() throws {
        let mac = Mac([speakers, headphones])
        let state = try state(on: mac)
        defer { state.enabled = false }
        XCTAssertEqual(pointings(state) { state.outputDeviceUID = "headphones" }, 1)
        XCTAssertEqual(state.activeOutputUID, "headphones")
        XCTAssertEqual(state.engine.outputDeviceID, headphones.id, "the engine is given that device")
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers]
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 1)
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertNil(state.engine.outputDeviceID, "and then the default")
        XCTAssertTrue(try plays(state))

        // The default changes while it's away: followed, as with no device picked.
        mac.devices = [speakers, display]
        mac.defaultOutput = display.id
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 1)
        XCTAssertEqual(state.activeOutputUID, "display")
        XCTAssertNil(state.engine.outputDeviceID)

        mac.devices = [speakers, display, headphonesAgain]
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 1)
        XCTAssertEqual(state.activeOutputUID, "headphones")
        XCTAssertEqual(state.engine.outputDeviceID, headphonesAgain.id, "the device again, by its new number")
        XCTAssertTrue(try plays(state))
        XCTAssertEqual(state.outputDeviceUID, "headphones")
        XCTAssertEqual(state.outputDeviceName, "Headphones")
    }

    /// Each device has its own volume, which comes back with it.
    func testADevicesVolumeComesBackWithIt() throws {
        let mac = Mac([speakers])
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.saveVolume(0.25)

        mac.devices = [speakers, headphones]
        mac.defaultOutput = headphones.id
        state.outputRouteChanged()
        XCTAssertEqual(state.volume, 0.25, "a device seen for the first time starts where the last one was")
        state.saveVolume(0.75)

        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()
        XCTAssertEqual(state.volume, 0.25)
        XCTAssertEqual(state.engine.volume, 0.25)

        mac.devices = [speakers, headphonesAgain]
        mac.defaultOutput = headphonesAgain.id
        state.outputRouteChanged()
        XCTAssertEqual(state.volume, 0.75)
        XCTAssertEqual(state.engine.volume, 0.75)
        XCTAssertEqual(AppState(defaults: defaults).volume, 0.75, "and it's what is saved")
    }

    /// While sounds are off nothing is pointed anywhere, however the
    /// devices change. When they come back the engine is pointed once, at
    /// where sound goes by then.
    func testDevicesChangingWhileSoundsAreOffArePickedUpWhenTheyComeBack() throws {
        let mac = Mac([speakers])
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.enabled = false

        XCTAssertEqual(pointings(state) {
            mac.devices = [speakers, headphones]
            mac.defaultOutput = headphones.id
            state.outputRouteChanged()
            mac.devices = [speakers]
            mac.defaultOutput = speakers.id
            state.outputRouteChanged()
            mac.devices = [speakers, headphonesAgain]
            mac.defaultOutput = headphonesAgain.id
            state.outputRouteChanged()
        }, 0)
        XCTAssertFalse(state.engine.isRunning)

        XCTAssertEqual(pointings(state) { state.enabled = true }, 1)
        XCTAssertEqual(state.activeOutputUID, "headphones")
        XCTAssertTrue(try plays(state))
        XCTAssertEqual(pointings(state) {
            state.enabled = false
            state.enabled = true
            state.outputRouteChanged()
        }, 0, "and not again")
    }

    /// When the output changed while sounds were off, turning sounds back on
    /// points the engine directly at the new device (instead of starting on
    /// the device that left), and retries automatically if that start fails.
    func testAStartThatFailsStillPointsTheEngineWhereSoundGoes() throws {
        struct NotReady: Error {}
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.engine.retryDelay = 0.01
        XCTAssertEqual(state.activeOutputUID, "headphones")
        state.enabled = false
        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()

        var failures = 1
        state.engine.startFailure = {
            guard failures > 0 else { return nil }
            failures -= 1
            return NotReady()
        }
        XCTAssertEqual(pointings(state) { state.enabled = true }, 1)
        XCTAssertEqual(failures, 0, "the start was tried on the new device, and failed once")
        let deadline = Date().addingTimeInterval(2)
        while !state.engine.isRunning, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(try plays(state))
        XCTAssertEqual(pointings(state) {
            state.enabled = false
            state.enabled = true
        }, 0, "and not again")
    }

    /// With "Playing on speakers" muting, unplugging the headphones
    /// stops the sound without starting the engine on speakers, and
    /// plugging them in brings it back in a single restart (even with
    /// spatial audio on).
    func testHeadphonesLeavingMuteAndReturningPlay() throws {
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.headphonesOnly = true
        state.spatialAudio = true
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        let restartsBeforeLeave = state.engine.restarts
        XCTAssertEqual(pointings(state) { state.outputRouteChanged() }, 0, "never pointed at speakers while muting")
        XCTAssertEqual(state.engine.restarts, restartsBeforeLeave, "never restarted on speakers")
        XCTAssertTrue(state.isAutomaticallyMuted)
        XCTAssertFalse(state.engine.isRunning)
        XCTAssertFalse(try plays(state))
        // The default moves on while muted (a display's speakers, also out
        // loud): nothing is pointed, as nothing plays.
        mac.devices = [speakers, display]
        mac.defaultOutput = display.id
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 0, "nothing is pointed while muted")
        XCTAssertTrue(state.isAutomaticallyMuted)
        XCTAssertFalse(state.engine.isRunning)

        mac.devices = [speakers, headphonesAgain]
        mac.defaultOutput = headphonesAgain.id
        let restartsBeforeReturn = state.engine.restarts
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 1)
        XCTAssertEqual(state.engine.restarts - restartsBeforeReturn, 1, "started once with spatial already configured")
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertTrue(state.engine.spatial)
        XCTAssertTrue(state.engine.spatialInUse, "head tracking resumes right away on reconnect")
        // Freshly resumed engine doesn't immediately idle-pause on the next check.
        state.engine.pauseIfIdle(now: Date().addingTimeInterval(1))
        XCTAssertFalse(state.engine.isIdlePaused)
        XCTAssertTrue(try plays(state))
    }

    /// If a wake notification was missed while outputs changed, toggling
    /// sounds back on still starts the engine on the new output.
    func testTogglingSoundsOnAfterRouteChangeOverridesMissedWake() throws {
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.enabled = false
        state.engine.systemWillSleep()
        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()

        state.enabled = true
        XCTAssertTrue(state.engine.isRunning, "missed-wake toggle still starts on the new output")
        XCTAssertTrue(try plays(state))
    }

    /// Spatial audio is for headphones: it goes off as they leave and on
    /// as they return, and keys play either way.
    func testSpatialAudioGoesWithTheHeadphones() throws {
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.spatialAudio = true
        XCTAssertTrue(state.engine.spatial)
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()
        XCTAssertFalse(state.engine.spatial)
        XCTAssertTrue(try plays(state))

        mac.devices = [speakers, headphonesAgain]
        mac.defaultOutput = headphonesAgain.id
        state.outputRouteChanged()
        XCTAssertTrue(state.engine.spatial)
        XCTAssertTrue(try plays(state))
    }

    /// Headphones that leave long after the last key don't count as one:
    /// the engine, now on the speakers, pauses when it's next looked at.
    /// Other headphones do, to be followed at once.
    func testSpeakersDontKeepAnIdleEngineRunning() throws {
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.spatialAudio = true
        state.followHeadMovement = true
        XCTAssertTrue(try plays(state))
        let afterTheKey = Date()
        Thread.sleep(forTimeInterval: 0.2)

        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()
        XCTAssertFalse(state.engine.spatial)
        XCTAssertFalse(state.engine.spatialInUse)
        XCTAssertTrue(state.engine.isRunning)
        state.engine.pauseIfIdle(now: afterTheKey.addingTimeInterval(SoundEngine.idlePauseDelay + 0.05))
        XCTAssertTrue(state.engine.isIdlePaused)

        mac.devices = [speakers, headphonesAgain]
        mac.defaultOutput = headphonesAgain.id
        state.outputRouteChanged()
        XCTAssertTrue(state.engine.spatialInUse)

        let idle = Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1)
        state.engine.pauseIfIdle(now: idle)
        XCTAssertFalse(state.engine.spatialInUse)
        let others = AudioDevices.Device(id: 900_005, uid: "others", name: "Others")
        mac.devices = [speakers, headphonesAgain, others]
        mac.defaultOutput = others.id
        state.outputRouteChanged()
        XCTAssertTrue(state.engine.spatialInUse)
    }

    /// The Mac sleeps on headphones and wakes without them (taken off and
    /// put in their case meanwhile): sound is on the speakers afterwards.
    func testWakingWithoutTheHeadphonesPlaysOnTheDefault() throws {
        let mac = Mac([speakers, headphones])
        mac.defaultOutput = headphones.id
        let state = try state(on: mac)
        defer { state.enabled = false }
        XCTAssertTrue(try plays(state))

        state.engine.systemWillSleep()
        mac.devices = [speakers]
        mac.defaultOutput = speakers.id
        state.outputRouteChanged()
        XCTAssertFalse(state.engine.isRunning, "pointed, but not started while the Mac sleeps")
        state.engine.systemDidWake()
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(try plays(state))
    }

    /// Headphones picked, with sounds for headphones only, come back
    /// with a driver that doesn't answer: sound goes to the default,
    /// and it is the default that's asked whether it plays out loud.
    /// The headphones were: keys played on the speakers, unmuted.
    func testAPickedDeviceThatDoesntAnswerIsNotWhereSoundGoes() throws {
        let mac = Mac([speakers, headphones])
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.outputDeviceUID = "headphones"
        state.headphonesOnly = true
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertTrue(try plays(state))

        var late: (() -> Void)?
        state.outputResponds = { _, onLate in late = onLate; return false }
        mac.devices = [speakers, headphonesAgain]
        XCTAssertEqual(pointings(state) { state.outputRouteChanged() }, 1)
        XCTAssertEqual(state.unresponsiveOutputUID, "headphones")
        XCTAssertNil(state.engine.outputDeviceID, "the engine is given the default")
        XCTAssertEqual(state.activeOutputUID, "speakers", "whose volume it is from here")
        XCTAssertTrue(state.outputIsSpeaker)
        XCTAssertTrue(state.isAutomaticallyMuted, "out loud, and sounds are for headphones only")
        XCTAssertFalse(state.engine.isRunning)
        XCTAssertFalse(try plays(state))
        XCTAssertEqual(pointings(state) { for _ in 0..<3 { state.outputRouteChanged() } }, 0, "and stays so")
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(state.isAutomaticallyMuted)

        // It answers after all.
        state.outputResponds = { _, _ in true }
        try XCTUnwrap(late)()
        XCTAssertNil(state.unresponsiveOutputUID)
        XCTAssertEqual(state.activeOutputUID, "headphones")
        XCTAssertFalse(state.outputIsSpeaker)
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertEqual(state.engine.outputDeviceID, headphonesAgain.id)
        XCTAssertTrue(try plays(state))
    }

    /// The same with the mute already on: the headphones had left, and
    /// come back not answering. Their return ended the mute, and it was
    /// in starting to play that they were found out: on the speakers.
    func testAPickedDeviceThatComesBackNotAnsweringLeavesTheMuteOn() throws {
        let mac = Mac([speakers, headphones])
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.outputDeviceUID = "headphones"
        state.headphonesOnly = true
        mac.devices = [speakers]
        state.outputRouteChanged()
        XCTAssertTrue(state.isAutomaticallyMuted)

        state.outputResponds = { _, _ in false }
        mac.devices = [speakers, headphonesAgain]
        state.outputRouteChanged()
        XCTAssertEqual(state.unresponsiveOutputUID, "headphones")
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertTrue(state.outputIsSpeaker)
        XCTAssertTrue(state.isAutomaticallyMuted)
        XCTAssertFalse(state.engine.isRunning)
        XCTAssertFalse(try plays(state))
        XCTAssertEqual(state.outputDeviceUID, "headphones", "still the picked one")
    }

    /// When a picked device fails every restart attempt and the engine
    /// falls back to the system default, speaker muting, per-device volume,
    /// and spatial mode follow the default so keystrokes never play out
    /// loud on speakers under "Playing on speakers".
    func testFallbackToDefaultUpdatesSpeakerMuteVolumeAndSpatial() throws {
        struct Failed: Error {}
        let mac = Mac([speakers, headphones])
        let state = try state(on: mac)
        defer { state.enabled = false }
        state.saveVolume(0.25)
        state.outputDeviceUID = "headphones"
        state.saveVolume(0.8)
        state.headphonesOnly = true
        state.spatialAudio = true
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertTrue(state.engine.spatial)

        state.engine.retryDelay = 0.005
        var remainingFailures = 6
        state.engine.startFailure = {
            guard remainingFailures > 0 else { return nil }
            remainingFailures -= 1
            return Failed()
        }
        state.engine.outputConfigurationChanged()
        let deadline = Date().addingTimeInterval(2)
        while state.activeOutputUID != "speakers", Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertEqual(state.volume, 0.25, accuracy: 0.001, "switched to the default's volume")
        XCTAssertTrue(state.outputIsSpeaker)
        XCTAssertEqual(state.automaticMute, .speakers)
        XCTAssertFalse(state.engine.spatial)
        XCTAssertFalse(state.engine.isRunning, "stopped instead of playing out loud on speakers")
        XCTAssertEqual(state.outputDeviceUID, "headphones", "the user's pick is kept")
    }

    /// Headphones picked at 80%, over speakers at 25%, that failed to start
    /// until the engine fell back. `failures` is how many starts still fail.
    private func fallenBack(headphonesOnly: Bool, failures: Box) throws -> AppState {
        struct Failed: Error {}
        let mac = Mac([speakers, headphones])
        let state = try state(on: mac)
        state.saveVolume(0.25)
        state.outputDeviceUID = "headphones"
        state.saveVolume(0.8)
        state.headphonesOnly = headphonesOnly
        state.engine.retryDelay = 0.005
        failures.count = 6
        state.engine.startFailure = {
            guard failures.count > 0 else { return nil }
            failures.count -= 1
            return Failed()
        }
        state.engine.outputConfigurationChanged()
        XCTAssertTrue(wait { state.activeOutputUID == "speakers" })
        return state
    }

    private final class Box { var count = 0 }

    private func wait(until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(2)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return done()
    }

    private func assertOnHeadphones(_ state: AppState, line: UInt = #line) {
        XCTAssertEqual(state.engine.outputDeviceID, headphones.id, line: line)
        XCTAssertEqual(state.activeOutputUID, "headphones", line: line)
        XCTAssertEqual(state.volume, 0.8, accuracy: 0.001, line: line)
        XCTAssertFalse(state.outputIsSpeaker, line: line)
        XCTAssertNil(state.automaticMute, line: line)
        XCTAssertTrue(state.engine.isRunning, line: line)
    }

    /// Sound that returns to the picked device after a fallback returns at
    /// that device's volume, and not as if still on the speakers.
    func testVolumeFollowsSoundBackAfterAFallback() throws {
        let state = try fallenBack(headphonesOnly: false, failures: Box())
        defer { state.enabled = false }
        XCTAssertEqual(state.volume, 0.25, accuracy: 0.001)
        state.enabled = false
        state.enabled = true
        assertOnHeadphones(state)
    }

    /// Muted on speakers by a fallback: turning sounds on, waking and Play
    /// Anyway each try the picked headphones again.
    func testAMutedFallbackIsTriedAgain() throws {
        let again: [(AppState) -> Void] = [
            { $0.enabled = false; $0.enabled = true }, { $0.macWoke() }, { $0.playAnyway() },
        ]
        for tryAgain in again {
            let state = try fallenBack(headphonesOnly: true, failures: Box())
            XCTAssertEqual(state.automaticMute, .speakers)
            tryAgain(state)
            assertOnHeadphones(state)
            XCTAssertFalse(state.isPlayingAnyway)
            state.enabled = false
        }
    }

    /// Headphones that still don't start are given up on again, in silence.
    func testAFallbackThatStillFailsMutesAgain() throws {
        let failures = Box()
        let state = try fallenBack(headphonesOnly: true, failures: failures)
        defer { state.enabled = false }
        failures.count = 20
        state.macWoke()
        XCTAssertTrue(wait { state.automaticMute == .speakers })
        XCTAssertEqual(state.activeOutputUID, "speakers")
        XCTAssertFalse(state.engine.isRunning)
        XCTAssertEqual(state.outputDeviceUID, "headphones")
    }
}
