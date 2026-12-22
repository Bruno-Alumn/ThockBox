import XCTest
@testable import Thockbox

final class WhatsNewTests: XCTestCase {
    private let changelog = """
    # Changelog

    ## Unreleased

    - Something not shipped yet.

    ## 1.2.0

    - **Mute while playing a game** (Settings › Muting): any app filed under
      Games.
    - AppleScript: `mute while gaming`.

    ## 1.1.2

    - Older.
    """

    func testReadsTheVersionsSectionAndJoinsWrappedBullets() {
        let notes = WhatsNew.parse(changelog: changelog, version: "1.2.0")
        XCTAssertEqual(notes, WhatsNew(version: "1.2.0", items: [
            "**Mute while playing a game** (Settings › Muting): any app filed under Games.",
            "AppleScript: `mute while gaming`.",
        ]))
    }

    func testWithoutAVersionItsTheNewestReleaseNotUnreleased() {
        XCTAssertEqual(WhatsNew.parse(changelog: changelog)?.version, "1.2.0")
    }

    func testAVersionWithoutNotesHasNone() {
        XCTAssertNil(WhatsNew.parse(changelog: changelog, version: "9.9"))
    }

    func testOnlyShownAfterAnUpdate() {
        XCTAssertTrue(WhatsNew.isUpdate(lastVersion: "1.1.2", current: "1.2.0", usedBefore: true))
        XCTAssertFalse(WhatsNew.isUpdate(lastVersion: "1.2.0", current: "1.2.0", usedBefore: true))
        XCTAssertFalse(WhatsNew.isUpdate(lastVersion: nil, current: "1.2.0", usedBefore: false), "a new install")
        XCTAssertTrue(WhatsNew.isUpdate(lastVersion: nil, current: "1.2.0", usedBefore: true),
                      "an update from a version that didn't record itself")
    }

    /// The real CHANGELOG parses, so the window has something to show.
    func testTheRealChangelogHasNotes() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md")
        let notes = try XCTUnwrap(WhatsNew.parse(changelog: String(contentsOf: url, encoding: .utf8)))
        XCTAssertFalse(notes.items.isEmpty)
    }

    /// A title over a group of bullets, or a paragraph after the list, isn't
    /// more of the bullet above it. A bullet's own second paragraph,
    /// indented under it, still is.
    func testGroupTitlesAndParagraphsStayOutOfTheBullets() {
        let grouped = """
        ## 1.1.0

        The first downloadable release.

        **Sound**
        - Every switch set plays at the same loudness, so switching sets doesn't
          change the volume.
        - Each output device remembers its own volume.

        **Muting**
        - Mute during calls.

          It comes back when the call ends.

        Thanks to everyone who tried it,
        and to those who wrote in.
        """
        XCTAssertEqual(WhatsNew.parse(changelog: grouped, version: "1.1.0")?.items, [
            "Every switch set plays at the same loudness, so switching sets doesn't change the volume.",
            "Each output device remembers its own volume.",
            "Mute during calls. It comes back when the call ends.",
        ])
    }

    /// A changelog saved with Windows line endings reads the same: its line
    /// breaks aren't taken for the empty line that ends a bullet.
    func testWindowsLineEndings() {
        let windows = "## 1.2.0\r\n\r\n- A bullet that wraps\r\nwithout an indent,\r\n  then with one.\r\n- Another.\r\n"
        XCTAssertEqual(WhatsNew.parse(changelog: windows, version: "1.2.0")?.items, [
            "A bullet that wraps without an indent, then with one.",
            "Another.",
        ])
    }

    /// Every released section of the real CHANGELOG gives one note per
    /// bullet and nothing else: 1.1.0 groups its bullets under bold titles,
    /// which used to end up on the last bullet of the group before.
    func testTheRealChangelogGivesOneNotePerBullet() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        var bullets: [String: Int] = [:]
        var section: String?
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("## ") {
                section = String(line.dropFirst(3))
            } else if let section, line.hasPrefix("- ") {
                bullets[section, default: 0] += 1
            }
        }
        XCTAssertGreaterThan(bullets.count, 20, "the sections were found")
        for (version, count) in bullets {
            let items = try XCTUnwrap(WhatsNew.parse(changelog: text, version: version)?.items, version)
            XCTAssertEqual(items.count, count, version)
            for item in items {
                XCTAssertFalse(item.hasSuffix("**"), "\(version): \(item)")
            }
        }
    }

    private let threeReleases = """
    ## Unreleased

    - Not yet.

    ## 1.2.2

    - Head tracking.

    ## 1.2.1

    - Playing now.

    ## 1.2.0

    - Lots.
    """

    /// Skipping 1.2.1 still shows what it brought, newest first.
    func testAnUpdateShowsEverySkippedVersion() {
        let notes = WhatsNew.since(changelog: threeReleases, after: "1.2.0", upTo: "1.2.2")
        XCTAssertEqual(notes, WhatsNew(version: "1.2.2", items: ["Head tracking.", "Playing now."]))
        XCTAssertEqual(WhatsNew.since(changelog: threeReleases, after: "1.2.1", upTo: "1.2.2")?.items,
                       ["Head tracking."])
        XCTAssertEqual(WhatsNew.since(changelog: threeReleases, after: nil, upTo: "1.2.2")?.items,
                       ["Head tracking."], "unknown last version: just this one")
        XCTAssertEqual(WhatsNew.since(changelog: threeReleases, after: "1.3.0-beta1", upTo: "1.2.2")?.items,
                       ["Head tracking."], "a non-numeric last version: just this one")
    }

    func testVersionOrder() {
        XCTAssertTrue(WhatsNew.isNewer("1.10.0", than: "1.9.2"))
        XCTAssertTrue(WhatsNew.isNewer("1.2.1", than: "1.2"))
        XCTAssertFalse(WhatsNew.isNewer("1.2.0", than: "1.2"))
        XCTAssertFalse(WhatsNew.isNewer("Unreleased", than: "1.0"))
    }

    func testFixesAreToldApartFromNewThings() {
        XCTAssertTrue(WhatsNew.isFix("Fixed: quiet hours follow time zone changes."))
        XCTAssertTrue(WhatsNew.isFix("**Fixed on macOS 27:** the volume slider works again."))
        XCTAssertFalse(WhatsNew.isFix("**Today by hour** in Settings › Activity."))
        XCTAssertFalse(WhatsNew.isFix("The menu's Until Tomorrow Morning is now Until 8 AM."))
    }
}
