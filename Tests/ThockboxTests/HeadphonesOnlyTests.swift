import CoreAudio
import XCTest
@testable import Thockbox

final class HeadphonesOnlyTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testWhatCountsAsSpeakers() {
        let internalSpeaker: UInt32 = 0x6973_706B // 'ispk'
        XCTAssertTrue(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: internalSpeaker))
        XCTAssertTrue(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: nil), "unsure counts as speakers")
        XCTAssertFalse(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeBuiltIn,
                                              dataSource: AudioDevices.headphoneDataSource), "headphone jack")
        XCTAssertTrue(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeHDMI, dataSource: nil))
        XCTAssertTrue(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeDisplayPort, dataSource: nil))
        XCTAssertTrue(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeAirPlay, dataSource: nil))
        XCTAssertFalse(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil))
        XCTAssertFalse(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeUSB, dataSource: nil))
    }

    /// A Studio Display's speakers are on USB inside, as a headset can be:
    /// their name is what tells them apart, whatever the Mac's language.
    func testADisplaysSpeakersOnUSBAreSpeakers() {
        func isSpeaker(_ name: String?, _ transport: UInt32 = kAudioDeviceTransportTypeUSB) -> Bool {
            AudioDevices.isSpeaker(transport: transport, dataSource: nil, name: name)
        }
        for name in ["Studio Display Speakers", "Display Audio", "Studio Display-Lautsprecher", "Studio Displayのスピーカー"] {
            XCTAssertTrue(isSpeaker(name), name)
        }
        for name in ["USB Headset", "External Headphones", "DisplayLink Audio", "", nil] {
            XCTAssertFalse(isSpeaker(name), name ?? "no name")
        }
        XCTAssertFalse(isSpeaker("AirPods Pro", kAudioDeviceTransportTypeBluetooth))
        XCTAssertFalse(AudioDevices.isSpeaker(transport: kAudioDeviceTransportTypeBuiltIn,
                                              dataSource: AudioDevices.headphoneDataSource, name: "Studio Display"),
                       "the headphone jack is what it says")
    }

    func testMutesOnSpeakersOnlyWhenOn() {
        let state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        state.setOutputIsSpeaker(true)
        XCTAssertNil(state.automaticMute, "off by default")

        state.headphonesOnly = true
        XCTAssertEqual(state.automaticMute, .speakers)
        XCTAssertEqual(state.status.title, "Muted on speakers")
        state.setOutputIsSpeaker(false)
        XCTAssertNil(state.automaticMute, "headphones connected")
        XCTAssertTrue(AppState(defaults: defaults).headphonesOnly, "saved")
    }

    /// A picked device that's unplugged and plugged back in gets the sound
    /// back, instead of staying on the speakers until it's picked again.
    func testPickedDeviceIsReappliedWhenItComesAndGoes() {
        // 42: the picked USB device, 7: speakers (default), 9: a new default.
        XCTAssertFalse(AppState.needsReapply(target: 42, applied: 42), "already there")
        XCTAssertTrue(AppState.needsReapply(target: 7, applied: 42), "unplugged: go to the default now")
        XCTAssertFalse(AppState.needsReapply(target: 7, applied: 7), "still unplugged, same default")
        XCTAssertTrue(AppState.needsReapply(target: 9, applied: 7), "default changed while unplugged")
        XCTAssertTrue(AppState.needsReapply(target: 57, applied: 7), "plugged back in with a new id")
    }

    /// With System Default chosen after a specific device, the engine is
    /// pinned to the default of that moment; a new default must be followed.
    func testSystemDefaultFollowsTheDefault() {
        XCTAssertTrue(AppState.needsReapply(target: 7, applied: nil), "first time: point it")
        XCTAssertFalse(AppState.needsReapply(target: 7, applied: 7))
        XCTAssertTrue(AppState.needsReapply(target: 9, applied: 7), "headphones became the default")
    }

    /// A picked device keeps its last known name while it's unplugged, so
    /// Settings can show "AirPods Pro (Not Connected)" instead of a blank.
    func testUnpluggedDeviceKeepsItsName() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("AirPods Pro", forKey: "outputDeviceName")
        let state = AppState(defaults: defaults)
        state.outputDeviceUID = "not-connected-uid"
        XCTAssertEqual(state.outputDeviceName, "AirPods Pro")
    }

    /// Picking a device restarts the engine once, not twice.
    func testPickingADeviceRestartsTheEngineOnce() throws {
        // The one sound goes to already: the first listed can be a virtual
        // device whose driver has stopped answering.
        guard let device = AudioDevices.outputDevices().first(where: { $0.id == AudioDevices.defaultOutputDevice() }) else {
            throw XCTSkip("no output device")
        }
        let state = AppState(defaults: defaults)
        state.outputResponds = { _, _ in true }
        state.enabled = true
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here, so nothing is applied")
        var before = state.engine.outputDeviceChanges
        state.outputDeviceUID = device.uid
        XCTAssertEqual(state.engine.outputDeviceChanges - before, 1)
        before = state.engine.outputDeviceChanges
        state.outputDeviceUID = nil
        XCTAssertEqual(state.engine.outputDeviceChanges - before, 1)
    }

    /// The device sound goes to now, picked in a state that plays.
    private func stateWithPickedDevice() throws -> (AppState, AudioDevices.Device) {
        guard let device = AudioDevices.outputDevices().first(where: { $0.id == AudioDevices.defaultOutputDevice() }) else {
            throw XCTSkip("no output device")
        }
        let state = AppState(defaults: defaults) { _, _ in true }
        state.tracksHead = false
        state.enabled = true
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here, so nothing is applied")
        state.outputDeviceUID = device.uid
        return (state, device)
    }

    /// Sounds coming back, after off or a mute, find the engine pointed
    /// where it was. Pointing it again restarted it a second time, every
    /// time: twice as long before the first key sounds.
    func testSoundsComingBackDontPointTheEngineAgain() throws {
        let (state, _) = try stateWithPickedDevice()
        let before = state.engine.outputDeviceChanges
        for _ in 0..<3 {
            state.enabled = false
            state.enabled = true
        }
        XCTAssertEqual(state.engine.outputDeviceChanges, before)
    }

    /// A device picked while sounds are off reaches the engine when they
    /// come back, once.
    func testADevicePickedWhileSoundsAreOffIsAppliedWhenTheyComeBack() throws {
        let (state, device) = try stateWithPickedDevice()
        state.outputDeviceUID = nil
        state.enabled = false
        let before = state.engine.outputDeviceChanges
        state.outputDeviceUID = device.uid
        XCTAssertEqual(state.engine.outputDeviceChanges, before, "nothing is pointed while sounds are off")
        state.enabled = true
        XCTAssertEqual(state.engine.outputDeviceChanges - before, 1)
        state.enabled = false
        state.enabled = true
        XCTAssertEqual(state.engine.outputDeviceChanges - before, 1, "and not again the next time")
    }

    /// A launch with a saved device points the engine at it once.
    func testALaunchWithASavedDevicePointsTheEngineOnce() throws {
        let (first, device) = try stateWithPickedDevice()
        first.enabled = false

        defaults.set(true, forKey: "enabled")
        let state = AppState(defaults: defaults) { _, _ in true }
        state.tracksHead = false
        try XCTSkipIf(state.isAutomaticallyMuted, "muted here, so nothing is applied")
        XCTAssertEqual(state.outputDeviceUID, device.uid)
        // The engine starts with the app (startUp), which a test leaves out:
        // off and on again starts it here.
        for _ in 0..<2 {
            state.enabled = false
            state.enabled = true
            XCTAssertEqual(state.engine.outputDeviceChanges, 1)
        }
    }

    func testSpatialAudioOnlyOnHeadphones() {
        XCTAssertTrue(AppState.usesSpatial(setting: true, outputIsSpeaker: false))
        XCTAssertFalse(AppState.usesSpatial(setting: true, outputIsSpeaker: true), "speakers stay 2D")
        XCTAssertFalse(AppState.usesSpatial(setting: false, outputIsSpeaker: false))
    }
}
