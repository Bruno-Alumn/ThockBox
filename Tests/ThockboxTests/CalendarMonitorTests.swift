import EventKit
import XCTest
@testable import Thockbox

final class CalendarMonitorTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func event(from start: TimeInterval, to end: TimeInterval,
                       allDay: Bool = false, free: Bool = false) -> CalendarMonitor.Event {
        .init(start: now.addingTimeInterval(start * 60), end: now.addingTimeInterval(end * 60),
              isAllDay: allDay, isFree: free)
    }

    func testAMeetingHappeningNowMutes() {
        XCTAssertTrue(CalendarMonitor.isBusy([event(from: -10, to: 20)], at: now))
        XCTAssertTrue(CalendarMonitor.isBusy([event(from: 0, to: 30)], at: now), "starts right now")
        XCTAssertFalse(CalendarMonitor.isBusy([event(from: -30, to: 0)], at: now), "just ended")
        XCTAssertFalse(CalendarMonitor.isBusy([event(from: 5, to: 30)], at: now), "not yet")
    }

    /// Holidays, trips and "free" or declined events don't take up the time.
    func testAllDayAndFreeEventsDont() {
        XCTAssertFalse(CalendarMonitor.isBusy([event(from: -600, to: 800, allDay: true)], at: now))
        XCTAssertFalse(CalendarMonitor.isBusy([event(from: -10, to: 20, free: true)], at: now))
    }

    /// A meeting that was canceled and is still in the calendar, crossed
    /// out, isn't happening: it used to mute like any other. Free and
    /// declined ones don't count either; busy, tentative and events whose
    /// calendar doesn't say (availability "not supported") do.
    func testCanceledFreeAndDeclinedEventsLeaveTheTimeFree() {
        XCTAssertTrue(CalendarMonitor.isFree(availability: .busy, declined: false, status: .canceled))
        XCTAssertTrue(CalendarMonitor.isFree(availability: .free, declined: false, status: .confirmed))
        XCTAssertTrue(CalendarMonitor.isFree(availability: .busy, declined: true, status: .confirmed))
        XCTAssertFalse(CalendarMonitor.isFree(availability: .busy, declined: false, status: .confirmed))
        XCTAssertFalse(CalendarMonitor.isFree(availability: .tentative, declined: false, status: .tentative))
        XCTAssertFalse(CalendarMonitor.isFree(availability: .notSupported, declined: false, status: .none))
    }

    func testNextCheckIsTheNextEdgeOrFifteenMinutes() {
        XCTAssertEqual(CalendarMonitor.nextCheck([event(from: -10, to: 5)], after: now),
                       now.addingTimeInterval(5 * 60), "the meeting ends")
        XCTAssertEqual(CalendarMonitor.nextCheck([event(from: 3, to: 60)], after: now),
                       now.addingTimeInterval(3 * 60), "the next one starts")
        XCTAssertEqual(CalendarMonitor.nextCheck([event(from: 120, to: 180)], after: now),
                       now.addingTimeInterval(15 * 60), "nothing soon")
        XCTAssertEqual(CalendarMonitor.nextCheck([event(from: 3, to: 60, free: true)], after: now),
                       now.addingTimeInterval(15 * 60), "free events don't matter")
    }

    func testCalendarChoiceSummary() {
        let calendars = ["work", "home", "holidays"].map {
            CalendarMonitor.CalendarInfo(id: $0, title: $0, account: "iCloud")
        }
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: []), "All")
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: ["holidays"], locale: Locale(identifier: "en_US")), "2 of 3")
        // In the region's digits, as the numbers beside it are.
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: ["holidays"], locale: Locale(identifier: "en@numbers=arab")), "٢ of ٣")
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: ["holidays"], locale: Locale(identifier: "hi_IN@numbers=deva")),
                       "२ of ३")
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: [], locale: Locale(identifier: "en@numbers=arab")), "All")
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: ["work", "home", "holidays"]), "None")
        XCTAssertEqual(CalendarMonitor.summary(calendars, ignoring: ["gone"]), "All",
                       "a removed calendar doesn't count against the others")
    }

    /// Calendars of the test's own: the real ones ask for access.
    private final class TestCalendars: CalendarSource {
        var isAuthorized = true
        let changes: AnyObject = NSObject()
        var all: [(calendar: String, event: CalendarMonitor.Event)] = []
        private(set) var looks = 0
        func requestAccess(_ done: @escaping (Bool) -> Void) { done(isAuthorized) }
        func reset() {}
        func calendars() -> [CalendarMonitor.CalendarInfo] {
            ["work", "home"].map { .init(id: $0, title: $0, account: "") }
        }
        func events(in calendarIDs: Set<String>, from start: Date, to end: Date) -> [CalendarMonitor.Event] {
            looks += 1
            return all.filter { calendarIDs.contains($0.calendar) }.map(\.event)
                .filter { $0.start < end && $0.end > start }
        }
    }

    /// An event that many minutes from the clock as it is.
    private func meeting(from start: TimeInterval, to end: TimeInterval) -> CalendarMonitor.Event {
        .init(start: Date().addingTimeInterval(start * 60), end: Date().addingTimeInterval(end * 60),
              isAllDay: false, isFree: false)
    }

    private func wait(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// For as long as a busy Mac takes.
    private func waitUntil(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { wait() }
    }

    private func makeState(reading calendars: TestCalendars) -> AppState {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.makeCalendarSource = { calendars }
        state.muteDuringMeetings = true
        waitUntil { state.calendarAccess != .unknown }
        return state
    }

    /// The timer waits for the next event by the clock as it was: a meeting
    /// the clock was set into muted up to 15 minutes late.
    func testTheClockSetIntoAMeetingMutesAtOnce() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: 120, to: 180))]
        let state = makeState(reading: calendars)
        XCTAssertEqual(state.calendarAccess, .granted)
        XCTAssertNil(state.automaticMute)
        state.clockChanged(now: Date().addingTimeInterval(130 * 60))
        XCTAssertEqual(state.automaticMute, .meeting)
        state.clockChanged()
        XCTAssertNil(state.automaticMute, "and put right")
    }

    func testTheClockDoesntReadCalendarsItMayNot() {
        let calendars = TestCalendars()
        calendars.isAuthorized = false
        let state = makeState(reading: calendars)
        XCTAssertEqual(state.calendarAccess, .denied)
        state.clockChanged()
        XCTAssertEqual(calendars.looks, 0)
    }

    /// With no time between two meetings there's never none on, and Play
    /// Anyway for the first went on through the second.
    func testPlayAnywayIsOverWhenTheNextMeetingStarts() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: -30, to: 30)), ("work", meeting(from: 30, to: 60))]
        let state = makeState(reading: calendars)
        XCTAssertEqual(state.automaticMute, .meeting)
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        state.clockChanged(now: Date().addingTimeInterval(29 * 60))
        XCTAssertNil(state.automaticMute, "still the same one")
        state.clockChanged(now: Date().addingTimeInterval(31 * 60))
        XCTAssertEqual(state.automaticMute, .meeting)
        state.playAnyway(now: Date().addingTimeInterval(32 * 60))
        XCTAssertNil(state.automaticMute, "chosen for this one too")
        state.clockChanged(now: Date().addingTimeInterval(33 * 60))
        XCTAssertNil(state.automaticMute)
    }

    /// Chosen at 11:10 by a clock that's then set back an hour, it held
    /// through the meeting at 11:00 as well.
    func testPlayAnywayWithTheClockSetBack() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: -30, to: 30)), ("work", meeting(from: 30, to: 90))]
        let state = makeState(reading: calendars)
        state.clockChanged(now: Date().addingTimeInterval(40 * 60))
        state.playAnyway(now: Date().addingTimeInterval(40 * 60))
        state.clockChanged()
        XCTAssertNil(state.automaticMute)
        state.clockChanged(now: Date().addingTimeInterval(31 * 60))
        XCTAssertEqual(state.automaticMute, .meeting)
    }

    /// One that starts while another is on mutes as well; once it's over,
    /// what was chosen for the longer one isn't undone a second time.
    func testAMeetingInsideAnother() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: -30, to: 90)), ("home", meeting(from: 10, to: 20))]
        let state = makeState(reading: calendars)
        state.playAnyway()
        state.clockChanged(now: Date().addingTimeInterval(11 * 60))
        XCTAssertEqual(state.automaticMute, .meeting)
        state.playAnyway(now: Date().addingTimeInterval(12 * 60))
        state.clockChanged(now: Date().addingTimeInterval(21 * 60))
        XCTAssertNil(state.automaticMute, "back in the longer one only")
    }

    /// An account that syncs says so many times in a row.
    func testManyChangesInARowAreOneLook() {
        let calendars = TestCalendars()
        let state = makeState(reading: calendars)
        XCTAssertEqual(calendars.looks, 1)
        calendars.all = [("work", meeting(from: -10, to: 10))]
        for _ in 0..<20 { NotificationCenter.default.post(name: .EKEventStoreChanged, object: calendars.changes) }
        waitUntil { calendars.looks > 1 }
        wait(0.2)
        XCTAssertEqual(calendars.looks, 2)
        XCTAssertEqual(state.automaticMute, .meeting)
        calendars.all = []
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: calendars.changes)
        waitUntil { calendars.looks > 2 }
        XCTAssertEqual(calendars.looks, 3, "a later change is looked at too")
        XCTAssertNil(state.automaticMute)
    }

    func testOnlyTheChosenCalendarsAreRead() {
        let calendars = TestCalendars()
        calendars.all = [("home", meeting(from: -10, to: 10))]
        let state = makeState(reading: calendars)
        XCTAssertEqual(state.calendars.map(\.id), ["home", "work"])
        XCTAssertEqual(state.automaticMute, .meeting)
        state.ignoredCalendarIDs = ["home"]
        XCTAssertNil(state.automaticMute)
        state.ignoredCalendarIDs = []
        XCTAssertEqual(state.automaticMute, .meeting)
    }

    /// Access withdrawn in System Settings, and allowed again.
    func testAccessWithdrawnDuringAMeeting() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: -10, to: 10))]
        let state = makeState(reading: calendars)
        calendars.isAuthorized = false
        state.refreshOnOpen()
        XCTAssertEqual(state.calendarAccess, .denied)
        XCTAssertNil(state.automaticMute)
        XCTAssertEqual(state.calendars, [])
        calendars.isAuthorized = true
        state.refreshOnOpen()
        XCTAssertEqual(state.calendarAccess, .granted)
        XCTAssertEqual(state.automaticMute, .meeting)
    }

    /// Allowed again, and the calendars change before Settings or the menu
    /// is opened: Settings went on saying ThockBox can't see them.
    func testAChangeNoticesThatAccessIsBack() {
        let calendars = TestCalendars()
        calendars.all = [("work", meeting(from: -10, to: 10))]
        let state = makeState(reading: calendars)
        calendars.isAuthorized = false
        state.refreshOnOpen()
        XCTAssertEqual(state.calendarAccess, .denied)
        calendars.isAuthorized = true
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: calendars.changes)
        waitUntil { state.automaticMute == .meeting }
        XCTAssertEqual(state.automaticMute, .meeting)
        XCTAssertEqual(state.calendarAccess, .granted)
    }

    func testIgnoredCalendarsAreSaved() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.readsCalendars = false
        state.ignoredCalendarIDs = ["holidays"]
        XCTAssertEqual(AppState(defaults: defaults).ignoredCalendarIDs, ["holidays"])
    }
}
