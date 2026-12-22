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
        "notifySetChanges", "checkForUpdates",
    ]

    static let shortcutKeys = ["toggleShortcut", "nextSetShortcut", "volumeUpShortcut", "volumeDownShortcut"]

    /// Marks a file as ThockBox settings, so another plist isn't taken for one.
    private static let marker = "ThockBoxSettings"

    static func export(from defaults: UserDefaults) throws -> Data {
        var values: [String: Any] = [marker: 1]
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    struct NotSettings: LocalizedError {
        var errorDescription: String? { "This file isn't a ThockBox settings file." }
    }

    /// Writes the settings found in `data`; keys it doesn't know are skipped.
    /// Returns how many were applied.
    @discardableResult
    static func importSettings(_ data: Data, into defaults: UserDefaults) throws -> Int {
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              values[marker] != nil else { throw NotSettings() }
        // No setting is "not a number" or infinite, and one that is would
        // crash wherever it's used, at every launch from then on.
        var applied = values.filter { keys.contains($0.key) && ($0.value as? Double)?.isFinite != false }
        // Shortcuts become system hotkeys: only take ones the recorder would
        // accept (a modifier rule, so a plain letter can't be taken from every
        // app), each used once.
        func shortcut(_ value: Any?) -> Shortcut? {
            (value as? Data).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        }
        for key in shortcutKeys where applied[key] != nil {
            if shortcut(applied[key]).map({ Shortcut.isAllowed($0.flags) }) != true { applied[key] = nil }
        }
        // "Once" counts the shortcuts this Mac keeps because the file has
        // none for them, and ⌃⌘K while on/off was never changed. The recorder
        // refuses those too: two actions on one hotkey leave one of them dead.
        var seen = shortcutKeys.filter { applied[$0] == nil }.compactMap { key in
            shortcut(defaults.object(forKey: key)) ?? (key == "toggleShortcut" ? Shortcut.standard : nil)
        }
        for key in shortcutKeys {
            guard let new = shortcut(applied[key]) else { continue }
            // By the keys themselves; the name shown can differ between keyboards.
            if seen.contains(where: { $0.keyCode == new.keyCode && $0.modifiers == new.modifiers }) {
                applied[key] = nil
            } else {
                seen.append(new)
            }
        }
        applied.forEach { defaults.set($0.value, forKey: $0.key) }
        // Each output device keeps a volume of its own, which would be put
        // back over the imported one the moment the app starts.
        if applied["volume"] != nil { defaults.removeObject(forKey: "volumeByDevice") }
        // Turning on a set each day starts with the imported set, not the next.
        if applied["newSetEachDay"] as? Bool == true {
            defaults.set(KeystrokeStats.dayStamp(Date()), forKey: "setDay")
        }
        return applied.count
    }
}
