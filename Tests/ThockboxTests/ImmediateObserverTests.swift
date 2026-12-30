import XCTest
@testable import Thockbox

/// What ThockBox asks of the system to hear its notifications as they're
/// posted. None is posted here: every app on the Mac would hear it.
final class ImmediateObserverTests: XCTestCase {
    private final class Centre: DistributedCentre {
        var asked: [(name: String?, behaviour: DistributedNotificationCenter.SuspensionBehavior, selector: Selector)] = []
        var removed = 0

        func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name?, object: String?,
                         suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior) {
            asked.append((name?.rawValue, suspensionBehavior, selector))
        }

        func removeObserver(_ observer: Any) { removed += 1 }
    }

    /// Asked for by name, to be delivered at once, and no longer once the
    /// observer is gone. Left to the default it's held back until
    /// ThockBox is next the active app.
    func testItAsksToHearAtOnceAndStopsWhenItsGone() throws {
        let centre = Centre()
        var heard = 0
        try autoreleasepool {
            let observer = ImmediateObserver(of: "test.thockbox.word", in: centre) { heard += 1 }
            XCTAssertEqual(centre.asked.count, 1)
            XCTAssertEqual(centre.asked.first?.name, "test.thockbox.word")
            XCTAssertEqual(centre.asked.first?.behaviour, .deliverImmediately)
            XCTAssertEqual(observer.name, "test.thockbox.word")
            // As the centre calls it.
            _ = observer.perform(try XCTUnwrap(centre.asked.first?.selector))
            XCTAssertEqual(heard, 1)
            XCTAssertEqual(centre.removed, 0)
        }
        XCTAssertEqual(centre.removed, 1)
    }

    /// The screen being locked and unlocked is heard this way too.
    func testTheScreenLockIsHeardAtOnce() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        XCTAssertTrue(state.lockObservers.isEmpty, "not before the app starts up")
        state.watchScreenLock()
        XCTAssertEqual(state.lockObservers.map(\.name), ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"])
        XCTAssertFalse(state.screenLocked)
        state.lockObservers[0].heard()
        XCTAssertTrue(state.screenLocked)
        state.lockObservers[1].heard()
        XCTAssertFalse(state.screenLocked)
    }
}
