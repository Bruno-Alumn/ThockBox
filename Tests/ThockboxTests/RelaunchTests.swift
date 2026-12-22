import XCTest
@testable import Thockbox

final class RelaunchTests: XCTestCase {
    /// A restart is opened through Launch Services like any other launch.
    /// The new copy can only know it wasn't someone opening ThockBox, and
    /// whether Settings was up, from what the old copy puts on its command
    /// line.
    func testTellsTheNewCopyItIsARestart() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false), ["--relaunch"])
        XCTAssertEqual(Relaunch.arguments(settingsOpen: true), ["--relaunch", "--settings-open"])
    }
}
