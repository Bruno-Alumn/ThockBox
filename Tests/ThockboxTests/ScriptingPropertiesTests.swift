import AppKit
import XCTest
@testable import Thockbox

/// Each property of the AppleScript dictionary, read and set the way macOS
/// does it for a script: by key-value coding on the app delegate. A property
/// that reads or writes the wrong setting, or takes a number as it comes,
/// looks fine in the dictionary and is wrong for every script.
@MainActor
final class ScriptingPropertiesTests: XCTestCase {
    private static let dictionary = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Thockbox.sdef")

    private struct Property {
        let name: String
        let key: String
        let code: String
        let types: Set<String>
        let writable: Bool
        let described: Bool
    }

    private func properties() throws -> [Property] {
        let xml = try XMLDocument(contentsOf: Self.dictionary)
        return try xml.nodes(forXPath: "//class-extension/property").compactMap { $0 as? XMLElement }.map { node in
            func attribute(_ name: String) -> String { node.attribute(forName: name)?.stringValue ?? "" }
            let types = try node.nodes(forXPath: "type/@type").compactMap(\.stringValue) + [attribute("type")]
            return Property(name: attribute("name"),
                            key: try XCTUnwrap(node.nodes(forXPath: "cocoa/@key").first?.stringValue),
                            code: attribute("code"), types: Set(types.filter { !$0.isEmpty }),
                            writable: attribute("access") == "rw", described: !attribute("description").isEmpty)
        }
    }

    private var state: AppState { AppState.shared }
    private var wasScreenCaptured: (() -> Bool)!

    /// The properties act on `AppState.shared`, which gets a store of its
    /// own first. Turning a mute on there must not look at this Mac: reading
    /// calendars asks the user for access, and a call, music or a screen
    /// recording going on would mute in the middle of a test.
    override func setUp() async throws {
        SharedAppState.isolate()
        state.readsCalendars = false
        state.watchesAudioActivity = false
        state.watchesPlaces = false
        state.postsNotifications = false
        wasScreenCaptured = state.isScreenCaptured
        state.isScreenCaptured = { false }
    }

    override func tearDown() async throws {
        state.isScreenCaptured = wasScreenCaptured
    }

    /// The switches of the dictionary and the settings they stand for.
    private let switches: [String: ReferenceWritableKeyPath<AppState, Bool>] = [
        "mouseClicks": \.mouseClicks, "scrollSounds": \.scrollSounds, "returnDing": \.returnDing,
        "muteDuringCalls": \.muteDuringCalls, "muteWhileGaming": \.muteWhileGaming,
        "muteWhileMedia": \.muteWhileMedia, "muteDuringMeetings": \.muteDuringMeetings,
        "headphonesOnly": \.headphonesOnly, "muteWhenLocked": \.muteWhenLocked,
        "muteWhileSharing": \.muteWhileSharing,
    ]

    /// Scripts tell properties apart by name and by four-letter code: two
    /// alike, and one of them can't be reached. Every one says what it's for.
    func testEveryPropertyHasItsOwnNameCodeAndKey() throws {
        let all = try properties()
        XCTAssertEqual(all.count, 19, "a new property needs its tests in this file")
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "names")
        XCTAssertEqual(Set(all.map(\.code)).count, all.count, "codes")
        XCTAssertEqual(Set(all.map(\.key)).count, all.count, "keys")
        for property in all {
            XCTAssertEqual(property.code.unicodeScalars.count, 4, property.name)
            XCTAssertTrue(property.described, property.name)
            XCTAssertFalse(property.types.isEmpty, property.name)
        }
    }

    /// Reading a property gives what the dictionary says it is. macOS hands
    /// the value to the script as that type, and one of another type reaches
    /// it as an error or as nonsense.
    func testEveryPropertyReadsAsTheTypeTheDictionaryDeclares() throws {
        let delegate = AppDelegate()
        for property in try properties() {
            let value = delegate.value(forKey: property.key)
            switch property.types {
            case ["boolean"]:
                let number = try XCTUnwrap(value as? NSNumber, property.name)
                XCTAssertTrue(Self.isBoolean(number), "\(property.name) is a boolean")
            case ["integer"]:
                let number = try XCTUnwrap(value as? NSNumber, property.name)
                XCTAssertFalse(Self.isBoolean(number), "\(property.name) is a number")
                XCTAssertFalse(CFNumberIsFloatType(number), "\(property.name) is a whole number")
            case ["real"]:
                let number = try XCTUnwrap(value as? NSNumber, property.name)
                XCTAssertTrue(CFNumberIsFloatType(number), "\(property.name) is a real number")
            case ["text"]:
                XCTAssertTrue(value is String, "\(property.name) is text")
            case ["date", "missing value"]:
                XCTAssertTrue(value == nil || value is Date, "\(property.name) is a date or missing value")
            default:
                XCTFail("\(property.name): no check for \(property.types.sorted())")
            }
        }
    }

    /// Whether key-value coding gave a Bool. On Apple Silicon that is a
    /// boolean object. On Intel, Objective-C's BOOL is a signed char, so it
    /// arrives as a char that is 0 or 1, and macOS makes the script's
    /// boolean from it by the type the dictionary declares.
    private static func isBoolean(_ number: NSNumber) -> Bool {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return true }
        #if arch(x86_64)
        return String(cString: number.objCType) == "c" && [0, 1].contains(number.intValue)
        #else
        return false
        #endif
    }

    /// A property scripts may set has a setter; one they may only read has
    /// none, so nothing a script does can change a count or the reason for a
    /// mute. (macOS refuses the script by the dictionary; without a setter
    /// the app couldn't do it either.)
    func testOnlyThePropertiesDeclaredWritableCanBeSet() throws {
        let delegate = AppDelegate()
        let all = try properties()
        for property in all {
            let setter = NSSelectorFromString("set" + property.key.prefix(1).uppercased() + property.key.dropFirst() + ":")
            XCTAssertEqual(delegate.responds(to: setter), property.writable,
                           "\(property.name) is \(property.writable ? "read and write" : "read only")")
        }
        XCTAssertEqual(Set(all.filter { !$0.writable }.map(\.key)),
                       ["automaticallyMuted", "muteReason", "keystrokesToday", "keystrokesTotal"])
    }

    /// Every on/off property sets its own setting and no other, and reads
    /// back what was set. A setter copied from the line above it writes the
    /// other property's setting, and nothing else shows it.
    func testEachSwitchSetsAndReadsItsOwnSetting() throws {
        let declared = try properties().filter { $0.types == ["boolean"] && $0.writable }.map(\.key)
        XCTAssertEqual(Set(declared), Set(switches.keys).union(["soundsEnabled"]),
                       "a new on/off property needs a line in `switches`")
        let delegate = AppDelegate()
        let before = switches.mapValues { state[keyPath: $0] }
        defer { for (key, path) in switches { state[keyPath: path] = before[key] ?? false } }
        // All off first, so one turned on is the only one that is on.
        for path in switches.values { state[keyPath: path] = false }

        for (key, path) in switches.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(delegate.value(forKey: key) as? Bool, false, "\(key) reads off")
            delegate.setValue(true, forKey: key)
            XCTAssertTrue(state[keyPath: path], "\(key) turned its setting on")
            XCTAssertEqual(switches.filter { state[keyPath: $0.value] }.map(\.key), [key], "and only its own")
            XCTAssertEqual(switches.keys.filter { delegate.value(forKey: $0) as? Bool == true }, [key],
                           "\(key) is the only one that reads on")
            delegate.setValue(false, forKey: key)
            XCTAssertFalse(state[keyPath: path], "\(key) turned its setting off")
            XCTAssertEqual(delegate.value(forKey: key) as? Bool, false)
        }
    }

    /// `sounds enabled` reads what it was set to, both ways.
    func testSoundsEnabledReadsBackWhatWasSet() {
        let was = state.enabled
        defer { state.enabled = was }
        let delegate = AppDelegate()
        delegate.setValue(false, forKey: "soundsEnabled")
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(delegate.value(forKey: "soundsEnabled") as? Bool, false)
        delegate.setValue(true, forKey: "soundsEnabled")
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(delegate.value(forKey: "soundsEnabled") as? Bool, true)
    }

    /// `set mute after idle to 20` lands on 15, a choice Settings can show,
    /// and so does every other number a script can send. Kept as sent, the
    /// idle mute ran on a timeout no control showed, and Settings showed an
    /// empty picker.
    func testMuteAfterIdleLandsOnAnOfferedChoice() {
        let was = state.idleTimeoutMinutes
        defer { state.idleTimeoutMinutes = was }
        let delegate = AppDelegate()
        for (sent, kept) in [(0, 0), (1, 1), (5, 5), (15, 15), (30, 30), (60, 60),
                             (4, 5), (20, 15), (50, 60), (500, 60), (-3, 0), (Int.min, 0), (Int.max, 60)] {
            delegate.setValue(sent, forKey: "muteAfterIdle")
            XCTAssertEqual(state.idleTimeoutMinutes, kept, "\(sent)")
            XCTAssertEqual(delegate.value(forKey: "muteAfterIdle") as? Int, kept, "\(sent) reads back")
        }
        // A real number, as JavaScript for Automation sends every number.
        delegate.setValue(14.6, forKey: "muteAfterIdle")
        XCTAssertEqual(state.idleTimeoutMinutes, 15)
        for odd in [Double.nan, .infinity, -.infinity, 1e300, -1e300] {
            delegate.setValue(odd, forKey: "muteAfterIdle")
            XCTAssertTrue(AppState.idleTimeoutChoices.contains(state.idleTimeoutMinutes),
                          "\(odd) became \(state.idleTimeoutMinutes)")
        }
    }

    /// `sound volume` reads back as the number it was set to, within 0 to 1.
    func testSoundVolumeReadsBackWhatWasSet() throws {
        let was = state.volume
        defer { state.saveVolume(was) }
        let delegate = AppDelegate()
        for (sent, kept) in [(0.0, 0.0), (0.25, 0.25), (1.0, 1.0), (7.0, 1.0), (-0.5, 0.0)] {
            delegate.setValue(sent, forKey: "soundVolume")
            XCTAssertEqual(try XCTUnwrap(delegate.value(forKey: "soundVolume") as? Double), kept, accuracy: 0.0001,
                           "\(sent)")
            XCTAssertEqual(Double(state.volume), kept, accuracy: 0.0001, "\(sent)")
        }
    }

    /// Two sets with nothing to play, in folders of their own: switching to
    /// one makes no sound, whatever the shared state has loaded.
    private func silentSets() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThockboxTests-scripted-sets-\(UUID().uuidString)")
        for (id, name) in [("scripted-a", "Alpha Test Set"), ("scripted-b", "Bravo Test Set")] {
            let set = folder.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
            let manifest = SoundPackManifest(id: id, name: name, attribution: nil, license: nil,
                                             keys: ["default": .init(down: ["no-such-recording.wav"], up: nil)],
                                             gainDb: nil)
            try JSONEncoder().encode(manifest).write(to: set.appendingPathComponent("pack.json"))
        }
        return folder
    }

    /// `sound pack` reads as the ID of the set in use, and setting it to an
    /// ID or to a name, in any capitals, switches to that set.
    func testSoundPackSwitchesByIDOrNameAndReadsBackTheID() throws {
        let folder = try silentSets()
        let nothing = folder.appendingPathComponent("none-added")
        // What the shared state had, to put back: the folders its sets came from.
        let wasSelected = state.selectedPackID
        let wasFolders = Array(Set(state.packs.map { $0.url.deletingLastPathComponent() }))
        defer {
            state.reloadPacks(bundled: wasFolders.first ?? nothing, added: wasFolders.dropFirst().first ?? nothing)
            state.selectedPackID = wasSelected
            try? FileManager.default.removeItem(at: folder)
        }
        state.reloadPacks(bundled: folder, added: nothing)
        XCTAssertEqual(state.packs.map(\.id), ["scripted-a", "scripted-b"])
        let delegate = AppDelegate()

        delegate.setValue("scripted-b", forKey: "soundPack")
        XCTAssertEqual(state.selectedPackID, "scripted-b", "by ID")
        XCTAssertEqual(delegate.value(forKey: "soundPack") as? String, "scripted-b")
        delegate.setValue("alpha TEST set", forKey: "soundPack")
        XCTAssertEqual(state.selectedPackID, "scripted-a", "by name, in any capitals")
        XCTAssertEqual(delegate.value(forKey: "soundPack") as? String, "scripted-a", "and it reads as the ID")
        delegate.setValue("Charlie Test Set", forKey: "soundPack")
        XCTAssertEqual(state.selectedPackID, "scripted-a", "no such set: nothing changes")

        // A selected set that's gone (deleted in Finder) reads as the set
        // that plays in its place, which is one a script can set again.
        state.selectedPackID = "a-set-that-is-gone"
        XCTAssertEqual(delegate.value(forKey: "soundPack") as? String, "scripted-a")
        XCTAssertEqual(state.currentPack?.id, "scripted-a")
    }

    /// `automatically muted` and `mute reason` say whether a mute is on and
    /// why, in a sentence, and nothing while there is none.
    func testAutomaticMuteAndItsReasonAreReported() throws {
        XCTAssertNil(state.automaticMute, "something already mutes the shared state")
        let wasOn = state.muteWhenLocked
        defer {
            state.setScreenLocked(false)
            state.muteWhenLocked = wasOn
        }
        let delegate = AppDelegate()
        XCTAssertEqual(delegate.value(forKey: "automaticallyMuted") as? Bool, false)
        XCTAssertEqual(delegate.value(forKey: "muteReason") as? String, "")
        delegate.setValue(true, forKey: "muteWhenLocked")
        state.setScreenLocked(true)
        XCTAssertEqual(delegate.value(forKey: "automaticallyMuted") as? Bool, true)
        XCTAssertEqual(delegate.value(forKey: "muteReason") as? String, "Muted while the screen is locked.")
        state.setScreenLocked(false)
        XCTAssertEqual(delegate.value(forKey: "automaticallyMuted") as? Bool, false)
        XCTAssertEqual(delegate.value(forKey: "muteReason") as? String, "")
    }

    /// `keystrokes today` and `keystrokes total` are today's count and the
    /// count of all time, each its own: on a new day today's starts over
    /// and the total doesn't.
    func testKeystrokeCountsReadTodayAndAllTime() {
        let stats = state.stats
        let delegate = AppDelegate()
        func counts() -> [Int?] {
            [delegate.value(forKey: "keystrokesToday") as? Int, delegate.value(forKey: "keystrokesTotal") as? Int]
        }
        stats.rollOver()    // show what has been counted so far
        let (today, total) = (stats.shown.today, stats.shown.total)
        for _ in 0..<3 { stats.record() }
        stats.rollOver()
        XCTAssertEqual(counts(), [today + 3, total + 3])
        // A day and a half on is another day at any hour, also on the long
        // day when the clocks go back.
        stats.rollOver(now: Date().addingTimeInterval(36 * 3600))
        XCTAssertEqual(counts(), [0, total + 3], "a new day")
        // Back to today, for the tests after this one: the day's count returns.
        stats.rollOver()
        XCTAssertEqual(counts(), [today + 3, total + 3])
    }

    /// `off until` reads as missing value while no timed off runs, and as
    /// the time sounds come back while one does.
    func testOffUntilReadsAsMissingValueUnlessATimedOffRuns() throws {
        let was = state.enabled
        defer { state.enabled = was }
        let delegate = AppDelegate()
        state.enabled = true
        XCTAssertNil(delegate.value(forKey: "offUntil"))
        state.turnOff()
        XCTAssertNil(delegate.value(forKey: "offUntil"), "off, but not for a time")
        let now = Date()
        state.turnOff(for: 600, now: now)
        XCTAssertEqual(delegate.value(forKey: "offUntil") as? Date, now.addingTimeInterval(600))
    }
}
