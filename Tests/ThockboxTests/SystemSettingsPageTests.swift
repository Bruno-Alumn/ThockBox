import XCTest
@testable import Thockbox

final class SystemSettingsPageTests: XCTestCase {
    /// Each button goes to its own page, by the name System Settings has
    /// for it. Nothing is opened here.
    func testEachPageHasItsAddress() {
        let addresses = SystemSettingsPage.allCases.map { $0.url(bundleID: "com.example.app").absoluteString }
        let privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_"
        XCTAssertEqual(addresses, [privacy + "Accessibility", privacy + "Motion", privacy + "Calendars",
                                   privacy + "LocationServices",
                                   "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.app"])
        XCTAssertEqual(SystemSettingsPage.notifications.url(bundleID: nil).absoluteString,
                       "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
                       "a build without an ID gets the list of apps")
    }

    func testEachButtonSaysWhereItGoes() {
        XCTAssertEqual(Set(SystemSettingsPage.allCases.map(\.buttonTitle)).count, SystemSettingsPage.allCases.count)
    }
}
