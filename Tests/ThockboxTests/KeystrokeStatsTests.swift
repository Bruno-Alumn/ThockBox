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

    /// Counts no keyboard has reached, in settings written by hand or
    /// damaged: each is taken as the most a count can be, and one below
    /// zero as none. Counted on from, added up or averaged they were past
    /// what a number holds, which crashed ThockBox at the next key, or
    /// when the menu or the Activity page showed them.
    func testCountsNoKeyboardReachedAreShownAndCountedOn() {
        defaults.set(Int.max, forKey: "statsToday")
        defaults.set(Int.max, forKey: "statsTotal")
        defaults.set("2026-11-21", forKey: "statsTodayStamp")
        defaults.set(Array(repeating: Int.max, count: 24), forKey: "statsTodayByHour")
        defaults.set(45.0, forKey: "statsTypingSeconds")
        defaults.set(["2026-11-20": Int.max, "2026-11-19": Int.max, "2026-11-18": Int.min], forKey: "statsHistory")
        defaults.set(["2026-11-17": Int.max], forKey: "statsHistoryLeaving")

        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-21"))
        let most = KeystrokeStats.mostKeys
        XCTAssertEqual([stats.today, stats.total], [most, most])
        stats.record(now: day("2026-11-21"))
        XCTAssertEqual([stats.today, stats.total], [most + 1, most + 1], "and counted on from there")
        XCTAssertEqual(stats.dailyAverage, most, "the day below zero isn't one with typing")
        XCTAssertEqual(stats.bestDay?.count, most + 1)
        XCTAssertNotNil(stats.wordsPerMinute)
        XCTAssertEqual(stats.lastWeek(now: day("2026-11-21")).map(\.count), [0, 0, 0, 0, most, most, most + 1])
        XCTAssertTrue(stats.csv().contains("2026-11-18,0\n"), stats.csv())

        // The next day, with the day that was leaving back among the rest.
        stats.record(now: day("2026-11-22"))
        XCTAssertEqual(stats.today, 1)
        XCTAssertEqual(stats.total, most + 2)
        XCTAssertEqual(stats.dailyAverage, most, "three days at the most, and one a key over")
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

    /// A clock set months ahead and then put right: a slip in Date & Time,
    /// or a date changed to try something. Every day kept was "over 30 days
    /// old" for that moment, and the history was emptied for good. The days
    /// are out of every figure while the date is ahead, and back with it.
    func testAClockSetAheadAndPutBackKeepsTheHistory() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-11-01"))
        for d in ["2026-11-01", "2026-11-02", "2026-11-03"] {
            for _ in 0..<5 { stats.record(now: day(d)) }
        }
        stats.rollOver(now: day("2027-03-01"))
        XCTAssertNil(stats.bestDay, "four months on, none of them counts")
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2027-03-01,0\n")
        XCTAssertEqual(defaults.dictionary(forKey: "statsHistory")?.count, 0)

        // Put right after a relaunch, as when the date was wrong at startup.
        stats = KeystrokeStats(defaults: defaults, now: day("2026-11-03", hour: 13))
        XCTAssertEqual(stats.today, 5, "the 3rd, where it left off")
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-11-01,5\n2026-11-02,5\n2026-11-03,5\n")
        XCTAssertEqual(stats.bestDay?.count, 5)
        XCTAssertEqual(stats.total, 15)
        XCTAssertEqual(stats.streak(now: day("2026-11-03", hour: 13)), 3)
    }

    /// Keys typed while the clock was months ahead are on a day that hasn't
    /// come. Once it's put right that day is in no figure: it used to be the
    /// best day, count in the average and be the last row of the CSV, until
    /// it came.
    func testADayThatHasntComeIsInNoFigure() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2027-01-09"))
        for _ in 0..<5 { stats.record(now: day("2027-01-09")) }
        for _ in 0..<3 { stats.record(now: day("2027-01-10")) }
        for _ in 0..<9 { stats.record(now: day("2027-03-10")) }
        XCTAssertEqual(stats.bestDay?.count, 9, "as far as anyone can tell it's March")
        stats.rollOver(now: day("2027-01-10", hour: 13))
        for figures in [stats, KeystrokeStats(defaults: defaults, now: day("2027-01-10", hour: 14))] {
            XCTAssertEqual(figures.today, 3, "the 10th, where it left off")
            XCTAssertEqual(figures.bestDay?.date, "2027-01-09")
            XCTAssertEqual(figures.dailyAverage, 5)
            XCTAssertEqual(figures.csv(), "date,keystrokes\n2027-01-09,5\n2027-01-10,3\n")
            XCTAssertEqual(figures.total, 17, "the total has every key")
        }
    }

    /// The other way round, a clock set back by mistake: now every real day
    /// is one that hasn't come. They're out of the figures meanwhile, and
    /// all back once it's put right, also with a midnight in between.
    func testAClockSetBackAndPutRightKeepsTheHistory() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2027-03-08"))
        for d in ["2027-03-08", "2027-03-09", "2027-03-10"] {
            for _ in 0..<5 { stats.record(now: day(d)) }
        }
        stats.rollOver(now: day("2027-01-10"))
        XCTAssertNil(stats.bestDay)
        XCTAssertNil(stats.dailyAverage)
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2027-01-10,0\n")
        for _ in 0..<2 { stats.record(now: day("2027-01-10")) }
        stats.rollOver(now: day("2027-01-11"))
        stats.rollOver(now: day("2027-01-12"))

        stats = KeystrokeStats(defaults: defaults, now: day("2027-03-10", hour: 13))
        XCTAssertEqual(stats.today, 5, "the 10th, where it left off")
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2027-03-08,5\n2027-03-09,5\n2027-03-10,5\n")
        XCTAssertEqual(stats.streak(now: day("2027-03-10", hour: 13)), 3)
    }

    /// Flying west over midnight leaves keys on tomorrow, and over the date
    /// line on the day after. They were typed: they go on counting.
    func testTomorrowsKeysCountAfterFlyingWest() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2027-01-10"))
        stats.record(now: day("2027-01-10"))
        for _ in 0..<4 { stats.record(now: day("2027-01-11", hour: 1)) }
        for _ in 0..<6 { stats.record(now: day("2027-01-12", hour: 1)) }
        stats.record(now: day("2027-01-10", hour: 22))
        XCTAssertEqual(stats.bestDay?.date, "2027-01-12")
        XCTAssertEqual(stats.dailyAverage, 5)
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2027-01-10,2\n2027-01-11,4\n2027-01-12,6\n")
    }

    /// The same wait doesn't keep old days around: back from a long break,
    /// they're out of the figures that day and gone at the next midnight.
    func testDaysThatPassedThirtyAreGoneADayLater() {
        var stats = KeystrokeStats(defaults: defaults, now: day("2026-09-01"))
        for _ in 0..<9 { stats.record(now: day("2026-09-01")) }
        stats.rollOver(now: day("2026-11-01"))
        XCTAssertEqual(defaults.dictionary(forKey: "statsHistoryLeaving") as? [String: Int], ["2026-09-01": 9])
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-11-01,0\n")
        stats.rollOver(now: day("2026-11-02"))
        XCTAssertEqual(defaults.dictionary(forKey: "statsHistoryLeaving")?.count, 0)
        // And the date going back after that doesn't bring them back.
        stats.rollOver(now: day("2026-09-02"))
        XCTAssertEqual(stats.csv(), "date,keystrokes\n2026-09-02,0\n")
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


    /// Counts are saved soon after typing, not only every 100 keys and at
    /// quit: a crash, a force quit or a power cut lost up to 99 of them.
    func testCountsAreSavedSoonAfterTyping() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StatsStore(defaults: defaults, saveDelay: 0.1)
        for _ in 0..<7 { store.record() }
        XCTAssertEqual(defaults.integer(forKey: "statsToday"), 0, "not on every key")

        // However long a busy Mac takes to get to it. The store is kept
        // until then: nothing below names it, the save holds it weakly,
        // and a store let go after its last use (as on the Intel runner)
        // never saves.
        withExtendedLifetime(store) {
            let giveUp = Date().addingTimeInterval(10)
            while defaults.integer(forKey: "statsToday") == 0, Date() < giveUp {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        XCTAssertEqual(defaults.integer(forKey: "statsToday"), 7)
        XCTAssertEqual(defaults.integer(forKey: "statsTotal"), 7)
    }

    /// Lets the counts reach the interface, a moment after a key (the
    /// stores here are made with a refresh delay of 0.01 s).
    private func waitForRefresh() {
        let refreshed = expectation(description: "refreshed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refreshed.fulfill() }
        wait(for: [refreshed], timeout: 2)
    }

    /// The settings window is kept after it closes. Left on Activity, its
    /// page went on following the counts, and drew both of its charts again
    /// twice a second while you typed, with nobody to see them. It's told
    /// only while the window is open, and gets the latest as it opens.
    func testActivityPageFollowsTheCountsOnlyWhileItsWindowIsOpen() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StatsStore(defaults: defaults, refreshDelay: 0.01)
        var redraws = 0
        let sub = store.activity.objectWillChange.sink { redraws += 1 }
        defer { sub.cancel() }

        // Never opened, as after a launch.
        for _ in 0..<50 { store.record() }
        waitForRefresh()
        XCTAssertEqual(store.shown.today, 50, "the menu bar still follows")
        XCTAssertEqual(redraws, 0, "a page nobody sees isn't drawn")

        store.windowIsOpen = true
        XCTAssertEqual(store.activity.shown.today, 50, "the latest counts as the window opens")
        XCTAssertEqual(redraws, 1)
        store.windowIsOpen = true
        XCTAssertEqual(redraws, 1, "an open window brought to the front again isn't drawn for it")

        for _ in 0..<10 { store.record() }
        waitForRefresh()
        XCTAssertEqual(store.activity.shown.today, 60)
        XCTAssertEqual(redraws, 2, "one refresh for a burst, like the menu bar's")

        store.windowIsOpen = false
        for _ in 0..<5 { store.record() }
        waitForRefresh()
        store.rollOver()
        XCTAssertEqual(store.shown.today, 65)
        XCTAssertEqual(store.activity.shown.today, 60, "as it was when the window closed")
        XCTAssertEqual(redraws, 2)

        store.windowIsOpen = true
        XCTAssertEqual(store.activity.shown.today, 65)
        XCTAssertEqual(redraws, 3)
    }

    /// A key typed just before the window opens is on the page at once, not
    /// half a second later with the next refresh.
    func testOpeningTheWindowShowsKeysNotYetRefreshed() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StatsStore(defaults: defaults, refreshDelay: 0.01)
        for _ in 0..<3 { store.record() }
        store.windowIsOpen = true
        XCTAssertEqual(store.activity.shown.today, 3)
    }


    func testChartBarsReadAsKeystrokes() {
        // In the Mac's own digits, like the last line: "٠" where the region is set to Arabic.
        XCTAssertEqual(KeystrokeChart.spoken(0), 0.formatted() + " keystrokes")
        XCTAssertEqual(KeystrokeChart.spoken(1), 1.formatted() + " keystroke")
        XCTAssertEqual(KeystrokeChart.spoken(1234), 1234.formatted() + " keystrokes")
    }

    /// Each of the day's 24 bars has its own hour's name, on any day. The
    /// name was taken from today's date, and on the day the clocks go
    /// forward the hour they skip was given the next one's: "1 AM, 3 AM,
    /// 3 AM". Where they change at midnight, the first label under the
    /// chart read "1 AM".
    ///
    /// The old names were only wrong on such a day, which today rarely
    /// is, so this holds them to the hours of a day that has all 24.
    func testEveryHourOfTheChartHasItsOwnName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var hourOnly = Date.FormatStyle.dateTime.hour()
        hourOnly.timeZone = .gmt
        let names = (0..<24).map { HourlyChart.hourName($0) }
        for hour in 0..<24 {
            let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: hour))!
            XCTAssertEqual(names[hour], date.formatted(hourOnly), "hour \(hour)")
        }
        XCTAssertEqual(Set(names).count, 24, "\(names)")

        // Why not today's date: on the day New York's clocks go forward,
        // setting the hour to 2 gives 3.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let springDay = newYork.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        let skipped = newYork.date(bySettingHour: 2, minute: 0, second: 0, of: springDay)
        XCTAssertEqual(skipped.map { newYork.component(.hour, from: $0) }, 3)
    }

    /// VoiceOver reads an hour's bar as a time of day, "18:00, 240
    /// keystrokes". With the name under the chart, a Mac on a 24-hour clock
    /// read it as two numbers: "18, 240 keystrokes".
    func testVoiceOverReadsABarsHourAsATime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = .gmt
        let spoken = (0..<24).map(HourlyChart.spokenHour)
        for hour in 0..<24 {
            let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: hour))!
            XCTAssertEqual(spoken[hour], date.formatted(time), "hour \(hour)")
            XCTAssertFalse(spoken[hour].allSatisfy(\.isNumber), "\(spoken[hour]) is a bare number")
        }
        XCTAssertEqual(Set(spoken).count, 24, "\(spoken)")
    }

    /// A bar with one keystroke is read in the same digits as its
    /// neighbors. It alone was in Western digits, whatever the region's.
    func testABarWithOneKeystrokeIsInTheRegionsDigits() {
        XCTAssertDigitsOfTheRegion(KeystrokeChart.spoken(1))
        XCTAssertDigitsOfTheRegion(KeystrokeChart.spoken(1234))
    }
}
