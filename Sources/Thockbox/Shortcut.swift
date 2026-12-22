import AppKit

/// The key combination that turns sounds on and off.
struct Shortcut: Codable, Equatable {
    let keyCode: UInt16
    /// NSEvent.ModifierFlags raw value, limited to ⌃ ⌥ ⇧ ⌘.
    let modifiers: UInt
    /// The key as shown, e.g. "K" or "Space".
    let key: String

    static let standard = Shortcut(keyCode: 40, flags: [.control, .command], key: "K")
    private static let relevant: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    /// The same keys are the same shortcut, whatever they're called. The
    /// name comes from the keyboard layout in use when it was recorded, and
    /// the standard one is always "K": on Dvorak that key is T and on a
    /// Russian layout Л, so recording it for something else passed as a
    /// different shortcut, and two were left on the same keys.
    static func == (a: Shortcut, b: Shortcut) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = flags.intersection(Self.relevant).rawValue
        self.key = key
    }

    /// A recorded key press, or nil if it would get in the way.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.relevant)
        guard Self.isAllowed(flags) else { return nil }
        self.init(keyCode: event.keyCode, flags: flags, key: Self.name(for: event))
    }

    /// The shortcut is watched system-wide and still reaches the app in
    /// front, so it needs ⌃, or ⌘ with ⌥. Plain or ⇧ keys fire while
    /// typing, ⌥ alone types characters (⌥E, ⌥G), and ⌘ or ⌘⇧ alone are
    /// app commands (⌘C, ⌘Q, ⌘⇧S) that would toggle sounds as well.
    static func isAllowed(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.control) || flags.isSuperset(of: [.command, .option])
    }

    static let requirement = "Use ⌃, or ⌘ with ⌥, so it doesn't clash with typing or app commands."

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// Exact match: ⌃⌘K doesn't fire for ⌃⇧⌘K.
    func matches(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        keyCode == self.keyCode && flags.intersection(Self.relevant) == self.flags
    }

    /// "⌃⌘K", modifiers in the order macOS menus use.
    var display: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        // The event's own character for these has no glyph (F13 is U+F710),
        // so a shortcut on one showed as ⌃ and an empty box.
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static func name(for event: NSEvent) -> String {
        if let special = specialKeys[event.keyCode] { return special }
        let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
        return characters.isEmpty ? "Key \(event.keyCode)" : characters
    }
}
