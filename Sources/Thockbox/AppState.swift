import AppKit
import Carbon.HIToolbox
import Combine
import CoreLocation
import CoreAudio
import ServiceManagement

/// Central app state: user settings (persisted to UserDefaults), the audio
/// engine, the key listener, and keystroke stats.
final class AppState: ObservableObject {
    /// Where `shared` keeps its settings. Tests set this before they first
    /// use `shared`: under XCTest the standard defaults are the test
    /// runner's own, read and written by every test run on the Mac.
    static var sharedDefaults = UserDefaults.standard
    static let shared = AppState(defaults: sharedDefaults)

    let engine = SoundEngine()
    let listener = KeyListener()
    /// Bundled switch sets plus any the user added (see UserPacks).
    @Published private(set) var packs: [SoundPack] = []

    // MARK: - Persisted settings

    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "enabled")
            // Turning sounds on by hand ends a timed off.
            if enabled { setOffUntil(nil) }
            // And a Focus that turned them off isn't what keeps them off
            // from then on: see resumeIfDue.
            if enabled, var before = beforeFocus, before.turnedOff, before.turnedBackOn != true {
                before.turnedBackOn = true
                beforeFocus = before
            }
            updateScreenShareWatch()
            if enabled { retryPickedOutput() }
            syncEngineState()
            updateHeadTracking()
        }
    }
    /// When sounds come back after Turn Off For; nil otherwise.
    @Published private(set) var offUntil: Date?
    /// Brings sounds back at `offUntil`. Readable so tests can fire it.
    private(set) var resumeTimer: Timer?

    /// What the Focus filter changed from, to put back when the Focus ends.
    /// Saved, so a relaunch during a Focus still restores it afterwards.
    struct FocusBefore: Codable, Equatable {
        var enabled: Bool
        var packID: String
        /// Whether a Focus turned sounds off; only then are they turned back.
        var turnedOff = false
        /// When a timed off that was running would have ended. The Focus
        /// holds it: see applyFocusFilter.
        var offUntil: Date?
        /// The set a Focus picked, or "" while none has. Only that set is
        /// changed back when the Focus ends: one chosen during the Focus,
        /// by hand or as the new day's set, stays. Nil in what a version
        /// before this one saved, which changed the set back whatever it was.
        var pickedPackID: String?
        /// Whether sounds were turned on again in the middle of the Focus
        /// that turned them off.
        var turnedBackOn: Bool?
    }

    private var beforeFocus: FocusBefore? {
        get {
            defaults.data(forKey: "focusBefore").flatMap { try? JSONDecoder().decode(FocusBefore.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "focusBefore")
        }
    }

    /// Applies a Focus filter. Default values (sounds on, no set) mean the
    /// Focus ended: put back what it changed, where that is still as the
    /// Focus left it (a set chosen or sounds turned on since stay). A
    /// Focus that only picks a set leaves on/off alone, so it doesn't
    /// cancel a timed off or undo turning sounds off by hand. One that
    /// turns sounds off holds a timed off until it ends: left running, its
    /// timer turned sounds on in the middle of the Focus, and the Focus
    /// ending then turned them off for good.
    /// `now` is a parameter so tests can let time pass.
    func applyFocusFilter(soundsOn: Bool, packID: String?, now: Date = Date()) {
        guard !soundsOn || packID != nil else {
            if let before = beforeFocus {
                beforeFocus = nil
                // A Focus that only turned sounds off never changed the set,
                // so it has none to put back. Putting back the one from
                // before undid a set chosen during the Focus, and each
                // morning the new day's set after a night's Focus.
                if before.pickedPackID ?? selectedPackID == selectedPackID {
                    selectPackFromElsewhere(before.packID, preview: false)
                }
                if before.turnedOff { restoreOnOff(before, now: now) }
            }
            return
        }
        var before = beforeFocus ?? FocusBefore(enabled: enabled, packID: selectedPackID, pickedPackID: "")
        if let packID {
            // A set chosen since a Focus last picked one, by hand or as the
            // new day's, is the one to put back after this Focus.
            if let picked = before.pickedPackID, picked != selectedPackID { before.packID = selectedPackID }
            selectPackFromElsewhere(packID, preview: false)
            before.pickedPackID = packID
        }
        if !soundsOn {
            if !before.turnedOff || enabled {
                // On/off as it is now, not as it was when an earlier Focus
                // that only picked a set began: it may have changed since.
                // Nor as before one that turned sounds off, if they were
                // turned on again during it: they stayed off after both.
                before.enabled = enabled
                before.offUntil = offUntil
                // Held from here. Only by the first Focus that turns sounds
                // off: a timed off running when a second one takes over was
                // started during the first, and runs out as resumeIfDue has
                // it. Dropped here, nothing brought back sounds that were
                // off before the Focus.
                setOffUntil(nil)
            }
            before.turnedOff = true
            before.turnedBackOn = nil
            enabled = false
        } else if before.turnedOff {
            // Switched from a Focus that turned sounds off to one that doesn't.
            before.turnedOff = false
            restoreOnOff(before, now: now)
            before.enabled = enabled
            before.offUntil = nil
        }
        beforeFocus = before
    }

    /// The Focus filter macOS says is in effect as ThockBox starts, with
    /// default values when none is. A Focus that began or ended while
    /// ThockBox wasn't running told nobody: sounds stayed on through a
    /// Focus that turns them off, or stayed off after one had ended, and
    /// what was saved from before it was put back at the end of some later
    /// Focus. A filter already applied before ThockBox quit is left as it
    /// is, so starting again doesn't undo what was changed by hand since.
    func catchUpWithFocusFilter(soundsOn: Bool, packID: String?, now: Date = Date()) {
        let filters = !soundsOn || packID != nil
        if filters, let before = beforeFocus, before.turnedOff == !soundsOn,
           packID == nil || packID == before.pickedPackID { return }
        applyFocusFilter(soundsOn: soundsOn, packID: packID, now: now)
    }

    /// On or off as it was before a Focus turned sounds off. A timed off
    /// from before it carries on if there's time left, and is over if not.
    private func restoreOnOff(_ before: FocusBefore, now: Date) {
        // Sounds turned on during the Focus, by hand or a shortcut, stay
        // on. They were turned off again if they had been off before it,
        // and until its time if a timed off was being held, though turning
        // sounds on ends a timed off everywhere else.
        guard !enabled else { return }
        // A Turn Off For started during the Focus runs to its own time,
        // as the menu says. (One from before the Focus was held, so one
        // running now is from during it.) With sounds on before the
        // Focus, they used to come on as it ended and the time was
        // dropped, though it carried on if sounds had been off before.
        if let offUntil {
            if now >= offUntil { enabled = true }
            return
        }
        guard !before.enabled, let until = before.offUntil else {
            enabled = before.enabled
            return
        }
        if until > now {
            enabled = false
            setOffUntil(until)
        } else {
            enabled = true
        }
    }

    /// Turns sounds off and back on by themselves after `duration`, even
    /// across a relaunch. Turning them on sooner cancels it.
    func turnOff(for duration: TimeInterval, now: Date = Date()) {
        enabled = false
        setOffUntil(now.addingTimeInterval(duration))
        // It takes the place of an earlier one a Focus is holding (see
        // applyFocusFilter), as it would with no Focus on. Left held, the
        // earlier one's time came back when the Focus ended.
        if var before = beforeFocus, before.turnedOff, before.offUntil != nil {
            before.offUntil = offUntil
            beforeFocus = before
        }
    }

    /// Turns sounds off until they're turned on again, which is what "off"
    /// from a script or a shortcut means. A timed off that was running
    /// would otherwise turn them back on by itself.
    func turnOff() {
        enabled = false
        setOffUntil(nil)
        // So would one a Focus is holding (see applyFocusFilter), once the
        // Focus ended and it started again.
        if var before = beforeFocus, before.offUntil != nil {
            before.offUntil = nil
            beforeFocus = before
        }
    }

    /// Seconds until the next 8 am, for Turn Off For › Until 8 AM.
    static func untilMorning(from now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        let morning = calendar.nextDate(after: now, matching: DateComponents(hour: 8, minute: 0),
                                        matchingPolicy: .nextTime) ?? now.addingTimeInterval(12 * 3600)
        return morning.timeIntervalSince(now)
    }

    private func setOffUntil(_ date: Date?) {
        if offUntil != date { offUntil = date }
        defaults.set(date, forKey: "offUntil")
        startResumeTimer()
    }

    /// Waits for `offUntil`, counted from where the clock is now.
    private func startResumeTimer() {
        resumeTimer?.invalidate()
        resumeTimer = nil
        guard let offUntil else { return }
        let timer = Timer(fire: offUntil, interval: 0, repeats: false) { [weak self] _ in
            self?.resumeIfDue()
        }
        RunLoop.main.add(timer, forMode: .common)
        resumeTimer = timer
    }

    /// Internal so tests can pass a time. Run by the timer, on wake and
    /// whenever the menu or Settings opens. The timer counts time awake, not
    /// the clock: a sleep pushes it back by as long as it lasted, and once
    /// the clock is set back it fires early. So while the time hasn't come,
    /// the wait starts again from the clock. Asking the timer whether it's
    /// still running doesn't work here: it is, while its own block runs, so
    /// one that fired early was never started again.
    func resumeIfDue(now: Date = Date()) {
        guard let offUntil else { return }
        guard now >= offUntil else { return startResumeTimer() }
        if var before = beforeFocus, before.turnedOff, before.turnedBackOn != true {
            // A Focus is keeping sounds off, and this timed off was
            // started during it (one from before is held by the Focus: see
            // applyFocusFilter). Sounds come back when the Focus ends, not
            // in the middle of it, and not off for good because that's how
            // the Focus found them. Not so once they were turned back on
            // during the Focus: a timed off chosen after that is all that
            // keeps them off, and the menu says when it ends.
            before.enabled = true
            beforeFocus = before
            setOffUntil(nil)
        } else {
            enabled = true
        }
    }

    /// The clock or the time zone was changed. Quiet hours, the day's
    /// counts, calendar events and a timed off all go by the clock. The last
    /// was left out: after Turn Off For › 1 Hour, with the clock then set two hours
    /// ahead, sounds stayed off under "Sounds off until" a time already
    /// past, until the timer had counted its hour out or the menu was
    /// opened. `now` is a parameter so tests can move the clock.
    func clockChanged(now: Date = Date()) {
        updateQuietTimer(now: now)
        idleMode.clamp(to: now)
        lookForIdling(now: now)
        stats.rollOver(now: now)
        resumeIfDue(now: now)
        // Set back, Play Anyway was chosen no later than now: it would hold
        // through every meeting until the clock was there again.
        if let chosen = playingThroughMeetingSince, chosen > now { playingThroughMeetingSince = now }
        calendarMonitor?.clockChanged(now: now)
    }
    @Published var volume: Float {
        didSet {
            defaults.set(volume, forKey: "volume")
            engine.volume = volume
            if let device = activeOutputUID {
                volumeByDevice[device] = volume
                defaults.set(volumeByDevice, forKey: "volumeByDevice")
            }
            if !quietVolumeChange { scheduleSample() }
        }
    }
    @Published var selectedPackID: String {
        didSet {
            defaults.set(selectedPackID, forKey: "pack")
            applyPack(notify: oldValue != selectedPackID && !silentPackChange)
        }
    }
    private var silentPackChange = false
    /// Notify when Shortcuts or AppleScript changes the switch set.
    @Published var notifySetChanges: Bool {
        didSet {
            defaults.set(notifySetChanges, forKey: "notifySetChanges")
            askToNotify()
        }
    }
    /// Tests turn this off: notifications need a signed app bundle.
    var postsNotifications = true
    /// Notifications are turned off for ThockBox in System Settings, so
    /// the switch above does nothing; Settings says so under it. Only
    /// looked at while that switch is on.
    @Published private(set) var notificationsRefused = false

    /// Asks for permission to notify if macOS hasn't asked yet, and notes
    /// a refusal. Also run at launch: settings imported with the switch on
    /// never went through its didSet, so on a Mac that hadn't asked,
    /// nothing asked and no notification ever showed.
    private func askToNotify() {
        guard notifySetChanges, postsNotifications else { return setNotificationsRefused(false) }
        SetChangeNotifier.requestPermission { [weak self] in self?.setNotificationsRefused($0) }
    }

    /// Picks up notifications turned off or on in System Settings since.
    private func refreshNotificationAccess() {
        guard notifySetChanges, postsNotifications else { return }
        SetChangeNotifier.checkRefused { [weak self] in self?.setNotificationsRefused($0) }
    }

    private func setNotificationsRefused(_ refused: Bool) {
        // Only a real change is published: this also runs as the menu
        // opens, and a change then closes it again (see refreshPacks).
        guard notificationsRefused != refused else { return }
        notificationsRefused = refused
        klog.notice("notifications refused: \(refused, privacy: .public)")
    }
    @Published var toneX: Float {
        didSet {
            defaults.set(toneX, forKey: "toneX")
            engine.setTone(x: toneX, y: toneY)
            if toneX != oldValue { scheduleSample() }
        }
    }
    @Published var toneY: Float {
        didSet {
            defaults.set(toneY, forKey: "toneY")
            engine.setTone(x: toneX, y: toneY)
            // As it is: moved up a little, a key that also varies can come
            // out lower than the one before.
            if toneY != oldValue { scheduleSample(varied: false) }
        }
    }
    @Published var pitchVariation: Float {
        didSet {
            defaults.set(pitchVariation, forKey: "pitchVariation")
            engine.pitchVariationCents = pitchVariation
            // How far keys differ takes a few of them to hear.
            if pitchVariation != oldValue { scheduleSample(keys: 4) }
        }
    }
    @Published var muteModifiers: Bool {
        didSet { defaults.set(muteModifiers, forKey: "muteModifiers") }
    }
    @Published var functionKeysAudible: Bool {
        didSet { defaults.set(functionKeysAudible, forKey: "functionKeysAudible") }
    }
    @Published var returnDing: Bool {
        didSet {
            defaults.set(returnDing, forKey: "returnDing")
            if returnDing && oldValue != returnDing { engine.playExtra(named: "ding") }
        }
    }
    /// The softer sound of a key coming back up; some prefer only the press.
    @Published var keyReleaseSounds: Bool {
        didSet { defaults.set(keyReleaseSounds, forKey: "keyReleaseSounds") }
    }
    /// Keys another app types (text expanders, password managers, remote
    /// control). Off drops them before they play or count.
    @Published var generatedKeySounds: Bool {
        didSet {
            defaults.set(generatedKeySounds, forKey: "generatedKeySounds")
            listener.ignoresGeneratedKeys = !generatedKeySounds
        }
    }
    @Published var mouseClicks: Bool {
        didSet {
            defaults.set(mouseClicks, forKey: "mouseClicks")
            listener.listensToMouse = mouseClicks
            if mouseClicks && oldValue != mouseClicks {
                engine.playExtra(named: "click_down", gain: 0.9)
            }
        }
    }
    /// A soft tick per notch of scrolling, plus a trackpad tap when
    /// hapticFeedback is on.
    @Published var scrollSounds: Bool {
        didSet {
            defaults.set(scrollSounds, forKey: "scrollSounds")
            listener.listensToScroll = scrollSounds
        }
    }
    @Published var hapticFeedback: Bool {
        didSet { defaults.set(hapticFeedback, forKey: "hapticFeedback") }
    }
    /// Keys placed around you in 3D, on headphones only.
    @Published var spatialAudio: Bool {
        didSet {
            defaults.set(spatialAudio, forKey: "spatialAudio")
            updateSpatial()
        }
    }
    /// With spatial audio, keep keys in place as the head turns (AirPods and
    /// other headphones that report head movement).
    @Published var followHeadMovement: Bool {
        didSet {
            defaults.set(followHeadMovement, forKey: "followHeadMovement")
            refreshMotionAccess()
            updateSpatial()
            if followHeadMovement { engine.spatialIsWanted() }
        }
    }
    /// Hidden, ThockBox keeps running; opening it again from Finder or
    /// Spotlight shows the settings window. macOS also turns this off when
    /// the icon is ⌘-dragged out of the menu bar.
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") }
    }
    @Published var iconClickAction: IconClickAction {
        didSet { defaults.set(iconClickAction.rawValue, forKey: "iconClickAction") }
    }
    /// The menu bar icon is drawn fainter while keys make no sound.
    @Published var dimIconWhenOff: Bool {
        didSet { defaults.set(dimIconWhenOff, forKey: "dimIconWhenOff") }
    }
    /// Today's keystrokes next to the menu bar icon.
    @Published var showKeystrokesInMenuBar: Bool {
        didSet { defaults.set(showKeystrokesInMenuBar, forKey: "showKeystrokesInMenuBar") }
    }
    /// Today's typing speed next to the menu bar icon, once there is one.
    @Published var showSpeedInMenuBar: Bool {
        didSet { defaults.set(showSpeedInMenuBar, forKey: "showSpeedInMenuBar") }
    }
    @Published var dockIconStyle: DockIconStyle {
        didSet { defaults.set(dockIconStyle.rawValue, forKey: "dockIconStyle") }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            guard !reconcilingLoginItem else { return }
            updateLoginItem()
        }
    }
    /// Quiet while another app plays sound: music, a video, a game.
    @Published var muteWhileMedia: Bool {
        didSet {
            defaults.set(muteWhileMedia, forKey: "muteWhileMedia")
            updateMediaMonitor()
        }
    }
    /// Quiet while the screen is shared or recorded (a call, QuickTime).
    @Published var muteWhileSharing: Bool {
        didSet {
            defaults.set(muteWhileSharing, forKey: "muteWhileSharing")
            updateScreenShareWatch()
        }
    }
    /// Quiet while a game is in front.
    @Published var muteWhileGaming: Bool {
        didSet {
            defaults.set(muteWhileGaming, forKey: "muteWhileGaming")
            updateAutomaticMute()
        }
    }
    /// Quiet during calendar events (meetings), once Calendars access is
    /// allowed.
    @Published var muteDuringMeetings: Bool {
        didSet {
            defaults.set(muteDuringMeetings, forKey: "muteDuringMeetings")
            updateCalendarMonitor()
        }
    }
    /// Mute (or play only) at the places in `places`, using Location
    /// Services. Off by default; nothing about location runs while it's off.
    @Published var muteByPlace: Bool {
        didSet {
            defaults.set(muteByPlace, forKey: "muteByPlace")
            updatePlaceMonitor()
        }
    }
    @Published var places: [Place] {
        didSet {
            defaults.set(try? JSONEncoder().encode(places), forKey: "places")
            placeMonitor?.watch(places)
            updateAutomaticMute()
        }
    }
    /// The places are the only ones where sounds play, instead of where
    /// they're muted.
    @Published var playOnlyAtPlaces: Bool {
        didSet {
            defaults.set(playOnlyAtPlaces, forKey: "playOnlyAtPlaces")
            updateAutomaticMute()
        }
    }
    @Published var muteWhenLocked: Bool {
        didSet {
            defaults.set(muteWhenLocked, forKey: "muteWhenLocked")
            updateAutomaticMute()
        }
    }
    @Published var muteDuringCalls: Bool {
        didSet {
            defaults.set(muteDuringCalls, forKey: "muteDuringCalls")
            updateMicrophoneMonitor()
            updateAutomaticMute()
        }
    }
    /// Bundle IDs of apps that ThockBox stays quiet in while they're in front.
    @Published var mutedApps: [String] {
        didSet {
            defaults.set(mutedApps, forKey: "mutedApps")
            updateAutomaticMute()
        }
    }
    /// Turns the app list around: play only while one of those apps is in
    /// front, and stay quiet everywhere else.
    @Published var playOnlyInListedApps: Bool {
        didSet {
            defaults.set(playOnlyInListedApps, forKey: "playOnlyInListedApps")
            updateAutomaticMute()
        }
    }

    /// Whether the app list keeps `appID` quiet, whichever way it's used.
    func listMutes(_ appID: String) -> Bool {
        mutedApps.contains(appID) != playOnlyInListedApps
    }
    @Published var toggleShortcut: Shortcut {
        didSet {
            defaults.set(try? JSONEncoder().encode(toggleShortcut), forKey: "toggleShortcut")
            registerHotKey()
        }
    }
    /// Switches to the next switch set from anywhere; none by default.
    @Published var nextSetShortcut: Shortcut? {
        didSet {
            defaults.set(nextSetShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "nextSetShortcut")
            registerHotKey()
        }
    }
    private var nextSetHotKey: GlobalHotKey?
    /// Turn the volume up or down a step from anywhere; none by default.
    @Published var volumeUpShortcut: Shortcut? {
        didSet {
            defaults.set(volumeUpShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "volumeUpShortcut")
            registerHotKey()
        }
    }
    @Published var volumeDownShortcut: Shortcut? {
        didSet {
            defaults.set(volumeDownShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "volumeDownShortcut")
            registerHotKey()
        }
    }
    private var volumeHotKeys: [GlobalHotKey] = []

    /// What the keyboard layout in use calls a key. Tests give their own:
    /// a layout can't be changed on cue.
    var keyName: Shortcut.KeyName

    /// Hears that another keyboard layout was chosen.
    private(set) var layoutObserver: ImmediateObserver?

    /// The keyboard layout changed (and by tests): each shortcut is shown
    /// under the name the layout now gives its key. By the name, not the
    /// shortcut: the same keys are the same shortcut whatever they're
    /// called, and nothing is published for a name that stays.
    func keyboardLayoutChanged() {
        let names = allShortcuts.map(\.key)
        let toggle = toggleShortcut.named(by: keyName)
        if toggle.key != toggleShortcut.key { toggleShortcut = toggle }
        if let next = nextSetShortcut?.named(by: keyName), next.key != nextSetShortcut?.key { nextSetShortcut = next }
        if let up = volumeUpShortcut?.named(by: keyName), up.key != volumeUpShortcut?.key { volumeUpShortcut = up }
        if let down = volumeDownShortcut?.named(by: keyName), down.key != volumeDownShortcut?.key { volumeDownShortcut = down }
        // The usual keys have a name too, which the Reset button gives
        // for what it goes back to. With none of the shortcuts in use
        // renamed, nothing was published, and it went on giving the name
        // of the layout before.
        let usual = Shortcut.standard.named(by: keyName).key
        let renamed = usual != usualKey
        usualKey = usual
        if renamed, allShortcuts.map(\.key) == names { objectWillChange.send() }
    }

    /// What the layout last called the usual shortcut's key.
    private var usualKey = ""

    /// Every shortcut in use, so the recorder can refuse duplicates.
    var allShortcuts: [Shortcut] {
        [toggleShortcut] + [nextSetShortcut, volumeUpShortcut, volumeDownShortcut].compactMap { $0 }
    }

    /// One volume step, as the volume shortcuts take. A step down stops at 5%
    /// so a press never silences it outright (the on/off shortcut does that),
    /// and leaves alone a volume the slider already set lower than that:
    /// volume down used to bring 0% up to 5%.
    func stepVolume(by step: Float) {
        let stepped = min(1, max(0.05, ((volume + step) * 20).rounded() / 20))
        volume = step < 0 ? min(volume, stepped) : stepped
    }

    /// A different set each day: the next one in the list on the first
    /// launch or wake of a new day.
    @Published var newSetEachDay: Bool {
        didSet {
            defaults.set(newSetEachDay, forKey: "newSetEachDay")
            // Starting now counts as today's set; the change comes tomorrow.
            if newSetEachDay { defaults.set(KeystrokeStats.dayStamp(Date()), forKey: "setDay") }
        }
    }

    /// Internal so tests can pass a time.
    func rotateSetIfNewDay(now: Date = Date()) {
        guard newSetEachDay else { return }
        let today = KeystrokeStats.dayStamp(now)
        let last = defaults.string(forKey: "setDay")
        guard last != today else { return }
        // The date can also go back a day or two (flying west, the clock set
        // back). That day had its set already, and so has the one the date
        // then comes back to: keep the set and the day it was chosen on.
        // Further back than time zones reach, the clock was wrong before.
        if let last, today < last, last <= KeystrokeStats.dayStamp(now.addingTimeInterval(2 * 86_400)) { return }
        defaults.set(today, forKey: "setDay")
        // A set a Focus picked plays until the Focus ends, and then the
        // day's does. Going on from the Focus's, a Focus that's on every
        // midnight gave every day the same set.
        if var before = beforeFocus, before.pickedPackID == selectedPackID {
            if let next = packID(after: before.packID) ?? packID(after: currentPack?.id) {
                before.packID = next
                beforeFocus = before
            }
            return
        }
        // Nobody asked for this change just now: no sample click at midnight.
        switchToNextSet(preview: false)
    }

    /// The set after the selected one, wrapping around, as the shortcut picks.
    func switchToNextSet(preview: Bool = true) {
        guard let next = packID(after: currentPack?.id) else { return }
        selectPackFromElsewhere(next, preview: preview)
    }

    private func packID(after id: String?) -> String? {
        guard let index = packs.firstIndex(where: { $0.id == id }), packs.count > 1 else { return nil }
        return packs[(index + 1) % packs.count].id
    }

    /// Set while Settings records a new shortcut, so pressing the current
    /// one there doesn't also toggle sounds.
    var isRecordingShortcut: Bool { recordingShortcut != nil }
    /// Which shortcut is being recorded (its row's title). Only one at a
    /// time: starting another row's recorder ends this one.
    @Published var recordingShortcut: String? {
        didSet { registerHotKey() }
    }
    /// The shortcut as a system hotkey. While it's nil (recording, or macOS
    /// refused the combination), the key monitor matches it instead.
    private var hotKey: GlobalHotKey?
    /// Set by startUp; tests that never start the app use the key monitor.
    private var hotKeyCentre: HotKeyCentre?
    /// Whether the shortcut is a system hotkey right now (for tests).
    var usesSystemHotKey: Bool { hotKey != nil }
    /// How many of the optional shortcuts are system hotkeys (for tests).
    var optionalHotKeyCount: Int { volumeHotKeys.count + (nextSetHotKey == nil ? 0 : 1) }

    /// Internal so tests can turn hotkeys on without starting the app, from
    /// a centre of their own.
    func startHotKeys(from centre: HotKeyCentre) {
        hotKeyCentre = centre
        registerHotKey()
    }

    private func registerHotKey() {
        hotKey = nil
        nextSetHotKey = nil
        volumeHotKeys = []
        guard let hotKeyCentre else { return }
        // The health-check copy (launch_check.sh) mustn't take the key from
        // the real app.
        guard !isRecordingShortcut, !CommandLine.arguments.contains("--health-check") else { return }
        // A shortcut saved before the stricter rule (⌥K, ⌘⇧S) stays with the
        // key monitor, which only listens: as a system hotkey it would stop
        // reaching every app. Only this one is left out: the others below
        // have no key monitor to fall back on, and used to stay dead.
        if Shortcut.isAllowed(toggleShortcut.flags) {
            hotKey = GlobalHotKey(toggleShortcut, from: hotKeyCentre) { [weak self] in
                guard let self else { return }
                enabled.toggle()
                // The key-ups still reach the monitors; don't let them play.
                suppressReleasesAfterShortcut()
            }
            if hotKey == nil { klog.error("couldn't register \(self.toggleShortcut.display, privacy: .public) as a hotkey") }
        }
        // The optional shortcuts (volume, next set) are only ever system
        // hotkeys: the recorder only accepts ones that meet the stricter rule.
        for (id, shortcut, step) in [(UInt32(3), volumeUpShortcut, Float(0.1)), (UInt32(4), volumeDownShortcut, Float(-0.1))] {
            guard let shortcut, shortcut != toggleShortcut else { continue }
            if let key = GlobalHotKey(shortcut, id: id, from: hotKeyCentre, action: { [weak self] in
                guard let self else { return }
                stepVolume(by: step)
                suppressReleasesAfterShortcut(shortcut)
            }) {
                volumeHotKeys.append(key)
            }
        }
        if let next = nextSetShortcut, next != toggleShortcut {
            nextSetHotKey = GlobalHotKey(next, id: 2, from: hotKeyCentre) { [weak self] in
                guard let self else { return }
                switchToNextSet()
                suppressReleasesAfterShortcut(next)
            }
        }
    }
    /// Stay quiet unless the sound goes into headphones, for offices and
    /// shared rooms.
    @Published var headphonesOnly: Bool {
        didSet {
            defaults.set(headphonesOnly, forKey: "headphonesOnly")
            updateAutomaticMute()
        }
    }
    /// Keyboards ThockBox is quiet for while one of them is connected, by
    /// name: ones that click by themselves. None until they're picked.
    @Published var quietKeyboards: Set<String> {
        didSet {
            defaults.set(quietKeyboards.sorted(), forKey: "quietKeyboards")
            watchKeyboards()
        }
    }
    /// The idle timeouts Settings offers, in minutes (0 is never).
    static let idleTimeoutChoices = [0, 1, 5, 15, 30, 60]

    /// The offered timeout closest to `minutes`, for values from scripts.
    static func nearestIdleTimeout(_ minutes: Int) -> Int {
        // Within a day first: the distance to a number near Int.min overflows.
        let minutes = min(max(minutes, 0), 24 * 60)
        return idleTimeoutChoices.min { abs($0 - minutes) < abs($1 - minutes) } ?? 0
    }

    /// Quiet every day between two times, in minutes after midnight; the
    /// span can cross midnight (22:00 to 08:00).
    @Published var quietHours: Bool {
        didSet { defaults.set(quietHours, forKey: "quietHours"); updateQuietTimer() }
    }
    @Published var quietStart: Int {
        didSet { defaults.set(quietStart, forKey: "quietStart"); updateQuietTimer() }
    }
    @Published var quietEnd: Int {
        didSet { defaults.set(quietEnd, forKey: "quietEnd"); updateQuietTimer() }
    }
    /// Checks again when quiet hours next start or end. Readable so tests
    /// can see when that is.
    private(set) var quietTimer: Timer?

    static func isQuiet(minute: Int, start: Int, end: Int) -> Bool {
        if start == end { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    /// `calendar` is a parameter so tests can pick the time zone.
    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The minute of the day quiet hours go by: the one on the clock, but
    /// for the hour the clock shows twice when it goes back. The second
    /// time round stays at the minute before the change, so quiet hours
    /// that began or ended in that hour did so once. Going by the clock
    /// alone, quiet hours until 01:30 muted again from 01:00 to 01:30 half
    /// an hour after they were over, and ones from 01:30 let sounds back in
    /// for as long.
    static func quietMinute(_ date: Date, calendar: Calendar = .current) -> Int {
        let zone = calendar.timeZone
        let offset = zone.secondsFromGMT(for: date)
        // Three hours cover any change of the clocks (most are one hour).
        let earlier = date.addingTimeInterval(-3 * 3600)
        let gained = zone.secondsFromGMT(for: earlier) - offset
        if gained > 0, let change = zone.nextDaylightSavingTimeTransition(after: earlier),
           change <= date, date < change.addingTimeInterval(TimeInterval(gained)) {
            return minuteOfDay(change.addingTimeInterval(-1), calendar: calendar)
        }
        // The clock's minute, worked out from the offset just read: a key
        // pressed while muted asks this, and the calendar takes twice as
        // long to say the same (~0.35 µs against ~0.2 for all of this).
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + offset
        return (seconds % 86_400 + 86_400) % 86_400 / 60
    }

    /// When quiet hours next start or end after `now`, whichever comes
    /// first; nil when they never do (the two times are the same). A time
    /// the clock skips counts as the next one that exists. Apart from the
    /// timer, and with the calendar a parameter, so tests can ask.
    static func nextQuietChange(after now: Date, start: Int, end: Int, calendar: Calendar = .current) -> Date? {
        guard start != end else { return nil }
        return [start, end].compactMap { minute in
            calendar.nextDate(after: now, matching: DateComponents(hour: minute / 60, minute: minute % 60),
                              matchingPolicy: .nextTime)
        }.min()
    }

    /// Re-checks at the next start or end, so the mute begins and ends on time.
    private func updateQuietTimer(now: Date = Date()) {
        quietTimer?.invalidate()
        quietTimer = nil
        updateAutomaticMute(now: now)
        guard quietHours, let next = Self.nextQuietChange(after: now, start: quietStart, end: quietEnd) else { return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            self?.updateQuietTimer()
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        quietTimer = timer
    }

    @Published var idleTimeoutMinutes: Int {
        didSet {
            defaults.set(idleTimeoutMinutes, forKey: "idleTimeoutMinutes")
            idleMode.recordActivity()
            updateIdleTimer()
            updateAutomaticMute()
        }
    }
    private var reconcilingLoginItem = false
    @Published var outputDeviceUID: String? {
        didSet {
            defaults.set(outputDeviceUID, forKey: "outputDeviceUID")
            if unresponsiveOutputUID != nil, unresponsiveOutputUID != outputDeviceUID {
                unresponsiveOutputUID = nil
            }
            // Kept so Settings can still name the device while it's unplugged.
            if let uid = outputDeviceUID,
               let device = listOutputs().first(where: { $0.uid == uid }) {
                defaults.set(device.name, forKey: "outputDeviceName")
            }
            // Point the engine first: outputRouteChanged() then sees it's
            // already there instead of restarting the engine a second time.
            applyOutputDevice()
            outputRouteChanged()
        }
    }
    /// The picked device's name as last seen connected.
    var outputDeviceName: String? { defaults.string(forKey: "outputDeviceName") }
    /// A picker change made while sounds are off or automatically muted is
    /// applied on resume; otherwise System Default could keep the old device.
    private var outputChangedWhileDisabled = false

    // MARK: - Stats

    let stats: StatsStore

    @Published private(set) var accessibilityTrusted = Permissions.isTrusted
    /// Checked when the menu or settings window opens; see SecureInput.
    @Published private(set) var secureInputApp: String?
    /// Why sounds are automatically muted right now, if they are.
    @Published private(set) var automaticMute: AutomaticMute? {
        didSet { isAutomaticallyMuted = automaticMute != nil }
    }
    /// A plain copy of "automaticMute != nil": every key press asks, and a
    /// stored Bool is far cheaper to read than a @Published value.
    private(set) var isAutomaticallyMuted = false
    /// Another app is recording (only tracked while muteDuringCalls is on).
    @Published private(set) var microphoneInUse = false
    /// Another app is playing sound (only tracked while muteWhileMedia is on).
    @Published private(set) var mediaPlaying = false
    /// The other apps holding sound output now (bundle IDs), while
    /// muteWhileMedia is on.
    @Published private(set) var playingApps: Set<String> = []
    /// The playing app's name when it's the only one that counts.
    private var mediaAppName: String?
    /// Apps whose sound doesn't count, for ones that keep audio open while
    /// silent (call apps, a browser after a video).
    @Published var ignoredMediaApps: Set<String> {
        didSet {
            defaults.set(Array(ignoredMediaApps), forKey: "ignoredMediaApps")
            setPlayingApps(playingApps)
        }
    }
    /// A calendar event is on (only tracked while muteDuringMeetings is on).
    @Published private(set) var inCalendarEvent = false
    /// The saved places the Mac is at, and whether macOS has said yet.
    @Published private(set) var placesInside: Set<UUID> = []
    @Published private(set) var placesKnown = false
    @Published private(set) var locationAccess = PlaceMonitor.Access.unknown {
        didSet { if isLocationBlocked { placeProblemSeen() } }
    }
    /// Whether Location Services is on for the whole Mac, as last seen
    /// while muting by place is on.
    @Published private(set) var locationServicesOn = true {
        didSet { if isLocationBlocked { placeProblemSeen() } }
    }
    /// Whether ThockBox may read calendars, once it has asked.
    @Published private(set) var calendarAccess = CalendarMonitor.Access.unknown
    /// The Mac's calendars, once access is allowed, for choosing which count.
    @Published private(set) var calendars: [CalendarMonitor.CalendarInfo] = []
    /// Calendars whose events don't mute.
    @Published var ignoredCalendarIDs: Set<String> {
        didSet {
            defaults.set(Array(ignoredCalendarIDs), forKey: "ignoredCalendars")
            calendarMonitor?.ignoredCalendarIDs = ignoredCalendarIDs
        }
    }

    private let defaults: UserDefaults
    private var idleMode = IdleMode()
    private var dynamics = TypingDynamics()
    private var scrollTicker = ScrollTicker()
    private(set) var screenLocked = false
    private var screenShared = false
    /// Readable so tests can fire it.
    private(set) var screenShareTimer: Timer?
    /// Whether something captures the screen right now; tests replace it.
    var isScreenCaptured: () -> Bool = { ScreenCapture.isActive }
    private var microphoneMonitor: AudioActivityMonitor?
    private var mediaMonitor: AudioActivityMonitor?
    private(set) var keyboardMonitor: ConnectedKeyboards?
    /// Tests turn this off so they don't open an I/O Registry port on the Mac.
    var watchesKeyboards = true
    /// The keyboards connected now (only kept while one is picked).
    private var connectedKeyboards: Set<String> = []
    private var calendarMonitor: CalendarMonitor?
    /// Where the calendars are read from; tests give their own.
    var makeCalendarSource: () -> CalendarSource = { EventKitCalendars() }
    private var placeMonitor: PlaceMonitor?
    /// Tests turn this off: watching places asks for Location access.
    var watchesPlaces = true
    /// Tests turn this off: reading calendars asks the user for access.
    var readsCalendars = true
    /// Tests turn this off and say themselves when another app records or
    /// plays; a call or music on the Mac running them would count otherwise.
    var watchesAudioActivity = true
    /// Each output device keeps its own volume, as macOS does for system
    /// volume: headphones usually want less than speakers.
    private var volumeByDevice: [String: Float]
    private(set) var activeOutputUID: String?
    /// Set around a volume change that shouldn't play a sample.
    private var quietVolumeChange = false
    private var outputListeners: [SystemAudioListener] = []
    private var dataSourceListener: SystemAudioListener?
    /// The active output plays out loud (see AudioDevices.isSpeaker).
    @Published private(set) var outputIsSpeaker = false
    /// The app in front, not counting ThockBox itself: opening the menu bar
    /// panel or settings window leaves it pointing at the app you came from.
    @Published private(set) var frontApp: FrontApp?

    /// A saved number, kept within what its control allows. The defaults can
    /// hold anything (a settings file edited by hand, `defaults write`), and
    /// a value that isn't a number passes every comparison, then crashes
    /// where it's used: at the next key press, or when Settings opens.
    private static func saved(_ value: Float, within range: ClosedRange<Float>, or fallback: Float) -> Float {
        value.isNaN ? fallback : min(max(value, range.lowerBound), range.upperBound)
    }

    /// The app uses `shared` (standard defaults); tests pass their own store.
    /// `outputResponds` is for tests of a launch with a saved device that
    /// doesn't answer: the device is asked before init returns.
    init(defaults: UserDefaults = .standard, outputResponds: ((AudioDeviceID, @escaping () -> Void) -> Bool)? = nil,
         keyName: @escaping Shortcut.KeyName = Shortcut.layoutKeyName) {
        self.defaults = defaults
        self.keyName = keyName
        usualKey = Shortcut.standard.named(by: keyName).key
        if let outputResponds { self.outputResponds = outputResponds }
        defaults.register(defaults: [
            "enabled": true, "volume": 0.55, "pack": "cream",
            "toneX": 0.0, "toneY": 0.0, "pitchVariation": 60.0,
            "muteModifiers": false, "functionKeysAudible": true,
            "returnDing": false, "mouseClicks": false, "keyReleaseSounds": true,
            "generatedKeySounds": true,
            "hapticFeedback": false, "scrollSounds": false,
            "launchAtLogin": false, "showMenuBarIcon": true, "dimIconWhenOff": true, "muteWhenLocked": false, "muteWhileSharing": false, "headphonesOnly": false, "muteDuringCalls": false,
            "muteDuringMeetings": false,
            "muteWhileMedia": false,
            "muteWhileGaming": false,
            "muteByPlace": false, "playOnlyAtPlaces": false,
            "idleTimeoutMinutes": 0, "notifySetChanges": false,
        ])
        enabled = defaults.bool(forKey: "enabled")
        volume = Self.saved(defaults.float(forKey: "volume"), within: 0...1, or: 0.55)
        selectedPackID = defaults.string(forKey: "pack") ?? "cream"
        appPacks = defaults.dictionary(forKey: "appPacks") as? [String: String] ?? [:]
        notifySetChanges = defaults.bool(forKey: "notifySetChanges")
        toneX = Self.saved(defaults.float(forKey: "toneX"), within: -1...1, or: 0)
        toneY = Self.saved(defaults.float(forKey: "toneY"), within: -1...1, or: 0)
        pitchVariation = Self.saved(defaults.float(forKey: "pitchVariation"), within: 0...150, or: 60)
        muteModifiers = defaults.bool(forKey: "muteModifiers")
        functionKeysAudible = defaults.bool(forKey: "functionKeysAudible")
        returnDing = defaults.bool(forKey: "returnDing")
        mouseClicks = defaults.bool(forKey: "mouseClicks")
        keyReleaseSounds = defaults.bool(forKey: "keyReleaseSounds")
        generatedKeySounds = defaults.bool(forKey: "generatedKeySounds")
        hapticFeedback = defaults.bool(forKey: "hapticFeedback")
        scrollSounds = defaults.bool(forKey: "scrollSounds")
        launchAtLogin = defaults.bool(forKey: "launchAtLogin")
        showMenuBarIcon = defaults.bool(forKey: "showMenuBarIcon")
        iconClickAction = defaults.string(forKey: "iconClickAction").flatMap(IconClickAction.init) ?? .openMenu
        spatialAudio = defaults.bool(forKey: "spatialAudio")
        followHeadMovement = defaults.bool(forKey: "followHeadMovement")
        dockIconStyle = defaults.string(forKey: "dockIconStyle").flatMap(DockIconStyle.init) ?? .color
        dimIconWhenOff = defaults.bool(forKey: "dimIconWhenOff")
        showKeystrokesInMenuBar = defaults.bool(forKey: "showKeystrokesInMenuBar")
        showSpeedInMenuBar = defaults.bool(forKey: "showSpeedInMenuBar")
        muteWhenLocked = defaults.bool(forKey: "muteWhenLocked")
        muteWhileSharing = defaults.bool(forKey: "muteWhileSharing")
        muteDuringCalls = defaults.bool(forKey: "muteDuringCalls")
        muteWhileGaming = defaults.bool(forKey: "muteWhileGaming")
        muteWhileMedia = defaults.bool(forKey: "muteWhileMedia")
        ignoredMediaApps = Set(defaults.stringArray(forKey: "ignoredMediaApps") ?? [])
        muteDuringMeetings = defaults.bool(forKey: "muteDuringMeetings")
        muteByPlace = defaults.bool(forKey: "muteByPlace")
        places = defaults.data(forKey: "places").flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
        playOnlyAtPlaces = defaults.bool(forKey: "playOnlyAtPlaces")
        ignoredCalendarIDs = Set(defaults.stringArray(forKey: "ignoredCalendars") ?? [])
        headphonesOnly = defaults.bool(forKey: "headphonesOnly")
        quietKeyboards = Set(defaults.stringArray(forKey: "quietKeyboards") ?? [])
        mutedApps = defaults.stringArray(forKey: "mutedApps") ?? []
        playOnlyInListedApps = defaults.bool(forKey: "playOnlyInListedApps")
        newSetEachDay = defaults.bool(forKey: "newSetEachDay")
        // Named by the layout in use, not the one they were recorded on:
        // the settings can come from another Mac.
        func shortcut(_ setting: String) -> Shortcut? {
            defaults.data(forKey: setting).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }?.named(by: keyName)
        }
        volumeUpShortcut = shortcut("volumeUpShortcut")
        volumeDownShortcut = shortcut("volumeDownShortcut")
        nextSetShortcut = shortcut("nextSetShortcut")
        toggleShortcut = shortcut("toggleShortcut") ?? Shortcut.standard.named(by: keyName)
        // One the picker offers: any other (written by hand, or by a script
        // before those were rounded) left "No typing for" showing nothing.
        idleTimeoutMinutes = Self.nearestIdleTimeout(defaults.integer(forKey: "idleTimeoutMinutes"))
        quietHours = defaults.bool(forKey: "quietHours")
        quietStart = min(max(defaults.object(forKey: "quietStart") as? Int ?? 22 * 60, 0), 24 * 60 - 1)
        quietEnd = min(max(defaults.object(forKey: "quietEnd") as? Int ?? 8 * 60, 0), 24 * 60 - 1)
        outputDeviceUID = defaults.string(forKey: "outputDeviceUID")
        volumeByDevice = (defaults.dictionary(forKey: "volumeByDevice") as? [String: Float] ?? [:])
            .filter { !$0.value.isNaN }.mapValues { min(max($0, 0), 1) }
        stats = StatsStore(defaults: defaults)
        // A timed off still running from before a relaunch: keep its timer,
        // or turn sounds back on if it ran out while ThockBox was closed.
        if !enabled, let until = defaults.object(forKey: "offUntil") as? Date {
            setOffUntil(until)
            resumeIfDue()
        }
        keysWatch = objectWillChange.sink { [weak self] _ in self?.keysAreStale = true }
        engine.onFallbackToDefault = { [weak self] in self?.outputFellBackToDefault() }
        // Afterwards: a key that starts it is played first, and an engine
        // started again (another output) is running by then.
        engine.onSpatialUse = { [weak self] in
            DispatchQueue.main.async { self?.updateHeadTracking() }
        }
        // Heard at once, not when ThockBox is next the active app: until
        // then the menu went on naming the keys of the layout before.
        layoutObserver = ImmediateObserver(of: kTISNotifySelectedKeyboardInputSourceChanged as String) { [weak self] in
            self?.keyboardLayoutChanged()
        }
    }

    // MARK: - Lifecycle

    func startUp() {
        reloadPacks()
        rotateSetIfNewDay()
        updateQuietTimer()
        engine.volume = volume
        engine.pitchVariationCents = pitchVariation
        engine.setTone(x: toneX, y: toneY)
        applyPack(notify: false)
        engine.loadExtras(from: Self.soundsDirectory().appendingPathComponent("_extras"))
        startHotKeys(from: SystemHotKeys())
        if let session = CGSessionCopyCurrentDictionary() as NSDictionary? {
            screenLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        }
        updateMicrophoneMonitor()
        updateMediaMonitor()
        updateCalendarMonitor()
        updatePlaceMonitor()
        askToNotify()
        updateScreenShareWatch()
        watchKeyboards()
        outputRouteChanged()
        outputListeners = SystemAudioListener.outputRoute { [weak self] in self?.outputRouteChanged() }
        setFrontApp(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.setFrontApp(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        updateAutomaticMute()
        syncEngineState()

        watchScreenLock()
        updateIdleTimer()

        // NSEvent monitor callbacks arrive on the main thread already; calling
        // straight through keeps keystroke→sound latency at one buffer.
        MainActor.assumeIsolated {
            MenuVolumeItem.shared.install(state: self)
            MenuStatsItem.shared.install(state: self)
        }
        listener.handler = { [weak self] event in
            self?.handle(event)
        }
        // A new install sees the welcome window first, and an update that
        // lost the grant sees Settings; the window asks once it's up, so
        // macOS's prompt lands on top of it instead of behind it.
        accessibilityTrusted = MainWindow.launchWindowAsksForAccess(defaults: defaults)
            ? Permissions.isTrusted : Permissions.requestIfNeeded()
        listener.listensToMouse = mouseClicks
        listener.listensToScroll = scrollSounds
        listener.ignoresGeneratedKeys = !generatedKeySounds
        listener.start(hearing: SystemInput())
        reconcileLoginItem()
        NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.stats.rollOver()
            self?.rotateSetIfNewDay()
        }
        // Quiet hours and the day's counts go by the wall clock: follow time
        // zone and clock changes.
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.clockChanged()
            }
        }
        for (name, active) in [(NSApplication.didBecomeActiveNotification, true),
                               (NSApplication.didResignActiveNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.ownAppActive = active
                if active { self?.expectAccessSoon() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.macWoke() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.placeMonitor?.macWillSleep() }
        klog.notice("startup: trusted=\(self.accessibilityTrusted, privacy: .public) packs=\(self.packs.count, privacy: .public) device=\(self.outputDeviceUID ?? "default", privacy: .public)")
        // A Focus may have begun or ended while ThockBox wasn't running.
        // For now this only logs what macOS answers. Acting on it waits
        // until the answer has been seen on a Mac with a ThockBox filter
        // set up, with its Focus on and with it off: an answer that named
        // the filter while its Focus was off would turn sounds off at
        // every launch.
        Task { await ThockBoxFocusFilter.catchUp(applying: false) }

        // Monitors registered without Accessibility access don't recover
        // in-process. Watch both directions so a revoked then restored grant
        // gets the same fresh process as a grant made on first launch.
        wasTrusted = accessibilityTrusted
        scheduleAccessibilityCheck()
        // A menu-style menu bar item has no onAppear; refresh the status
        // (Accessibility, secure input) whenever one of our menus opens.
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshOnOpen()
        }
        // Posted when any app's Accessibility access changes, so a revoke is
        // usually seen right away instead of at the next slow poll. The
        // trust state can lag the notification slightly, hence the delay.
        // Heard at once: System Settings is the active app just then.
        accessObserver = ImmediateObserver(of: "com.apple.accessibility.api") { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.checkAccessibility() }
        }
    }

    private var wasTrusted = false
    private var accessObserver: ImmediateObserver?
    private(set) var accessibilityTimer: Timer?

    /// When the wait for a grant began, or ThockBox was last used during it.
    private var waitingForAccess = Date()

    /// Every 2 s while waiting for a grant (the user is in System Settings
    /// right now), every 30 s once trusted: revoking is rare, and the
    /// notification above usually reports it sooner anyway. The same after
    /// ten minutes of waiting: nobody is there to grant it, and a Mac where
    /// it never is was woken every 2 s for as long as it was on.
    static func accessibilityInterval(trusted: Bool, waited: TimeInterval) -> TimeInterval {
        trusted || waited >= 600 ? 30 : 2
    }

    /// Somebody is using ThockBox: a grant is looked for every 2 s again.
    /// Or System Settings, which is where it's given.
    func expectAccessSoon() {
        guard let accessibilityTimer, !wasTrusted else { return }
        waitingForAccess = Date()
        if accessibilityTimer.timeInterval != 2 { scheduleAccessibilityCheck() }
    }

    /// Internal, with `waited`, so tests can say how long it's been.
    func scheduleAccessibilityCheck(waited: TimeInterval? = nil) {
        accessibilityTimer?.invalidate()
        let interval = Self.accessibilityInterval(trusted: wasTrusted,
                                                  waited: waited ?? Date().timeIntervalSince(waitingForAccess))
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkAccessibility()
        }
        timer.tolerance = interval / 4
        accessibilityTimer = timer
    }

    /// Called with what macOS says (and by tests: the status reads "Needs
    /// Accessibility access" first, and whatever runs them may not have it).
    func setAccessibilityTrusted(_ trusted: Bool) {
        // Only assign on a change: every @Published write re-renders the
        // menu bar label and menu (~5 ms), even for an unchanged value.
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }
    }

    /// What macOS says, and the relaunch, are parameters for tests.
    func checkAccessibility(trusted: Bool = Permissions.isTrusted, relaunch: () -> Void = { Relaunch.now() }) {
        setAccessibilityTrusted(trusted)
        guard trusted != wasTrusted else {
            // Waited long enough to look less often.
            let interval = Self.accessibilityInterval(trusted: trusted, waited: Date().timeIntervalSince(waitingForAccess))
            if interval != accessibilityTimer?.timeInterval { scheduleAccessibilityCheck() }
            return
        }
        wasTrusted = trusted
        if trusted {
            klog.notice("accessibility granted — relaunching")
            relaunch()
        } else {
            klog.notice("accessibility revoked")
            waitingForAccess = Date()
            scheduleAccessibilityCheck()   // back to fast polling for the re-grant
        }
    }

    func reloadPacks(bundled: URL = soundsDirectory(), added: URL = UserPacks.directory) {
        engine.forgetDecodedSets()
        packs = Self.discoverPacks(bundled: bundled, added: added)
    }

    private static func discoverPacks(bundled: URL, added: URL) -> [SoundPack] {
        SoundPack.discover(bundled: bundled, added: added)
    }

    /// Picks up sets added or removed outside ThockBox, e.g. one of yours
    /// deleted in Finder, which would otherwise stay listed and play
    /// nothing. Discovery takes ~2 ms, so it runs whenever the menu or
    /// Settings opens. If the playing set is gone, the one now current loads.
    func refreshPacks(bundled: URL = soundsDirectory(), added: URL = UserPacks.directory) {
        let found = Self.discoverPacks(bundled: bundled, added: added)
        // Only publish a real change: this runs as a menu opens, and any
        // change then makes SwiftUI rebuild the menu bar menu, which closes
        // it again (a plain click on the icon showed nothing).
        guard found.map(\.id) != packs.map(\.id) else { return }
        let playing = playingPack?.id
        engine.forgetDecodedSets()
        packs = found
        if playingPack?.id != playing { applyPack(notify: false) }
    }

    /// Makes a switch set from the user's recordings and switches to it.
    /// The folders are the app's own; tests pass theirs.
    func importSwitchSet(from sources: [URL], bundled: URL = soundsDirectory(),
                         added: URL = UserPacks.directory) throws {
        let id = try UserPacks.importPack(from: sources, into: added)
        reloadPacks(bundled: bundled, added: added)
        selectedPackID = id
    }

    /// Removes a set the user added. `moveToTrash` is the Trash itself;
    /// tests pass a folder of their own.
    func removeSwitchSet(_ pack: SoundPack, bundled: URL = soundsDirectory(), added: URL = UserPacks.directory,
                         moveToTrash: (SoundPack) throws -> Void = UserPacks.remove) throws {
        guard UserPacks.isUserPack(pack, in: added) else { return }
        let wasSelected = currentPack?.id == pack.id
        try moveToTrash(pack)
        reloadPacks(bundled: bundled, added: added)
        // Or a set added later under the same name would take these over.
        appPacks = appPacks.filter { $0.value != pack.id }
        if wasSelected { selectedPackID = "cream" }
    }

    /// What ThockBox is doing right now; the first thing that stops sound
    /// wins. The menu bar panel and the settings sidebar both show it.
    var status: PlaybackStatus {
        .from(trusted: accessibilityTrusted, enabled: enabled, offUntil: offUntil,
              shortcut: toggleShortcut.display,
              secureInputApp: secureInputApp, mute: automaticMute, pack: playingPack?.name ?? "")
    }

    /// The selected set, or Cream (the default) if it's gone, e.g. a set of
    /// yours deleted in Finder. The selection itself is kept, so the set
    /// comes back if it's restored.
    var currentPack: SoundPack? {
        packs.first { $0.id == selectedPackID } ?? packs.first { $0.id == "cream" } ?? packs.first
    }

    /// What plays right now: the set chosen for the app in front, if it has
    /// one (and it still exists), otherwise the selected set.
    /// While ThockBox's own windows are in front (choosing a set, the Try it
    /// field), it's always the selected set, so what you pick is what you hear.
    var playingPack: SoundPack? {
        if !ownAppActive, let app = frontApp, let id = appPacks[app.id],
           let pack = packs.first(where: { $0.id == id }) {
            return pack
        }
        return currentPack
    }

    /// Sets for particular apps: bundle ID to set ID.
    @Published var appPacks: [String: String] {
        didSet {
            defaults.set(appPacks, forKey: "appPacks")
            followFrontAppPack()
        }
    }

    /// The set the engine has loaded (readable for tests).
    private(set) var loadedPackID: String?
    /// ThockBox's own window is active; set from NSApplication notifications
    /// (and by tests). The app you came from is no longer the one you type
    /// in, so neither its own set nor the app list's mute applies.
    var ownAppActive = false {
        didSet {
            guard ownAppActive != oldValue else { return }
            followFrontAppPack()
            updateAutomaticMute()
        }
    }

    /// Loads the front app's set when it differs from what's loaded.
    private func followFrontAppPack() {
        if playingPack?.id != loadedPackID { applyPack(notify: false) }
    }

    /// Changes the set from outside ThockBox's own controls (a Focus,
    /// Shortcuts, AppleScript), with a notification if the user asked for one.
    /// Returns whether a notification was posted.
    @discardableResult
    func selectPackFromElsewhere(_ id: String, preview: Bool = true) -> Bool {
        guard id != selectedPackID else { return false }
        // A Focus starting or the day's new set changes it with nobody at
        // the keyboard: those skip the sample click.
        silentPackChange = !preview
        selectedPackID = id
        silentPackChange = false
        guard notifySetChanges else { return false }
        let name = packs.first { $0.id == id }?.name ?? id
        if postsNotifications { SetChangeNotifier.post(setName: name) }
        return true
    }

    private func applyPack(notify: Bool) {
        guard let pack = playingPack else {
            klog.error("no sound packs found")
            return
        }
        // The sample is of the set just picked. While the app in front has
        // a set of its own (picking from the menu, the next-set shortcut),
        // that isn't the set that plays: the sample used to be the app's
        // set, as if that were how the picked one sounds. So the picked set
        // is loaded for as long as its sample takes, then the app's again.
        if notify, let picked = currentPack, picked.id != pack.id {
            engine.load(pack: picked)
            loadedPackID = picked.id
            klog.notice("sample of pack \(picked.id, privacy: .public)")
            previewOfPickedSet += 1
            let preview = previewOfPickedSet
            playSwitchPreview { [weak self] in
                // Unless another set was picked meanwhile: its sample is
                // still playing, and puts the app's set back itself.
                if self?.previewOfPickedSet == preview { self?.followFrontAppPack() }
            }
            return
        }
        engine.load(pack: pack)
        loadedPackID = pack.id
        klog.notice("loaded pack \(pack.id, privacy: .public)")
        if notify { playSwitchPreview() }
    }

    /// Counts the samples played of a set that isn't the one playing, so
    /// only the last of several in a row puts the playing set back.
    private var previewOfPickedSet = 0

    // MARK: - Preference previews (audible feedback for settings changes)

    private var sample: DispatchWorkItem?
    /// How many keys are still to play for a new volume or tone.
    private(set) var sampleKeysDue = 0
    private var sampleHasStarted = false
    private var sampleVaries = true

    /// The app icon in ThockBox's windows plays like a space bar.
    func pressAppIcon(down: Bool) {
        guard enabled, !isAutomaticallyMuted else { return }
        engine.playKey(keyClass: .space, up: !down, x: 0.5)
    }

    /// A short down/up pair so a new switch, volume or tone can be judged instantly.
    /// `done` runs once the release has been played.
    func playSwitchPreview(varied: Bool = true, then done: (() -> Void)? = nil) {
        engine.playKey(keyClass: .row2, up: false, x: 0.5, varied: varied)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.engine.playKey(keyClass: .row2, up: true, x: 0.5, varied: varied)
            done?()
        }
    }

    /// Plays a key of a sample; tests replace it.
    lazy var playSampleKey: (_ varied: Bool) -> Void = { [weak self] in self?.playSwitchPreview(varied: $0) }

    /// Debounced so slider drags produce one preview, not a machine-gun burst.
    /// Several settings changed at once (Reset Tone) are heard once, with
    /// as many keys as the one that needs the most. What's left of an
    /// earlier sample is dropped.
    private func scheduleSample(keys: Int = 1, varied: Bool = true) {
        let isNew = sampleKeysDue == 0 || sampleHasStarted
        sampleKeysDue = isNew ? keys : max(sampleKeysDue, keys)
        sampleVaries = varied || (!isNew && sampleVaries)
        sampleHasStarted = false
        playSample(after: 0.2)
    }

    private func playSample(after delay: TimeInterval) {
        sample?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            sampleHasStarted = true
            sampleKeysDue -= 1
            playSampleKey(sampleVaries)
            if sampleKeysDue > 0 { playSample(after: 0.18) } else { sample = nil }
        }
        sample = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Event handling

    /// Releases not to play: the shortcut's key and the modifiers held with
    /// it, which would otherwise click with no matching press when sounds
    /// come on. Cleared by the next key press.
    private(set) var suppressedKeyUps: Set<UInt16> = []

    private func suppressReleasesAfterShortcut(_ shortcut: Shortcut? = nil) {
        suppressedKeyUps = KeyMap.modifierKeycodes.subtracting([57]) // not Caps Lock
        suppressedKeyUps.insert((shortcut ?? toggleShortcut).keyCode)
    }

    private var loggedFirstEvent = false

    /// Keys whose press was heard and whose release is still to come (for tests).
    var heldKeys: Set<UInt16> { dynamics.heldKeys }

    /// Whether an app holds secure input right now; tests replace it.
    var isSecureInputOn: () -> Bool = { SecureInput.isOn }
    private var secureInputCheck: DispatchWorkItem?
    /// Whether that check is about to run (for tests).
    var secureInputCheckIsDue: Bool { secureInputCheck != nil }
    /// Long enough for the field a key moved to to have taken the keyboard.
    static let secureInputCheckDelay: TimeInterval = 0.3

    /// Tab or Return into a password field is heard going down but not
    /// coming up: secure input begins while the key is down, and macOS
    /// sends other apps no key events under it. The press stayed on
    /// record, and the same key's next release to be heard clicked alone:
    /// Tab again to leave the field, whose own press was hidden. So a
    /// moment after one of these keys goes down, presses still on record
    /// under secure input are forgotten. Only these keys, which move
    /// between fields, and one check for a run of them: every other press
    /// costs three comparisons.
    private func checkSecureInputSoon() {
        secureInputCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.secureInputCheck = nil
            self?.forgetPressesUnderSecureInput()
        }
        secureInputCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.secureInputCheckDelay, execute: work)
    }

    /// Internal so tests can run it without waiting.
    func forgetPressesUnderSecureInput() {
        guard isSecureInputOn(), !dynamics.heldKeys.isEmpty else { return }
        dynamics.releaseAll()
        klog.notice("secure input began with a key down: its release stays silent")
    }

    /// Plain copies of what every key press reads. Reading a @Published
    /// value takes ~0.4 µs, and a press with its release read ten of them:
    /// more than the rest of `handle` apart from playing the sound.
    private struct KeySettings {
        var enabled = true
        var muteModifiers = false
        var functionKeysAudible = true
        var returnDing = false
        var keyReleaseSounds = true
        var hapticFeedback = false
        var mouseClicks = false
        var scrollSounds = false
        /// An app holds secure input, as far as the menu shows.
        var secureInput = false
    }
    private var keys = KeySettings()
    /// Set whenever anything published is about to change, so no setting
    /// has to remember its copy; the next event copies them all again.
    private var keysAreStale = true
    private var keysWatch: AnyCancellable?

    private func copyKeySettings() {
        keysAreStale = false
        keys = KeySettings(enabled: enabled, muteModifiers: muteModifiers,
                           functionKeysAudible: functionKeysAudible, returnDing: returnDing,
                           keyReleaseSounds: keyReleaseSounds, hapticFeedback: hapticFeedback,
                           mouseClicks: mouseClicks, scrollSounds: scrollSounds,
                           secureInput: secureInputApp != nil)
    }

    /// Internal (not private) so the benchmark can feed it events.
    func handle(_ event: KeyListener.Event) {
        if !loggedFirstEvent {
            loggedFirstEvent = true
            klog.notice("first input event received — monitors are live")
        }
        if keysAreStale { copyKeySettings() }
        switch event {
        case let .keyDown(keycode, isRepeat, flags):
            idleMode.recordActivity()
            if isAutomaticallyMuted { updateAutomaticMute() }
            if idleUntilAKey { updateIdleTimer() }
            // A key arriving means secure input (a password field) is over:
            // don't leave "Paused by Safari" and the off icon up.
            if keys.secureInput { refreshAccessibilityStatus() }
            // The shortcut (⌃⌘K by default) toggles, even while disabled.
            // Swallow the key-ups that follow too, or enabling would emit
            // orphan releases.
            if hotKey == nil, !isRepeat, !isRecordingShortcut,
               toggleShortcut.matches(keyCode: keycode, flags: flags) {
                enabled.toggle()
                suppressReleasesAfterShortcut()
                return
            }
            if !isRepeat { suppressedKeyUps.removeAll() }
            guard keys.enabled, !isAutomaticallyMuted, !isRepeat, audible(keycode) else {
                // A press that isn't heard has no release sound. One heard
                // earlier may still be on record if its release never came
                // (a password field took the keyboard while it was down).
                if !isRepeat { _ = dynamics.release(keycode) }
                return
            }
            // Sound first; stats and haptics can trail it.
            let info = KeyMap.info(for: keycode)
            let velocity = dynamics.press(keycode, at: ProcessInfo.processInfo.systemUptime)
            if keys.returnDing, KeyMap.returnKeycodes.contains(keycode) {
                engine.playKey(keyClass: .enter, up: false, x: info.x, velocity: velocity)
                playDing()
            } else {
                engine.playKey(keyClass: info.keyClass, up: false, x: info.x, velocity: velocity)
            }
            if keys.hapticFeedback {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            stats.record()
            // Tab, Return and Enter can move into a password field.
            if keycode == 48 || keycode == 36 || keycode == 76 { checkSecureInputSoon() }
        case let .keyUp(keycode):
            // The press is over whether or not its release plays. Left on
            // record when sounds went off or muted with the key down, it
            // gave the key's next release a click with no press before it:
            // ⌥ coming up after an ⌥-click on the menu bar icon, each time.
            let velocity = dynamics.release(keycode)
            if suppressedKeyUps.remove(keycode) != nil { return }
            guard keys.enabled, !isAutomaticallyMuted, audible(keycode) else { return }
            guard let velocity, keys.keyReleaseSounds else { return }
            let info = KeyMap.info(for: keycode)
            engine.playKey(keyClass: info.keyClass, up: true, x: info.x, velocity: velocity)
        case .mouseDown:
            guard keys.enabled, !isAutomaticallyMuted, keys.mouseClicks else { return }
            engine.playExtra(named: "click_down", gain: 0.9)
        case .mouseUp:
            guard keys.enabled, !isAutomaticallyMuted, keys.mouseClicks else { return }
            engine.playExtra(named: "click_up", gain: 0.7)
        case let .scroll(delta, precise):
            guard keys.enabled, !isAutomaticallyMuted, keys.scrollSounds,
                  scrollTicker.scroll(delta: delta, precise: precise,
                                      at: ProcessInfo.processInfo.systemUptime) else { return }
            engine.playExtra(named: "click_up", gain: 0.3)
            if keys.hapticFeedback {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        case .optionStatusItemClick:
            enabled.toggle()
        }
    }

    /// Only for `handle`, which has copied the settings first.
    private func audible(_ keycode: UInt16) -> Bool {
        if keys.muteModifiers && KeyMap.modifierKeycodes.contains(keycode) { return false }
        if !keys.functionKeysAudible && KeyMap.functionKeycodes.contains(keycode) { return false }
        return true
    }

    private func playDing() {
        // The typewriter ding ships as a shared extra, outside any pack.
        engine.playExtra(named: "ding")
    }

    // MARK: - Stats

    func flushStats() {
        stats.flush()
    }

    // MARK: - System integration

    /// What Settings refreshes as it's opened or come back to. The menu
    /// doesn't show the problem, and a change would close it as it opens.
    func refreshSettingsOnOpen() {
        forgetOldPlaceProblem()
        refreshOnOpen()
    }

    /// What the menu and the settings windows refresh when they open.
    func refreshOnOpen() {
        refreshAccessibilityStatus()
        expectAccessSoon()
        calendarMonitor?.refreshAccess()
        refreshMotionAccess()
        refreshLocationServices()
        refreshNotificationAccess()
        refreshPacks()
        resumeIfDue()
        // Picks up "Open at login" changed in System Settings meanwhile.
        reconcileLoginItem()
    }

    func refreshAccessibilityStatus() {
        setAccessibilityTrusted(Permissions.isTrusted)
        let holder = SecureInput.holder()
        if secureInputApp != holder { secureInputApp = holder }
    }

    /// Opening at login, as macOS keeps it. Tests replace these two: the
    /// real ones would put whatever runs the tests among the login items.
    var loginItemIsOn: () -> Bool = { SMAppService.mainApp.status == .enabled }
    var setLoginItem: (Bool) throws -> Void = { on in
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
    /// Says that "Open at login" couldn't be switched, and macOS's reason
    /// for it; tests replace it.
    var showLoginItemProblem: (_ turningOn: Bool, _ reason: String) -> Void = AppState.alertLoginItemProblem

    private func updateLoginItem() {
        let wanted = launchAtLogin
        do {
            try setLoginItem(wanted)
        } catch {
            klog.error("login item update failed: \(error, privacy: .public)")
            reconcileLoginItem()
            // The switch has gone back by itself. Without a word it looked
            // like a click that didn't take, however often it was tried.
            if launchAtLogin != wanted { showLoginItemProblem(wanted, error.localizedDescription) }
        }
    }

    /// Not shown from inside the switch's own change, which is where the
    /// failure is found out: after it.
    private static func alertLoginItemProblem(turningOn: Bool, reason: String) {
        DispatchQueue.main.async {
            if loginItemAlert(turningOn: turningOn, reason: reason).runModal() == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }

    /// Return opens the settings, and Escape closes the alert. macOS gives
    /// Escape only to a button named Cancel, so with this pair no key
    /// closed it: only a click on OK did.
    static func loginItemAlert(turningOn: Bool, reason: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = turningOn ? "Couldn't Set ThockBox to Open at Login"
                                      : "Couldn't Stop ThockBox Opening at Login"
        alert.informativeText = loginItemProblemText(reason: reason)
        alert.addButton(withTitle: "Open Login Items Settings")
        alert.addButton(withTitle: "OK").keyEquivalent = "\u{1b}"
        return alert
    }

    /// macOS's reason comes with or without a full stop.
    static func loginItemProblemText(reason: String) -> String {
        let reason = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
        return "macOS didn't allow it (\(reason)). You can change it yourself in System Settings › General › Login Items."
    }

    /// Keep the checkbox truthful: reflect the actual SMAppService status
    /// (registration can fail, or be changed in System Settings).
    func reconcileLoginItem() {
        let enabled = loginItemIsOn()
        // Only on a change: it also runs whenever the menu or Settings opens.
        guard launchAtLogin != enabled else { return }
        reconcilingLoginItem = true
        launchAtLogin = enabled
        reconcilingLoginItem = false
    }

    /// The Mac woke from a sleep. `now` is a parameter so tests can say how
    /// long it was.
    func macWoke(now: Date = Date()) {
        // A sleep can span a whole quiet night or a day change: start
        // fresh rather than carry an override or yesterday's counts over.
        overriddenMutes = []
        stats.rollOver(now: now)
        resumeIfDue(now: now)
        rotateSetIfNewDay(now: now)
        updateQuietTimer(now: now)
        // A timer doesn't count the time asleep, and "No typing for" does.
        lookForIdling(now: now)
        // The Mac may have moved, or a keyboard been unplugged, while asleep.
        placeMonitor?.macWoke()
        keyboardsChanged(now: now)
        retryPickedOutput()
    }

    /// Waits for "No typing for" to run out. Internal for tests.
    private(set) var idleTimer: Timer?
    /// It ran out: there's nothing to wait for until a key is pressed.
    private var idleUntilAKey = false

    /// Looks once, when the time would be up, rather than every few
    /// seconds: typing costs nothing extra, and a Mac left alone isn't
    /// woken for it at all.
    private func updateIdleTimer(now: Date = Date()) {
        idleTimer?.invalidate()
        idleTimer = nil
        idleUntilAKey = false
        guard idleTimeoutMinutes > 0 else { return }
        let left = idleMode.timeLeft(at: now, timeoutMinutes: idleTimeoutMinutes)
        let timer = Timer(timeInterval: max(left, 1), repeats: false) { [weak self] _ in self?.lookForIdling() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    /// The time is up, unless something was typed since: then it waits for
    /// what's left. Internal so tests can say when it is.
    func lookForIdling(now: Date = Date()) {
        updateAutomaticMute(now: now)
        guard idleMode.isIdle(at: now, timeoutMinutes: idleTimeoutMinutes) else { return updateIdleTimer(now: now) }
        idleTimer?.invalidate()
        idleTimer = nil
        idleUntilAKey = true
    }

    /// Whether screen sharing is being polled right now. For tests.
    var watchesScreenShare: Bool { screenShareTimer != nil }

    /// Called from the screen lock/unlock notifications (and by tests).
    /// Screen capture has no notification, so it's checked every 2 s, and
    /// only while the setting is on and sounds can play. Also while a share
    /// is being played through, with sounds off or the screen locked: its
    /// end went unseen, and Play Anyway went on through the next one.
    private func updateScreenShareWatch() {
        screenShareTimer?.invalidate()
        screenShareTimer = nil
        guard needsScreenShareWatch else {
            if !muteWhileSharing { setScreenShared(false) }
            return
        }
        setScreenShared(isScreenCaptured())
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let shared = isScreenCaptured()
            if shared != screenShared { setScreenShared(shared) }
            if !needsScreenShareWatch { updateScreenShareWatch() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        screenShareTimer = timer
    }

    private var needsScreenShareWatch: Bool {
        guard muteWhileSharing, ScreenCapture.isAvailable else { return false }
        return (enabled && !screenLocked) || overriddenMutes.contains { $0.isSame(as: .screenShared) }
    }

    /// Internal so tests can set it.
    /// Always re-checks the mute, even when the value didn't change: turning
    /// the setting on while something is already capturing must mute.
    func setScreenShared(_ shared: Bool) {
        screenShared = shared
        updateAutomaticMute()
    }

    /// Hear the screen being locked and unlocked.
    private(set) var lockObservers: [ImmediateObserver] = []

    /// Starts listening for the screen's lock (and by tests). At once,
    /// like a change of keyboard layout: ThockBox is seldom the active
    /// app, and word held back until it is would leave keys sounding at
    /// the lock screen with "Screen is locked" set to mute.
    func watchScreenLock() {
        lockObservers = [
            ImmediateObserver(of: "com.apple.screenIsLocked") { [weak self] in self?.setScreenLocked(true) },
            ImmediateObserver(of: "com.apple.screenIsUnlocked") { [weak self] in self?.setScreenLocked(false) },
        ]
    }

    func setScreenLocked(_ locked: Bool) {
        screenLocked = locked
        updateScreenShareWatch()
        updateAutomaticMute()
    }

    /// Called by the microphone monitor (and by tests).
    func setMicrophoneInUse(_ inUse: Bool) {
        microphoneInUse = inUse
        updateAutomaticMute()
    }

    /// Adds or removes an app from the muted list, never twice.
    func setMuted(_ muted: Bool, appID: String) {
        if muted {
            if !mutedApps.contains(appID) { mutedApps.append(appID) }
        } else {
            mutedApps.removeAll { $0 == appID }
        }
    }

    private func setFrontApp(_ app: NSRunningApplication?) {
        // System helpers that come forward for a moment (the Location or
        // Accessibility prompt) aren't the app you're using.
        guard FrontApp.counts(app?.activationPolicy ?? .regular, path: app?.bundleURL?.path) else { return }
        let category = app?.bundleURL.flatMap { Bundle(url: $0) }?
            .object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        setFrontApp(id: app?.bundleIdentifier, name: app?.localizedName,
                    isGame: FrontApp.isGame(category: category, path: app?.bundleURL?.path))
    }

    /// Called when another app comes to the front (and by tests).
    func setFrontApp(id: String?, name: String?, isGame: Bool = false) {
        guard id != Bundle.main.bundleIdentifier else { return }
        if id == "com.apple.systempreferences" { expectAccessSoon() }
        frontApp = id.map { FrontApp(id: $0, name: name ?? $0, isGame: isGame) }
        updateAutomaticMute()
        followFrontAppPack()
    }

    private func updateMicrophoneMonitor() {
        guard muteDuringCalls else {
            microphoneMonitor = nil
            microphoneInUse = false
            return
        }
        guard microphoneMonitor == nil, watchesAudioActivity else { return }
        let monitor = AudioActivityMonitor(.recording) { [weak self] apps in self?.setMicrophoneInUse(!apps.isEmpty) }
        microphoneMonitor = monitor
        microphoneInUse = monitor.inUse
    }

    private func updateMediaMonitor() {
        guard muteWhileMedia else {
            mediaMonitor = nil
            setPlayingApps([])
            return
        }
        guard mediaMonitor == nil, watchesAudioActivity else { return }
        let monitor = AudioActivityMonitor(.playing) { [weak self] apps in
            self?.setPlayingApps(apps, helpers: self?.mediaMonitor?.helpers ?? [:])
        }
        mediaMonitor = monitor
        setPlayingApps(monitor.apps, helpers: monitor.helpers)
    }

    /// Called by the media monitor (and by tests). Sound counts unless every
    /// app making it is ignored.
    ///
    /// `helpers` are the processes playing for some of `apps`, by their own
    /// bundle ID with the apps'. Up to 2.3.0 they were listed under their
    /// own ID and could be unchecked under it. That choice moves to the
    /// apps: left where it was it would count for nothing, and the sound
    /// that was to be ignored would mute ThockBox again.
    func setPlayingApps(_ apps: Set<String>, helpers: [String: Set<String>] = [:]) {
        let moved = helpers.filter { ignoredMediaApps.contains($0.key) }
        if !moved.isEmpty {
            ignoredMediaApps = ignoredMediaApps.subtracting(moved.keys).union(moved.values.joined())
        }
        if playingApps != apps { playingApps = apps }
        let counting = apps.subtracting(ignoredMediaApps)
        mediaPlaying = !counting.isEmpty
        // Named here, not per key press: the lookup asks Launch Services.
        mediaAppName = counting.count == 1 ? counting.first.map(MediaApps.name) : nil
        updateAutomaticMute()
    }

    /// For tests: some app (not ignored) is playing, or none.
    func setMediaPlaying(_ playing: Bool) {
        setPlayingApps(playing ? ["com.example.player"] : [])
    }

    /// The keyboards connected besides the Mac's own, by name. Tests give
    /// their own: one can't be plugged in on cue.
    var listKeyboards: () -> Set<String> = { ConnectedKeyboards.names() }

    /// Only while a keyboard is picked. Internal for tests.
    func watchKeyboards() {
        if quietKeyboards.isEmpty {
            keyboardMonitor = nil
        } else if keyboardMonitor == nil, watchesKeyboards {
            keyboardMonitor = ConnectedKeyboards { [weak self] in self?.keyboardsChanged() }
        }
        keyboardsChanged()
    }

    /// Called when a keyboard comes or goes (and by tests).
    func keyboardsChanged(now: Date = Date()) {
        connectedKeyboards = quietKeyboards.isEmpty ? [] : listKeyboards()
        updateAutomaticMute(now: now)
    }

    private func updateCalendarMonitor() {
        guard muteDuringMeetings else {
            calendarMonitor = nil
            setInCalendarEvent(false)
            return
        }
        guard calendarMonitor == nil, readsCalendars else { return }
        calendarMonitor = CalendarMonitor(
            source: makeCalendarSource(), ignoring: ignoredCalendarIDs,
            onChange: { [weak self] start in self?.setInCalendarEvent(start != nil, since: start) },
            onAccess: { [weak self] access in self?.calendarAccess = access },
            onCalendars: { [weak self] calendars in
                if self?.calendars != calendars { self?.calendars = calendars }
            })
    }

    private func updatePlaceMonitor() {
        guard muteByPlace else {
            placeMonitor = nil
            if isAddingPlace { placeSearch = nil }
            placeProblemSeen()
            setPlaces(inside: [], known: false)
            return
        }
        refreshLocationServices()
        guard placeMonitor == nil, watchesPlaces, PlaceMonitor.isAvailable else { return }
        let monitor = PlaceMonitor(
            manager: makeLocationManager(),
            onChange: { [weak self] inside, known in self?.setPlaces(inside: inside, known: known) },
            onAccess: { [weak self] access in
                guard let self else { return }
                locationAccess = access
                refreshLocationServices()
                // macOS can say it's undecided only after Location Services
                // was seen on: refused is what it says while that's off.
                placeMonitor?.requestAccess(servicesEnabled: locationServicesOn)
            })
        placeMonitor = monitor
        locationAccess = monitor.access
        monitor.requestAccess(servicesEnabled: locationServicesOn)
        monitor.watch(places)
    }

    /// Tests replace these two.
    var makeLocationManager: () -> CLLocationManager = { CLLocationManager() }
    var areLocationServicesOn: () -> Bool = { PlaceMonitor.servicesEnabled }

    /// Picks up Location Services turned on or off for the whole Mac, which
    /// Settings asks for when it's off. Access was only asked for as muting
    /// by place was switched on, so when that came first it never was: no
    /// prompt came, and places did nothing, without a word.
    func refreshLocationServices() {
        guard muteByPlace else { return }
        let on = areLocationServicesOn()
        guard on != locationServicesOn else { return }
        locationServicesOn = on
        if on { placeMonitor?.servicesTurnedOn() } else { placeMonitor?.servicesTurnedOff() }
    }

    /// Called by the place monitor (and by tests).
    func setPlaces(inside: Set<UUID>, known: Bool) {
        placesInside = inside
        placesKnown = known
        updateAutomaticMute()
    }

    /// The search for where the Mac is, to add it as a place. It's kept
    /// here and not in Settings, which forgets it as another page is shown:
    /// back on this one, nothing said it was still looking, and a second
    /// click added the place twice or left the first without an answer.
    @Published private var placeSearch: UUID?
    var isAddingPlace: Bool { placeSearch != nil }
    /// What went wrong with the last one, until it's been seen.
    @Published private(set) var placeProblem: String? {
        didSet { if placeProblem != nil { placeProblemSince = Date() } }
    }
    /// When that was; tests set it back.
    var placeProblemSince = Date.distantPast

    func placeProblemSeen() {
        if placeProblem != nil { placeProblem = nil }
    }

    /// A search goes on with Settings closed, and one that fails then is
    /// told of the next time it's opened: the place isn't there. Not long
    /// after, though, when it says nothing of the Wi-Fi as it is by then.
    /// A clock set back since counts as long, too. `now` is a parameter so
    /// tests can say when it is.
    func forgetOldPlaceProblem(now: Date = Date()) {
        if abs(now.timeIntervalSince(placeProblemSince)) > 600 { placeProblemSeen() }
    }

    /// Whether Settings says under the toggle why places can't work.
    var isLocationBlocked: Bool { !locationServicesOn || locationAccess == .denied }

    /// What's at a location, as Apple has it. Tests replace it.
    var nameOfLocation: (CLLocation, @escaping (String?) -> Void) -> Void = { location, done in
        CLGeocoder().reverseGeocodeLocation(location) { placemarks, _ in
            let mark = placemarks?.first
            DispatchQueue.main.async { done(mark?.name ?? mark?.locality) }
        }
    }

    /// Saves where the Mac is now as a place, named after the address.
    /// Asks for Location access the first time. Calls back with an error
    /// message when it can't.
    func addCurrentPlace(_ done: @escaping (String?) -> Void) {
        guard !isAddingPlace else { return }
        let search = UUID()
        placeSearch = search
        placeProblem = nil
        let finish = { [weak self] (problem: String?) in
            guard let self, placeSearch == search else { return }
            placeSearch = nil
            // What's said under the toggle isn't said again: that goes once
            // it's put right, and this stayed.
            placeProblem = isLocationBlocked ? nil : problem
            done(problem)
        }
        // With Location Services off for the whole Mac nothing is even
        // tried. That used to end in the message for a fix that didn't
        // come, "Check that Wi-Fi is on", which is the wrong place to look.
        let servicesOff = "Location Services is off for this Mac. Turn it on in System Settings › Privacy & Security › Location Services, then try again."
        refreshLocationServices()
        guard areLocationServicesOn() else { return finish(servicesOff) }
        guard let monitor = placeMonitor else { return finish("Location Services isn't available on this Mac.") }
        monitor.currentLocation { [weak self] location in
            guard let self, placeSearch == search else { return }
            guard let location else {
                // Turned off while it looked, macOS says access is refused.
                refreshLocationServices()
                guard areLocationServicesOn() else { return finish(servicesOff) }
                return finish(locationAccess == .denied
                    ? "ThockBox can't use your location. Allow it in System Settings › Privacy & Security › Location Services."
                    : "Couldn't find your location. Check that Wi-Fi is on, then try again.")
            }
            nameOfLocation(location) { [weak self] name in
                // Location switched off meanwhile: no place is wanted.
                guard let self, placeSearch == search else { return }
                places.append(Place(name: name ?? "Place \(places.count + 1)", latitude: location.coordinate.latitude,
                                    longitude: location.coordinate.longitude))
                finish(nil)
            }
        }
    }

    /// The place reason that applies now, if any: the place the Mac is at,
    /// or, when sounds play only at places, being away from all of them.
    /// Only what macOS has reported, so it never mutes by guesswork.
    var placeMute: AutomaticMute? {
        guard muteByPlace, !places.isEmpty else { return nil }
        let here = places.first { placesInside.contains($0.id) }
        // Away from every place only counts once macOS has answered for all
        // of them; being at one counts as soon as it says so.
        if playOnlyAtPlaces { return here == nil && placesKnown ? .place(nil) : nil }
        return here.map { .place($0.name) }
    }

    /// Called by the calendar monitor (and by tests). `since` is when the
    /// event started, the last to if several are on. One that started after
    /// Play Anyway was chosen isn't the one it was chosen for: with no time
    /// between two meetings, the second was played through like the first.
    func setInCalendarEvent(_ inEvent: Bool, since start: Date? = nil) {
        inCalendarEvent = inEvent
        if let start, let chosen = playingThroughMeetingSince, start > chosen {
            overriddenMutes.removeAll { $0.isSame(as: .meeting) }
        }
        updateAutomaticMute()
    }

    /// The automatic mutes the user chose to play through (menu › Play
    /// Anyway), each until its reason ends. A list, since several reasons
    /// often apply at once (a call during a calendar event): with only one
    /// set aside, Play Anyway just swapped which of the two was shown.
    private var overriddenMutes: [AutomaticMute] = []
    /// When Play Anyway was last chosen for a calendar event.
    private var playingThroughMeetingSince: Date?
    /// Whether a mute is being played through right now.
    var isPlayingAnyway: Bool { !overriddenMutes.isEmpty }

    /// `now` is a parameter so tests can say when it is.
    func playAnyway(now: Date = Date()) {
        guard let mute = automaticMute, mute != .idle else { return }
        overriddenMutes.append(mute)
        if mute == .meeting { playingThroughMeetingSince = now }
        updateAutomaticMute(now: now)
    }

    /// `now` is a parameter so tests can check the idle timeout without waiting.
    func updateAutomaticMute(now: Date = Date()) {
        // Every reason that applies now, most important first.
        var reasons: [AutomaticMute] = []
        if muteDuringCalls && microphoneInUse { reasons.append(.call) }
        if muteDuringMeetings && inCalendarEvent { reasons.append(.meeting) }
        if muteWhenLocked && screenLocked { reasons.append(.screenLocked) }
        if muteWhileSharing && screenShared { reasons.append(.screenShared) }
        if muteWhileMedia && mediaPlaying { reasons.append(.media(mediaAppName)) }
        if headphonesOnly && outputIsSpeaker { reasons.append(.speakers) }
        if let keyboard = quietKeyboards.intersection(connectedKeyboards)
            .min(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            reasons.append(.keyboard(keyboard))
        }
        if let frontApp, listMutes(frontApp.id) { reasons.append(.app(frontApp.name)) }
        if muteWhileGaming, let frontApp, frontApp.isGame { reasons.append(.game(frontApp.name)) }
        if let placeMute { reasons.append(placeMute) }
        if quietHours && Self.isQuiet(minute: Self.quietMinute(now), start: quietStart, end: quietEnd) {
            reasons.append(.quietHours)
        }
        if idleMode.isIdle(at: now, timeoutMinutes: idleTimeoutMinutes) { reasons.append(.idle) }
        // Play Anyway sets a reason aside while it lasts; the others still
        // count (going idle still mutes), and once it's gone, so is the override.
        overriddenMutes.removeAll { old in !reasons.contains { $0.isSame(as: old) } }
        let reason = reasons.first { reason in
            // The app list and a game don't mute ThockBox's own window:
            // `frontApp` is still the app you came from, and its mute kept
            // the Try it field and the sample of a newly picked set silent,
            // under "Muted in <that app>". With "only in chosen apps" they
            // were silent coming from any other. The reason isn't over,
            // though, so Play Anyway for that app lasts through the visit.
            if ownAppActive, reason.isAboutTheFrontApp { return false }
            return !overriddenMutes.contains { reason.isSame(as: $0) }
        }
        guard reason != automaticMute else { return }
        let wasMuted = isAutomaticallyMuted
        automaticMute = reason
        if wasMuted != isAutomaticallyMuted { syncEngineState() }
    }

    private func syncEngineState() {
        guard enabled, !isAutomaticallyMuted else {
            engine.stop()
            return
        }
        // Point the engine first when the output changed while sounds were
        // off or muted: starting first would start on the old device (or
        // speakers, or one that had left) and then restart a second time.
        if outputChangedWhileDisabled
            || (outputDeviceUID != nil && Self.needsReapply(target: outputTarget(), applied: appliedOutputDevice)) {
            // Back on the picked device after a fallback: its volume, and
            // whether it's a speaker, come back with it. They stayed the
            // default's, so headphones played at the speakers' volume.
            let target = outputTarget()
            if let current = listOutputs().first(where: { $0.id == target }), current.uid != activeOutputUID {
                followOutput(current)
            }
            applyOutputDevice(starting: true)
            return
        }
        do {
            try engine.start()
        } catch {
            klog.error("engine start failed: \(error, privacy: .public)")
            engine.scheduleStartRetry()
        }
    }

    /// The output devices, which of them is the default, and whether one
    /// plays out loud, as the system says. Tests give their own: a device
    /// can't be plugged in, or made the default, on cue.
    var listOutputs: () -> [AudioDevices.Device] = { AudioDevices.outputDevices() }
    var defaultOutput: () -> AudioDeviceID = { AudioDevices.defaultOutputDevice() }
    var playsOutLoud: (AudioDeviceID) -> Bool = { AudioDevices.isSpeaker($0) }

    /// The device sound actually goes to: the picked one while it's
    /// connected, otherwise the system default. Called when a device comes
    /// or goes or the default changes (and by tests).
    func outputRouteChanged() {
        let devices = listOutputs()
        let picked = pickedDevice(in: devices)
        // Update speaker status, per-device volume and spatial mode before
        // pointing the engine so unplugging headphones under "Playing on
        // speakers" mutes without starting audio on speakers, and spatial
        // mode doesn't restart the engine a second time right after.
        if let current = picked ?? devices.first(where: { $0.id == defaultOutput() }) {
            followOutput(current)
        }
        // A picked device that was unplugged and comes back gets the sound
        // again; one that just left hands it to the default right away.
        // Recompute picked: unmuting above may have found it unresponsive.
        if Self.needsReapply(target: pickedDevice(in: devices)?.id ?? defaultOutput(),
                             applied: appliedOutputDevice) {
            applyOutputDevice()
        }
    }

    /// Called when the picked output device failed every restart attempt
    /// and the engine fell back to the system default: update active
    /// output, per-device volume, spatial mode, and speaker mute without
    /// forgetting the user's pick.
    func outputFellBackToDefault() {
        let defaultID = defaultOutput()
        appliedOutputDevice = defaultID
        guard let current = listOutputs().first(where: { $0.id == defaultID }) else { return }
        followOutput(current)
    }

    /// The volume, the speakers check and spatial audio go by `current`.
    private func followOutput(_ current: AudioDevices.Device) {
        watchDataSource(of: current.id)
        let isSpeaker = playsOutLoud(current.id)
        setActiveOutput(uid: current.uid, isSpeaker: isSpeaker)
        setOutputIsSpeaker(isSpeaker)
    }

    /// Tries the picked device again after a fallback to speakers that are
    /// muted. Nothing else would: the mute keeps the engine from being
    /// started, and headphones that worked again stayed "Muted on speakers"
    /// until a device came or went. Only then, when keys are silent anyway:
    /// a device that still fails takes a while to be given up on.
    private func retryPickedOutput() {
        guard headphonesOnly, outputIsSpeaker, outputDeviceUID != nil,
              Self.needsReapply(target: outputTarget(), applied: appliedOutputDevice) else { return }
        outputRouteChanged()
    }

    private func watchDataSource(of device: AudioDeviceID) {
        guard device != dataSourceDevice else { return }
        dataSourceDevice = device
        dataSourceListener = SystemAudioListener.dataSource(of: device) { [weak self] in
            self?.outputRouteChanged()
        }
    }

    /// The picked device, while it can be used. One that isn't answering
    /// counts as unplugged: sound goes to the default, and so do its
    /// volume and the speakers check.
    private func pickedDevice(in devices: [AudioDevices.Device]) -> AudioDevices.Device? {
        devices.first { $0.uid == outputDeviceUID && $0.uid != unresponsiveOutputUID }
    }

    /// Where sound should go now: the picked device, or the default.
    private func outputTarget() -> AudioDeviceID {
        pickedDevice(in: listOutputs())?.id ?? defaultOutput()
    }

    /// The device `dataSourceListener` watches.
    private var dataSourceDevice: AudioDeviceID?

    /// Called when the output changes (and by tests).
    func setOutputIsSpeaker(_ isSpeaker: Bool) {
        // Only on a change: publishing rebuilds the menu and Settings.
        if outputIsSpeaker != isSpeaker { outputIsSpeaker = isSpeaker }
        if isSpeaker {
            updateAutomaticMute()
            updateSpatial()
        } else {
            // Configure spatial before unmuting so returning to headphones
            // under "Playing on speakers" starts the engine once, not twice.
            updateSpatial()
            updateAutomaticMute()
        }
    }

    /// 3D needs headphones: on speakers the binaural rendering just sounds
    /// odd, so spatial audio only applies while the output isn't a speaker.
    private func updateSpatial() {
        engine.spatial = Self.usesSpatial(setting: spatialAudio, outputIsSpeaker: outputIsSpeaker)
        updateHeadTracking()
    }

    private var headTracker: HeadFollowing?
    private var isFollowingHead = false

    /// Head tracking runs only while spatial audio is actually in use and
    /// the user asked for it; otherwise the listener faces ahead. In use is
    /// more than switched on: the headphones send a reading many times a
    /// second, and they went on doing that, to be read here each time,
    /// while sounds were muted and long after the last key. The first
    /// reading after a rest is ahead again.
    private func updateHeadTracking() {
        guard tracksHead else { return }
        let wanted = followHeadMovement && engine.spatial && enabled
        if wanted, headTracker == nil {
            headTracker = makeHeadTracker { [weak self] yaw, pitch in
                // One may still be on its way when following ends.
                guard let self, isFollowingHead else { return }
                engine.setListenerOrientation(yaw: yaw, pitch: pitch)
            }
            headTracker?.onFailure = { [weak self] in self?.headFollowingFailed() }
            headTracker?.onReading = { [weak self] in
                // It works in this copy: a later failure has other reasons.
                self?.motionWasRefused = false
                if self?.motionNeedsReopen == true { self?.motionNeedsReopen = false }
            }
        }
        let follows = wanted && engine.spatialInUse && headTracker != nil
        if follows != isFollowingHead {
            isFollowingHead = follows
            if follows {
                headTracker?.start()
            } else {
                headTracker?.stop()
                engine.setListenerOrientation(yaw: 0, pitch: 0)
            }
        }
        if !wanted { headTracker = nil }
    }

    /// Whether macOS refuses ThockBox the Motion access following the head
    /// takes. The setting stayed on then and did nothing, without a word.
    @Published private(set) var motionRefused = false

    /// Whether access was given since, but only counts once ThockBox is
    /// reopened: macOS offers to do that, and Later can be chosen.
    @Published private(set) var motionNeedsReopen = false
    /// Whether it was refused in this run, and the head not followed since.
    private var motionWasRefused = false

    /// Whether it does right now, as macOS says; tests replace it.
    var isMotionRefused: () -> Bool = {
        guard #available(macOS 14, *) else { return false }
        return HeadTracker.isRefused
    }

    /// Nothing announces access given or taken back in System Settings: it's
    /// looked at when following is switched on, when it fails, and when
    /// Settings is opened or come back to.
    func refreshMotionAccess() {
        guard tracksHead, followHeadMovement else { return }
        let refused = isMotionRefused()
        guard refused != motionRefused else { return }
        motionRefused = refused
        if refused {
            motionWasRefused = true
            if motionNeedsReopen { motionNeedsReopen = false }
        }
        // Allowed since it was started: what was refused has to be asked anew.
        guard !refused else { return }
        // Counts as a key: it rests by now with the time spent in System
        // Settings, or is about to, before there's an answer. Left to the
        // next key, nothing would say here how it went.
        engine.spatialIsWanted()
        if isFollowingHead, engine.spatialInUse {
            headTracker?.stop()
            headTracker?.start()
        }
    }

    /// Following the head failed. Allowed by now, and tried again since,
    /// it's this copy of ThockBox that still can't.
    private func headFollowingFailed() {
        let knownRefused = motionRefused
        refreshMotionAccess()
        guard !knownRefused, !motionRefused, motionWasRefused, !motionNeedsReopen else { return }
        motionNeedsReopen = true
    }

    /// Tests replace this: a real one asks for Motion access.
    var makeHeadTracker: (_ onTurn: @escaping (_ yaw: Float, _ pitch: Float) -> Void) -> HeadFollowing? = { onTurn in
        guard #available(macOS 14, *) else { return nil }
        return HeadTracker(onTurn: onTurn)
    }

    /// Tests turn this off: head tracking asks for Motion access.
    var tracksHead = true

    static func usesSpatial(setting: Bool, outputIsSpeaker: Bool) -> Bool {
        setting && !outputIsSpeaker
    }

    /// Switches to `uid`'s saved volume, or saves the current volume for a
    /// device seen for the first time. Internal so tests can call it.
    func setActiveOutput(uid: String?, isSpeaker: Bool = false) {
        guard let uid, uid != activeOutputUID else { return }
        activeOutputUID = uid
        quietVolumeChange = true
        volume = volumeByDevice[uid] ?? volume
        quietVolumeChange = false
        // Headphones that may report the head's movement where the ones
        // before didn't: they're followed at once, and not from the next key.
        // Not speakers, which only kept the engine from pausing as soon.
        if followHeadMovement, !isSpeaker { engine.spatialIsWanted() }
    }

    /// Saves a volume that has been heard already. The menu's slider plays
    /// its sample when the knob is let go and saves when the menu closes;
    /// a second sample then came out of nowhere.
    func saveVolume(_ value: Float) {
        quietVolumeChange = true
        volume = value
        quietVolumeChange = false
    }

    private func applyOutputDevice(starting: Bool = false) {
        guard enabled, !isAutomaticallyMuted else {
            outputChangedWhileDisabled = true
            return
        }
        outputChangedWhileDisabled = false
        let notAnswering = unresponsiveOutputUID
        var picked = AudioDevices.id(forUID: outputDeviceUID, in: listOutputs())
        if let id = picked, let uid = outputDeviceUID, !answers(id, uid: uid) { picked = nil }
        // setOutputDevice(nil) pins the engine to the default as it is now,
        // so remember that device, not "default".
        appliedOutputDevice = picked ?? defaultOutput()
        engine.setOutputDevice(picked, starting: starting)
        // A device found not to answer just now: the volume, and whether
        // sound is out loud, are the default's from here. They stayed the
        // picked one's, so headphones that came back without answering
        // had keys playing on the speakers with sounds for headphones only.
        if unresponsiveOutputUID != notAnswering { outputRouteChanged() }
    }

    /// The picked device, while its driver isn't answering: sound goes to
    /// the default until it does. Settings says so under Play through.
    @Published private(set) var unresponsiveOutputUID: String?

    /// Asks a device whether it answers (`AudioDevices.responds`); the
    /// closure it is given runs if the answer comes late. Tests replace it.
    var outputResponds: (AudioDeviceID, @escaping () -> Void) -> Bool = { device, onLate in
        AudioDevices.responds(device, onLate: onLate)
    }

    /// Whether the picked device can be given to the engine. One that
    /// didn't answer isn't asked again: the check is still waiting on it,
    /// and says when it comes back.
    private func answers(_ device: AudioDeviceID, uid: String) -> Bool {
        guard uid != unresponsiveOutputUID else { return false }
        let answered = outputResponds(device) { [weak self] in
            guard let self, self.unresponsiveOutputUID == uid else { return }
            klog.notice("the output device answers again")
            self.unresponsiveOutputUID = nil
            self.outputRouteChanged()
        }
        if !answered {
            klog.error("the picked output device isn't answering; playing through the default")
            unresponsiveOutputUID = uid
        }
        return answered
    }

    /// The device the engine was last pointed at.
    private var appliedOutputDevice: AudioDeviceID?

    /// Whether the engine should be pointed again after the device list or
    /// default changes: when where it should play now (the picked device,
    /// or the default when none is picked or it's unplugged) differs from
    /// where it was sent. Pointing the engine pins a device, so this also
    /// keeps System Default following the default.
    static func needsReapply(target: AudioDeviceID, applied: AudioDeviceID?) -> Bool {
        target != applied
    }


    /// Sounds live in the app bundle's Resources/Sounds; during `swift run`
    /// development, fall back to ./Resources/Sounds in the working directory.
    static func soundsDirectory() -> URL {
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("Sounds")
            if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Sounds")
    }
}
