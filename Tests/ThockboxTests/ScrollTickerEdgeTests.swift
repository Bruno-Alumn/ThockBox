import XCTest
@testable import Thockbox

/// The ends of what scrolling can hand the ticker: no movement, one huge
/// movement, a number that isn't one, and time that doesn't run forward.
final class ScrollTickerEdgeTests: XCTestCase {
    /// Trackpad events that don't move (a finger resting) never tick,
    /// however many there are.
    func testATrackpadThatDoesNotMoveNeverTicks() {
        var ticker = ScrollTicker()
        for i in 0..<1000 {
            XCTAssertFalse(ticker.scroll(delta: 0, precise: true, at: Double(i)))
        }
    }

    /// Up and down both count as travel: wiggling a finger back and forth
    /// ticks like scrolling one way.
    func testTravelCountsInBothDirections() {
        var ticker = ScrollTicker()
        var ticks = 0
        for i in 0..<36 where ticker.scroll(delta: i.isMultiple(of: 2) ? 10 : -10, precise: true, at: Double(i)) {
            ticks += 1
        }
        XCTAssertEqual(ticks, 10, "360 px of travel at 36 px a tick")
    }

    /// The tick comes at a full step of travel, not just past it.
    func testATickComesExactlyAtAFullStep() {
        var ticker = ScrollTicker()
        XCTAssertFalse(ticker.scroll(delta: ScrollTicker.pixelsPerTick - 0.5, precise: true, at: 0))
        XCTAssertTrue(ticker.scroll(delta: 0.5, precise: true, at: 1))
        XCTAssertTrue(ticker.scroll(delta: ScrollTicker.pixelsPerTick, precise: true, at: 2), "a whole step in one event")
    }

    /// One event that covers many steps is one tick, and what's left over
    /// of it counts towards the next.
    func testAHugeMovementIsOneTickAndKeepsItsRemainder() {
        var ticker = ScrollTicker()
        // 100,000 px is 2,777 steps and 28 px.
        XCTAssertTrue(ticker.scroll(delta: 100_000, precise: true, at: 0))
        XCTAssertFalse(ticker.scroll(delta: 7, precise: true, at: 1), "28 + 7 is short of a step")
        XCTAssertTrue(ticker.scroll(delta: 1, precise: true, at: 2), "36")
        XCTAssertTrue(ticker.scroll(delta: -.greatestFiniteMagnitude, precise: true, at: 3), "the largest number there is")
        XCTAssertTrue(ticker.scroll(delta: 100, precise: true, at: 4), "and it goes on working")
    }

    /// A movement that isn't a number, or is infinite, is left out. Added
    /// to the travel it made the travel "not a number" for good, and
    /// scrolling never ticked again until ThockBox was reopened.
    func testAMovementThatIsNotANumberIsLeftOut() {
        for odd in [Double.nan, .infinity, -.infinity, .signalingNaN] {
            var ticker = ScrollTicker()
            XCTAssertFalse(ticker.scroll(delta: 20, precise: true, at: 0))
            XCTAssertFalse(ticker.scroll(delta: odd, precise: true, at: 1), "\(odd)")
            XCTAssertTrue(ticker.scroll(delta: 20, precise: true, at: 2), "\(odd): the 40 px before and after still tick")
            XCTAssertFalse(ticker.scroll(delta: odd, precise: false, at: 3), "\(odd) from a wheel")
            XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: 4), "\(odd): the wheel still ticks")
        }
    }

    /// The first tick plays whatever the time is, and two ticks are never
    /// closer than the shortest interval: to the limit yes, just under it no.
    func testTicksAreNeverCloserThanTheShortestInterval() {
        var ticker = ScrollTicker()
        XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: 0), "the first, at time zero")
        XCTAssertFalse(ticker.scroll(delta: 1, precise: false, at: 0), "the same moment")
        XCTAssertFalse(ticker.scroll(delta: 1, precise: false, at: ScrollTicker.minInterval * 0.999))
        XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: ScrollTicker.minInterval), "exactly the interval")
        XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: 1e9), "after a very long time")
        var negative = ScrollTicker()
        XCTAssertTrue(negative.scroll(delta: 1, precise: false, at: -1e9), "a clock that starts below zero")
    }

    /// Time that runs backwards plays nothing until it has caught up, and
    /// breaks nothing.
    func testTimeRunningBackwardsWaitsUntilItHasCaughtUp() {
        var ticker = ScrollTicker()
        XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: 100))
        XCTAssertFalse(ticker.scroll(delta: 1, precise: false, at: 50))
        XCTAssertFalse(ticker.scroll(delta: 1, precise: false, at: 99.99))
        XCTAssertTrue(ticker.scroll(delta: 1, precise: false, at: 100 + 2 * ScrollTicker.minInterval))
    }

    /// A step of travel that completes too soon after the last tick is
    /// dropped, not saved up: the tick isn't played late, when the fingers
    /// have stopped.
    func testAStepThatComesTooSoonIsDropped() {
        var ticker = ScrollTicker()
        XCTAssertTrue(ticker.scroll(delta: 36, precise: true, at: 0))
        XCTAssertFalse(ticker.scroll(delta: 36, precise: true, at: 0.001), "too soon")
        XCTAssertFalse(ticker.scroll(delta: 1, precise: true, at: 10), "not played later either")
        XCTAssertTrue(ticker.scroll(delta: 35, precise: true, at: 11), "the next full step")
    }
}
