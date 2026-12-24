import XCTest
@testable import Thockbox

final class RelaunchTests: XCTestCase {
    /// A restart is opened through Launch Services like any other launch.
    /// The new copy can only know it wasn't someone opening ThockBox, and
    /// whether Settings was up, from what the old copy puts on its command
    /// line.
    func testTellsTheNewCopyItIsARestart() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, own: []), ["--relaunch"])
        XCTAssertEqual(Relaunch.arguments(settingsOpen: true, own: []), ["--relaunch", "--settings-open"])
    }

    /// A version that installed itself says so, so the new copy opens no
    /// What's New window on a Mac nobody is sitting at.
    func testTellsTheNewCopyItInstalledItself() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, afterUnattendedUpdate: true, own: []),
                       ["--relaunch", "--updated-unattended"])
        XCTAssertEqual(Launch.kind(arguments: ["ThockBox", "--relaunch", "--updated-unattended"], opensApp: true,
                                   launchType: nil, opensAtLogin: false, sinceLogin: nil),
                       .relaunch(settingsWereOpen: false))
    }

    /// The copy `make test` launches for its health check stays one when it
    /// restarts itself. Without the mark the new copy would ask for
    /// Accessibility access and take the real app's shortcut.
    func testAHealthCheckCopyStaysOneAcrossARestart() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, own: ["ThockBox", "--health-check"]),
                       ["--relaunch", "--health-check"])
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, afterUnattendedUpdate: true,
                                          own: ["ThockBox", "--health-check"]),
                       ["--relaunch", "--updated-unattended", "--health-check"])
    }
}
