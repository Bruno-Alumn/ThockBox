import EventKit
import AppKit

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

    private(set) var inEvent = false
    private(set) var access = Access.unknown
    private let store = EKEventStore()
    private let onChange: (Bool) -> Void
    private let onAccess: (Access) -> Void
    private let onCalendars: ([CalendarInfo]) -> Void
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(ignoring ignored: Set<String> = [],
         onChange: @escaping (Bool) -> Void, onAccess: @escaping (Access) -> Void,
         onCalendars: @escaping ([CalendarInfo]) -> Void) {
        self.ignoredCalendarIDs = ignored
        self.onChange = onChange
        self.onAccess = onAccess
        self.onCalendars = onCalendars
        requestAccess()
    }

    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    private func requestAccess() {
        let done: (Bool, Error?) -> Void = { [weak self] granted, _ in
            DispatchQueue.main.async { self?.accessDecided(granted) }
        }
        if #available(macOS 14, *) {
            store.requestFullAccessToEvents(completion: done)
        } else {
            store.requestAccess(to: .event, completion: done)
        }
    }

    /// Whether macOS lets ThockBox read events right now.
    private static var isAuthorized: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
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
        switch Self.accessChange(from: access, allowed: Self.isAuthorized) {
        case .unchanged:
            break
        case .allowed:
            store.reset()
            accessDecided(true)
        case .withdrawn:
            access = .denied
            onAccess(.denied)
            timer?.invalidate()
            onCalendars([])
            if inEvent {
                inEvent = false
                onChange(false)
            }
        }
    }

    private func accessDecided(_ granted: Bool) {
        access = granted ? .granted : .denied
        onAccess(access)
        guard granted else { return }
        guard observers.isEmpty else { return check() }
        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in self?.check() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.check() })
        check()
    }

    private func check(now: Date = Date()) {
        guard Self.isAuthorized else { return refreshAccess() }
        let all = store.calendars(for: .event)
        onCalendars(all.map {
            CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "")
        }.sorted { ($0.account, $0.title) < ($1.account, $1.title) })
        let counted = all.filter { !ignoredCalendarIDs.contains($0.calendarIdentifier) }
        // An empty list would mean every calendar to EventKit.
        let events = counted.isEmpty ? [] : store.events(matching: store.predicateForEvents(
            withStart: now.addingTimeInterval(-86_400), end: now.addingTimeInterval(86_400),
            calendars: counted)).map(Self.event)
        let busy = Self.isBusy(events, at: now)
        if busy != inEvent {
            inEvent = busy
            onChange(busy)
        }
        timer?.invalidate()
        let next = Self.nextCheck(events, after: now)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.check() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func event(_ event: EKEvent) -> Event {
        let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
        return Event(start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                     isFree: isFree(availability: event.availability, declined: declined, status: event.status))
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
        events.contains { counts($0) && $0.start <= now && now < $0.end }
    }

    /// The next time the answer can change: an event starting or ending,
    /// and never more than 15 minutes away (calendars can sync late).
    static func nextCheck(_ events: [Event], after now: Date) -> Date {
        let limit = now.addingTimeInterval(15 * 60)
        let edges = events.filter(counts).flatMap { [$0.start, $0.end] }.filter { $0 > now }
        return min(edges.min() ?? limit, limit)
    }
}
