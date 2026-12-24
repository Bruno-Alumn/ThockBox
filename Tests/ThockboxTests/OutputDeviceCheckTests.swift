import CoreAudio
import XCTest
@testable import Thockbox

/// A device whose driver has stopped answering blocks the call that points
/// an output unit at it, for good. These go through the check that keeps
/// that off the main thread, with a stand-in for the call.
final class OutputDeviceCheckTests: XCTestCase {
    func testADeviceThatAnswersCanBeUsed() {
        var asked: [AudioDeviceID] = []
        let lock = NSLock()
        let answered = AudioDevices.responds(41, within: 5, pointing: { device in
            lock.lock(); asked.append(device); lock.unlock()
        }, onLate: { XCTFail("it answered in time") })
        XCTAssertTrue(answered)
        XCTAssertEqual(asked, [41])
        // Anything queued for the main thread would have run by now.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testADeviceThatDoesntAnswerIsGivenUpOn() {
        let driver = DispatchSemaphore(value: 0)
        let late = expectation(description: "told when it answers after all")
        var told = false
        let started = Date()
        let answered = AudioDevices.responds(41, within: 0.1, pointing: { _ in driver.wait() }, onLate: {
            XCTAssertTrue(Thread.isMainThread)
            told = true
            late.fulfill()
        })
        XCTAssertFalse(answered)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "waited no longer than it was told to")

        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(told, "nothing is said while it still hasn't answered")

        driver.signal()
        wait(for: [late], timeout: 5)
    }

    /// The real check, on the device sound goes to now: it answers.
    func testTheDefaultOutputAnswers() throws {
        let device = AudioDevices.defaultOutputDevice()
        try XCTSkipIf(device == kAudioObjectUnknown, "no audio output device")
        try XCTSkipIf(!AudioDevices.outputDevices().contains { $0.id == device }, "no audio output device")
        XCTAssertTrue(AudioDevices.responds(device, within: 10, onLate: {}))
    }
}

/// What the app does with a picked device that doesn't answer.
final class UnresponsiveOutputTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func playingState() throws -> (AppState, AudioDevices.Device) {
        let listed = AudioDevices.outputDevices()
        guard let device = listed.first(where: { $0.id == AudioDevices.defaultOutputDevice() }) else {
            throw XCTSkip("no output device")
        }
        let state = AppState(defaults: defaults)
        state.tracksHead = false
        state.enabled = true
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here, so nothing is applied")
        return (state, device)
    }

    func testSoundStaysOnTheDefaultWhileThePickedDeviceDoesntAnswer() throws {
        let (state, device) = try playingState()
        var asked = 0
        var late: (() -> Void)?
        state.outputResponds = { _, onLate in
            asked += 1
            late = onLate
            return false
        }

        let before = state.engine.outputDeviceChanges
        state.outputDeviceUID = device.uid
        XCTAssertEqual(state.unresponsiveOutputUID, device.uid)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(state.engine.outputDeviceChanges - before, 1, "the engine was pointed once, at the default")
        XCTAssertEqual(state.outputDeviceUID, device.uid, "the pick is kept for when it answers")

        // Sounds going off and on again apply the device again. The check
        // is still waiting on it, so it isn't asked a second time.
        state.enabled = false
        state.enabled = true
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(state.unresponsiveOutputUID, device.uid)

        // It answers after all.
        state.outputResponds = { _, _ in asked += 1; return true }
        late?()
        XCTAssertNil(state.unresponsiveOutputUID)
    }

    func testPickingAnotherDeviceForgetsTheOneThatDidntAnswer() throws {
        let (state, device) = try playingState()
        var late: (() -> Void)?
        state.outputResponds = { _, onLate in late = onLate; return false }
        state.outputDeviceUID = device.uid
        XCTAssertEqual(state.unresponsiveOutputUID, device.uid)

        state.outputDeviceUID = nil
        XCTAssertNil(state.unresponsiveOutputUID)

        // Its late answer no longer changes anything.
        let before = state.engine.outputDeviceChanges
        late?()
        XCTAssertNil(state.unresponsiveOutputUID)
        XCTAssertEqual(state.engine.outputDeviceChanges, before)
    }

    /// The pick is saved before the device is asked, so a relaunch meets
    /// the same device. It used to hang there, at every launch.
    func testALaunchWithASavedDeviceThatDoesntAnswerPlaysThroughTheDefault() throws {
        let (first, device) = try playingState()
        first.outputResponds = { _, _ in false }
        first.outputDeviceUID = device.uid
        first.enabled = false

        var asked = 0
        let state = AppState(defaults: defaults) { _, _ in asked += 1; return false }
        state.tracksHead = false
        state.enabled = true
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here, so nothing is applied")
        XCTAssertEqual(state.outputDeviceUID, device.uid)
        XCTAssertEqual(state.unresponsiveOutputUID, device.uid)
        XCTAssertEqual(asked, 1)
        XCTAssertGreaterThan(state.engine.outputDeviceChanges, 0, "the engine was pointed at the default")
    }
}
