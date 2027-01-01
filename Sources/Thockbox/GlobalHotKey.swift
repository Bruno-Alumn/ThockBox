import AppKit
import Carbon.HIToolbox

/// Who gives out shortcuts: macOS (`SystemHotKeys`), or a test's own. A
/// real one is kept from every other app on the Mac for as long as it's
/// held, so there's none unless it's asked for by name.
protocol HotKeyCentre: AnyObject {
    /// Nil if the combination is refused.
    func register(keyCode: UInt32, modifiers: UInt32, id: EventHotKeyID) -> EventHotKeyRef?
    func unregister(_ hotKey: EventHotKeyRef)
}

/// This Mac's shortcuts.
final class SystemHotKeys: HotKeyCentre {
    func register(keyCode: UInt32, modifiers: UInt32, id: EventHotKeyID) -> EventHotKeyRef? {
        var hotKey: EventHotKeyRef?
        let result = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        return result == noErr ? hotKey : nil
    }

    func unregister(_ hotKey: EventHotKeyRef) {
        UnregisterEventHotKey(hotKey)
    }
}

/// The on/off shortcut as a system hotkey (RegisterEventHotKey), the
/// standard way for a Mac app to own a key combination everywhere: macOS
/// hands it to ThockBox alone, so the app in front never sees ⌃⌘K, and it
/// works without Accessibility access.
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private let centre: HotKeyCentre

    private let id: UInt32

    /// nil if macOS refuses the combination (another app already owns it).
    /// Each hotkey needs its own `id`: every handler sees every hotkey
    /// press, and passes on the ones that aren't its own.
    init?(_ shortcut: Shortcut, id: UInt32 = 1, from centre: HotKeyCentre, action: @escaping () -> Void) {
        self.action = action
        self.centre = centre
        self.id = id
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            var pressed = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard read == noErr, pressed.id == hotKey.id else { return OSStatus(eventNotHandledErr) }
            hotKey.action()
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x54686B62), id: id) // "Thkb"
        guard installed == noErr,
              let ref = centre.register(keyCode: UInt32(shortcut.keyCode),
                                        modifiers: Self.carbonModifiers(shortcut.flags), id: id) else {
            return nil // deinit removes the handler
        }
        self.ref = ref
    }

    deinit {
        if let ref { centre.unregister(ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.shift) { mods |= shiftKey }
        return UInt32(mods)
    }
}
