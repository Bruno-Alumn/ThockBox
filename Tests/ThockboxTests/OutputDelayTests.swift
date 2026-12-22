import XCTest
@testable import Thockbox

final class OutputDelayTests: XCTestCase {
    /// The "Play through" row is drawn again on every tick of a slider drag
    /// on its page, and asking the engine how long its output takes costs
    /// more than drawing the row. It's asked once, then again after a while
    /// or as soon as sound goes somewhere else.
    func testTheEngineIsAskedOnceThenAgainAfterAWhileOrOnANewOutput() {
        let delay = OutputDelay()
        var latency = 0.18
        XCTAssertEqual(delay.milliseconds(for: "airpods true", at: 100) { latency }, 180)
        latency = 0.2
        XCTAssertEqual(delay.milliseconds(for: "airpods true", at: 101) { latency }, 180, "kept during a drag")
        XCTAssertEqual(delay.milliseconds(for: "airpods true", at: 100 + OutputDelay.keptFor - 0.1) { latency }, 180)
        XCTAssertEqual(delay.lookups, 1)
        XCTAssertEqual(delay.milliseconds(for: "airpods true", at: 100 + OutputDelay.keptFor) { latency }, 200,
                       "asked again after a while")
        XCTAssertEqual(delay.lookups, 2)
        latency = 0.004
        XCTAssertEqual(delay.milliseconds(for: "speakers true", at: 100 + OutputDelay.keptFor + 1) { latency }, 4,
                       "another output is asked about at once")
        XCTAssertEqual(delay.lookups, 3)
    }
}
