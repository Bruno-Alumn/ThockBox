import XCTest
@testable import Thockbox

final class TypingDynamicsTests: XCTestCase {
    func testFastIsLighterSlowIsFull() {
        XCTAssertEqual(TypingDynamics.velocity(gap: 0.03), 0.8, "a fast burst")
        XCTAssertEqual(TypingDynamics.velocity(gap: 0.06), 0.8)
        XCTAssertEqual(TypingDynamics.velocity(gap: 0.35), 1)
        XCTAssertEqual(TypingDynamics.velocity(gap: 2), 1, "a pause")
        let typical = TypingDynamics.velocity(gap: 0.17) // ~70 words per minute
        XCTAssertGreaterThan(typical, 0.85)
        XCTAssertLessThan(typical, 0.9)
    }

    func testFirstPressIsFullAndReleasesMatchTheirPress() {
        var dynamics = TypingDynamics()
        XCTAssertEqual(dynamics.press(0, at: 10), 1, "nothing to compare with yet")
        let fast = dynamics.press(1, at: 10.05)
        XCTAssertEqual(fast, 0.8)
        XCTAssertEqual(dynamics.release(0), 1, "released at the strength it was pressed")
        XCTAssertEqual(dynamics.release(1), fast)
        XCTAssertNil(dynamics.release(1), "a release without a press is silent")
    }

    /// Presses whose releases won't be heard are forgotten together, and
    /// the next press starts a new record.
    func testForgettingEveryPressLeavesTheirReleasesSilent() {
        var dynamics = TypingDynamics()
        _ = dynamics.press(48, at: 10)
        _ = dynamics.press(56, at: 10.1)
        dynamics.releaseAll()
        XCTAssertTrue(dynamics.heldKeys.isEmpty)
        XCTAssertNil(dynamics.release(48))
        XCTAssertNil(dynamics.release(56))
        XCTAssertNotNil(dynamics.press(48, at: 12))
        XCTAssertNotNil(dynamics.release(48))
    }
}
