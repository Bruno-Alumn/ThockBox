import XCTest
@testable import Thockbox

/// When quiet hours are next looked at. A timer waits for the next start or
/// end; picked wrong, the mute begins or ends late, and nothing else in the
/// app notices.
final class QuietHoursTimerTests: XCTestCase {
    /// New York, whatever the Mac is set to. In 2027 its clocks go forward
    /// on March 14 (2:00 becomes 3:00) and back on November 7 (2:00 becomes
    /// 1:00 again).
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day,
                                           hour: hour, minute: minute, second: second))!
    }

    private func next(after now: Date, _ start: Int, _ end: Int) -> Date? {
        AppState.nextQuietChange(after: now, start: start, end: end, calendar: calendar)
    }

    private let night = (start: 22 * 60, end: 8 * 60)

    /// 22:00 to 08:00: before 22:00 the wait is for the start, from then on
    /// for the end the next morning, and after that for the start again.
    func testASpanOverMidnightWaitsForItsStartThenItsEnd() {
        XCTAssertEqual(next(after: at(6, 1, 12), night.start, night.end), at(6, 1, 22), "midday: tonight")
        XCTAssertEqual(next(after: at(6, 1, 21, 59, 59), night.start, night.end), at(6, 1, 22))
        XCTAssertEqual(next(after: at(6, 1, 22), night.start, night.end), at(6, 2, 8),
                       "on the minute it starts: the next thing is the end")
        XCTAssertEqual(next(after: at(6, 1, 22, 0, 1), night.start, night.end), at(6, 2, 8),
                       "where the timer is when it has just fired")
        XCTAssertEqual(next(after: at(6, 1, 23, 59, 59), night.start, night.end), at(6, 2, 8), "before midnight")
        XCTAssertEqual(next(after: at(6, 2, 0), night.start, night.end), at(6, 2, 8), "at midnight")
        XCTAssertEqual(next(after: at(6, 2, 0, 0, 1), night.start, night.end), at(6, 2, 8), "after midnight")
        XCTAssertEqual(next(after: at(6, 2, 7, 59, 59), night.start, night.end), at(6, 2, 8))
        XCTAssertEqual(next(after: at(6, 2, 8, 0, 1), night.start, night.end), at(6, 2, 22), "the day in between")
    }

    /// 12:00 to 14:00 stays within the day: after its end the wait runs
    /// over midnight to the next day's start.
    func testASpanWithinTheDayWaitsOverMidnightForItsNextStart() {
        XCTAssertEqual(next(after: at(6, 1, 9), 12 * 60, 14 * 60), at(6, 1, 12))
        XCTAssertEqual(next(after: at(6, 1, 13), 12 * 60, 14 * 60), at(6, 1, 14))
        XCTAssertEqual(next(after: at(6, 1, 14, 0, 1), 12 * 60, 14 * 60), at(6, 2, 12))
        XCTAssertEqual(next(after: at(6, 1, 23, 59, 59), 12 * 60, 14 * 60), at(6, 2, 12))
    }

    /// The first and the last minute of the day are times like any other.
    func testMidnightAndTheLastMinuteOfTheDay() {
        let lastMinute = 24 * 60 - 1
        XCTAssertEqual(next(after: at(6, 1, 23, 59, 30), 0, lastMinute), at(6, 2, 0), "midnight is next")
        XCTAssertEqual(next(after: at(6, 2, 0, 0, 1), 0, lastMinute), at(6, 2, 23, 59))
        XCTAssertEqual(next(after: at(6, 1, 23, 58), lastMinute, 0), at(6, 1, 23, 59), "a single minute of quiet")
        XCTAssertEqual(next(after: at(6, 1, 23, 59, 1), lastMinute, 0), at(6, 2, 0))
    }

    /// A start equal to the end is no quiet time at all: nothing to wait for.
    func testAStartEqualToTheEndIsNeverWaitedFor() {
        for minute in [0, 9 * 60, 24 * 60 - 1] {
            XCTAssertNil(next(after: at(6, 1, 12), minute, minute), "\(minute)")
            for now in [0, minute, 12 * 60] {
                XCTAssertFalse(AppState.isQuiet(minute: now, start: minute, end: minute))
            }
        }
    }

    /// From any time of day, the time picked is the next one at which quiet
    /// hours actually turn on or off: nothing changes before it, and the
    /// answer is different just after it, when the timer fires. Picking the
    /// later of the start and the end skipped a whole quiet night.
    func testTheTimePickedIsWhenQuietNextTurnsOnOrOff() {
        func isQuiet(_ date: Date, _ start: Int, _ end: Int) -> Bool {
            AppState.isQuiet(minute: AppState.minuteOfDay(date, calendar: calendar), start: start, end: end)
        }
        let spans = [(22 * 60, 8 * 60), (8 * 60, 22 * 60), (12 * 60, 14 * 60), (0, 1), (23 * 60 + 59, 0),
                     (1, 0), (13 * 60 + 30, 13 * 60 + 31)]
        // An ordinary day, and the day the clocks go forward, when the day
        // is an hour short.
        for day in [at(6, 1, 0), at(3, 14, 0)] {
            for (start, end) in spans {
                // Every 37 minutes and 11 seconds, so every time of day comes up.
                for step in 0..<40 {
                    let now = day.addingTimeInterval(Double(step) * 2231)
                    guard let change = next(after: now, start, end) else {
                        return XCTFail("nothing to wait for: \(start)–\(end) at \(now)")
                    }
                    XCTAssertGreaterThan(change, now)
                    XCTAssertLessThanOrEqual(change.timeIntervalSince(now), 24 * 3600, "\(start)–\(end) at \(now)")
                    XCTAssertEqual(isQuiet(change.addingTimeInterval(-1), start, end), isQuiet(now, start, end),
                                   "no change before it: \(start)–\(end) at \(now)")
                    XCTAssertNotEqual(isQuiet(change.addingTimeInterval(1), start, end), isQuiet(now, start, end),
                                      "a change at it: \(start)–\(end) at \(now)")
                }
            }
        }
    }

    /// The night the clocks go forward is an hour short and the night they
    /// go back an hour long: quiet hours still end at 8 on the clock, not
    /// ten hours after they began.
    func testANightTheClocksChangeEndsAtEightOnTheClock() {
        let spring = next(after: at(3, 13, 22, 0, 1), night.start, night.end)
        XCTAssertEqual(spring, at(3, 14, 8))
        XCTAssertEqual(spring?.timeIntervalSince(at(3, 13, 22)), 9 * 3600)
        let autumn = next(after: at(11, 6, 22, 0, 1), night.start, night.end)
        XCTAssertEqual(autumn, at(11, 7, 8))
        XCTAssertEqual(autumn?.timeIntervalSince(at(11, 6, 22)), 11 * 3600)
    }

    /// 02:30 doesn't exist on the day the clocks go forward. Quiet hours set
    /// to start then start at 03:00, the first time after it that does (as
    /// the picker in Settings shows that day), not a day late.
    func testAStartTheClockSkipsIsTheNextTimeThatExists() {
        let start = 2 * 60 + 30
        let change = next(after: at(3, 14, 1), start, 8 * 60)
        XCTAssertEqual(change, at(3, 14, 3))
        XCTAssertEqual(change?.timeIntervalSince(at(3, 14, 1)), 3600, "an hour after 01:00 that night")
        XCTAssertTrue(AppState.isQuiet(minute: AppState.minuteOfDay(at(3, 14, 3, 0, 1), calendar: calendar),
                                       start: start, end: 8 * 60), "and quiet it is, once the timer fires")
        XCTAssertEqual(next(after: at(3, 14, 3, 0, 1), start, 8 * 60), at(3, 14, 8), "then the end, as always")
        XCTAssertEqual(next(after: at(3, 14, 8, 0, 1), start, 8 * 60), at(3, 15, 2, 30), "and 02:30 the next night")
    }

    /// 01:30 comes twice on the day the clocks go back. The wait is for the
    /// first, and after it for the second an hour later: the clock says
    /// 01:30 again, and the check costs nothing.
    func testATimeTheClockRepeatsIsWaitedForBothTimes() throws {
        let end = 60 + 30
        let first = try XCTUnwrap(next(after: at(11, 7, 0, 30), 22 * 60, end))
        XCTAssertEqual(first.timeIntervalSince(at(11, 7, 0, 30)), 3600, "the first 01:30, an hour on")
        let second = try XCTUnwrap(next(after: first.addingTimeInterval(1), 22 * 60, end))
        XCTAssertEqual(second.timeIntervalSince(first), 3600, "the second")
        XCTAssertEqual(next(after: second.addingTimeInterval(1), 22 * 60, end), at(11, 7, 22), "then tonight's start")
    }

    /// The minute of the day is the one on the clock, also on the days the
    /// clocks change: 03:00 on the short day is minute 180, two hours after
    /// midnight though it is.
    func testTheMinuteOfTheDayIsTheOneOnTheClock() {
        XCTAssertEqual(AppState.minuteOfDay(at(6, 1, 0), calendar: calendar), 0)
        XCTAssertEqual(AppState.minuteOfDay(at(6, 1, 23, 59, 59), calendar: calendar), 24 * 60 - 1)
        XCTAssertEqual(AppState.minuteOfDay(at(6, 1, 13, 7, 30), calendar: calendar), 13 * 60 + 7)
        XCTAssertEqual(AppState.minuteOfDay(at(3, 14, 0).addingTimeInterval(2 * 3600), calendar: calendar), 3 * 60)
        XCTAssertEqual(AppState.minuteOfDay(at(11, 7, 0).addingTimeInterval(2 * 3600 + 30 * 60), calendar: calendar),
                       60 + 30, "the second 01:30")
        // The same moment is another minute of the day elsewhere.
        var tokyo = calendar
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(AppState.minuteOfDay(at(6, 1, 13, 7), calendar: tokyo), 2 * 60 + 7)
    }
}

/// The timer itself, on an app state: that it waits for the time picked,
/// and starts over when a setting changes.
final class QuietHoursWaitTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The time the timer should be waiting for, worked out before and after
    /// the state did: the two agree unless a start or end passed in between.
    private func assertWaitsForTheNextChange(_ state: AppState, since before: Date,
                                             file: StaticString = #filePath, line: UInt = #line) {
        guard let timer = state.quietTimer, timer.isValid else {
            return XCTFail("no timer is waiting", file: file, line: line)
        }
        let expected = [before, Date()].compactMap {
            AppState.nextQuietChange(after: $0, start: state.quietStart, end: state.quietEnd)
        }
        XCTAssertFalse(expected.isEmpty, file: file, line: line)
        // A second after the change, so the clock already shows the new minute.
        XCTAssertTrue(expected.contains { abs(timer.fireDate.timeIntervalSince($0) - 1) < 0.001 },
                      "waits until \(timer.fireDate), not a second after one of \(expected)", file: file, line: line)
    }

    /// With quiet hours on, a timer waits for their next start or end, and
    /// for the new one whenever a time is changed. Off, or with a start
    /// equal to the end, nothing waits.
    func testATimerWaitsForTheNextStartOrEnd() throws {
        let state = AppState(defaults: defaults)
        XCTAssertNil(state.quietTimer, "off by default")

        var before = Date()
        state.quietHours = true
        assertWaitsForTheNextChange(state, since: before)
        let first = try XCTUnwrap(state.quietTimer)

        // An end a minute or two from now is the next thing to wait for,
        // whatever the time is; a start then, too.
        before = Date()
        let soon = (AppState.minuteOfDay(before) + 2) % (24 * 60)
        state.quietEnd = soon
        XCTAssertFalse(first.isValid, "the old wait is over")
        assertWaitsForTheNextChange(state, since: before)
        XCTAssertLessThan(try XCTUnwrap(state.quietTimer).fireDate.timeIntervalSince(before), 121 + 1)

        before = Date()
        state.quietEnd = (soon + 600) % (24 * 60)
        state.quietStart = soon
        assertWaitsForTheNextChange(state, since: before)
        XCTAssertLessThan(try XCTUnwrap(state.quietTimer).fireDate.timeIntervalSince(before), 121 + 1)

        let last = try XCTUnwrap(state.quietTimer)
        state.quietEnd = state.quietStart
        XCTAssertNil(state.quietTimer, "an empty span: nothing to wait for")
        XCTAssertFalse(last.isValid)

        state.quietEnd = (soon + 600) % (24 * 60)
        XCTAssertNotNil(state.quietTimer)
        let running = try XCTUnwrap(state.quietTimer)
        state.quietHours = false
        XCTAssertNil(state.quietTimer, "turned off")
        XCTAssertFalse(running.isValid)
    }

    /// When the timer fires it starts the wait for the change after that
    /// one. Without that, quiet hours began on time and never ended: their
    /// start was the last thing the app waited for.
    func testATimerThatFiresWaitsForTheChangeAfterIt() throws {
        let state = AppState(defaults: defaults)
        state.quietHours = true
        let first = try XCTUnwrap(state.quietTimer)
        let before = Date()
        first.fire()
        XCTAssertFalse(first.isValid, "it fires once")
        XCTAssertFalse(try XCTUnwrap(state.quietTimer) === first, "and another waits in its place")
        assertWaitsForTheNextChange(state, since: before)
        state.quietHours = false
        XCTAssertNil(state.quietTimer)
    }

    /// Changing a time applies right away, not at the next start or end:
    /// moving the start to before now mutes on the spot.
    func testChangingATimeAppliesAtOnce() {
        let state = AppState(defaults: defaults)
        let now = AppState.minuteOfDay(Date())
        // A span that began ten hours ago and ended five hours ago.
        state.quietStart = (now + 14 * 60) % (24 * 60)
        state.quietEnd = (now + 19 * 60) % (24 * 60)
        state.quietHours = true
        XCTAssertNil(state.automaticMute, "over since five hours")
        state.quietEnd = (now + 5 * 60) % (24 * 60)
        XCTAssertEqual(state.automaticMute, .quietHours, "now it runs for five more hours")
        state.quietStart = (now + 60) % (24 * 60)
        XCTAssertNil(state.automaticMute, "and now it starts in an hour")
        state.quietHours = false
        XCTAssertNil(state.quietTimer)
    }
}
