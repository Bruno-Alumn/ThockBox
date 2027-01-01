import XCTest

/// The tests run on Macs that people are working on. None may listen to
/// the keyboard, press a key, take a shortcut, come to the front or write
/// in an app's settings there: each asks for a stand-in instead (TestInput,
/// TestHotKeys, TestStore). This goes through their source, as nothing else
/// would say so: on a Mac nobody is using, such a test passes.
final class TestsLeaveTheMacAloneTests: XCTestCase {
    /// What reaches the Mac itself, and what it does there.
    private static let reaches: [String: String] = [
        "SystemInput(": "hears every key and click",
        "SystemHotKeys(": "takes a shortcut from every app",
        "startUp()": "starts the whole app: keys, shortcuts, prompts",
        "tapCreate(": "hears every key",
        "addGlobalMonitorForEvents": "hears every key or click",
        "RegisterEventHotKey": "takes a shortcut from every app",
        ".post(tap": "presses a key",
        ".postToPid": "presses a key",
        "CGWarpMouseCursorPosition": "moves the pointer",
        "AXUIElement": "works another app's windows",
        "activate(ignoringOtherApps": "comes to the front",
        ".activate()": "brings an app to the front",
        "setActivationPolicy": "shows in the Dock",
        "makeKeyAndOrderFront": "opens a window on screen",
        "orderFront": "opens a window on screen",
        "UserDefaults.standard": "one store for every test run on the Mac",
        "UserDefaults(suiteName: \"": "leaves a file in ~/Library/Preferences",
        "DistributedNotificationCenter.default()": "every app hears it",
        "EventKitCalendars(": "asks for the calendars",
        "requestIfNeeded": "asks for Accessibility access",
        "Permissions.reset()": "takes ThockBox's Accessibility access away",
    ]
    /// These run only on GitHub's Macs.
    private static let onGitHubOnly = "LiveInputTests.swift"

    func testNoTestReachesTheMacItself() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 80, "the tests were found")
        for file in files where ![URL(fileURLWithPath: #filePath).lastPathComponent, Self.onGitHubOnly]
            .contains(file.lastPathComponent) {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (number, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for (call, what) in Self.reaches where line.contains(call) {
                    XCTFail("\(file.lastPathComponent):\(number + 1): \(call) \(what)")
                }
            }
        }
    }

    /// The ones that do are there, and skip themselves anywhere else.
    func testTheLiveTestsRunOnlyOnGitHub() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(Self.onGitHubOnly)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "XCTestCase {").count - 1, 1, "one class, with one setUp")
        XCTAssertTrue(text.contains("try XCTSkipUnless(ProcessInfo.processInfo.environment[\"GITHUB_ACTIONS\"] == \"true\""))
    }
}
