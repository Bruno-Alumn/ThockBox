import AVFoundation
import CoreMotion
import XCTest
@testable import Thockbox

@available(macOS 14, *)
final class HeadTrackerTests: XCTestCase {
    /// Turning the head left (Core Motion's positive yaw) turns the listener
    /// left (AVAudio's negative yaw), so the keys stay in place.
    func testHeadTurnsTheListener() {
        let left = HeadTracker.listenerOrientation(yaw: .pi / 2, pitch: 0)
        XCTAssertEqual(left.yaw, -90, accuracy: 0.001)
        let nod = HeadTracker.listenerOrientation(yaw: 0, pitch: -.pi / 6)
        XCTAssertEqual(nod.pitch, -30, accuracy: 0.001)
        XCTAssertEqual(nod.yaw, 0, accuracy: 0.001)
    }

    private final class Tracker: HeadFollowing {
        var starts = 0, stops = 0
        var onFailure: (() -> Void)?
        var onReading: (() -> Void)?
        var isOn: Bool { starts > stops }
        func start() { starts += 1 }
        func stop() { stops += 1 }
    }

    /// Allowed with macOS's "Later", following still fails until ThockBox
    /// is reopened, which is said until a movement arrives after all. A
    /// failure with access never refused says nothing of the kind.
    func testAccessThatNeedsAReopenIsSaid() throws {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        let tracker = Tracker()
        var turn: ((Float, Float) -> Void)?
        state.makeHeadTracker = { turn = $0; return tracker }
        var refused = false
        state.isMotionRefused = { refused }
        state.setOutputIsSpeaker(false)
        try state.engine.start()
        defer { state.engine.stop() }
        state.spatialAudio = true
        state.followHeadMovement = true
        settle()
        let fail = try XCTUnwrap(tracker.onFailure)
        fail()
        XCTAssertFalse(state.motionNeedsReopen, "never refused")

        refused = true
        fail()
        XCTAssertTrue(state.motionRefused)
        XCTAssertFalse(state.motionNeedsReopen)
        refused = false
        fail()
        XCTAssertFalse(state.motionRefused)
        XCTAssertFalse(state.motionNeedsReopen, "it was started before access was given")
        XCTAssertEqual(tracker.starts, 2)
        fail()
        XCTAssertTrue(state.motionNeedsReopen, "and this one after")
        XCTAssertEqual(tracker.starts, 2, "without trying on and on")

        refused = true
        state.refreshMotionAccess()
        XCTAssertFalse(state.motionNeedsReopen, "refused again, which is said instead")
        refused = false
        state.refreshMotionAccess()
        fail()
        XCTAssertTrue(state.motionNeedsReopen)
        try XCTUnwrap(turn)(0, 0)
        XCTAssertTrue(state.motionNeedsReopen, "facing ahead again as the headphones leave, which is no reading")
        try XCTUnwrap(tracker.onReading)()
        XCTAssertFalse(state.motionNeedsReopen, "the head is followed")
        fail()
        XCTAssertFalse(state.motionNeedsReopen, "it worked here, so this is something else")
    }

    /// Allowing access takes longer than following goes on without a key:
    /// it's tried as Settings is come back to all the same.
    func testAccessGivenDuringARestIsTriedAtOnce() throws {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        let tracker = Tracker()
        state.makeHeadTracker = { _ in tracker }
        var refused = true
        state.isMotionRefused = { refused }
        state.setOutputIsSpeaker(false)
        try state.engine.start()
        defer { state.engine.stop() }
        state.spatialAudio = true
        state.followHeadMovement = true
        settle()
        XCTAssertTrue(state.motionRefused)
        state.engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
        settle()
        XCTAssertFalse(tracker.isOn)
        state.refreshMotionAccess()
        settle()
        XCTAssertFalse(tracker.isOn, "still refused")

        refused = false
        state.refreshMotionAccess()
        settle()
        XCTAssertTrue(tracker.isOn)
        try XCTUnwrap(tracker.onFailure)()
        XCTAssertTrue(state.motionNeedsReopen)
    }

    /// The headphones, as far as HeadTracker sees them.
    private final class Headphones: HeadphoneMotion {
        weak var delegate: CMHeadphoneMotionManagerDelegate?
        var isDeviceMotionAvailable = true
        var isDeviceMotionActive = false
        var connectionUpdatesActive = false
        var handlers: [(HeadAttitude?, Error?) -> Void] = []
        func startReadings(_ handler: @escaping (HeadAttitude?, Error?) -> Void) {
            isDeviceMotionActive = true
            handlers.append(handler)
        }
        func stopDeviceMotionUpdates() { isDeviceMotionActive = false }
        func startConnectionStatusUpdates() { connectionUpdatesActive = true }
        func stopConnectionStatusUpdates() { connectionUpdatesActive = false }
    }

    /// Connection status updates run while tracking is wanted so Core Motion
    /// reports headphones connecting later or reconnecting after a drop.
    func testConnectionStatusUpdatesFollowStartAndStop() {
        let headphones = Headphones()
        let tracker = HeadTracker(manager: headphones) { _, _ in }
        XCTAssertFalse(headphones.connectionUpdatesActive)
        tracker.start()
        XCTAssertTrue(headphones.connectionUpdatesActive)
        tracker.disconnected()
        XCTAssertTrue(headphones.connectionUpdatesActive, "still listening for reconnect")
        tracker.stop()
        XCTAssertFalse(headphones.connectionUpdatesActive)
    }

    private struct Facing: HeadAttitude {
        var yaw = 0.0, pitch = 0.0
        func turn(from start: HeadAttitude) -> (yaw: Double, pitch: Double) {
            guard let start = start as? Facing else { return (.nan, .nan) }
            return (yaw - start.yaw, pitch - start.pitch)
        }
    }

    /// The first reading of each start says the head is followed and is
    /// "ahead", and the ones after say how far it turned from there.
    func testTheFirstReadingIsAhead() throws {
        let headphones = Headphones()
        var readings = 0, turns: [[Float]] = []
        let tracker = HeadTracker(manager: headphones) { turns.append([$0.rounded(), $1.rounded()]) }
        tracker.onReading = { readings += 1 }
        tracker.start()
        let first = try XCTUnwrap(headphones.handlers.first)
        first(nil, nil)
        XCTAssertEqual(readings, 0, "nothing in it")
        first(Facing(yaw: .pi / 2, pitch: .pi / 6), nil)
        XCTAssertEqual(readings, 1)
        XCTAssertEqual(turns, [], "wherever it points, that's ahead")
        first(Facing(yaw: .pi, pitch: 0), nil)
        first(Facing(yaw: .pi / 2, pitch: .pi / 6), nil)
        XCTAssertEqual(turns, [[-90, -30], [0, 0]], "both from the first, not from each other")
        XCTAssertEqual(readings, 1, "said once")

        turns = []
        tracker.disconnected()
        XCTAssertEqual(turns, [[0, 0]], "facing ahead as the headphones leave")
        XCTAssertEqual(readings, 1, "which is no reading")
        first(Facing(), nil)
        XCTAssertEqual(readings, 1, "nor is one from before they left")
        tracker.start()
        XCTAssertEqual(headphones.handlers.count, 2)
        headphones.handlers[1](Facing(yaw: .pi), nil)
        XCTAssertEqual(readings, 2, "back again")
        XCTAssertEqual(turns, [[0, 0]], "with a new ahead")
        headphones.handlers[1](Facing(yaw: .pi / 2), nil)
        XCTAssertEqual(turns.last, [90, 0])
    }

    /// Back from System Settings just before the rest that follows the last
    /// key, the try gets its own time: cut short by the rest, its failure
    /// went unheard, and nothing was said until the next key.
    func testAccessGivenJustBeforeARestIsAnswered() throws {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        let tracker = Tracker()
        state.makeHeadTracker = { _ in tracker }
        var refused = true
        state.isMotionRefused = { refused }
        state.setOutputIsSpeaker(false)
        try state.engine.start()
        defer { state.engine.stop() }
        state.spatialAudio = true
        state.followHeadMovement = true
        settle()
        let asked = Date()
        Thread.sleep(forTimeInterval: 0.2)
        refused = false
        state.refreshMotionAccess()
        XCTAssertEqual(tracker.starts, 2)
        state.engine.pauseIfIdle(now: asked.addingTimeInterval(SoundEngine.idlePauseDelay + 0.05))
        settle()
        XCTAssertTrue(tracker.isOn, "the rest is counted from the try")

        // The rest has begun, and following ends a turn of the queue later.
        refused = true
        state.refreshMotionAccess()
        state.engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
        refused = false
        state.refreshMotionAccess()
        settle()
        XCTAssertTrue(tracker.isOn)
        XCTAssertEqual(tracker.starts, 3, "tried anew")
        try XCTUnwrap(tracker.onFailure)()
        XCTAssertTrue(state.motionNeedsReopen)
    }

    /// A failure still on its way as following stops, or as the headphones
    /// leave, isn't taken for one of the start after.
    func testAFailureFromBeforeIsPassedOver() throws {
        let headphones = Headphones()
        var failures = 0
        let tracker = HeadTracker(manager: headphones) { _, _ in }
        tracker.onFailure = { failures += 1 }
        let error = NSError(domain: CMErrorDomain, code: 1)
        tracker.start()
        let first = try XCTUnwrap(headphones.handlers.first)
        first(nil, error)
        XCTAssertEqual(failures, 1)
        tracker.stop()
        first(nil, error)
        XCTAssertEqual(failures, 1, "stopped")
        headphones.isDeviceMotionAvailable = false
        tracker.start()
        first(nil, error)
        XCTAssertEqual(failures, 1, "wanted again, with no headphones to start")

        headphones.isDeviceMotionAvailable = true
        tracker.start()
        XCTAssertEqual(headphones.handlers.count, 2)
        headphones.handlers[1](nil, error)
        XCTAssertEqual(failures, 2)
        tracker.disconnected()
        headphones.handlers[1](nil, error)
        XCTAssertEqual(failures, 2, "the headphones left")
        tracker.start()
        first(nil, error)
        XCTAssertEqual(failures, 2)
        headphones.handlers[2](nil, error)
        XCTAssertEqual(failures, 3, "and are heard again once back")
    }

    /// Refused Motion access is said beside the setting, and following
    /// starts over once it's allowed.
    func testRefusedMotionAccessIsNoticed() throws {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        let tracker = Tracker()
        state.makeHeadTracker = { _ in tracker }
        var refused = false, asked = 0
        state.isMotionRefused = { asked += 1; return refused }
        state.setOutputIsSpeaker(false)
        try state.engine.start()
        defer { state.engine.stop() }

        state.refreshMotionAccess()
        XCTAssertEqual(asked, 0, "of no interest while nothing is followed")
        state.spatialAudio = true
        state.followHeadMovement = true
        settle()
        XCTAssertFalse(state.motionRefused, "not decided yet")
        XCTAssertEqual(tracker.starts, 1)

        refused = true
        try XCTUnwrap(tracker.onFailure)()
        XCTAssertTrue(state.motionRefused, "the prompt was answered with no")
        XCTAssertEqual(tracker.starts, 1)
        state.refreshMotionAccess()
        XCTAssertEqual(tracker.starts, 1)

        refused = false
        state.refreshMotionAccess()
        XCTAssertFalse(state.motionRefused)
        XCTAssertEqual(tracker.starts, 2, "allowed in System Settings")
        XCTAssertEqual(tracker.stops, 1)
        state.refreshMotionAccess()
        XCTAssertEqual(tracker.starts, 2, "and only once")

        state.followHeadMovement = false
        refused = true
        state.followHeadMovement = true
        XCTAssertTrue(state.motionRefused, "seen as it's switched on")
    }

    func testTheSettingIsSavedAndOffByDefault() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.tracksHead = false
        XCTAssertFalse(state.followHeadMovement)
        state.followHeadMovement = true
        XCTAssertTrue(AppState(defaults: defaults).followHeadMovement)
    }

    /// The head is followed while keys are heard around it: not with sounds
    /// muted or off, nor once nobody has typed for a while. The headphones
    /// went on sending every movement through all three.
    func testTheHeadIsFollowedOnlyWhileKeysAreHeard() throws {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        let engine = state.engine
        try engine.renderInMemory()
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: Self.sounds).first))
        let tracker = Tracker()
        var made = 0
        state.makeHeadTracker = { _ in made += 1; return tracker }
        state.setOutputIsSpeaker(false)
        try engine.start()
        defer { engine.stop() }
        let key = { state.handle(.keyDown(keycode: 0, isRepeat: false, flags: [])) }

        state.spatialAudio = true
        settle()
        XCTAssertEqual(made, 0, "not asked for")
        state.followHeadMovement = true
        settle()
        XCTAssertTrue(tracker.isOn, "at once, without waiting for a key")

        let idle = { engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1)) }
        idle()
        settle()
        XCTAssertFalse(tracker.isOn, "nobody is typing")
        key()
        settle()
        XCTAssertTrue(tracker.isOn)
        key()
        engine.outputConfigurationChanged()
        settle()
        XCTAssertEqual(tracker.starts, 2, "neither more keys nor a restart start it over")

        state.muteWhenLocked = true
        state.setScreenLocked(true)
        settle()
        XCTAssertFalse(tracker.isOn, "muted")
        state.setScreenLocked(false)
        settle()
        XCTAssertTrue(tracker.isOn)

        engine.loadExtras(from: Self.sounds.appendingPathComponent("_extras"))
        key()
        let afterTheKey = Date()
        Thread.sleep(forTimeInterval: 0.2)
        engine.playExtra(named: "click_down")
        engine.pauseIfIdle(now: afterTheKey.addingTimeInterval(SoundEngine.idlePauseDelay + 0.05))
        settle()
        XCTAssertFalse(engine.isIdlePaused, "the click was heard just now")
        XCTAssertFalse(tracker.isOn, "but a click isn't a key")
        idle()
        XCTAssertTrue(engine.isIdlePaused)
        state.followHeadMovement = false
        state.followHeadMovement = true
        settle()
        XCTAssertTrue(tracker.isOn, "asked for on a paused engine, at once too")

        engine.systemWillSleep()
        settle()
        XCTAssertFalse(tracker.isOn, "asleep")
        engine.stop()
        try engine.start()
        settle()
        XCTAssertFalse(tracker.isOn, "sounds came back during the sleep")
        state.setOutputIsSpeaker(true)
        state.setOutputIsSpeaker(false)
        settle()
        XCTAssertFalse(tracker.isOn, "and headphones were connected")
        engine.systemDidWake()
        key()
        settle()
        XCTAssertTrue(tracker.isOn)

        state.setActiveOutput(uid: "wired")
        idle()
        settle()
        XCTAssertFalse(tracker.isOn)
        state.setActiveOutput(uid: "wired")
        settle()
        XCTAssertFalse(tracker.isOn, "still the same ones")
        state.setActiveOutput(uid: "AirPods")
        settle()
        XCTAssertTrue(tracker.isOn, "other headphones, before any key")

        state.enabled = false
        settle()
        XCTAssertFalse(tracker.isOn, "sounds off")
        state.enabled = true
        settle()
        XCTAssertTrue(tracker.isOn)

        state.setOutputIsSpeaker(true)
        settle()
        XCTAssertFalse(tracker.isOn, "on speakers")
        state.setOutputIsSpeaker(false)
        settle()
        XCTAssertTrue(tracker.isOn)
        state.followHeadMovement = false
        settle()
        XCTAssertFalse(tracker.isOn)
        XCTAssertEqual(tracker.starts, tracker.stops)
    }

    private static let sounds = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Sounds")

    /// Following starts and stops a turn of the main queue later.
    private func settle() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    /// Pins AVAudio's side of the sign: with the listener turned to +90
    /// degrees, a source straight ahead is heard on the left, so positive
    /// yaw turns the listener right (Core Motion's yaw grows turning left).
    func testPositiveListenerYawTurnsRight() throws {
        let engine = AVAudioEngine()
        let environment = AVAudioEnvironmentNode()
        let player = AVAudioPlayerNode()
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let stereo = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        engine.attach(environment)
        engine.attach(player)
        engine.connect(player, to: environment, format: mono)
        engine.connect(environment, to: engine.mainMixerNode, format: stereo)
        try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
        environment.renderingAlgorithm = .HRTFHQ
        environment.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: 90, pitch: 0, roll: 0)
        player.position = AVAudio3DPoint(x: 0, y: 0, z: -1)
        let noise = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 16384))
        noise.frameLength = 16384
        for i in 0..<16384 { noise.floatChannelData![0][i] = Float.random(in: -0.5...0.5) }
        try engine.start()
        player.scheduleBuffer(noise, at: nil)
        player.play()
        let out = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096))
        var left: Float = 0, right: Float = 0
        for _ in 0..<4 {
            _ = try engine.renderOffline(4096, to: out)
            for i in 0..<Int(out.frameLength) {
                left += abs(out.floatChannelData![0][i])
                right += abs(out.floatChannelData![1][i])
            }
        }
        XCTAssertGreaterThan(left, right * 2, "ahead should sound on the left")
    }
}
