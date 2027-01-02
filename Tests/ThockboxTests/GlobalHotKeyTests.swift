import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Thockbox

/// Gives out shortcuts as macOS does, without taking any from the apps on
/// the Mac that runs the tests. One that's held is refused.
private final class TestHotKeys: HotKeyCentre {
    struct Held: Equatable {
        let keyCode: UInt32, modifiers: UInt32, id: UInt32
    }
    private var given: [(ref: EventHotKeyRef, key: Held)] = []
    private var made = 0
    var held: [Held] { given.map(\.key) }

    func register(keyCode: UInt32, modifiers: UInt32, id: EventHotKeyID) -> EventHotKeyRef? {
        guard !held.contains(where: { $0.keyCode == keyCode && $0.modifiers == modifiers }) else { return nil }
        made += 1
        let ref = EventHotKeyRef(bitPattern: made)!
        given.append((ref, Held(keyCode: keyCode, modifiers: modifiers, id: id.id)))
        return ref
    }

    func unregister(_ hotKey: EventHotKeyRef) {
        XCTAssertTrue(given.contains { $0.ref == hotKey }, "given back twice")
        given.removeAll { $0.ref == hotKey }
    }
}

final class GlobalHotKeyTests: XCTestCase {
    func testModifiersMapToCarbon() {
        XCTAssertEqual(GlobalHotKey.carbonModifiers([.control, .command]), UInt32(controlKey | cmdKey))
        XCTAssertEqual(GlobalHotKey.carbonModifiers([.option, .shift]), UInt32(optionKey | shiftKey))
        XCTAssertEqual(GlobalHotKey.carbonModifiers([]), 0)
    }

    func testRegistersAndReleasesAShortcut() {
        let centre = TestHotKeys()
        let shortcut = Shortcut(keyCode: 111, flags: [.control, .option, .shift, .command], key: "F12")
        var hotKey = GlobalHotKey(shortcut, id: 3, from: centre) {}
        XCTAssertNotNil(hotKey)
        XCTAssertEqual(centre.held, [.init(keyCode: 111, modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), id: 3)])
        XCTAssertNil(GlobalHotKey(shortcut, from: centre) {}, "taken")
        XCTAssertEqual(centre.held.count, 1, "and still held by the first")
        hotKey = nil
        XCTAssertEqual(centre.held, [])
        XCTAssertNotNil(GlobalHotKey(shortcut, from: centre) {}, "free again once released")
    }

    /// A shortcut saved under 1.1.1's looser rule (⌥K) stays with the
    /// listen-only monitor: as a system hotkey it would stop ⌥K typing ˚ in
    /// every app. One that meets the rule becomes a hotkey.
    @MainActor
    func testOnlyShortcutsThatMeetTheRuleBecomeHotKeys() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = Shortcut(keyCode: 40, flags: [.option], key: "K")
        defaults.set(try JSONEncoder().encode(legacy), forKey: "toggleShortcut")
        let state = AppState(defaults: defaults)
        state.startHotKeys(from: TestHotKeys())
        XCTAssertFalse(state.usesSystemHotKey)

        state.toggleShortcut = Shortcut(keyCode: 111, flags: [.control, .option, .shift, .command], key: "F12")
        XCTAssertTrue(state.usesSystemHotKey)
        state.recordingShortcut = "Turn sounds on or off"
        XCTAssertFalse(state.usesSystemHotKey, "released while recording")
        state.recordingShortcut = nil
        XCTAssertTrue(state.usesSystemHotKey)
    }

    /// The on/off shortcut staying with the key monitor (one saved under the
    /// looser rule) doesn't keep the other shortcuts from becoming hotkeys.
    /// They have nothing else to fall back on: with ⌥K for on/off, next set
    /// and the volume shortcuts could be recorded but never did anything.
    @MainActor
    func testALegacyOnOffShortcutLeavesTheOthersWorking() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(Shortcut(keyCode: 40, flags: [.option], key: "K")), forKey: "toggleShortcut")
        let state = AppState(defaults: defaults)
        let centre = TestHotKeys()
        state.startHotKeys(from: centre)
        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        state.nextSetShortcut = Shortcut(keyCode: 109, flags: all, key: "F10")
        state.volumeUpShortcut = Shortcut(keyCode: 101, flags: all, key: "F9")
        XCTAssertFalse(state.usesSystemHotKey, "on/off stays with the key monitor")
        XCTAssertEqual(state.optionalHotKeyCount, 2)
        XCTAssertEqual(centre.held.map(\.keyCode).sorted(), [101, 109])
        state.recordingShortcut = "Next switch set"
        XCTAssertEqual(state.optionalHotKeyCount, 0, "released while recording")
        XCTAssertEqual(centre.held, [])
    }

    /// Each hotkey's handler sees every hotkey press; only the one whose ID
    /// matches acts, so the next-set shortcut doesn't also toggle sounds.
    func testOnlyTheMatchingHotKeyActs() throws {
        var fired: [UInt32] = []
        let centre = TestHotKeys()
        let first = GlobalHotKey(Shortcut(keyCode: 111, flags: [.control, .option, .shift, .command], key: "F12"), id: 1, from: centre) {
            fired.append(1)
        }
        let second = GlobalHotKey(Shortcut(keyCode: 103, flags: [.control, .option, .shift, .command], key: "F11"), id: 2, from: centre) {
            fired.append(2)
        }
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event), noErr)
        // The first one's ID: handlers run newest first, so the second
        // handler sees this press first and must pass it on.
        var id = EventHotKeyID(signature: OSType(0x54686B62), id: 1)
        XCTAssertEqual(SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         MemoryLayout<EventHotKeyID>.size, &id), noErr)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
        XCTAssertEqual(fired, [1])
        _ = (first, second)
    }
}
