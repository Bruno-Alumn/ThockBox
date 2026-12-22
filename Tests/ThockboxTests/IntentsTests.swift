import XCTest
@testable import Thockbox

/// The Shortcuts actions change the same state the menu does.
@MainActor
final class IntentsTests: XCTestCase {
    private var saved: (enabled: Bool, volume: Float, pack: String)!

    override func setUp() async throws {
        // Not the test runner's own defaults, which every test run on the
        // Mac shares: with "holy-panda" left there as the set, the test of
        // the set action passed without the action doing anything.
        SharedAppState.isolate()
        let state = AppState.shared
        saved = (state.enabled, state.volume, state.selectedPackID)
    }

    override func tearDown() async throws {
        let state = AppState.shared
        state.enabled = saved.enabled
        state.volume = saved.volume
        state.selectedPackID = saved.pack
    }

    func testSetAndToggleSounds() async throws {
        let set = SetSoundsIntent()
        set.on = false
        _ = try await set.perform()
        XCTAssertFalse(AppState.shared.enabled)
        _ = try await ToggleSoundsIntent().perform()
        XCTAssertTrue(AppState.shared.enabled)
    }

    func testTurnOffForAWhile() async throws {
        let intent = TurnOffForIntent()
        intent.minutes = 30
        let before = Date()
        _ = try await intent.perform()
        XCTAssertFalse(AppState.shared.enabled)
        let until = try XCTUnwrap(AppState.shared.offUntil)
        XCTAssertEqual(until.timeIntervalSince(before), 30 * 60, accuracy: 5)
        AppState.shared.enabled = true
        XCTAssertNil(AppState.shared.offUntil)
    }

    /// "Turn ThockBox Sounds Off" during a timed off keeps them off: the
    /// timer used to turn them back on after an automation had said off.
    func testTurningSoundsOffEndsATimedOff() async throws {
        AppState.shared.turnOff(for: 30 * 60)
        let set = SetSoundsIntent()
        set.on = false
        _ = try await set.perform()
        XCTAssertFalse(AppState.shared.enabled)
        XCTAssertNil(AppState.shared.offUntil, "nothing left to turn them back on")
    }

    func testSetVolumeClampsToRange() async throws {
        let intent = SetVolumeIntent()
        intent.percent = 30
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.volume, 0.3, accuracy: 0.001)
        intent.percent = 250
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.volume, 1)
    }

    func testSetSwitchSet() async throws {
        let intent = SetSwitchSetIntent()
        intent.switchSet = SwitchSetEntity(id: "holy-panda", name: "Holy Panda")
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.selectedPackID, "holy-panda")
    }
}
