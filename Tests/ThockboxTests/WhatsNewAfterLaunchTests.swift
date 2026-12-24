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

    // MARK: - Updates that installed themselves

    private func unseen(_ version: String?, at now: Date = Date()) -> WhatsNew? {
        WhatsNew.unseen(defaults: defaults, now: now, version: version, changelog: changelog)
    }

    private func unattendedLaunch(_ version: String, at now: Date = Date()) -> WhatsNew? {
        WhatsNew.afterLaunch(defaults: defaults, usedBefore: true, unattended: true, now: now,
                             version: version, changelog: changelog)
    }

    /// A version that installed itself opens no window: nobody is there to
    /// read it, and it would sit over whatever is on screen. Its notes are
    /// kept for the menu until someone opens them.
    func testAVersionThatInstalledItselfKeepsItsNotesForTheMenu() {
        XCTAssertNil(launch("1.2.0", usedBefore: false))
        XCTAssertNil(unseen("1.2.0"), "nothing kept on a new install")
        XCTAssertNil(unattendedLaunch("1.2.1"), "no window")
        XCTAssertEqual(recorded, "1.2.1")
        XCTAssertEqual(unseen("1.2.1"), WhatsNew(version: "1.2.1", items: ["Two point one."]))
        XCTAssertNil(launch("1.2.1"), "a later launch of the same version opens none either")
        XCTAssertEqual(unseen("1.2.1")?.items, ["Two point one."], "and the menu still has them")

        WhatsNew.markSeen(defaults: defaults)
        XCTAssertNil(unseen("1.2.1"), "opened")
    }

    /// Two updates in a row with the first one's notes never opened: the
    /// menu offers both, and so does the window when the second update is
    /// installed by hand.
    func testNotesNobodyOpenedComeWithTheNextUpdates() {
        XCTAssertNil(launch("1.2.0", usedBefore: false))
        XCTAssertNil(unattendedLaunch("1.2.1"))
        XCTAssertNil(unattendedLaunch("1.3.0"))
        XCTAssertEqual(unseen("1.3.0"), WhatsNew(version: "1.3.0", items: ["Three.", "Two point one."]))

        defaults.set("1.2.1", forKey: "lastLaunchedVersion")   // as if 1.3.0 were only now installed, by hand
        XCTAssertEqual(launch("1.3.0"), WhatsNew(version: "1.3.0", items: ["Three.", "Two point one."]))
        XCTAssertNil(unseen("1.3.0"), "the window showed them")
    }

    /// The menu's line goes away by itself after two weeks.
    func testKeptNotesAreDroppedAfterTwoWeeks() {
        let updated = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertNil(launch("1.2.1", usedBefore: false))
        XCTAssertNil(unattendedLaunch("1.3.0", at: updated))
        XCTAssertNotNil(unseen("1.3.0", at: updated.addingTimeInterval(13 * 86_400)))
        XCTAssertNil(unseen("1.3.0", at: updated.addingTimeInterval(14 * 86_400)))
        XCTAssertNil(unseen("1.3.0", at: updated), "forgotten, not just hidden")
    }

    /// A version with no notes keeps nothing, and neither does a restart
    /// that says it installed itself but runs the same version as before.
    func testNothingIsKeptWhenThereIsNothingNew() {
        XCTAssertNil(launch("1.3.0", usedBefore: false))
        XCTAssertNil(unattendedLaunch("1.3.0"), "the same version")
        XCTAssertNil(unseen("1.3.0"))
        XCTAssertNil(unattendedLaunch("1.9.0"), "a version the notes don't cover")
        XCTAssertNil(unseen("1.9.0"))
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
