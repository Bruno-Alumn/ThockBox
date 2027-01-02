import AppKit
import XCTest
@testable import Thockbox

/// Stands in for macOS: the tests hear nothing of what's typed or clicked
/// on the Mac that runs them, and the events they use are their own.
private final class TestInput: InputSource {
    /// Whether ThockBox may have a tap, as with Accessibility access.
    var allowsTap = true
    /// Each time a tap was switched on or off.
    private(set) var tapSwitched: [Bool] = []
    private(set) var tap: CFMachPort?
    private(set) var tappedKeys: CGEventMask = 0
    private(set) var global: [Int: NSEvent.EventTypeMask] = [:]
    private(set) var local: [Int: NSEvent.EventTypeMask] = [:]
    private(set) var localHandlers: [Int: (NSEvent) -> NSEvent?] = [:]
    private(set) var globalHandlers: [Int: (NSEvent) -> Void] = [:]
    private var made = 0

    func makeKeyTap(_ keys: CGEventMask, _ callback: @escaping CGEventTapCallBack,
                    _ info: UnsafeMutableRawPointer) -> CFMachPort? {
        guard allowsTap else { return nil }
        tappedKeys = keys
        // A port that nothing sends to.
        tap = CFMachPortCreate(nil, nil, nil, nil)
        return tap
    }

    func enableKeyTap(_ tap: CFMachPort, _ on: Bool) {
        XCTAssertTrue(tap === self.tap)
        tapSwitched.append(on)
    }

    func addGlobalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> Void) -> Any? {
        made += 1
        global[made] = events
        globalHandlers[made] = handler
        return made
    }

    func addLocalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        made += 1
        local[made] = events
        localHandlers[made] = handler
        return made
    }

    func removeMonitor(_ monitor: Any) {
        guard let monitor = monitor as? Int else { return XCTFail("not one of these: \(monitor)") }
        localHandlers.removeValue(forKey: monitor)
        globalHandlers.removeValue(forKey: monitor)
        let known = global.removeValue(forKey: monitor) != nil || local.removeValue(forKey: monitor) != nil
        XCTAssertTrue(known, "removed twice")
    }
}

final class KeyListenerTests: XCTestCase {
    private static let keys: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]

    /// With a tap nothing else listens to the keys of other apps, and with
    /// mouse sounds off nothing to their clicks.
    func testKeysComeFromTheTap() {
        let input = TestInput(), listener = KeyListener()
        defer { listener.stop() }
        listener.start(hearing: input)
        XCTAssertTrue(listener.usesKeyTap)
        XCTAssertEqual(input.tappedKeys, [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(0) { $0 | 1 << $1.rawValue })
        XCTAssertEqual(input.global, [:])
        XCTAssertEqual(input.local.count, 1, "clicks on ThockBox's own windows")
        XCTAssertTrue(input.local.values.allSatisfy { $0.intersection(Self.keys).isEmpty }, "its keys are in the tap")
    }

    /// Without Accessibility access there's no tap: monitors stand in.
    func testWithoutATapMonitorsStandIn() {
        let input = TestInput(), listener = KeyListener()
        input.allowsTap = false
        listener.start(hearing: input)
        XCTAssertFalse(listener.usesKeyTap)
        XCTAssertEqual(Array(input.global.values), [Self.keys])
        XCTAssertEqual(input.local.values.filter { $0 == Self.keys }.count, 1, "ThockBox's own windows")
        listener.stop()
        XCTAssertEqual(input.global, [:])
        XCTAssertEqual(input.local, [:])
    }

    /// What the monitors then hear: the same as the tap would.
    func testMonitorsHearWhatATapDoes() throws {
        let input = TestInput(), listener = KeyListener()
        defer { listener.stop() }
        input.allowsTap = false
        var heard: [String] = []
        listener.handler = { event in
            switch event {
            case .keyDown(let code, let isRepeat, _): heard.append("\(code) \(isRepeat ? "again" : "down")")
            case .keyUp(let code): heard.append("\(code) up")
            case .mouseDown: heard.append("click")
            case .mouseUp: heard.append("let go")
            default: heard.append("other")
            }
        }
        listener.start(hearing: input)
        let keys = try XCTUnwrap(input.globalHandlers.first { input.global[$0.key] == Self.keys }?.value)

        func key(_ type: NSEvent.EventType, _ code: UInt16, flags: NSEvent.ModifierFlags = [], again: Bool = false) throws {
            keys(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                                isARepeat: again, keyCode: code)))
        }
        try key(.keyDown, 0)
        try key(.keyDown, 0, again: true)
        try key(.keyUp, 0)
        XCTAssertEqual(heard, ["0 down", "0 again", "0 up"])

        // Left and right Shift, by the bit each has. Caps Lock only latches.
        heard = []
        let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | 0x0002)
        let both = NSEvent.ModifierFlags(rawValue: left.rawValue | 0x0004)
        try key(.flagsChanged, 56, flags: left)
        try key(.flagsChanged, 60, flags: both)
        try key(.flagsChanged, 60, flags: left)
        try key(.flagsChanged, 56)
        try key(.flagsChanged, 57, flags: .capsLock)
        try key(.flagsChanged, 57)
        XCTAssertEqual(heard, ["56 down", "60 down", "60 up", "56 up", "57 down", "57 down"])

        // Every mouse button, once mouse sounds are on.
        heard = []
        listener.listensToMouse = true
        let mouse = try XCTUnwrap(input.globalHandlers.first { input.global[$0.key] != Self.keys }?.value)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                     .otherMouseDown, .otherMouseUp] {
            mouse(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        XCTAssertEqual(heard, ["click", "let go", "click", "let go", "click", "let go"])
    }

    /// macOS switches a tap off when ThockBox is slow to answer, or for a
    /// password, and says so in the tap. Left off, no key would be heard
    /// until ThockBox was opened again.
    func testATapSwitchedOffIsSwitchedOnAgain() throws {
        let input = TestInput(), listener = KeyListener()
        var heard = 0
        listener.handler = { _ in heard += 1 }
        listener.start(hearing: input)
        let event = try XCTUnwrap(CGEvent(source: nil))
        listener.tapped(.tapDisabledByTimeout, event)
        XCTAssertEqual(input.tapSwitched, [true])
        listener.tapped(.tapDisabledByUserInput, event)
        XCTAssertEqual(input.tapSwitched, [true, true])
        XCTAssertEqual(heard, 0, "it isn't a key")
        listener.stop()
        listener.tapped(.tapDisabledByTimeout, event)
        XCTAssertEqual(input.tapSwitched, [true, true, false], "stopped: it stays off")
    }

    func testStoppingGivesEverythingBack() throws {
        let input = TestInput(), listener = KeyListener()
        defer { listener.stop() }
        listener.listensToMouse = true
        listener.start(hearing: input)
        let tap = try XCTUnwrap(input.tap)
        XCTAssertTrue(CFMachPortIsValid(tap))
        listener.stop()
        XCTAssertFalse(listener.usesKeyTap)
        XCTAssertFalse(CFMachPortIsValid(tap))
        XCTAssertEqual(input.tapSwitched, [false])
        XCTAssertEqual(input.global, [:])
        XCTAssertEqual(input.local, [:])

        // Mouse sounds turned on meanwhile wait for the next start.
        listener.listensToMouse = false
        listener.listensToMouse = true
        XCTAssertEqual(input.global, [:])
        listener.start(hearing: input)
        listener.start(hearing: input)
        XCTAssertEqual(input.global.count, 1, "started twice, each monitor is there once")
        XCTAssertEqual(input.local.count, 1)
    }

    func testScrollingIsHeardOnlyForItsSounds() {
        let input = TestInput(), listener = KeyListener()
        defer { listener.stop() }
        listener.start(hearing: input)
        listener.listensToScroll = true
        XCTAssertEqual(Array(input.global.values), [.scrollWheel])
        listener.listensToMouse = true
        XCTAssertEqual(input.global.count, 1, "one for both")
        XCTAssertTrue(input.global.values.allSatisfy { $0.contains([.scrollWheel, .leftMouseDown, .otherMouseUp]) })
        listener.listensToScroll = false
        XCTAssertTrue(input.global.values.allSatisfy { !$0.contains(.scrollWheel) && $0.contains(.leftMouseDown) })
    }

    func testMouseMonitorsOnlyWhileMouseSoundsAreOn() {
        let listener = KeyListener()
        listener.start(hearing: TestInput())
        defer { listener.stop() }
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "off by default")

        listener.listensToMouse = true
        XCTAssertFalse(listener.mouseMonitors.isEmpty)

        listener.listensToMouse = false
        XCTAssertTrue(listener.mouseMonitors.isEmpty)
    }

    /// A missed Option-click mouse-up on the status item must not swallow a
    /// subsequent regular click's mouse-up inside Settings.
    @MainActor
    func testMissedStatusItemMouseUpDoesNotSwallowNextClick() throws {
        let input = TestInput(), listener = KeyListener()
        defer { listener.stop() }
        var optionClicks = 0
        listener.handler = { event in
            if case .optionStatusItemClick = event { optionClicks += 1 }
        }
        listener.start(hearing: input)
        let handler = try XCTUnwrap(input.localHandlers.values.first)

        let statusWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        statusWindow.level = .statusBar
        let optionDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: statusWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertNil(handler(optionDown), "option-click on status item is handled")
        XCTAssertEqual(optionClicks, 1)
        func up() throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: .option, timestamp: 0.1,
                windowNumber: statusWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        }
        XCTAssertNil(handler(try up()), "its own mouse-up doesn't open the menu")
        XCTAssertNotNil(handler(try up()), "only that one")
        XCTAssertNil(handler(optionDown))

        // Mouse-up is lost; next interaction is a normal click in a regular window.
        let normalDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
        let normalUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 1.1,
            windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        XCTAssertNotNil(handler(normalDown), "normal down passes through")
        XCTAssertNotNil(handler(normalUp), "normal up passes through after reset")
    }

    func testSettingBeforeStartIsAppliedOnStart() {
        let listener = KeyListener()
        listener.listensToMouse = true
        XCTAssertTrue(listener.mouseMonitors.isEmpty, "nothing installed before start")
        listener.start(hearing: TestInput())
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
