import Foundation

/// Saves ThockBox's settings to a file and reads them back, to bring a
/// setup to another Mac. Only preferences travel: not keystroke counts,
/// not things tied to this Mac (output devices, calendars, login item), and
/// not on/off or a timed off in progress.
enum SettingsTransfer {
    static let keys: Set<String> = [
        "pack", "appPacks", "newSetEachDay", "volume", "toneX", "toneY", "pitchVariation", "spatialAudio",
        "followHeadMovement", "toggleShortcut", "nextSetShortcut", "volumeUpShortcut", "volumeDownShortcut", "muteModifiers", "functionKeysAudible",
        "mouseClicks", "keyReleaseSounds", "generatedKeySounds", "scrollSounds", "returnDing", "hapticFeedback", "muteDuringCalls", "muteDuringMeetings",
        "muteWhileMedia", "ignoredMediaApps", "muteWhileGaming", "muteByPlace", "playOnlyAtPlaces", "muteWhileSharing", "muteWhenLocked",
        "headphonesOnly", "idleTimeoutMinutes", "quietHours", "quietStart", "quietEnd", "mutedApps", "playOnlyInListedApps", "showMenuBarIcon", "dimIconWhenOff",
        "showKeystrokesInMenuBar", "showSpeedInMenuBar", "dockIconStyle", "iconClickAction",
        "notifySetChanges", "checkForUpdates", "installUpdatesAutomatically",
    ]

    /// On/off first: an import settles it before the others (see importSettings).
    static let shortcutKeys = ["toggleShortcut", "nextSetShortcut", "volumeUpShortcut", "volumeDownShortcut"]

    /// Marks a file as ThockBox settings, so another plist isn't taken for one.
    private static let marker = "ThockBoxSettings"

    /// Not a setting: what the switch sets the settings use are called
    /// (id to name), for `missingSets` on the Mac that imports them.
    private static let setNamesEntry = "setNames"

    static func export(from defaults: UserDefaults, setNames: [String: String] = [:]) throws -> Data {
        var values: [String: Any] = [marker: 1]
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        // A set a Focus picked is its own, and only for now: yours is the
        // one that comes back after it, unless you chose another since.
        if let data = defaults.data(forKey: "focusBefore"),
           let before = try? JSONDecoder().decode(AppState.FocusBefore.self, from: data),
           let picked = before.pickedPackID, picked == values["pack"] as? String {
            values["pack"] = before.packID
        }
        let used = setsUsed(by: values)
        let names = setNames.filter { used.contains($0.key) }
        if !names.isEmpty { values[setNamesEntry] = names }
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    /// Saves the settings as `file`. Written beside it and then put in
    /// its place: an earlier export under that name was written over
    /// where it lay, emptied first, and a disk that filled up part-way
    /// left neither the old settings nor the new.
    static func export(from defaults: UserDefaults, setNames: [String: String] = [:], to file: URL) throws {
        try export(from: defaults, setNames: setNames).write(to: file, options: .atomic)
    }

    /// The ids of the sets some settings use: the selected one, and the
    /// ones chosen for apps.
    private static func setsUsed(by values: [String: Any]) -> Set<String> {
        var ids = Set((values["appPacks"] as? [String: String] ?? [:]).values)
        if let selected = values["pack"] as? String { ids.insert(selected) }
        return ids
    }

    /// The switch sets a settings file uses that aren't among `known` (ids),
    /// by name, or by id for a file from a version that didn't write the
    /// names. Sets added on the other Mac don't travel with its settings:
    /// another set plays in their place here, and nothing said so.
    static func missingSets(in data: Data, known: [String]) -> [String] {
        guard let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              values[marker] != nil else { return [] }
        let names = values[setNamesEntry] as? [String: String] ?? [:]
        return setsUsed(by: values).subtracting(known).map { names[$0] ?? $0 }.sorted()
    }

    /// What to tell the person importing a file that uses `sets` (from
    /// `missingSets`), and how to bring them over.
    static func missingSetsNote(_ sets: [String]) -> String {
        let one = sets.count == 1
        let listed = sets.prefix(5).joined(separator: ", ") + (sets.count > 5 ? " and \(sets.count - 5) more" : "")
        return "These settings use \(one ? "a switch set that isn't" : "switch sets that aren't") on this Mac: \(listed). "
            + "Another set plays instead until you add \(one ? "it" : "them") here. "
            + "On the other Mac, export \(one ? "it" : "each") from Settings › Sound › Your Sets, then use Add Your Own on this one."
    }

    struct NotSettings: LocalizedError {
        var errorDescription: String? { "This file isn't a ThockBox settings file." }
    }

    /// Makes the settings that travel the ones in `data`, and returns how
    /// many it brought. Keys it doesn't know are skipped.
    ///
    /// A setting the file doesn't have goes back to how a new install has
    /// it. Export leaves out what was never changed, so a setting that's
    /// missing is one the other Mac has at its default (or, in a file from
    /// an older version, one that Mac didn't have at all). Those used to
    /// stay as this Mac had them: its quiet hours, its apps that play no
    /// sound and its shortcuts went on under settings said to replace them.
    @discardableResult
    static func importSettings(_ data: Data, into defaults: UserDefaults) throws -> Int {
        // A file that isn't a list of settings at all (text, a picture,
        // an empty file) isn't one of ThockBox's either, and is said to be
        // that: not the system's "isn't in the correct format".
        guard let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              values[marker] != nil else { throw NotSettings() }
        // No setting is "not a number" or infinite, and one that is would
        // crash wherever it's used, at every launch from then on.
        var applied = values.filter { keys.contains($0.key) && ($0.value as? Double)?.isFinite != false }
        // Shortcuts become system hotkeys: only take ones the recorder would
        // accept (a modifier rule, so a plain letter can't be taken from every
        // app), each used once: two actions on one hotkey leave one of them
        // dead. On/off comes first, and is ⌃⌘K when the file has none for
        // it, which nothing else can take then.
        struct RawModifiers: Decodable { let modifiers: UInt }
        func shortcut(_ value: Any?) -> (shortcut: Shortcut, hadExtraBits: Bool)? {
            guard let data = value as? Data,
                  let decoded = try? JSONDecoder().decode(Shortcut.self, from: data) else { return nil }
            let raw = try? JSONDecoder().decode(RawModifiers.self, from: data)
            return (decoded, raw?.modifiers != decoded.modifiers)
        }
        var used: [Shortcut] = []
        for key in shortcutKeys {
            var entry = shortcut(applied[key])
            // By the keys themselves; the name shown can differ between keyboards.
            if let candidate = entry?.shortcut, !Shortcut.isAllowed(candidate.flags) || used.contains(candidate) {
                entry = nil
            }
            if let accepted = entry {
                // Only re-encode when stray modifier bits were stripped, preserving
                // exact bytes for clean exports (JSON key order varies across SDKs).
                if accepted.hadExtraBits {
                    if let encoded = try? JSONEncoder().encode(accepted.shortcut) {
                        applied[key] = encoded
                    } else {
                        applied[key] = nil
                        entry = nil
                    }
                }
            } else {
                applied[key] = nil
            }
            if let taken = entry?.shortcut ?? (key == "toggleShortcut" ? Shortcut.standard : nil) { used.append(taken) }
        }
        applied.forEach { defaults.set($0.value, forKey: $0.key) }
        for key in keys where applied[key] == nil { defaults.removeObject(forKey: key) }
        // Each output device keeps a volume of its own, which would be put
        // back over the imported one the moment the app starts.
        defaults.removeObject(forKey: "volumeByDevice")
        // Turning on a set each day starts with the imported set, not the next.
        if applied["newSetEachDay"] as? Bool == true {
            defaults.set(KeystrokeStats.dayStamp(Date()), forKey: "setDay")
        }
        return applied.count
    }
}
