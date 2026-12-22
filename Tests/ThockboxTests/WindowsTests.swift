import XCTest
@testable import Thockbox

/// Which of ThockBox's windows keep it in the Dock.
final class WindowsTests: XCTestCase {
    private typealias Shown = MainWindow.Shown
    private let statusItem = MainWindow.Shown(visible: true, titled: false)

    /// Closing What's New or the Welcome window with Settings minimized
    /// used to take ThockBox out of the Dock, and Settings with it: there
    /// was nowhere left to bring it back from.
    func testAMinimizedWindowKeepsTheDockIcon() {
        XCTAssertTrue(MainWindow.keepsDockIcon([statusItem, Shown(visible: false, minimized: true)]))
        XCTAssertTrue(MainWindow.keepsDockIcon([statusItem, Shown(visible: true)]))
    }

    /// The menu bar item's own window is always there, and windows that
    /// were closed stay in the app's list: neither keeps the Dock icon.
    func testWithNoWindowLeftItGoesBackToTheMenuBar() {
        XCTAssertFalse(MainWindow.keepsDockIcon([statusItem, Shown(visible: false)]))
        XCTAssertFalse(MainWindow.keepsDockIcon([]))
    }
}
