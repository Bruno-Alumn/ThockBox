import AppKit

/// Where KeyListener hears keys and clicks: from macOS (`SystemInput`), or
/// from a test's own. A real tap or monitor hears whoever is typing on the
/// Mac that runs the tests, so there's none unless it's asked for by name.
protocol InputSource: AnyObject {
    /// A tap on the keys of every app that only listens. Nil if macOS
    /// doesn't let ThockBox have one.
    func makeKeyTap(_ keys: CGEventMask, _ callback: @escaping CGEventTapCallBack,
                    _ info: UnsafeMutableRawPointer) -> CFMachPort?
    func enableKeyTap(_ tap: CFMachPort, _ on: Bool)
    /// Hears what goes to other apps.
    func addGlobalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> Void) -> Any?
    /// Hears what goes to ThockBox's own windows, and can keep it.
    func addLocalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> NSEvent?) -> Any?
    func removeMonitor(_ monitor: Any)
}

/// The keys and clicks of the person using this Mac.
final class SystemInput: InputSource {
    func makeKeyTap(_ keys: CGEventMask, _ callback: @escaping CGEventTapCallBack,
                    _ info: UnsafeMutableRawPointer) -> CFMachPort? {
        // Listen-only, so it can't delay or change what's typed.
        CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                          eventsOfInterest: keys, callback: callback, userInfo: info)
    }

    func enableKeyTap(_ tap: CFMachPort, _ on: Bool) {
        CGEvent.tapEnable(tap: tap, enable: on)
    }

    func addGlobalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> Void) -> Any? {
        NSEvent.addGlobalMonitorForEvents(matching: events, handler: handler)
    }

    func addLocalMonitor(_ events: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: events, handler: handler)
    }

    func removeMonitor(_ monitor: Any) {
        NSEvent.removeMonitor(monitor)
    }
}

/// Global keyboard/mouse observer (requires the Accessibility permission,
/// same as Klack). Keys come from a listen-only event tap: an NSEvent global
/// monitor never sees keys the system takes for itself, so Tab in ⌘Tab and
/// Esc in the app switcher made no sound. If the tap can't be made, NSEvent
/// monitors stand in. Mouse events use NSEvent monitors, with local ones for
/// our own UI.
final class KeyListener {
    enum Event {
        case keyDown(keycode: UInt16, isRepeat: Bool, flags: NSEvent.ModifierFlags)
        case keyUp(keycode: UInt16)
        case mouseDown
        case mouseUp
        /// Vertical scrolling: pixels from a trackpad (`precise`), lines
        /// from a wheel. Momentum after a swipe isn't reported.
        case scroll(delta: Double, precise: Bool)
        case optionStatusItemClick
    }

    var handler: ((Event) -> Void)?

    /// Drop key presses another app posted (a text expander, a password
    /// manager, remote control) instead of a keyboard.
    var ignoresGeneratedKeys = false

    /// Nil while it isn't running.
    private var source: InputSource?
    private var monitors: [Any] = []
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private(set) var mouseMonitors: [Any] = []
    private var isRunning: Bool { source != nil }
    private var downModifiers = Set<UInt16>()
    private var suppressNextStatusItemMouseUp = false

    /// The global (system-wide) mouse monitor is only installed while mouse
    /// click sounds are on, so clicks in other apps don't wake us for nothing.
    var listensToMouse = false {
        didSet {
            if isRunning, listensToMouse != oldValue { updateMouseMonitors() }
        }
    }

    /// Same for scrolling, which sends far more events than clicks.
    var listensToScroll = false {
        didSet {
            if isRunning, listensToScroll != oldValue { updateMouseMonitors() }
        }
    }

    /// Device-dependent NX_DEVICE* modifier flag masks, keyed by keycode.
    private static let deviceMasks: [UInt16: UInt] = [
        59: 0x0001, 62: 0x2000, // control L/R
        56: 0x0002, 60: 0x0004, // shift L/R
        55: 0x0008, 54: 0x0010, // command L/R
        58: 0x0020, 61: 0x0040, // option L/R
    ]

    func start(hearing source: InputSource) {
        stop()
        self.source = source
        // The tap hears our own windows' keys too, so it replaces both the
        // global and the local key monitor.
        if !startKeyTap(source) {
            monitors = addMonitors(for: [.keyDown, .keyUp, .flagsChanged], source)
        }
        // Always installed: it only sees clicks and scrolling on our own UI,
        // and it catches option-click on the menu bar icon (toggle sounds).
        if let monitor = source.addLocalMonitor(Self.mouseMask.union(.scrollWheel), { [weak self] event in
            if event.type == .leftMouseUp, self?.suppressNextStatusItemMouseUp == true {
                self?.suppressNextStatusItemMouseUp = false
                return nil
            }
            if event.type == .leftMouseDown,
               event.modifierFlags.contains(.option),
               event.window?.level == .statusBar {
                self?.suppressNextStatusItemMouseUp = true
                self?.handler?(.optionStatusItemClick)
                return nil
            }
            if event.type == .leftMouseDown {
                self?.suppressNextStatusItemMouseUp = false
            }
            self?.process(event)
            return event
        }) {
            monitors.append(monitor)
        }
        updateMouseMonitors()
        klog.notice("keys from \(self.usesKeyTap ? "an event tap" : "NSEvent monitors", privacy: .public)")
    }

    func stop() {
        for m in monitors + mouseMonitors { source?.removeMonitor(m) }
        stopKeyTap()
        monitors.removeAll()
        mouseMonitors.removeAll()
        source = nil
        downModifiers.removeAll()
        suppressNextStatusItemMouseUp = false
    }

    /// Whether keys come from the event tap (false: from NSEvent monitors).
    var usesKeyTap: Bool { keyTap != nil }

    private func startKeyTap(_ source: InputSource) -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                Unmanaged<KeyListener>.fromOpaque(info).takeUnretainedValue().tapped(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = source.makeKeyTap(mask, callback, Unmanaged.passUnretained(self).toOpaque()),
              let loopSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        keyTap = tap
        keyTapSource = loopSource
        return true
    }

    private func stopKeyTap() {
        if let keyTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), keyTapSource, .commonModes) }
        if let keyTap {
            source?.enableKeyTap(keyTap, false)
            CFMachPortInvalidate(keyTap)
        }
        keyTap = nil
        keyTapSource = nil
    }

    /// Internal (not private) so tests can feed it events.
    func tapped(_ type: CGEventType, _ event: CGEvent) {
        // The system switches a tap off if it's ever slow, or while the user
        // types a password: switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let keyTap { source?.enableKeyTap(keyTap, true) }
            return
        }
        if ignoresGeneratedKeys, Self.isGenerated(event) { return }
        // Read from the event itself: wrapping each key in an NSEvent first
        // took ~0.9 µs, against ~0.01 for these fields.
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        switch type {
        case .keyDown:
            handler?(.keyDown(keycode: code, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                              flags: Self.modifierFlags(event)))
        case .keyUp:
            handler?(.keyUp(keycode: code))
        case .flagsChanged:
            modifierChanged(code, flags: Self.modifierFlags(event))
        default:
            break
        }
    }

    /// The event's modifiers as NSEvent reports them: all of its flags but
    /// the "not coalesced" marker, which every key event carries.
    static func modifierFlags(_ event: CGEvent) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(event.flags.subtracting(.maskNonCoalesced).rawValue))
    }

    private static let mouseMask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp,
                                                           .rightMouseDown, .rightMouseUp,
                                                           .otherMouseDown, .otherMouseUp]

    private func updateMouseMonitors() {
        for m in mouseMonitors { source?.removeMonitor(m) }
        mouseMonitors.removeAll()
        var mask: NSEvent.EventTypeMask = []
        if listensToMouse { mask.formUnion(Self.mouseMask) }
        if listensToScroll { mask.insert(.scrollWheel) }
        guard !mask.isEmpty else { return }
        if let m = source?.addGlobalMonitor(mask, { [weak self] event in self?.process(event) }) {
            mouseMonitors.append(m)
        }
    }

    /// A global monitor (other apps frontmost) plus a local one (our own UI).
    private func addMonitors(for mask: NSEvent.EventTypeMask, _ source: InputSource) -> [Any] {
        [source.addGlobalMonitor(mask) { [weak self] event in self?.process(event) },
         source.addLocalMonitor(mask) { [weak self] event in
             self?.process(event)
             return event
         }].compactMap { $0 }
    }

    /// NSEvent gives no press/release direction for modifiers; read it from
    /// the event's flag bits (device-dependent masks distinguish left/right
    /// keys) so state can't invert if an event is missed.
    static func isModifierPress(code: UInt16, flags: NSEvent.ModifierFlags, wasDown: Bool) -> Bool {
        if code == 57 {
            // Caps Lock latches: one event per press/release cycle, so a
            // toggle would alternate press/release samples. Always press.
            return true
        }
        if code == 63 {
            return flags.contains(.function)
        }
        if let mask = deviceMasks[code] {
            return flags.rawValue & mask != 0
        }
        return !wasDown
    }

    /// Posted by a process rather than coming from a keyboard: the system
    /// stamps the poster's process ID on those and leaves 0 on hardware input
    /// (keyboard remappers such as Karabiner go through a virtual keyboard,
    /// so they still count as typing).
    static func isGenerated(_ event: CGEvent?) -> Bool {
        guard let event else { return false }
        return event.getIntegerValueField(.eventSourceUnixProcessID) != 0
    }

    /// A modifier key went down or came up; which of the two is in `flags`.
    private func modifierChanged(_ code: UInt16, flags: NSEvent.ModifierFlags) {
        if Self.isModifierPress(code: code, flags: flags, wasDown: downModifiers.contains(code)) {
            downModifiers.insert(code)
            handler?(.keyDown(keycode: code, isRepeat: false, flags: flags))
        } else {
            downModifiers.remove(code)
            handler?(.keyUp(keycode: code))
        }
    }

    /// Events from the NSEvent monitors: the mouse, and keys when there's no tap.
    private func process(_ event: NSEvent) {
        let type = event.type
        if ignoresGeneratedKeys, type == .keyDown || type == .keyUp || type == .flagsChanged,
           Self.isGenerated(event.cgEvent) {
            return
        }
        switch type {
        case .keyDown:
            handler?(.keyDown(keycode: event.keyCode, isRepeat: event.isARepeat,
                              flags: event.modifierFlags))
        case .keyUp:
            handler?(.keyUp(keycode: event.keyCode))
        case .flagsChanged:
            modifierChanged(event.keyCode, flags: event.modifierFlags)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            handler?(.mouseDown)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            handler?(.mouseUp)
        case .scrollWheel where event.momentumPhase.isEmpty:
            handler?(.scroll(delta: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas))
        default:
            break
        }
    }
}

enum Permissions {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestIfNeeded() -> Bool {
        // `make test` launches a copy for a health check; no prompt for it.
        if CommandLine.arguments.contains("--health-check") { return isTrusted }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// tccutil's arguments to forget this app's Accessibility entry.
    static func resetArguments(bundleID: String) -> [String] {
        ["reset", "Accessibility", bundleID]
    }

    /// For when the switch in System Settings is on but macOS still doesn't
    /// trust this build (often after an update signed differently): forget
    /// the stale entry and ask again. AppState relaunches once it's allowed.
    static func reset() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        do {
            try Updater.run("/usr/bin/tccutil", resetArguments(bundleID: id))
        } catch {
            klog.error("accessibility reset failed: \(error.localizedDescription, privacy: .public)")
        }
        requestIfNeeded()
    }

    static func openSystemSettings() {
        SystemSettingsPage.accessibility.open()
    }
}
