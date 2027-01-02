import XCTest
@testable import Thockbox

/// Everything ThockBox saves, counted from its source, and what a new
/// install starts with. Both lists are easy to leave behind when a setting
/// is added: nothing fails, the setting just doesn't come along to the
/// next Mac, or starts out the wrong way round.
final class SavedSettingsCensusTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// What ThockBox saves that Export Settings leaves out on purpose, and why.
    static let staysOnThisMac: [String: String] = [
        "enabled": "on or off right now isn't a preference",
        "offUntil": "a timed off in progress",
        "focusBefore": "what a Focus that is on now changed",
        "setDay": "the day today's set was chosen on",
        "launchAtLogin": "the login item is this Mac's, and macOS keeps it",
        "outputDeviceUID": "this Mac's output devices",
        "outputDeviceName": "this Mac's output devices",
        "volumeByDevice": "this Mac's output devices",
        "ignoredCalendars": "this Mac's calendars",
        "quietKeyboards": "the keyboards at this Mac's desk",
        "places": "where this Mac's user lives and works",
        "statsToday": "keystroke counts",
        "statsTotal": "keystroke counts",
        "statsTodayStamp": "keystroke counts",
        "statsTodayByHour": "keystroke counts",
        "statsTypingSeconds": "keystroke counts",
        "statsHistory": "keystroke counts",
        "statsHistoryLeaving": "keystroke counts",
        "lastLaunchedVersion": "which version ran last, for What's New",
        "whatsNewUnseenSince": "notes of an update on this Mac that nobody has opened",
        "whatsNewUnseenDate": "notes of an update on this Mac that nobody has opened",
        "hasFinishedWelcome": "the welcome window was shown on this Mac",
        "hasShownSettingsWindow": "the welcome window was shown on this Mac",
        "settingsLastTab": "where the Settings window was left",
        "showSettingsAfterUpdate": "an update in progress",
        "lastUpdateCheck": "when this Mac last looked for an update",
        "updateFeedURL": "a testing override, never taken from a file",
        "updateQuietSeconds": "a testing override, never taken from a file",
    ]

    /// Every key the source saves or reads in the defaults: the text after
    /// `forKey:`, and the constants named "…Key".
    private func keysInTheSource() throws -> Set<String> {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Thockbox")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 40, "the sources were found")
        let pattern = try NSRegularExpression(pattern: #"(?:forKey:\s*|Key\s*=\s*)"([A-Za-z0-9]+)""#)
        var keys = Set<String>()
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                keys.insert(String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))]))
            }
        }
        return keys
    }

    /// Every key ThockBox saves either travels with Export Settings or is
    /// listed above with the reason it stays. A setting added to the app
    /// and to neither list fails here, until someone decides.
    func testEverySavedKeyTravelsOrStaysOnPurpose() throws {
        let saved = try keysInTheSource()
        XCTAssertGreaterThan(saved.count, 60, "the keys were found")
        let undecided = saved.subtracting(SettingsTransfer.keys).subtracting(Self.staysOnThisMac.keys)
        XCTAssertEqual(undecided, [], """
            Saved, but neither exported nor left out on purpose. Add each to SettingsTransfer.keys \
            (and to testEverySettingThatTravelsTakesEffect), or to `staysOnThisMac` here with the reason.
            """)
        XCTAssertEqual(SettingsTransfer.keys.subtracting(saved), [], "exported, but nothing saves or reads it")
        XCTAssertEqual(Set(Self.staysOnThisMac.keys).subtracting(saved), [], "listed as staying, but no longer saved")
        XCTAssertEqual(SettingsTransfer.keys.intersection(Self.staysOnThisMac.keys), [], "both exported and left out")
    }

    /// What stays on this Mac really stays: none of it is in an exported
    /// file, and none of it is taken from one that has it.
    func testWhatStaysIsNeitherExportedNorImported() throws {
        let values: [String: Any] = [
            "enabled": false, "offUntil": Date(timeIntervalSince1970: 2_000_000_000), "focusBefore": Data([1]),
            "setDay": "2026-01-01", "launchAtLogin": true, "outputDeviceUID": "speakers",
            "outputDeviceName": "Speakers", "volumeByDevice": ["speakers": 0.2], "ignoredCalendars": ["work"],
            "quietKeyboards": ["Keychron K2"],
            "places": Data([2]), "statsToday": 5, "statsTotal": 50, "statsTodayStamp": "2026-01-01",
            "statsTodayByHour": [1, 2], "statsTypingSeconds": 3.0, "statsHistory": ["2025-12-31": 4],
            "statsHistoryLeaving": ["2025-11-01": 2],
            "lastLaunchedVersion": "1.0", "hasFinishedWelcome": true, "hasShownSettingsWindow": true,
            "settingsLastTab": "muting", "showSettingsAfterUpdate": true,
            "lastUpdateCheck": Date(timeIntervalSince1970: 1_900_000_000), "updateFeedURL": "http://example.com",
            "updateQuietSeconds": 0.0, "whatsNewUnseenSince": "1.0",
            "whatsNewUnseenDate": Date(timeIntervalSince1970: 1_900_000_000),
        ]
        XCTAssertEqual(Set(values.keys), Set(Self.staysOnThisMac.keys), "a value for each")
        values.forEach { defaults.set($0.value, forKey: $0.key) }
        defaults.set("oreo", forKey: "pack")
        let exported = try SettingsTransfer.export(from: defaults)
        let file = try XCTUnwrap(PropertyListSerialization.propertyList(from: exported, format: nil) as? [String: Any])
        XCTAssertEqual(Set(file.keys).intersection(Self.staysOnThisMac.keys), [])
        XCTAssertEqual(file["pack"] as? String, "oreo", "what travels is in the file")

        var crafted = values
        crafted["ThockBoxSettings"] = 1
        crafted["pack"] = "cream"
        let other = TestStore.name()
        let target = try XCTUnwrap(UserDefaults(suiteName: other))
        defer { target.removePersistentDomain(forName: other) }
        XCTAssertEqual(try SettingsTransfer.importSettings(
            PropertyListSerialization.data(fromPropertyList: crafted, format: .xml, options: 0), into: target), 1)
        XCTAssertEqual(Set((target.persistentDomain(forName: other) ?? [:]).keys), ["pack"])
    }

    /// What a new install starts with, setting by setting. Sounds are on,
    /// everything that mutes or adds a sound is off until it's chosen, and
    /// quiet hours, once turned on, run from 22:00 to 08:00.
    @MainActor
    func testWhatANewInstallStartsWith() {
        let state = AppState(defaults: defaults)
        XCTAssertTrue(state.enabled)
        XCTAssertNil(state.offUntil)
        XCTAssertEqual(state.selectedPackID, "cream")
        XCTAssertEqual(state.appPacks, [:])
        XCTAssertFalse(state.newSetEachDay)
        XCTAssertEqual([state.volume, state.toneX, state.toneY, state.pitchVariation], [0.55, 0, 0, 60])
        XCTAssertEqual(state.toggleShortcut, .standard)
        XCTAssertEqual([state.nextSetShortcut, state.volumeUpShortcut, state.volumeDownShortcut], [nil, nil, nil])
        XCTAssertNil(state.outputDeviceUID, "the system's output")

        let on: [(String, Bool)] = [
            ("key release sounds", state.keyReleaseSounds), ("function keys", state.functionKeysAudible),
            ("keys typed by other apps", state.generatedKeySounds), ("the menu bar icon", state.showMenuBarIcon),
            ("dimming the icon while off", state.dimIconWhenOff),
        ]
        for (name, value) in on { XCTAssertTrue(value, "\(name): on") }
        let off: [(String, Bool)] = [
            ("mute modifiers", state.muteModifiers), ("return ding", state.returnDing),
            ("mouse clicks", state.mouseClicks), ("scroll sounds", state.scrollSounds),
            ("haptic feedback", state.hapticFeedback), ("spatial audio", state.spatialAudio),
            ("follow head movement", state.followHeadMovement), ("launch at login", state.launchAtLogin),
            ("keystrokes in the menu bar", state.showKeystrokesInMenuBar),
            ("speed in the menu bar", state.showSpeedInMenuBar), ("notify set changes", state.notifySetChanges),
            ("mute during calls", state.muteDuringCalls), ("mute during meetings", state.muteDuringMeetings),
            ("mute while media plays", state.muteWhileMedia), ("mute while gaming", state.muteWhileGaming),
            ("mute while sharing", state.muteWhileSharing), ("mute when locked", state.muteWhenLocked),
            ("mute by place", state.muteByPlace), ("play only at places", state.playOnlyAtPlaces),
            ("headphones only", state.headphonesOnly), ("play only in listed apps", state.playOnlyInListedApps),
            ("quiet hours", state.quietHours),
        ]
        for (name, value) in off { XCTAssertFalse(value, "\(name): off") }

        XCTAssertEqual(state.idleTimeoutMinutes, 0, "never")
        XCTAssertEqual([state.quietStart, state.quietEnd], [22 * 60, 8 * 60])
        XCTAssertEqual(state.iconClickAction, .openMenu)
        XCTAssertEqual(state.dockIconStyle, .color)
        XCTAssertEqual(state.mutedApps, [])
        XCTAssertEqual(state.places, [])
        XCTAssertEqual(state.ignoredMediaApps, [])
        XCTAssertEqual(state.ignoredCalendarIDs, [])
        XCTAssertEqual(state.quietKeyboards, [])
        XCTAssertNil(state.automaticMute)
        XCTAssertTrue(Updater(defaults: defaults).checksAutomatically, "updates are looked for")
        XCTAssertFalse(Updater(defaults: defaults).installsAutomatically, "and wait to be installed by hand")
    }
}
