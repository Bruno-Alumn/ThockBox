import Foundation

/// Today / all-time keystroke counts, persisted to UserDefaults. A value
/// type so AppState publishes one change per keystroke, not one per counter.
struct KeystrokeStats {
    private(set) var today: Int
    private(set) var total: Int
    private var stamp: String
    /// Time spent typing today: the gaps between key presses, leaving out
    /// pauses (anything over `pauseSeconds`), for words per minute.
    private(set) var typingSeconds: Double
    /// Today's keystrokes in each hour, midnight first.
    private(set) var todayByHour: [Int]
    private var lastPress: Date?
    static let pauseSeconds = 2.0
    /// The most a saved count is taken to be: a thousand keys a second for
    /// thirty years. The counts are added up and averaged, and ones from a
    /// settings file written by hand, each near the largest number there
    /// is, came to more than a number holds.
    static let mostKeys = 1_000_000_000_000

    /// A saved count as one that can be counted on from: none below zero,
    /// and none over `mostKeys`.
    private static func saved(_ count: Int) -> Int {
        min(max(count, 0), mostKeys)
    }
    static let saveEvery = 100
    /// Finished days, "yyyy-MM-dd" → count. Kept for 30 days.
    private var history: [String: Int]
    /// The days that passed 30 at the last change of day. No figure counts
    /// them. They go for good at the next change, unless the date is
    /// within 30 days of them again by then: a clock set months ahead by
    /// mistake and then put right used to empty the history on the spot.
    private var leaving: [String: Int]
    /// The last day the figures count, two after today: further than time
    /// zones reach, as flying west over midnight leaves keys on tomorrow.
    private var lastCounted = ""
    /// The finished days the figures go by. A clock set months ahead by
    /// mistake and then put right leaves the keys typed meanwhile on a day
    /// that hasn't come. Such days are only left out and stay saved, since
    /// it can be today's date that's wrong, and then they're the real ones.
    private var counted: [String: Int] { history.filter { $0.key <= lastCounted } }
    private let defaults: UserDefaults
    /// The hour of the last key press, and its place in `todayByHour`.
    /// Presses within it are on the same day and in the same hour, so they
    /// skip the date formatting and calendar lookup, which took ~1.4 µs a key.
    private var knownHour: (span: Range<Date>, index: Int)?

    init(defaults: UserDefaults, now: Date = Date()) {
        self.defaults = defaults
        today = Self.saved(defaults.integer(forKey: "statsToday"))
        total = Self.saved(defaults.integer(forKey: "statsTotal"))
        stamp = defaults.string(forKey: "statsTodayStamp") ?? ""
        typingSeconds = defaults.double(forKey: "statsTypingSeconds")
        let hours = defaults.array(forKey: "statsTodayByHour") as? [Int] ?? []
        todayByHour = hours.count == 24 ? hours.map(Self.saved) : Array(repeating: 0, count: 24)
        // Typing time saved without the hours (by a version before 1.8) has
        // no keys to go with it: start it again rather than show a speed.
        if hours.count != 24 { typingSeconds = 0 }
        history = (defaults.dictionary(forKey: "statsHistory") as? [String: Int] ?? [:]).mapValues(Self.saved)
        leaving = (defaults.dictionary(forKey: "statsHistoryLeaving") as? [String: Int] ?? [:]).mapValues(Self.saved)
        rollOver(now: now)
    }

    /// Starts the day's count once the date is no longer the saved stamp's,
    /// so a count from yesterday isn't shown as today's.
    mutating func rollOver(now: Date = Date()) {
        // Also called when the clock or time zone changes: look the hour up again.
        knownHour = nil
        lastCounted = Self.dayStamp(now.addingTimeInterval(2 * 86_400))
        let day = Self.dayStamp(now)
        guard day != stamp else { return }
        var days = history
        if !stamp.isEmpty, today > 0 { days[stamp] = today }
        // Days leave after 30, on every new day. They used to leave only
        // after a day with typing: back from weeks away, the best day, the
        // average and the CSV were still from before, until the next midnight.
        let cutoff = Self.dayStamp(now.addingTimeInterval(-30 * 86_400))
        // Out of every figure now, but kept one change of day longer: see
        // `leaving`. The ones from last time that are within the 30 days
        // again (the date went back) return, and the rest are dropped.
        let returned = leaving.filter { $0.key >= cutoff }
        let passed = days.filter { $0.key < cutoff }
        days = days.filter { $0.key >= cutoff }.merging(returned, uniquingKeysWith: +)
        if passed != leaving {
            leaving = passed
            defaults.set(leaving, forKey: "statsHistoryLeaving")
        }
        stamp = day
        // A new day starts at zero. But the date can also go back to a day
        // that was counted already (flying west, the clock set back): carry
        // on from its count, which the next midnight would otherwise replace
        // with only what was typed since.
        let before = days.removeValue(forKey: day)
        today = before ?? 0
        if days != history {
            history = days
            defaults.set(history, forKey: "statsHistory")
        }
        typingSeconds = 0
        lastPress = nil
        todayByHour = Array(repeating: 0, count: 24)
        defaults.set(0.0, forKey: "statsTypingSeconds")
        defaults.removeObject(forKey: "statsTodayByHour")
        defaults.set(day, forKey: "statsTodayStamp")
        defaults.set(today, forKey: "statsToday")
        // The finished day is saved in full just above. Its last keys (up to
        // `saveEvery`) weren't in the saved total yet, and stayed out of it
        // if ThockBox was then killed before the next save.
        defaults.set(total, forKey: "statsTotal")
    }

    mutating func record(now: Date = Date()) {
        let hour = hourIndex(at: now)
        today += 1
        total += 1
        todayByHour[hour] += 1
        if let lastPress {
            let gap = now.timeIntervalSince(lastPress)
            if gap > 0, gap <= Self.pauseSeconds { typingSeconds += gap }
        }
        lastPress = now
        // Each save is a round trip to the defaults service, so save every
        // `saveEvery` strokes; flush() covers the remainder at quit.
        if today % Self.saveEvery == 0 {
            flush()
        }
    }

    /// The hour of the day at `now`, after rolling over to a new day if it
    /// has started. Only the first press in each hour looks either up.
    private mutating func hourIndex(at now: Date) -> Int {
        if let knownHour, knownHour.span.contains(now) { return knownHour.index }
        rollOver(now: now)
        let calendar = Calendar.current
        let index = calendar.component(.hour, from: now)
        knownHour = calendar.dateInterval(of: .hour, for: now).map { ($0.start..<$0.end, index) }
        return index
    }

    /// Today's typing speed at five keystrokes a word, once there's been
    /// half a minute of typing to go on.
    var wordsPerMinute: Int? {
        guard typingSeconds >= 30 else { return nil }
        // The keys typed in that time are the hours' own, which start over
        // with it. `today` can hold more: after the date goes back to a day
        // already counted it carries that day's count, and dividing all of
        // it by a minute of new typing gave speeds in the thousands.
        return Int((Double(todayByHour.reduce(0, +)) / 5 / (typingSeconds / 60)).rounded())
    }

    func flush() {
        defaults.set(todayByHour, forKey: "statsTodayByHour")
        defaults.set(typingSeconds, forKey: "statsTypingSeconds")
        defaults.set(today, forKey: "statsToday")
        defaults.set(total, forKey: "statsTotal")
    }

    struct Day: Identifiable {
        let date: Date
        let count: Int
        var id: Date { date }
    }

    /// The last seven days, oldest first, ending with today. Days without
    /// typing count as zero.
    func lastWeek(now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let start = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { back in
            guard let date = calendar.date(byAdding: .day, value: -back, to: start) else { return nil }
            let key = Self.dayStamp(date)
            return Day(date: date, count: key == stamp ? today : history[key] ?? 0)
        }
    }

    /// Days in a row with typing, up to today, or up to yesterday while
    /// today has none yet (so the streak isn't lost first thing in the
    /// morning). Limited by the 30 days kept.
    func streak(now: Date = Date(), calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: now)
        let typedToday = Self.dayStamp(day) == stamp && today > 0
        if !typedToday { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var count = typedToday ? 1 : 0
        if typedToday { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        while (history[Self.dayStamp(day)] ?? 0) > 0 {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// The busiest kept day (today included) and its count; nil before any.
    var bestDay: (date: String, count: Int)? {
        var days = counted
        if !stamp.isEmpty, today > 0 { days[stamp] = today }
        return days.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { ($0.key, $0.value) }
    }

    /// Average keystrokes on the kept days you typed, not counting today
    /// (it isn't over yet); nil until there's a finished day.
    var dailyAverage: Int? {
        let finished = counted.values.filter { $0 > 0 }
        guard !finished.isEmpty else { return nil }
        return Int((Double(finished.reduce(0, +)) / Double(finished.count)).rounded())
    }

    /// Every day kept (the last 30 plus today) as CSV, oldest first:
    /// "date,keystrokes" with ISO dates, for a spreadsheet.
    func csv() -> String {
        var days = counted
        if !stamp.isEmpty { days[stamp] = today }
        let rows = days.sorted { $0.key < $1.key }.map { "\($0.key),\($0.value)" }
        return (["date,keystrokes"] + rows).joined(separator: "\n") + "\n"
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayStamp(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }
}

/// Keeps the counts out of AppState and publishes them at most twice a
/// second. Each change to the counts text re-lays out the whole menu, even
/// while it's closed: publishing per key cost ~2.6 ms CPU per key vs ~0.2.
final class StatsStore: ObservableObject {
    /// What the menu shows; trails `stats` by up to `refreshDelay`.
    @Published private(set) var shown: KeystrokeStats
    /// The same counts for the settings window's Activity page, which gets
    /// them only while the window is open (see `windowIsOpen`).
    let activity: ActivityCounts
    private var stats: KeystrokeStats
    private var refreshPending = false
    let refreshDelay: TimeInterval
    /// Counts are saved this long after typing starts or goes on, at the
    /// latest. Every `saveEvery` keys alone left up to 99 for the next quit
    /// to save, and a crash, a force quit or a power cut isn't a quit. A
    /// save is a few round trips to the defaults service: one for each ten
    /// seconds of typing, and none per key.
    private let saveDelay: TimeInterval
    private var savePending = false

    /// Whether the settings window is open, so that its Activity page
    /// follows the counts. The window is kept after it closes, and a page
    /// left on Activity went on drawing both of its charts twice a second
    /// while you typed: about 20 ms of the main thread each time, and 20 MB
    /// for the drawing. The page gets the latest counts as the window opens.
    var windowIsOpen = false {
        didSet { if windowIsOpen, !oldValue { activity.shown = stats } }
    }

    /// The delays are parameters so tests need not wait for them.
    init(defaults: UserDefaults, refreshDelay: TimeInterval = 0.5, saveDelay: TimeInterval = 10) {
        stats = KeystrokeStats(defaults: defaults)
        shown = stats
        activity = ActivityCounts(stats)
        self.refreshDelay = refreshDelay
        self.saveDelay = saveDelay
    }

    func record() {
        stats.record()
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + refreshDelay) { [weak self] in
            guard let self else { return }
            refreshPending = false
            show()
            saveSoon()
        }
    }

    /// Started from the refresh, which runs twice a second at most, so a
    /// key press does no more than it did.
    private func saveSoon() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay) { [weak self] in
            guard let self else { return }
            savePending = false
            stats.flush()
        }
    }

    /// `now` is a parameter so tests can change the day.
    func rollOver(now: Date = Date()) {
        stats.rollOver(now: now)
        show()
    }

    private func show() {
        shown = stats
        if windowIsOpen { activity.shown = stats }
    }

    func flush() { stats.flush() }
}

/// The counts as the settings window's Activity page shows them: the
/// latest while the window is open, and the ones it closed on after that
/// (see StatsStore.windowIsOpen).
final class ActivityCounts: ObservableObject {
    @Published fileprivate(set) var shown: KeystrokeStats

    fileprivate init(_ stats: KeystrokeStats) {
        shown = stats
    }
}
