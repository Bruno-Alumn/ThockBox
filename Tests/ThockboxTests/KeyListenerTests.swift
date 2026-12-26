import XCTest
@testable import Thockbox

final class KeyListenerTests: XCTestCase {
    func testMouseMonitorsOnlyWhileMouseSoundsAreOn() {
        let listener = KeyListener()
        listener.start()
        defer { listener.stop() }
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "off by default")

        listener.listensToMouse = true
        XCTAssertFalse(listener.mouseMonitors.isEmpty)

        listener.listensToMouse = false
        XCTAssertTrue(listener.mouseMonitors.isEmpty)
    }

    func testSettingBeforeStartIsAppliedOnStart() {
        let listener = KeyListener()
        listener.listensToMouse = true
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "nothing installed before start")
        listener.start()
        XCTAssertFalse(listener.mouseMonitors.isEmpty)
        listener.stop()
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "stop removes them")
    }

    func testKeysPostedByAProcessAreGenerated() {
        let posted = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                             virtualKey: 0, keyDown: true)!
        XCTAssertTrue(KeyListener.isGenerated(posted), "carries this test's process ID")
        posted.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        XCTAssertFalse(KeyListener.isGenerated(posted), "no process: from a keyboard")
        XCTAssertFalse(KeyListener.isGenerated(nil))
    }

    private func keyEvent(_ key: CGKeyCode, down: Bool, flags: CGEventFlags) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                          virtualKey: key, keyDown: down))
        // Every real key event carries the "not coalesced" marker too.
        event.flags = flags.union(.maskNonCoalesced)
        return event
    }

    /// The modifiers an NSEvent made from `event` reports, without the "not
    /// coalesced" marker. AppKit leaves the marker out in a process that
    /// has made no window yet and keeps it in one that has, the app among
    /// them: compared with it, these tests passed or failed by which test
    /// ran before them.
    private func modifiers(ofNSEventFrom event: CGEvent) -> NSEvent.ModifierFlags? {
        NSEvent(cgEvent: event)?.modifierFlags
            .subtracting(NSEvent.ModifierFlags(rawValue: UInt(CGEventFlags.maskNonCoalesced.rawValue)))
    }

    /// The tap reads keys from the CGEvent itself; they come out as an
    /// NSEvent made from it would report them.
    func testTappedKeysReportWhatNSEventWould() throws {
        let listener = KeyListener()
        var heard: [KeyListener.Event] = []
        listener.handler = { heard.append($0) }

        let press = try keyEvent(CGKeyCode(Shortcut.standard.keyCode), down: true, flags: [.maskCommand, .maskControl])
        listener.tapped(press.type, press)
        guard case let .keyDown(code, isRepeat, flags)? = heard.last else { return XCTFail("no key down") }
        XCTAssertEqual(code, Shortcut.standard.keyCode)
        XCTAssertFalse(isRepeat)
        XCTAssertEqual(flags, modifiers(ofNSEventFrom: press))
        XCTAssertTrue(Shortcut.standard.matches(keyCode: code, flags: flags))

        press.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        listener.tapped(press.type, press)
        guard case .keyDown(_, true, _)? = heard.last else { return XCTFail("a held key repeats") }

        let release = try keyEvent(CGKeyCode(Shortcut.standard.keyCode), down: false, flags: [])
        listener.tapped(release.type, release)
        guard case .keyUp(Shortcut.standard.keyCode)? = heard.last else { return XCTFail("no key up") }
        XCTAssertEqual(heard.count, 3)
    }

    /// A modifier's event doesn't say which way it went; the tap reads it
    /// from the flags, as the NSEvent monitors do.
    func testTappedModifiersPressAndRelease() throws {
        let listener = KeyListener()
        var heard: [KeyListener.Event] = []
        listener.handler = { heard.append($0) }
        let leftShift: CGKeyCode = 56, leftShiftBit = CGEventFlags(rawValue: 0x0002)

        let down = try keyEvent(leftShift, down: true, flags: [.maskShift, leftShiftBit])
        XCTAssertEqual(down.type, .flagsChanged)
        listener.tapped(down.type, down)
        guard case let .keyDown(56, false, flags)? = heard.last else { return XCTFail("shift went down") }
        XCTAssertEqual(flags, modifiers(ofNSEventFrom: down))

        let up = try keyEvent(leftShift, down: false, flags: [])
        listener.tapped(up.type, up)
        guard case .keyUp(56)? = heard.last else { return XCTFail("shift came up") }
        XCTAssertEqual(heard.count, 2)
    }

    func testTapDropsGeneratedKeysWhenAsked() throws {
        let listener = KeyListener()
        var heard = 0
        listener.handler = { _ in heard += 1 }
        listener.ignoresGeneratedKeys = true

        let posted = try keyEvent(0, down: true, flags: [])
        listener.tapped(posted.type, posted)
        XCTAssertEqual(heard, 0, "posted by this process, not typed")
        posted.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        listener.tapped(posted.type, posted)
        XCTAssertEqual(heard, 1, "from a keyboard")
    }
}

final class ModifierDirectionTests: XCTestCase {
    private let leftShift: UInt16 = 56, rightShift: UInt16 = 60
    private let leftShiftBit: UInt = 0x0002, rightShiftBit: UInt = 0x0004

    private func flags(_ bits: UInt, _ base: NSEvent.ModifierFlags = []) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: base.rawValue | bits)
    }

    private func press(_ code: UInt16, _ f: NSEvent.ModifierFlags, wasDown: Bool = false) -> Bool {
        KeyListener.isModifierPress(code: code, flags: f, wasDown: wasDown)
    }

    func testShiftPressAndRelease() {
        XCTAssertTrue(press(leftShift, flags(leftShiftBit, .shift)))
        XCTAssertFalse(press(leftShift, [], wasDown: true))
    }

    func testReleasingOneShiftWhileTheOtherIsHeld() {
        // Both down, then right released: .shift is still set, but only the
        // left device bit remains, so right must read as a release.
        XCTAssertTrue(press(rightShift, flags(leftShiftBit | rightShiftBit, .shift), wasDown: false))
        XCTAssertFalse(press(rightShift, flags(leftShiftBit, .shift), wasDown: true))
    }

    func testDirectionComesFromFlagsNotFromRememberedState() {
        // A missed event must not invert the state: the flags win.
        XCTAssertTrue(press(leftShift, flags(leftShiftBit, .shift), wasDown: true))
        XCTAssertFalse(press(leftShift, [], wasDown: false))
    }

    func testFunctionKey() {
        XCTAssertTrue(press(63, .function))
        XCTAssertFalse(press(63, [], wasDown: true))
    }

    func testCapsLockAlwaysPresses() {
        XCTAssertTrue(press(57, .capsLock))
        XCTAssertTrue(press(57, [], wasDown: true))
    }

    func testUnknownModifierToggles() {
        XCTAssertTrue(press(999, [], wasDown: false))
        XCTAssertFalse(press(999, [], wasDown: true))
    }
}

final class PermissionsTests: XCTestCase {
    func testResetClearsOnlyThisAppsAccessibilityEntry() {
        XCTAssertEqual(Permissions.resetArguments(bundleID: "io.github.bruno-alumn.thockbox"),
                       ["reset", "Accessibility", "io.github.bruno-alumn.thockbox"],
                       "without a bundle ID tccutil would reset every app's access")
    }
}
