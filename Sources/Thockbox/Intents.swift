import AppIntents

/// Actions for the Shortcuts app, Siri and Spotlight, so ThockBox can follow
/// a Focus or any other automation. They run inside the menu bar app.
/// (`make bundle` generates the metadata Shortcuts reads; see
/// scripts/build_intents_metadata.sh.)

struct SetSoundsIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn ThockBox Sounds On or Off"
    static let description = IntentDescription("Turns keyboard sounds on or off.")

    @Parameter(title: "Sounds", default: true, displayName: Bool.IntentDisplayName(true: "On", false: "Off"))
    var on: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn ThockBox sounds \(\.$on)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        // Off is off until something turns sounds on again, so it also ends
        // a timed off that would have brought them back by itself.
        if on { AppState.shared.enabled = true } else { AppState.shared.turnOff() }
        return .result()
    }
}

struct ToggleSoundsIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle ThockBox Sounds"
    static let description = IntentDescription("Turns keyboard sounds on if they're off, and off if they're on.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        AppState.shared.enabled.toggle()
        return .result(value: AppState.shared.enabled)
    }
}

struct TurnOffForIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Off ThockBox Sounds for a While"
    static let description = IntentDescription("Turns keyboard sounds off, and back on by themselves after the time you choose.")

    @Parameter(title: "Minutes", default: 60, inclusiveRange: (1, 1440))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Turn off ThockBox sounds for \(\.$minutes) min")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppState.shared.turnOff(for: TimeInterval(min(max(minutes, 1), 1440) * 60))
        return .result()
    }
}

struct NextSwitchSetIntent: AppIntent {
    static let title: LocalizedStringResource = "Next ThockBox Switch Set"
    static let description = IntentDescription("Switches ThockBox to the next switch set, and from the last back to the first.")

    @MainActor
    func perform() async throws -> some IntentResult {
        if AppState.shared.packs.isEmpty { AppState.shared.reloadPacks() }
        AppState.shared.switchToNextSet()
        return .result()
    }
}

struct SetSwitchSetIntent: AppIntent {
    static let title: LocalizedStringResource = "Set ThockBox Switch Set"
    static let description = IntentDescription("Chooses which switch set ThockBox plays.")

    @Parameter(title: "Switch Set")
    var switchSet: SwitchSetEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Set the switch set to \(\.$switchSet)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if AppState.shared.packs.isEmpty { AppState.shared.reloadPacks() }
        AppState.shared.selectPackFromElsewhere(switchSet.id)
        return .result()
    }
}

struct SetVolumeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set ThockBox Volume"
    static let description = IntentDescription("Sets the volume of keyboard sounds, from 0 to 100 percent.")

    @Parameter(title: "Volume", inclusiveRange: (0, 100))
    var percent: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set ThockBox volume to \(\.$percent)%")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppState.shared.volume = Float(min(max(percent, 0), 100)) / 100
        return .result()
    }
}

struct GetTypingStatIntent: AppIntent {
    static let title: LocalizedStringResource = "Get ThockBox Typing Stats"
    static let description = IntentDescription("Gets a number from ThockBox's typing stats: keystrokes today or in total, today's typing speed in words per minute, or the days in a row you've typed.")

    @Parameter(title: "Stat", default: .keystrokesToday)
    var stat: TypingStat

    static var parameterSummary: some ParameterSummary {
        Summary("Get ThockBox \(\.$stat)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: stat.value(in: AppState.shared.stats.shown))
    }
}

enum TypingStat: String, AppEnum {
    case keystrokesToday, keystrokesTotal, wordsPerMinute, streak

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Stat"
    static let caseDisplayRepresentations: [TypingStat: DisplayRepresentation] = [
        .keystrokesToday: "Keystrokes Today",
        .keystrokesTotal: "Keystrokes in Total",
        .wordsPerMinute: "Typing Speed Today",
        .streak: "Days in a Row",
    ]

    /// Typing speed is 0 until there's been half a minute of typing today.
    func value(in stats: KeystrokeStats, now: Date = Date()) -> Int {
        switch self {
        case .keystrokesToday: return stats.today
        case .keystrokesTotal: return stats.total
        case .wordsPerMinute: return stats.wordsPerMinute ?? 0
        case .streak: return stats.streak(now: now)
        }
    }
}

/// A Focus filter (System Settings › Focus › Focus Filters): sounds off, or
/// a particular switch set, while that Focus is on. When the Focus ends,
/// macOS runs the filter again with its default values, and ThockBox goes
/// back to how it was before.
struct ThockBoxFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set ThockBox Sounds"
    static let description: IntentDescription? = IntentDescription(
        "Turns keyboard sounds off, or picks a switch set, while this Focus is on.")

    @Parameter(title: "Play Sounds", default: true)
    var soundsOn: Bool

    @Parameter(title: "Switch Set")
    var switchSet: SwitchSetEntity?

    var displayRepresentation: DisplayRepresentation {
        if !soundsOn { return DisplayRepresentation(title: "Sounds off") }
        if let switchSet { return DisplayRepresentation(title: "\(switchSet.name)") }
        return DisplayRepresentation(title: "No change")
    }

    /// How often macOS has run the filter since launch (see `catchUp`).
    @MainActor static var runs = 0

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.runs += 1
        if switchSet != nil, AppState.shared.packs.isEmpty { AppState.shared.reloadPacks() }
        AppState.shared.applyFocusFilter(soundsOn: soundsOn, packID: switchSet?.id)
        return .result()
    }
}

extension ThockBoxFocusFilter {
    /// Asks macOS which filter is in effect now, as ThockBox starts: it
    /// only runs the filter when a Focus changes, and only if ThockBox is
    /// running then. With no Focus on, or one without a ThockBox filter,
    /// the answer is default values or "not found"; both mean none. Any
    /// other failure says nothing either way, and changes nothing.
    /// With `applying` false the answer is only logged (see
    /// AppState.startUp). Tests pass the answer in.
    @MainActor
    static func catchUp(
        applying: Bool = true,
        asking current: @MainActor () async throws -> ThockBoxFocusFilter = { try await ThockBoxFocusFilter.current }
    ) async {
        let runsBefore = runs
        var soundsOn = true
        var packID: String?
        do {
            let filter = try await current()
            soundsOn = filter.soundsOn
            packID = filter.switchSet?.id
        } catch SetFocusFilterIntentError.notFound {
            // Nothing to read: the default values above stand.
        } catch {
            klog.notice("focus filter at launch: couldn't tell (\(String(describing: error), privacy: .public))")
            return
        }
        // A Focus changed while the answer was on its way, and macOS ran
        // the filter: that is the newer word, and this one may be stale.
        guard runs == runsBefore else { return }
        klog.notice("focus filter at launch: \(soundsOn && packID == nil ? "none" : "sounds \(soundsOn ? "on" : "off"), set \(packID ?? "unchanged")", privacy: .public)")
        guard applying else { return }
        AppState.shared.catchUpWithFocusFilter(soundsOn: soundsOn, packID: packID)
    }
}

/// A switch set, as Shortcuts lists and picks it.
struct SwitchSetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Switch Set"
    static let defaultQuery = SwitchSetQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct SwitchSetQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SwitchSetEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [SwitchSetEntity] {
        all()
    }

    @MainActor
    private func all() -> [SwitchSetEntity] {
        if AppState.shared.packs.isEmpty { AppState.shared.reloadPacks() }
        return AppState.shared.packs.map { SwitchSetEntity(id: $0.id, name: $0.name) }
    }
}

/// Ready-made shortcuts: they show up in Spotlight and Siri with no setup.
struct ThockBoxShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ToggleSoundsIntent(),
                    phrases: ["Toggle \(.applicationName) sounds", "Toggle \(.applicationName)"],
                    shortTitle: "Toggle Sounds", systemImageName: "keyboard")
        AppShortcut(intent: SetSwitchSetIntent(),
                    phrases: ["Set the \(.applicationName) switch set", "Change \(.applicationName) switches"],
                    shortTitle: "Set Switch Set", systemImageName: "slider.horizontal.3")
        AppShortcut(intent: NextSwitchSetIntent(),
                    phrases: ["Next \(.applicationName) switch set"],
                    shortTitle: "Next Switch Set", systemImageName: "forward")
        AppShortcut(intent: GetTypingStatIntent(),
                    phrases: ["How much have I typed in \(.applicationName)", "\(.applicationName) typing stats"],
                    shortTitle: "Typing Stats", systemImageName: "chart.bar")
    }
}
