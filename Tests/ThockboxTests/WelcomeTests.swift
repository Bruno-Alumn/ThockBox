import XCTest
@testable import Thockbox

final class WelcomeTests: XCTestCase {
    func testOnlyNewInstallsSeeTheWelcome() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(WelcomeWindow.isNeeded(defaults: defaults), "new install")
        defaults.set(true, forKey: "hasShownSettingsWindow")
        XCTAssertFalse(WelcomeWindow.isNeeded(defaults: defaults), "someone who already used ThockBox")
        defaults.set(false, forKey: "hasShownSettingsWindow")
        defaults.set(true, forKey: "hasFinishedWelcome")
        XCTAssertFalse(WelcomeWindow.isNeeded(defaults: defaults), "finished")
    }

    /// After an update that lost the Accessibility grant, startup asked
    /// for access and then opened Settings over macOS's prompt. Now the
    /// window that opens does the asking once it's up, as on a new install.
    func testStartupLeavesAskingForAccessToTheWindowThatOpens() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(MainWindow.launchWindowAsksForAccess(defaults: defaults), "new install: the welcome window")
        defaults.set(true, forKey: "hasShownSettingsWindow")
        XCTAssertFalse(MainWindow.launchWindowAsksForAccess(defaults: defaults), "no window: startup asks")
        defaults.set(true, forKey: "showSettingsAfterUpdate")
        XCTAssertTrue(MainWindow.launchWindowAsksForAccess(defaults: defaults), "Settings, after the update")
    }
}
