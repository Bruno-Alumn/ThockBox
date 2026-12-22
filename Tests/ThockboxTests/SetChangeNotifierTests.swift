import UserNotifications
import XCTest
@testable import Thockbox

final class SetChangeNotifierTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Settings says notifications aren't allowed only when they're turned
    /// off for ThockBox. Not asked yet isn't a refusal: saying so while the
    /// prompt is still on screen would send people to System Settings for
    /// something they're about to allow.
    func testOnlyTurnedOffCountsAsRefused() {
        XCTAssertTrue(SetChangeNotifier.isRefused(.denied))
        XCTAssertFalse(SetChangeNotifier.isRefused(.notDetermined))
        XCTAssertFalse(SetChangeNotifier.isRefused(.authorized))
        XCTAssertFalse(SetChangeNotifier.isRefused(.provisional))
    }

    /// While the switch is off nothing is asked, so nothing reads as
    /// refused; turning it off clears the hint.
    func testNothingIsRefusedWhileNotAsking() {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        XCTAssertFalse(state.notificationsRefused)
        state.notifySetChanges = true
        state.notifySetChanges = false
        XCTAssertFalse(state.notificationsRefused)
    }
}
