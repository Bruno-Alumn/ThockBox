import AppKit
import XCTest
@testable import Thockbox

final class AppStateTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func keyDown(_ state: AppState, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        state.handle(.keyDown(keycode: code, isRepeat: false, flags: flags))
    }

    /// Key presses counted today, read back through the stats store.
    private func counted(_ state: AppState) -> Int {
        state.stats.flush()
        return defaults.integer(forKey: "statsToday")
    }

    /// Loads the bundled sets from the checkout, and none of this Mac's own.
    /// `reloadPacks()` looks in the folder the tests were launched from and
    /// in Application Support: started from anywhere but the package root it
    /// finds no sets, and a set the user added there joins the bundled ones.
    private func loadBundledSets(_ state: AppState, file: StaticString = #filePath, line: UInt = #line) throws {
        let sounds = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
        let nothingAdded = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThockboxTests-no-sets-\(UUID().uuidString)")
        state.reloadPacks(bundled: sounds, added: nothingAdded)
        // Two, or the tests that use this have nothing to switch between.
        _ = try XCTUnwrap(state.packs.count >= 2 ? state.packs : nil,
                          "needs two bundled sets, found \(state.packs.map(\.id))", file: file, line: line)
    }

    func testFirstLaunchDefaults() {
        let state = AppState(defaults: defaults)
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(state.volume, 0.55)
        XCTAssertEqual(state.selectedPackID, "cream")
        XCTAssertEqual(state.idleTimeoutMinutes, 0)
        XCTAssertFalse(state.mouseClicks)
    }

    func testScrollSoundsListenOnlyWhenOn() {
        let state = AppState(defaults: defaults)
        XCTAssertFalse(state.scrollSounds, "off by default")
        XCTAssertFalse(state.listener.listensToScroll)
        state.scrollSounds = true
        XCTAssertTrue(state.listener.listensToScroll)
        XCTAssertTrue(AppState(defaults: defaults).scrollSounds, "saved")
    }

    func testSetChangesFromElsewhereNotifyOnlyWhenAsked() {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        let other = "holy-panda"
        XCTAssertFalse(state.notifySetChanges, "off by default")
        XCTAssertFalse(state.selectPackFromElsewhere(other))
        XCTAssertEqual(state.selectedPackID, other)

        state.notifySetChanges = true
        XCTAssertFalse(state.selectPackFromElsewhere(other), "no change, no notification")
        XCTAssertTrue(state.selectPackFromElsewhere("cream"))
    }

    /// An app with its own set plays it while in front; others play the
    /// selected set, and the choice is saved.
    func testAppSetsFollowTheFrontApp() throws {
        let state = AppState(defaults: defaults)
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        state.selectedPackID = sets[0]
        state.appPacks = ["com.apple.Terminal": sets[1]]
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.playingPack?.id, sets[1])
        state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
        XCTAssertEqual(state.playingPack?.id, sets[0])
        XCTAssertEqual(AppState(defaults: defaults).appPacks, ["com.apple.Terminal": sets[1]])
    }

    /// Picking a set while the app in front has a set of its own (from the
    /// menu, or with the next-set shortcut) plays a sample of the set
    /// picked. It used to play the app's set, as if that were how the new
    /// one sounds. The app's set is back once the sample has played.
    func testTheSampleIsOfTheSetPicked() throws {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        guard sets.count >= 3 else { return XCTFail("needs three bundled sets, found \(sets)") }
        state.selectedPackID = sets[0]
        state.appPacks = ["com.apple.Terminal": sets[1]]
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.loadedPackID, sets[1])

        state.selectedPackID = sets[2]
        XCTAssertEqual(state.loadedPackID, sets[2], "what the sample plays")
        XCTAssertEqual(state.playingPack?.id, sets[1], "Terminal still has its own")
        let deadline = Date().addingTimeInterval(10)
        while state.loadedPackID != sets[1], Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(state.loadedPackID, sets[1], "Terminal's set again after the sample")

        // A change nobody is there to hear (a Focus, the day's set) loads
        // nothing but what plays.
        state.selectPackFromElsewhere(sets[0], preview: false)
        XCTAssertEqual(state.loadedPackID, sets[1])
        // With ThockBox's own window in front, the picked set is what plays.
        state.ownAppActive = true
        state.selectedPackID = sets[2]
        XCTAssertEqual(state.loadedPackID, sets[2])
        XCTAssertEqual(state.playingPack?.id, sets[2])
    }

    /// A set that's gone (removed in Finder) falls back to the selected one.
    func testAMissingAppSetFallsBack() throws {
        let state = AppState(defaults: defaults)
        try loadBundledSets(state)
        state.appPacks = ["com.apple.Terminal": "no-such-set"]
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.playingPack?.id, state.currentPack?.id)
    }

    /// The next-set shortcut steps through the sets in order and wraps.
    func testNextSetWrapsAround() throws {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        state.selectedPackID = sets[sets.count - 2]
        state.switchToNextSet()
        XCTAssertEqual(state.selectedPackID, sets.last)
        state.switchToNextSet()
        XCTAssertEqual(state.selectedPackID, sets.first, "wraps to the first")
    }

    /// With a set each day, the first check on a new day moves to the next
    /// set; more checks that day, or the option off, change nothing.
    func testANewSetEachDay() throws {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        state.selectedPackID = sets[0]
        // Noon, so an hour later is still the same day whenever this runs.
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        state.rotateSetIfNewDay(now: today.addingTimeInterval(86_400))
        XCTAssertEqual(state.selectedPackID, sets[0], "off by default")

        state.newSetEachDay = true
        state.rotateSetIfNewDay(now: today)
        XCTAssertEqual(state.selectedPackID, sets[0], "turning it on keeps today's set")
        state.rotateSetIfNewDay(now: today.addingTimeInterval(86_400))
        XCTAssertEqual(state.selectedPackID, sets[1], "next day, next set")
        state.rotateSetIfNewDay(now: today.addingTimeInterval(86_400 + 3600))
        XCTAssertEqual(state.selectedPackID, sets[1], "once a day")
    }

    /// The date going back a day (flying west over midnight, the clock set
    /// back) isn't a new day: the set stays, and stays when the date comes
    /// back to the day it was chosen on. It used to change both times.
    func testTheDateGoingBackKeepsTheDaysSet() {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        state.reloadPacks()
        let sets = state.packs.map(\.id)
        guard sets.count >= 3 else { return XCTFail("needs three bundled sets, found \(sets)") }
        state.selectedPackID = sets[0]
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        state.newSetEachDay = true
        state.rotateSetIfNewDay(now: today.addingTimeInterval(86_400))
        XCTAssertEqual(state.selectedPackID, sets[1])
        state.rotateSetIfNewDay(now: today)
        XCTAssertEqual(state.selectedPackID, sets[1], "back on yesterday's date: it had its set")
        state.rotateSetIfNewDay(now: today.addingTimeInterval(86_400))
        XCTAssertEqual(state.selectedPackID, sets[1], "and so has the day it comes back to")
        state.rotateSetIfNewDay(now: today.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(state.selectedPackID, sets[2], "the next new day")
        // Weeks back isn't a time zone: the clock was wrong, and waiting for
        // it to catch up would stop the sets changing for as long.
        state.rotateSetIfNewDay(now: today.addingTimeInterval(-30 * 86_400))
        XCTAssertNotEqual(state.selectedPackID, sets[2])
    }

    /// Volume steps by 10%, lands on round values, and never goes silent.
    func testVolumeSteps() {
        let state = AppState(defaults: defaults)
        state.volume = 0.55
        state.stepVolume(by: 0.1)
        XCTAssertEqual(state.volume, 0.65, accuracy: 0.001)
        state.volume = 0.98
        state.stepVolume(by: 0.1)
        XCTAssertEqual(state.volume, 1)
        state.volume = 0.1
        state.stepVolume(by: -0.1)
        XCTAssertEqual(state.volume, 0.05, accuracy: 0.001, "a step down never mutes")
    }

    /// The slider goes below the 5% a step down stops at. Volume down from
    /// there used to turn it up to 5%.
    func testVolumeDownNeverTurnsItUp() {
        let state = AppState(defaults: defaults)
        state.volume = 0
        state.stepVolume(by: -0.1)
        XCTAssertEqual(state.volume, 0)
        state.volume = 0.02
        state.stepVolume(by: -0.1)
        XCTAssertEqual(state.volume, 0.02)
        state.stepVolume(by: 0.1)
        XCTAssertEqual(state.volume, 0.1, accuracy: 0.001, "up still steps")
    }

    func testVolumeShortcutsAreSaved() {
        let state = AppState(defaults: defaults)
        XCTAssertNil(state.volumeUpShortcut)
        let up = Shortcut(keyCode: 126, flags: [.control, .command], key: "↑")
        state.volumeUpShortcut = up
        XCTAssertEqual(AppState(defaults: defaults).volumeUpShortcut, up)
        XCTAssertTrue(state.allShortcuts.contains(up))
    }

    func testNextSetShortcutIsSavedAndOffByDefault() {
        let state = AppState(defaults: defaults)
        XCTAssertNil(state.nextSetShortcut)
        let shortcut = Shortcut(keyCode: 45, flags: [.control, .command], key: "N")
        state.nextSetShortcut = shortcut
        XCTAssertEqual(AppState(defaults: defaults).nextSetShortcut, shortcut)
        state.nextSetShortcut = nil
        XCTAssertNil(AppState(defaults: defaults).nextSetShortcut)
    }

    func testUntilMorningIsTheNextEightAM() {
        let calendar = Calendar(identifier: .gregorian)
        let evening = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 23))!
        XCTAssertEqual(AppState.untilMorning(from: evening, calendar: calendar), 9 * 3600)
        let earlyHours = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 2))!
        XCTAssertEqual(AppState.untilMorning(from: earlyHours, calendar: calendar), 6 * 3600, "the same morning")
    }

    /// It's 8 on the clock the morning after the clocks change too: an hour
    /// sooner in spring and an hour later in autumn, not nine hours on.
    func testUntilMorningAcrossAClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let spring = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 8, hour: 23)))
        XCTAssertEqual(AppState.untilMorning(from: spring, calendar: calendar), 8 * 3600)
        let autumn = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 11, day: 1, hour: 23)))
        XCTAssertEqual(AppState.untilMorning(from: autumn, calendar: calendar), 10 * 3600)
    }

    func testKeyReleaseSoundsAreOnByDefaultAndSaved() {
        XCTAssertTrue(AppState(defaults: defaults).keyReleaseSounds)
        AppState(defaults: defaults).keyReleaseSounds = false
        XCTAssertFalse(AppState(defaults: defaults).keyReleaseSounds)
    }

    func testKeysTypedByOtherAppsPlayByDefaultAndTheChoiceReachesTheListener() {
        let state = AppState(defaults: defaults)
        XCTAssertTrue(state.generatedKeySounds)
        XCTAssertFalse(state.listener.ignoresGeneratedKeys)
        state.generatedKeySounds = false
        XCTAssertTrue(state.listener.ignoresGeneratedKeys)
        XCTAssertFalse(AppState(defaults: defaults).generatedKeySounds, "saved")
    }

    func testStoredValuesAreClampedOnLoad() {
        defaults.set(5.0, forKey: "volume")
        defaults.set(-9.0, forKey: "toneX")
        defaults.set(999.0, forKey: "pitchVariation")
        defaults.set(-3, forKey: "idleTimeoutMinutes")
        let state = AppState(defaults: defaults)
        XCTAssertEqual(state.volume, 1)
        XCTAssertEqual(state.toneX, -1)
        XCTAssertEqual(state.pitchVariation, 150)
        XCTAssertEqual(state.idleTimeoutMinutes, 0)
    }

    /// "No typing for" offers six timeouts. A saved one that isn't among
    /// them (written by hand, or by a script in a version that didn't round
    /// it) left the picker showing nothing: it becomes the nearest offered.
    func testASavedIdleTimeoutIsOneThePickerOffers() {
        for (saved, shown) in [(10, 5), (12, 15), (45, 30), (240, 60), (Int.max, 60), (Int.min, 0), (15, 15), (0, 0)] {
            defaults.set(saved, forKey: "idleTimeoutMinutes")
            let state = AppState(defaults: defaults)
            XCTAssertEqual(state.idleTimeoutMinutes, shown, "saved as \(saved)")
            XCTAssertTrue(AppState.idleTimeoutChoices.contains(state.idleTimeoutMinutes))
        }
    }

    /// "Open at login" that macOS refuses goes back off, and says so with
    /// macOS's reason. It used to go back without a word. When the switch
    /// ends up as asked, there's nothing to say.
    func testOpenAtLoginThatMacOSRefusesSaysWhy() {
        struct Refused: LocalizedError {
            var errorDescription: String? { "Operation not permitted." }
        }
        let state = AppState(defaults: defaults)
        var registered = false
        var refuses = true
        var said: [String] = []
        state.loginItemIsOn = { registered }
        state.setLoginItem = { on in
            if refuses { throw Refused() }
            registered = on
        }
        state.showLoginItemProblem = { turningOn, reason in said.append("\(turningOn ? "on" : "off"): \(reason)") }

        state.launchAtLogin = true
        XCTAssertFalse(state.launchAtLogin, "the switch goes back")
        XCTAssertEqual(said, ["on: Operation not permitted."])
        XCTAssertFalse(AppState(defaults: defaults).launchAtLogin, "and isn't saved as on")

        refuses = false
        state.launchAtLogin = true
        XCTAssertTrue(state.launchAtLogin)
        XCTAssertTrue(registered)
        XCTAssertEqual(said.count, 1, "nothing to say when it works")

        // Changed in System Settings meanwhile: followed, without a word.
        registered = false
        state.reconcileLoginItem()
        XCTAssertFalse(state.launchAtLogin)
        XCTAssertEqual(said.count, 1)

        // An error that still leaves it as asked (macOS reports one for a
        // login item that's there already) isn't a failure to report.
        registered = true
        state.reconcileLoginItem()
        state.setLoginItem = { _ in throw Refused() }
        state.launchAtLogin = false
        XCTAssertTrue(state.launchAtLogin, "still on: macOS refused to remove it")
        XCTAssertEqual(said.last, "off: Operation not permitted.")
        registered = false
        state.reconcileLoginItem()
        state.setLoginItem = { _ in registered = true; throw Refused() }
        state.launchAtLogin = true
        XCTAssertTrue(state.launchAtLogin)
        XCTAssertEqual(said.count, 2, "on, as asked")

        let text = "macOS didn't allow it (Operation not permitted). You can change it yourself in System Settings › General › Login Items."
        XCTAssertEqual(AppState.loginItemProblemText(reason: "Operation not permitted."), text)
        XCTAssertEqual(AppState.loginItemProblemText(reason: "Operation not permitted"), text)
    }

    func testSettingsSurviveARelaunch() {
        let state = AppState(defaults: defaults)
        state.muteModifiers = true
        state.functionKeysAudible = false
        let relaunched = AppState(defaults: defaults)
        XCTAssertTrue(relaunched.muteModifiers)
        XCTAssertFalse(relaunched.functionKeysAudible)
    }

    func testHotkeyTogglesSoundsWithoutCountingAKeystroke() {
        let state = AppState(defaults: defaults)
        keyDown(state, Shortcut.standard.keyCode, [.command, .control])
        XCTAssertFalse(state.enabled)
        state.handle(.keyUp(keycode: Shortcut.standard.keyCode))
        keyDown(state, Shortcut.standard.keyCode, [.command, .control])
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(counted(state), 0)
    }

    /// Turn Off for an Hour comes back by itself, survives a relaunch, and
    /// is cancelled by turning sounds on sooner.
    func testTurnOffForAnHour() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        state.turnOff(for: 3600, now: now)
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(3600))
        XCTAssertTrue(state.status.title.hasPrefix("Sounds off until "))

        state.resumeIfDue(now: now.addingTimeInterval(1800))
        XCTAssertFalse(state.enabled, "not yet")
        XCTAssertNotNil(state.offUntil, "still waiting after an early check")
        XCTAssertEqual(AppState(defaults: defaults).offUntil, now.addingTimeInterval(3600), "kept across a relaunch")

        state.resumeIfDue(now: now.addingTimeInterval(3600))
        XCTAssertTrue(state.enabled)
        XCTAssertNil(state.offUntil)

        state.turnOff(for: 3600, now: now)
        state.enabled = true
        XCTAssertNil(state.offUntil, "turning on by hand cancels it")
        XCTAssertNil(AppState(defaults: defaults).offUntil)
    }

    /// The timer behind Turn Off For counts time awake, not the clock, so it
    /// can fire before the time has come (the clock set back). It has to
    /// wait again then. It never did: a timer still counts as running while
    /// its own block runs, so sounds stayed off until the menu was opened.
    func testATimedOffThatFiresEarlyWaitsAgain() throws {
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600)
        let timer = try XCTUnwrap(state.resumeTimer)
        timer.fire()    // as the run loop fires it, only too soon
        XCTAssertFalse(state.enabled, "not yet")
        XCTAssertNotNil(state.offUntil)
        XCTAssertFalse(timer.isValid, "that one is spent")
        XCTAssertEqual(state.resumeTimer?.isValid, true, "waiting again")
    }

    /// A sleep pushes the timer back by as long as it lasted, so the check
    /// on wake starts the wait again from the clock, even though the timer
    /// is still running. Left alone, sounds came back that much late.
    func testATimedOffIsTimedAgainFromTheClock() throws {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        let before = try XCTUnwrap(state.resumeTimer)
        state.resumeIfDue(now: now.addingTimeInterval(1800))
        let after = try XCTUnwrap(state.resumeTimer)
        XCTAssertFalse(after === before, "a new wait")
        XCTAssertFalse(before.isValid)
        XCTAssertTrue(after.isValid)
        XCTAssertEqual(after.fireDate.timeIntervalSince(now), 3600, accuracy: 0.001, "for the same time")
    }

    /// The clock set ahead past the time a timed off ends brings sounds
    /// back then, not when the timer has counted out what was left of the
    /// hour: until it had, the menu said "Sounds off until" a time gone by.
    /// Set back, the wait is still for the same time.
    func testATimedOffFollowsTheClockBeingChanged() throws {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        state.clockChanged(now: now.addingTimeInterval(-1800))
        XCTAssertFalse(state.enabled, "set back: not yet")
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(3600))
        XCTAssertEqual(state.resumeTimer?.isValid, true)
        state.clockChanged(now: now.addingTimeInterval(2 * 3600))
        XCTAssertTrue(state.enabled, "set ahead, past the time")
        XCTAssertNil(state.offUntil)
        XCTAssertNil(AppState(defaults: defaults).offUntil)
    }

    /// A timed off started while a Focus keeps sounds off, and running out
    /// during it, waits for the Focus: sounds come back when the Focus ends,
    /// not in the middle of it. (One that was already running when the
    /// Focus began is held by the Focus: see
    /// testAFocusThatTurnsSoundsOffHoldsATimedOff.)
    func testATimedOffEndingDuringAFocusWaitsForIt() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.turnOff(for: 3600, now: now)
        state.resumeIfDue(now: now.addingTimeInterval(3600))
        XCTAssertFalse(state.enabled, "the Focus still keeps sounds off")
        XCTAssertNil(state.offUntil, "the timed off itself is over")
        XCTAssertNil(AppState(defaults: defaults).offUntil)
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled, "back on when the Focus ends")
    }

    /// Sounds turned back on in the middle of a Focus that turns them off
    /// aren't kept off by it any more, so a Turn Off For chosen after that
    /// brings them back at the time the menu shows. It waited for the Focus
    /// to end instead, which can be hours later.
    func testATimedOffAfterSoundsWereTurnedBackOnDuringAFocusEndsOnTime() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.enabled = true    // by hand, in the menu
        state.turnOff(for: 900, now: now)
        let relaunched = AppState(defaults: defaults)
        state.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertTrue(state.enabled, "at the time the menu showed")
        XCTAssertNil(state.offUntil)

        relaunched.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertTrue(relaunched.enabled, "also after a relaunch in between")

        // Once the Focus turns sounds off again (macOS applies it again, or
        // another Focus takes over), a timed off waits for it as before.
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.turnOff(for: 900, now: now)
        state.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertFalse(state.enabled, "the Focus keeps sounds off again")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled)
    }

    /// The other way round is unchanged: the Focus ends first, and the timed
    /// off runs on to its time.
    func testAFocusEndingDuringATimedOffLeavesItRunning() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled)
        XCTAssertNotNil(state.offUntil)
        state.resumeIfDue(now: now.addingTimeInterval(3600))
        XCTAssertTrue(state.enabled)
    }

    /// A key release only sounds if its press did. Sounds going off with a
    /// key down leave its release silent, and the press has to be forgotten
    /// with it: kept, it gave that key's next release a click of its own.
    /// ⌥-clicking the menu bar icon off and on again did that every time.
    func testAReleaseThatIsntHeardStillEndsItsPress() {
        let state = AppState(defaults: defaults)
        keyDown(state, 58, [.option])
        XCTAssertEqual(state.heldKeys, [58], "heard: its release will be too")
        state.handle(.optionStatusItemClick)
        XCTAssertFalse(state.enabled)
        state.handle(.keyUp(keycode: 58))
        XCTAssertTrue(state.heldKeys.isEmpty, "⌥ came up with sounds off")
    }

    /// The same for ⌃ and ⌘ of the on/off shortcut, whose releases are
    /// swallowed after it turns sounds off.
    func testSwallowedReleasesEndTheirPressToo() {
        let state = AppState(defaults: defaults)
        keyDown(state, 59, [.control])
        keyDown(state, 55, [.control, .command])
        XCTAssertEqual(state.heldKeys, [59, 55])
        keyDown(state, Shortcut.standard.keyCode, [.control, .command])
        XCTAssertFalse(state.enabled)
        for code in [Shortcut.standard.keyCode, 55, 59] { state.handle(.keyUp(keycode: code)) }
        XCTAssertTrue(state.heldKeys.isEmpty)
    }

    /// And for a key that comes up after a mute began with it down.
    func testAReleaseWhileMutedEndsItsPressToo() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        keyDown(state, 0)
        state.setScreenLocked(true)
        state.handle(.keyUp(keycode: 0))
        XCTAssertTrue(state.heldKeys.isEmpty)
    }

    /// A release can go missing: a password field takes the keyboard while
    /// the key is down. The key's next press ends the old one, also when
    /// that press isn't heard, so its release stays silent.
    func testAPressThatIsntHeardEndsAnEarlierOne() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        keyDown(state, 36)
        XCTAssertEqual(state.heldKeys, [36])
        state.setScreenLocked(true)
        state.handle(.keyDown(keycode: 36, isRepeat: true, flags: []))
        XCTAssertEqual(state.heldKeys, [36], "a repeat is the same press")
        keyDown(state, 36)
        XCTAssertTrue(state.heldKeys.isEmpty)
    }

    /// Tab into a password field is heard going down and never coming up:
    /// the field takes the keyboard while the key is down. The press used
    /// to stay on record until Tab was heard again, and if that was Tab
    /// leaving the field, with its press hidden, the release clicked alone.
    /// A moment after Tab or Return goes down, what's still on record under
    /// secure input is forgotten.
    func testAPressLeftDownWhenAPasswordFieldTakesTheKeyboardIsForgotten() {
        let state = AppState(defaults: defaults)
        var passwordField = false
        state.isSecureInputOn = { passwordField }
        keyDown(state, 0)
        XCTAssertFalse(state.secureInputCheckIsDue, "a letter doesn't move between fields")
        state.handle(.keyUp(keycode: 0))

        keyDown(state, 48)
        XCTAssertTrue(state.secureInputCheckIsDue)
        state.forgetPressesUnderSecureInput()
        XCTAssertEqual(state.heldKeys, [48], "no password field: Tab is only held")
        passwordField = true
        state.forgetPressesUnderSecureInput()
        XCTAssertTrue(state.heldKeys.isEmpty, "its release won't come")

        // The check runs by itself after Return and keypad Enter too.
        for key: UInt16 in [36, 76] {
            passwordField = false
            keyDown(state, key)
            XCTAssertEqual(state.heldKeys, [key])
            passwordField = true
            let deadline = Date().addingTimeInterval(10)
            while !state.heldKeys.isEmpty, Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
            XCTAssertTrue(state.heldKeys.isEmpty, "forgotten \(AppState.secureInputCheckDelay) s after key \(key) went down")
            XCTAssertFalse(state.secureInputCheckIsDue)
        }
    }

    /// Turning sounds on with ⌃⌘K mustn't play releases for K, ⌃ and ⌘
    /// that had no press; the next key press ends that.
    func testShortcutReleasesDontClick() {
        let state = AppState(defaults: defaults)
        state.enabled = false
        keyDown(state, Shortcut.standard.keyCode, [.command, .control])
        XCTAssertTrue(state.enabled)
        XCTAssertTrue(state.suppressedKeyUps.isSuperset(of: [Shortcut.standard.keyCode, 55, 59]))
        state.handle(.keyUp(keycode: 55))
        XCTAssertFalse(state.suppressedKeyUps.contains(55), "used up")
        keyDown(state, 0)
        XCTAssertTrue(state.suppressedKeyUps.isEmpty, "a new press ends it")
    }

    /// A Focus filter turns sounds off or picks a set while the Focus is on,
    /// and the Focus ending (default values) puts back what was there.
    func testFocusFilterAppliesAndRestores() {
        let state = AppState(defaults: defaults)
        state.selectedPackID = "cream"
        state.applyFocusFilter(soundsOn: false, packID: nil)
        XCTAssertFalse(state.enabled)
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled, "back on when the Focus ends")

        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        XCTAssertEqual(state.selectedPackID, "holy-panda")
        state.applyFocusFilter(soundsOn: false, packID: nil)   // switching Focus
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "cream", "the set from before any Focus")
        XCTAssertTrue(state.enabled)

        state.enabled = false
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled, "no Focus active: nothing to put back")
    }

    /// A relaunch during a Focus that turned sounds off still turns them
    /// back on when the Focus ends.
    func testFocusRestoreSurvivesARelaunch() {
        let state = AppState(defaults: defaults)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        XCTAssertFalse(state.enabled)
        let relaunched = AppState(defaults: defaults)
        XCTAssertFalse(relaunched.enabled)
        relaunched.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(relaunched.enabled)
    }

    /// A Focus that only picks a set doesn't turn sounds on, so it neither
    /// undoes turning them off by hand nor cancels a timed off.
    func testSetOnlyFocusLeavesOnOffAlone() {
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600)
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        XCTAssertFalse(state.enabled)
        XCTAssertNotNil(state.offUntil, "the timed off keeps running")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.selectedPackID, "cream", "the set goes back")
    }

    /// A Focus that turns sounds off holds a timed off that was running. The
    /// timer used to turn sounds on in the middle of the Focus, and the
    /// Focus ending then turned them off with nothing to bring them back.
    func testAFocusThatTurnsSoundsOffHoldsATimedOff() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now.addingTimeInterval(600))
        // Held, not left running to be waited out: the menu would go on
        // showing a time at which, with the Focus still on, nothing happens.
        XCTAssertNil(state.offUntil, "held by the Focus")
        state.resumeIfDue(now: now.addingTimeInterval(3600))
        XCTAssertFalse(state.enabled, "the Focus still says off")
        XCTAssertNil(AppState(defaults: defaults).offUntil, "also after a relaunch during the Focus")
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(7200))
        XCTAssertTrue(state.enabled, "the hour was up when the Focus ended")
        XCTAssertNil(state.offUntil)
    }

    /// When the Focus ends first, the timed off carries on to its own time,
    /// also when ThockBox was relaunched during the Focus.
    func testATimedOffCarriesOnAfterAShorterFocus() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now.addingTimeInterval(600))
        let relaunched = AppState(defaults: defaults)
        relaunched.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(1200))
        XCTAssertFalse(relaunched.enabled)
        XCTAssertEqual(relaunched.offUntil?.timeIntervalSince(now) ?? 0, 3600, accuracy: 0.001)
        relaunched.resumeIfDue(now: now.addingTimeInterval(3601))
        XCTAssertTrue(relaunched.enabled)
    }

    /// A timed off started while a Focus holds an earlier one takes its
    /// place, as it does with no Focus on. The Focus ending used to bring
    /// the earlier one's time back: 15 minutes chosen in the menu became
    /// what was left of the hour chosen before the Focus.
    func testATimedOffStartedDuringAFocusReplacesTheOneItHolds() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now.addingTimeInterval(60))
        state.enabled = true   // the menu's Turn Off For needs sounds on
        state.turnOff(for: 900, now: now.addingTimeInterval(120))
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(300))
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(1020), "the time the menu showed")
        state.resumeIfDue(now: now.addingTimeInterval(1020))
        XCTAssertTrue(state.enabled)

        // A longer one, from Shortcuts or a script, isn't cut short either.
        state.turnOff(for: 900, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now.addingTimeInterval(60))
        state.turnOff(for: 7200, now: now.addingTimeInterval(120))
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(300))
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(7320))
        state.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertFalse(state.enabled, "the first one's time means nothing now")
    }

    /// "Off" from a script or a shortcut ends a timed off that a Focus is
    /// holding, as it ends one that's running. The held one used to start
    /// again when the Focus ended and turn sounds back on at its time.
    func testTurningSoundsOffEndsATimedOffAFocusHolds() {
        let now = Date()
        let state = AppState(defaults: defaults)
        for focusEnds in [300.0, 7200] {
            state.enabled = true
            state.turnOff(for: 3600, now: now)
            state.applyFocusFilter(soundsOn: false, packID: nil, now: now.addingTimeInterval(60))
            state.turnOff()
            state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(focusEnds))
            XCTAssertFalse(state.enabled, "the Focus ended after \(focusEnds) s")
            XCTAssertNil(state.offUntil, "nothing is left to turn them back on")
        }
    }

    /// A Focus that turns sounds off, applied while one already does (one
    /// Focus taking over from another, or macOS applying the same one
    /// again), leaves a timed off started during the first running. It was
    /// dropped: sounds that were off before the Focus then stayed off for
    /// good, though the timed off had said when they would come back.
    func testASecondFocusKeepsATimedOffStartedDuringTheFirst() {
        let now = Date()
        let state = AppState(defaults: defaults)
        state.enabled = false
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.turnOff(for: 900, now: now)   // from Shortcuts or a script
        state.applyFocusFilter(soundsOn: false, packID: nil)
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(900), "still running")
        state.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertFalse(state.enabled, "the Focus keeps sounds off")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled, "back on, as the timed off said")

        // And when the second Focus ends first, it runs on to its time.
        state.enabled = false
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.turnOff(for: 900, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled)
        state.resumeIfDue(now: now.addingTimeInterval(900))
        XCTAssertTrue(state.enabled)
    }

    /// Sounds turned off by hand during a Focus that only picks a set stay
    /// off after a second Focus that turns them off: what's put back is
    /// on/off from when a Focus first turned sounds off.
    func testOnOffIsRememberedFromWhenAFocusFirstTurnsSoundsOff() {
        let state = AppState(defaults: defaults)
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        state.enabled = false
        state.applyFocusFilter(soundsOn: false, packID: nil)   // switching Focus
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled, "off by hand before the second Focus")
        XCTAssertEqual(state.selectedPackID, "cream")
    }

    /// Like Klack, the icon dims while sounds are off unless that's turned off.
    func testIconDimsWhenOffByDefault() {
        XCTAssertTrue(AppState(defaults: defaults).dimIconWhenOff)
        AppState(defaults: defaults).dimIconWhenOff = false
        XCTAssertFalse(AppState(defaults: defaults).dimIconWhenOff, "saved")
    }

    func testCustomShortcutReplacesTheDefaultAndMatchesExactly() {
        let state = AppState(defaults: defaults)
        state.toggleShortcut = Shortcut(keyCode: 49, flags: [.option, .command], key: "Space")
        keyDown(state, Shortcut.standard.keyCode, [.command, .control])
        XCTAssertTrue(state.enabled, "the old shortcut no longer toggles")
        keyDown(state, 49, [.option, .command, .shift])
        XCTAssertTrue(state.enabled, "an extra modifier doesn't match")
        keyDown(state, 49, [.option, .command])
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(AppState(defaults: defaults).toggleShortcut.display, "⌥⌘Space", "saved")
    }

    func testKeystrokesCountOnlyWhileSoundsAreOn() {
        let state = AppState(defaults: defaults)
        keyDown(state, 0)
        keyDown(state, 1)
        XCTAssertEqual(counted(state), 2)
        state.enabled = false
        keyDown(state, 2)
        XCTAssertEqual(counted(state), 2)
    }

    func testMutedModifierKeysAreNotCounted() {
        let state = AppState(defaults: defaults)
        state.muteModifiers = true
        keyDown(state, 56)          // shift
        XCTAssertEqual(counted(state), 0)
        keyDown(state, 0)           // a
        XCTAssertEqual(counted(state), 1)
    }

    func testKeyRepeatIsIgnored() {
        let state = AppState(defaults: defaults)
        state.handle(.keyDown(keycode: 0, isRepeat: true, flags: []))
        XCTAssertEqual(counted(state), 0)
    }

    /// Key presses read copies of the settings; a setting changed between
    /// two keys still applies to the second.
    func testASettingChangedBetweenKeysAppliesToTheNextKey() {
        let state = AppState(defaults: defaults)
        keyDown(state, 56)          // shift
        keyDown(state, 122)         // F1
        XCTAssertEqual(counted(state), 2)
        state.muteModifiers = true
        keyDown(state, 56)
        state.functionKeysAudible = false
        keyDown(state, 122)
        XCTAssertEqual(counted(state), 2, "neither is heard now")
        state.muteModifiers = false
        keyDown(state, 56)
        state.functionKeysAudible = true
        keyDown(state, 122)
        XCTAssertEqual(counted(state), 4)
    }
}

final class AutoMuteTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testIdleTimeoutMutesAndTypingUnmutes() {
        let state = AppState(defaults: defaults)
        state.idleTimeoutMinutes = 1
        state.updateAutomaticMute(now: Date().addingTimeInterval(30))
        XCTAssertFalse(state.isAutomaticallyMuted, "not idle yet")
        state.updateAutomaticMute(now: Date().addingTimeInterval(61))
        XCTAssertTrue(state.isAutomaticallyMuted)

        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertFalse(state.isAutomaticallyMuted, "a key press ends idle mute")
    }

    /// It's looked at once, when the time would be up, and not again until
    /// a key is pressed.
    func testAMacLeftAloneIsntWokenForTheIdleMute() throws {
        let state = AppState(defaults: defaults)
        XCTAssertNil(state.idleTimer, "off by default")
        let start = Date()
        state.idleTimeoutMinutes = 1
        let first = try XCTUnwrap(state.idleTimer)
        XCTAssertEqual(first.timeInterval, 0, "once")
        XCTAssertEqual(first.fireDate.timeIntervalSince(start), 60, accuracy: 5)

        // Something was typed 20 s before the time was up.
        state.lookForIdling(now: start.addingTimeInterval(40))
        XCTAssertFalse(state.isAutomaticallyMuted)
        XCTAssertFalse(first.isValid)
        XCTAssertEqual(try XCTUnwrap(state.idleTimer).fireDate.timeIntervalSince(start), 20, accuracy: 5)

        state.lookForIdling(now: start.addingTimeInterval(65))
        XCTAssertEqual(state.automaticMute, .idle)
        XCTAssertNil(state.idleTimer, "nothing to wait for")

        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertNil(state.automaticMute)
        let again = try XCTUnwrap(state.idleTimer, "typing again, it can run out again")
        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertTrue(state.idleTimer === again, "and a key costs nothing extra")

        // The clock set ahead, then put right with nothing typed.
        state.clockChanged(now: Date().addingTimeInterval(3600))
        XCTAssertEqual(state.automaticMute, .idle)
        XCTAssertNil(state.idleTimer)
        state.clockChanged()
        XCTAssertNil(state.automaticMute)
        let last = try XCTUnwrap(state.idleTimer, "the time can run out again")

        // The clock set back: lastActivity is clamped to now so idle muting
        // still fires after the timeout instead of waiting out the rollback.
        let earlier = Date().addingTimeInterval(-3600)
        state.clockChanged(now: earlier)
        XCTAssertNil(state.automaticMute)
        state.lookForIdling(now: earlier.addingTimeInterval(65))
        XCTAssertEqual(state.automaticMute, .idle)

        state.idleTimeoutMinutes = 0
        XCTAssertNil(state.idleTimer)
        XCTAssertFalse(last.isValid)
    }

    /// A timer stands still while the Mac sleeps, and the time without
    /// typing doesn't: what's left of it is worked out again on waking.
    func testTheIdleMuteCountsTheTimeAsleep() throws {
        let state = AppState(defaults: defaults)
        state.idleTimeoutMinutes = 30
        let start = Date()
        state.macWoke(now: start.addingTimeInterval(26 * 60))
        XCTAssertNil(state.automaticMute)
        XCTAssertEqual(try XCTUnwrap(state.idleTimer).fireDate.timeIntervalSince(start), 4 * 60, accuracy: 5)

        state.macWoke(now: start.addingTimeInterval(2 * 3600))
        XCTAssertEqual(state.automaticMute, .idle)
        XCTAssertNil(state.idleTimer, "nothing to wait for")
        state.macWoke(now: start.addingTimeInterval(3 * 3600))
        XCTAssertNil(state.idleTimer)
        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertNil(state.automaticMute)
        XCTAssertNotNil(state.idleTimer)
    }

    /// The same when something else mutes as well: the time runs out again
    /// after the next key.
    func testTheIdleMuteComesBackUnderAnotherReason() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        state.idleTimeoutMinutes = 1
        state.setScreenLocked(true)
        state.lookForIdling(now: Date().addingTimeInterval(65))
        XCTAssertEqual(state.automaticMute, .screenLocked)
        XCTAssertNil(state.idleTimer)
        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertNotNil(state.idleTimer)
        state.setScreenLocked(false)
        XCTAssertNil(state.automaticMute)
        state.lookForIdling(now: Date().addingTimeInterval(65))
        XCTAssertEqual(state.automaticMute, .idle)
    }

    /// A grant is looked for often while someone may be giving it, and
    /// seldom on a Mac where nobody does.
    func testAccessIsLookedForLessOftenAfterAWhile() {
        XCTAssertEqual(AppState.accessibilityInterval(trusted: false, waited: 0), 2)
        XCTAssertEqual(AppState.accessibilityInterval(trusted: false, waited: 599), 2)
        XCTAssertEqual(AppState.accessibilityInterval(trusted: false, waited: 600), 30)
        XCTAssertEqual(AppState.accessibilityInterval(trusted: false, waited: -60), 2, "the clock was set back")
        XCTAssertEqual(AppState.accessibilityInterval(trusted: true, waited: 0), 30)
    }

    /// Opening the menu or going to System Settings, where access is given,
    /// has it looked for often again, however long nobody gave it.
    func testAccessIsLookedForOftenAgainWhereItsGiven() throws {
        let state = AppState(defaults: defaults)
        defer { state.accessibilityTimer?.invalidate() }
        state.setFrontApp(id: "com.apple.systempreferences", name: "System Settings")
        XCTAssertNil(state.accessibilityTimer, "not before it's looked for at all")
        for comeBack in [{ state.setFrontApp(id: "com.apple.systempreferences", name: "System Settings") },
                         { state.expectAccessSoon() }] {
            state.scheduleAccessibilityCheck(waited: 3600)
            let seldom = try XCTUnwrap(state.accessibilityTimer)
            XCTAssertEqual(seldom.timeInterval, 30)
            state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
            XCTAssertTrue(state.accessibilityTimer === seldom)
            comeBack()
            XCTAssertFalse(seldom.isValid)
            let often = try XCTUnwrap(state.accessibilityTimer)
            XCTAssertEqual(often.timeInterval, 2)
            comeBack()
            XCTAssertTrue(state.accessibilityTimer === often, "already often")
        }
    }

    func testIdleMuteIsOffByDefault() {
        let state = AppState(defaults: defaults)
        state.updateAutomaticMute(now: Date().addingTimeInterval(86_400))
        XCTAssertFalse(state.isAutomaticallyMuted)
    }

    func testScreenLockMutesOnlyWhenEnabled() {
        let state = AppState(defaults: defaults)
        state.setScreenLocked(true)
        XCTAssertFalse(state.isAutomaticallyMuted, "mute-when-locked is off")
        state.setScreenLocked(false)

        state.muteWhenLocked = true
        state.setScreenLocked(true)
        XCTAssertTrue(state.isAutomaticallyMuted)
        state.setScreenLocked(false)
        XCTAssertFalse(state.isAutomaticallyMuted)
    }

    func testTurningMuteWhenLockedOnWhileLockedMutesRightAway() {
        let state = AppState(defaults: defaults)
        state.setScreenLocked(true)
        state.muteWhenLocked = true
        XCTAssertTrue(state.isAutomaticallyMuted)
    }

    func testMicrophoneMutesOnlyWhenEnabledAndUntilItStops() {
        let state = AppState(defaults: defaults)
        state.setMicrophoneInUse(true)
        XCTAssertFalse(state.isAutomaticallyMuted, "mute-during-calls is off")

        state.watchesAudioActivity = false
        state.muteDuringCalls = true
        state.setMicrophoneInUse(true)
        XCTAssertTrue(state.isAutomaticallyMuted)
        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertTrue(state.isAutomaticallyMuted, "typing doesn't end a call mute")
        state.setMicrophoneInUse(false)
        XCTAssertFalse(state.isAutomaticallyMuted)
    }

    /// An app that holds sound open while silent can be ignored; the mute
    /// then only follows the others.
    func testIgnoredMediaAppsDontMute() {
        let state = AppState(defaults: defaults)
        state.watchesAudioActivity = false
        state.muteWhileMedia = true
        state.setPlayingApps(["com.example.callapp"])
        XCTAssertEqual(state.automaticMute, .media("com.example.callapp"), "named (by bundle ID when not installed)")
        state.ignoredMediaApps = ["com.example.callapp"]
        XCTAssertNil(state.automaticMute, "only an ignored app is playing")
        state.setPlayingApps(["com.example.callapp", "com.example.music"])
        XCTAssertEqual(state.automaticMute, .media("com.example.music"), "another app still counts")
        XCTAssertEqual(AppState(defaults: defaults).ignoredMediaApps, ["com.example.callapp"], "saved")
        state.ignoredMediaApps = []
        XCTAssertEqual(state.automaticMute, .media(nil), "two apps: not named")
        XCTAssertEqual(PlaybackStatus.muted(.media("Spotify")).title, "Muted while Spotify plays")
    }

    /// Up to 2.3.0 a browser's sound was listed as its helper's, and
    /// that's the name it was unchecked under. Now that it counts as the
    /// browser, the helper's name is never playing: the choice would have
    /// stopped working, and the page left open would mute ThockBox again.
    func testIgnoringAHelperCarriesOverToItsApp() {
        let state = AppState(defaults: defaults)
        state.watchesAudioActivity = false
        state.muteWhileMedia = true
        state.ignoredMediaApps = ["com.apple.WebKit.GPU", "com.example.callapp"]
        state.setPlayingApps(["com.example.browser"], helpers: ["com.apple.WebKit.GPU": ["com.example.browser"]])
        XCTAssertEqual(state.ignoredMediaApps, ["com.example.browser", "com.example.callapp"])
        XCTAssertNil(state.automaticMute, "still ignored")
        XCTAssertEqual(AppState(defaults: defaults).ignoredMediaApps, ["com.example.browser", "com.example.callapp"],
                       "saved")
    }

    /// The one name stood for every app showing a web page: with two of
    /// them playing, both were ignored, and both still are.
    func testIgnoringAHelperCarriesOverToEveryAppItPlaysFor() {
        let state = AppState(defaults: defaults)
        state.watchesAudioActivity = false
        state.muteWhileMedia = true
        state.ignoredMediaApps = ["com.apple.WebKit.GPU"]
        state.setPlayingApps(["com.example.browser", "com.example.mail", "com.example.music"],
                             helpers: ["com.apple.WebKit.GPU": ["com.example.browser", "com.example.mail"]])
        XCTAssertEqual(state.ignoredMediaApps, ["com.example.browser", "com.example.mail"])
        XCTAssertEqual(state.automaticMute, .media("com.example.music"), "the app that wasn't ignored still counts")
    }

    /// A helper that was never unchecked changes nothing: its app counts.
    func testAHelpersAppCountsUnlessIgnored() {
        let state = AppState(defaults: defaults)
        state.watchesAudioActivity = false
        state.muteWhileMedia = true
        state.setPlayingApps(["com.example.browser"], helpers: ["com.apple.WebKit.GPU": ["com.example.browser"]])
        XCTAssertEqual(state.ignoredMediaApps, [])
        XCTAssertEqual(state.automaticMute, .media("com.example.browser"))
    }

    func testMediaMutesOnlyWhenEnabledAndUntilItStops() {
        let state = AppState(defaults: defaults)
        state.setMediaPlaying(true)
        XCTAssertFalse(state.isAutomaticallyMuted, "mute-while-media is off")

        state.watchesAudioActivity = false
        state.muteWhileMedia = true
        state.setMediaPlaying(true)
        XCTAssertEqual(state.automaticMute, .media("com.example.player"))
        state.setMediaPlaying(false)
        XCTAssertFalse(state.isAutomaticallyMuted)
    }

    func testCalendarEventMutesOnlyWhenEnabled() {
        let state = AppState(defaults: defaults)
        state.readsCalendars = false
        state.setInCalendarEvent(true)
        XCTAssertNil(state.automaticMute, "mute-during-meetings is off")
        state.muteDuringMeetings = true
        state.setInCalendarEvent(true)
        XCTAssertEqual(state.automaticMute, .meeting)
        state.setInCalendarEvent(false)
        XCTAssertNil(state.automaticMute)
    }

    func testQuietHoursSpanMidnight() {
        XCTAssertTrue(AppState.isQuiet(minute: 23 * 60, start: 22 * 60, end: 8 * 60))
        XCTAssertTrue(AppState.isQuiet(minute: 7 * 60 + 59, start: 22 * 60, end: 8 * 60))
        XCTAssertFalse(AppState.isQuiet(minute: 8 * 60, start: 22 * 60, end: 8 * 60), "ends on the minute")
        XCTAssertTrue(AppState.isQuiet(minute: 13 * 60, start: 12 * 60, end: 14 * 60))
        XCTAssertFalse(AppState.isQuiet(minute: 15 * 60, start: 12 * 60, end: 14 * 60))
        XCTAssertFalse(AppState.isQuiet(minute: 9 * 60, start: 9 * 60, end: 9 * 60), "an empty span is never quiet")
    }

    func testQuietHoursMute() {
        let state = AppState(defaults: defaults)
        let night = Calendar.current.startOfDay(for: Date()).addingTimeInterval(23 * 3600)
        state.quietHours = true
        state.updateAutomaticMute(now: night)
        XCTAssertEqual(state.automaticMute, .quietHours)
        state.updateAutomaticMute(now: night.addingTimeInterval(-12 * 3600))
        XCTAssertNil(state.automaticMute, "11am")
        XCTAssertEqual(AppState(defaults: defaults).quietStart, 22 * 60, "default 22:00 to 08:00")
    }

    /// Play Anyway lasts while the same reason does; when it ends and comes
    /// back, the mute does too.
    func testPlayAnywayHoldsUntilTheReasonEnds() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        state.setScreenLocked(true)
        XCTAssertEqual(state.automaticMute, .screenLocked)
        XCTAssertFalse(state.isPlayingAnyway)
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        // A restart would forget it, so no update installs itself meanwhile.
        XCTAssertTrue(state.isPlayingAnyway)
        state.setScreenLocked(true)
        XCTAssertNil(state.automaticMute, "still the same lock")
        state.setScreenLocked(false)
        XCTAssertFalse(state.isPlayingAnyway, "the reason ended")
        state.setScreenLocked(true)
        XCTAssertEqual(state.automaticMute, .screenLocked, "a new lock mutes again")
    }

    /// Turned around, the list is where sounds play; everywhere else is quiet.
    func testPlayOnlyInListedApps() {
        let state = AppState(defaults: defaults)
        state.mutedApps = ["com.apple.TextEdit"]
        state.playOnlyInListedApps = true
        state.setFrontApp(id: "com.apple.Safari", name: "Safari")
        XCTAssertEqual(state.automaticMute, .app("Safari"))
        state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
        XCTAssertNil(state.automaticMute)
        XCTAssertTrue(AppState(defaults: defaults).playOnlyInListedApps, "saved")
    }

    /// Playing through one reason doesn't switch off the others: going
    /// idle still mutes.
    /// With two reasons at once (say a call during a calendar event), Play Anyway on each one plays, rather than swapping them.
    func testPlayAnywayTwiceClearsTwoReasons() {
        let state = AppState(defaults: defaults)
        // Or turning the setting on asks macOS for the calendars, which
        // prompts on a Mac that hasn't answered yet.
        state.readsCalendars = false
        state.muteWhenLocked = true
        state.muteDuringMeetings = true
        state.setScreenLocked(true)
        state.setInCalendarEvent(true)
        state.playAnyway()
        XCTAssertNotNil(state.automaticMute, "the other reason still mutes")
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        state.setInCalendarEvent(false)
        state.setInCalendarEvent(true)
        XCTAssertEqual(state.automaticMute, .meeting, "a new event mutes again")
    }

    func testPlayAnywayLeavesOtherReasonsAlone() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        state.idleTimeoutMinutes = 1
        let now = Date()
        state.setScreenLocked(true)
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        state.updateAutomaticMute(now: now.addingTimeInterval(120))
        XCTAssertEqual(state.automaticMute, .idle, "idle still counts under Play Anyway")
    }

    func testMutedAppMutesOnlyWhileInFront() {
        let state = AppState(defaults: defaults)
        state.setFrontApp(id: "com.example.game", name: "Game")
        XCTAssertNil(state.automaticMute)

        state.mutedApps = ["com.example.game"]
        XCTAssertEqual(state.automaticMute, .app("Game"))
        state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
        XCTAssertNil(state.automaticMute)
        state.setFrontApp(id: "com.example.game", name: "Game")
        state.mutedApps = []
        XCTAssertNil(state.automaticMute, "removing the app unmutes")
    }

    /// With ThockBox's own window in front, the app you came from isn't
    /// the one you type in. Its place on the muted list kept the Try it
    /// field and the sample of a newly picked set silent, and Settings said
    /// "Muted in" that app. Back in the app, it's muted again.
    func testTheAppListDoesntMuteThockBoxsOwnWindows() {
        let state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        state.mutedApps = ["com.example.editor"]
        state.setFrontApp(id: "com.example.editor", name: "Editor")
        XCTAssertEqual(state.automaticMute, .app("Editor"))
        state.ownAppActive = true
        XCTAssertNil(state.automaticMute)
        XCTAssertTrue(state.status.isPlaying, "the status line says what's true")
        state.ownAppActive = false
        XCTAssertEqual(state.automaticMute, .app("Editor"))
        XCTAssertEqual(state.status.title, "Muted in Editor")

        // "Only in chosen apps": ThockBox's windows are where sets are
        // tried, whichever app they were opened from.
        state.playOnlyInListedApps = true
        state.setFrontApp(id: "com.example.other", name: "Other")
        XCTAssertEqual(state.automaticMute, .app("Other"))
        state.ownAppActive = true
        XCTAssertNil(state.automaticMute)
    }

    /// The same for a game left in the background, and only for these two:
    /// a mute that isn't about the app in front still holds in Settings.
    func testOtherMutesStillHoldInThockBoxsOwnWindows() {
        let state = AppState(defaults: defaults)
        state.muteWhileGaming = true
        state.setFrontApp(id: "com.example.game", name: "Game", isGame: true)
        XCTAssertEqual(state.automaticMute, .game("Game"))
        state.ownAppActive = true
        XCTAssertNil(state.automaticMute)
        state.muteWhenLocked = true
        state.setScreenLocked(true)
        XCTAssertEqual(state.automaticMute, .screenLocked)
        state.setScreenLocked(false)
        state.ownAppActive = false
        XCTAssertEqual(state.automaticMute, .game("Game"))
    }

    /// Play Anyway for the app in front lasts until another app comes
    /// forward. Opening Settings from it and going back isn't that: the
    /// app's mute only steps aside for ThockBox's own window, and came
    /// back afterwards as if Play Anyway had never been chosen.
    func testPlayAnywayInAnAppLastsThroughAVisitToThockBoxsWindows() {
        let state = AppState(defaults: defaults)
        state.mutedApps = ["com.example.editor"]
        state.setFrontApp(id: "com.example.editor", name: "Editor")
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        state.ownAppActive = true
        XCTAssertNil(state.automaticMute)
        state.ownAppActive = false
        XCTAssertNil(state.automaticMute, "back in the app, still playing")
        // Its reason ending still ends it.
        state.setFrontApp(id: "com.example.other", name: "Other")
        state.setFrontApp(id: "com.example.editor", name: "Editor")
        XCTAssertEqual(state.automaticMute, .app("Editor"))
    }

    func testMenuBarIconIsShownByDefaultAndRemembered() {
        let state = AppState(defaults: defaults)
        XCTAssertTrue(state.showMenuBarIcon)
        state.showMenuBarIcon = false
        XCTAssertFalse(AppState(defaults: defaults).showMenuBarIcon)
    }

    func testSetMutedNeverAddsAnAppTwice() {
        let state = AppState(defaults: defaults)
        state.setMuted(true, appID: "com.example.game")
        state.setMuted(true, appID: "com.example.game")
        state.setMuted(true, appID: "com.example.editor")
        XCTAssertEqual(state.mutedApps, ["com.example.game", "com.example.editor"])
        state.setMuted(false, appID: "com.example.game")
        XCTAssertEqual(state.mutedApps, ["com.example.editor"])
    }

    func testGameMutesOnlyWhenEnabledAndInFront() {
        let state = AppState(defaults: defaults)
        state.setFrontApp(id: "com.example.game", name: "Game", isGame: true)
        XCTAssertNil(state.automaticMute, "mute-while-gaming is off")
        state.muteWhileGaming = true
        XCTAssertEqual(state.automaticMute, .game("Game"))
        state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
        XCTAssertNil(state.automaticMute)
    }

    func testOnlyRegularAppsCountAsTheFrontApp() {
        XCTAssertTrue(FrontApp.counts(.regular, path: "/Applications/Safari.app"))
        XCTAssertTrue(FrontApp.counts(.regular, path: "/System/Applications/Notes.app"))
        XCTAssertFalse(FrontApp.counts(.accessory, path: "/System/Library/CoreServices/CoreLocationAgent.app"),
                       "a system prompt")
        XCTAssertTrue(FrontApp.counts(.accessory, path: "/Applications/Raycast.app"), "a menu bar app you type into")
    }

    func testGamesAreRecognized() {
        XCTAssertTrue(FrontApp.isGame(category: "public.app-category.games", path: nil))
        XCTAssertTrue(FrontApp.isGame(category: "public.app-category.puzzle-games", path: nil))
        XCTAssertFalse(FrontApp.isGame(category: "public.app-category.productivity", path: nil))
        XCTAssertFalse(FrontApp.isGame(category: nil, path: "/Applications/TextEdit.app"))
        XCTAssertTrue(FrontApp.isGame(category: nil,
            path: "/Users/me/Library/Application Support/Steam/steamapps/common/Portal 2/portal2.app"))
    }

    func testOwnWindowsDontChangeTheFrontApp() {
        let state = AppState(defaults: defaults)
        state.setFrontApp(id: "com.example.game", name: "Game")
        state.setFrontApp(id: Bundle.main.bundleIdentifier, name: "ThockBox")
        XCTAssertEqual(state.frontApp, FrontApp(id: "com.example.game", name: "Game"))
    }

    /// The menu's slider has played its sample by the time it saves, on
    /// closing: saving plays no second one. Any other change still does.
    func testSavingAHeardVolumePlaysNoSample() {
        let state = AppState(defaults: defaults)
        state.saveVolume(0.3)
        XCTAssertEqual(state.volume, 0.3)
        XCTAssertEqual(state.sampleKeysDue, 0)
        XCTAssertEqual(AppState(defaults: defaults).volume, 0.3, "saved")
        state.volume = 0.6
        XCTAssertEqual(state.sampleKeysDue, 1)
    }

    /// The Tone sliders are heard as they're moved, like the volume: one
    /// key, and a few for how much keys vary.
    func testANewToneIsHeard() {
        let state = AppState(defaults: defaults)
        var played: [Bool] = []
        state.playSampleKey = { played.append($0) }
        func heard() -> [Bool] {
            let deadline = Date().addingTimeInterval(5)
            while state.sampleKeysDue > 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            // Long enough for a key too many.
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            defer { played = [] }
            return played
        }
        XCTAssertEqual(heard(), [], "not for what was saved")
        state.toneX = 0.5
        XCTAssertEqual(heard(), [true])
        state.toneY = -0.5
        XCTAssertEqual(heard(), [false], "at its own pitch")
        state.pitchVariation = 100
        XCTAssertEqual(heard(), [true, true, true, true])
        // Reset Tone: once for all three.
        state.toneX = 0
        state.pitchVariation = 60
        state.toneY = 0
        XCTAssertEqual(heard(), [true, true, true, true])
        state.toneX = 0
        XCTAssertEqual(heard(), [], "nothing changed")
    }

    /// What's left of a sample isn't played into the next one.
    func testAnotherChangeEndsTheSampleBeforeIt() {
        let state = AppState(defaults: defaults)
        var played = 0
        state.playSampleKey = { _ in played += 1 }
        state.pitchVariation = 100
        let deadline = Date().addingTimeInterval(5)
        while played == 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let before = played
        state.toneX = 0.5
        XCTAssertEqual(state.sampleKeysDue, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(played, before + 1)
    }

    /// Anything can be in the defaults: a settings file edited by hand, or
    /// `defaults write`. Values that aren't numbers, or are absurd, fall
    /// back or are kept in range. They used to crash at launch, at the first
    /// key press, or when Settings opened, and did so every time after.
    func testSavedNumbersThatMakeNoSenseAreSetRight() {
        for key in ["volume", "toneX", "toneY", "pitchVariation"] { defaults.set(Float.nan, forKey: key) }
        defaults.set(["speakers": Float.nan, "headphones": Float(7)], forKey: "volumeByDevice")
        defaults.set(Int.max, forKey: "idleTimeoutMinutes")
        defaults.set(-5, forKey: "quietStart")
        defaults.set(99_999, forKey: "quietEnd")
        let state = AppState(defaults: defaults)
        XCTAssertEqual(state.volume, 0.55)
        XCTAssertEqual(state.toneX, 0)
        XCTAssertEqual(state.toneY, 0)
        XCTAssertEqual(state.pitchVariation, 60)
        XCTAssertEqual(state.quietStart, 0)
        XCTAssertEqual(state.quietEnd, 24 * 60 - 1)
        state.setActiveOutput(uid: "speakers")
        XCTAssertEqual(state.volume, 0.55, "no volume that isn't a number for this device")
        state.setActiveOutput(uid: "headphones")
        XCTAssertEqual(state.volume, 1)
        // What crashed: the idle check, a key press, and a slider's spoken value.
        state.updateAutomaticMute()
        XCTAssertNil(state.automaticMute)
        state.handle(.keyDown(keycode: 0, isRepeat: false, flags: []))
        XCTAssertEqual(SpokenValue.direction(state.toneX, up: "brighter", down: "darker"), "Neutral")

        defaults.set(Float.infinity, forKey: "volume")
        defaults.set(-Float.infinity, forKey: "pitchVariation")
        let other = AppState(defaults: defaults)
        XCTAssertEqual(other.volume, 1)
        XCTAssertEqual(other.pitchVariation, 0)
    }

    func testEachOutputDeviceKeepsItsOwnVolume() {
        let state = AppState(defaults: defaults)
        state.setActiveOutput(uid: "speakers")
        state.volume = 0.8
        state.setActiveOutput(uid: "headphones")
        XCTAssertEqual(state.volume, 0.8, "a new device starts at the current volume")
        state.volume = 0.2
        state.setActiveOutput(uid: "speakers")
        XCTAssertEqual(state.volume, 0.8)
        state.setActiveOutput(uid: "headphones")
        XCTAssertEqual(state.volume, 0.2)

        let relaunched = AppState(defaults: defaults)
        relaunched.setActiveOutput(uid: "speakers")
        XCTAssertEqual(relaunched.volume, 0.8, "saved across launches")
    }

    func testAutomaticMuteReportsWhy() {
        let state = AppState(defaults: defaults)
        state.muteWhenLocked = true
        state.watchesAudioActivity = false
        state.muteDuringCalls = true
        state.setScreenLocked(true)
        XCTAssertEqual(state.automaticMute, .screenLocked)
        state.setMicrophoneInUse(true)
        XCTAssertEqual(state.automaticMute, .call, "a call outranks the lock screen")
        state.setMicrophoneInUse(false)
        XCTAssertEqual(state.automaticMute, .screenLocked)
        state.setScreenLocked(false)
        XCTAssertNil(state.automaticMute)
    }

    /// Quiet while the screen is shared or recorded, only with the setting
    /// on, and back once sharing stops.
    func testMutesWhileTheScreenIsShared() {
        let state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        state.isScreenCaptured = { false }
        state.setScreenShared(true)
        XCTAssertNil(state.automaticMute, "setting off")
        state.muteWhileSharing = true
        state.setScreenShared(true)
        XCTAssertEqual(state.automaticMute, .screenShared)
        XCTAssertEqual(state.status.title, "Muted while sharing")
        state.setScreenShared(false)
        XCTAssertNil(state.automaticMute)
    }

    /// Capture already going when the setting is turned on (a recording, or
    /// a screenshot tool) mutes right away. This used to depend on whether
    /// the Mac was being captured while the tests ran.
    func testTurningSharingMuteOnDuringACaptureMutes() {
        let state = AppState(defaults: defaults)
        state.isScreenCaptured = { true }
        state.setScreenShared(true)
        state.muteWhileSharing = true
        XCTAssertEqual(state.automaticMute, .screenShared)
    }

    /// Screen-share polling pauses when sounds are off or the screen is
    /// locked, and re-checks immediately when sounds come back or unlock.
    func testScreenSharePollingPausesWhenOffOrLocked() throws {
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        defer {
            state.muteWhileSharing = false
            state.enabled = false
        }
        var captured = false
        state.isScreenCaptured = { captured }
        state.enabled = true
        state.muteWhileSharing = true
        XCTAssertEqual(state.watchesScreenShare, ScreenCapture.isAvailable)

        state.enabled = false
        XCTAssertFalse(state.watchesScreenShare, "off: no polling")

        captured = true
        state.enabled = true
        XCTAssertEqual(state.watchesScreenShare, ScreenCapture.isAvailable)
        if ScreenCapture.isAvailable {
            XCTAssertEqual(state.automaticMute, .screenShared, "re-checked on re-enable")
            XCTAssertFalse(state.engine.isRunning, "never briefly started while sharing")
        }

        state.setScreenLocked(true)
        XCTAssertFalse(state.watchesScreenShare, "locked: no polling")

        captured = false
        state.setScreenLocked(false)
        XCTAssertEqual(state.watchesScreenShare, ScreenCapture.isAvailable)
        XCTAssertNil(state.automaticMute, "re-checked on unlock")
    }

    /// Play Anyway is for one screen share: one that ends while sounds are
    /// off doesn't leave the next one playing.
    func testPlayAnywayEndsWithAShareThatEndsWhileSoundsAreOff() throws {
        try XCTSkipUnless(ScreenCapture.isAvailable)
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        defer {
            state.muteWhileSharing = false
            state.enabled = false
        }
        var captured = true
        state.isScreenCaptured = { captured }
        state.enabled = true
        state.muteWhileSharing = true
        try XCTSkipUnless(state.automaticMute == .screenShared, "muted here")
        state.playAnyway()
        XCTAssertNil(state.automaticMute)

        state.enabled = false
        state.screenShareTimer?.fire()
        XCTAssertTrue(state.isPlayingAnyway, "the same share goes on")
        captured = false
        state.screenShareTimer?.fire()
        XCTAssertFalse(state.isPlayingAnyway)
        XCTAssertFalse(state.watchesScreenShare, "nothing left to watch for")

        captured = true
        state.enabled = true
        XCTAssertEqual(state.automaticMute, .screenShared)
    }

    /// A grant relaunches once; a revoke is shown, and looked at often
    /// again until the grant is back.
    func testAccessibilityGrantAndRevoke() {
        let state = AppState(defaults: defaults)
        defer { state.accessibilityTimer?.invalidate() }
        var relaunches = 0
        let relaunch = { relaunches += 1 }
        state.checkAccessibility(trusted: false, relaunch: relaunch)
        XCTAssertEqual(relaunches, 0)
        state.checkAccessibility(trusted: true, relaunch: relaunch)
        state.checkAccessibility(trusted: true, relaunch: relaunch)
        XCTAssertEqual(relaunches, 1)
        XCTAssertTrue(state.accessibilityTrusted)
        XCTAssertEqual(state.accessibilityTimer?.timeInterval, 30)

        state.checkAccessibility(trusted: false, relaunch: relaunch)
        XCTAssertFalse(state.accessibilityTrusted)
        XCTAssertEqual(state.accessibilityTimer?.timeInterval, 2)
        state.checkAccessibility(trusted: true, relaunch: relaunch)
        XCTAssertEqual(relaunches, 2)
    }

    /// Typing speed uses localized digits and singular/plural wording.
    func testActivitySpeedTextFormatsSingularAndLocalizedDigits() {
        XCTAssertEqual(ActivityPage.speedText(1, locale: Locale(identifier: "en_US")), "1 word per minute")
        XCTAssertEqual(ActivityPage.speedText(65, locale: Locale(identifier: "en_US")), "65 words per minute")
        XCTAssertEqual(ActivityPage.speedText(65, locale: Locale(identifier: "en@numbers=arab")), "٦٥ words per minute")
    }
}
