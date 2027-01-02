import AppIntents
import XCTest
@testable import Thockbox

/// The Shortcuts actions change the same state the menu does.
@MainActor
final class IntentsTests: XCTestCase {
    private var saved: (enabled: Bool, volume: Float, pack: String)!

    override func setUp() async throws {
        // Not the test runner's own defaults, which every test run on the
        // Mac shares: with "holy-panda" left there as the set, the test of
        // the set action passed without the action doing anything.
        SharedAppState.isolate()
        let state = AppState.shared
        saved = (state.enabled, state.volume, state.selectedPackID)
    }

    override func tearDown() async throws {
        let state = AppState.shared
        state.enabled = saved.enabled
        state.volume = saved.volume
        state.selectedPackID = saved.pack
    }

    func testSetAndToggleSounds() async throws {
        let set = SetSoundsIntent()
        set.on = false
        _ = try await set.perform()
        XCTAssertFalse(AppState.shared.enabled)
        _ = try await ToggleSoundsIntent().perform()
        XCTAssertTrue(AppState.shared.enabled)
    }

    func testTurnOffForAWhile() async throws {
        let intent = TurnOffForIntent()
        intent.minutes = 30
        let before = Date()
        _ = try await intent.perform()
        XCTAssertFalse(AppState.shared.enabled)
        let until = try XCTUnwrap(AppState.shared.offUntil)
        XCTAssertEqual(until.timeIntervalSince(before), 30 * 60, accuracy: 5)
        AppState.shared.enabled = true
        XCTAssertNil(AppState.shared.offUntil)
    }

    /// "Turn ThockBox Sounds Off" during a timed off keeps them off: the
    /// timer used to turn them back on after an automation had said off.
    func testTurningSoundsOffEndsATimedOff() async throws {
        AppState.shared.turnOff(for: 30 * 60)
        let set = SetSoundsIntent()
        set.on = false
        _ = try await set.perform()
        XCTAssertFalse(AppState.shared.enabled)
        XCTAssertNil(AppState.shared.offUntil, "nothing left to turn them back on")
    }

    func testSetVolumeClampsToRange() async throws {
        let intent = SetVolumeIntent()
        intent.percent = 30
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.volume, 0.3, accuracy: 0.001)
        intent.percent = 250
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.volume, 1)
    }

    func testSetSwitchSet() async throws {
        defer { unloadSets() }
        let intent = SetSwitchSetIntent()
        intent.switchSet = SwitchSetEntity(id: "holy-panda", name: "Holy Panda")
        _ = try await intent.perform()
        XCTAssertEqual(AppState.shared.selectedPackID, "holy-panda")
    }

    /// Gives the shared state the bundled sets from the checkout, and none
    /// of this Mac's own. Returns their IDs in the order Shortcuts lists them.
    private func loadBundledSets() throws -> [String] {
        let sounds = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
        AppState.shared.reloadPacks(bundled: sounds, added: Self.noSets)
        let sets = AppState.shared.packs.map(\.id)
        return try XCTUnwrap(sets.count >= 2 ? sets : nil, "needs two bundled sets, found \(sets)")
    }

    /// Back to no sets, as the shared state is without a launch.
    private func unloadSets() {
        AppState.shared.reloadPacks(bundled: Self.noSets, added: Self.noSets)
    }

    private static let noSets = FileManager.default.temporaryDirectory
        .appendingPathComponent("ThockboxTests-no-sets-\(UUID().uuidString)")

    /// Next Switch Set moves one set on, and from the last to the first.
    func testNextSwitchSetStepsAndWraps() async throws {
        let sets = try loadBundledSets()
        defer { unloadSets() }
        AppState.shared.selectedPackID = sets[sets.count - 2]
        _ = try await NextSwitchSetIntent().perform()
        XCTAssertEqual(AppState.shared.selectedPackID, sets.last)
        _ = try await NextSwitchSetIntent().perform()
        XCTAssertEqual(AppState.shared.selectedPackID, sets.first, "wraps to the first")
    }

    /// Shortcuts offers every set by name, and finds the ones a saved
    /// shortcut or a Focus filter names by ID. One that no longer exists
    /// isn't found, so the action is told instead of picking nothing.
    func testSwitchSetsAreListedAndFoundByID() async throws {
        let sets = try loadBundledSets()
        defer { unloadSets() }
        let query = SwitchSetQuery()
        let offered = try await query.suggestedEntities()
        XCTAssertEqual(offered.map(\.id), sets)
        XCTAssertEqual(offered.first { $0.id == "holy-panda" }?.name, "Holy Panda")
        let found = try await query.entities(for: ["holy-panda", "a-set-since-removed"])
        XCTAssertEqual(found.map(\.id), ["holy-panda"])
        let none = try await SwitchSetEntity.defaultQuery.entities(for: [])
        XCTAssertTrue(none.isEmpty)
    }

    /// Get Typing Stats answers with the count the menu shows.
    func testGetTypingStatReadsTheCountsShown() async throws {
        let stats = AppState.shared.stats
        let before = stats.shown.today
        for _ in 0..<3 { stats.record() }
        // Shows what was counted right away; on the same day nothing rolls over.
        stats.rollOver()
        let intent = GetTypingStatIntent()
        intent.stat = .keystrokesToday
        let today = try await intent.perform().value
        XCTAssertEqual(today, before + 3)
        intent.stat = .keystrokesTotal
        let total = try await intent.perform().value
        XCTAssertEqual(total, stats.shown.total)
    }

    /// Each stat the action offers is its own number: today's count, the
    /// total, the speed (keys in the time typed, five to a word), and the
    /// days in a row.
    func testEachTypingStatIsItsOwnNumber() throws {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        var hours = Array(repeating: 0, count: 24)
        hours[9] = 300
        defaults.set(KeystrokeStats.dayStamp(now), forKey: "statsTodayStamp")
        defaults.set(321, forKey: "statsToday")
        defaults.set(9876, forKey: "statsTotal")
        defaults.set(hours, forKey: "statsTodayByHour")
        defaults.set(60.0, forKey: "statsTypingSeconds")
        defaults.set([KeystrokeStats.dayStamp(yesterday): 50], forKey: "statsHistory")
        let stats = KeystrokeStats(defaults: defaults, now: now)
        XCTAssertEqual(TypingStat.keystrokesToday.value(in: stats, now: now), 321)
        XCTAssertEqual(TypingStat.keystrokesTotal.value(in: stats, now: now), 9876)
        XCTAssertEqual(TypingStat.wordsPerMinute.value(in: stats, now: now), 60, "300 keys in a minute")
        XCTAssertEqual(TypingStat.streak.value(in: stats, now: now), 2, "today and yesterday")

        // Under half a minute of typing there's no speed yet: 0, not a guess.
        defaults.set(10.0, forKey: "statsTypingSeconds")
        XCTAssertEqual(TypingStat.wordsPerMinute.value(in: KeystrokeStats(defaults: defaults, now: now), now: now), 0)
        XCTAssertEqual(Set(TypingStat.caseDisplayRepresentations.keys).count, 4, "every stat has a name in Shortcuts")
    }

    /// The Focus filter, as macOS runs it: on with its values when a Focus
    /// starts, and again with default values when the Focus ends.
    func testFocusFilterAppliesAndPutsBack() async throws {
        let state = AppState.shared
        state.enabled = true
        state.selectedPackID = "cream"
        var filter = ThockBoxFocusFilter()
        filter.soundsOn = false
        filter.switchSet = SwitchSetEntity(id: "holy-panda", name: "Holy Panda")
        _ = try await filter.perform()
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.selectedPackID, "holy-panda")

        filter = ThockBoxFocusFilter()
        filter.soundsOn = true
        filter.switchSet = nil
        _ = try await filter.perform()
        XCTAssertTrue(state.enabled, "sounds come back when the Focus ends")
        XCTAssertEqual(state.selectedPackID, "cream", "and so does the set from before it")
    }

    private func filter(soundsOn: Bool, set: SwitchSetEntity? = nil) -> ThockBoxFocusFilter {
        let filter = ThockBoxFocusFilter()
        filter.soundsOn = soundsOn
        filter.switchSet = set
        return filter
    }

    /// As ThockBox starts it asks macOS for the filter in effect. One that
    /// is on applies, as when logging in during a scheduled Focus.
    func testCatchingUpAppliesTheFilterInEffect() async throws {
        let state = AppState.shared
        state.enabled = true
        await ThockBoxFocusFilter.catchUp(asking: { self.filter(soundsOn: false) })
        XCTAssertFalse(state.enabled)
        _ = try await filter(soundsOn: true).perform()
        XCTAssertTrue(state.enabled, "and the Focus ending puts sounds back")
    }

    /// No filter in effect, which macOS reports as default values or as
    /// "not found": a Focus that ended while ThockBox wasn't running is
    /// put back.
    func testCatchingUpWithNoFilterPutsBackWhatAFocusChanged() async throws {
        let state = AppState.shared
        state.enabled = true
        _ = try await filter(soundsOn: false).perform()
        await ThockBoxFocusFilter.catchUp(asking: { throw SetFocusFilterIntentError.notFound })
        XCTAssertTrue(state.enabled, "not found")

        _ = try await filter(soundsOn: false).perform()
        await ThockBoxFocusFilter.catchUp(asking: { self.filter(soundsOn: true) })
        XCTAssertTrue(state.enabled, "default values")
    }

    /// When macOS can't say which filter is in effect, nothing changes: a
    /// Focus may well be on, and its filter stays applied.
    func testCatchingUpChangesNothingWhenMacOSCantTell() async throws {
        let state = AppState.shared
        state.enabled = true
        _ = try await filter(soundsOn: false).perform()
        await ThockBoxFocusFilter.catchUp(asking: { throw CocoaError(.featureUnsupported) })
        XCTAssertFalse(state.enabled)
        _ = try await filter(soundsOn: true).perform()
        XCTAssertTrue(state.enabled)
    }

    /// A Focus that begins while macOS is still being asked runs the
    /// filter itself. The answer to the question is older than that, and
    /// is dropped: here it would have turned sounds back on.
    func testAFilterRunWhileCatchingUpWins() async throws {
        let state = AppState.shared
        state.enabled = true
        await ThockBoxFocusFilter.catchUp(asking: {
            _ = try await self.filter(soundsOn: false).perform()
            throw SetFocusFilterIntentError.notFound
        })
        XCTAssertFalse(state.enabled)
        _ = try await filter(soundsOn: true).perform()
        XCTAssertTrue(state.enabled)
    }

    /// ThockBox starting up only logs the answer for now (see startUp), so
    /// neither a filter that is on nor none in effect changes anything.
    func testCatchingUpWithoutApplyingChangesNothing() async throws {
        let state = AppState.shared
        state.enabled = true
        await ThockBoxFocusFilter.catchUp(applying: false, asking: { self.filter(soundsOn: false) })
        XCTAssertTrue(state.enabled, "a filter that is on")

        _ = try await filter(soundsOn: false).perform()
        await ThockBoxFocusFilter.catchUp(applying: false, asking: { throw SetFocusFilterIntentError.notFound })
        XCTAssertFalse(state.enabled, "none in effect")
        _ = try await filter(soundsOn: true).perform()
        XCTAssertTrue(state.enabled)
    }

    /// What System Settings shows for a filter under a Focus.
    func testFocusFilterSaysWhatItDoes() {
        func title(soundsOn: Bool, set: SwitchSetEntity?) -> String {
            let filter = ThockBoxFocusFilter()
            filter.soundsOn = soundsOn
            filter.switchSet = set
            return filter.displayRepresentation.title.key
        }
        let panda = SwitchSetEntity(id: "holy-panda", name: "Holy Panda")
        XCTAssertEqual(title(soundsOn: false, set: nil), "Sounds off")
        XCTAssertEqual(title(soundsOn: false, set: panda), "Sounds off", "off wins: the set can't be heard")
        XCTAssertEqual(title(soundsOn: true, set: nil), "No change")
        XCTAssertNotEqual(title(soundsOn: true, set: panda), "No change")
        XCTAssertEqual(String(localized: panda.displayRepresentation.title), "Holy Panda")
    }
}
