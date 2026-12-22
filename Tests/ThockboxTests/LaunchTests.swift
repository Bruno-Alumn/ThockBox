import AppKit
import XCTest
@testable import Thockbox

final class LaunchTests: XCTestCase {
    private let atLogin = OSType(keyAELaunchedAsLogInItem)

    private func kind(_ arguments: [String] = [], opensApp: Bool = true, launchType: OSType? = nil,
                      opensAtLogin: Bool = false, sinceLogin: TimeInterval? = 3600) -> Launch {
        Launch.kind(arguments: ["Thockbox"] + arguments, opensApp: opensApp, launchType: launchType,
                    opensAtLogin: opensAtLogin, sinceLogin: sinceLogin)
    }

    /// What started this copy decides whether it may put a window on
    /// screen. A plain open is someone's; macOS marks the one it makes for
    /// a login item.
    func testTellsWhoStartedThisCopy() {
        XCTAssertEqual(kind(), .byUser)
        XCTAssertEqual(kind(launchType: atLogin), .atLogin)
        XCTAssertEqual(kind(launchType: atLogin, opensAtLogin: true, sinceLogin: 5), .atLogin)
        XCTAssertEqual(kind(launchType: OSType(keyAELaunchedAsServiceItem)), .other)
        XCTAssertEqual(kind(opensApp: false), .other, "started to answer something other than an open")
        XCTAssertEqual(kind(["--health-check"]), .other)
    }

    /// If macOS ever leaves its mark off a login item's launch, the hidden
    /// icon would mean a Settings window at every login. With Open at login
    /// on, a launch in the two minutes after logging in is the login's.
    func testALaunchRightAfterLoggingInIsTheLogins() {
        XCTAssertEqual(kind(opensAtLogin: true, sinceLogin: 20), .atLogin)
        XCTAssertEqual(kind(opensAtLogin: true, sinceLogin: 119), .atLogin)
        XCTAssertEqual(kind(opensAtLogin: true, sinceLogin: 120), .byUser, "later: someone opened it")
        XCTAssertEqual(kind(opensAtLogin: false, sinceLogin: 20), .byUser, "macOS doesn't open it at login")
        XCTAssertEqual(kind(opensAtLogin: true, sinceLogin: nil), .byUser, "no record of the login")
        XCTAssertEqual(kind(opensAtLogin: true, sinceLogin: -30), .byUser, "the clock was set back since")
    }

    /// ThockBox restarting itself is opened like any other app; only the
    /// arguments Relaunch passes tell it from someone opening it, also
    /// right after logging in.
    func testARestartIsToldByItsArguments() {
        for settingsOpen in [false, true] {
            XCTAssertEqual(kind(Relaunch.arguments(settingsOpen: settingsOpen), opensAtLogin: true, sinceLogin: 20),
                           .relaunch(settingsWereOpen: settingsOpen))
        }
    }

    /// Nothing opened the tests as an app: no event to go by.
    func testTheTestsWereNotOpenedAsAnApp() {
        XCTAssertEqual(Launch.current(opensAtLogin: false), .other)
    }

    /// The mark is written to the log as its four letters.
    func testAMarkReadsAsItsLetters() {
        XCTAssertEqual(Launch.code(atLogin), "lgit")
        XCTAssertEqual(Launch.code(0), "0", "not letters: the number")
    }

    /// The login the two minutes count from: this user's, at the Mac
    /// itself. A Mac with nobody logged in at its screen has none.
    func testTheLoginIsInThePast() {
        if let login = Launch.consoleLogin() {
            XCTAssertLessThan(login, Date())
        }
    }

    /// With the menu bar icon hidden and ThockBox not running, opening it
    /// from Applications used to start it with no icon and no window; only
    /// a second open showed Settings, while the hint in Settings says
    /// opening it gets you back there.
    func testOpeningItByHandShowsSettingsWhenTheIconIsHidden() {
        XCTAssertTrue(Launch.opensSettings(iconShown: false, launch: .byUser))
        XCTAssertFalse(Launch.opensSettings(iconShown: true, launch: .byUser), "it starts in the menu bar")
    }

    /// Nobody opened these: no window at login, and none when ThockBox
    /// restarts after access is allowed or after an update.
    func testLaunchesNobodyMadeStayOutOfSight() {
        for launch in [Launch.atLogin, .relaunch(settingsWereOpen: false), .other] {
            XCTAssertFalse(Launch.opensSettings(iconShown: false, launch: launch), "\(launch)")
            XCTAssertFalse(Launch.opensSettings(iconShown: true, launch: launch), "\(launch)")
        }
    }

    /// Importing settings that hide the icon restarts ThockBox from
    /// Settings. Coming back with no icon and no window, it looked as if
    /// it had quit.
    func testARestartFromSettingsComesBackToSettingsWhenTheIconIsHidden() {
        XCTAssertTrue(Launch.opensSettings(iconShown: false, launch: .relaunch(settingsWereOpen: true)))
        XCTAssertFalse(Launch.opensSettings(iconShown: true, launch: .relaunch(settingsWereOpen: true)))
    }
}
