import XCTest
@testable import Thockbox

final class MediaAppsTests: XCTestCase {
    private func summary(_ playing: Set<String>, ignoring ignored: Set<String> = [],
                         locale: Locale = Locale(identifier: "en_US")) -> String {
        MediaApps.summary(playing: playing, ignored: ignored, locale: locale) { $0 == "com.spotify.client" ? "Spotify" : $0 }
    }

    /// The count is in the region's digits, as the numbers beside it are.
    /// It was in Western ones wherever the Mac was set up.
    func testTheCountIsInTheRegionsDigits() {
        let two: Set<String> = ["com.spotify.client", "us.zoom.xos"]
        XCTAssertEqual(summary(two, locale: Locale(identifier: "en@numbers=arab")), "٢ apps")
        XCTAssertEqual(summary(two, locale: Locale(identifier: "hi_IN@numbers=deva")), "२ apps")
        XCTAssertEqual(summary(two, locale: Locale(identifier: "ar_SA")), 2.formatted(.number.locale(Locale(identifier: "ar_SA"))) + " apps")
        XCTAssertEqual(summary(two, locale: Locale(identifier: "de_DE")), "2 apps")
        let many = Set((0..<1_234).map { "app.\($0)" })
        XCTAssertEqual(summary(many), "1,234 apps")
        XCTAssertEqual(summary(many, locale: Locale(identifier: "de_DE")), "1.234 apps")
    }

    func testLabelNamesWhatCounts() {
        XCTAssertEqual(summary([]), "None")
        XCTAssertEqual(summary(["com.spotify.client"]), "Spotify")
        XCTAssertEqual(summary(["com.spotify.client", "us.zoom.xos"]), "2 apps")
        XCTAssertEqual(summary(["com.spotify.client", "us.zoom.xos"], ignoring: ["us.zoom.xos"]), "Spotify")
        XCTAssertEqual(summary(["us.zoom.xos"], ignoring: ["us.zoom.xos"]), "None")
    }

    func testNamesComeFromTheApp() {
        // QuickTime Player is on every Mac and has that name in every
        // language. Music is "Musik" on a Mac set to German, "Música" in Spanish.
        XCTAssertEqual(MediaApps.name("com.apple.QuickTimePlayerX"), "QuickTime Player")
        XCTAssertEqual(MediaApps.name("process:afplay"), "afplay")
        XCTAssertEqual(MediaApps.name("process:"), "Other audio")
        XCTAssertEqual(MediaApps.name("com.example.not-installed"), "com.example.not-installed")
    }

    /// The Settings row is made again with every setting that changes: it
    /// asks for an app's name once and keeps it.
    func testTheSettingsRowLooksAnAppUpOnce() {
        let lookup = AppLookup()
        for id in ["com.apple.QuickTimePlayerX", "com.example.not-installed", "process:afplay", "process:"] {
            for _ in 0..<3 { XCTAssertEqual(MediaApps.name(id, in: lookup), MediaApps.name(id)) }
        }
        XCTAssertEqual(lookup.lookups, 2, "a process has no app to look up")
    }

    /// The app lists are in order of the names they show, not of when an
    /// app was added.
    func testAppListsAreInOrderOfTheirNames() {
        XCTAssertEqual(AppLookup().byName(["org.example.b", "com.apple.QuickTimePlayerX", "org.example.A"]),
                       ["org.example.A", "org.example.b", "com.apple.QuickTimePlayerX"])
        XCTAssertEqual(AppLookup().byName([]), [])
    }

    /// The menu is made again whenever any setting changes, and an app's
    /// name comes from Launch Services: each app is named once, not again
    /// at every comparison while sorting and once more for its row.
    func testListedAppsAreNamedOnceAndSortedByName() {
        var named: [String] = []
        let names = ["com.spotify.client": "Spotify", "com.apple.Music": "Music", "us.zoom.xos": "zoom.us",
                     "process:afplay": "afplay"]
        let listed = MediaApps.listed(Set(names.keys).union(["process:"])) { id in
            named.append(id)
            return names[id] ?? id
        }
        XCTAssertEqual(listed.map(\.name), ["afplay", "Music", "Spotify", "zoom.us"])
        XCTAssertEqual(listed.map(\.id), ["process:afplay", "com.apple.Music", "com.spotify.client", "us.zoom.xos"])
        XCTAssertEqual(named.sorted(), names.keys.sorted(), "once each, and not the nameless entry")
    }

    func testProcessesWithoutABundleAreNamed() {
        XCTAssertEqual(AudioActivityMonitor.processKey(getpid()), "process:" + ProcessInfo.processInfo.processName.prefix(15))
    }
}
