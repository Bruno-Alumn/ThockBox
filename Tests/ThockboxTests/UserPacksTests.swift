import AVFoundation
import XCTest
@testable import Thockbox

final class UserPacksTests: XCTestCase {
    private var work: URL!
    private var library: URL { work.appendingPathComponent("Library") }
    private static let cream = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds/cream")

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("UserPacksTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// A folder of real recordings, named the way someone might name them.
    private func recordings(_ folder: String, _ names: [String: String]) throws -> URL {
        let dir = work.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, source) in names {
            try FileManager.default.copyItem(at: Self.cream.appendingPathComponent(source),
                                             to: dir.appendingPathComponent(name))
        }
        return dir
    }

    /// The installed app's added sets are its own. A copy with another
    /// bundle ID (the launch check's, one made to try a build) used to
    /// read and change the same folder, though its settings were its own.
    func testACopyWithAnotherBundleIDKeepsItsOwnSets() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path
        XCTAssertEqual(UserPacks.directory(forBundleID: "io.github.bruno-alumn.thockbox").path,
                       support + "/ThockBox/Sounds", "where every version has kept them")
        XCTAssertEqual(UserPacks.directory(forBundleID: nil).path, support + "/ThockBox/Sounds", "a bare build")
        XCTAssertEqual(UserPacks.directory(forBundleID: "io.github.bruno-alumn.thockbox.healthcheck").path,
                       support + "/io.github.bruno-alumn.thockbox.healthcheck/Sounds")
    }

    func testFileNamesDecideWhichKeysTheyPlayFor() throws {
        let manifest = try UserPacks.manifest(id: "user-x", name: "X", files: [
            "key1.wav", "key2.wav", "Space Bar.wav", "return.wav", "backspace.wav",
            "key-up.wav", "space_release.wav", "notes.wav",
        ])
        XCTAssertEqual(manifest.keys["default"]?.down, ["key1.wav", "key2.wav", "notes.wav"])
        XCTAssertEqual(manifest.keys["default"]?.up, ["key-up.wav"])
        XCTAssertEqual(manifest.keys["space"]?.down, ["Space Bar.wav"])
        XCTAssertEqual(manifest.keys["space"]?.up, ["space_release.wav"])
        XCTAssertEqual(manifest.keys["enter"]?.down, ["return.wav"])
        XCTAssertEqual(manifest.keys["backspace"]?.down, ["backspace.wav"])
    }

    func testOnlySpecialKeySoundsStillPlayForLetters() throws {
        let manifest = try UserPacks.manifest(id: "user-x", name: "X", files: ["space.wav", "enter.wav"])
        XCTAssertEqual(manifest.keys["default"]?.down, ["enter.wav", "space.wav"])
    }

    func testReleaseOnlyIsRejected() {
        XCTAssertThrowsError(try UserPacks.manifest(id: "user-x", name: "X", files: ["key-up.wav"]))
    }

    func testImportedFolderLoadsAndPlaysLikeABundledSet() throws {
        let folder = try recordings("My Board", [
            "a.mp3": "press/GENERIC_R1.mp3", "b.mp3": "press/GENERIC_R2.mp3",
            "space.mp3": "press/SPACE.mp3", "up.mp3": "release/GENERIC.mp3",
            "readme.txt": "LICENSE",
        ])
        let id = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(id, "user-my-board")

        let pack = try XCTUnwrap(SoundPack.discover(in: library).first)
        XCTAssertEqual(pack.name, "My Board")
        XCTAssertTrue(UserPacks.isUserPack(pack, in: library))
        XCTAssertEqual(pack.samples(for: .row2, up: false), ["a.mp3", "b.mp3"], "no row sounds: letters use the defaults")
        XCTAssertEqual(pack.samples(for: .space, up: false), ["space.mp3"])
        XCTAssertEqual(pack.samples(for: .row2, up: true), ["up.mp3"])

        let engine = SoundEngine()
        engine.load(pack: pack)
        XCTAssertEqual(engine.buffers.count, 4, "every recording decodes; the text file was skipped")
    }

    func testImportingTwiceKeepsBoth() throws {
        let folder = try recordings("Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library), "user-board")
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library), "user-board-2")
        XCTAssertEqual(SoundPack.discover(in: library).count, 2)
    }

    func testFolderWithoutAudioIsRejected() throws {
        let folder = try recordings("Empty", ["readme.txt": "LICENSE"])
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.appendingPathComponent("user-empty").path),
                       "nothing is left behind")
    }

    /// A set you added can be exported, shared and added again, keeping its
    /// key mapping (not rebuilt from file names) under an id of its own.
    func testExportedSetImportsAgainUnchanged() throws {
        let folder = try recordings("Desk Board", [
            "a.mp3": "press/GENERIC_R1.mp3", "space.mp3": "press/SPACE.mp3", "up.mp3": "release/GENERIC.mp3",
        ])
        _ = try UserPacks.importPack(from: [folder], into: library)
        let original = try XCTUnwrap(SoundPack.discover(in: library).first)

        let shared = work.appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let exported = shared.appendingPathComponent("Desk Board")
        try UserPacks.export(original, as: exported)
        try Data().write(to: exported.appendingPathComponent("stale.txt"))
        // Replacing, as confirmed in the save panel.
        try UserPacks.export(original, as: exported, moveToTrash: moveToTestTrash)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shared.path), ["Desk Board"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: exported.appendingPathComponent("stale.txt").path))

        let id = try UserPacks.importPack(from: [exported], into: library)
        XCTAssertNotEqual(id, original.id, "a copy, not a replacement")
        let copy = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(copy.name, "Desk Board")
        XCTAssertEqual(copy.manifest.keys.mapValues(\.down), original.manifest.keys.mapValues(\.down))
        XCTAssertEqual(copy.manifest.keys.mapValues(\.up), original.manifest.keys.mapValues(\.up))
        XCTAssertEqual(copy.samples(for: .space, up: false), ["space.mp3"])

        // As its pack.json says, where the names say otherwise: the
        // recording called "space" plays for Return, and the one called
        // "up" is a press.
        var edited = original.manifest
        edited.keys = ["default": .init(down: ["a.mp3", "up.mp3"], up: nil), "enter": .init(down: ["space.mp3"], up: ["a.mp3"])]
        try UserPacks.write(edited, to: exported)
        let again = try UserPacks.importPack(from: [exported], into: library)
        let changed = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == again })
        XCTAssertEqual(changed.manifest.keys.mapValues(\.down), ["default": ["a.mp3", "up.mp3"], "enter": ["space.mp3"]])
        XCTAssertEqual(changed.manifest.keys.mapValues(\.up), ["default": nil, "enter": ["a.mp3"]])
        XCTAssertEqual(changed.samples(for: .enter, up: false), ["space.mp3"])
    }

    /// A CAF file whose header promises `frames` of sound, with none of it
    /// written after the header: it opens, says how long it is, and holds
    /// nothing to play.
    private func headerOnly(at url: URL, promising frames: Int64 = 1_000) throws {
        var header = Data()
        func bigEndian<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.bigEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: Array("caff".utf8)); bigEndian(UInt16(1)); bigEndian(UInt16(0))
        header.append(contentsOf: Array("desc".utf8)); bigEndian(Int64(32))
        bigEndian(Double(8_000).bitPattern)
        header.append(contentsOf: Array("lpcm".utf8)); bigEndian(UInt32(0))
        bigEndian(UInt32(1)); bigEndian(UInt32(1)); bigEndian(UInt32(1)); bigEndian(UInt32(8))
        header.append(contentsOf: Array("data".utf8)); bigEndian(frames + 4); bigEndian(UInt32(0))
        try header.write(to: url)
    }

    /// A recording that opens and says how long it is, with nothing in it
    /// to play (a copy that stopped part-way), was taken for its word:
    /// the set was added and selected, and its keys were silent.
    func testARecordingWithNothingToPlayIsNotTaken() throws {
        let damaged = work.appendingPathComponent("damaged.caf")
        try headerOnly(at: damaged)
        XCTAssertEqual(try AVAudioFile(forReading: damaged).length, 1_000, "it says it holds sound")
        XCTAssertNil(UserPacks.duration(of: damaged))
        XCTAssertThrowsError(try UserPacks.importPack(from: [damaged], into: library)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("These files couldn't be read as audio."), error.localizedDescription)
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)

        // Among recordings that play, it's left out like any other that doesn't.
        let folder = try recordings("Stick", ["key.mp3": "press/GENERIC_R1.mp3"])
        try headerOnly(at: folder.appendingPathComponent("damaged.caf"))
        let id = try UserPacks.importPack(from: [folder], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(added.manifest.keys["default"]?.down, ["key.mp3"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: added.url.path).sorted(), ["key.mp3", "pack.json"])

        // And a set that lists it is refused, naming it.
        let made = try recordings("Made", ["a.mp3": "press/GENERIC_R1.mp3"])
        try headerOnly(at: made.appendingPathComponent("b.caf"))
        try UserPacks.write(SoundPackManifest(id: "made", name: "Made", attribution: nil, license: nil,
                                              keys: ["default": .init(down: ["a.mp3", "b.caf"], up: nil)], gainDb: nil), to: made)
        XCTAssertThrowsError(try UserPacks.importPack(from: [made], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "This set lists sounds that are missing or can't be played: b.caf.")
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 1)
        // What plays is still taken for what it is.
        XCTAssertEqual(try XCTUnwrap(UserPacks.duration(of: folder.appendingPathComponent("key.mp3"))), 0.2, accuracy: 0.19)
    }

    /// Each recording can be as long as a key, and there can be hundreds:
    /// five hundred of ten seconds are read whole at every launch and held
    /// (about 1.9 GB). A set's recordings come to ten minutes in all at
    /// most, as a Mechvibes pack's do.
    func testRecordingsThatComeToMoreThanASetHoldsAreRefused() throws {
        XCTAssertEqual(UserPacks.mostSeconds, 600)
        XCTAssertEqual(UserPacks.mostSeconds, Double(MechvibesPack.mostSamples) / (48_000 * 2), "what a Mechvibes pack may hold")
        let folder = try recordings("Many", ["a.mp3": "press/GENERIC_R1.mp3", "b.mp3": "press/GENERIC_R1.mp3",
                                             "c.mp3": "press/GENERIC_R1.mp3"])
        let each = try XCTUnwrap(UserPacks.duration(of: folder.appendingPathComponent("a.mp3")))
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library, mostSeconds: each * 2.5)) { error in
            XCTAssertEqual(error.localizedDescription, UserPacks.ImportError.tooMuch.errorDescription)
        }
        XCTAssertEqual(UserPacks.ImportError.tooMuch.errorDescription,
                       "These recordings come to more than 10 minutes in all. Add recordings of single key presses.")
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
        XCTAssertNoThrow(try UserPacks.importPack(from: [folder], into: library, mostSeconds: each * 3.5))

        // The same for a set with a pack.json, by what it lists.
        try UserPacks.write(SoundPackManifest(id: "many", name: "Many", attribution: nil, license: nil,
                                              keys: ["default": .init(down: ["a.mp3", "b.mp3"], up: ["c.mp3"])], gainDb: nil), to: folder)
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library, mostSeconds: each * 2.5)) { error in
            XCTAssertEqual(error.localizedDescription, UserPacks.ImportError.tooMuch.errorDescription)
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 1)
        XCTAssertNoThrow(try UserPacks.importPack(from: [folder], into: library, mostSeconds: each * 3.5))
        XCTAssertNoThrow(try UserPacks.importPack(from: [folder], into: library), "and far within the real limit")
    }

    /// Two sets chosen or dropped together were added as one: their
    /// pack.json files were passed over, and the recordings of both were
    /// given keys by their file names under the first one's name. Each is
    /// a set of its own, and is added alone.
    func testTwoSetsAreNotAddedAsOne() throws {
        func exported(_ name: String, enterPlays file: String) throws -> URL {
            let folder = try recordings(name, ["x.mp3": "press/GENERIC_R1.mp3", "y.mp3": "press/SPACE.mp3"])
            try UserPacks.write(SoundPackManifest(id: "user-\(name.lowercased())", name: name, attribution: nil, license: nil,
                                                  keys: ["default": .init(down: ["x.mp3"], up: nil),
                                                         "enter": .init(down: [file], up: nil)], gainDb: nil), to: folder)
            return folder
        }
        let desk = try exported("Desk", enterPlays: "y.mp3")
        let loft = try exported("Loft", enterPlays: "y.mp3")
        let loose = try recordings("Loose", ["key.mp3": "press/GENERIC_R1.mp3"])
        let mechvibes = try recordings("Mech", ["sound.mp3": "press/GENERIC_R1.mp3"])
        try Data(#"{"name":"Mech","defines":{"30":"sound.mp3"}}"#.utf8).write(to: mechvibes.appendingPathComponent("config.json"))

        for (sources, named) in [([desk, loft], "Desk"), ([loose, loft], "Loft"), ([loose, mechvibes], "Mech"),
                                 ([loose, desk.appendingPathComponent("pack.json")], "Desk")] {
            XCTAssertThrowsError(try UserPacks.importPack(from: sources, into: library), "\(sources.map(\.lastPathComponent))") { error in
                XCTAssertEqual(error.localizedDescription,
                               "“\(named)” is a switch set of its own. Add it by itself, one switch set at a time.")
            }
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)
        // Everything in a set's folder, selected, is that set: so are its
        // folder and its pack.json together.
        let stray = try recordings("Stray", ["z.mp3": "press/SPACE.mp3"])
        for sources in [[desk.appendingPathComponent("x.mp3"), desk.appendingPathComponent("y.mp3"), desk.appendingPathComponent("pack.json")],
                        [desk, desk.appendingPathComponent("pack.json")],
                        [mechvibes.appendingPathComponent("sound.mp3"), mechvibes.appendingPathComponent("config.json")]] {
            let id = try UserPacks.importPack(from: sources, into: library)
            let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
            let isDesk = sources[0].path.hasPrefix(desk.path)
            XCTAssertEqual(added.name, isDesk ? "Desk" : "Mech")
            if isDesk { XCTAssertEqual(added.samples(for: .enter, up: false), ["y.mp3"], "as its pack.json says") }
            try FileManager.default.removeItem(at: added.url)
        }
        // With anything from somewhere else, it isn't.
        XCTAssertThrowsError(try UserPacks.importPack(from: [desk.appendingPathComponent("x.mp3"), desk.appendingPathComponent("pack.json"),
                                                             stray.appendingPathComponent("z.mp3")], into: library))
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)
        // Nor with a second set lying in the first one's folder, whichever
        // comes first: the second was passed over without a word.
        let inner = desk.appendingPathComponent("Inner")
        for set in [loft, mechvibes] {
            try FileManager.default.copyItem(at: set, to: inner)
            for sources in [[desk.appendingPathComponent("pack.json"), inner], [inner, desk.appendingPathComponent("pack.json")]] {
                XCTAssertThrowsError(try UserPacks.importPack(from: sources, into: library), sources[0].lastPathComponent)
            }
            try FileManager.default.removeItem(at: inner)
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)
        // One at a time, each as its pack.json says.
        for set in [desk, loft] {
            let id = try UserPacks.importPack(from: [set], into: library)
            let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
            XCTAssertEqual(added.samples(for: .enter, up: false), ["y.mp3"])
        }
        // Folders of recordings still go together into one.
        let more = try recordings("More", ["other.mp3": "press/SPACE.mp3"])
        let id = try UserPacks.importPack(from: [loose, more], into: library)
        XCTAssertEqual(try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id }).manifest.keys["default"]?.down,
                       ["key.mp3", "other.mp3"])
    }

    /// A pack.json or config.json is read whole. One of any size was: a
    /// file of gigabytes with that name took the memory it asked for.
    func testAPackJSONLargerThanASetsCanBeIsNotRead() throws {
        let padding = String(repeating: " ", count: UserPacks.largestManifest)
        let set = try recordings("Big", ["a.mp3": "press/GENERIC_R1.mp3"])
        let manifest = #"{"id":"user-big","name":"Big","keys":{"default":{"down":["a.mp3"]}}}"#
        try Data((manifest + padding).utf8).write(to: set.appendingPathComponent("pack.json"))
        XCTAssertThrowsError(try UserPacks.importPack(from: [set], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "This folder's pack.json is larger than a switch set's can be.")
        }
        let pack = try recordings("Mech", ["sound.mp3": "press/GENERIC_R1.mp3"])
        try Data((#"{"name":"Mech","defines":{"30":"sound.mp3"}}"# + padding).utf8).write(to: pack.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try UserPacks.importPack(from: [pack], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "This pack's config.json is larger than a pack's can be.")
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)

        // Nor one put among the sets by hand, which is read each time the
        // menu opens.
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: set, to: library.appendingPathComponent("user-big"))
        XCTAssertEqual(SoundPack.discover(in: library).count, 0)
        // Within the limit, both are read as before.
        try Data(manifest.utf8).write(to: library.appendingPathComponent("user-big/pack.json"))
        XCTAssertEqual(SoundPack.discover(in: library).map(\.id), ["user-big"])
        try Data(manifest.utf8).write(to: set.appendingPathComponent("pack.json"))
        XCTAssertNoThrow(try UserPacks.importPack(from: [set], into: library))

        // One within the limit as it's read can be over it as it's
        // written, an entry to a line: added so, it was passed over each
        // time the sets were listed, and its folder stayed, unlisted.
        let before = SoundPack.discover(in: library).map(\.id)
        let often = Array(repeating: #""a.mp3""#, count: 300_000).joined(separator: ",")
        let compact = #"{"id":"user-often","name":"Often","keys":{"default":{"down":["# + often + "]}}}"
        XCTAssertLessThan(compact.utf8.count, UserPacks.largestManifest)
        try Data(compact.utf8).write(to: set.appendingPathComponent("pack.json"))
        XCTAssertThrowsError(try UserPacks.importPack(from: [set], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "This folder's pack.json is larger than a switch set's can be.")
        }
        XCTAssertEqual(SoundPack.discover(in: library).map(\.id), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path).filter { !$0.hasPrefix(".") }.sorted(), before.sorted(),
                       "and no folder left among the sets")
    }

    /// A set kept somewhere else, with a link to it among the sets, was
    /// exported as the link: on another Mac it leads nowhere.
    func testASetThatIsALinkIsExportedAsItsFolder() throws {
        let elsewhere = work.appendingPathComponent("Drive")
        let folder = try recordings("Loft", ["a.mp3": "press/GENERIC_R1.mp3"])
        let id = try UserPacks.importPack(from: [folder], into: elsewhere)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent(id),
                                                   withDestinationURL: elsewhere.appendingPathComponent(id))
        let linked = try XCTUnwrap(SoundPack.discover(in: library).first)
        let target = work.appendingPathComponent("Shared Loft")
        try UserPacks.export(linked, as: target)
        var info = stat()
        XCTAssertEqual(lstat(target.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR, "a folder, not a link to one")
        try FileManager.default.removeItem(at: elsewhere)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted(), ["a.mp3", "pack.json"])
        // And over a folder that's there.
        let other = try UserPacks.importPack(from: [folder], into: elsewhere)
        try FileManager.default.removeItem(at: library.appendingPathComponent(id))
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent(other),
                                                   withDestinationURL: elsewhere.appendingPathComponent(other))
        let again = try XCTUnwrap(SoundPack.discover(in: library).first)
        try UserPacks.export(again, as: target, moveToTrash: moveToTestTrash)
        XCTAssertEqual(lstat(target.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR)

        // Not into the set's own folder, where the copy went on into its
        // own copy until the path was too long: through the link, that
        // is the folder it leads to.
        // Nor over that folder or an ancestor folder (which would trash it),
        // nor with different casing on case-insensitive APFS.
        for bad in [elsewhere,
                    elsewhere.appendingPathComponent("Beside/.."),
                    elsewhere.appendingPathComponent(other),
                    again.url.appendingPathComponent("Shared"),
                    elsewhere.appendingPathComponent(other).appendingPathComponent("Shared"),
                    elsewhere.appendingPathComponent(other.uppercased()).appendingPathComponent("Shared"),
                    elsewhere.appendingPathComponent(other).appendingPathComponent("press/Shared")] {
            XCTAssertThrowsError(try UserPacks.export(again, as: bad), bad.path) { error in
                XCTAssertEqual(error.localizedDescription, "A set can't be exported into its own folder. Choose another place for it.")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.appendingPathComponent(other).path).sorted(),
                       ["a.mp3", "pack.json"], "nothing was put there")
        XCTAssertNoThrow(try UserPacks.export(again, as: elsewhere.appendingPathComponent("Beside")), "beside it is another place")
    }

    /// The first copy of a recording is under its own name, which fits
    /// the disk it came from and not always this one: a name from a USB
    /// stick with its accents written in one piece is longer here, where
    /// they're written apart. It was copied uncut, and the set refused in
    /// the disk's words. Cut to fit, like a second copy's.
    func testAFirstCopysNameIsCutToFitToo() throws {
        let long = String(repeating: "\u{E9}", count: 200) + " release.wav"
        XCTAssertGreaterThan(long.decomposedStringWithCanonicalMapping.utf16.count, 255)
        let name = UserPacks.targetName(for: long) { _ in false }
        XCTAssertLessThanOrEqual(name.decomposedStringWithCanonicalMapping.utf16.count, 255)
        XCTAssertTrue(name.hasSuffix(".wav"))
        XCTAssertTrue(name.hasPrefix("\u{E9}\u{E9}"))
        XCTAssertNoThrow(try Data("x".utf8).write(to: work.appendingPathComponent(name)), "a name the disk takes")
        let second = UserPacks.targetName(for: long) { $0 == name }
        XCTAssertTrue(second.hasPrefix("2-\u{E9}"))
        XCTAssertLessThanOrEqual(second.decomposedStringWithCanonicalMapping.utf16.count, 255)
        XCTAssertNoThrow(try Data("x".utf8).write(to: work.appendingPathComponent(second)))
        // Names that fit are as they were.
        XCTAssertEqual(UserPacks.targetName(for: "key.wav") { _ in false }, "key.wav")
        XCTAssertEqual(UserPacks.targetName(for: "key.wav") { $0 == "key.wav" }, "2-key.wav")
        XCTAssertEqual(UserPacks.targetName(for: "key.wav") { ["key.wav", "2-key.wav"].contains($0) }, "3-key.wav")
    }

    /// The name offered in the save panel when a set is exported is the
    /// set's name as a file name. A Mechvibes pack or a pack.json can name
    /// a set anything: "Cream/Lubed" asked for a folder inside another, and
    /// ".hidden" for a folder Finder doesn't show.
    func testASetIsExportedUnderANameAFolderCanHave() throws {
        func offered(_ name: String, id: String = "user-x") -> String {
            UserPacks.exportName(for: SoundPack(manifest: SoundPackManifest(id: id, name: name, keys: [:]),
                                                url: URL(fileURLWithPath: "/")))
        }
        XCTAssertEqual(offered("Desk Board"), "Desk Board", "an ordinary name is offered as it is")
        XCTAssertEqual(offered("Cream/Lubed"), "Cream-Lubed")
        XCTAssertEqual(offered("NK: Cream"), "NK- Cream", "Finder shows a colon as a slash")
        XCTAssertEqual(offered(".hidden"), "hidden")
        XCTAssertEqual(offered(" .. My Board\n"), "My Board")
        XCTAssertEqual(offered("Two\nLines"), "Two Lines")
        XCTAssertEqual(offered("...", id: "user-switches"), "user-switches", "nothing left of the name: the id")
        XCTAssertEqual(offered("/", id: "/"), "-")
        XCTAssertEqual(offered("", id: ""), "Switch Set")
        XCTAssertLessThanOrEqual(offered(String(repeating: "é", count: 300)).utf8.count, 200)

        // And a set with such a name exports to one folder, where it was put.
        let folder = try recordings("Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "b", name: "Cream/Lubed", keys: keys), to: folder)
        let id = try UserPacks.importPack(from: [folder], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(added.name, "Cream/Lubed", "the set keeps its name")
        let shared = work.appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try UserPacks.export(added, as: shared.appendingPathComponent(UserPacks.exportName(for: added)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shared.path), ["Cream-Lubed"])
    }

    /// Exporting over a folder that's already there moves that folder to
    /// the Trash. It used to be deleted for good, and the name offered is
    /// the set's: often the name of the folder the recordings came from,
    /// which can hold more than the set took.
    func testExportingOverAFolderMovesItToTheTrash() throws {
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3", "notes.txt": "LICENSE"])
        try longRecording(at: folder.appendingPathComponent("whole take.wav"))
        _ = try UserPacks.importPack(from: [folder], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first)

        // Exported beside the recordings, under the set's name: theirs.
        try UserPacks.export(added, as: folder, moveToTrash: moveToTestTrash)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["a.mp3", "pack.json"])
        let trashed = testTrash.appendingPathComponent("Desk Board")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trashed.path).sorted(),
                       ["a.mp3", "notes.txt", "whole take.wav"], "what the set didn't take is still there")

        // On a disk without a Trash the folder is replaced, as the panel said.
        struct NoTrash: Error {}
        try Data().write(to: folder.appendingPathComponent("stale.txt"))
        try UserPacks.export(added, as: folder) { _ in throw NoTrash() }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["a.mp3", "pack.json"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.path).sorted(),
                       ["Desk Board", "Library", "Trash"], "nothing else left behind")
    }

    /// An export that can't be finished (the stick fills, or is pulled
    /// out; a recording can't be read) leaves nothing where it was going.
    /// It left the part it had copied: a folder under the set's name with
    /// some of its sounds, which looked like the set and, without its
    /// pack.json, was taken for loose recordings on the Mac it was added to.
    func testAnExportThatFailsLeavesNothingBehind() throws {
        let fm = FileManager.default
        let id = try UserPacks.importPack(from: [Self.cream.appendingPathComponent("pack.json")], into: library)
        let set = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        let locked = set.url.appendingPathComponent("release").path
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        try XCTSkipIf((try? fm.contentsOfDirectory(atPath: locked)) != nil, "whoever runs this can read anything")

        let target = work.appendingPathComponent("Shared")
        XCTAssertThrowsError(try UserPacks.export(set, as: target))
        XCTAssertFalse(fm.fileExists(atPath: target.path), "not half a set")

        // What was there already, and isn't a folder to replace, is left alone.
        try fm.createSymbolicLink(atPath: target.path, withDestinationPath: "nowhere")
        XCTAssertThrowsError(try UserPacks.export(set, as: target))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: target.path), "nowhere")
    }

    /// A hand-made or bundled set (a folder with pack.json and subfolders).
    func testImportsABundledStyleSet() throws {
        let id = try UserPacks.importPack(from: [Self.cream.appendingPathComponent("pack.json")], into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(pack.name, "Cream")
        let engine = SoundEngine()
        engine.load(pack: pack)
        XCTAssertFalse(engine.buffers.isEmpty, "files in press/ and release/ came along")
    }

    /// A pack.json whose sounds are missing, outside its folder or not audio
    /// would add a set that plays nothing, so the import says which.
    func testSetWithUnusableSoundsIsRejected() throws {
        let folder = try recordings("Broken", ["a.mp3": "press/GENERIC_R1.mp3"])
        try Data("not audio".utf8).write(to: folder.appendingPathComponent("notes.wav"))
        let outside = try recordings("Elsewhere", ["b.mp3": "press/GENERIC_R1.mp3"])
        func attempt(_ down: [String]) throws -> String {
            let manifest = SoundPackManifest(id: "broken", name: "Broken", attribution: nil, license: nil,
                                             keys: ["default": .init(down: down, up: nil)], gainDb: nil)
            try UserPacks.write(manifest, to: folder)
            return try UserPacks.importPack(from: [folder], into: library)
        }
        for down in [["a.mp3", "gone.mp3"], ["a.mp3", "notes.wav"], ["../\(outside.lastPathComponent)/b.mp3"]] {
            XCTAssertThrowsError(try attempt(down), "\(down)") { error in
                XCTAssertTrue(error.localizedDescription.contains(down.last!), error.localizedDescription)
            }
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
        XCTAssertNoThrow(try attempt(["a.mp3"]))
    }

    /// A pack.json written by hand that can't be read is refused with what's
    /// wrong with it. "Isn't a valid ThockBox switch set" was all it said,
    /// whichever entry was missing or of the wrong kind.
    func testAnInvalidPackJSONSaysWhatIsWrong() throws {
        let folder = try recordings("Hand Made", ["a.mp3": "press/GENERIC_R1.mp3"])
        func refusal(_ json: String) throws -> String {
            try json.write(to: folder.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8)
            var said = ""
            XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library), json) {
                said = $0.localizedDescription
            }
            let start = "This folder's pack.json isn't a valid ThockBox switch set: "
            XCTAssertTrue(said.hasPrefix(start), said)
            return String(said.dropFirst(start.count))
        }
        let keys = #""keys":{"default":{"down":["a.mp3"]}}"#
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X",\#(keys),"gainDb":"loud"}"#), #""gainDb" should be a number."#)
        XCTAssertEqual(try refusal(#"{"id":"x",\#(keys)}"#), #""name" is missing."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":7,\#(keys)}"#), #""name" should be text in quotes."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X","keys":{"default":{"down":"a.mp3"}}}"#),
                       #""keys › default › down" should be a list in [ ]."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X","keys":{"default":{"up":["a.mp3"]}}}"#),
                       #""keys › default › down" is missing."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X","keys":["a.mp3"]}"#), #""keys" should be a group in { }."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X","keys":{"space":{"down":["a.mp3"]}}}"#),
                       #""keys" needs a "default" with at least one "down" sound."#)
        XCTAssertEqual(try refusal(#"{"id":"x","name":"X",\#(keys)"#), "it isn't valid JSON.")
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
    }

    /// Eleven seconds of a quiet tone: far longer than any key.
    private func longRecording(at url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1)!
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_000))
        buffer.frameLength = 88_000
        for i in 0..<88_000 { buffer.floatChannelData![0][i] = i % 16 < 8 ? 0.1 : -0.1 }
        try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
    }

    /// A folder often holds more than key sounds: the hidden "._" copies a
    /// USB stick keeps beside each file, an empty or damaged recording, the
    /// whole take the keys were cut from. Only what can play as a key is
    /// taken; the others used to become keys that stayed silent.
    func testOnlyWhatCanPlayAsAKeyIsTaken() throws {
        let folder = try recordings("Stick", ["key.mp3": "press/GENERIC_R1.mp3", "space.mp3": "press/SPACE.mp3"])
        try Data("Mac OS X        ".utf8).write(to: folder.appendingPathComponent("._key.mp3"))
        try Data().write(to: folder.appendingPathComponent("empty.wav"))
        try Data("not audio".utf8).write(to: folder.appendingPathComponent("damaged.wav"))
        try longRecording(at: folder.appendingPathComponent("whole take.wav"))
        let id = try UserPacks.importPack(from: [folder], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(added.manifest.keys["default"]?.down, ["key.mp3"])
        XCTAssertEqual(added.manifest.keys["space"]?.down, ["space.mp3"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: added.url.path).sorted(),
                       ["key.mp3", "pack.json", "space.mp3"], "and nothing else is copied")
    }

    /// With nothing usable, the import says why rather than adding a set
    /// that plays nothing.
    func testNothingPlayableIsRejectedWithTheReason() throws {
        let take = work.appendingPathComponent("typing.wav")
        try longRecording(at: take)
        XCTAssertThrowsError(try UserPacks.importPack(from: [take], into: library)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "typing.wav is longer than 10 seconds. Add recordings of single key presses.")
        }
        let damaged = work.appendingPathComponent("damaged.wav")
        try Data("not audio".utf8).write(to: damaged)
        XCTAssertThrowsError(try UserPacks.importPack(from: [damaged], into: library)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("These files couldn't be read as audio."))
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
    }

    /// Files with the same name from different folders all come along.
    func testSameFileNamesFromSeveralFoldersAreKept() throws {
        let one = try recordings("One", ["a.mp3": "press/GENERIC_R1.mp3", "2-a.mp3": "press/GENERIC_R1.mp3"])
        let two = try recordings("Two", ["a.mp3": "press/GENERIC_R1.mp3"])
        let three = try recordings("Three", ["a.mp3": "press/GENERIC_R1.mp3"])
        let files = [one, two, three].flatMap { folder in
            ["a.mp3", "2-a.mp3"].map { folder.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        let id = try UserPacks.importPack(from: files, into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(pack.samples(for: .default, up: false).count, 4)
    }

    /// Two folders can hold a file whose name differs only in capitals. To
    /// a Mac's disk that's one name, and the second copy used to fail the
    /// whole import.
    func testFileNamesDifferingOnlyInCapitalsAreKept() throws {
        let one = try recordings("One", ["Key.mp3": "press/GENERIC_R1.mp3"])
        let two = try recordings("Two", ["key.mp3": "press/GENERIC_R2.mp3"])
        let id = try UserPacks.importPack(from: [one, two], into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(pack.samples(for: .default, up: false).count, 2)
        XCTAssertEqual(UserPacks.unusableFiles(in: pack.manifest, at: pack.url), [], "both are there to play")
    }

    /// A recording that's a link is copied as the file it stands for. Copied
    /// as a link, one pointing beside itself pointed at nothing from the
    /// set's folder, and its key stayed silent.
    func testLinkedRecordingsAreCopiedAsFiles() throws {
        let folder = try recordings("Linked", ["key.mp3": "press/GENERIC_R1.mp3"])
        _ = try recordings("Elsewhere", ["space.mp3": "press/SPACE.mp3"])
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("space.mp3").path,
                                                   withDestinationPath: "../Elsewhere/space.mp3")
        let id = try UserPacks.importPack(from: [folder], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(added.manifest.keys["space"]?.down, ["space.mp3"])
        XCTAssertEqual(UserPacks.unusableFiles(in: added.manifest, at: added.url), [], "every sound is there to play")
    }

    /// A pack.json can sit among anything. Dropped from Downloads it used to
    /// take all of Downloads into the set, and exporting the set then passed
    /// that on. Only the sounds it lists are copied, each in its place, and
    /// the licence beside them.
    func testOnlyTheSoundsASetListsAreCopied() throws {
        let fm = FileManager.default
        let folder = try recordings("Downloads", ["a.mp3": "press/GENERIC_R1.mp3", "LICENSE": "LICENSE",
                                                  "Tax Return.pdf": "LICENSE"])
        for sub in ["release", "Movies"] {
            try fm.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try fm.copyItem(at: Self.cream.appendingPathComponent("release/GENERIC.mp3"),
                        to: folder.appendingPathComponent("release/up.mp3"))
        try fm.copyItem(at: Self.cream.appendingPathComponent("press/SPACE.mp3"),
                        to: folder.appendingPathComponent("Movies/film.mp3"))
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3", "./a.mp3"], up: ["release/up.mp3"])]
        try UserPacks.write(SoundPackManifest(id: "mine", name: "Mine", keys: keys), to: folder)

        let id = try UserPacks.importPack(from: [folder.appendingPathComponent("pack.json")], into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: added.url.path).sorted(),
                       ["LICENSE", "a.mp3", "pack.json", "release", "release/up.mp3"])
        XCTAssertEqual(UserPacks.unusableFiles(in: added.manifest, at: added.url), [], "every sound is there to play")

        // A name that climbs out of the folder and back in is still a file
        // inside it, but copied under that name it would land beside the
        // new set, not in it.
        let climbing = ["default": SoundPackManifest.KeySounds(down: ["../Downloads/a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "mine", name: "Mine", keys: climbing), to: folder)
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: library.path), [id], "nothing outside the set's folder")
    }

    /// A set's pack.json can list anything that opens as audio. A whole take,
    /// or a file whose header claims years of sound, is refused like a loose
    /// recording that long: a set is loaded whole when it's chosen and at
    /// every launch, and the second kind crashed there.
    func testASetListingARecordingTooLongIsRejected() throws {
        let folder = try recordings("Long", ["a.mp3": "press/GENERIC_R1.mp3"])
        try longRecording(at: folder.appendingPathComponent("take.wav"))
        try TestAudio.fileClaimingYears(at: folder.appendingPathComponent("years.caf"))
        for long in ["take.wav", "years.caf"] {
            let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: [long])]
            try UserPacks.write(SoundPackManifest(id: "long", name: "Long", keys: keys), to: folder)
            XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library), long) { error in
                XCTAssertEqual(error.localizedDescription,
                               "\(long) is longer than 10 seconds. Add recordings of single key presses.")
            }
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
    }

    /// A set takes up to 500 recordings, over twice a full keyboard with a
    /// press and a release for every key. A folder of thousands used to be
    /// added whole: every file opened then, and decoded at each launch.
    /// It's refused before any is opened, with how many there are.
    func testMoreRecordingsThanASetTakesAreRefused() throws {
        let folder = work.appendingPathComponent("Everything")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Not audio, and never opened to find out.
        for i in 0...UserPacks.mostSounds { try Data().write(to: folder.appendingPathComponent("\(i).wav")) }
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "There are \(501.formatted()) audio files here. A switch set takes up to 500.")
        }
        // One fewer is within the limit, and judged as any folder is.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("0.wav"))
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("These files couldn't be read as audio."),
                          error.localizedDescription)
        }

        // The same for a set that lists them in its pack.json.
        let listed = try recordings("Listed", ["a.mp3": "press/GENERIC_R1.mp3"])
        func attempt(_ count: Int) throws -> String {
            let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: (1..<count).map { "\($0).wav" })]
            try UserPacks.write(SoundPackManifest(id: "listed", name: "Listed", keys: keys), to: listed)
            return try UserPacks.importPack(from: [listed], into: library)
        }
        XCTAssertThrowsError(try attempt(501)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "This set lists \(501.formatted()) sounds. A switch set takes up to 500.")
        }
        XCTAssertThrowsError(try attempt(500)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("This set lists sounds that are missing"),
                          error.localizedDescription)
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
    }

    /// The name is the set's row in every list of sets. One left empty used
    /// to be a blank row; the folder's name stands in.
    func testASetWithoutANameIsNamedAfterItsFolder() throws {
        let folder = try recordings("Nameless Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: "  ", keys: keys), to: folder)
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library), "user-nameless-board")
        XCTAssertEqual(SoundPack.discover(in: library).first?.name, "Nameless Board")
    }

    /// The licence a set's sounds came with is taken along, and it's a
    /// page or two of text. Anything named LICENSE was taken, whatever
    /// its size: a disk image called LICENSE.dmg was copied among your
    /// sets, and went out again with every export of the set.
    func testOnlyALicenceOfALicencesSizeComesAlong() throws {
        let folder = try recordings("Licensed", ["a.mp3": "press/GENERIC_R1.mp3", "LICENSE": "LICENSE"])
        try Data(count: UserPacks.largestLicense + 1).write(to: folder.appendingPathComponent("LICENSE.dmg"))
        try Data(count: UserPacks.largestLicense).write(to: folder.appendingPathComponent("LICENSE.txt"))
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: "Licensed", keys: keys), to: folder)
        let id = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.appendingPathComponent(id).path).sorted(),
                       ["LICENSE", "LICENSE.txt", "a.mp3", "pack.json"], "the set is added, without what's too large to be a licence")
    }

    /// A licence is its text. A file can have more attached to it than it
    /// holds (a resource fork, as files from an old Mac or its zips have):
    /// that came along too, megabytes of it behind a licence of a few
    /// bytes, and went on with the set each time it was exported.
    func testALicenceComesAlongWithoutItsResourceFork() throws {
        let folder = try recordings("Forked", ["a.mp3": "press/GENERIC_R1.mp3"])
        let forked = folder.appendingPathComponent("LICENSE.md")
        try Data("MIT".utf8).write(to: forked)
        do {
            try Data(count: 2 * UserPacks.largestLicense).write(to: URL(fileURLWithPath: forked.path + "/..namedfork/rsrc"))
        } catch {
            throw XCTSkip("no resource forks on this disk")
        }
        XCTAssertEqual(try forked.resourceValues(forKeys: [.fileSizeKey]).fileSize, 3, "a licence's size, to look at")
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: "Forked", keys: keys), to: folder)
        let id = try UserPacks.importPack(from: [folder], into: library)
        let copy = library.appendingPathComponent(id).appendingPathComponent("LICENSE.md")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "MIT")
        XCTAssertEqual(try copy.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize.map { $0 < 100_000 }, true,
                       "what was attached to it came too")
        XCTAssertEqual((try? Data(contentsOf: URL(fileURLWithPath: copy.path + "/..namedfork/rsrc")))?.count ?? 0, 0)
    }

    /// A set's licence is a courtesy to whoever made its sounds, not what
    /// it plays. One that couldn't be read (kept from you by its
    /// permissions), or a folder that lets its files be opened but not
    /// listed, used to fail the whole set: it's added without the licence.
    func testASetIsAddedWithoutALicenceThatCannotBeRead() throws {
        let fm = FileManager.default
        let folder = try recordings("Locked", ["a.mp3": "press/GENERIC_R1.mp3", "LICENSE": "LICENSE", "LICENSE.md": "LICENSE"])
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: "Locked", keys: keys), to: folder)
        let locked = folder.appendingPathComponent("LICENSE")
        addTeardownBlock {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        }
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        try XCTSkipIf((try? Data(contentsOf: locked)) != nil, "whoever runs this can read anything")
        let id = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: library.appendingPathComponent(id).path).sorted(),
                       ["LICENSE.md", "a.mp3", "pack.json"], "with the licence that can be read")

        try fm.setAttributes([.posixPermissions: 0o311], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try fm.contentsOfDirectory(atPath: folder.path), "not to be listed")
        let unlisted = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: library.appendingPathComponent(unlisted).path).sorted(),
                       ["a.mp3", "pack.json"], "what it plays, which is asked for by name")
    }

    /// A recording is its sound. A file can have more attached to it than
    /// it holds (a resource fork, as files from an old Mac or its zips
    /// have; notes kept on the file): all of that came along with each
    /// recording, megabytes behind a few kilobytes of sound, and went on
    /// with the set each time it was exported.
    func testARecordingComesAlongWithoutWhatIsAttachedToIt() throws {
        let folder = try recordings("Forked", ["a.mp3": "press/GENERIC_R1.mp3"])
        let forked = folder.appendingPathComponent("a.mp3")
        do {
            try Data(count: 2_000_000).write(to: URL(fileURLWithPath: forked.path + "/..namedfork/rsrc"))
        } catch {
            throw XCTSkip("no resource forks on this disk")
        }
        XCTAssertEqual(setxattr(forked.path, "thockbox.test", "x", 1, 0, 0), 0, "a note kept on the file")
        let loose = try UserPacks.importPack(from: [folder], into: library)
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: "Forked", keys: keys), to: folder)
        let listed = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertNotEqual(loose, listed)
        for id in [loose, listed] {
            let copy = library.appendingPathComponent(id).appendingPathComponent("a.mp3")
            XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: forked), "the sound itself, whole")
            XCTAssertEqual((try? Data(contentsOf: URL(fileURLWithPath: copy.path + "/..namedfork/rsrc")))?.count ?? 0, 0, id)
            XCTAssertEqual(getxattr(copy.path, "thockbox.test", nil, 0, 0, 0), -1, "the note stayed where it was: \(id)")
        }
    }

    /// Ten seconds of sound is so many bytes at most, however it was
    /// recorded. A file can open as half a second and hold anything else
    /// besides (a film, in a part of the file a player skips): it was
    /// copied whole among your sets, and went out again with every export.
    /// Among loose recordings it's left out; a set that lists it is refused.
    func testARecordingLargerThanTenSecondsOfSoundIsNotTaken() throws {
        let fm = FileManager.default
        let folder = try recordings("Heavy", ["a.mp3": "press/GENERIC_R1.mp3"])
        let heavy = folder.appendingPathComponent("heavy.caf")
        try TestAudio.file(at: heavy, claiming: 4_000, filling: UserPacks.largestSound + 1)
        try TestAudio.file(at: folder.appendingPathComponent("full.caf"), claiming: 4_000, filling: UserPacks.largestSound)
        XCTAssertEqual(try XCTUnwrap(UserPacks.duration(of: heavy)), 0.5, accuracy: 0.01, "it opens, as a sound short enough")
        XCTAssertEqual(try heavy.resourceValues(forKeys: [.fileSizeKey]).fileSize, UserPacks.largestSound + 1)

        let id = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: library.appendingPathComponent(id).path).sorted(),
                       ["a.mp3", "full.caf", "pack.json"], "what's as large as sound can be is taken, and nothing larger")
        XCTAssertEqual(try fm.attributesOfItem(atPath: library.appendingPathComponent(id).appendingPathComponent("full.caf").path)[.size] as? Int,
                       UserPacks.largestSound, "whole")
        try fm.removeItem(at: library.appendingPathComponent(id))

        let refusal = "heavy.caf is larger than 64 MB. Add recordings of single key presses."
        XCTAssertThrowsError(try UserPacks.importPack(from: [heavy], into: library), "on its own") { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: ["heavy.caf"])]
        try UserPacks.write(SoundPackManifest(id: "heavy", name: "Heavy", keys: keys), to: folder)
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library), "listed in a set") { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: library.path), [], "nothing half-added")

        // And the copy stops there itself: a file can grow after it's asked.
        let copy = work.appendingPathComponent("copy.caf")
        XCTAssertThrowsError(try UserPacks.copySound(heavy, to: copy)) { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        XCTAssertFalse(fm.fileExists(atPath: copy.path), "not a part of it either")
    }

    /// A set's id is its folder's name, so it's letters, digits and
    /// hyphens whatever the set is called. Some letters join the character
    /// after them into one, and took a slash into the id with them: the
    /// set went into a folder inside a folder, and was never listed.
    func testASetsNameNeverPutsASlashInItsId() throws {
        for (index, name) in ["\u{0D4E}/x", "a\u{0D4E}/\u{0D4E}/b", "\u{0D4E}.\u{0D4E}/\u{0D4E}."].enumerated() {
            let folder = try recordings("Joined \(index)", ["a.mp3": "press/GENERIC_R1.mp3"])
            let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
            try UserPacks.write(SoundPackManifest(id: "x", name: name, keys: keys), to: folder)
            let id = try UserPacks.importPack(from: [folder], into: library)
            XCTAssertNil(id.rangeOfCharacter(from: CharacterSet(charactersIn: "/.")), id)
            XCTAssertTrue(id.unicodeScalars.allSatisfy { $0 == "-" || CharacterSet.alphanumerics.contains($0) }, id)
            XCTAssertEqual(SoundPack.discover(in: library).first { $0.id == id }?.name, name, "listed, under its own name")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path).count, 3, "one folder each")
    }

    /// And is what it always was for a name with a picture in it, or with
    /// letters that are joined by a character of their own.
    func testAnIdIsWhatItWasForOrdinaryNames() throws {
        let names = [
            ("Cream \u{2764}\u{FE0F}", "user-cream"),             // a heart, drawn as a picture
            ("\u{2328}\u{FE0F}", "user-switches"),                // a keyboard and nothing else
            ("Cafe\u{301} Cre\u{300}me", "user-cafe\u{301}-cre\u{300}me"),   // accents apart from their letters
            ("\u{645}\u{6CC}\u{200C}\u{62E}\u{648}\u{627}\u{647}\u{645}",
             "user-\u{645}\u{6CC}\u{200C}\u{62E}\u{648}\u{627}\u{647}\u{645}"),   // Persian, with its joiner
            ("\u{7A0B}\u{5E8F}\u{5458} 2", "user-\u{7A0B}\u{5E8F}\u{5458}-2"),
            ("My Board (v2.1)", "user-my-board-v2-1"),
            ("\u{200D}", "user-switches"),                        // a joiner with nothing to join
        ]
        for (index, (name, expected)) in names.enumerated() {
            let (id, _) = try UserPacks.makeFolder(named: name, in: library.appendingPathComponent("\(index)"))
            XCTAssertEqual(Array(id.unicodeScalars), Array(expected.unicodeScalars), name)
        }
    }

    /// Cut to fit, an id doesn't end where the cut fell if that's a hyphen.
    func testAnIdCutAtAHyphenDoesNotEndWithIt() throws {
        let name = String(repeating: "a", count: UserPacks.longestID - 1) + " b"
        let folder = try recordings("Cut", ["a.mp3": "press/GENERIC_R1.mp3"])
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: name, keys: keys), to: folder)
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library),
                       "user-" + String(repeating: "a", count: UserPacks.longestID - 1))
    }

    /// A set's folder is named after the set, and a folder's name holds
    /// 255 bytes. A name longer than that (a pack.json's can be anything,
    /// and a folder's own gets "user-" put before it) was refused with
    /// the disk's words, "The file name is too long". The folder's name
    /// is now cut to fit, and the set keeps its whole name.
    func testASetWithAVeryLongNameIsAdded() throws {
        let long = String(repeating: "Cherry MX Brown, lubed. ", count: 14)
        XCTAssertGreaterThan(long.utf8.count, 300)
        let folder = try recordings("Long", ["a.mp3": "press/GENERIC_R1.mp3"])
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "x", name: long, keys: keys), to: folder)
        let first = try UserPacks.importPack(from: [folder], into: library)
        let second = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertNotEqual(first, second, "added twice, both kept")
        for id in [first, second] {
            XCTAssertLessThanOrEqual(id.utf8.count, 120, id)
            XCTAssertFalse(id.hasSuffix("-"), id)
        }
        let trimmed = long.trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(SoundPack.discover(in: library).map(\.name), [trimmed, trimmed], "under its whole name")

        // 84 characters of three bytes each: a name a folder can have,
        // until "user-" goes before it.
        let wide = String(repeating: "\u{9375}", count: 84)
        let dropped = try recordings(wide, ["a.mp3": "press/GENERIC_R1.mp3"])
        let third = try UserPacks.importPack(from: [dropped], into: library)
        XCTAssertLessThanOrEqual(third.utf8.count, 120)
        XCTAssertEqual(SoundPack.discover(in: library).first { $0.id == third }?.name, wide)

        // And a Mechvibes pack's name, which goes the same way.
        let mechvibes = try recordings("Mechvibes", ["a.mp3": "press/GENERIC_R1.mp3"])
        try JSONSerialization.data(withJSONObject: ["name": long, "key_define_type": "multi", "defines": ["30": "a.mp3"]])
            .write(to: mechvibes.appendingPathComponent("config.json"))
        let fourth = try UserPacks.importPack(from: [mechvibes], into: library)
        XCTAssertLessThanOrEqual(fourth.utf8.count, 120)
        XCTAssertEqual(SoundPack.discover(in: library).first { $0.id == fourth }?.name, trimmed)
    }

    /// A folder put among the sets by hand keeps the id in its pack.json,
    /// whatever the folder is called. A set added later mustn't get the same
    /// id: it was skipped as a duplicate from then on, added and never listed.
    func testANewSetNeverTakesAnIdAlreadyInUse() throws {
        let placed = library.appendingPathComponent("Desk Board")
        try FileManager.default.createDirectory(at: placed, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R1.mp3"),
                                         to: placed.appendingPathComponent("a.mp3"))
        let keys = ["default": SoundPackManifest.KeySounds(down: ["a.mp3"], up: nil)]
        try UserPacks.write(SoundPackManifest(id: "user-board", name: "Desk Board", keys: keys), to: placed)

        let folder = try recordings("Board", ["b.mp3": "press/GENERIC_R2.mp3"])
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library), "user-board-2")
        XCTAssertEqual(Set(SoundPack.discover(in: library).map(\.name)), ["Desk Board", "Board"])
    }

    /// The app's state with the bundled sets and this test's own folder of
    /// added ones, on a settings store of its own.
    private func stateWithSets() throws -> (state: AppState, defaults: UserDefaults, bundled: URL) {
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        let bundled = Self.cream.deletingLastPathComponent()
        state.reloadPacks(bundled: bundled, added: library)
        return (state, defaults, bundled)
    }

    /// Stands in for the Trash: a folder beside the test's sets.
    private var testTrash: URL { work.appendingPathComponent("Trash") }

    private func moveToTestTrash(_ item: URL) throws {
        try FileManager.default.createDirectory(at: testTrash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: item, to: testTrash.appendingPathComponent(item.lastPathComponent))
    }

    private func moveToTestTrash(_ pack: SoundPack) throws {
        try moveToTestTrash(pack.url)
    }

    /// Adding a set switches to it, and the choice is saved, so it's still
    /// the set after the next launch. One that can't be added changes nothing.
    func testAnAddedSetBecomesTheSelectedOne() throws {
        let (state, defaults, bundled) = try stateWithSets()
        XCTAssertEqual(state.currentPack?.id, "cream")
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        try state.importSwitchSet(from: [folder], bundled: bundled, added: library)
        XCTAssertEqual(state.selectedPackID, "user-desk-board")
        XCTAssertEqual(state.currentPack?.name, "Desk Board", "and it's listed")
        XCTAssertEqual(defaults.string(forKey: "pack"), "user-desk-board", "saved")

        let nothing = try recordings("Empty", ["readme.txt": "LICENSE"])
        XCTAssertThrowsError(try state.importSwitchSet(from: [nothing], bundled: bundled, added: library))
        XCTAssertEqual(state.selectedPackID, "user-desk-board")
    }

    /// Removing the selected set goes back to Cream and drops the apps'
    /// choices of it: kept, they'd go to whatever set is added next under
    /// the same name. Other apps keep theirs. If the Trash refuses (a disk
    /// without one), nothing changes.
    func testRemovingTheSelectedSetGoesBackToCream() throws {
        let (state, defaults, bundled) = try stateWithSets()
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        try state.importSwitchSet(from: [folder], bundled: bundled, added: library)
        let added = try XCTUnwrap(state.currentPack)
        state.appPacks = ["com.apple.Terminal": added.id, "com.apple.TextEdit": "oreo"]

        struct NoTrash: Error {}
        XCTAssertThrowsError(try state.removeSwitchSet(added, bundled: bundled, added: library) { _ in throw NoTrash() })
        XCTAssertEqual(state.currentPack?.id, added.id)
        XCTAssertEqual(state.appPacks.count, 2)

        try state.removeSwitchSet(added, bundled: bundled, added: library, moveToTrash: moveToTestTrash)
        XCTAssertFalse(FileManager.default.fileExists(atPath: added.url.path))
        XCTAssertFalse(state.packs.contains { $0.id == added.id }, "no longer listed")
        XCTAssertEqual(state.selectedPackID, "cream")
        XCTAssertEqual(defaults.string(forKey: "pack"), "cream", "saved")
        XCTAssertEqual(state.appPacks, ["com.apple.TextEdit": "oreo"])
        XCTAssertEqual(defaults.dictionary(forKey: "appPacks") as? [String: String], ["com.apple.TextEdit": "oreo"], "saved")
    }

    /// Removing a set that isn't the selected one leaves the selection
    /// where it is, and a bundled set is never removed.
    func testRemovingAnotherSetKeepsTheSelectedOne() throws {
        let (state, _, bundled) = try stateWithSets()
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        try state.importSwitchSet(from: [folder], bundled: bundled, added: library)
        let added = try XCTUnwrap(state.currentPack)
        state.selectedPackID = "oreo"
        state.appPacks = ["com.apple.Terminal": added.id]

        let cream = try XCTUnwrap(state.packs.first { $0.id == "cream" })
        try state.removeSwitchSet(cream, bundled: bundled, added: library) { _ in XCTFail("a bundled set") }
        XCTAssertTrue(state.packs.contains { $0.id == "cream" })

        try state.removeSwitchSet(added, bundled: bundled, added: library, moveToTrash: moveToTestTrash)
        XCTAssertEqual(state.selectedPackID, "oreo")
        XCTAssertEqual(state.appPacks, [:])
    }

    /// A settings file names the selected set and the apps' sets by id, and
    /// the sets you added don't travel with it. On a Mac that doesn't have
    /// them Cream plays and the choices are kept; adding the set there,
    /// exported from the other Mac, puts them back in use, because a set's
    /// id is made from its name on both.
    func testSetsASettingsFileNamesAreUsedOnceTheyAreAdded() throws {
        // The other Mac: a set of its own, selected, and chosen for one app.
        let (other, otherDefaults, bundled) = try stateWithSets()
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        try other.importSwitchSet(from: [folder], bundled: bundled, added: library)
        other.appPacks = ["com.apple.Terminal": "user-desk-board", "com.apple.TextEdit": "oreo"]
        let exported = work.appendingPathComponent("Shared/Desk Board")
        try FileManager.default.createDirectory(at: exported.deletingLastPathComponent(), withIntermediateDirectories: true)
        try UserPacks.export(try XCTUnwrap(other.currentPack), as: exported)
        let settings = try SettingsTransfer.export(from: otherDefaults)

        // This Mac: the settings arrive before the set does.
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        try SettingsTransfer.importSettings(settings, into: defaults)
        let here = work.appendingPathComponent("Library Here")
        let state = AppState(defaults: defaults)   // the relaunch after an import
        state.postsNotifications = false
        state.reloadPacks(bundled: bundled, added: here)
        XCTAssertEqual(state.currentPack?.id, "cream", "the selected set isn't here")
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.playingPack?.id, "cream", "nor is Terminal's")
        state.setFrontApp(id: "com.apple.TextEdit", name: "TextEdit")
        XCTAssertEqual(state.playingPack?.id, "oreo", "a bundled set is on every Mac")
        XCTAssertEqual(state.selectedPackID, "user-desk-board", "the choice is kept")

        try state.importSwitchSet(from: [exported], bundled: bundled, added: here)
        XCTAssertEqual(state.currentPack?.id, "user-desk-board")
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.playingPack?.name, "Desk Board", "and Terminal plays it again")
    }

    /// Two folders can hold recordings under one name, and the second is
    /// kept as "2-" and the name. A name as long as a name can be (255
    /// bytes) was then too long: the copy failed, in the disk's words, and
    /// the set wasn't added. The name is cut to fit, before its extension,
    /// and the recording still plays for the key its whole name says.
    func testTwoRecordingsWithTheSameVeryLongNameAreBothAdded() throws {
        // As long as this disk takes: it's given a name with its accents
        // written apart, and takes 255 UTF-16 units of that.
        let release = String(repeating: "a", count: 243) + "-release.mp3"
        let space = String(repeating: "é", count: 122) + " space.mp3"
        XCTAssertEqual(release.utf16.count, 255)
        XCTAssertEqual(space.decomposedStringWithCanonicalMapping.utf16.count, 254)
        var folders: [URL] = []
        for (index, folder) in ["One", "Two", "Three"].enumerated() {
            folders.append(try recordings(folder, [release: "release/GENERIC.mp3", space: "press/SPACE.mp3",
                                                   "key.mp3": "press/GENERIC_R\(index + 1).mp3"]))
        }
        let id = try UserPacks.importPack(from: folders, into: library)
        let set = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(set.samples(for: .default, up: false).count, 3)
        XCTAssertEqual(set.samples(for: .default, up: true).count, 3, "release sounds, though the word was cut from two names")
        XCTAssertEqual(set.samples(for: .space, up: false).count, 3)
        let files = try FileManager.default.contentsOfDirectory(atPath: set.url.path).filter { $0 != "pack.json" }
        XCTAssertEqual(files.count, 9)
        for file in files {
            XCTAssertEqual((file as NSString).pathExtension, "mp3", file)
            XCTAssertNotNil(UserPacks.duration(of: set.url.appendingPathComponent(file)), "plays: \(file.prefix(20))…")
        }
        XCTAssertTrue(files.contains(release) && files.contains(space), "the first of each keeps its name")
        XCTAssertEqual(files.filter { $0.hasPrefix("2-") }.count, 3)
        XCTAssertEqual(files.filter { $0.hasPrefix("3-") }.count, 3)
        // Cut between characters, not inside one, and no more than to fit.
        XCTAssertTrue(files.contains("2-" + String(repeating: "a", count: 243) + "-relea.mp3"))
        XCTAssertTrue(files.contains("2-" + String(repeating: "é", count: 122) + " spac.mp3"), "an é and not an e")
        XCTAssertEqual(UserPacks.fitting(String(repeating: "é", count: 126) + ".mp3", after: ""), String(repeating: "é", count: 125) + ".mp3")
        XCTAssertEqual(UserPacks.fitting(String(repeating: "e\u{301}", count: 126) + ".mp3", after: "12-"),
                       "12-" + String(repeating: "é", count: 124) + ".mp3")
        // By what the disk counts, in every script: a name of a hundred
        // 鍵 fits with room to spare and lost seventeen of them, counted in
        // bytes. A Hangul syllable is given to the disk as its two or
        // three letters, and counts as that many.
        let keys = String(repeating: "鍵", count: 100) + " release.mp3"
        XCTAssertEqual(UserPacks.fitting(keys, after: "2-"), "2-" + keys)
        XCTAssertEqual(UserPacks.fitting(String(repeating: "한", count: 100) + ".mp3", after: "2-"),
                       "2-" + String(repeating: "한", count: 83) + ".mp3")
        // As the disk has it: the longest that fits is a file, and one more isn't.
        let fits = set.url.appendingPathComponent(UserPacks.fitting(String(repeating: "한", count: 100) + ".mp3", after: "2-"))
        XCTAssertNoThrow(try Data().write(to: fits))
        XCTAssertThrowsError(try Data().write(to: set.url.appendingPathComponent("2-" + String(repeating: "한", count: 84) + ".mp3")))
        try FileManager.default.removeItem(at: fits)
        XCTAssertEqual(UserPacks.fitting("key.mp3", after: "2-"), "2-key.mp3")
        XCTAssertEqual(UserPacks.fitting(String(repeating: "a", count: 300), after: "2-"), "2-" + String(repeating: "a", count: 253),
                       "a name with no extension")
        XCTAssertEqual(UserPacks.fitting("." + String(repeating: "a", count: 300), after: "2-").utf8.count, 255)
        let engine = SoundEngine()
        engine.load(pack: set)
        XCTAssertEqual(engine.buffers.count, 9, "and every one of them loads")
    }

    /// What goes wrong on the way into ThockBox's own folder is said in
    /// ThockBox's words. The system's name folders nobody chose ("The file
    /// “Sounds” couldn’t be saved in the folder “ThockBox”…"), or are a
    /// number in brackets.
    func testAFailureInThockBoxsOwnFolderIsSaidPlainly() throws {
        // Something else where the sets are kept.
        try Data().write(to: library)
        let folder = try recordings("Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        for source in [folder, Self.cream] {
            XCTAssertThrowsError(try UserPacks.importPack(from: [source], into: library)) { error in
                XCTAssertTrue(error is UserPacks.ImportError, "\(error)")
                XCTAssertEqual(error.localizedDescription, UserPacks.ImportError.notSaved(in: library).errorDescription)
            }
        }
        let said = try XCTUnwrap(UserPacks.ImportError.notSaved(in: library).errorDescription)
        XCTAssertTrue(said.contains((library.path as NSString).abbreviatingWithTildeInPath), said)
        XCTAssertFalse(said.contains("“"), "no folder named the system's way")
        try FileManager.default.removeItem(at: library)

        // A folder there that can't be written to.
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library.path) }
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, UserPacks.ImportError.notSaved(in: library).errorDescription)
        }
    }

    /// Which of the system's errors are put in other words, and which are
    /// left: one that says what's wrong with a file of the person's own
    /// is theirs to read.
    func testOnlyWhatMeansNothingToTheReaderIsReworded() throws {
        func said(_ error: Error) -> String { UserPacks.explained(error, saving: library).localizedDescription }
        let inside = library.appendingPathComponent("user-board/a.mp3")
        let notSaved = try XCTUnwrap(UserPacks.ImportError.notSaved(in: library).errorDescription)
        // About a place among the sets, by path or by URL, or the folder itself or one it's in.
        XCTAssertEqual(said(CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: inside.path])), notSaved)
        XCTAssertEqual(said(CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: inside])), notSaved)
        XCTAssertEqual(said(CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: library.path])), notSaved)
        XCTAssertEqual(said(CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: library.deletingLastPathComponent().path])),
                       notSaved)
        // What's wrong with a name there is the system's to say: the
        // folder can be written to, and checking it helps nobody.
        for code in [CocoaError.fileWriteInvalidFileName, .fileWriteFileExists] {
            let name = CocoaError(code, userInfo: [NSFilePathErrorKey: inside.path])
            XCTAssertEqual(said(name), name.localizedDescription)
            XCTAssertEqual(said(CocoaError(code, userInfo: [NSFilePathErrorKey: inside.deletingLastPathComponent().path])),
                           CocoaError(code, userInfo: [NSFilePathErrorKey: inside.deletingLastPathComponent().path]).localizedDescription)
        }
        XCTAssertEqual(said(CocoaError(.fileWriteInvalidFileName, userInfo: [NSFilePathErrorKey: library.path])), notSaved,
                       "the folder itself is another matter")
        XCTAssertEqual(said(NSError(domain: "another", code: NSFileWriteFileExistsError, userInfo: [NSFilePathErrorKey: inside.path])),
                       notSaved, "and so is another's error with the same number")
        // No room is no room, wherever it ran out.
        let noRoom = try XCTUnwrap(UserPacks.ImportError.noRoom.errorDescription)
        XCTAssertEqual(said(CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: inside.path])), noRoom)
        XCTAssertEqual(said(POSIXError(.ENOSPC)), noRoom)
        XCTAssertEqual(said(NSError(domain: "com.apple.coreaudio.avfaudio", code: -1,
                                    userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])), noRoom)
        // A number in brackets is nothing to read: said with the number, for whoever is asked about it.
        let opaque = NSError(domain: "com.apple.coreaudio.avfaudio", code: -54)
        XCTAssertTrue(opaque.localizedDescription.contains("avfaudio error -54"), opaque.localizedDescription)
        XCTAssertEqual(said(opaque), "One of this set's sounds couldn't be read or saved. (com.apple.coreaudio.avfaudio error -54)")
        XCTAssertEqual(said(NSError(domain: NSOSStatusErrorDomain, code: -39)),
                       "One of this set's sounds couldn't be read or saved. (NSOSStatusErrorDomain error -39)")
        // What's readable and about the person's own file stays as the system says it.
        let theirs = work.appendingPathComponent("Board/a.mp3")
        let unreadable = CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: theirs.path])
        XCTAssertEqual(said(unreadable), unreadable.localizedDescription)
        XCTAssertFalse(unreadable.localizedDescription.contains("error 257"), "readable: \(unreadable.localizedDescription)")
        // And ThockBox's own words are left as they are.
        XCTAssertEqual(said(UserPacks.ImportError.tooLong("a.mp3")), UserPacks.ImportError.tooLong("a.mp3").errorDescription)
        // A folder beside the sets that only starts like theirs isn't among them.
        let beside = CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: library.path + " Copy/a.mp3"])
        XCTAssertEqual(said(beside), beside.localizedDescription)
    }

    /// The same when the set's id ends in a number, as the second of two
    /// sets with one name does. The id was made from the name alone on the
    /// Mac the set was added to: it arrived as "user-desk-board", and what
    /// was chosen for "user-desk-board-2" stayed without its set.
    func testASetKeepsTheIdItsChoicesWereMadeFor() throws {
        let (other, otherDefaults, bundled) = try stateWithSets()
        let folder = try recordings("Desk Board", ["a.mp3": "press/GENERIC_R1.mp3"])
        try other.importSwitchSet(from: [folder], bundled: bundled, added: library)
        try other.importSwitchSet(from: [folder], bundled: bundled, added: library)
        XCTAssertEqual(other.currentPack?.id, "user-desk-board-2")
        other.appPacks = ["com.apple.Terminal": "user-desk-board-2"]
        let exported = work.appendingPathComponent("Shared/Desk Board")
        try FileManager.default.createDirectory(at: exported.deletingLastPathComponent(), withIntermediateDirectories: true)
        try UserPacks.export(try XCTUnwrap(other.currentPack), as: exported)
        let settings = try SettingsTransfer.export(from: otherDefaults)

        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        try SettingsTransfer.importSettings(settings, into: defaults)
        let here = work.appendingPathComponent("Library Here")
        let state = AppState(defaults: defaults)
        state.postsNotifications = false
        state.reloadPacks(bundled: bundled, added: here)
        try state.importSwitchSet(from: [exported], bundled: bundled, added: here)
        XCTAssertEqual(state.currentPack?.id, "user-desk-board-2")
        state.selectedPackID = "oreo"
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        XCTAssertEqual(state.playingPack?.name, "Desk Board", "Terminal plays it again")

        // Added again it's a set of its own, as it always was: named after
        // the set, with the next number that's free.
        XCTAssertEqual(try UserPacks.importPack(from: [exported], into: here), "user-desk-board")
        XCTAssertEqual(try UserPacks.importPack(from: [exported], into: here), "user-desk-board-3")
        XCTAssertEqual(SoundPack.discover(in: here).map(\.id).sorted(), ["user-desk-board", "user-desk-board-2", "user-desk-board-3"])
    }

    /// An id is kept only if it's one a set gets here, and nothing has it.
    /// A pack.json can say anything: its id names the set's folder.
    func testAnIdIsKeptOnlyIfItCouldBeGivenHere() throws {
        var made = 0
        func add(id: String, name: String = "Other") throws -> String {
            made += 1
            let folder = work.appendingPathComponent("Made \(made)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R1.mp3"),
                                             to: folder.appendingPathComponent("a.mp3"))
            let pack: [String: Any] = ["id": id, "name": name, "keys": ["default": ["down": ["a.mp3"]]]]
            try JSONSerialization.data(withJSONObject: pack).write(to: folder.appendingPathComponent("pack.json"))
            return try UserPacks.importPack(from: [folder], into: library)
        }
        XCTAssertEqual(try add(id: "user-shelf-7"), "user-shelf-7")
        XCTAssertEqual(try add(id: "user-shelf-7"), "user-other", "taken")
        XCTAssertEqual(try add(id: "user-полка"), "user-полка", "in any script, as the ids made here are")
        XCTAssertEqual(try add(id: "user-" + String(repeating: "a", count: 100) + "-12"), "user-" + String(repeating: "a", count: 100) + "-12",
                       "as long as one made here can be")

        let hostile = ["../x", "user-../x", "user-a/b", "user-a/../../b", "cream", "oreo", "", "user-", "user--a", "user-a--b", "user-a-",
                       "user-A", "USER-a", "user-a b", "user-a.b", ".user-a", "user-a\u{0}b", "user-a\nb", "user-a:b", "/tmp/user-a",
                       "user-" + String(repeating: "a", count: 300), "user-" + String(repeating: "a", count: 120), "User-a", " user-a"]
        for id in hostile {
            let given = try add(id: id)
            XCTAssertNotEqual(given, id)
            XCTAssertTrue(given == "user-other" || given.hasPrefix("user-other-"), "\(id.debugDescription) became \(given)")
        }
        // Each is a folder among the sets, under its id, and nowhere else.
        let sets = SoundPack.discover(in: library)
        XCTAssertEqual(sets.count, 3 + 1 + hostile.count)
        for set in sets {
            XCTAssertEqual(set.url.deletingLastPathComponent().standardizedFileURL.path, library.standardizedFileURL.path)
            XCTAssertEqual(set.url.lastPathComponent, set.id)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.path).filter { !$0.hasPrefix("Made ") }, ["Library"])

        // Nothing has it: not a folder that holds something else, and not
        // a set in a folder of another name (put there by hand).
        try FileManager.default.createDirectory(at: library.appendingPathComponent("user-attic"), withIntermediateDirectories: true)
        XCTAssertNotEqual(try add(id: "user-attic"), "user-attic")
        let byHand = library.appendingPathComponent("By Hand")
        try FileManager.default.copyItem(at: library.appendingPathComponent("user-shelf-7"), to: byHand)
        var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: byHand.appendingPathComponent("pack.json"))) as? [String: Any]
        manifest?["id"] = "user-cellar"
        try JSONSerialization.data(withJSONObject: try XCTUnwrap(manifest)).write(to: byHand.appendingPathComponent("pack.json"))
        XCTAssertNotEqual(try add(id: "user-cellar"), "user-cellar")
        // Nor a link to a folder that isn't there (a set kept on a drive
        // that's unplugged). It was taken for free, and the set was
        // refused: there was something where its folder had to go.
        for held in ["user-loft", "user-other-\(hostile.count + 4)"] {
            try FileManager.default.createSymbolicLink(atPath: library.appendingPathComponent(held).path,
                                                       withDestinationPath: "/Volumes/No Such Drive/Loft")
        }
        XCTAssertEqual(try add(id: "user-loft"), "user-other-\(hostile.count + 5)", "not its id, and not the next name: both are links")
        // One set for each folder that holds one: none shares an id with another.
        let folders = try FileManager.default.contentsOfDirectory(atPath: library.path).filter {
            FileManager.default.fileExists(atPath: library.appendingPathComponent($0).appendingPathComponent("pack.json").path)
        }
        XCTAssertEqual(SoundPack.discover(in: library).count, folders.count, "one set for each id")
    }

    /// A copy of a bundled set's folder put among your sets by hand isn't
    /// listed: there's one Cream, the bundled one, and no row under Your
    /// Sets whose Remove would take the apps' choices of Cream with it.
    func testACopyOfCreamAmongYourSetsIsNotListed() throws {
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.cream, to: library.appendingPathComponent("cream"))
        let (state, _, bundled) = try stateWithSets()
        let creams = state.packs.filter { $0.id == "cream" }
        XCTAssertEqual(creams.map(\.url.standardizedFileURL), [bundled.appendingPathComponent("cream").standardizedFileURL])
        XCTAssertEqual(state.packs.filter { UserPacks.isUserPack($0, in: library) }.map(\.id), [])
        XCTAssertEqual(Set(state.packs.map(\.id)).count, state.packs.count, "one row for each id")
    }

    /// A set of yours deleted in Finder disappears the next time the menu or
    /// Settings opens, sound falls back to Cream, and the set comes back
    /// selected if it's restored.
    func testSetDeletedOutsideTheAppIsDropped() throws {
        let bundled = Self.cream.deletingLastPathComponent()
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)

        let folder = try recordings("Gone Soon", ["a.mp3": "press/GENERIC_R1.mp3"])
        let id = try UserPacks.importPack(from: [folder], into: library)
        state.refreshPacks(bundled: bundled, added: library)
        state.selectedPackID = id
        XCTAssertEqual(state.currentPack?.id, id)

        let moved = work.appendingPathComponent("Trash")
        try FileManager.default.moveItem(at: library.appendingPathComponent(id), to: moved)
        state.refreshPacks(bundled: bundled, added: library)
        XCTAssertFalse(state.packs.contains { $0.id == id })
        XCTAssertEqual(state.currentPack?.id, "cream", "falls back to the default set")
        XCTAssertEqual(state.selectedPackID, id, "the choice is kept")

        try FileManager.default.moveItem(at: moved, to: library.appendingPathComponent(id))
        state.refreshPacks(bundled: bundled, added: library)
        XCTAssertEqual(state.currentPack?.id, id, "restored, and selected again")
    }

    /// Opening the menu re-checks the sets. With nothing changed it must not
    /// publish: a change while the menu opens rebuilds it and closes it.
    @MainActor
    func testRefreshWithNothingChangedPublishesNothing() throws {
        let bundled = Self.cream.deletingLastPathComponent()
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.refreshPacks(bundled: bundled, added: library)

        var changes = 0
        let watch = state.objectWillChange.sink { changes += 1 }
        state.refreshPacks(bundled: bundled, added: library)
        state.refreshPacks(bundled: bundled, added: library)
        XCTAssertEqual(changes, 0)

        _ = try UserPacks.importPack(from: [try recordings("New One", ["a.mp3": "press/GENERIC_R1.mp3"])], into: library)
        state.refreshPacks(bundled: bundled, added: library)
        XCTAssertGreaterThan(changes, 0, "a real change still shows up")
        watch.cancel()
    }
}

/// Sound files for tests that no recorder would make.
enum TestAudio {
    /// A 4 KB CAF whose header says it holds 2^40 bytes of 8-bit sound at
    /// 8 kHz, about 4 years: longer than any key, and more frames than a
    /// buffer's 32-bit count can hold.
    static func fileClaimingYears(at url: URL) throws {
        try file(at: url, claiming: Int64(1) << 40)
    }

    /// The same half second of sound, in a file that says it holds
    /// `frames` of it. With
    /// `filling`, the file is that many bytes: the rest is a part a player
    /// skips, and holds nothing (nor takes room on the disk).
    static func file(at url: URL, claiming frames: Int64, filling size: Int? = nil) throws {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        var caf = Data("caff".utf8) + bytes(UInt16(1)) + bytes(UInt16(0))
        caf += Data("desc".utf8) + bytes(Int64(32)) + bytes(Double(8_000).bitPattern) + Data("lpcm".utf8)
        // Format flags, bytes and frames per packet, channels, bits per channel.
        caf += bytes(UInt32(0)) + bytes(UInt32(1)) + bytes(UInt32(1)) + bytes(UInt32(1)) + bytes(UInt32(8))
        caf += Data("data".utf8) + bytes(frames) + bytes(UInt32(0)) + Data(repeating: 10, count: 4_000)
        if let size { caf += Data("free".utf8) + bytes(Int64(size - caf.count - 12)) }
        try caf.write(to: url)
        guard let size else { return }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
    }
}
