import SwiftUI
import UniformTypeIdentifiers

/// The settings window's pages, one per sidebar row (see MainWindow). Each is
/// a grouped Form of standard controls.
enum SettingsPage: String, CaseIterable, Identifiable {
    case sound, keys, muting, activity, general

    var id: Self { self }

    var title: String {
        switch self {
        case .sound: "Sound"
        case .keys: "Keys"
        case .muting: "Muting"
        case .activity: "Activity"
        case .general: "General"
        }
    }

    var sidebarSymbol: String {
        switch self {
        case .sound: "speaker.wave.2.fill"
        case .keys: "keyboard.fill"
        case .muting: "speaker.slash.fill"
        case .activity: "chart.bar.fill"
        case .general: "gearshape.fill"
        }
    }

    /// The same families System Settings uses: red for sound, purple for
    /// Focus-like quiet, blue for Screen Time-like stats, gray for the rest.
    var color: Color {
        switch self {
        case .sound: .red
        case .keys: .gray
        case .muting: .indigo
        case .activity: .blue
        case .general: .gray
        }
    }
}

struct SettingsPageView: View {
    let page: SettingsPage
    let state: AppState

    var body: some View {
        Group {
            switch page {
            case .sound: SoundPage(state: state)
            case .keys: KeysPage(state: state)
            case .muting: MutingPage(state: state)
            case .activity: ActivityPage(counts: state.stats.activity)
            case .general: GeneralPage(state: state)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { state.refreshSettingsOnOpen() }
    }
}

/// Shown at the top of a page only when something needs fixing.
private struct AttentionSection: View {
    @ObservedObject var state: AppState

    var body: some View {
        let status = state.status
        if status.needsAttention {
            Section {
                Label {
                    Text(status.title)
                    if let detail = status.detail { pathText(detail) }
                } icon: {
                    Image(systemName: status.symbol)
                        .foregroundStyle(.orange)
                }
                if status == .needsAccess {
                    HStack {
                        Button("Reset…", action: confirmAccessibilityReset)
                        Button(SystemSettingsPage.accessibility.buttonTitle) { Permissions.openSystemSettings() }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    /// Already switched on in System Settings but still not allowed: a stale
    /// entry macOS won't match to this build. Clearing it brings the prompt
    /// back.
    private func confirmAccessibilityReset() {
        let alert = NSAlert()
        alert.messageText = "Reset Accessibility Access?"
        alert.informativeText = "Use this when ThockBox is switched on in System Settings › Privacy & Security › Accessibility but still can't hear keys. ThockBox is removed from that list, then asks to be allowed again."
        alert.addButton(withTitle: "Reset").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Permissions.reset()
    }
}

/// A short title saying what failed, with the reason under it.
@MainActor
private func showError(_ title: String, _ error: Error) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = title
    alert.informativeText = error.localizedDescription
    alert.runModal()
}

// MARK: - Sound

private struct SoundPage: View {
    @ObservedObject var state: AppState
    /// How often Reset Tone was clicked.
    @State private var toneResets = 0

    var body: some View {
        Form {
            AttentionSection(state: state)

            Section {
                Toggle("Play keyboard sounds", isOn: $state.enabled)
            } footer: {
                if let until = state.offUntil {
                    formFooter("Back on \(PlaybackStatus.resumeTime(until, bareTimePrefix: "at ")).")
                        .accessibilityLabel("Back on \(PlaybackStatus.resumeTime(until, bareTimePrefix: "at ", spoken: true)).")
                } else {
                    formFooter("Shortcut: \(state.toggleShortcut.display)")
                        .accessibilityLabel("Shortcut: \(state.toggleShortcut.spoken)")
                }
            }

            Section {
                SwitchSetPicker(state: state)
                Toggle("A different set each day", isOn: $state.newSetEachDay)
                TryItField()
                HStack {
                    Button("Add Your Own…", action: addSwitchSet)
                    let added = state.packs.filter { UserPacks.isUserPack($0) }
                    if !added.isEmpty {
                        Menu("Your Sets") {
                            ForEach(added) { pack in
                                Menu(pack.name) {
                                    Button("Export…") { export(pack) }
                                    Button("Remove…") { remove(pack) }
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } footer: {
                formFooter("Add a Mechvibes pack or a folder of recordings, or drop one on this window.")
            }

            Section {
                Slider(value: $state.volume, in: 0...1) {
                    Text("Volume")
                } minimumValueLabel: {
                    Image(systemName: "speaker.fill")
                } maximumValueLabel: {
                    Image(systemName: "speaker.wave.3.fill")
                }
                .accessibilityValue(SpokenValue.percent(state.volume))
                .sliderHaptics(state.volume, in: 0...1, step: 0.1)
                OutputDevicePicker(state: state)
                Toggle(isOn: $state.spatialAudio) {
                    Text("Spatial audio on headphones")
                    // Otherwise it looks broken: on, and nothing sounds 3D.
                    if state.spatialAudio && state.outputIsSpeaker {
                        Text("Sound is going to speakers now, so keys play in stereo. Connect headphones to hear them around you.")
                    }
                }
                if #available(macOS 14, *), state.spatialAudio {
                    Toggle(isOn: $state.followHeadMovement) {
                        Text("Follow head movement (AirPods)")
                        if state.followHeadMovement && state.motionRefused {
                            pathText("ThockBox can't follow your head. Allow it in System Settings › Privacy & Security › Motion & Fitness.")
                        } else if state.followHeadMovement && state.motionNeedsReopen {
                            Text("Quit and reopen ThockBox to start following your head.")
                        }
                    }
                    if state.followHeadMovement && state.motionRefused {
                        SystemSettingsPage.motion.row
                    } else if state.followHeadMovement && state.motionNeedsReopen {
                        LabeledContent("") {
                            Button("Reopen ThockBox") {
                                Relaunch.now { showError("Couldn't Reopen ThockBox", $0) }
                            }
                        }
                    }
                }
            } footer: {
                formFooter("Each output device keeps its own volume.")
            }

            Section {
                ToneSlider(title: "Brightness", value: $state.toneX, ends: ("Darker", "Brighter"),
                           spoken: SpokenValue.direction(state.toneX, up: "brighter", down: "darker"),
                           resets: toneResets)
                ToneSlider(title: "Pitch", value: $state.toneY, ends: ("Lower", "Higher"),
                           spoken: SpokenValue.direction(state.toneY, up: "higher", down: "lower"),
                           resets: toneResets)
                Slider(value: $state.pitchVariation, in: 0...150) {
                    Text("Variation")
                } minimumValueLabel: {
                    Text("None").toneEnd(.trailing)
                } maximumValueLabel: {
                    Text("More").toneEnd(.leading)
                }
                .accessibilityValue(SpokenValue.percent(state.pitchVariation, of: 150))
                Button("Reset Tone") {
                    toneResets += 1
                    state.toneX = 0
                    state.toneY = 0
                    state.pitchVariation = 60
                    // The button dims as it's pressed and says nothing else.
                    Announcement.say("Tone reset.")
                }
                .disabled(state.toneX == 0 && state.toneY == 0 && state.pitchVariation == 60)
                .frame(maxWidth: .infinity, alignment: .trailing)
            } header: {
                Text("Tone")
            } footer: {
                formFooter("Variation gives each key a slightly different pitch.")
            }

            Section {
                AppPacksList(state: state)
            } header: {
                Text("Sets for Specific Apps")
            } footer: {
                formFooter("These apps play their own set while they're in front.")
            }
        }
        // Dropping a pack or a folder of recordings adds it, like the button.
        .dropDestination(for: URL.self) { urls, _ in
            importSwitchSet(from: urls)
            return true
        }
    }

    private func addSwitchSet() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.audio, .folder]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose a Mechvibes pack folder, a folder of key recordings, or the recordings themselves."
        guard panel.runModal() == .OK else { return }
        importSwitchSet(from: panel.urls)
    }

    private func importSwitchSet(from urls: [URL]) {
        do {
            try state.importSwitchSet(from: urls)
        } catch {
            showError("Couldn't Add the Switch Set", error)
        }
    }

    private func export(_ pack: SoundPack) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UserPacks.exportName(for: pack)
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "\(pack.name) is saved as a folder. Anyone can add it with Add Your Own."
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try UserPacks.export(pack, as: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            showError("Couldn't Export \(pack.name)", error)
        }
    }

    private func remove(_ pack: SoundPack) {
        let alert = NSAlert()
        alert.messageText = "Remove \(pack.name)?"
        alert.informativeText = "Its sounds are moved to the Trash."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try state.removeSwitchSet(pack)
        } catch {
            showError("Couldn't Remove \(pack.name)", error)
        }
    }
}

// MARK: - Keys

private struct KeysPage: View {
    @ObservedObject var state: AppState
    @State private var shortcutRefusal: Recording.Refusal?

    var body: some View {
        Form {
            Section {
                LabeledContent("Turn sounds on or off") {
                    ShortcutRecorder(state: state, refusal: $shortcutRefusal)
                }
                LabeledContent("Next switch set") {
                    ShortcutRecorder(state: state, refusal: $shortcutRefusal,
                                     shortcut: $state.nextSetShortcut, standard: nil, title: "Next switch set")
                }
                LabeledContent("Volume up") {
                    ShortcutRecorder(state: state, refusal: $shortcutRefusal,
                                     shortcut: $state.volumeUpShortcut, standard: nil, title: "Volume up")
                }
                LabeledContent("Volume down") {
                    ShortcutRecorder(state: state, refusal: $shortcutRefusal,
                                     shortcut: $state.volumeDownShortcut, standard: nil, title: "Volume down")
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                if let footer = Recording.footer(refusal: shortcutRefusal?.shown, recording: state.isRecordingShortcut,
                                                 toggle: state.toggleShortcut) {
                    formFooter(footer)
                        .accessibilityLabel(Recording.spokenFooter(refusal: shortcutRefusal?.spoken,
                                                                   recording: state.isRecordingShortcut,
                                                                   toggle: state.toggleShortcut) ?? footer)
                }
            }

            Section {
                Toggle("Modifier keys (⌃ ⌥ ⇧ ⌘)", isOn: Binding(
                    get: { !state.muteModifiers },
                    set: { state.muteModifiers = !$0 }))
                    .accessibilityLabel("Modifier keys: Control, Option, Shift, Command")
                Toggle("Function keys", isOn: $state.functionKeysAudible)
                Toggle("Key releases", isOn: $state.keyReleaseSounds)
                Toggle(isOn: $state.generatedKeySounds) {
                    Text("Keys typed by other apps")
                    Text("From text expanders, password managers and remote control.")
                }
                Toggle("Mouse clicks", isOn: $state.mouseClicks)
                Toggle("Scrolling", isOn: $state.scrollSounds)
            } header: {
                Text("Also Play Sounds For")
            } footer: {
                formFooter("Letters, numbers and other typing keys always play.")
            }

            Section {
                Toggle("Typewriter ding on Return", isOn: $state.returnDing)
                Toggle(isOn: $state.hapticFeedback) {
                    Text("Trackpad tap with each key")
                    if state.hapticFeedback {
                        Text("Needs a Force Touch trackpad.")
                    }
                }
            } header: {
                Text("Extras")
            }
        }
    }
}

// MARK: - Muting

/// Which calendars' events mute: all by default.
private struct CalendarChoice: View {
    @ObservedObject var state: AppState

    private var summary: String {
        CalendarMonitor.summary(state.calendars, ignoring: state.ignoredCalendarIDs)
    }

    var body: some View {
        LabeledContent("Calendars") {
            Menu {
                ForEach(state.calendars) { calendar in
                    Toggle(calendar.account.isEmpty ? calendar.title : "\(calendar.title) (\(calendar.account))",
                           isOn: Binding(
                            get: { !state.ignoredCalendarIDs.contains(calendar.id) },
                            set: { counts in
                                if counts { state.ignoredCalendarIDs.remove(calendar.id) }
                                else { state.ignoredCalendarIDs.insert(calendar.id) }
                            }))
                }
            } label: {
                Text(summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityLabel("Calendars")
            .accessibilityValue(summary)
        }
    }
}

/// A quiet hours time, saved as minutes after midnight, as the date its
/// DatePicker shows.
enum QuietTime {
    /// That hour and minute on `day`, not that long after its midnight: on
    /// the two days a year the clocks change, 22 hours after midnight is
    /// 23:00 or 21:00, and the picker showed that for quiet hours that
    /// start at 22:00. A time the clock skips shows the next one after it,
    /// which is also when quiet hours start that day.
    static func date(_ minutes: Int, on day: Date = Date(), calendar: Calendar = .current) -> Date {
        let midnight = calendar.startOfDay(for: day)
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: midnight)
            ?? midnight.addingTimeInterval(Double(minutes) * 60)
    }
}

private struct MutingPage: View {
    @ObservedObject var state: AppState

    /// Minutes after midnight as a time of day for a DatePicker.
    static func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { QuietTime.date(minutes.wrappedValue) },
            set: { minutes.wrappedValue = AppState.minuteOfDay($0) })
    }

    /// One line for each Mute During option that's on, where it isn't obvious.
    private var muteDuringNote: String? {
        let notes = [
            state.muteDuringMeetings ? "All-day, free, declined and canceled events don't count." : nil,
            ScreenCapture.isAvailable && state.muteWhileSharing ? "Screen sharing includes mirroring and apps that watch the screen." : nil,
            AudioActivityMonitor.isSupported && state.muteWhileMedia ? "If an app keeps its sound open while silent, uncheck it under Playing now." : nil,
            state.muteWhileGaming ? "Games are apps filed under Games or installed by Steam." : nil,
        ].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// The same for Mute When.
    private var muteWhenNote: String? {
        let notes = [
            state.headphonesOnly ? "Speakers include displays and AirPlay. Bluetooth, USB and wired audio still play." : nil,
            state.quietKeyboards.isEmpty ? nil : "While a keyboard you picked is connected, every keyboard is quiet.",
        ].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    var body: some View {
        Form {
            Section {
                if AudioActivityMonitor.isSupported {
                    Toggle("Calls and recordings", isOn: $state.muteDuringCalls)
                }
                Toggle(isOn: $state.muteDuringMeetings) {
                    Text("Calendar events")
                    if state.muteDuringMeetings && state.calendarAccess == .denied {
                        pathText("ThockBox can't see your calendars. Allow it in System Settings › Privacy & Security › Calendars.")
                    }
                }
                if state.muteDuringMeetings && state.calendarAccess == .denied {
                    SystemSettingsPage.calendars.row
                }
                if state.muteDuringMeetings && !state.calendars.isEmpty {
                    CalendarChoice(state: state)
                }
                if ScreenCapture.isAvailable {
                    Toggle("Screen sharing and recording", isOn: $state.muteWhileSharing)
                }
                if AudioActivityMonitor.isSupported {
                    Toggle("Other apps playing sound", isOn: $state.muteWhileMedia)
                    if state.muteWhileMedia {
                        MediaAppsChoice(state: state)
                    }
                }
                Toggle("Games", isOn: $state.muteWhileGaming)
            } header: {
                Text("Mute During")
            } footer: {
                if let note = muteDuringNote {
                    formFooter(note)
                }
            }

            Section {
                Toggle("The screen is locked", isOn: $state.muteWhenLocked)
                Toggle("Quiet hours", isOn: $state.quietHours)
                if state.quietHours {
                    LabeledContent("From") {
                        HStack {
                            DatePicker("From", selection: Self.time($state.quietStart), displayedComponents: .hourAndMinute)
                            Text("to")
                            DatePicker("To", selection: Self.time($state.quietEnd), displayedComponents: .hourAndMinute)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                Toggle("Playing on speakers", isOn: $state.headphonesOnly)
                KeyboardChoice(state: state)
                Picker("No typing for", selection: $state.idleTimeoutMinutes) {
                    Text("Never").tag(0)
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                }
            } header: {
                Text("Mute When")
            } footer: {
                if let note = muteWhenNote {
                    formFooter(note)
                }
            }

            if PlaceMonitor.isAvailable {
                Section {
                    Toggle(isOn: $state.muteByPlace) {
                        Text("Use your location")
                        if state.muteByPlace && !state.locationServicesOn {
                            pathText("Location Services is off for this Mac. Turn it on in System Settings › Privacy & Security › Location Services.")
                        } else if state.muteByPlace && state.locationAccess == .denied {
                            pathText("ThockBox can't use your location. Allow it in System Settings › Privacy & Security › Location Services.")
                        }
                    }
                    if state.muteByPlace && (state.locationAccess == .denied || !state.locationServicesOn) {
                        SystemSettingsPage.location.row
                    }
                    if state.muteByPlace {
                        Picker("These places", selection: $state.playOnlyAtPlaces) {
                            Text("Stay quiet at them").tag(false)
                            Text("Are the only ones that play").tag(true)
                        }
                        PlacesList(state: state)
                    }
                } header: {
                    Text(state.muteByPlace && state.playOnlyAtPlaces ? "Play Only at These Places" : "Mute at These Places")
                } footer: {
                    if state.muteByPlace {
                        formFooter("Add a place while you're there. Your location stays on this Mac, except that adding a place asks Apple for its address to name it.")
                    }
                }
            }

            Section {
                Picker("These apps", selection: $state.playOnlyInListedApps) {
                    Text("Stay quiet in them").tag(false)
                    Text("Are the only ones that play").tag(true)
                }
                MutedAppsList(state: state)
            } header: {
                Text(state.playOnlyInListedApps ? "Play Only in These Apps" : "Mute in These Apps")
            } footer: {
                if state.playOnlyInListedApps {
                    formFooter("Every other app stays quiet.")
                }
            }
        }
        .onDisappear { state.placeProblemSeen() }
    }
}

// MARK: - Activity

struct ActivityPage: View {
    /// Not the store itself: these stop coming while the window is closed.
    @ObservedObject var counts: ActivityCounts

    /// "Monday, Nov 2" for a "2026-11-02" stamp, "today" for today's, or the
    /// stamp if it isn't a day's.
    static func dayName(_ stamp: String, calendar: Calendar = .current, locale: Locale = .current,
                        now: Date = Date(), spoken: Bool = false) -> String {
        // The day at noon, not at its start. Some days have no midnight:
        // the clocks go forward at it in Cairo, Beirut, Havana and
        // Santiago. Such a day wasn't found, and its stamp was shown.
        var stamps = Calendar(identifier: .gregorian)
        stamps.timeZone = calendar.timeZone
        let parts = stamp.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        // Only numbers a stamp can hold are given to the calendar: a
        // history written by hand can hold any at all.
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = stamps.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
        else { return stamp }
        // Not the 30th of February, which a calendar counts on to March.
        let found = stamps.dateComponents([.year, .month, .day], from: date)
        guard found.year == year, found.month == month, found.day == day else { return stamp }
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        // `spoken` is for VoiceOver, which reads "Nov" as it stands.
        return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).month(spoken ? .wide : .abbreviated).day())
    }

    /// Localized typing speed text with proper singular/plural wording.
    static func speedText(_ wpm: Int, locale: Locale = .current) -> String {
        let count = wpm.formatted(.number.locale(locale))
        return wpm == 1 ? "\(count) word per minute" : "\(count) words per minute"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Today") { Text(counts.shown.today.formatted()).monospacedDigit() }
                LabeledContent("All time") { Text(counts.shown.total.formatted()).monospacedDigit() }
                LabeledContent("Typing speed today") {
                    if let wpm = counts.shown.wordsPerMinute {
                        Text(Self.speedText(wpm)).monospacedDigit()
                    } else {
                        Text("Not enough typing yet").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Keystrokes")
            } footer: {
                formFooter("Typing speed counts five keystrokes as a word and leaves out pauses over two seconds. Only counts are kept, never what you type.")
            }

            if counts.shown.today > 0 {
                Section("Today by Hour") {
                    HourlyChart(counts: counts)
                }
            }

            Section("Last 7 Days") {
                if counts.shown.lastWeek().allSatisfy({ $0.count == 0 }) {
                    Text("Nothing yet.")
                        .foregroundStyle(.secondary)
                } else {
                    KeystrokeChart(counts: counts)
                }
            }

            if let best = counts.shown.bestDay {
                Section("Last 30 Days") {
                    LabeledContent("Best day") {
                        let day = Self.dayName(best.date)
                        if day == "today" {
                            Text("\(best.count.formatted()) today").monospacedDigit()
                        } else {
                            Text("\(best.count.formatted()) on \(day)").monospacedDigit()
                                .accessibilityLabel("\(best.count.formatted()) on \(Self.dayName(best.date, spoken: true))")
                        }
                    }
                    if let average = counts.shown.dailyAverage {
                        LabeledContent("Daily average") { Text(average.formatted()).monospacedDigit() }
                    }
                    let streak = counts.shown.streak()
                    if streak >= 2 {
                        LabeledContent("Streak") { Text("\(streak.formatted()) days in a row").monospacedDigit() }
                    }
                }
            }

            Section {
                LabeledContent("Last 30 days") {
                    Button("Export as CSV…") { exportCSV() }
                }
            }
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ThockBox Keystrokes.csv"
        panel.prompt = "Export"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try counts.shown.csv().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            showError("Couldn't Export Daily Counts", error)
        }
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var state: AppState
    @ObservedObject var updater = Updater.shared

    var body: some View {
        Form {
            AttentionSection(state: state)

            Section {
                Toggle("Open at login", isOn: $state.launchAtLogin)
                Picker(selection: $state.dockIconStyle) {
                    ForEach(DockIconStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("App icon")
                }
                Toggle(isOn: $state.notifySetChanges) {
                    Text("Notify when the switch set changes")
                    if state.notifySetChanges && state.notificationsRefused {
                        pathText("ThockBox isn't allowed to show notifications. Allow them in System Settings › Notifications.")
                    } else {
                        Text("When a Focus, Shortcuts, AppleScript, your next-set shortcut or a new day picks a different set.")
                    }
                }
                if state.notifySetChanges && state.notificationsRefused {
                    SystemSettingsPage.notifications.row
                }
            }

            Section("Menu Bar") {
                Toggle(isOn: $state.showMenuBarIcon) {
                    Text("Show in menu bar")
                    if !state.showMenuBarIcon {
                        Text("Open ThockBox from Applications or Spotlight to get back here.")
                    }
                }
                if state.showMenuBarIcon {
                    Picker(selection: $state.iconClickAction) {
                        ForEach(IconClickAction.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Text("Clicking the icon")
                        if state.iconClickAction == .toggleSounds {
                            Text("Control-click opens the menu.")
                        }
                    }
                    Toggle("Show today's keystrokes", isOn: $state.showKeystrokesInMenuBar)
                    Toggle("Show today's typing speed", isOn: $state.showSpeedInMenuBar)
                    Toggle("Dim the icon while sounds are off or muted", isOn: $state.dimIconWhenOff)
                }
            }

            Section {
                Toggle("Check automatically", isOn: $updater.checksAutomatically)
                // An ad-hoc build loses its Accessibility grant with every
                // update, so none installs itself there.
                if !updater.signedAdHoc {
                    Toggle(isOn: $updater.installsAutomatically) {
                        Text("Install updates automatically")
                        Text("Once nobody has used the Mac for five minutes. The menu then says what's new.")
                    }
                    .disabled(!updater.checksAutomatically)
                }
                UpdateStatusView(updater: updater)
                if let notes = updater.availableRelease?.notesPreview {
                    Text(notes)
                        .accessibilityLabel(SpokenValue.path(notes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                }
            } header: {
                Text("Updates")
            } footer: {
                if updater.availableRelease != nil && Updater.isAdHocSigned {
                    formFooter("After updating, macOS may ask you to allow Accessibility access again.")
                }
            }

            Section("Help") {
                LabeledContent("Getting started") {
                    HStack {
                        Button("Welcome") { WelcomeWindow.shared.show() }
                        Button("What's New") { WhatsNewWindow.shared.show() }
                    }
                }
                LabeledContent("Settings") {
                    HStack {
                        Button("Export…", action: exportSettings)
                        Button("Import…", action: importSettings)
                    }
                }
                Link("Troubleshooting", destination: URL(string: "https://github.com/Bruno-Alumn/ThockBox#troubleshooting")!)
                Link("Report a Problem…", destination: ProblemReport.url())
            }
        }
    }

    /// Saves this Mac's settings to bring to another one.
    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ThockBox Settings.plist"
        panel.prompt = "Export"
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            // With what the sets in use are called, for a Mac that lacks one.
            let names = Dictionary(state.packs.map { ($0.id, $0.name) }) { first, _ in first }
            try SettingsTransfer.export(from: .standard, setNames: names, to: url)
        } catch {
            showError("Couldn't Export Settings", error)
        }
    }

    /// Applies an exported file and restarts ThockBox to pick it all up.
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.prompt = "Import"
        // Nothing else asks before the settings here are replaced.
        panel.message = "Choose a settings file exported from ThockBox. Its settings replace the ones on this Mac, and ThockBox restarts."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            // Sets added on the other Mac don't come with its settings. Said
            // before anything changes, while it can still be called off.
            let missing = SettingsTransfer.missingSets(in: data, known: state.packs.map(\.id))
            if !missing.isEmpty {
                let alert = NSAlert()
                alert.messageText = missing.count == 1 ? "A Switch Set Isn't on This Mac" : "Some Switch Sets Aren't on This Mac"
                alert.informativeText = SettingsTransfer.missingSetsNote(missing)
                alert.addButton(withTitle: "Import")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            try SettingsTransfer.importSettings(data, into: .standard)
            Relaunch.now { _ in
                // Still running on the old settings, and nothing said so.
                // The words the updater uses when it can't reopen ThockBox.
                let alert = NSAlert()
                alert.messageText = "Settings Imported"
                alert.informativeText = "Quit and reopen ThockBox to finish."
                alert.runModal()
            }
        } catch {
            showError("Couldn't Import Settings", error)
        }
    }
}

/// A slider with nothing changed in its middle: filled from there, where
/// macOS can, and easy to put back.
struct ToneSlider: View {
    let title: String
    @Binding var value: Float
    let ends: (String, String)
    let spoken: String
    /// Changes when the slider is put back from outside, even from 0 to 0.
    let resets: Int
    @State private var middle = ToneMiddle()

    private var dragged: Binding<Float> {
        Binding { value } set: {
            middle.moved(from: value, to: $0)
            value = $0
        }
    }

    var body: some View {
        slider
            .accessibilityValue(spoken)
            .sliderHaptics(value, in: -1...1, step: 1)
            .onChange(of: resets) { _ in middle.putBack() }
    }

    @ViewBuilder private var slider: some View {
        // Older versions of Xcode, which the tests also build with, don't
        // know of a neutral value.
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Slider(value: dragged, in: -1...1, neutralValue: 0) {
                Text(title)
            } minimumValueLabel: {
                Text(ends.0).toneEnd(.trailing)
            } maximumValueLabel: {
                Text(ends.1).toneEnd(.leading)
            } onEditingChanged: { edit($0) }
        } else {
            plain
        }
        #else
        plain
        #endif
    }

    private var plain: some View {
        Slider(value: dragged, in: -1...1) {
            Text(title)
        } minimumValueLabel: {
            Text(ends.0).toneEnd(.trailing)
        } maximumValueLabel: {
            Text(ends.1).toneEnd(.leading)
        } onEditingChanged: { edit($0) }
    }

    private func edit(_ isEditing: Bool) {
        guard !isEditing else { return }
        value = middle.letGo(at: value)
    }
}

/// Where a Tone slider ends up when it's let go of. Close to the middle,
/// it's meant to be there. Not when it was never further away: an arrow
/// key's small steps would never leave.
struct ToneMiddle {
    /// How far from the middle it's been since it was last let go of.
    private var reach: Float = 0
    /// Where the slider last put it.
    private var last: Float?

    mutating func moved(from old: Float, to new: Float) {
        // Something else put it where it is (Reset Tone): how far away it
        // was before that no longer counts.
        if old != last { reach = 0 }
        reach = max(reach, abs(old), abs(new))
        last = new
    }

    /// Reset Tone: whatever it was moved before, it wasn't let go of.
    mutating func putBack() {
        reach = 0
    }

    mutating func letGo(at value: Float) -> Float {
        defer { reach = 0 }
        return reach >= 0.05 && abs(value) < 0.05 ? 0 : value
    }
}

private extension View {
    /// The words at each end of a Tone slider, in a fixed width so the three
    /// sliders line up, wide enough for "Brighter" under Bold Text too.
    func toneEnd(_ alignment: Alignment) -> some View {
        frame(width: 60, alignment: alignment)
    }
}
