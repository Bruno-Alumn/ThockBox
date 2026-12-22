import XCTest
@testable import Thockbox

/// What ThockBox makes of two things it reads from macOS, apart from the
/// reading: which app holds Secure Input, and whether Calendars access
/// changed in System Settings. The tests say what macOS answered.
final class SystemStateDecisionsTests: XCTestCase {
    private typealias App = (bundleID: String?, name: String?)

    private func holder(isOn: Bool = true, session: [String: Any]? = ["kCGSSessionSecureInputPID": 4321],
                        apps: [pid_t: App] = [4321: ("com.apple.Terminal", "Terminal")]) -> String? {
        SecureInput.holder(isOn: isOn, session: session, app: { apps[$0] })
    }

    /// With Secure Input on, the app the login session names is the one
    /// reported, looked up by the process ID the session gives.
    func testTheAppTheSessionNamesIsReported() {
        XCTAssertEqual(holder(), "Terminal")
        XCTAssertEqual(holder(session: ["kCGSSessionSecureInputPID": 77, "kCGSSessionUserName": "someone"],
                              apps: [4321: ("com.apple.Terminal", "Terminal"), 77: ("com.apple.Safari", "Safari")]),
                       "Safari")
    }

    /// While Secure Input is off nobody holds it, whatever the session
    /// still says: the entry can outlive the password field it was for.
    func testNothingIsReportedWhileSecureInputIsOff() {
        XCTAssertNil(holder(isOn: false))
        XCTAssertNil(holder(isOn: false, session: nil))
    }

    /// Secure Input can be on with no app to name: the session doesn't say
    /// who, or it names a process that is no app, has quit, or has no
    /// name. The menu still says that something is in the way.
    func testAHolderThatCannotBeNamedIsAnotherApp() {
        XCTAssertEqual(holder(session: nil), "Another app")
        XCTAssertEqual(holder(session: [:]), "Another app")
        XCTAssertEqual(holder(session: ["kCGSSessionSecureInputPID": "4321"]), "Another app", "not a number")
        XCTAssertEqual(holder(apps: [:]), "Another app", "no app with that process ID")
        XCTAssertEqual(holder(apps: [4321: ("com.example.tool", nil)]), "Another app", "an app without a name")
        XCTAssertEqual(holder(apps: [4321: (nil, "Helper")]), "Helper", "a name is enough")
    }

    /// A process ID no process can have is nobody: not a crash, and not the
    /// app whose process ID the low half of the number happens to be.
    func testAProcessIDThatCannotBeOneIsAnotherApp() {
        for id in [Int.max, Int.min, Int(Int32.max) + 1, Int(UInt32.max) + 1 + 4321] {
            let cutShort = pid_t(truncatingIfNeeded: id)
            XCTAssertEqual(holder(session: ["kCGSSessionSecureInputPID": id],
                                  apps: [cutShort: ("com.example.other", "Some Other App")]),
                           "Another app", "\(id)")
        }
        XCTAssertEqual(holder(session: ["kCGSSessionSecureInputPID": -1], apps: [:]), "Another app")
    }

    /// The lock screen always holds Secure Input. The screen-lock mute
    /// covers that, so it isn't reported as an app in the way.
    func testTheLockScreenIsNotAnAppInTheWay() {
        XCTAssertNil(holder(apps: [4321: ("com.apple.loginwindow", "loginwindow")]))
    }

    /// Looking again at Calendars access changes something only when the
    /// answer differs from what was known: allowed after a no, or taken
    /// away after a yes.
    func testCalendarAccessChangesOnlyWhenTheAnswerDiffers() {
        XCTAssertEqual(CalendarMonitor.accessChange(from: .denied, allowed: true), .allowed)
        XCTAssertEqual(CalendarMonitor.accessChange(from: .denied, allowed: false), .unchanged)
        XCTAssertEqual(CalendarMonitor.accessChange(from: .granted, allowed: false), .withdrawn)
        XCTAssertEqual(CalendarMonitor.accessChange(from: .granted, allowed: true), .unchanged)
    }

    /// Before the first answer has come, nothing changes and macOS isn't
    /// even asked: the request made at the start reports that answer
    /// itself, and acting on it here as well would read the calendars twice.
    func testNothingChangesBeforeTheFirstAnswer() {
        var asked = false
        func allowed(_ answer: Bool) -> Bool {
            asked = true
            return answer
        }
        XCTAssertEqual(CalendarMonitor.accessChange(from: .unknown, allowed: allowed(true)), .unchanged)
        XCTAssertEqual(CalendarMonitor.accessChange(from: .unknown, allowed: allowed(false)), .unchanged)
        XCTAssertFalse(asked)
        XCTAssertEqual(CalendarMonitor.accessChange(from: .denied, allowed: allowed(true)), .allowed)
        XCTAssertTrue(asked, "once it has been decided, macOS is asked")
    }
}
