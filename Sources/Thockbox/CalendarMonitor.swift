import EventKit
import AppKit

/// What CalendarMonitor reads: the Mac's calendars (EventKitCalendars), or
/// a test's own, as asking for the real ones puts up a prompt.
protocol CalendarSource: AnyObject {
    /// Whether macOS lets ThockBox read events right now.
    var isAuthorized: Bool { get }
    /// What posts `.EKEventStoreChanged` when calendars change.
    var changes: AnyObject { get }
    func requestAccess(_ done: @escaping (Bool) -> Void)
    /// Access was allowed since: reads the calendars anew.
    func reset()
    func calendars() -> [CalendarMonitor.CalendarInfo]
    /// Events in these calendars that touch the time between two dates.
    func events(in calendarIDs: Set<String>, from start: Date, to end: Date) -> [CalendarMonitor.Event]
}

/// Reports whether a calendar event is happening now, so sounds can stay
/// quiet during meetings. Reads the calendars macOS already has (iCloud,
/// Google, Exchange) after the user allows it once; nothing leaves the Mac.
///
/// Checks again when an event starts or ends, when calendars change, and at
/// least every 15 minutes, so it never polls tightly.
final class CalendarMonitor {
    /// The parts of an event that decide whether it mutes.
    struct Event {
        let start: Date
        let end: Date
        let isAllDay: Bool
        /// Marked free, declined, or canceled: the time isn't really taken.
        let isFree: Bool
    }

    enum Access { case unknown, granted, denied }

    struct CalendarInfo: Identifiable, Equatable {
        let id: String
        let title: String
        /// The account it belongs to (iCloud, Google, Exchange).
        let account: String
    }

    /// "All", or how many of them count, for the picker's label.
    static func summary(_ calendars: [CalendarInfo], ignoring ignored: Set<String>, locale: Locale = .current) -> String {
        let counted = calendars.filter { !ignored.contains($0.id) }.count
        if counted == calendars.count { return "All" }
        if counted == 0 { return "None" }
        // In the region's digits, like the numbers beside it.
        return "\(counted.formatted(.number.locale(locale))) of \(calendars.count.formatted(.number.locale(locale)))"
    }

    /// Calendars whose events don't mute. Changing it checks again.
    var ignoredCalendarIDs: Set<String> = [] {
        didSet { if access == .granted { check() } }
    }

    /// When the event that's on now started, the last to if there are more;
    /// nil when there's none.
    private(set) var eventStart: Date?
    private(set) var access = Access.unknown
    private let source: CalendarSource
    private let onChange: (Date?) -> Void
    private let onAccess: (Access) -> Void
    private let onCalendars: ([CalendarInfo]) -> Void
    private var timer: Timer?
    private var changeTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(source: CalendarSource = EventKitCalendars(), ignoring ignored: Set<String> = [],
         onChange: @escaping (Date?) -> Void, onAccess: @escaping (Access) -> Void,
         onCalendars: @escaping ([CalendarInfo]) -> Void) {
        self.source = source
        self.ignoredCalendarIDs = ignored
        self.onChange = onChange
        self.onAccess = onAccess
        self.onCalendars = onCalendars
        source.requestAccess { [weak self] granted in
            DispatchQueue.main.async { self?.accessDecided(granted) }
        }
    }

    deinit {
        timer?.invalidate()
        changeTimer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    /// What a look at System Settings changes: access is `allowed` there
    /// now, and `access` is what was known before.
    enum AccessChange { case unchanged, allowed, withdrawn }

    /// The deciding part of `refreshAccess`, apart from asking macOS.
    /// Nothing changes before the first answer has come, and macOS isn't
    /// asked: the request made at the start reports that one itself.
    static func accessChange(from access: Access, allowed: @autoclosure () -> Bool) -> AccessChange {
        switch access {
        case .unknown: .unchanged
        case .denied: allowed() ? .allowed : .unchanged
        case .granted: allowed() ? .unchanged : .withdrawn
        }
    }

    /// Picks up Calendars access switched on or off in System Settings
    /// since it was first decided; nothing announces that change.
    func refreshAccess() {
        switch Self.accessChange(from: access, allowed: source.isAuthorized) {
        case .unchanged:
            break
        case .allowed:
            source.reset()
            accessDecided(true)
        case .withdrawn:
            access = .denied
            onAccess(.denied)
            timer?.invalidate()
            changeTimer?.invalidate()
            changeTimer = nil
            onCalendars([])
            setEventStart(nil)
        }
    }

    /// The clock was changed. The timer goes on counting from before, so a
    /// meeting the clock had jumped into, or out of, was noticed up to 15
    /// minutes late.
    func clockChanged(now: Date = Date()) {
        if access == .granted { check(now: now) }
    }

    /// Calendars that sync announce it over and over for a while, and each
    /// look reads two days of events on the thread that plays the keys. One
    /// look a second later does for all that came until then.
    private func calendarsChanged() {
        guard changeTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            self?.changeTimer = nil
            self?.check()
        }
        RunLoop.main.add(timer, forMode: .common)
        changeTimer = timer
    }

    private func setEventStart(_ start: Date?) {
        guard start != eventStart else { return }
        eventStart = start
        onChange(start)
    }

    private func accessDecided(_ granted: Bool) {
        access = granted ? .granted : .denied
        onAccess(access)
        guard granted else { return }
        guard observers.isEmpty else { return check() }
        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: source.changes, queue: .main
        ) { [weak self] _ in self?.calendarsChanged() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.check() })
        check()
    }

    private func check(now: Date = Date()) {
        // Also when access was withdrawn and is back: a change of calendars
        // or a wake can come before anything else has noticed.
        guard access == .granted, source.isAuthorized else { return refreshAccess() }
        let all = source.calendars()
        onCalendars(all.sorted { ($0.account, $0.title) < ($1.account, $1.title) })
        let counted = Set(all.map(\.id)).subtracting(ignoredCalendarIDs)
        let events = source.events(in: counted, from: now.addingTimeInterval(-86_400),
                                   to: now.addingTimeInterval(86_400))
        setEventStart(Self.latestStart(events, at: now))
        timer?.invalidate()
        let next = Self.nextCheck(events, after: now)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.check() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Whether an event leaves its time free: marked free, declined, or
    /// canceled by whoever called it. A canceled meeting stays in the
    /// calendar, crossed out, until it's removed there (Exchange and Google
    /// keep them), and used to mute for a meeting that wasn't happening.
    static func isFree(availability: EKEventAvailability, declined: Bool, status: EKEventStatus) -> Bool {
        availability == .free || declined || status == .canceled
    }

    /// An event mutes while it's on, unless it lasts all day (a holiday, a
    /// trip) or doesn't take up the time.
    static func counts(_ event: Event) -> Bool {
        !event.isAllDay && !event.isFree
    }

    static func isBusy(_ events: [Event], at now: Date) -> Bool {
        latestStart(events, at: now) != nil
    }

    /// When the last to start of the events on now did, which tells a
    /// meeting from the one that ended as it began. Nil with none on.
    static func latestStart(_ events: [Event], at now: Date) -> Date? {
        events.filter { counts($0) && $0.start <= now && now < $0.end }.map(\.start).max()
    }

    /// The next time the answer can change: an event starting or ending,
    /// and never more than 15 minutes away (calendars can sync late).
    static func nextCheck(_ events: [Event], after now: Date) -> Date {
        let limit = now.addingTimeInterval(15 * 60)
        let edges = events.filter(counts).flatMap { [$0.start, $0.end] }.filter { $0 > now }
        return min(edges.min() ?? limit, limit)
    }
}

/// The calendars macOS has, once it's been allowed.
final class EventKitCalendars: CalendarSource {
    private let store = EKEventStore()

    var changes: AnyObject { store }

    var isAuthorized: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        if #available(macOS 14, *) {
            store.requestFullAccessToEvents { granted, _ in done(granted) }
        } else {
            store.requestAccess(to: .event) { granted, _ in done(granted) }
        }
    }

    func reset() {
        store.reset()
    }

    func calendars() -> [CalendarMonitor.CalendarInfo] {
        store.calendars(for: .event).map {
            CalendarMonitor.CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "")
        }
    }

    func events(in calendarIDs: Set<String>, from start: Date, to end: Date) -> [CalendarMonitor.Event] {
        guard !calendarIDs.isEmpty else { return [] }
        let calendars = store.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) }
        // An empty list would mean every calendar to EventKit.
        guard !calendars.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .map(Self.event)
    }

    private static func event(_ event: EKEvent) -> CalendarMonitor.Event {
        let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
        return CalendarMonitor.Event(
            start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
            isFree: CalendarMonitor.isFree(availability: event.availability, declined: declined, status: event.status))
    }
}
