import Combine
import SwiftUI

@main
struct ThockboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// Not the app's whole state: see MenuBarItem.
    @StateObject private var item = MenuBarItem(AppState.shared)

    init() {
        if CommandLine.arguments.contains("--test-audio") {
            AudioSmokeTest.run()
        }
        // First of all, before the settings are read: a second copy quits
        // here and leaves them to the one already running.
        OtherCopy.giveWayIfRunning()
    }

    var body: some Scene {
        // SwiftUI writes isInserted back on every scene update. Passing
        // same-value writes through would publish a change, update the scene
        // again and loop: 94% CPU and over 1 GB of memory within minutes.
        MenuBarExtra(isInserted: Binding(
            get: { item.look.isShown },
            set: { if $0 != item.look.isShown { AppState.shared.showMenuBarIcon = $0 } }
        )) {
            MenuView(state: AppState.shared)
        } label: {
            MenuBarLabel(item: item, stats: AppState.shared.stats)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// What the menu bar item shows of the app's state: whether it's there at
/// all, which icon, and whether the day's count and the typing speed sit
/// beside it.
struct MenuBarLook: Equatable {
    var isShown: Bool
    var playing: Bool
    var dimWhenOff: Bool
    var count: Bool
    var speed: Bool
    /// Increase Contrast is on in System Settings › Accessibility › Display:
    /// the icon is never drawn faint.
    var moreContrast = false
}

extension MenuBarLook {
    init(_ state: AppState, moreContrast: Bool = false) {
        self.init(isShown: state.showMenuBarIcon, playing: state.status.isPlaying,
                  dimWhenOff: state.dimIconWhenOff,
                  count: state.showKeystrokesInMenuBar, speed: state.showSpeedInMenuBar,
                  moreContrast: moreContrast)
    }

    /// The icon this look is drawn with.
    var icon: NSImage {
        MenuBarIcon.image(playing: playing, dimWhenOff: dimWhenOff, moreContrast: moreContrast)
    }
}

/// The part of the app's state the menu bar item is made from, published
/// only when it differs.
///
/// The scene used to watch the whole state. Every change to any of it, the
/// app in front among them, then updated the scene, and at each update
/// macOS drew the menu bar item again along with the copies it keeps of it
/// (six on macOS 27): about 8 ms of work at every switch to another app,
/// for an icon that looked the same.
final class MenuBarItem: ObservableObject {
    @Published private(set) var look: MenuBarLook
    private var watch: AnyCancellable?
    private var displayWatch: AnyCancellable?
    private weak var state: AppState?
    private let moreContrast: () -> Bool

    /// `displayOptions` is where macOS says that an Accessibility display
    /// setting changed, and `moreContrast` whether Increase Contrast is on:
    /// asked then and at the start, never while the icon is drawn.
    init(_ state: AppState,
         displayOptions: NotificationCenter = NSWorkspace.shared.notificationCenter,
         moreContrast: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }) {
        self.state = state
        self.moreContrast = moreContrast
        look = MenuBarLook(state, moreContrast: moreContrast())
        // The state says so before it changes, so this looks a moment
        // later, on the main queue, when it has.
        watch = state.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.lookAgain() }
        displayWatch = displayOptions
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.lookAgain(askingForContrast: true) }
    }

    /// The setting is read only when macOS says one changed: a look made
    /// for any other reason keeps the answer it has.
    private func lookAgain(askingForContrast: Bool = false) {
        guard let state else { return }
        show(MenuBarLook(state, moreContrast: askingForContrast ? moreContrast() : look.moreContrast))
    }

    /// Publishes `new` unless it's what is shown already.
    func show(_ new: MenuBarLook) {
        if new != look { look = new }
    }
}

/// The menu bar icon, with today's keystrokes beside it if chosen. Only
/// this label watches the counts, so typing doesn't re-lay out the menu.
private struct MenuBarLabel: View {
    @ObservedObject var item: MenuBarItem
    let stats: StatsStore

    var body: some View {
        let look = item.look
        let icon = Image(nsImage: look.icon)
        if look.count || look.speed {
            KeystrokeLabel(stats: stats, icon: icon, name: look.icon.accessibilityDescription ?? "ThockBox",
                           count: look.count, speed: look.speed)
        } else {
            icon
        }
    }
}

/// Watches the counts only while they're shown, so typing doesn't rebuild
/// the label when the count is off.
private struct KeystrokeLabel: View {
    @ObservedObject var stats: StatsStore
    let icon: Image
    /// What the icon alone is called: "ThockBox, sounds on".
    let name: String
    let count: Bool
    let speed: Bool

    var body: some View {
        let today = count ? stats.shown.today : nil
        let wordsPerMinute = speed ? stats.shown.wordsPerMinute : nil
        Label {
            Text(MenuBarText.text(today: today, wordsPerMinute: wordsPerMinute))
                .monospacedDigit()
        } icon: {
            icon
        }
        .labelStyle(.titleAndIcon)
        // With text beside it the item was called by the text alone,
        // "1.2K": not whose it is, nor whether sounds are on.
        .accessibilityLabel(MenuBarText.spoken(name: name, today: today, wordsPerMinute: wordsPerMinute))
    }
}

/// What sits beside the menu bar icon: "1.2K", "62 wpm", or "1.2K · 62 wpm".
enum MenuBarText {
    static func text(today: Int?, wordsPerMinute: Int?) -> String {
        var parts: [String] = []
        if let today { parts.append(today.formatted(.number.notation(.compactName))) }
        if let wordsPerMinute { parts.append("\(wordsPerMinute.formatted()) wpm") }
        return parts.joined(separator: " · ")
    }

    /// The same for VoiceOver, after the icon's own name: "ThockBox, sounds
    /// on, about 1,200 keystrokes today, 62 words per minute". The count
    /// as a number, since "1.2K" is spoken as it's spelled, and as much of
    /// it as is shown: the name then changes when the text beside the icon
    /// does, and not twice a second while you type.
    ///
    /// `shown` is the count as it's written beside the icon, which tests
    /// give: it's cut short at a thousand in English and not until a
    /// million in German, and "about" is only for a count cut short.
    static func spoken(name: String, today: Int?, wordsPerMinute: Int?, shown: String? = nil) -> String {
        var parts = [name]
        if let today {
            let shown = shown ?? today.formatted(.number.notation(.compactName))
            parts.append(showsEveryDigit(of: today, in: shown) ? "\(KeystrokeChart.spoken(today)) today"
                         : "about \(KeystrokeChart.spoken(shownCount(today, in: shown))) today")
        }
        if let wordsPerMinute {
            parts.append("\(wordsPerMinute.formatted()) \(wordsPerMinute == 1 ? "word" : "words") per minute")
        }
        return parts.joined(separator: ", ")
    }

    /// Whether `text` is `count` written out, every digit of it and in
    /// whichever digits: "1234" or "١٢٣٤", not "1.2K".
    static func showsEveryDigit(of count: Int, in text: String) -> Bool {
        text.unicodeScalars.compactMap(digit) == String(count.magnitude).compactMap(\.wholeNumberValue)
    }

    /// The digit a character is: 0 to 9 in any script's decimal digits,
    /// and in the Han ones (〇 一 二), which a region can be set to write
    /// and which aren't decimal digits to Unicode. Not what stands for
    /// more (十, 万), or for a part (½); nor what only has a digit's value
    /// and isn't one a count is written in (², ①, Ⅷ, 壹): beside a count
    /// it was read as one more digit of it.
    private static func digit(_ scalar: Unicode.Scalar) -> Int? {
        if let han = hanDigits.firstIndex(of: scalar) { return han }
        guard scalar.properties.generalCategory == .decimalNumber, let value = scalar.properties.numericValue else { return nil }
        return Int(value)
    }

    private static let hanDigits: [Unicode.Scalar] = ["〇", "一", "二", "三", "四", "五", "六", "七", "八", "九"]

    /// The count that the text beside the icon stands for: 1,234 is shown
    /// as "1.2K", which is 1,200. Read from the text itself: its digits,
    /// at the power of ten that comes nearest the count. "1.2K" is 12 and
    /// 1,234 is nearest 12 hundreds; "1.2L" is 12 and 123,456 is nearest
    /// 12 ten-thousands.
    ///
    /// It was worked out in thousands, millions and so on. ThockBox
    /// speaks English, and writes a count as the region does: India's
    /// counts in lakhs and crores, and "1.2L" was said as "about 123,000",
    /// a digit more than is there to see. Going by the text holds for
    /// whatever a language writes ("12万", "1,2 Mio.").
    static func shownCount(_ count: Int, in shown: String) -> Int {
        var digits = 0
        for digit in shown.unicodeScalars.compactMap(digit) {
            let (tens, tooMany) = digits.multipliedReportingOverflow(by: 10)
            let (sum, tooMuch) = tens.addingReportingOverflow(digit)
            guard !tooMany, !tooMuch else { return count }
            digits = sum
        }
        // No number in it, or none to go by.
        guard digits > 0, count > 0 else { return count }
        var nearest = digits
        var next = digits
        while true {
            let (larger, over) = next.multipliedReportingOverflow(by: 10)
            // Ten times as much is more than a count can be. If that's
            // nearer all the same, the text was rounded up past the most
            // one can be, and that is what's said: not a tenth of it.
            guard !over else {
                return abs(Double(nearest) * 10 - Double(count)) < abs(Double(nearest) - Double(count)) ? .max : nearest
            }
            next = larger
            guard next.distance(to: count).magnitude < nearest.distance(to: count).magnitude else { break }
            nearest = next
        }
        return nearest
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Read first: what started this copy can only be told while it
        // finishes launching. Ask macOS directly rather than UserDefaults,
        // which may be stale if changed in System Settings › Login Items.
        let launch = Launch.current(opensAtLogin: AppState.shared.loginItemIsOn())
        AppState.shared.startUp()
        // After startUp, which adds the key listener's own mouse monitor:
        // the monitor added last is asked first, and this one has to keep
        // a click on the icon from that one (see IconClick).
        IconClick.install(state: AppState.shared)
        DockIcon.install(state: AppState.shared)
        Updater.shared.startUp()
        // New installs get the welcome window (Accessibility access, pick a
        // sound) until they finish it; updates that need the grant again
        // open Settings. Otherwise start in the menu bar.
        // After any other update, What's New lists what changed.
        let defaults = UserDefaults.standard
        let isNew = WelcomeWindow.isNeeded()
        // A version that installed itself opens no window: its notes wait
        // in the menu.
        let notes = WhatsNew.afterLaunch(
            usedBefore: !isNew, unattended: CommandLine.arguments.contains(Relaunch.unattendedUpdateArgument))
        Updater.shared.refreshUnseenNotes()
        if let waiting = Updater.shared.unseenNotes {
            klog.notice("what's new in \(waiting.version, privacy: .public) waits in the menu: \(waiting.items.count, privacy: .public) notes")
        }
        if isNew {
            WelcomeWindow.shared.show(askingForAccess: true)
        } else if defaults.bool(forKey: MainWindow.needsAccessAgainKey) {
            defaults.set(false, forKey: MainWindow.needsAccessAgainKey)
            MainWindow.shared.show(askingForAccess: true)
        } else if let notes {
            WhatsNewWindow.shared.show(notes)
        } else if Launch.opensSettings(iconShown: AppState.shared.showMenuBarIcon, launch: launch) {
            // No menu bar icon to start in: see Launch.opensSettings.
            MainWindow.shared.show()
        }
        klog.notice("launch: \(String(describing: launch), privacy: .public), menu bar icon \(AppState.shared.showMenuBarIcon ? "shown" : "hidden", privacy: .public), Settings \(MainWindow.shared.isOpen ? "open" : "closed", privacy: .public)")
    }

    /// Opening ThockBox again (Finder, Launchpad, Spotlight, Dock) while it's
    /// running brings up the settings window, unless another of its windows
    /// is up: then it just comes forward.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let showsSettings = MainWindow.reopenOpensSettings
        klog.notice("opened again: \(showsSettings ? "showing Settings" : "a window is already up", privacy: .public)")
        if showsSettings {
            MainWindow.shared.show()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.flushStats()
    }

    func application(_ sender: NSApplication, delegateHandlesKey key: String) -> Bool {
        ["soundsEnabled", "soundPack", "soundVolume", "mouseClicks", "scrollSounds", "returnDing", "muteDuringCalls", "muteDuringMeetings", "muteWhileMedia", "muteWhileGaming", "headphonesOnly",
         "muteWhenLocked", "muteWhileSharing", "muteAfterIdle", "automaticallyMuted", "muteReason", "offUntil", "keystrokesToday",
         "keystrokesTotal"].contains(key)
    }

    @objc var soundsEnabled: Bool {
        get { AppState.shared.enabled }
        // Off from a script is off until something turns sounds on again,
        // so it also ends a timed off that would have brought them back.
        set { if newValue { AppState.shared.enabled = true } else { AppState.shared.turnOff() } }
    }

    @objc var soundPack: String {
        get { AppState.shared.currentPack?.id ?? AppState.shared.selectedPackID }
        set {
            let state = AppState.shared
            guard let pack = Self.switchSet(called: newValue, in: state.packs) else {
                // Tell the script: a misspelt name used to look as if it had worked.
                let command = NSScriptCommand.current()
                command?.scriptErrorNumber = errAEWriteDenied
                command?.scriptErrorString = "ThockBox has no switch set called “\(newValue)”."
                return
            }
            state.selectPackFromElsewhere(pack.id)
        }
    }

    /// The set a script means by `name`: the one with that ID, otherwise the
    /// first with that display name, whatever its capitals. IDs come first
    /// because `sound pack` reads back as an ID, and a set of your own can
    /// be named like another set's ID (a folder called "cream").
    static func switchSet(called name: String, in packs: [SoundPack]) -> SoundPack? {
        packs.first { $0.id == name } ?? packs.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    @objc var soundVolume: Double {
        get { Double(AppState.shared.volume) }
        // A script can send any real number, and "not a number" (NaN, which
        // JavaScript for Automation passes on) goes through min and max
        // unchanged. A volume that isn't a number crashes Settings › Sound.
        set { if !newValue.isNaN { AppState.shared.volume = Float(min(max(newValue, 0), 1)) } }
    }

    @objc var muteAfterIdle: Int {
        get { AppState.shared.idleTimeoutMinutes }
        set { AppState.shared.idleTimeoutMinutes = AppState.nearestIdleTimeout(newValue) }
    }

    @objc var mouseClicks: Bool {
        get { AppState.shared.mouseClicks }
        set { AppState.shared.mouseClicks = newValue }
    }

    @objc var scrollSounds: Bool {
        get { AppState.shared.scrollSounds }
        set { AppState.shared.scrollSounds = newValue }
    }

    @objc var returnDing: Bool {
        get { AppState.shared.returnDing }
        set { AppState.shared.returnDing = newValue }
    }

    @objc var muteDuringCalls: Bool {
        get { AppState.shared.muteDuringCalls }
        set { AppState.shared.muteDuringCalls = newValue }
    }

    @objc var muteWhileGaming: Bool {
        get { AppState.shared.muteWhileGaming }
        set { AppState.shared.muteWhileGaming = newValue }
    }

    @objc var muteWhileMedia: Bool {
        get { AppState.shared.muteWhileMedia }
        set { AppState.shared.muteWhileMedia = newValue }
    }

    @objc var muteDuringMeetings: Bool {
        get { AppState.shared.muteDuringMeetings }
        set { AppState.shared.muteDuringMeetings = newValue }
    }

    @objc var headphonesOnly: Bool {
        get { AppState.shared.headphonesOnly }
        set { AppState.shared.headphonesOnly = newValue }
    }

    @objc var muteWhileSharing: Bool {
        get { AppState.shared.muteWhileSharing }
        set { AppState.shared.muteWhileSharing = newValue }
    }

    @objc var muteWhenLocked: Bool {
        get { AppState.shared.muteWhenLocked }
        set { AppState.shared.muteWhenLocked = newValue }
    }

    @objc var automaticallyMuted: Bool { AppState.shared.isAutomaticallyMuted }

    /// Setting a future date turns sounds off until then, like Turn Off For;
    /// missing value (or a time that has passed) turns them on.
    /// Typed `Any?` because the value comes from outside the app. The
    /// dictionary lets a script send a date or missing value, which arrives
    /// as nil; but key-value coding passes on whatever it's handed, and a
    /// setter typed `Date?` crashes on anything else (NSNull, text).
    @objc var offUntil: Any? {
        get { AppState.shared.offUntil }
        set {
            switch newValue {
            case let date as Date where date > Date():
                AppState.shared.turnOff(for: date.timeIntervalSinceNow)
            case nil, is NSNull, is Date:
                AppState.shared.enabled = true
            default:
                break // not a date: leave sounds as they are
            }
        }
    }

    @objc var muteReason: String { AppState.shared.automaticMute?.message ?? "" }

    @objc var keystrokesToday: Int { AppState.shared.stats.shown.today }

    @objc var keystrokesTotal: Int { AppState.shared.stats.shown.total }
}

/// Headless verification used by `make test`: loads every pack, checks all
/// samples decode, and audibly plays a short demo of each set.
enum AudioSmokeTest {
    static func run() -> Never {
        let dir = AppState.soundsDirectory()
        let packs = SoundPack.discover(in: dir)
        guard !packs.isEmpty else {
            print("FAIL: no sound packs found in \(dir.path)")
            exit(1)
        }
        let engine = SoundEngine()
        engine.volume = 0.6
        do { try engine.start() } catch {
            print("FAIL: audio engine did not start: \(error)")
            exit(1)
        }
        var failures = 0
        for pack in packs {
            engine.load(pack: pack)
            var played = 0, missing = 0
            for cls in [KeyClass.row1, .row2, .row3, .space, .enter, .backspace] {
                if engine.playKey(keyClass: cls, up: false, x: Float.random(in: 0...1)) {
                    played += 1
                } else {
                    missing += 1
                }
                Thread.sleep(forTimeInterval: 0.09)
                _ = engine.playKey(keyClass: cls, up: true, x: 0.5)
                Thread.sleep(forTimeInterval: 0.05)
            }
            let hasUp = !pack.samples(for: .default, up: true).isEmpty
            print("pack \(pack.id): \(played) classes played, \(missing) missing, keyup=\(hasUp ? "yes" : "no")")
            if played == 0 { failures += 1 }
        }
        engine.loadExtras(from: dir.appendingPathComponent("_extras"))
        engine.playExtra(named: "ding")
        Thread.sleep(forTimeInterval: 0.8)
        print(failures == 0 ? "OK: \(packs.count) packs verified" : "FAIL: \(failures) packs unplayable")
        exit(failures == 0 ? 0 : 1)
    }
}
