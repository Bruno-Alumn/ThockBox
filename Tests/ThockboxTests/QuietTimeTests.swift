import XCTest
@testable import Thockbox

final class QuietTimeTests: XCTestCase {
    /// The quiet hours pickers show the saved times on every day of the
    /// year. Counted as hours after midnight, 22:00 came out as 23:00 on
    /// the day the clocks go forward and 21:00 on the day they go back,
    /// while quiet hours still started at 22:00.
    func testTheSavedTimeIsShownOnDaysTheClocksChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // In 2027 there: forward on March 14, back on November 7.
        for (month, day) in [(3, 14), (11, 7), (6, 1)] {
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12)))
            for minutes in [0, 8 * 60, 22 * 60, 23 * 60 + 59] {
                let shown = calendar.dateComponents([.day, .hour, .minute],
                                                    from: QuietTime.date(minutes, on: noon, calendar: calendar))
                XCTAssertEqual((shown.hour ?? -1) * 60 + (shown.minute ?? -1), minutes, "\(month)/\(day)")
                XCTAssertEqual(shown.day, day, "the same day")
            }
        }
    }

    /// 02:30 doesn't exist on the day the clocks go forward: the picker
    /// shows when quiet hours start that day instead, 03:00.
    func testATimeTheClockSkipsShowsTheNextOneThatExists() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 12)))
        let shown = calendar.dateComponents([.day, .hour, .minute],
                                            from: QuietTime.date(2 * 60 + 30, on: noon, calendar: calendar))
        XCTAssertEqual([shown.day, shown.hour, shown.minute], [14, 3, 0])
    }
}
