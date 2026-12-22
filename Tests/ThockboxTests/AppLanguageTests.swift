import XCTest

/// What the app says about its language, in Resources/Info.plist.
final class AppLanguageTests: XCTestCase {
    private let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Info.plist")

    /// ThockBox says its text is in English. An app that names no language
    /// has its dates and numbers written in the Mac's language, inside the
    /// English around them: on a Mac set to German the best day read
    /// "6.850 on Montag, 26. Okt." and an hour of the chart "08 Uhr", and on
    /// one set to Arabic the count beside the menu bar icon read "١٫٢ ألف".
    /// Named, the words are English and the region still decides the rest:
    /// "6.850 on Monday, 26. Oct", "08", "1.2K".
    func testTheAppSaysItsTextIsInEnglish() throws {
        let info = try XCTUnwrap(NSDictionary(contentsOf: infoPlist) as? [String: Any])
        XCTAssertEqual(info["CFBundleDevelopmentRegion"] as? String, "en")
    }
}
