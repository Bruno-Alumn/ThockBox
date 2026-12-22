import XCTest
@testable import Thockbox

final class MediaAppsTests: XCTestCase {
    private func summary(_ playing: Set<String>, ignoring ignored: Set<String> = []) -> String {
        MediaApps.summary(playing: playing, ignored: ignored) { $0 == "com.spotify.client" ? "Spotify" : $0 }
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
