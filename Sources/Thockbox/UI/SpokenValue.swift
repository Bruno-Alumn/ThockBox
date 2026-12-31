import AppKit

/// What VoiceOver says for controls whose raw value means nothing spoken:
/// a -1...1 tone slider at 0 would otherwise read as "50%".
enum SpokenValue {
    static func percent(_ value: Float, of maximum: Float = 1) -> String {
        "\(Int((value / maximum * 100).rounded()))%"
    }

    /// Where to go in System Settings, with commas: a voice says "›" by
    /// its name, or skips it and runs the places together.
    static func path(_ text: String) -> String {
        text.replacingOccurrences(of: " › ", with: ", ")
    }

    /// "Neutral", "30% brighter", "20% darker" for a value in -1...1.
    static func direction(_ value: Float, up: String, down: String) -> String {
        let percent = Int((abs(value) * 100).rounded())
        guard percent > 0 else { return "Neutral" }
        return "\(percent)% \(value > 0 ? up : down)"
    }
}

extension Shortcut {
    /// "Control Command K": the shortcut as words, for VoiceOver.
    var spoken: String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.control, "Control"), (.option, "Option"),
                                                         (.shift, "Shift"), (.command, "Command")]
        return (names.filter { flags.contains($0.0) }.map(\.1) + [Self.spokenKey(key)]).joined(separator: " ")
    }

    /// A key's name as words. A key shown as a symbol has a name here,
    /// and so has punctuation. A number pad's key is said to be one, and
    /// then named like the rest.
    private static func spokenKey(_ key: String) -> String {
        if key.hasPrefix(keypad), key.count > keypad.count { return keypad + spokenKey(String(key.dropFirst(keypad.count))) }
        if let name = keyNames[key] ?? punctuationNames[key] { return name }
        // Punctuation of other layouts (§ ´ ¨ ¡ ¥) went to the voice as it
        // was, like the comma once did. Each has a name in Unicode, and a
        // mark shown on a dotted circle has the mark's. Letters and digits
        // are for the voice to read, without the circle they're shown on.
        var scalars = Array(key.unicodeScalars)
        if scalars.count > 1, scalars[0] == "\u{25CC}" { scalars.removeFirst() }
        let said = String(String.UnicodeScalarView(scalars))
        guard scalars.count == 1, let name = scalars[0].properties.name else { return said }
        // Accents with a width of their own, and the apostrophes and
        // primes beside them, are letters to Unicode (ˇ ˆ ʼ) and nothing
        // a voice says: by name, without "modifier letter" before it.
        // Not the letters written small and high, before them (ʷ) and
        // among them (ˢ), nor the two marks that lengthen a sound (ː).
        if ("\u{02B9}"..."\u{02FF}").contains(scalars[0]), !Self.raisedLetters.contains(scalars[0]) {
            return name.replacingOccurrences(of: "MODIFIER LETTER ", with: "").replacingOccurrences(of: "-", with: " ").capitalized
        }
        switch scalars[0].properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return said
        default:
            return name.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    /// Letters, in among the accents of U+02B9 to U+02FF: ː ˑ ˠ ˡ ˢ ˣ ˤ.
    private static let raisedLetters: Set<Unicode.Scalar> = ["\u{02D0}", "\u{02D1}", "\u{02E0}", "\u{02E1}", "\u{02E2}", "\u{02E3}", "\u{02E4}"]

    private static let keyNames = ["↩": "Return", "⇥": "Tab", "⌫": "Delete", "⌦": "Forward Delete",
                                   "←": "Left Arrow", "→": "Right Arrow", "↓": "Down Arrow", "↑": "Up Arrow",
                                   "↖": "Home", "↘": "End", "⇞": "Page Up", "⇟": "Page Down"]

    /// Punctuation keys by name. A lone comma or period is a pause to a
    /// speaking voice, not a word, which left a shortcut on one of these
    /// keys (⌃⌘,) as its modifiers alone. With Shift held, the recorder
    /// shows the key's shifted character, so those are named too.
    private static let punctuationNames = [
        ",": "Comma", ".": "Period", "/": "Slash", ";": "Semicolon", "'": "Apostrophe",
        "[": "Left Bracket", "]": "Right Bracket", "\\": "Backslash", "-": "Hyphen", "=": "Equals",
        "`": "Grave Accent", "<": "Less Than", ">": "Greater Than", "?": "Question Mark", ":": "Colon",
        "\"": "Quotation Mark", "{": "Left Brace", "}": "Right Brace", "|": "Vertical Bar",
        "_": "Underscore", "+": "Plus", "~": "Tilde", "!": "Exclamation Mark", "@": "At Sign",
        "#": "Number Sign", "$": "Dollar Sign", "%": "Percent Sign", "^": "Caret", "&": "Ampersand",
        "*": "Asterisk", "(": "Left Parenthesis", ")": "Right Parenthesis",
    ]
}
