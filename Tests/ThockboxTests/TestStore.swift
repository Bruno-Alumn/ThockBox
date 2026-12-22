import XCTest

/// Names for the settings stores tests make for themselves.
enum TestStore {
    /// A name for a new store: a path in a folder this run has to itself in
    /// the temporary folder, deleted when the run ends.
    ///
    /// A store named by an identifier ("ThockboxTests.<UUID>") is a file in
    /// ~/Library/Preferences, and removing its contents there leaves an
    /// empty file behind: every run left a few hundred, and a Mac that had
    /// run the tests for some weeks held over twenty thousand.
    static func name() -> String {
        run.folder.appendingPathComponent(UUID().uuidString).path
    }

    private static let run = Run()

    /// The folder, and its removal once every test has run.
    private final class Run: NSObject, XCTestObservation {
        let folder: URL

        override init() {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("ThockboxTests-stores-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            super.init()
            XCTestObservationCenter.shared.addTestObserver(self)
        }

        func testBundleDidFinish(_ testBundle: Bundle) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
