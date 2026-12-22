import XCTest
@testable import Thockbox

/// `AppState.shared`, for the tests that can only reach the app's state
/// through it (the Shortcuts actions and the AppleScript properties).
///
/// Left alone it keeps its settings in the standard defaults, which under
/// XCTest are the test runner's own: one store for every test run of every
/// project on the Mac. A test then started from whatever an earlier run, or
/// one going on in another checkout, had left there (a set already chosen,
/// sounds already off), and wrote ThockBox's settings in among theirs.
enum SharedAppState {
    /// Gives `shared` a settings store of its own, new for this run and
    /// deleted when the run ends. Call it before touching `AppState.shared`.
    static func isolate(file: StaticString = #filePath, line: UInt = #line) {
        let store = run.store
        // A new AppState stamps today's date in its store. If it isn't
        // there, something used `shared` before this was first called, and
        // it's still on the runner's defaults.
        _ = AppState.shared
        XCTAssertNotNil(store.object(forKey: "statsTodayStamp"),
                        "AppState.shared was used before it was given its own store", file: file, line: line)
    }

    private static let run = Run()

    /// The store, and its removal once every test has run: `shared` lasts
    /// as long as the process does, so no one test's tearDown can do it.
    private final class Run: NSObject, XCTestObservation {
        let store: UserDefaults
        private let folder: URL

        override init() {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("ThockboxTests-shared-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A store named by a path is kept in that file, so deleting the
            // folder leaves nothing behind. One named by an identifier goes
            // in ~/Library/Preferences, where removing it leaves an empty file.
            store = UserDefaults(suiteName: folder.appendingPathComponent("settings").path)!
            super.init()
            AppState.sharedDefaults = store
            XCTestObservationCenter.shared.addTestObserver(self)
        }

        func testBundleDidFinish(_ testBundle: Bundle) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
