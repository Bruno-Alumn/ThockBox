import XCTest
@testable import Thockbox

/// What happens at launch for What's New: the version is recorded, and the
/// notes are chosen from it and the version before. The test runner has no
/// app version, so each test says which version is "running".
final class WhatsNewAfterLaunchTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private let changelog = """
    # Changelog

    ## Unreleased

    - Not yet.

    ## 1.3.0

    - Three.

    ## 1.2.1

    - Two point one.

    ## 1.2.0

    - Two.
    """

    private func launch(_ version: String?, usedBefore: Bool = true, changelog: String? = nil) -> WhatsNew? {
        WhatsNew.afterLaunch(defaults: defaults, usedBefore: usedBefore, version: version,
                             changelog: changelog ?? self.changelog)
    }

    /// The version last launched, as saved. Under this name since 1.2: a
    /// new name would show What's New to everybody once more.
    private var recorded: String? { defaults.string(forKey: "lastLaunchedVersion") }

    /// A new install shows nothing, and records its version, so the next
    /// launch of the same version shows nothing either.
    func testANewInstallShowsNothingAndRecordsItsVersion() {
        XCTAssertNil(launch("1.3.0", usedBefore: false))
        XCTAssertEqual(recorded, "1.3.0")
        XCTAssertNil(launch("1.3.0"), "the second launch")
    }

    /// The first launch after an update shows what's new since the version
    /// before, skipped versions included, once: the launch after it shows
    /// nothing.
    func testTheFirstLaunchAfterAnUpdateShowsTheNotesOnce() {
        XCTAssertNil(launch("1.2.0", usedBefore: false))
        XCTAssertEqual(launch("1.3.0"), WhatsNew(version: "1.3.0", items: ["Three.", "Two point one."]))
        XCTAssertEqual(recorded, "1.3.0")
        XCTAssertNil(launch("1.3.0"), "already seen")
        XCTAssertEqual(recorded, "1.3.0")
    }

    /// Versions before 1.2 didn't record themselves. Updating from one
    /// (ThockBox was used before, no version on record) shows the notes of
    /// the version that is running.
    func testAnUpdateFromAVersionThatDidNotRecordItselfShowsThisVersionsNotes() {
        XCTAssertEqual(launch("1.2.1"), WhatsNew(version: "1.2.1", items: ["Two point one."]))
        XCTAssertEqual(recorded, "1.2.1")
    }

    /// The version is recorded also when there is nothing to show for it,
    /// or the next launch would take itself for the first after an update
    /// again: a version the notes don't cover, an older version put back,
    /// or no notes in the app at all.
    func testTheVersionIsRecordedAlsoWhenThereIsNothingToShow() {
        XCTAssertNil(launch("1.2.0", usedBefore: false))
        XCTAssertNil(launch("1.9.0", changelog: "## 1.2.0\n\n- Two.\n"), "no notes since 1.2.0 in this file")
        XCTAssertEqual(recorded, "1.9.0")
        XCTAssertNil(launch("1.2.1"), "an older version: nothing is new")
        XCTAssertEqual(recorded, "1.2.1")
        XCTAssertNil(WhatsNew.afterLaunch(defaults: defaults, usedBefore: true, version: "1.3.0", changelog: nil),
                     "no changelog in the app")
        XCTAssertEqual(recorded, "1.3.0")
        XCTAssertNil(launch("1.3.0"))
    }

    /// Without a version (run from the build folder, not as an app) nothing
    /// is shown and nothing recorded: what's on record stays for the real app.
    func testWithoutAVersionNothingIsShownOrRecorded() {
        XCTAssertNil(launch(nil))
        XCTAssertNil(recorded)
        XCTAssertNil(launch("1.2.0", usedBefore: false))
        XCTAssertNil(launch(nil))
        XCTAssertEqual(recorded, "1.2.0")
    }
}
