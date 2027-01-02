import AppKit
import Carbon.HIToolbox

/// The key combination that turns sounds on and off.
struct Shortcut: Codable, Equatable {
    let keyCode: UInt16
    /// NSEvent.ModifierFlags raw value, limited to ⌃ ⌥ ⇧ ⌘.
    let modifiers: UInt
    /// The key as shown, e.g. "K" or "Space".
    let key: String

    /// ⌃⌘K, the last key named as the keyboard layout in use names it when
    /// ThockBox starts. It was "K" on every layout, though that key is T on
    /// Dvorak and E on Colemak: the menu and Settings named keys that did
    /// nothing there.
    static let standard = standard(keyName: layoutKeyName)

    /// Internal so tests can pass a keyboard layout.
    static func standard(keyName: KeyName) -> Shortcut {
        let flags: NSEvent.ModifierFlags = [.control, .command]
        return Shortcut(keyCode: 40, flags: flags, key: shown(keyName(40, flags)) ?? "K")
    }

    private static let relevant: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    /// The same keys are the same shortcut, whatever they're called. The
    /// name comes from the keyboard layout in use when it was recorded or,
    /// for the standard one, when ThockBox started: that key is T on Dvorak
    /// and Л on a Russian layout, so recording it for something else passed
    /// as a different shortcut, and two were left on the same keys.
    static func == (a: Shortcut, b: Shortcut) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = flags.intersection(Self.relevant).rawValue
        self.key = key
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        let modifiers = try container.decode(UInt.self, forKey: .modifiers)
        let key = try container.decode(String.self, forKey: .key)
        self.init(keyCode: keyCode, flags: NSEvent.ModifierFlags(rawValue: modifiers), key: key)
    }

    /// A recorded key press, or nil if it would get in the way.
    /// `keyName` is a parameter so tests can pass a keyboard layout.
    init?(event: NSEvent, keyName: KeyName = Shortcut.layoutKeyName) {
        let flags = event.modifierFlags.intersection(Self.relevant)
        guard Self.isAllowed(flags) else { return nil }
        self.init(keyCode: event.keyCode, flags: flags, key: Self.name(for: event, flags: flags, keyName: keyName))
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

    /// The same keys, under the name the keyboard layout in use gives the
    /// last of them. A shortcut kept the name it was recorded under: with
    /// another layout chosen since, or in settings brought from a Mac on
    /// another, Settings and the menu showed a key that did nothing (⌃⌘Y
    /// from a Dvorak layout is ⌃⌘T on a U.S. one). A key with one name
    /// everywhere has that one, whatever it was saved under: F13 saved
    /// before it had a name stayed ⌃ and an empty box. One the layout
    /// can't name keeps the name it has, if there's anything of it to
    /// see: one saved as a control code, or as nothing, stayed ⌃ and an
    /// empty box, and is the key's number like one recorded now.
    func named(by keyName: KeyName = Shortcut.layoutKeyName) -> Shortcut {
        guard let name = Self.specialKeys[keyCode] ?? Self.name(keyCode, typing: keyName(keyCode, flags)) else {
            // Nothing of it, and not only some: a letter and the joiner
            // after it is a name there is to see.
            let blank = key.unicodeScalars.allSatisfy {
                Self.unseen.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0)
            }
            return blank ? Shortcut(keyCode: keyCode, flags: flags, key: "Key \(keyCode)") : self
        }
        return Shortcut(keyCode: keyCode, flags: flags, key: name)
    }

    /// What has nothing to see in a key's name: control codes, and the
    /// private codes of keys without a character.
    private static let unseen = CharacterSet.controlCharacters.union(.illegalCharacters)
        .union(CharacterSet(charactersIn: "\u{E000}"..."\u{F8FF}"))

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
        // The same for these three on a full-size keyboard.
        76: "Enter", 71: "Clear", 114: "Help",
    ]

    /// The number pad's keys that type something. They type what keys of
    /// the main block do, and are named apart from those.
    private static let keypadKeys: Set<UInt16> = [65, 67, 69, 75, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 95]

    /// What comes before the character in the name of a number pad's key.
    static let keypad = "Keypad "

    /// The character a key types on a keyboard layout, given the key and
    /// the shortcut's modifiers; nil if the layout can't say.
    typealias KeyName = (UInt16, NSEvent.ModifierFlags) -> String?

    /// What the keyboard layout in use types with a key: with ⌘ held if
    /// the shortcut has ⌘, and without the other modifiers. With ⌘, layouts
    /// in another script type Latin letters (Russian, Greek, Hebrew), and
    /// "Dvorak – QWERTY ⌘" types QWERTY: what menus show for their own
    /// shortcuts. nil off the main thread, where the layout can't be asked.
    static func layoutKeyName(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
        layoutTyped(keyCode, flags.intersection(.command))
    }

    /// What the keyboard layout in use types with a key, with those of ⌘,
    /// ⇧ and Caps Lock that `flags` hold and no others: Caps Lock is off
    /// here unless asked for, whatever it is on the keyboard.
    static func layoutTyped(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
        guard Thread.isMainThread,
              let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return typed(keyCode, flags, on: Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data)
    }

    /// The same of a layout given as its data. Internal so tests can ask
    /// the layouts macOS comes with, without one of them being chosen.
    static func typed(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags, on layout: Data) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let held: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.shift, shiftKey), (.capsLock, alphaLock)]
        let modifiers = held.reduce(UInt32(0)) { flags.contains($1.0) ? $0 | UInt32($1.1 >> 8) : $0 }
        let status = layout.withUnsafeBytes { bytes -> OSStatus in
            guard let keys = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(keys, keyCode, UInt16(kUCKeyActionDisplay), modifiers, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
                                  characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }

    /// A key's character as a shortcut shows it: in capitals, or nil if
    /// there's nothing to see (a space, a control code, the private codes
    /// of keys without a character). A letter with no single capital stays
    /// as it is: the German ß became "SS".
    static func shown(_ characters: String?) -> String? {
        guard let characters, !characters.isEmpty else { return nil }
        let invisible = CharacterSet.whitespacesAndNewlines.union(unseen)
        guard !characters.unicodeScalars.contains(where: invisible.contains) else { return nil }
        // A mark that goes on the letter before it (the vowel signs of a
        // Thai or a Devanagari layout have keys of their own) went on the
        // last modifier's symbol: it's shown on the dotted circle that
        // stands for such a letter. By what it does there, not by its
        // class: Thai's and Lao's "am" join the same way, and are letters.
        // And by its class as well: a few marks stand apart from the
        // letter before them (three of a Myanmar layout's signs),
        // and have nothing to stand on alone either.
        let marks: [Unicode.GeneralCategory] = [.nonspacingMark, .spacingMark, .enclosingMark]
        let isMark = characters.unicodeScalars.first.map { marks.contains($0.properties.generalCategory) } ?? false
        if isMark || ("⌘" + characters).count == characters.count { return "\u{25CC}" + characters }
        // In capitals if the capital is this letter's alone. ς and σ share
        // Σ on a Greek layout, and ı and i share I on a Turkish one: two
        // keys were shown as one.
        let capitals = characters.uppercased()
        return capitals.count == characters.count && capitals.lowercased() == characters.lowercased() ? capitals : characters
    }

    /// A key's name from what it types: as it's shown, and "Keypad 1" for
    /// the number pad's 1. Both ⌃1 and ⌃ with the pad's 1 can be recorded,
    /// and both were shown as ⌃1.
    private static func name(_ keyCode: UInt16, typing characters: String?) -> String? {
        guard let shown = shown(characters) else { return nil }
        return keypadKeys.contains(keyCode) ? keypad + shown : shown
    }

    /// The key's name: what the layout types with it, without ⇧. The event's
    /// own character is the shifted one when ⇧ is held, so ⌃⇧1 was recorded
    /// as ⌃⇧!, and it's a layout's own letter where ⌘ types a Latin one.
    /// It's still the name when the layout can't be asked.
    private static func name(for event: NSEvent, flags: NSEvent.ModifierFlags, keyName: KeyName) -> String {
        if let special = specialKeys[event.keyCode] { return special }
        return name(event.keyCode, typing: keyName(event.keyCode, flags))
            ?? name(event.keyCode, typing: event.charactersIgnoringModifiers) ?? "Key \(event.keyCode)"
    }
}
