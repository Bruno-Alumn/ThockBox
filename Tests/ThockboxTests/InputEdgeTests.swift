import XCTest
@testable import Thockbox

/// The ends of what the idle check can be handed: a timeout that makes no
/// sense, and a clock that doesn't run forward.
final class IdleModeEdgeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// Only a timeout above zero ever mutes. A negative one (a settings
    /// file edited by hand) is "never", like zero, not "always".
    func testANegativeTimeoutNeverMutes() {
        let mode = IdleMode(now: start)
        for timeout in [-1, -60, Int.min] {
            XCTAssertFalse(mode.isIdle(at: start, timeoutMinutes: timeout), "\(timeout)")
            XCTAssertFalse(mode.isIdle(at: start.addingTimeInterval(86_400), timeoutMinutes: timeout), "\(timeout)")
            XCTAssertFalse(mode.isIdle(at: .distantFuture, timeoutMinutes: timeout), "\(timeout)")
        }
    }

    /// The shortest timeout Settings offers, to the second.
    func testOneMinuteIsSixtySeconds() {
        let mode = IdleMode(now: start)
        XCTAssertFalse(mode.isIdle(at: start, timeoutMinutes: 1), "no time has passed")
        XCTAssertFalse(mode.isIdle(at: start.addingTimeInterval(59.999), timeoutMinutes: 1))
        XCTAssertTrue(mode.isIdle(at: start.addingTimeInterval(60), timeoutMinutes: 1))
        XCTAssertTrue(mode.isIdle(at: .distantFuture, timeoutMinutes: 60), "however long it has been")
    }

    /// The clock can be set back: then the last key press is in the future.
    /// That isn't idle, and it is again once the time since has passed.
    func testAClockSetBackIsNotIdle() {
        var mode = IdleMode(now: start)
        mode.recordActivity(now: start.addingTimeInterval(3600))
        XCTAssertFalse(mode.isIdle(at: start, timeoutMinutes: 1), "an hour before the last key press")
        XCTAssertFalse(mode.isIdle(at: .distantPast, timeoutMinutes: 1))
        XCTAssertFalse(mode.isIdle(at: start.addingTimeInterval(3600 + 59), timeoutMinutes: 1))
        XCTAssertTrue(mode.isIdle(at: start.addingTimeInterval(3600 + 60), timeoutMinutes: 1))
        XCTAssertEqual(mode.timeLeft(at: start, timeoutMinutes: 1), 60, "not an hour and a minute")
        XCTAssertEqual(mode.timeLeft(at: start.addingTimeInterval(3600 + 45), timeoutMinutes: 1), 15)
        XCTAssertEqual(mode.timeLeft(at: .distantFuture, timeoutMinutes: 1), 0)
        for never in [0, -1, Int.min] {
            XCTAssertEqual(mode.timeLeft(at: .distantFuture, timeoutMinutes: never), .infinity)
        }
        XCTAssertEqual(mode.lastActivity, start.addingTimeInterval(3600))
    }
}

/// The ends of what typing dynamics can be handed: no time at all between
/// two keys, time that runs backwards, and a gap of hours.
final class TypingDynamicsEdgeTests: XCTestCase {
    /// Whatever the gap, a key plays between the lightest and full
    /// strength, and never softer for a longer gap. A strength outside
    /// that would play a key louder than the volume set, or not at all.
    func testEveryGapGivesAStrengthBetweenLightestAndFull() {
        let gaps: [TimeInterval] = [-.infinity, -1e9, -1, -0.001, 0, 0.001, 0.06, 0.0600001, 0.1, 0.2, 0.3,
                                    0.3499999, 0.35, 1, 3600, 1e9, .greatestFiniteMagnitude, .infinity]
        let strengths = gaps.map { TypingDynamics.velocity(gap: $0) }
        for (gap, strength) in zip(gaps, strengths) {
            XCTAssertTrue((TypingDynamics.lightest...1).contains(strength), "\(gap) gives \(strength)")
        }
        XCTAssertEqual(strengths, strengths.sorted(), "a longer gap is never softer")
        XCTAssertEqual(TypingDynamics.velocity(gap: 0), TypingDynamics.lightest, "two keys at once")
        XCTAssertEqual(TypingDynamics.velocity(gap: -1), TypingDynamics.lightest, "time that ran backwards")
        XCTAssertEqual(TypingDynamics.velocity(gap: 3600), 1, "back after an hour")
        // Halfway between the fast and the slow gap is halfway between the two strengths.
        XCTAssertEqual(TypingDynamics.velocity(gap: (TypingDynamics.fastGap + TypingDynamics.slowGap) / 2),
                       (TypingDynamics.lightest + 1) / 2, accuracy: 0.0001)
    }

    /// Two presses at the same moment, and one stamped earlier than the one
    /// before it, are a fast burst: lightest, and nothing breaks.
    func testPressesAtOnceOrOutOfOrderAreAFastBurst() {
        var dynamics = TypingDynamics()
        XCTAssertEqual(dynamics.press(0, at: 100), 1)
        XCTAssertEqual(dynamics.press(1, at: 100), TypingDynamics.lightest, "the same moment")
        XCTAssertEqual(dynamics.press(2, at: 99), TypingDynamics.lightest, "a moment earlier")
        XCTAssertEqual(dynamics.press(3, at: 99 + 3600), 1, "an hour later")
        XCTAssertEqual(dynamics.heldKeys, [0, 1, 2, 3])
    }

    /// A key has one press on record however often it goes down: its second
    /// press replaces the first, and one release ends it.
    func testAKeyPressedTwiceIsHeldOnce() {
        var dynamics = TypingDynamics()
        XCTAssertEqual(dynamics.press(7, at: 10), 1)
        let second = dynamics.press(7, at: 10.01)
        XCTAssertEqual(second, TypingDynamics.lightest)
        XCTAssertEqual(dynamics.heldKeys, [7])
        XCTAssertEqual(dynamics.release(7), second, "the release matches the press that counts")
        XCTAssertNil(dynamics.release(7), "and there is only one")
        XCTAssertTrue(dynamics.heldKeys.isEmpty)
        XCTAssertNil(dynamics.release(.max), "a key no keyboard has")
    }
}
