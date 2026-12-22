import AppKit
import XCTest
@testable import Thockbox

/// Every property in the AppleScript dictionary is one the app delegate
/// claims and actually answers; a key missing from either side fails
/// silently for scripts.
@MainActor
final class ScriptingTests: XCTestCase {
    func testDictionaryKeysAreHandledByTheDelegate() throws {
        let sdef = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Thockbox.sdef")
        let xml = try XMLDocument(contentsOf: sdef)
        let keys = try xml.nodes(forXPath: "//class-extension/property/cocoa/@key").compactMap(\.stringValue)
        XCTAssertGreaterThanOrEqual(keys.count, 11)
        let delegate = AppDelegate()
        for key in keys {
            XCTAssertTrue(delegate.application(NSApplication.shared, delegateHandlesKey: key), "\(key) not claimed")
            XCTAssertTrue(delegate.responds(to: NSSelectorFromString(key)), "\(key) not implemented")
        }
    }

    /// AppleScript can start a timed off by setting `off until`, and end it.
    func testSettingOffUntilTurnsSoundsOffAndOn() {
        let state = AppState.shared
        let wasEnabled = state.enabled
        defer { state.enabled = wasEnabled }
        let delegate = AppDelegate()
        let until = Date().addingTimeInterval(1800)
        delegate.setValue(until, forKey: "offUntil")
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.offUntil?.timeIntervalSince1970 ?? 0, until.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual((delegate.value(forKey: "offUntil") as? Date)?.timeIntervalSince1970 ?? 0,
                       until.timeIntervalSince1970, accuracy: 1)
        delegate.setValue(nil, forKey: "offUntil")
        XCTAssertTrue(state.enabled)
        XCTAssertNil(state.offUntil)
    }

    /// `set sounds enabled to false` during a timed off keeps sounds off:
    /// the timer used to turn them back on, after a script had said off.
    func testTurningSoundsOffFromAScriptEndsATimedOff() {
        let state = AppState.shared
        let wasEnabled = state.enabled
        defer { state.enabled = wasEnabled }
        let delegate = AppDelegate()
        state.turnOff(for: 1800)
        delegate.setValue(false, forKey: "soundsEnabled")
        XCTAssertFalse(state.enabled)
        XCTAssertNil(state.offUntil, "nothing left to turn them back on")
        delegate.setValue(true, forKey: "soundsEnabled")
        XCTAssertTrue(state.enabled)
    }

    func testExtraSoundsCanBeScripted() {
        let state = AppState.shared
        let was = state.returnDing
        defer { state.returnDing = was }
        let delegate = AppDelegate()
        delegate.setValue(!was, forKey: "returnDing")
        XCTAssertEqual(state.returnDing, !was)
        XCTAssertEqual(delegate.value(forKey: "returnDing") as? Bool, !was)
    }

    /// Scripts can set any number; it lands on a choice Settings can show.
    func testIdleTimeoutRoundsToAnOfferedChoice() {
        XCTAssertEqual(AppState.nearestIdleTimeout(0), 0)
        XCTAssertEqual(AppState.nearestIdleTimeout(4), 5)
        XCTAssertEqual(AppState.nearestIdleTimeout(20), 15)
        XCTAssertEqual(AppState.nearestIdleTimeout(500), 60)
        XCTAssertEqual(AppState.nearestIdleTimeout(-3), 0)
        XCTAssertEqual(AppState.nearestIdleTimeout(.min), 0, "no number a script sends may crash")
        XCTAssertEqual(AppState.nearestIdleTimeout(.max), 60)
    }
}
