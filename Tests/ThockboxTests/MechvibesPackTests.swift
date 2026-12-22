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
        XCTAssertNil(frames(5_000...6_000), "all of it past the end")
        XCTAssertNil(frames(-300...(-100)), "all of it before the start")
    }

    /// The same through a whole import: the pack is added, not a crash.
    func testAPackWithWildTimingsStillImports() throws {
        let folder = try pack("Wild", config: ["name": "Wild", "sound": "sound.wav",
                                               "defines": ["30": [-1e12, 100], "31": [0, 1e30]]])
        _ = try sprite(at: folder.appendingPathComponent("sound.wav"), ["press/GENERIC_R1.mp3"])
        let id = try MechvibesPack.importPack(from: folder, into: library)
        let added = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertFalse(added.manifest.keys["default"]?.down.isEmpty ?? true)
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
