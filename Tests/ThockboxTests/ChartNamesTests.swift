import XCTest
@testable import Thockbox

/// What the Activity charts call their bars: the hours of today's chart and
/// the days of the week's. VoiceOver reads these, so a wrong one is wrong
/// with nothing on screen to show it.
final class ChartNamesTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// New York, whatever the Mac is set to. In 2027 its clocks go forward
    /// on Sunday March 14 and back on Sunday November 7.
    private let newYork: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int, in calendar: Calendar? = nil) -> Date {
        (calendar ?? newYork).date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    /// The number in an hour's name: 6 in "6 AM", 18 in "18" or "18 Uhr".
    private func number(in name: String) -> Int? {
        Int(name.filter(\.isNumber))
    }

    /// Where the clock counts to twelve twice, each hour is named by its
    /// number on that clock, and the same number before and after noon is
    /// told apart ("6 AM", "6 PM").
    func testHoursAreNamedOnATwelveHourClock() {
        let locale = Locale(identifier: "en_US")
        let names = (0..<24).map { HourlyChart.hourName($0, locale: locale) }
        XCTAssertEqual(names.map(number), (0..<24).map { $0 % 12 == 0 ? 12 : $0 % 12 }, "\(names)")
        XCTAssertEqual(Set(names).count, 24, "no two hours share a name: \(names)")
        XCTAssertTrue(names[6].contains("AM") && names[18].contains("PM"), "\(names[6]), \(names[18])")
    }

    /// Where the clock counts to 24, the hour's own number is its name.
    func testHoursAreNamedOnATwentyFourHourClock() {
        for region in ["en_GB", "de_DE", "ja_JP"] {
            let locale = Locale(identifier: region)
            let names = (0..<24).map { HourlyChart.hourName($0, locale: locale) }
            XCTAssertEqual(names.map(number), Array(0..<24), "\(region): \(names)")
            XCTAssertEqual(Set(names).count, 24, region)
        }
    }

    /// The best day of the last thirty is named from its stamp. Some days
    /// have no midnight: the clocks go forward at it in Cairo, Beirut,
    /// Havana and Santiago. Asked for by its midnight, such a day wasn't
    /// found, and the page read "9,412 on 2026-04-24"; on the day itself it
    /// didn't say "today".
    func testTheBestDayHasANameWhereTheDayHasNoMidnight() {
        let locale = Locale(identifier: "en_US")
        for (zone, stamp, name) in [("Africa/Cairo", "2026-04-24", "Friday, Apr 24"),
                                    ("America/Havana", "2026-03-08", "Sunday, Mar 8"),
                                    ("America/Santiago", "2026-09-06", "Sunday, Sep 6"),
                                    ("America/New_York", "2026-11-01", "Sunday, Nov 1"),
                                    ("Pacific/Kiritimati", "2026-01-01", "Thursday, Jan 1")] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            let parts = stamp.split(separator: "-").compactMap { Int($0) }
            func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: day, hour: hour, minute: minute))!
            }
            XCTAssertEqual(ActivityPage.dayName(stamp, calendar: calendar, locale: locale, now: time(parts[2] + 3, 9)), name, zone)
            XCTAssertEqual(ActivityPage.dayName(stamp, calendar: calendar, locale: locale, now: time(parts[2], 1, 30)), "today", zone)
            XCTAssertEqual(ActivityPage.dayName(stamp, calendar: calendar, locale: locale, now: time(parts[2], 23, 59)), "today", zone)
            XCTAssertEqual(ActivityPage.dayName(stamp, calendar: calendar, locale: locale, now: time(parts[2] + 1, 1, 30)), name,
                           "\(zone), the day after")
        }
        // As VoiceOver is given it, the month is in full: "Nov" is for the eye.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let later = newYork.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(ActivityPage.dayName("2026-11-02", calendar: newYork, locale: english, now: later), "Monday, Nov 2")
        XCTAssertEqual(ActivityPage.dayName("2026-11-02", calendar: newYork, locale: english, now: later, spoken: true), "Monday, November 2")
        XCTAssertEqual(ActivityPage.dayName("2026-12-01", calendar: newYork, locale: english, now: later, spoken: true), "today")
        XCTAssertEqual(ActivityPage.dayName("soon", calendar: newYork, locale: english, now: later, spoken: true), "soon")
        // What isn't a day's stamp is shown as it is.
        // Nor is a calendar asked for the day of a year no calendar has:
        // a history written by hand can hold any number.
        for stamp in ["", "soon", "2026-13-45", "2026-02-30", "2026-04", "2026-04-24-1", "2026-4-x",
                      "9223372036854775807-01-01", "2026-9223372036854775807-01", "2026-01-9223372036854775807",
                      "0-01-01", "10000-01-01", "2026-00-10", "2026-01-00"] {
            XCTAssertEqual(ActivityPage.dayName(stamp), stamp)
        }
    }

    /// Each bar of the week's chart is named after its day, in the user's
    /// language, by the day it is where the user is: a bar that starts at
    /// midnight in Tokyo is still Sunday afternoon in Greenwich.
    func testDaysAreNamedInTheUsersLanguageAndTimeZone() {
        let sunday = at(3, 14, 0)
        XCTAssertEqual(KeystrokeChart.dayName(sunday, calendar: newYork, locale: Locale(identifier: "en_US")), "Sunday")
        XCTAssertEqual(KeystrokeChart.dayName(sunday, calendar: newYork, locale: Locale(identifier: "de_DE")), "Sonntag")
        XCTAssertEqual(KeystrokeChart.dayName(sunday, calendar: newYork, locale: Locale(identifier: "ja_JP")), "日曜日")
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let monday = at(3, 15, 0, in: tokyo)
        XCTAssertEqual(KeystrokeChart.dayName(monday, calendar: tokyo, locale: Locale(identifier: "en_US")), "Monday")
        var honolulu = Calendar(identifier: .gregorian)
        honolulu.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        XCTAssertEqual(KeystrokeChart.dayName(at(3, 15, 0, in: honolulu), calendar: honolulu,
                                              locale: Locale(identifier: "en_US")), "Monday")
        // Late on Sunday evening in Honolulu it is Monday in most of the
        // world, Monday evening in Tokyo: with this and the Tokyo midnight
        // above, no time zone the Mac could be in gives both names by itself.
        XCTAssertEqual(KeystrokeChart.dayName(at(3, 14, 23, in: honolulu), calendar: honolulu,
                                              locale: Locale(identifier: "en_US")), "Sunday")
    }

    /// The week's chart has a bar for each of the last seven days, today
    /// last, each starting at its own midnight, also in a week the clocks
    /// change. Counted back 24 hours at a time, the week after the clocks
    /// go forward had two Saturdays and no Sunday.
    func testTheWeekIsSevenDaysInARowAlsoWhenTheClocksChange() {
        let stats = KeystrokeStats(defaults: defaults, now: at(3, 17, 15))
        let english = Locale(identifier: "en_US")
        for (month, today, days) in [(3, 17, Array(11...17)), (11, 10, Array(4...10)), (6, 16, Array(10...16))] {
            let week = stats.lastWeek(now: at(month, today, 15), calendar: newYork)
            XCTAssertEqual(week.map { newYork.component(.day, from: $0.date) }, days, "month \(month)")
            XCTAssertEqual(week.map { KeystrokeChart.dayName($0.date, calendar: newYork, locale: english) },
                           ["Thursday", "Friday", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday"],
                           "month \(month)")
            for day in week {
                XCTAssertEqual(day.date, newYork.startOfDay(for: day.date), "month \(month)")
            }
        }
    }
}
