import XCTest
@testable import Thockbox

final class SettingsTransferTests: XCTestCase {
    private var names: [ObjectIdentifier: String] = [:]

    private func suite() -> (UserDefaults, () -> Void) {
        let name = TestStore.name()
        let defaults = UserDefaults(suiteName: name)!
        names[ObjectIdentifier(defaults)] = name
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    /// What was actually written, ignoring defaults other tests registered.
    private func stored(_ defaults: UserDefaults, _ key: String) -> Any? {
        defaults.persistentDomain(forName: names[ObjectIdentifier(defaults)]!)?[key]
    }

    /// Settings saved over an earlier export take its place once they're
    /// whole. The earlier file was written over where it lay: emptied
    /// first, so a disk that filled up part-way left neither the old
    /// settings nor the new.
    func testSettingsSavedOverAnEarlierFileReplaceItWhole() throws {
        let (mac, cleanMac) = suite()
        defer { cleanMac() }
        mac.set("holy-panda", forKey: "pack")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SettingsTransferTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("ThockBox Settings.plist")
        try Data("earlier".utf8).write(to: file)
        // A second name for the earlier file shows what becomes of it.
        let earlier = folder.appendingPathComponent("earlier")
        try FileManager.default.linkItem(at: file, to: earlier)

        try SettingsTransfer.export(from: mac, to: file)
        XCTAssertEqual(try String(contentsOf: earlier, encoding: .utf8), "earlier", "not written over where it lay")
        let (other, cleanOther) = suite()
        defer { cleanOther() }
        try SettingsTransfer.importSettings(Data(contentsOf: file), into: other)
        XCTAssertEqual(other.string(forKey: "pack"), "holy-panda")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                       ["ThockBox Settings.plist", "earlier"], "and nothing else left beside it")
    }

    func testSettingsTravelButMacSpecificThingsDont() throws {
        let (mac, cleanMac) = suite()
        defer { cleanMac() }
        mac.set("holy-panda", forKey: "pack")
        mac.set(0.3, forKey: "volume")
        mac.set(["com.apple.Terminal": "oreo"], forKey: "appPacks")
        mac.set("BuiltInSpeakerDevice", forKey: "outputDeviceUID")
        mac.set(12_345, forKey: "statsTotal")
        mac.set(false, forKey: "enabled")

        let (other, cleanOther) = suite()
        defer { cleanOther() }
        try SettingsTransfer.importSettings(SettingsTransfer.export(from: mac), into: other)
        XCTAssertEqual(other.string(forKey: "pack"), "holy-panda")
        XCTAssertEqual(other.double(forKey: "volume"), 0.3)
        XCTAssertEqual(other.dictionary(forKey: "appPacks") as? [String: String], ["com.apple.Terminal": "oreo"])
        XCTAssertNil(stored(other, "outputDeviceUID"), "devices belong to this Mac")
        XCTAssertNil(stored(other, "statsTotal"), "counts stay")
        XCTAssertNil(stored(other, "enabled"), "on or off stays")
    }

    func testOtherFilesAreRefused() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let notOurs = try PropertyListSerialization.data(fromPropertyList: ["pack": "oreo"], format: .xml, options: 0)
        XCTAssertThrowsError(try SettingsTransfer.importSettings(notOurs, into: defaults))
        XCTAssertNil(stored(defaults, "pack"))
        XCTAssertThrowsError(try SettingsTransfer.importSettings(Data("hello".utf8), into: defaults))
        // Each is refused as not a settings file. One that isn't a list of
        // settings at all (text, a picture, an empty file) was refused in
        // the system's words: "The data couldn’t be read because it isn’t
        // in the correct format."
        let said = SettingsTransfer.NotSettings().errorDescription
        for other in [notOurs, Data("hello".utf8), Data(), Data([0xFF, 0xD8, 0xFF, 0xE0]), Data("[1, 2]".utf8),
                      try PropertyListSerialization.data(fromPropertyList: ["a", "b"], format: .binary, options: 0)] {
            XCTAssertThrowsError(try SettingsTransfer.importSettings(other, into: defaults)) { error in
                XCTAssertTrue(error is SettingsTransfer.NotSettings, "\(error)")
                XCTAssertEqual(error.localizedDescription, said)
            }
        }
    }

    /// A file can't sneak in keys ThockBox doesn't transfer.
    func testUnknownKeysAreSkipped() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let file = try PropertyListSerialization.data(fromPropertyList: ["ThockBoxSettings": 1, "pack": "oreo",
                                                                         "updateFeedURL": "http://evil.example"],
                                                      format: .xml, options: 0)
        XCTAssertEqual(try SettingsTransfer.importSettings(file, into: defaults), 1)
        XCTAssertNil(stored(defaults, "updateFeedURL"))
    }

    /// Imported shortcuts must meet the recorder's rule and not repeat, or a
    /// file could take a plain letter from every app.
    func testImportedShortcutsAreChecked() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let letter = try JSONEncoder().encode(Shortcut(keyCode: 0, flags: [], key: "A"))
        let good = try JSONEncoder().encode(Shortcut(keyCode: 126, flags: [.control, .command], key: "↑"))
        let file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "volumeUpShortcut": letter,
            "volumeDownShortcut": good, "nextSetShortcut": good,
        ], format: .xml, options: 0)
        try SettingsTransfer.importSettings(file, into: defaults)
        XCTAssertNil(stored(defaults, "volumeUpShortcut"), "a plain letter is refused")
        XCTAssertNotNil(stored(defaults, "nextSetShortcut"))
        XCTAssertNil(stored(defaults, "volumeDownShortcut"), "the same keys twice: only the first is kept")
    }

    /// On/off is ⌃⌘K when the file has no shortcut for it, and nothing
    /// else can take ⌃⌘K then, as in the recorder: two actions on one
    /// hotkey leave one of them dead. A shortcut this Mac had for an action
    /// the file has none for goes with the other settings the file doesn't
    /// have, so its keys are free for what the file does bring.
    func testImportedShortcutsLeaveOnOffItsKeys() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let mine = try JSONEncoder().encode(Shortcut(keyCode: 38, flags: [.control, .option], key: "J"))
        // The same keys as recorded on another keyboard, where they're named differently.
        let theirs = try JSONEncoder().encode(Shortcut(keyCode: 38, flags: [.control, .option], key: "С"))
        let standard = try JSONEncoder().encode(Shortcut.standard)
        defaults.set(mine, forKey: "nextSetShortcut")
        var file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "volumeUpShortcut": theirs, "volumeDownShortcut": standard,
        ], format: .xml, options: 0)
        try SettingsTransfer.importSettings(file, into: defaults)
        XCTAssertNil(stored(defaults, "nextSetShortcut"), "the other Mac has none")
        XCTAssertEqual(stored(defaults, "volumeUpShortcut") as? Data, theirs)
        XCTAssertNil(stored(defaults, "volumeDownShortcut"), "on/off is ⌃⌘K: the file has none for it")

        // A file that brings its own on/off frees ⌃⌘K for something else.
        file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "volumeDownShortcut": standard,
            "toggleShortcut": try JSONEncoder().encode(Shortcut(keyCode: 17, flags: [.control, .option], key: "T")),
        ], format: .xml, options: 0)
        XCTAssertEqual(try SettingsTransfer.importSettings(file, into: defaults), 2)
        XCTAssertEqual(stored(defaults, "volumeDownShortcut") as? Data, standard)

        // An on/off the recorder wouldn't take (a plain letter) isn't taken
        // here either, and on/off is ⌃⌘K again: not for volume down, then.
        file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "volumeDownShortcut": standard,
            "toggleShortcut": try JSONEncoder().encode(Shortcut(keyCode: 0, flags: [], key: "A")),
        ], format: .xml, options: 0)
        XCTAssertEqual(try SettingsTransfer.importSettings(file, into: defaults), 0)
        XCTAssertNil(stored(defaults, "toggleShortcut"))
        XCTAssertNil(stored(defaults, "volumeDownShortcut"))
    }

    /// A value for every setting that travels, none of them the one a new
    /// install starts with.
    private func changedSettings() throws -> [String: Any] {
        func shortcut(_ keyCode: UInt16, _ key: String) throws -> Data {
            try JSONEncoder().encode(Shortcut(keyCode: keyCode, flags: [.control, .option], key: key))
        }
        let settings: [String: Any] = [
            "pack": "oreo", "appPacks": ["com.apple.Terminal": "cream"], "newSetEachDay": true,
            "volume": 0.25, "toneX": 0.5, "toneY": -0.5, "pitchVariation": 20.0,
            "spatialAudio": true, "followHeadMovement": true,
            "toggleShortcut": try shortcut(0, "A"), "nextSetShortcut": try shortcut(1, "S"),
            "volumeUpShortcut": try shortcut(2, "D"), "volumeDownShortcut": try shortcut(3, "F"),
            "muteModifiers": true, "functionKeysAudible": false, "mouseClicks": true, "keyReleaseSounds": false,
            "generatedKeySounds": false, "scrollSounds": true, "returnDing": true, "hapticFeedback": true,
            "muteDuringCalls": true, "muteDuringMeetings": true, "muteWhileMedia": true,
            "ignoredMediaApps": ["com.apple.Music"], "muteWhileGaming": true, "muteByPlace": true,
            "playOnlyAtPlaces": true, "muteWhileSharing": true, "muteWhenLocked": true, "headphonesOnly": true,
            "idleTimeoutMinutes": 15, "quietHours": true, "quietStart": 60, "quietEnd": 120,
            "mutedApps": ["com.apple.Safari"], "playOnlyInListedApps": true, "showMenuBarIcon": false,
            "dimIconWhenOff": false, "showKeystrokesInMenuBar": true, "showSpeedInMenuBar": true,
            "dockIconStyle": "graphite", "iconClickAction": "toggleSounds", "notifySetChanges": true,
            "checkForUpdates": false, "installUpdatesAutomatically": true,
        ]
        XCTAssertEqual(Set(settings.keys), SettingsTransfer.keys, "a new key needs a value here and a check below")
        return settings
    }

    /// Importing makes this Mac's settings the other Mac's. Export leaves
    /// out a setting nobody changed there, and those used to stay as this
    /// Mac had them: after importing from a Mac that plays in every app,
    /// this one still played only in its listed apps, kept its quiet hours
    /// and its shortcuts, under settings that were said to replace them.
    @MainActor
    func testImportingReplacesWhatTheOtherMacNeverChanged() throws {
        let (other, cleanOther) = suite()
        defer { cleanOther() }
        _ = AppState(defaults: other)   // a new install: nothing changed yet
        _ = Updater(defaults: other)
        let file = try SettingsTransfer.export(from: other)

        let (mac, cleanMac) = suite()
        defer { cleanMac() }
        try changedSettings().forEach { mac.set($0.value, forKey: $0.key) }
        mac.set(["speakers": 0.9], forKey: "volumeByDevice")
        // What doesn't travel.
        mac.set(12_345, forKey: "statsTotal")
        mac.set("BuiltInSpeakerDevice", forKey: "outputDeviceUID")
        mac.set(false, forKey: "enabled")
        try SettingsTransfer.importSettings(file, into: mac)

        let state = AppState(defaults: mac)   // the relaunch after an import
        for key in SettingsTransfer.keys {
            XCTAssertEqual(mac.object(forKey: key) as? NSObject, other.object(forKey: key) as? NSObject, key)
        }
        state.setActiveOutput(uid: "speakers")  // as starting up does
        XCTAssertEqual(state.selectedPackID, "cream")
        XCTAssertEqual(state.volume, 0.55)
        XCTAssertEqual(state.appPacks, [:])
        XCTAssertFalse(state.quietHours)
        XCTAssertEqual(state.mutedApps, [])
        XCTAssertFalse(state.playOnlyInListedApps)
        XCTAssertFalse(state.spatialAudio)
        XCTAssertFalse(state.newSetEachDay)
        XCTAssertEqual(state.toggleShortcut, .standard)
        XCTAssertNil(state.nextSetShortcut)
        XCTAssertNil(state.volumeUpShortcut)
        XCTAssertTrue(state.showMenuBarIcon)
        XCTAssertTrue(Updater(defaults: mac).checksAutomatically)
        XCTAssertEqual(stored(mac, "statsTotal") as? Int, 12_345, "counts stay")
        XCTAssertEqual(stored(mac, "outputDeviceUID") as? String, "BuiltInSpeakerDevice", "devices belong to this Mac")
        XCTAssertFalse(state.enabled, "on or off stays")
    }

    /// A file an older version made has nothing for the settings added
    /// since. Its own settings apply as they always did; the ones it
    /// doesn't have go back to their defaults, like any the file leaves out.
    @MainActor
    func testAFileFromAnOlderVersionStillApplies() throws {
        let (mac, clean) = suite()
        defer { clean() }
        mac.set(true, forKey: "notifySetChanges")
        mac.set(true, forKey: "scrollSounds")
        // What 1.5 wrote for a Mac with a set, a volume and one muted app.
        let file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "pack": "oreo", "volume": 0.3, "mutedApps": ["com.apple.Safari"],
            "muteModifiers": true, "returnDing": false,
        ], format: .xml, options: 0)
        XCTAssertEqual(try SettingsTransfer.importSettings(file, into: mac), 5)
        let state = AppState(defaults: mac)
        XCTAssertEqual(state.selectedPackID, "oreo")
        XCTAssertEqual(state.volume, 0.3)
        XCTAssertEqual(state.mutedApps, ["com.apple.Safari"])
        XCTAssertTrue(state.muteModifiers)
        XCTAssertFalse(state.notifySetChanges)
        XCTAssertFalse(state.scrollSounds)
    }

    /// An imported shortcut carrying stray modifier bits (such as Caps Lock)
    /// is normalized before duplicate detection and before saving.
    @MainActor
    func testImportedShortcutWithExtraModifierBitsIsNormalizedAndDeduplicated() throws {
        let (mac, clean) = suite()
        defer { clean() }
        let dirtyToggle = NSEvent.ModifierFlags([.control, .command, .capsLock]).rawValue
        let dirtyNext = NSEvent.ModifierFlags([.control, .command, .numericPad]).rawValue
        let toggleData = Data(#"{"keyCode":40,"modifiers":\#(dirtyToggle),"key":"K"}"#.utf8)
        let nextData = Data(#"{"keyCode":40,"modifiers":\#(dirtyNext),"key":"K"}"#.utf8)
        let file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1,
            "toggleShortcut": toggleData,
            "nextSetShortcut": nextData,
        ], format: .xml, options: 0)
        _ = try SettingsTransfer.importSettings(file, into: mac)
        let state = AppState(defaults: mac)
        XCTAssertEqual(state.toggleShortcut.flags, [.control, .command])
        XCTAssertNil(state.nextSetShortcut, "duplicate after masking is rejected")
        let saved = try XCTUnwrap(stored(mac, "toggleShortcut") as? Data)
        let savedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(savedJSON["modifiers"] as? UInt, NSEvent.ModifierFlags([.control, .command]).rawValue,
                       "stored bytes have stray modifier bits stripped")
    }

    /// Every setting that travels is one the app reads when it starts:
    /// exported from one Mac and imported on another, each is in effect
    /// after the relaunch. A key added to the list that nothing reads fails
    /// here.
    @MainActor
    func testEverySettingThatTravelsTakesEffect() throws {
        let (mac, cleanMac) = suite()
        defer { cleanMac() }
        let settings = try changedSettings()
        settings.forEach { mac.set($0.value, forKey: $0.key) }

        let (other, cleanOther) = suite()
        defer { cleanOther() }
        XCTAssertEqual(try SettingsTransfer.importSettings(SettingsTransfer.export(from: mac), into: other),
                       settings.count)
        let state = AppState(defaults: other)   // the relaunch after an import
        state.setActiveOutput(uid: "speakers")  // as starting up does
        XCTAssertEqual(state.selectedPackID, "oreo")
        XCTAssertEqual(state.appPacks, ["com.apple.Terminal": "cream"])
        XCTAssertTrue(state.newSetEachDay)
        XCTAssertEqual(state.volume, 0.25)
        XCTAssertEqual(state.toneX, 0.5)
        XCTAssertEqual(state.toneY, -0.5)
        XCTAssertEqual(state.pitchVariation, 20)
        XCTAssertTrue(state.spatialAudio)
        XCTAssertTrue(state.followHeadMovement)
        XCTAssertEqual([state.toggleShortcut.keyCode, state.nextSetShortcut?.keyCode,
                        state.volumeUpShortcut?.keyCode, state.volumeDownShortcut?.keyCode], [0, 1, 2, 3])
        XCTAssertTrue(state.muteModifiers)
        XCTAssertFalse(state.functionKeysAudible)
        XCTAssertTrue(state.mouseClicks)
        XCTAssertFalse(state.keyReleaseSounds)
        XCTAssertFalse(state.generatedKeySounds)
        XCTAssertTrue(state.scrollSounds)
        XCTAssertTrue(state.returnDing)
        XCTAssertTrue(state.hapticFeedback)
        XCTAssertTrue(state.muteDuringCalls)
        XCTAssertTrue(state.muteDuringMeetings)
        XCTAssertTrue(state.muteWhileMedia)
        XCTAssertEqual(state.ignoredMediaApps, ["com.apple.Music"])
        XCTAssertTrue(state.muteWhileGaming)
        XCTAssertTrue(state.muteByPlace)
        XCTAssertTrue(state.playOnlyAtPlaces)
        XCTAssertTrue(state.muteWhileSharing)
        XCTAssertTrue(state.muteWhenLocked)
        XCTAssertTrue(state.headphonesOnly)
        XCTAssertEqual(state.idleTimeoutMinutes, 15)
        XCTAssertTrue(state.quietHours)
        XCTAssertEqual([state.quietStart, state.quietEnd], [60, 120])
        XCTAssertEqual(state.mutedApps, ["com.apple.Safari"])
        XCTAssertTrue(state.playOnlyInListedApps)
        XCTAssertFalse(state.showMenuBarIcon)
        XCTAssertFalse(state.dimIconWhenOff)
        XCTAssertTrue(state.showKeystrokesInMenuBar)
        XCTAssertTrue(state.showSpeedInMenuBar)
        XCTAssertEqual(state.dockIconStyle, .graphite)
        XCTAssertEqual(state.iconClickAction, .toggleSounds)
        XCTAssertTrue(state.notifySetChanges)
        XCTAssertFalse(Updater(defaults: other).checksAutomatically)
        XCTAssertTrue(Updater(defaults: other).installsAutomatically)
    }

    /// Sets added on the other Mac don't travel with its settings. The file
    /// says what the sets it uses are called, so the Mac importing it can
    /// name the ones it doesn't have before going ahead. Nothing used to:
    /// another set played in their place, with no reason given.
    func testAFileNamesTheSetsThisMacDoesntHave() throws {
        let (mac, cleanMac) = suite()
        defer { cleanMac() }
        mac.set("user-desk-board", forKey: "pack")
        mac.set(["com.apple.Terminal": "user-topre", "com.apple.TextEdit": "oreo",
                 "com.apple.Safari": "user-desk-board"], forKey: "appPacks")
        let names = ["user-desk-board": "Desk Board", "user-topre": "Topre", "oreo": "Oreo", "cream": "Cream"]
        let file = try SettingsTransfer.export(from: mac, setNames: names)
        XCTAssertEqual(SettingsTransfer.missingSets(in: file, known: ["cream", "oreo"]), ["Desk Board", "Topre"])
        XCTAssertEqual(SettingsTransfer.missingSets(in: file, known: ["cream", "oreo", "user-topre"]), ["Desk Board"])
        XCTAssertEqual(SettingsTransfer.missingSets(in: file, known: ["oreo", "user-topre", "user-desk-board"]), [])

        // A file from a version that didn't write the names: by id.
        let older = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "pack": "user-desk-board"], format: .xml, options: 0)
        XCTAssertEqual(SettingsTransfer.missingSets(in: older, known: ["cream"]), ["user-desk-board"])
        // Not a settings file: importing it says so itself.
        XCTAssertEqual(SettingsTransfer.missingSets(in: Data("hello".utf8), known: []), [])

        // The names are no setting: nothing of them is saved on import.
        let (other, cleanOther) = suite()
        defer { cleanOther() }
        try SettingsTransfer.importSettings(file, into: other)
        XCTAssertNil(stored(other, "setNames"))
        XCTAssertEqual(other.string(forKey: "pack"), "user-desk-board")

        XCTAssertEqual(SettingsTransfer.missingSetsNote(["Desk Board"]),
                       "These settings use a switch set that isn't on this Mac: Desk Board. "
                       + "Another set plays instead until you add it here. "
                       + "On the other Mac, export it from Settings › Sound › Your Sets, then use Add Your Own on this one.")
        XCTAssertTrue(SettingsTransfer.missingSetsNote(["A", "B", "C", "D", "E", "F", "G"])
            .hasPrefix("These settings use switch sets that aren't on this Mac: A, B, C, D, E and 2 more. "))
    }

    /// A number that isn't one can't be any setting's value, and would crash
    /// where it's used at every launch from then on.
    func testNumbersThatArentNumbersAreSkipped() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "pitchVariation": Double.nan, "toneX": Double.infinity,
            "toneY": 0.25, "muteModifiers": true,
        ], format: .xml, options: 0)
        XCTAssertEqual(try SettingsTransfer.importSettings(file, into: defaults), 2)
        XCTAssertNil(stored(defaults, "pitchVariation"))
        XCTAssertNil(stored(defaults, "toneX"))
        XCTAssertEqual(defaults.double(forKey: "toneY"), 0.25)
        XCTAssertTrue(defaults.bool(forKey: "muteModifiers"))
    }

    /// The imported volume is the one that plays. Each output device keeps
    /// its own, and the current device's used to be put back over it at the
    /// next launch.
    func testAnImportedVolumeApplies() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        var state = AppState(defaults: defaults)
        state.setActiveOutput(uid: "speakers")
        state.volume = 0.4
        let file = try PropertyListSerialization.data(fromPropertyList: ["ThockBoxSettings": 1, "volume": 0.8],
                                                      format: .xml, options: 0)
        try SettingsTransfer.importSettings(file, into: defaults)
        state = AppState(defaults: defaults)   // the relaunch after an import
        state.setActiveOutput(uid: "speakers")
        XCTAssertEqual(state.volume, 0.8)
    }

    func testImportingASetEachDayKeepsTheImportedSet() throws {
        let (defaults, clean) = suite()
        defer { clean() }
        let file = try PropertyListSerialization.data(fromPropertyList: [
            "ThockBoxSettings": 1, "newSetEachDay": true, "pack": "oreo"], format: .xml, options: 0)
        try SettingsTransfer.importSettings(file, into: defaults)
        XCTAssertEqual(stored(defaults, "setDay") as? String, KeystrokeStats.dayStamp(Date()))
    }
}
