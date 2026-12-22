import XCTest
@testable import Thockbox

final class OtherCopyTests: XCTestCase {
    private let own = URL(fileURLWithPath: "/Applications/ThockBox.app")
    private let diskImage = URL(fileURLWithPath: "/Volumes/ThockBox 2.1.0/ThockBox.app")

    private func givesWay(to place: URL?, finishedLaunching: Bool = true, arguments: [String] = ["Thockbox"]) -> Bool {
        OtherCopy.givesWay(to: .init(bundle: place, finishedLaunching: finishedLaunching), own: own, arguments: arguments)
    }

    /// The copy in a newly downloaded disk image, opened while the one in
    /// Applications runs, used to start beside it: two menu bar icons and
    /// every key sounding twice.
    func testASecondCopyGivesWayToTheOneRunning() {
        XCTAssertTrue(OtherCopy.givesWay(to: .init(bundle: own, finishedLaunching: true), own: diskImage,
                                         arguments: ["Thockbox"]))
        XCTAssertTrue(givesWay(to: diskImage), "and the other way round")
    }

    /// ThockBox restarts by opening a new copy of itself before the old
    /// one quits. The versions before this check pass nothing to tell the
    /// new copy so: if it gave way, the old one would then quit as planned
    /// and an update would end with nothing running.
    func testARestartIsNotASecondCopy() {
        XCTAssertFalse(givesWay(to: own), "the old copy, at the same place, still running")
        XCTAssertFalse(givesWay(to: URL(fileURLWithPath: "/Applications/../Applications/ThockBox.app/")),
                       "the same place, spelled another way")
        XCTAssertFalse(givesWay(to: diskImage, arguments: ["Thockbox"] + Relaunch.arguments(settingsOpen: false)),
                       "told it's a restart, wherever the old copy says it is")
    }

    /// Two copies opened in the same moment would each give way to the
    /// other, and a copy whose place can't be told can't be opened again:
    /// two running are better than none.
    func testNeverGivesWayToACopyItCannotCountOn() {
        XCTAssertFalse(givesWay(to: diskImage, finishedLaunching: false))
        XCTAssertFalse(givesWay(to: nil))
    }

    /// scripts/launch_check.sh runs a copy that must stay up to be measured.
    func testTheHealthCheckCopyNeverQuitsByItself() {
        XCTAssertFalse(givesWay(to: diskImage, arguments: ["Thockbox", "--health-check"]))
    }

    /// The same app reached by a link, or by other capitals on a volume
    /// that ignores them, is one place.
    func testOnePlaceHoweverItsPathIsSpelled() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ThockboxTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("ThockBox.app")
        let elsewhere = folder.appendingPathComponent("Other/ThockBox.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)

        XCTAssertTrue(OtherCopy.isSamePlace(app, link))
        XCTAssertFalse(OtherCopy.isSamePlace(app, elsewhere))
        let ignoresCapitals = try folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames == false
        if ignoresCapitals {
            XCTAssertTrue(OtherCopy.isSamePlace(app, folder.appendingPathComponent("thockbox.APP")))
        }
    }
}
