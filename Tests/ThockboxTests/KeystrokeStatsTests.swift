import XCTest
@testable import Thockbox

final class KeystrokeStatsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func day(_ s: String, hour: Int = 12) -> Date {
        let c = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current,
                               year: Int(s.prefix(4)), month: Int(s.dropFirst(5).prefix(2)),
                               day: Int(s.suffix(2)), hour: hour)
        return c.date!
    }

    /// The date can go back: flying west over midnight, or the clock set
    /// back. The day gone back to carries on from its count; it used to
    /// start again at zero, and the next midnight then replaced what had
    /// been counted with only what was typed since.
    func testGoingBackADayKeepsThatDaysCount() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-21"))
        for _ in 0..<6 { stats.record(now: day("2026-11-21")) }
        for _ in 0..<2 { stats.record(now: day("2026-11-22", hour: 1)) }
        stats.record(now: day("2026-11-21", hour: 20))
        XCTAssertEqual(stats.today, 7, "the 21st again, where it left off")
        stats.flush()
        XCTAssertEqual(KeystrokeStats(defaults: defaults, now: day("2026-11-21", hour: 21)).today, 7, "saved")
        stats.record(now: day("2026-11-22", hour: 9))
        XCTAssertEqual(stats.today, 3, "and the 22nd where it left off")
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-11-21,7\n2026-11-22,3\n")
        XCTAssertEqual(stats.total, 10)
    }

    /// Going back a day carries its count on, but the typing time starts
    /// over. The speed goes by the keys typed in that time; it used to
    /// divide the whole day's count by it and show hundreds of words a
    /// minute.
    func testSpeedAfterGoingBackADayCountsOnlyWhatWasTimed() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-21"))
        let morning = day("2026-11-21", hour: 9)
        for i in 0..<3_000 { stats.record(now: morning.addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertEqual(stats.wordsPerMinute ?? 0, 60, accuracy: 1)
        stats.record(now: day("2026-11-22", hour: 1))
        let back = day("2026-11-21", hour: 20)
        for i in 0..<300 { stats.record(now: back.addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertEqual(stats.today, 3_300, "the 21st, where it left off")
        XCTAssertEqual(stats.wordsPerMinute ?? 0, 60, accuracy: 1)
        stats.flush()
        let relaunched = KeystrokeStats(defaults: defaults, now: back.addingTimeInterval(120))
        XCTAssertEqual(relaunched.wordsPerMinute ?? 0, 60, accuracy: 1, "and after a relaunch")
    }

    /// Typing time saved without the hours it was typed in (as versions
    /// before 1.8 saved it) has no keys to go with it: no speed until
    /// there's new typing, rather than a wrong one.
    func testTypingTimeSavedWithoutItsKeysGivesNoSpeed() {
        defaults.set(KeystrokeStats.dayStamp(day("2026-11-01")), forKey: "statsTodayStamp")
        defaults.set(4_000, forKey: "statsToday")
        defaults.set(900.0, forKey: "statsTypingSeconds")
        let stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01", hour: 15))
        XCTAssertEqual(stats.today, 4_000)
        XCTAssertNil(stats.wordsPerMinute)
    }

    /// Days leave after 30 whether or not there was typing the day before.
    /// Back from weeks away, the best day, the average and the CSV used to
    /// be from before the break until the next midnight.
    func testOldDaysLeaveAfterDaysWithoutTyping() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-09-01"))
        for _ in 0..<9 { stats.record(now: day("2026-09-01")) }
        stats.rollOver(now: day("2026-09-02"))   // midnight, then nothing typed for two months
        stats.rollOver(now: day("2026-11-01"))
        stats.record(now: day("2026-11-01"))
        XCTAssertEqual(stats.bestDay?.date, "2026-11-01")
        XCTAssertNil(stats.dailyAverage)
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-11-01,1\n")
        XCTAssertEqual(defaults.dictionary(forKey: "statsHistory")?.count, 0, "saved")
        XCTAssertEqual(stats.total, 10, "the total keeps them")
    }

    /// A new day saves the total as well. The finished day is saved in
    /// full then, but its last keys (up to 99) weren't in the saved total
    /// yet, and stayed out of it if ThockBox was killed before the next save.
    func testTheTotalIsSavedWhenTheDayChanges() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<40 { stats.record(now: day("2026-11-01")) }
        stats.rollOver(now: day("2026-11-02"))   // midnight; then killed, with nothing flushed
        let relaunched = KeystrokeStats(defaults: defaults, now: day("2026-11-02", hour: 13))
        XCTAssertEqual(relaunched.total, 40)
        XCTAssertEqual(relaunched.lastWeek(now: day("2026-11-02", hour: 13)).map(\.count).suffix(2), [40, 0])
    }

    func testCSVListsDaysOldestFirstWithToday() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<3 { stats.record(now: day("2026-11-01")) }
        for _ in 0..<2 { stats.record(now: day("2026-11-03")) }
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-11-01,3\n2026-11-03,2\n")
    }

    /// 300 keys over a minute of steady typing is 60 words a minute; a
    /// long pause in the middle doesn't drag it down.
    func testWordsPerMinuteLeavesOutPauses() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        let start = day("2026-11-01")
        for i in 0..<150 { stats.record(now: start.addingTimeInterval(Double(i) * 0.2)) }
        let later = start.addingTimeInterval(600)   // a ten-minute break
        for i in 0..<150 { stats.record(now: later.addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertEqual(stats.wordsPerMinute ?? 0, 60, accuracy: 1)
    }

    func testShortcutsStatsReadTheSameNumbers() {
        let start = day("2026-11-01")
        var stats = KeystrokeStats(defaults: defaults, now: start)
        XCTAssertEqual(TypingStat.wordsPerMinute.value(in: stats, now: start), 0, "no speed yet: 0")
        for i in 0..<300 { stats.record(now: start.addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertEqual(TypingStat.keystrokesToday.value(in: stats, now: start), 300)
        XCTAssertEqual(TypingStat.keystrokesTotal.value(in: stats, now: start), 300)
        XCTAssertEqual(TypingStat.wordsPerMinute.value(in: stats, now: start), 60, accuracy: 1)
        XCTAssertEqual(TypingStat.streak.value(in: stats, now: start), 1)
    }

    func testCountsAreSavedEveryHundredKeys() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<(KeystrokeStats.saveEvery - 1) { stats.record(now: day("2026-11-01")) }
        XCTAssertEqual(defaults.integer(forKey: "statsTotal"), 0)
        stats.record(now: day("2026-11-01"))
        XCTAssertEqual(defaults.integer(forKey: "statsTotal"), KeystrokeStats.saveEvery)
        stats.record(now: day("2026-11-01"))
        stats.flush()
        XCTAssertEqual(defaults.integer(forKey: "statsTotal"), KeystrokeStats.saveEvery + 1)
    }

    func testNoSpeedUntilThereIsEnoughTyping() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for i in 0..<20 { stats.record(now: day("2026-11-01").addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertNil(stats.wordsPerMinute)
    }

    func testTypingTimeResetsWithTheDay() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for i in 0..<300 { stats.record(now: day("2026-11-01").addingTimeInterval(Double(i) * 0.2)) }
        XCTAssertNotNil(stats.wordsPerMinute)
        stats.record(now: day("2026-11-02"))
        XCTAssertEqual(stats.typingSeconds, 0)
    }

    func testBestDayAndDailyAverage() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        XCTAssertNil(stats.bestDay)
        XCTAssertNil(stats.dailyAverage)
        for _ in 0..<100 { stats.record(now: day("2026-11-01")) }
        for _ in 0..<300 { stats.record(now: day("2026-11-02")) }
        for _ in 0..<50 { stats.record(now: day("2026-11-03")) }
        XCTAssertEqual(stats.bestDay?.date, "2026-11-02")
        XCTAssertEqual(stats.bestDay?.count, 300)
        XCTAssertEqual(stats.dailyAverage, 200, "finished days only, not today's 50")
    }

    func testStreakCountsDaysInARow() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for d in ["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-05", "2026-11-06"] {
            stats.record(now: day(d))
        }
        XCTAssertEqual(stats.streak(now: day("2026-11-06")), 2, "the gap on the 4th ends it")
        stats.record(now: day("2026-11-07"))
        XCTAssertEqual(stats.streak(now: day("2026-11-07")), 3)
        stats.flush()   // as at quit
        let nextMorning = KeystrokeStats(defaults: defaults, now: day("2026-11-08", hour: 7))
        XCTAssertEqual(nextMorning.streak(now: day("2026-11-08", hour: 7)), 3, "not lost before typing today")
        XCTAssertEqual(nextMorning.streak(now: day("2026-11-10")), 0, "a day missed")
    }

    func testCountsByHourAndResetsAtMidnight() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<3 { stats.record(now: day("2026-11-01", hour: 9)) }
        stats.record(now: day("2026-11-01", hour: 14))
        XCTAssertEqual(stats.todayByHour[9], 3)
        XCTAssertEqual(stats.todayByHour[14], 1)
        stats.flush()
        XCTAssertEqual(KeystrokeStats(defaults: defaults, now: day("2026-11-01", hour: 15)).todayByHour[9], 3, "kept across a relaunch")
        stats.record(now: day("2026-11-02", hour: 9))
        XCTAssertEqual(stats.todayByHour[9], 1, "a new day starts over")
        XCTAssertEqual(stats.todayByHour.reduce(0, +), 1)
    }

    /// The day and hour are looked up on the first press of an hour and
    /// reused for the rest of it; the next hour and midnight still start
    /// on their first press.
    func testPressesEitherSideOfTheHourCountInTheirOwnHour() {
        let late = day("2026-11-03", hour: 22)
        var stats = KeystrokeStats(defaults: defaults, now: late)
        stats.record(now: late)
        stats.record(now: late.addingTimeInterval(3599))
        stats.record(now: late.addingTimeInterval(3600))
        XCTAssertEqual(stats.todayByHour[22], 2)
        XCTAssertEqual(stats.todayByHour[23], 1)
        stats.record(now: late.addingTimeInterval(7199))
        stats.record(now: late.addingTimeInterval(7200))   // midnight
        XCTAssertEqual(stats.today, 1, "a new day")
        XCTAssertEqual(stats.todayByHour[0], 1)
        XCTAssertEqual(stats.todayByHour[23], 0)
        XCTAssertEqual(stats.total, 5)
    }

    func testCountsTodayAndTotal() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<3 { stats.record(now: day("2026-11-01")) }
        XCTAssertEqual(stats.today, 3)
        XCTAssertEqual(stats.total, 3)
    }

    func testNewDayResetsTodayButNotTotal() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        stats.record(now: day("2026-11-01", hour: 23))
        stats.record(now: day("2026-11-02", hour: 0))
        XCTAssertEqual(stats.today, 1)
        XCTAssertEqual(stats.total, 2)
    }

    func testLaunchOnALaterDayDoesNotShowYesterdaysCount() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<5 { stats.record(now: day("2026-11-01")) }
        stats.flush()

        let relaunched = KeystrokeStats(defaults: defaults, now: day("2026-11-03"))
        XCTAssertEqual(relaunched.today, 0)
        XCTAssertEqual(relaunched.total, 5)
    }

    func testRolloverWithoutKeystrokes() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        stats.record(now: day("2026-11-01"))
        stats.rollOver(now: day("2026-11-02"))   // midnight notification
        XCTAssertEqual(stats.today, 0)
        XCTAssertEqual(stats.total, 1)
    }

    func testCountsSurviveARelaunchOnTheSameDay() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<7 { stats.record(now: day("2026-11-01")) }
        stats.flush()
        let relaunched = KeystrokeStats(defaults: defaults, now: day("2026-11-01", hour: 18))
        XCTAssertEqual(relaunched.today, 7)
        XCTAssertEqual(relaunched.total, 7)
    }
    func testFinishedDaysAreKeptForTheWeekChart() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for _ in 0..<5 { stats.record(now: day("2026-11-01")) }
        for _ in 0..<2 { stats.record(now: day("2026-11-03")) }
        stats.flush()

        let week = KeystrokeStats(defaults: defaults, now: day("2026-11-03")).lastWeek(now: day("2026-11-03"))
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.map(\.count), [0, 0, 0, 0, 5, 0, 2], "Nov 1, an idle Nov 2, then today")
    }

    func testHistoryDropsDaysOlderThanAMonth() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-09-01"))
        stats.record(now: day("2026-09-01"))
        stats.record(now: day("2026-11-01"))
        let saved = defaults.dictionary(forKey: "statsHistory") as? [String: Int] ?? [:]
        XCTAssertNil(saved["2026-09-01"])
    }

}

final class StatsStoreTests: XCTestCase {
    func testMenuCountRefreshesOnceAfterABurst() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // The app waits half a second before it shows a count; the test a
        // hundredth, and looks a tenth of a second on.
        let store = StatsStore(defaults: defaults, refreshDelay: 0.01)
        var publishes = 0
        let sub = store.objectWillChange.sink { publishes += 1 }
        defer { sub.cancel() }

        for _ in 0..<50 { store.record() }
        XCTAssertEqual(store.shown.today, 0, "no re-render per key press")

        let refreshed = expectation(description: "refreshed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { refreshed.fulfill() }
        wait(for: [refreshed], timeout: 2)
        XCTAssertEqual(store.shown.today, 50)
        XCTAssertEqual(publishes, 1, "one refresh for the whole burst")
    }

    /// After a refresh, the next key press starts a new wait: the count in
    /// the menu keeps up for as long as the app runs, not only for the
    /// first burst. Left waiting for a refresh that had already come, it
    /// showed the first burst's count until ThockBox was reopened.
    /// The app's own wait is half a second: "at most twice a second".
    func testTheMenuCountKeepsRefreshingAfterTheFirstBurst() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(StatsStore(defaults: defaults).refreshDelay, 0.5)
        let store = StatsStore(defaults: defaults, refreshDelay: 0.01)
        for burst in 1...2 {
            store.record()
            store.record()
            XCTAssertEqual(store.shown.today, (burst - 1) * 2, "not yet")
            // Fulfilled by the refresh itself, so the test waits no longer
            // than the refresh takes.
            let refreshed = expectation(description: "burst \(burst) is shown")
            let sub = store.$shown.dropFirst().sink { _ in refreshed.fulfill() }
            wait(for: [refreshed], timeout: 2)
            sub.cancel()
            XCTAssertEqual(store.shown.today, burst * 2)
        }
    }


    func testChartBarsReadAsKeystrokes() {
        // In the Mac's own digits, like the last line: "٠" where the region is set to Arabic.
        XCTAssertEqual(KeystrokeChart.spoken(0), 0.formatted() + " keystrokes")
        XCTAssertEqual(KeystrokeChart.spoken(1), "1 keystroke")
        XCTAssertEqual(KeystrokeChart.spoken(1234), 1234.formatted() + " keystrokes")
    }
}
