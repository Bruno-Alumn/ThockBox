import AVFoundation
import XCTest
@testable import Thockbox

final class MechvibesPackTests: XCTestCase {
    private var work: URL!
    private var library: URL { work.appendingPathComponent("Library") }
    private static let cream = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds/cream")

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("MechvibesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// Joins real recordings into one sprite WAV, the way Mechvibes packs
    /// ship, and returns each recording's [start, end] in milliseconds.
    private func sprite(at url: URL, _ sources: [String]) throws -> [[Double]] {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let out = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        var spans: [[Double]] = []
        var position = 0.0
        let gap = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
        gap.frameLength = 4_800
        for source in sources {
            let file = try AVAudioFile(forReading: Self.cream.appendingPathComponent(source))
            let decoded = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: decoded)
            let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: decoded.frameLength * 2)!
            let converter = AVAudioConverter(from: decoded.format, to: format)!
            var fed = false
            converter.convert(to: mono, error: nil) { _, status in
                defer { fed = true }
                status.pointee = fed ? .endOfStream : .haveData
                return fed ? nil : decoded
            }
            try out.write(from: mono)
            let length = Double(mono.frameLength) / 48
            spans.append([position, position + length])
            position += length
            try out.write(from: gap)
            position += 100
        }
        return spans
    }

    private func pack(_ name: String, config: [String: Any]) throws -> URL {
        let folder = work.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: config).write(to: folder.appendingPathComponent("config.json"))
        return folder
    }

    /// The current format, with press and release timings in one sprite.
    func testVersion2SpriteWithPressAndRelease() throws {
        let folder = work.appendingPathComponent("v2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let s = try sprite(at: folder.appendingPathComponent("sound.wav"), [
            "press/GENERIC_R2.mp3", "release/GENERIC.mp3", "press/GENERIC_R1.mp3",
            "press/SPACE.mp3", "release/SPACE.mp3", "press/ENTER.mp3",
        ])
        _ = try pack("v2", config: [
            "config_version": "2", "name": "Test Board", "definition_method": "single", "audio_file": "sound.wav",
            "definitions": [
                "KeyA": ["timing": [s[0], s[1]]],
                "KeyS": ["timing": [s[0], s[1]]],   // same sound as A: written once
                "KeyQ": ["timing": [s[2], s[1]]],
                "Space": ["timing": [s[3], s[4]]],
                "Enter": ["timing": [s[5]]],
            ],
        ])
        let id = try UserPacks.importPack(from: [folder], into: library)
        XCTAssertEqual(id, "user-test-board")
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first)
        XCTAssertEqual(pack.name, "Test Board")
        XCTAssertEqual(pack.samples(for: .row2, up: false).count, 1, "A and S share one slice")
        XCTAssertEqual(pack.samples(for: .row1, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .row2, up: true).count, 1, "release sounds come through")
        XCTAssertEqual(pack.samples(for: .space, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .space, up: true).count, 1)
        XCTAssertEqual(pack.samples(for: .enter, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .row3, up: false).count, 2, "rows without sounds use every ordinary key")
        XCTAssertEqual(pack.samples(for: .space, up: false), pack.manifest.keys["space"]?.down,
                       "the space bar isn't mixed into ordinary keys")

        let engine = SoundEngine()
        engine.load(pack: pack)
        XCTAssertEqual(engine.buffers.count, 6, "4 press + 2 release slices, all decodable")
    }

    /// The older format: scancodes with [start, length] in a sprite.
    func testVersion1Sprite() throws {
        let folder = work.appendingPathComponent("v1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let s = try sprite(at: folder.appendingPathComponent("sprite.wav"), ["press/GENERIC_R2.mp3", "press/SPACE.mp3"])
        _ = try pack("v1", config: [
            "name": "Old Board", "key_define_type": "single", "sound": "sprite.wav",
            "defines": ["30": [s[0][0], s[0][1] - s[0][0]], "57": [s[1][0], s[1][1] - s[1][0]], "31": NSNull()],
        ])
        _ = try UserPacks.importPack(from: [folder.appendingPathComponent("config.json")], into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first)
        XCTAssertEqual(pack.samples(for: .row2, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .space, up: false).count, 1)
        XCTAssertTrue(pack.samples(for: .row2, up: true).isEmpty, "v1 has no release sounds")
    }

    /// The older format with a file per key.
    func testVersion1FilePerKey() throws {
        let folder = try pack("multi", config: [
            "name": "Files", "key_define_type": "multi",
            "defines": ["30": "a.mp3", "57": "space.mp3", "14": NSNull()],
        ])
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R2.mp3"),
                                         to: folder.appendingPathComponent("a.mp3"))
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/SPACE.mp3"),
                                         to: folder.appendingPathComponent("space.mp3"))
        _ = try UserPacks.importPack(from: [folder], into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first)
        XCTAssertEqual(pack.samples(for: .row2, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .space, up: false).count, 1)
    }

    func testMissingAudioFailsCleanly() throws {
        let folder = try pack("broken", config: [
            "name": "Broken", "audio_file": "missing.ogg", "definitions": ["KeyA": ["timing": [[0, 100]]]],
        ])
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "The pack's sound file missing.ogg is missing.")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path), [], "nothing left behind")
    }

    /// A pack that names a file it doesn't have, or one outside its folder,
    /// still imports: those keys use the pack's other sounds.
    func testMissingFileForSomeKeysIsSkipped() throws {
        let folder = try pack("partial", config: [
            "name": "Partial", "key_define_type": "multi",
            "defines": ["30": "a.mp3", "31": "gone.mp3", "57": "../outside.mp3"],
        ])
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R2.mp3"),
                                         to: folder.appendingPathComponent("a.mp3"))
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/SPACE.mp3"),
                                         to: folder.deletingLastPathComponent().appendingPathComponent("outside.mp3"))
        _ = try UserPacks.importPack(from: [folder], into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first)
        XCTAssertEqual(pack.samples(for: .default, up: false).count, 1)
        XCTAssertEqual(pack.samples(for: .space, up: false), pack.samples(for: .default, up: false),
                       "the file outside the pack isn't read")
    }

    /// A config.json's timings can be anything. Ones outside the recording
    /// are kept within it; they used to read outside it or crash the import.
    func testTimingsOutsideTheRecordingAreKeptWithinIt() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let second = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        second.frameLength = 48_000
        for i in 0..<48_000 { second.floatChannelData![0][i] = 0.5 }
        func frames(_ span: ClosedRange<Double>) -> AVAudioFrameCount? {
            MechvibesPack.slice(second, span)?.frameLength
        }
        XCTAssertEqual(frames(100...300), 9_600, "an ordinary 200 ms key")
        XCTAssertEqual(frames(-50...200), 9_600, "starts before the recording")
        XCTAssertEqual(frames(-1e12...100), 4_800)
        XCTAssertEqual(frames(900...5_000), 4_800, "runs past the end")
        XCTAssertEqual(frames(0...1e30), 48_000, "too large to be a frame number")
        // A start and a length too large to add up: their end is no number at all.
        XCTAssertEqual(frames(0...Double.infinity), 48_000)
        XCTAssertNil(frames(1e308...Double.infinity))
        XCTAssertNil(frames(-Double.infinity...(-1e308)))
        XCTAssertNil(frames(5_000...6_000), "all of it past the end")
        XCTAssertNil(frames(-300...(-100)), "all of it before the start")
    }

    /// The same through a whole import: the pack is added, not a crash.
    func testAPackWithWildTimingsStillImports() throws {
        let folder = try pack("Wild", config: ["name": "Wild", "sound": "sound.wav",
                                               "defines": ["30": [-1e12, 100], "31": [0, 1e30],
                                                           "32": [1e308, 1e308], "33": [-1e308, 1e308]]])
        _ = try sprite(at: folder.appendingPathComponent("sound.wav"), ["press/GENERIC_R1.mp3"])
        let id = try MechvibesPack.importPack(from: folder, into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertFalse(added.manifest.keys["default"]?.down.isEmpty ?? true)
        // The same for the newer kind of pack, which gives a start and an end.
        let timed = try pack("Timed", config: ["name": "Timed", "audio_file": "sound.wav", "definitions": [
            "KeyA": ["timing": [[0, 100]]], "KeyB": ["timing": [[1e300, 1e308], [-1e308, 1e308]]],
        ]])
        _ = try sprite(at: timed.appendingPathComponent("sound.wav"), ["press/GENERIC_R1.mp3"])
        XCTAssertNoThrow(try MechvibesPack.importPack(from: timed, into: library))
    }

    /// A key the pack leaves empty (null) is skipped. One used to make the
    /// whole config unreadable: "doesn't look like a Mechvibes pack".
    func testAKeyLeftEmptyIsSkipped() throws {
        let config = try JSONSerialization.data(withJSONObject: [
            "name": "Gaps", "audio_file": "sound.wav",
            "definitions": ["KeyA": ["timing": [[0, 100]]], "KeyB": NSNull(), "KeyC": "soon"],
        ] as [String: Any])
        XCTAssertEqual(try MechvibesPack.plan(config: config).clips.map(\.keyClass), [.row2])
    }

    /// A key whose timing is missing, or isn't one, was given the whole
    /// recording: with one recording that keys are cut from, that key
    /// played every key in it. It goes without, and plays the pack's
    /// other sounds. A recording no key is cut from is still a key's
    /// sound, whole: a file of the key's own, or one click for every key.
    func testAKeyWithoutItsTimingIsNotGivenTheWholeOfARecordingKeysAreCutFrom() throws {
        let config = Data(#"""
        {"audio_file":"sound.wav","definitions":{
          "KeyA":{"timing":[[0,100]]},
          "KeyB":{"timing":[[100,200],null]},
          "KeyC":{},
          "KeyD":{"timing":"soon"},
          "KeyE":{"timing":[null,[300,400]]},
          "KeyF":{"audio_file":"f.wav"},
          "KeyG":{"audio_file":"g.wav","timing":[[5,60],[60,90]]},
          "KeyH":{"timing":[]},
          "KeyI":{"audio_file":"i.wav","timing":[["a","b"]]},
          "KeyJ":{"audio_file":"sound.wav"},
          "KeyK":{"audio_file":"./sound.wav"},
          "KeyL":{"audio_file":"l.wav","timing":[[50,50]]},
          "Space":{"audio_file":"space.wav","timing":[null,[60,90]]}}}
        """#.utf8)
        let clips = try MechvibesPack.plan(config: config).clips
        func parts(_ file: String) -> [String] {
            clips.filter { $0.file == file }.map { clip in
                (clip.up ? "up " : "down ") + (clip.span.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "whole")
            }.sorted()
        }
        XCTAssertEqual(parts("sound.wav"), ["down 0.0-100.0", "down 100.0-200.0"],
                       "the keys whose press can be read, and never the whole")
        XCTAssertEqual(parts("f.wav"), ["down whole"], "a file of its own")
        XCTAssertEqual(parts("g.wav"), ["down 5.0-60.0", "up 60.0-90.0"])
        XCTAssertEqual(parts("./sound.wav"), [], "the same recording under another spelling")
        XCTAssertEqual(parts("i.wav"), ["down whole"], "its own file, with no timing that can be read")
        XCTAssertEqual(parts("l.wav"), [], "a timing that can be read and holds nothing: as before")
        XCTAssertEqual(parts("space.wav"), ["down whole"], "as before: not a release alone, which left the key its press")
        XCTAssertEqual(clips.first { $0.file == "space.wav" }?.keyClass, .space)

        // One click for every key: no key is cut from it.
        let click = Data(#"{"audio_file":"click.wav","definitions":{"KeyA":{},"KeyB":{},"Space":{"timing":"none"}}}"#.utf8)
        let all = try MechvibesPack.plan(config: click).clips
        XCTAssertEqual(all.map(\.file), ["click.wav", "click.wav", "click.wav"])
        XCTAssertEqual(all.map(\.span), [nil, nil, nil])
        XCTAssertTrue(all.contains { $0.keyClass == .space }, "Space among them")
    }

    /// One click for every key, cut shorter for some, is still one click:
    /// the keys without a timing play it whole. Only a recording that keys
    /// are cut from in different places holds several.
    func testAClickCutShorterForSomeKeysIsStillTheOthersWhole() throws {
        for (space, enter) in [("[[0,120]]", "[[0,120]]"), ("[[0,120],[120,200]]", "[[10,90]]")] {
            let config = Data(#"{"audio_file":"click.wav","definitions":{"KeyA":{},"KeyB":{"audio_file":"click.wav"},"Space":{"timing":\#(space)},"Enter":{"timing":\#(enter)}}}"#.utf8)
            let clips = try MechvibesPack.plan(config: config).clips
            XCTAssertEqual(clips.filter { $0.span == nil }.count, 2, "\(space) \(enter)")
            XCTAssertTrue(clips.contains { $0.keyClass == .row2 && $0.span == nil }, "\(space) \(enter)")
        }
        // Side by side in one recording, they are two keys.
        let two = Data(#"{"audio_file":"s.wav","definitions":{"KeyA":{},"KeyS":{"timing":[[0,100]]},"KeyD":{"timing":[[100,200]]}}}"#.utf8)
        XCTAssertEqual(try MechvibesPack.plan(config: two).clips.map(\.span), [100...200, 0...100])
    }

    /// Every key with a press and no release (null): each was given the
    /// whole of the recording they are all cut from.
    func testAReleaseThatIsntThereLeavesThePress() throws {
        let config = Data(#"{"audio_file":"s.wav","definitions":{"KeyA":{"timing":[[0,100],null]},"KeyB":{"timing":[[100,200],null]}}}"#.utf8)
        let clips = try MechvibesPack.plan(config: config).clips
        XCTAssertEqual(clips.map(\.span), [0...100, 100...200])
        XCTAssertEqual(clips.map(\.up), [false, false])
    }

    /// A pack's sounds come to ten minutes in all at most, in seconds as
    /// well as in what they hold: the set made of them plays at one rate
    /// whatever they were recorded at, and a set of slow, one-channel
    /// recordings that was added could not be added again once exported.
    func testAPacksSoundsComeToWhatASetCanHold() throws {
        let folder = work.appendingPathComponent("Many")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a.mp3", "b.mp3", "c.mp3"] {
            try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R1.mp3"),
                                             to: folder.appendingPathComponent(name))
        }
        try Data(#"{"name":"Many","definitions":{"KeyA":{"audio_file":"a.mp3"},"KeyB":{"audio_file":"b.mp3"},"KeyC":{"audio_file":"c.mp3"}}}"#.utf8)
            .write(to: folder.appendingPathComponent("config.json"))
        let each = try XCTUnwrap(UserPacks.duration(of: folder.appendingPathComponent("a.mp3")))
        XCTAssertThrowsError(try MechvibesPack.importPack(from: folder, into: library, mostSeconds: each * 2.5)) { error in
            XCTAssertEqual(error.localizedDescription, "This pack's sounds come to more than about ten minutes in all.")
        }
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library, mostSeconds: each * 2.5), "and asked the usual way")
        XCTAssertEqual(SoundPack.discover(in: library).count, 0, "nothing half-added")
        // What is added can be exported and added again, under the same limit.
        let id = try MechvibesPack.importPack(from: folder, into: library, mostSeconds: each * 3.5)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        let exported = work.appendingPathComponent("Exported")
        try UserPacks.export(added, as: exported)
        XCTAssertNoThrow(try UserPacks.importPack(from: [exported], into: library, mostSeconds: each * 3.5))
        // To a hundredth of a second: lengths added up don't come out even.
        XCTAssertTrue(UserPacks.fits(600.004, in: 600))
        XCTAssertFalse(UserPacks.fits(600.02, in: 600))
    }

    /// The name is the set's row in every list of sets. A config.json with
    /// an empty one used to add a blank row; the folder's name stands in.
    func testAPackWithoutANameIsNamedAfterItsFolder() throws {
        let folder = try pack("No Name", config: ["name": " ", "key_define_type": "multi", "defines": ["30": "a.mp3"]])
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R2.mp3"),
                                         to: folder.appendingPathComponent("a.mp3"))
        XCTAssertEqual(try UserPacks.importPack(from: [folder], into: library), "user-no-name")
        XCTAssertEqual(SoundPack.discover(in: library).first?.name, "No Name")
    }

    /// A key is cut from the recording, never the whole of a long one. A
    /// file or span over ten seconds is left to the pack's other sounds,
    /// like a loose recording that long: it played every key in the
    /// recording at each press.
    func testNothingLongerThanAKeyIsTaken() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1)!
        let take = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_000))
        take.frameLength = 88_000
        for i in 0..<88_000 { take.floatChannelData![0][i] = 0.5 }
        XCTAssertNil(MechvibesPack.slice(take, nil), "the whole eleven seconds")
        XCTAssertNil(MechvibesPack.slice(take, 0...10_500))
        XCTAssertEqual(MechvibesPack.slice(take, 0...10_000)?.frameLength, 80_000, "ten seconds is the most")
        XCTAssertEqual(MechvibesPack.slice(take, 500...700)?.frameLength, 1_600, "a key within it")
    }

    /// A sound file can claim more audio than it holds, or than any buffer
    /// does: four kilobytes saying they run for years. That's a file that
    /// can't be read; converting its length used to crash the import.
    func testASoundFileClaimingYearsOfAudioFailsCleanly() throws {
        let folder = try pack("Claims", config: ["name": "Claims", "key_define_type": "multi",
                                                 "defines": ["30": "years.caf"]])
        try TestAudio.fileClaimingYears(at: folder.appendingPathComponent("years.caf"))
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("Couldn't read years.caf."), error.localizedDescription)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path), [], "nothing left behind")
    }

    /// Each sound a pack defines is written out as a file of the new set.
    /// A config.json with thousands isn't a keyboard, which has a press and
    /// a release for each key at most: it's refused like any set with more
    /// recordings than one takes. It used to be written out whole, and
    /// decoded at every launch from then on.
    func testAPackDefiningThousandsOfSoundsIsRefused() throws {
        func attempt(_ count: Int) throws -> String {
            let defines = Dictionary(uniqueKeysWithValues: (0..<count).map { ("\($0)", [Double($0) * 20, 20]) })
            let folder = try pack("Thousands", config: ["name": "Thousands", "sound": "sound.wav", "defines": defines])
            return try UserPacks.importPack(from: [folder], into: library)
        }
        XCTAssertThrowsError(try attempt(501)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "This pack defines \(501.formatted()) sounds. A switch set takes up to 500.")
        }
        // Within the limit it's read as any pack is. This one has no recording.
        XCTAssertThrowsError(try attempt(500)) { error in
            XCTAssertEqual(error.localizedDescription, "The pack's sound file sound.wav is missing.")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path), [], "nothing left behind")
        // The keys of one slice are one sound, however many share it.
        let shared = Dictionary(uniqueKeysWithValues: (0..<600).map { ("\($0)", [0.0, 20.0]) })
        let folder = try pack("Shared", config: ["name": "Shared", "sound": "sound.wav", "defines": shared])
        XCTAssertThrowsError(try UserPacks.importPack(from: [folder], into: library)) { error in
            XCTAssertEqual(error.localizedDescription, "The pack's sound file sound.wav is missing.")
        }
    }

    /// A pack's recordings are read whole, and held until every key's
    /// sound is cut from them. An hour of sound named as a pack's
    /// recording was read like any other: 254 MB for ten minutes of it,
    /// with the app stopped meanwhile. A recording that takes a pack past
    /// what one can hold is passed over, as one that's missing is.
    func testARecordingTooLongForAPackIsPassedOver() throws {
        let folder = work.appendingPathComponent("Long")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let spans = try sprite(at: folder.appendingPathComponent("sound.wav"), ["press/GENERIC_R1.mp3", "press/SPACE.mp3"])
        let samples = Int(try AVAudioFile(forReading: folder.appendingPathComponent("sound.wav")).length)
        try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/ENTER.mp3"),
                                         to: folder.appendingPathComponent("enter.mp3"))
        let short = try AVAudioFile(forReading: folder.appendingPathComponent("enter.mp3"))
        let room = Int(short.length) * Int(short.processingFormat.channelCount)
        XCTAssertGreaterThan(samples, room)
        let config: [String: Any] = ["name": "Long", "definitions": [
            "KeyA": ["audio_file": "sound.wav", "timing": [spans[0]]],
            "Space": ["audio_file": "sound.wav", "timing": [spans[1]]],
            "Enter": ["audio_file": "enter.mp3"],
        ]]
        try JSONSerialization.data(withJSONObject: config).write(to: folder.appendingPathComponent("config.json"))

        // Room for the Return key's recording, not for the long one: the
        // pack has nothing left for ordinary keys, and says why.
        XCTAssertThrowsError(try MechvibesPack.importPack(from: folder, into: library, mostSamples: room)) { error in
            XCTAssertTrue(error.localizedDescription.contains("sound.wav is too long"), error.localizedDescription)
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? [], [], "nothing half-added")
        // Room for neither.
        XCTAssertThrowsError(try MechvibesPack.importPack(from: folder, into: library, mostSamples: room - 1))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? [], [])
        // Room for both, to the sample.
        let id = try MechvibesPack.importPack(from: folder, into: library, mostSamples: samples + room)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(Set(added.manifest.keys.keys), ["default", "row2", "space", "enter"])
        // And as it's added from the app, with room for any real pack.
        XCTAssertNoThrow(try UserPacks.importPack(from: [folder], into: library))

        // Each recording takes up room: two of a size, with room for both
        // less a sample, and only one of them is read.
        let two = work.appendingPathComponent("Two")
        try FileManager.default.createDirectory(at: two, withIntermediateDirectories: true)
        for name in ["a.mp3", "space.mp3"] {
            try FileManager.default.copyItem(at: folder.appendingPathComponent("enter.mp3"), to: two.appendingPathComponent(name))
        }
        try JSONSerialization.data(withJSONObject: ["name": "Two", "definitions": [
            "KeyA": ["audio_file": "a.mp3"], "Space": ["audio_file": "space.mp3"],
        ]]).write(to: two.appendingPathComponent("config.json"))
        let both = try MechvibesPack.importPack(from: two, into: library, mostSamples: 2 * room)
        XCTAssertEqual(SoundPack.discover(in: library).first { $0.id == both }?.manifest.keys["space"]?.down.count, 1)
        // The keys are gone through in the order of their names, so it's
        // the same recording that's left out each time: Space's.
        let one = try MechvibesPack.importPack(from: two, into: library, mostSamples: 2 * room - 1)
        let keys = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == one }?.manifest.keys)
        XCTAssertEqual(Set(keys.keys), ["default", "row2"],
                       "the second recording was read though the first had left no room")
        // What the app allows: ten minutes of stereo at 48 kHz.
        XCTAssertEqual(MechvibesPack.mostSamples, 57_600_000)
    }

    /// A config.json's keys are gone through in the order of their names.
    /// In whatever order they came out of the file, which changes from one
    /// launch to the next, the same pack was added one time and refused
    /// the next when its recordings came to more than there's room for.
    func testKeysAreTakenInTheOrderOfTheirNames() throws {
        let codes = ["KeyQ", "KeyW", "KeyE", "KeyR", "KeyT", "KeyY", "KeyU", "KeyI", "KeyO", "KeyP"]
        var definitions: [String: Any] = [:]
        for code in codes { definitions[code] = ["audio_file": "\(code).wav"] }
        let named = try MechvibesPack.plan(config: JSONSerialization.data(withJSONObject: ["definitions": definitions]))
        XCTAssertEqual(named.clips.map(\.file), codes.sorted().map { "\($0).wav" })

        var defines: [String: Any] = [:]
        for scancode in 8...17 { defines["\(scancode)"] = "\(scancode).wav" }
        let numbered = try MechvibesPack.plan(config: JSONSerialization.data(withJSONObject: ["defines": defines]))
        XCTAssertEqual(numbered.clips.map(\.file), (8...17).map { "\($0).wav" }, "9 before 10")
        // Two spellings of one number, which are the same to that order.
        let same = try MechvibesPack.plan(config: JSONSerialization.data(withJSONObject: [
            "defines": ["01": "b.wav", "1": "c.wav", "001": "a.wav"],
        ]))
        XCTAssertEqual(same.clips.map(\.file), ["a.wav", "b.wav", "c.wav"])
        // Numbers too long to be numbers, and no number at all.
        XCTAssertEqual(MechvibesPack.inOrder(["99999999999999999999999": 0, "1": 0, "x": 0, "": 0,
                                              "99999999999999999999998": 0]).map(\.key),
                       ["", "1", "99999999999999999999998", "99999999999999999999999", "x"])
    }

    /// A recording takes up the room it says it needs, which is what's set
    /// aside for it. One that says it's longer than it is took up only
    /// what it held: any number of them were let in, each given the room
    /// it claimed.
    func testARecordingTakesUpTheRoomItClaims() throws {
        let folder = work.appendingPathComponent("Claims")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let claimed = 1_000_000
        for name in ["a.caf", "space.caf"] {
            try TestAudio.file(at: folder.appendingPathComponent(name), claiming: Int64(claimed))
        }
        try JSONSerialization.data(withJSONObject: ["name": "Claims", "definitions": [
            "KeyA": ["audio_file": "a.caf"], "Space": ["audio_file": "space.caf"],
        ]]).write(to: folder.appendingPathComponent("config.json"))
        // Room for one and a half of what each says it holds.
        let id = try MechvibesPack.importPack(from: folder, into: library, mostSamples: claimed * 3 / 2)
        let keys = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id }?.manifest.keys)
        XCTAssertEqual(Set(keys.keys), ["default", "row2"], "the second had no room left")
        // And for both.
        let both = try MechvibesPack.importPack(from: folder, into: library, mostSamples: claimed * 2)
        XCTAssertNotNil(SoundPack.discover(in: library).first { $0.id == both }?.manifest.keys["space"])
    }

    /// The sounds cut from the recordings have the same room in all: each
    /// is a file written, and held whole whenever the set is in use. A
    /// short recording cut into hundreds of long, overlapping keys came to
    /// far more than the recording itself.
    func testTheSoundsCutFromARecordingHaveTheSameRoom() throws {
        let folder = work.appendingPathComponent("Overlapping")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try sprite(at: folder.appendingPathComponent("sound.wav"),
                       ["press/GENERIC_R1.mp3", "press/SPACE.mp3", "press/ENTER.mp3"])
        let samples = Int(try AVAudioFile(forReading: folder.appendingPathComponent("sound.wav")).length)
        // Five keys, each given most of the recording, no two the same.
        let length = Double(samples) / 48 * 0.8
        var definitions: [String: Any] = [:]
        for (index, code) in ["KeyA", "KeyB", "KeyC", "KeyD", "KeyE"].enumerated() {
            definitions[code] = ["audio_file": "sound.wav", "timing": [[Double(index), Double(index) + length]]]
        }
        try JSONSerialization.data(withJSONObject: ["name": "Overlapping", "definitions": definitions])
            .write(to: folder.appendingPathComponent("config.json"))
        // Room for the recording and for three of the five.
        XCTAssertThrowsError(try MechvibesPack.importPack(from: folder, into: library, mostSamples: samples * 3)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "This pack's sounds come to more than about ten minutes in all.")
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? [], [], "nothing half-added")
        // And for all five.
        XCTAssertNoThrow(try MechvibesPack.importPack(from: folder, into: library, mostSamples: samples * 5))
    }

    /// A recording is read once however the config.json spells its name.
    /// "a.wav" and "./a.wav" were read once each, and held once each.
    func testARecordingNamedSeveralWaysIsReadOnce() throws {
        let folder = work.appendingPathComponent("Spelled")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let spans = try sprite(at: folder.appendingPathComponent("sound.wav"),
                               ["press/GENERIC_R1.mp3", "press/SPACE.mp3", "press/ENTER.mp3"])
        let samples = Int(try AVAudioFile(forReading: folder.appendingPathComponent("sound.wav")).length)
        let config: [String: Any] = ["name": "Spelled", "definitions": [
            "KeyA": ["audio_file": "sound.wav", "timing": [spans[0]]],
            "Space": ["audio_file": "./sound.wav", "timing": [spans[1]]],
            "Enter": ["audio_file": ".//sound.wav", "timing": [spans[2]]],
        ]]
        try JSONSerialization.data(withJSONObject: config).write(to: folder.appendingPathComponent("config.json"))
        // Room for the recording once: read again under another name, it
        // wouldn't fit, and that key would go without.
        let id = try MechvibesPack.importPack(from: folder, into: library, mostSamples: samples)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(Set(added.manifest.keys.keys), ["default", "row2", "space", "enter"])
    }

    func testKeyNamesMapToRows() {
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "KeyQ"), .row1)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "KeyA"), .row2)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "KeyZ"), .row3)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "Digit5"), .row0)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "F11"), .row0)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "MetaLeft"), .row4)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "NumpadEnter"), .enter)
        XCTAssertEqual(MechvibesPack.keyClass(forCode: "Numpad5"), .default)
        XCTAssertEqual(MechvibesPack.keyClass(forScancode: 16), .row1)
        XCTAssertEqual(MechvibesPack.keyClass(forScancode: 57), .space)
        XCTAssertEqual(MechvibesPack.keyClass(forScancode: 3675), .row4)
    }
}
