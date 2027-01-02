import XCTest
@testable import Thockbox

/// What a Focus filter changes, and what is put back when the Focus ends.
/// (The older cases are in AppStateTests.)
final class FocusFilterTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeState() -> AppState {
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        return state
    }

    /// The bundled sets from the checkout, and none of this Mac's own.
    private func loadBundledSets(_ state: AppState) throws {
        let sounds = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
        let nothingAdded = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThockboxTests-no-sets-\(UUID().uuidString)")
        state.reloadPacks(bundled: sounds, added: nothingAdded)
        _ = try XCTUnwrap(state.packs.count >= 3 ? state.packs : nil,
                          "needs three bundled sets, found \(state.packs.map(\.id))")
    }

    /// A Focus that only turns sounds off never changed the set, so it has
    /// none to put back: a set chosen by hand during it stays when it ends.
    /// It used to go back to the one from before the Focus.
    func testASetChosenDuringASoundsOffFocusStays() {
        let state = makeState()
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.selectedPackID = "holy-panda"
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "holy-panda")
        XCTAssertTrue(state.enabled, "sounds still come back")
    }

    /// A different set each day, and a Focus that keeps sounds off through
    /// the night: the morning's Focus ending used to put yesterday's set
    /// back, with the day's change already used up, so the set never
    /// changed again.
    func testTheNewDaysSetSurvivesANightsFocus() throws {
        let state = makeState()
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        state.selectedPackID = sets[0]
        state.newSetEachDay = true
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        state.rotateSetIfNewDay(now: noon)
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.rotateSetIfNewDay(now: noon.addingTimeInterval(86_400))
        XCTAssertEqual(state.selectedPackID, sets[1], "midnight passed during the Focus")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, sets[1], "still the new day's set in the morning")
    }

    /// The same with a Focus that picks a set: that one plays until the
    /// Focus ends, and then the new day's does, the one after the day
    /// before's. It was the one after the Focus's, so a Focus every night
    /// gave every day the same set.
    func testTheDaysSetsGoOnThroughANightlyFocusWithASetOfItsOwn() throws {
        let state = makeState()
        try loadBundledSets(state)
        let sets = state.packs.map(\.id)
        state.selectedPackID = sets[0]
        state.newSetEachDay = true
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        state.rotateSetIfNewDay(now: noon)
        for day in 1..<sets.count {
            state.applyFocusFilter(soundsOn: true, packID: sets[2])
            state.rotateSetIfNewDay(now: noon.addingTimeInterval(Double(day) * 86_400))
            XCTAssertEqual(state.selectedPackID, sets[2], "the Focus is still on")
            state.applyFocusFilter(soundsOn: true, packID: nil)
            XCTAssertEqual(state.selectedPackID, sets[day])
        }

        // One chosen by hand during the Focus is the day's set from then on.
        state.applyFocusFilter(soundsOn: true, packID: sets[2])
        state.selectedPackID = sets[0]
        state.rotateSetIfNewDay(now: noon.addingTimeInterval(Double(sets.count) * 86_400))
        XCTAssertEqual(state.selectedPackID, sets[1])
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, sets[1])

        // If the set from before the Focus was deleted before midnight, the
        // Focus still keeps its own set until it ends, then moves on cleanly.
        state.selectedPackID = "deleted-user-set"
        state.applyFocusFilter(soundsOn: true, packID: sets[2])
        state.rotateSetIfNewDay(now: noon.addingTimeInterval(Double(sets.count + 1) * 86_400))
        XCTAssertEqual(state.selectedPackID, sets[2], "active Focus keeps its set")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, sets[3 % sets.count])
    }

    /// The set a Focus picked is still changed back when it ends, but not
    /// one chosen by hand since: that is what was asked for last.
    func testOnlyTheSetAFocusPickedIsChangedBack() {
        let state = makeState()
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "cream", "the Focus's set goes back")

        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        state.selectedPackID = "oreo"
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "oreo", "one chosen by hand during it stays")
    }

    /// Going from a Focus that picks a set to one that turns sounds off
    /// still ends with the set from before both.
    func testTheSetGoesBackAfterASecondFocusWithoutOne() {
        let state = makeState()
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        state.applyFocusFilter(soundsOn: false, packID: nil)
        XCTAssertEqual(AppState(defaults: defaults).selectedPackID, "holy-panda")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "cream")
        XCTAssertTrue(state.enabled)
    }

    /// From one Focus straight to another that picks a set: what comes back
    /// afterwards is the set chosen during the first, by hand or as the new
    /// day's, not the one from before both.
    func testASetChosenDuringAFocusComesBackAfterTheNextOne() {
        for first in ["holy-panda", nil] {
            let state = makeState()
            state.selectedPackID = "cream"
            state.applyFocusFilter(soundsOn: first != nil, packID: first)
            state.selectedPackID = "oreo"
            state.applyFocusFilter(soundsOn: true, packID: "ink-black")
            XCTAssertEqual(state.selectedPackID, "ink-black")
            state.applyFocusFilter(soundsOn: true, packID: nil)
            XCTAssertEqual(state.selectedPackID, "oreo", first ?? "one that only turned sounds off")
            XCTAssertTrue(state.enabled)
        }

        // Nothing chosen during the first: its own set isn't what comes back.
        let state = makeState()
        state.selectedPackID = "cream"
        for set in ["holy-panda", "ink-black", nil] { state.applyFocusFilter(soundsOn: true, packID: set) }
        XCTAssertEqual(state.selectedPackID, "cream")
    }

    /// Updating ThockBox in the middle of a Focus: what the version before
    /// saved doesn't say whether the Focus picked the set, and that version
    /// would have changed it back. So does this one.
    func testWhatAnEarlierVersionSavedStillChangesTheSetBack() throws {
        defaults.set("holy-panda", forKey: "pack")
        defaults.set(Data(#"{"enabled":true,"packID":"cream","turnedOff":false}"#.utf8), forKey: "focusBefore")
        let state = makeState()
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertEqual(state.selectedPackID, "cream")
    }

    /// A Turn Off For started during a Focus that turns sounds off runs to
    /// its own time when the Focus ends first, as the menu says. With
    /// sounds on before the Focus, they used to come on as it ended and
    /// the time was dropped. One the Focus was holding already carried on.
    func testATimedOffStartedDuringAFocusRunsToItsOwnTime() {
        let now = Date()
        let state = makeState()
        state.enabled = true
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(600))
        XCTAssertFalse(state.enabled, "started from Shortcuts or a script")
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(3600))
        state.resumeIfDue(now: now.addingTimeInterval(3601))
        XCTAssertTrue(state.enabled)
        XCTAssertNil(state.offUntil)

        // From the menu, after turning sounds back on during the Focus.
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now)
        state.enabled = true
        state.turnOff(for: 900, now: now)
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(300))
        XCTAssertFalse(state.enabled, "started from the menu")
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(900))

        // Going on to a Focus that only picks a set is the same.
        state.enabled = true
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now)
        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda", now: now.addingTimeInterval(600))
        XCTAssertFalse(state.enabled, "a Focus that only picks a set took over")
        XCTAssertEqual(state.offUntil, now.addingTimeInterval(3600))
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(1200))
        XCTAssertFalse(state.enabled)
        state.resumeIfDue(now: now.addingTimeInterval(3601))
        XCTAssertTrue(state.enabled)
    }

    /// Sounds turned on during a Focus that turns them off stay on when it
    /// ends, also when they were off before it began. The Focus ending
    /// used to turn them off again: for good, or until the time of a timed
    /// off it had been holding, which turning sounds on is meant to end.
    func testSoundsTurnedOnDuringAFocusStayOn() {
        let now = Date()
        let state = makeState()
        state.enabled = false
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.enabled = true
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled, "off before the Focus, turned on during it")

        state.turnOff(for: 3600, now: now)
        state.applyFocusFilter(soundsOn: false, packID: nil, now: now)
        state.enabled = true
        state.applyFocusFilter(soundsOn: true, packID: nil, now: now.addingTimeInterval(600))
        XCTAssertTrue(state.enabled, "a timed off held by the Focus, turned on during it")
        XCTAssertNil(state.offUntil)

        // Going on to a Focus that only picks a set is the same.
        state.enabled = false
        state.applyFocusFilter(soundsOn: false, packID: nil)
        state.enabled = true
        state.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        XCTAssertTrue(state.enabled)
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled)
    }

    /// Sounds turned on during one Focus come back after a second that
    /// turned them off again took over from it.
    func testSoundsTurnedOnBetweenTwoFocusesComeBack() {
        let state = makeState()
        for timed in [false, true] {
            if timed { state.turnOff(for: 3600) } else { state.turnOff() }
            state.applyFocusFilter(soundsOn: false, packID: nil)
            state.enabled = true
            state.applyFocusFilter(soundsOn: false, packID: nil)
            XCTAssertFalse(state.enabled)
            state.applyFocusFilter(soundsOn: true, packID: nil)
            XCTAssertTrue(state.enabled, "timed: \(timed)")
            XCTAssertNil(state.offUntil)
        }
    }

    /// Settings saved during a Focus have your set, not the Focus's.
    func testSettingsSavedDuringAFocusHaveYourSet() throws {
        let state = makeState()
        try loadBundledSets(state)
        func saved() throws -> String? {
            let data = try SettingsTransfer.export(from: defaults)
            return (try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["pack"] as? String
        }
        let ids = state.packs.map(\.id)
        state.selectedPackID = ids[0]
        state.applyFocusFilter(soundsOn: false, packID: nil)
        XCTAssertEqual(try saved(), ids[0])
        state.applyFocusFilter(soundsOn: true, packID: ids[1])
        XCTAssertEqual(state.selectedPackID, ids[1])
        XCTAssertEqual(try saved(), ids[0])
        state.selectedPackID = ids[2]
        XCTAssertEqual(try saved(), ids[2], "chosen by hand during it")
    }

    // MARK: Catching up when ThockBox starts

    /// A Focus that turns sounds off ended while ThockBox wasn't running:
    /// nobody was told, so sounds stayed off. Starting with no filter in
    /// effect turns them back on, and leaves nothing to put back later.
    func testAFocusThatEndedWhileNotRunningIsPutBackAtLaunch() {
        makeState().applyFocusFilter(soundsOn: false, packID: nil)
        let relaunched = makeState()
        XCTAssertFalse(relaunched.enabled, "as the Focus left it")
        relaunched.catchUpWithFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(relaunched.enabled)

        // What was saved from before that Focus is gone: turning sounds off
        // by hand now isn't undone by the end of a later Focus's set.
        relaunched.enabled = false
        relaunched.applyFocusFilter(soundsOn: true, packID: "holy-panda")
        relaunched.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(relaunched.enabled)
        XCTAssertEqual(relaunched.selectedPackID, "cream")
    }

    /// ThockBox started while a Focus is already on (logging in during a
    /// scheduled Focus): its filter applies from the start, and the Focus
    /// ending puts things back as usual.
    func testAFocusAlreadyOnAtLaunchApplies() {
        let state = makeState()
        state.catchUpWithFocusFilter(soundsOn: false, packID: "holy-panda")
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.selectedPackID, "holy-panda")
        state.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(state.selectedPackID, "cream")
    }

    /// Restarting during a Focus whose filter was already applied (an
    /// update, say) doesn't apply it a second time: sounds turned on by
    /// hand during the Focus stay on, and so does a set chosen by hand.
    func testAFilterAlreadyAppliedIsLeftAloneAtLaunch() {
        let state = makeState()
        state.applyFocusFilter(soundsOn: false, packID: "holy-panda")
        state.enabled = true
        state.selectedPackID = "oreo"
        let relaunched = makeState()
        relaunched.catchUpWithFocusFilter(soundsOn: false, packID: "holy-panda")
        XCTAssertTrue(relaunched.enabled)
        XCTAssertEqual(relaunched.selectedPackID, "oreo")
    }

    /// One Focus ended and another began while ThockBox wasn't running:
    /// the new one's filter applies, and what's put back at its end is
    /// still from before the first.
    func testAnotherFocusAtLaunchTakesOverFromTheLast() {
        makeState().applyFocusFilter(soundsOn: true, packID: "holy-panda")
        let relaunched = makeState()
        relaunched.catchUpWithFocusFilter(soundsOn: false, packID: nil)
        XCTAssertFalse(relaunched.enabled)
        relaunched.applyFocusFilter(soundsOn: true, packID: nil)
        XCTAssertTrue(relaunched.enabled)
        XCTAssertEqual(relaunched.selectedPackID, "cream")
    }

    /// With no Focus before or now, starting changes nothing.
    func testNoFocusAtLaunchChangesNothing() {
        let state = makeState()
        state.enabled = false
        state.selectedPackID = "oreo"
        state.catchUpWithFocusFilter(soundsOn: true, packID: nil)
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.selectedPackID, "oreo")
    }
}
