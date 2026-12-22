import XCTest
@testable import Thockbox

final class MutedAppsListTests: XCTestCase {
    /// The app's name, not its file name, whatever Finder shows.
    func testAppNameComesFromTheBundle() throws {
        // An app with one name in every language: Safari's is translated
        // (Arabic, for one), and the name comes back in the Mac's language.
        let player = URL(fileURLWithPath: "/System/Applications/QuickTime Player.app")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: player.path))
        XCTAssertEqual(MutedAppsList.appName(player), "QuickTime Player")
        let missing = URL(fileURLWithPath: "/nonexistent/Some Tool.app")
        XCTAssertEqual(MutedAppsList.appName(missing), "Some Tool")
    }

    /// A list's rows are made again on every settings change. An app is
    /// looked up once for all of them, then again once it may have changed.
    func testAnAppIsLookedUpOnceThenAgainAfterAWhile() {
        let lookup = AppLookup()
        let missing = "com.example.not-installed"
        XCTAssertEqual(lookup.app(missing, at: 100).name, missing, "not installed: its bundle ID")
        _ = lookup.app(missing, at: 101)
        _ = lookup.app(missing, at: 100 + AppLookup.keptFor - 1)
        XCTAssertEqual(lookup.lookups, 1)
        _ = lookup.app(missing, at: 100 + AppLookup.keptFor)
        XCTAssertEqual(lookup.lookups, 2, "looked up again after a while")
        _ = lookup.app("com.example.another", at: 100 + AppLookup.keptFor)
        XCTAssertEqual(lookup.lookups, 3, "each app by itself")
    }

    func testAnInstalledAppIsFoundByItsBundleID() throws {
        // QuickTime Player, as above: the same name in every language.
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/System/Applications/QuickTime Player.app"))
        XCTAssertEqual(AppLookup().app("com.apple.QuickTimePlayerX").name, "QuickTime Player")
    }
}
