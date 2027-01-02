import SwiftUI

/// Controls used in the settings window that SwiftUI doesn't provide as is.

/// Text that may say where to go in System Settings, with "›" to the eye
/// and commas to VoiceOver.
func pathText(_ text: String) -> Text {
    Text(text).accessibilityLabel(Text(SpokenValue.path(text)))
}

/// Section footer text in the standard footnote style, leading-aligned as
/// in System Settings. A Form sized to its content (as each settings tab
/// is) drops the default footer styling and alignment, so it's set here.
func formFooter(_ text: String) -> some View {
    Text(text)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.leading)
        // Grouped form footers stop at a few lines otherwise, ending in "…".
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
}

/// The switch set pop-up. Choosing one plays a sample of it.
struct SwitchSetPicker: View {
    @ObservedObject var state: AppState

    var body: some View {
        Picker("Switch set", selection: Binding(
            get: { state.currentPack?.id ?? "" },
            set: { state.selectedPackID = $0 }
        )) {
            ForEach(state.packs) { pack in
                Text(pack.name).tag(pack.id)
            }
        }
    }
}

/// A text field to type in and hear the current switch set. Keys typed in
/// ThockBox's own windows play without Accessibility access, so this works
/// before access is granted. What's typed isn't kept.
struct TryItField: View {
    @State private var text = ""

    var body: some View {
        TextField("Try it", text: $text, prompt: Text("Type here to hear it"))
    }
}

/// How the app icon shows that it's pressed.
struct IconPress: Equatable {
    var scale: CGFloat = 1
    var opacity: Double = 1
    /// How it gets there and back; nil is at once.
    var animation: Animation?

    /// It sinks, as a key does. With Reduce Motion on in System Settings ›
    /// Accessibility › Motion nothing moves: it dims instead, at once.
    init(pressed: Bool, reduceMotion: Bool) {
        if reduceMotion {
            opacity = pressed ? 0.75 : 1
        } else {
            scale = pressed ? 0.92 : 1
            animation = .easeOut(duration: 0.08)
        }
    }
}

/// The app icon, pressable like a key: it sinks and plays the current set's
/// space bar on press and release. A small thing for idle clicks.
struct TappableAppIcon: View {
    @ObservedObject var state: AppState
    var size: CGFloat = 64
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = IconPress(pressed: pressed, reduceMotion: reduceMotion)
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
            .scaleEffect(look.scale)
            .opacity(look.opacity)
            .animation(look.animation, value: pressed)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    state.pressAppIcon(down: true)
                }
                .onEnded { _ in
                    pressed = false
                    state.pressAppIcon(down: false)
                })
            .accessibilityHidden(true)
    }
}

/// How long the output takes to play a sound, in milliseconds, for the
/// "Play through" row, kept for a short while. The row is made again
/// whenever any setting changes, which is every tick of a slider drag on
/// the same page, and asking the engine takes ~0.7 ms: more than the app
/// names and icons AppLookup keeps.
final class OutputDelay {
    /// Long enough for a drag; short enough that a delay that changes by
    /// itself (headphones switching to their call mode) soon shows.
    static let keptFor: TimeInterval = 5

    private var found: (output: String, milliseconds: Int, at: TimeInterval)?
    /// How many times the engine was actually asked, for tests.
    private(set) var lookups = 0

    /// `output` names where sound goes now; a different one asks at once.
    func milliseconds(for output: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                      latency: () -> TimeInterval) -> Int {
        if let found, found.output == output, now - found.at < Self.keptFor { return found.milliseconds }
        lookups += 1
        let milliseconds = Int((latency() * 1000).rounded())
        found = (output, milliseconds, now)
        return milliseconds
    }
}

struct OutputDevicePicker: View {
    @ObservedObject var state: AppState
    // Cached: enumerating CoreAudio devices inside body is slow, and body
    // re-runs on every AppState change.
    @State private var devices: [AudioDevices.Device] = []
    @State private var deviceMonitor: SystemAudioListener?
    @State private var delay = OutputDelay()

    var body: some View {
        Picker(selection: Binding(
            get: { state.outputDeviceUID ?? "" },
            set: { state.outputDeviceUID = $0.isEmpty ? nil : $0 }
        )) {
            Text("System Default").tag("")
            ForEach(devices) { device in
                Text(device.name).tag(device.uid)
            }
            // The picked device stays listed while it's unplugged; sound
            // goes to the default until it's back.
            if let uid = state.outputDeviceUID, !devices.contains(where: { $0.uid == uid }) {
                Text("\(state.outputDeviceName ?? "Unknown Device") (Not Connected)").tag(uid)
            }
        } label: {
            Text("Play through")
            if let uid = state.outputDeviceUID, uid == state.unresponsiveOutputUID {
                Text("\(state.outputDeviceName ?? "This device") isn't responding. ThockBox plays through the system output until it does.")
            } else if latencyMs >= 40 {
                Text("Delays sound by about \(latencyMs.formatted()) ms, typical for Bluetooth.")
            }
        }
        .onAppear { startWatching() }
        .onDisappear { stopWatching() }
        // Closing Settings keeps this view alive (isReleasedWhenClosed = false),
        // so stop listening on close and re-arm + refresh on reopen.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if MainWindow.shared.isSettingsWindow(note.object) { stopWatching() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if MainWindow.shared.isSettingsWindow(note.object) { startWatching() }
        }
    }

    private func startWatching() {
        devices = AudioDevices.outputDevices()
        guard deviceMonitor == nil else { return }
        let devicesBinding = $devices
        deviceMonitor = SystemAudioListener.devices {
            devicesBinding.wrappedValue = AudioDevices.outputDevices()
        }
    }

    private func stopWatching() {
        deviceMonitor = nil
    }

    // Bluetooth headphones buffer ~100–250 ms on their own; say so,
    // since it reads as the app lagging.
    private var latencyMs: Int {
        // Asked again when sound goes to another device, and when it starts
        // or stops: a device picked while sounds are off or muted is only
        // given to the engine once they play.
        let output = "\(state.activeOutputUID ?? "") \(state.enabled && !state.isAutomaticallyMuted)"
        return delay.milliseconds(for: output) { state.engine.outputLatency }
    }
}

/// The settings window's update row: current version, check status, and
/// the button that matches it.
struct UpdateStatusView: View {
    @ObservedObject var updater: Updater
    /// Tells VoiceOver how a check asked for here came out.
    var announce: (String) -> Void = Announcement.say

    var body: some View {
        LabeledContent {
            controls
        } label: {
            Text("Version \(AppVersion.current)")
            Text(Self.text(for: updater.status, waitingForQuiet: updater.isWaitingForQuiet))
        }
    }

    /// The line under the version. `waitingForQuiet`: an update found is
    /// one ThockBox installs by itself, later.
    static func text(for status: Updater.Status, waitingForQuiet: Bool) -> String {
        switch status {
        case .idle: "Checks GitHub for new releases."
        case .checking: "Checking…"
        case .upToDate: "You're up to date."
        case .available(let release):
            waitingForQuiet
                ? "Version \(release.version) installs itself once nobody is using the Mac."
                : "Version \(release.version) is available."
        case .downloading: "Downloading…"
        case .installing: "Installing…"
        case .failed(let message), .installFailed(_, let message): message
        }
    }

    /// A check asked for with the button, and its answer told to VoiceOver:
    /// it shows in the line beside the button, where VoiceOver isn't. The
    /// checks ThockBox makes by itself don't come this way and say nothing.
    @MainActor
    static func checkNow(_ updater: Updater, announce: (String) -> Void) async {
        // Pressed again while the first press waits: the same check, and
        // the answer that press will give. Each used to give it again.
        guard !updater.answerIsAwaited else { return }
        updater.answerIsAwaited = true
        defer { updater.answerIsAwaited = false }
        await updater.check(userInitiated: true)
        // One of ThockBox's own may have been under way, and this press
        // started no second one: "Checking…" was all that was said.
        await updater.checkEnded()
        announce(text(for: updater.status, waitingForQuiet: updater.isWaitingForQuiet))
    }

    @ViewBuilder private var controls: some View {
        switch updater.status {
        case .downloading, .installing:
            ProgressView().controlSize(.small)
        case .available(let release):
            HStack {
                Button("Release Notes") { NSWorkspace.shared.open(release.pageURL) }
                Button("Install and Relaunch") { Task { await updater.install(release) } }
                    .buttonStyle(.borderedProminent)
            }
        case .installFailed(let release, _):
            HStack {
                Button("Try Again") { Task { await updater.install(release) } }
                Button("Download from GitHub") { NSWorkspace.shared.open(release.pageURL) }
                    .buttonStyle(.borderedProminent)
            }
        default:
            // The button stays through the check, beside the spinner. It
            // used to give way to it, and took the keyboard's and
            // VoiceOver's place on the page away with it; a press during
            // the check starts no second one.
            HStack {
                if updater.status == .checking { ProgressView().controlSize(.small) }
                Button("Check Now") { Task { await Self.checkNow(updater, announce: announce) } }
            }
        }
    }
}

/// The names and icons of apps in a list, by bundle ID, kept for a short
/// while. A list's rows are made again whenever any setting changes, which
/// is every tick of a slider drag on the same page, and finding an app's
/// name and icon takes ~0.15 ms: Launch Services, its Info.plist, its icon.
final class AppLookup {
    struct App {
        let name: String
        let icon: NSImage
    }

    /// Long enough for a drag; short enough that an app installed, renamed
    /// or removed meanwhile soon shows as it is.
    static let keptFor: TimeInterval = 30

    private var found: [String: (app: App, at: TimeInterval)] = [:]
    /// How many apps were actually looked up, for tests.
    private(set) var lookups = 0

    /// An app that isn't installed shows its bundle ID and a plain app icon.
    func app(_ bundleID: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> App {
        if let hit = found[bundleID], now - hit.at < Self.keptFor { return hit.app }
        lookups += 1
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let app = App(name: url.map(MutedAppsList.appName) ?? bundleID,
                      icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                          ?? NSWorkspace.shared.icon(for: .applicationBundle))
        found[bundleID] = (app, now)
        return app
    }

    /// The apps in order of their names, as the lists show them.
    func byName(_ bundleIDs: [String]) -> [String] {
        bundleIDs.map { (id: $0, name: app($0).name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map(\.id)
    }
}

/// The apps ThockBox stays quiet in: a standard list with + and − below.
struct MutedAppsList: View {
    @ObservedObject var state: AppState
    @State private var selection: Set<String> = []
    @State private var lookup = AppLookup()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            List(lookup.byName(state.mutedApps), id: \.self, selection: $selection) { id in
                let app = lookup.app(id)
                Label {
                    Text(app.name).lineLimit(1)
                } icon: {
                    Image(nsImage: app.icon)
                        .resizable()
                        .frame(width: 16, height: 16)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 110)
            .onDeleteCommand(perform: removeSelection)
            .overlay {
                if state.mutedApps.isEmpty {
                    Text("No Apps").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 4) {
                Button(action: chooseApps) {
                    Image(systemName: "plus").frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .help("Add apps")
                .accessibilityLabel("Add Apps")
                Button(action: removeSelection) {
                    Image(systemName: "minus").frame(width: 20, height: 20).contentShape(Rectangle())
                }
                // An app let go from the menu bar stays selected here.
                .disabled(selection.isDisjoint(with: state.mutedApps))
                .help("Remove the selected apps")
                .accessibilityLabel("Remove Selected Apps")
            }
            .buttonStyle(.borderless)
        }
    }

    /// The app's own name in the user's language: "Safari", never
    /// "Safari.app", even with file extensions shown in Finder.
    static func appName(_ url: URL) -> String {
        let bundle = Bundle(url: url)
        let info = bundle?.localizedInfoDictionary ?? [:]
        let fallback = bundle?.infoDictionary ?? [:]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = (info[key] ?? fallback[key]) as? String, !name.isEmpty { return name }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private func removeSelection() {
        selection.forEach { state.setMuted(false, appID: $0) }
        selection = []
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = state.playOnlyInListedApps ? "Add" : "Mute"
        guard panel.runModal() == .OK else { return }
        panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            .forEach { state.setMuted(true, appID: $0) }
    }
}

/// Click, then press the new shortcut. Esc cancels.
struct ShortcutRecorder: View {
    @ObservedObject var state: AppState
    /// Why the last combination was refused, so the page can say what works.
    @Binding var refusal: Recording.Refusal?
    /// Which shortcut this records; the on/off one unless given.
    var shortcut: Binding<Shortcut?>? = nil
    /// What Reset goes back to; nil means the shortcut can be cleared.
    var standard: Shortcut? = .standard
    /// What VoiceOver calls this recorder; matches its row title.
    var title: String = "Turn sounds on or off"
    /// Tells VoiceOver what a key came to.
    var announce: (String) -> Void = Announcement.say
    @State private var monitor: Any?

    private var value: Binding<Shortcut?> {
        shortcut ?? Binding(get: { state.toggleShortcut }, set: { if let new = $0 { state.toggleShortcut = new } })
    }

    var body: some View {
        HStack(spacing: 6) {
            // Before the recorder, so every recorder on the page stays in one
            // column whether or not it has something to clear.
            if monitor == nil && value.wrappedValue != standard {
                Button {
                    announce(Self.reset(shortcut, to: standard, in: state))
                } label: {
                    Image(systemName: standard == nil ? "xmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(Self.resetHelp(standard?.named(by: state.keyName)).shown)
                .accessibilityLabel(standard == nil ? "Clear Shortcut for \(title)" : "Reset Shortcut for \(title)")
                // After the tip, which a voice is given too: the keys by name.
                .accessibilityHint(Self.resetHelp(standard?.named(by: state.keyName)).spoken)
            }
            Button {
                monitor == nil ? start() : stop()
            } label: {
                Text(monitor == nil ? (value.wrappedValue?.display ?? "None") : "Press keys…")
                    .frame(minWidth: 76)
            }
            .accessibilityLabel(monitor == nil ? title : "Recording \(title)")
            .accessibilityValue(monitor == nil ? (value.wrappedValue?.spoken ?? "None")
                                               : "Press the new keys, or Escape to cancel")
        }
        .onDisappear { stop() }
        // Recording turns the shortcut off; don't leave it off while the
        // user is in another app, where key presses never reach the recorder.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stop()
        }
        // Nor while its window is closed: the view outlives the window, so
        // closing it mid-recording isn't a disappearance, and with another
        // ThockBox window still open the app doesn't leave the front either.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.styleMask.contains(.titled) == true { stop() }
        }
        // Another row started recording: this one is done, or it would go
        // on swallowing every key press in the window.
        .onReceive(state.$recordingShortcut) { owner in
            if owner != title { stop(releasing: false) }
        }
    }

    /// Puts a shortcut back to `standard`, or clears one that has none,
    /// and returns what VoiceOver is told: the button is gone once it's
    /// pressed, and nothing said what it had done. `shortcut` is the one
    /// a recorder is for; nil is the one that turns sounds on or off.
    static func reset(_ shortcut: Binding<Shortcut?>?, to standard: Shortcut?, in state: AppState) -> String {
        guard let standard else {
            shortcut?.wrappedValue = nil
            return "Shortcut cleared."
        }
        // Going back to the standard keys takes them from any other
        // shortcut recorded on them since; two the same would leave that
        // one dead. Which one is said: it wasn't the one asked about.
        var left: [String] = []
        if state.nextSetShortcut == standard {
            state.nextSetShortcut = nil
            left.append("Next switch set")
        }
        if state.volumeUpShortcut == standard {
            state.volumeUpShortcut = nil
            left.append("Volume up")
        }
        if state.volumeDownShortcut == standard {
            state.volumeDownShortcut = nil
            left.append("Volume down")
        }
        // Under the name the layout in use gives its key, which can be
        // another than when ThockBox started.
        let named = standard.named(by: state.keyName)
        if let shortcut { shortcut.wrappedValue = named } else { state.toggleShortcut = named }
        return (["Reset to \(named.spoken)."] + left.map { "\($0) has no shortcut now." }).joined(separator: " ")
    }

    /// What the button that puts a shortcut back says it does, to someone
    /// pointing at it and to VoiceOver.
    static func resetHelp(_ standard: Shortcut?) -> (shown: String, spoken: String) {
        guard let standard else { return ("Clear", "Clear") }
        return ("Reset to \(standard.display)", "Reset to \(standard.spoken)")
    }

    private func start() {
        refusal = nil
        state.recordingShortcut = title
        announce(Recording.startedSpoken)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let outcome = Recording.outcome(of: event, current: value.wrappedValue, taken: state.allShortcuts)
            switch outcome {
            case .cancelled:
                stop()
            case .recorded(let recorded):
                value.wrappedValue = recorded
                stop()
            case .refused(let shown, let spoken):
                NSSound.beep()
                if let shown { refusal = Recording.Refusal(shown: shown, spoken: spoken) }
            case .held:
                break
            }
            if let words = outcome.spoken { announce(words) }
            return nil
        }
    }

    /// `releasing` is false when another row took over the recording.
    private func stop(releasing: Bool = true) {
        guard let monitor else { return } // not recording
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        refusal = nil
        if releasing, state.recordingShortcut == title { state.recordingShortcut = nil }
    }
}

/// Rounds its content's size up to whole points, for a window that takes
/// its size from what's in it (Welcome, What's New).
///
/// Lines of text and controls add up to fractions of a point, which
/// SwiftUI rounds to the screen's pixels: half points on a Retina display,
/// 542.5 say. A window is a whole number of points high, so it can be 542
/// or 543 and never what it was asked to be. An app built with the current
/// macOS SDK then goes from one to the other without end, and macOS stops
/// it: ThockBox quit each time What's New opened. Up, not to the nearest:
/// half a point less would cut into the last line.
struct WholePoints: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// As large as it asks to be, rounded up to whole points (see WholePoints).
    func inWholePoints() -> some View {
        WholePoints { self }
    }
}
