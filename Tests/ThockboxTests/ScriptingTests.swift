import AppKit
import XCTest
@testable import Thockbox

/// Every property in the AppleScript dictionary is one the app delegate
/// claims and actually answers; a key missing from either side fails
/// silently for scripts.
@MainActor
final class ScriptingTests: XCTestCase {
    private static let dictionary = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Thockbox.sdef")

    /// The scripting properties act on `AppState.shared`. Every test here
    /// gives it a store of its own first, not the test runner's defaults,
    /// whichever of them happens to run first.
    override func setUp() async throws {
        SharedAppState.isolate()
    }

    func testDictionaryKeysAreHandledByTheDelegate() throws {
        let xml = try XMLDocument(contentsOf: Self.dictionary)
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

    /// `set off until to missing value` is how a script ends a timed off.
    /// macOS only passes it on when the dictionary says the property can be
    /// missing value. Declared as a date alone, the script stopped with
    /// "Can't make missing value into type date" and the app was never asked.
    func testOffUntilIsDeclaredAsADateOrMissingValue() throws {
        let xml = try XMLDocument(contentsOf: Self.dictionary)
        let types = try xml.nodes(forXPath: "//property[cocoa/@key='offUntil']/type/@type").compactMap(\.stringValue)
        XCTAssertEqual(types.sorted(), ["date", "missing value"])
    }

    /// Whatever `off until` is handed, the app stays up. Missing value (nil,
    /// or NSNull) and a time that has passed turn sounds on; something that
    /// isn't a date changes nothing. A setter that takes only a date crashes
    /// on the rest.
    func testOffUntilTakesWhateverItIsHanded() {
        let state = AppState.shared
        let wasEnabled = state.enabled
        defer { state.enabled = wasEnabled }
        let delegate = AppDelegate()
        let until = Date().addingTimeInterval(1800)

        delegate.setValue(until, forKey: "offUntil")
        delegate.setValue(NSNull(), forKey: "offUntil")
        XCTAssertTrue(state.enabled, "NSNull is missing value too")
        XCTAssertNil(state.offUntil)

        delegate.setValue(until, forKey: "offUntil")
        delegate.setValue("tomorrow", forKey: "offUntil")
        delegate.setValue(42, forKey: "offUntil")
        XCTAssertFalse(state.enabled, "not a date: nothing changes")
        XCTAssertEqual(state.offUntil?.timeIntervalSince1970 ?? 0, until.timeIntervalSince1970, accuracy: 1)

        delegate.setValue(Date().addingTimeInterval(-60), forKey: "offUntil")
        XCTAssertTrue(state.enabled, "a time that has passed")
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

    /// Scripts can send any real number, "not a number" included (JavaScript
    /// for Automation passes NaN on). The volume stays a number from 0 to 1:
    /// one that isn't crashes Settings › Sound when it opens.
    func testVolumeFromAScriptStaysANumberInRange() {
        let state = AppState.shared
        let was = state.volume
        defer { state.saveVolume(was) }
        let delegate = AppDelegate()
        delegate.setValue(0.3, forKey: "soundVolume")
        XCTAssertEqual(state.volume, 0.3, accuracy: 0.001)
        delegate.setValue(Double.nan, forKey: "soundVolume")
        XCTAssertEqual(state.volume, 0.3, accuracy: 0.001, "not a number: nothing changes")
        delegate.setValue(Double.infinity, forKey: "soundVolume")
        XCTAssertEqual(state.volume, 1)
        delegate.setValue(-1e300, forKey: "soundVolume")
        XCTAssertEqual(state.volume, 0)
        delegate.setValue(1e300, forKey: "soundVolume")
        XCTAssertEqual(state.volume, 1)
    }

    /// `set sound pack to "cream"` means the set with that ID even when a
    /// set of your own is named "cream" and comes first in the list; the
    /// name only counts when no ID matches. A name no set has finds nothing,
    /// so the script can be told.
    func testASetIsFoundByItsIDBeforeAName() {
        func pack(_ id: String, _ name: String) -> SoundPack {
            SoundPack(manifest: SoundPackManifest(id: id, name: name, attribution: nil, license: nil,
                                                  keys: [:], gainDb: nil),
                      url: URL(fileURLWithPath: "/nowhere/\(id)"))
        }
        let packs = [pack("user-cream", "cream"), pack("cream", "Cream"), pack("holy-panda", "Holy Panda")]
        XCTAssertEqual(AppDelegate.switchSet(called: "cream", in: packs)?.id, "cream")
        XCTAssertEqual(AppDelegate.switchSet(called: "user-cream", in: packs)?.id, "user-cream")
        XCTAssertEqual(AppDelegate.switchSet(called: "holy panda", in: packs)?.id, "holy-panda", "a name, in any capitals")
        XCTAssertNil(AppDelegate.switchSet(called: "Holy Pnada", in: packs))
        XCTAssertNil(AppDelegate.switchSet(called: "", in: packs))
    }

    /// A name no set has leaves the set alone (and reports an error to the
    /// script, which only a running script can show).
    func testAnUnknownSetNameChangesNothing() {
        let state = AppState.shared
        let was = state.selectedPackID
        let delegate = AppDelegate()
        delegate.setValue("no such switch set", forKey: "soundPack")
        XCTAssertEqual(state.selectedPackID, was)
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
