import AppKit

/// Says a line to VoiceOver about something that happened where it isn't
/// looking: a key refused, a check that came back. Heard only with
/// VoiceOver on, and at once: it's the answer to a key or a button just
/// pressed, which would otherwise wait behind VoiceOver's reading of it.
enum Announcement {
    static func say(_ words: String) {
        // For the window in front, as Apple's own example posts it.
        // AppKit's header says to post for the app, and VoiceOver has been
        // found not to speak those: the app only when there's no window.
        let element: Any = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp as Any
        NSAccessibility.post(element: element, notification: .announcementRequested,
                             userInfo: [.announcement: words,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// What a key pressed while a shortcut is being recorded comes to.
enum Recording: Equatable {
    /// Escape: the shortcut stays as it was.
    case cancelled
    case recorded(Shortcut)
    /// Not taken, and recording goes on. `shown` is why, for under the
    /// shortcuts: nothing for a key on its own, which is a slip more often
    /// than an attempt. Spoken there's always a reason: a beep alone says
    /// nothing about what would work, or how to get out.
    case refused(shown: String?, spoken: String)
    /// A key still down from before, arriving again: nothing new.
    case held

    static let escape: UInt16 = 53

    /// `current` is the shortcut being replaced, which may be recorded
    /// again, and `taken` every shortcut in use.
    static func outcome(of event: NSEvent, current: Shortcut?, taken: [Shortcut],
                        keyName: Shortcut.KeyName = Shortcut.layoutKeyName) -> Recording {
        if event.isARepeat { return .held }
        if event.keyCode == escape { return .cancelled }
        if let recorded = Shortcut(event: event, keyName: keyName) {
            guard recorded != current, taken.contains(recorded) else { return .recorded(recorded) }
            return .refused(shown: "\(recorded.display) is already another ThockBox shortcut.",
                            spoken: "\(recorded.spoken) is already another ThockBox shortcut.")
        }
        // With one of these held it's a real attempt that would clash.
        let attempt = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        return .refused(shown: attempt ? Shortcut.requirement : nil, spoken: Shortcut.spokenRequirement)
    }

    /// Under the shortcuts while one is recorded. Escape was the only way
    /// out without a new shortcut, and nothing said so.
    static let hint = "Press the new keys, or Esc to cancel."
    static let hintAfterRefusal = "Press other keys, or Esc to cancel."

    /// What VoiceOver is told as recording starts: the button it's on
    /// changes its name, which it doesn't read again by itself.
    static let startedSpoken = "Recording. Press the new keys, or Escape to cancel."

    /// What VoiceOver is told about a key.
    var spoken: String? {
        switch self {
        case .cancelled: "Cancelled."
        case .recorded(let shortcut): "Recorded \(shortcut.spoken)."
        case .refused(_, let spoken): "\(spoken) Press other keys, or Escape to cancel."
        case .held: nil
        }
    }

    /// Why the last keys were refused, as it's shown and as it's said.
    struct Refusal: Equatable {
        let shown: String
        let spoken: String
    }

    /// The line under the shortcuts as VoiceOver is given it: the keys
    /// by name. The line shown has their symbols and "Esc", which a voice
    /// reads as they stand or not at all. `refusal` is the reason as it's
    /// said.
    static func spokenFooter(refusal: String?, recording: Bool, toggle: Shortcut) -> String? {
        if let refusal { return recording ? "\(refusal) Press other keys, or Escape to cancel." : refusal }
        if recording { return "Press the new keys, or Escape to cancel." }
        if !Shortcut.isAllowed(toggle.flags) {
            return "The app in front also gets \(toggle.spoken). "
                + "Record one with Control, or Command with Option, to keep it to ThockBox."
        }
        return nil
    }

    /// The line under the shortcuts: why the last keys were refused, how
    /// to get out of recording, or that the on/off shortcut is one saved
    /// before the current rule (`passedOn`), which still works but reaches
    /// the app in front too.
    static func footer(refusal: String?, recording: Bool, toggle: Shortcut) -> String? {
        if let refusal { return recording ? "\(refusal) \(hintAfterRefusal)" : refusal }
        if recording { return hint }
        if !Shortcut.isAllowed(toggle.flags) {
            return "The app in front also gets \(toggle.display). Record one with ⌃, or ⌘ with ⌥, to keep it to ThockBox."
        }
        return nil
    }
}

extension Shortcut {
    /// `requirement` as words: a voice doesn't say every modifier's symbol.
    static let spokenRequirement = "Use Control, or Command with Option, so it doesn't clash with typing or app commands."
}
