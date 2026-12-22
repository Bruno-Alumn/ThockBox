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

    /// The night the clocks go back, the clock shows one hour twice. Quiet
    /// hours that end in it are over the first time: until 01:30, they used
    /// to mute again from 01:00 to 01:30 the second time round. Ones that
    /// start in it stay on: from 01:30, sounds used to come back for that
    /// half hour.
    func testQuietHoursBeginAndEndOnceInTheHourTheClockShowsTwice() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // In 2027 there: back on November 7, 02:00 to 01:00.
        let firstTime = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 11, day: 7, hour: 1, minute: 15)))
        let secondTime = firstTime.addingTimeInterval(3600)
        XCTAssertEqual(AppState.minuteOfDay(secondTime, calendar: calendar), 75, "01:15 on the clock again")
        XCTAssertEqual(AppState.quietMinute(firstTime, calendar: calendar), 75)
        XCTAssertEqual(AppState.quietMinute(firstTime.addingTimeInterval(44 * 60), calendar: calendar), 119)
        XCTAssertEqual(AppState.quietMinute(secondTime, calendar: calendar), 119, "where the first time round ended")
        XCTAssertEqual(AppState.quietMinute(secondTime.addingTimeInterval(44 * 60), calendar: calendar), 119)
        XCTAssertEqual(AppState.quietMinute(secondTime.addingTimeInterval(45 * 60), calendar: calendar), 120, "02:00, once")
        XCTAssertEqual(AppState.quietMinute(secondTime.addingTimeInterval(3 * 3600), calendar: calendar), 255)

        func quiet(_ date: Date, from start: Int, to end: Int) -> Bool {
            AppState.isQuiet(minute: AppState.quietMinute(date, calendar: calendar), start: start, end: end)
        }
        XCTAssertTrue(quiet(firstTime, from: 22 * 60, to: 90))
        XCTAssertFalse(quiet(firstTime.addingTimeInterval(30 * 60), from: 22 * 60, to: 90), "over at 01:30")
        XCTAssertFalse(quiet(secondTime, from: 22 * 60, to: 90), "and not again at the second 01:15")
        XCTAssertFalse(quiet(firstTime, from: 90, to: 8 * 60))
        XCTAssertTrue(quiet(firstTime.addingTimeInterval(30 * 60), from: 90, to: 8 * 60), "on from 01:30")
        XCTAssertTrue(quiet(secondTime, from: 90, to: 8 * 60), "and still on at the second 01:15")
        // Ones that end at 02:00 run until the clock does show 02:00.
        XCTAssertTrue(quiet(secondTime, from: 22 * 60, to: 120))
        XCTAssertFalse(quiet(secondTime.addingTimeInterval(45 * 60), from: 22 * 60, to: 120))
    }

    /// Every other hour of the year goes by the clock, the day the clocks
    /// go forward included.
    func testQuietHoursGoByTheClockOtherwise() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for (month, day) in [(3, 14), (11, 6), (11, 7), (11, 8), (6, 1)] {
            for hour in [0, 3, 4, 12, 23] {
                let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: 7)))
                XCTAssertEqual(AppState.quietMinute(date, calendar: calendar), hour * 60 + 7, "\(month)/\(day) \(hour):07")
            }
        }
        // A zone that never changes its clocks.
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let tokyo = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 11, day: 7, hour: 1, minute: 15)))
        XCTAssertEqual(AppState.quietMinute(tokyo, calendar: calendar), 75)
    }

    /// The minute is worked out without the calendar, which is slower, and
    /// must be the one the calendar gives: in zones a quarter or half an
    /// hour off the others, before 1970, and to the last second of a minute.
    func testTheQuietMinuteIsTheOneOnTheClockInEveryZone() throws {
        for id in ["Asia/Kolkata", "Asia/Kathmandu", "Australia/Lord_Howe", "America/St_Johns", "Pacific/Chatham",
                   "Europe/Madrid", "America/Santiago", "Pacific/Apia", "UTC"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: id))
            let zone = calendar.timeZone
            // Every 37 minutes and a bit for two years from 2027, and for a
            // while in 1965.
            for start in [1_798_761_600.0, -157_766_400.0] {
                for step in 0..<28_000 {
                    let date = Date(timeIntervalSince1970: start + Double(step) * 2_239.9)
                    // But for the hour shown twice (the test above).
                    if zone.secondsFromGMT(for: date.addingTimeInterval(-3 * 3600)) > zone.secondsFromGMT(for: date) { continue }
                    let minute = AppState.quietMinute(date, calendar: calendar)
                    if minute != AppState.minuteOfDay(date, calendar: calendar) {
                        return XCTFail("\(id) \(date): \(minute), not \(AppState.minuteOfDay(date, calendar: calendar))")
                    }
                }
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
