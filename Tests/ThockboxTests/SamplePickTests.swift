import AVFoundation
import XCTest
@testable import Thockbox

/// Choosing which of a key's recordings to play, on buffers made here.
final class SamplePickTests: XCTestCase {
    private func buffer() throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        return try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
    }

    /// A set keeps listing a recording after its file is deleted from the
    /// set's folder (or stops decoding). The key then stayed silent whenever
    /// that one came up, at random; it plays one of the others instead.
    func testAMissingRecordingIsPassedOverForAnother() throws {
        let kept = try buffer()
        let buffers = ["mine/a.wav": kept]
        let sounds = SoundEngine.sounds(for: ["gone.wav", "a.wav", "damaged.wav"], packID: "mine", in: buffers)
        XCTAssertEqual(sounds.count, 1)
        XCTAssertTrue(sounds.first === kept)
    }

    func testEveryRecordingOnTheListGetsItsTurn() throws {
        let a = try buffer(), b = try buffer(), c = try buffer()
        let buffers = ["mine/a.wav": a, "mine/b.wav": b, "mine/c.wav": c, "other/a.wav": try buffer()]
        let sounds = SoundEngine.sounds(for: ["a.wav", "b.wav", "c.wav"], packID: "mine", in: buffers)
        XCTAssertEqual(sounds.map(ObjectIdentifier.init), [a, b, c].map(ObjectIdentifier.init))
    }

    /// A recording listed twice came up twice as often when one was picked
    /// from the list by name, and still does.
    func testARecordingListedTwiceKeepsItsTwoTurns() throws {
        let a = try buffer(), b = try buffer()
        let sounds = SoundEngine.sounds(for: ["a.wav", "b.wav", "a.wav"], packID: "mine",
                                        in: ["mine/a.wav": a, "mine/b.wav": b])
        XCTAssertEqual(sounds.map(ObjectIdentifier.init), [a, b, a].map(ObjectIdentifier.init))
    }

    /// Nothing listed, or nothing on the list decoded: the key has no sound.
    func testNoRecordingAtAllIsNoSound() throws {
        let buffers = ["mine/a.wav": try buffer()]
        XCTAssertTrue(SoundEngine.sounds(for: [], packID: "mine", in: buffers).isEmpty)
        XCTAssertTrue(SoundEngine.sounds(for: ["gone.wav"], packID: "mine", in: buffers).isEmpty)
        XCTAssertTrue(SoundEngine.sounds(for: ["a.wav"], packID: "other", in: buffers).isEmpty)
    }
}

/// The sounds each kind of key plays are found once, when a set loads. They
/// have to be the ones a key found for itself before: the recordings its set
/// lists for that kind of key, by name, among those that decoded. Nothing
/// here starts an engine or plays a sound.
final class KeySoundsTests: XCTestCase {
    private static let packs = SoundPack.discover(
        in: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds"))

    /// What a key of this kind may play, found the way each key press used to.
    private func listed(_ keyClass: KeyClass, up: Bool, in pack: SoundPack, of engine: SoundEngine) -> Set<ObjectIdentifier> {
        Set(pack.samples(for: keyClass, up: up).compactMap { engine.buffers["\(pack.id)/\($0)"] }.map(ObjectIdentifier.init))
    }

    /// Every sound that comes up for a kind of key over many presses.
    private func played(_ keyClass: KeyClass, up: Bool, by engine: SoundEngine) -> Set<ObjectIdentifier> {
        var played: Set<ObjectIdentifier> = []
        // Oreo lists 20 for a plain key: all of them come up well within this.
        for _ in 0..<2_000 {
            guard let sound = engine.sound(for: keyClass, up: up) else { break }
            played.insert(ObjectIdentifier(sound))
        }
        return played
    }

    private func assertPlaysWhatItLists(_ pack: SoundPack, _ engine: SoundEngine,
                                        file: StaticString = #filePath, line: UInt = #line) {
        for keyClass in KeyClass.allCases {
            for up in [false, true] {
                XCTAssertEqual(played(keyClass, up: up, by: engine), listed(keyClass, up: up, in: pack, of: engine),
                               "\(pack.id) \(keyClass.rawValue) \(up ? "release" : "press")", file: file, line: line)
            }
        }
    }

    func testEachKindOfKeyPlaysTheSoundsItsSetLists() throws {
        XCTAssertGreaterThanOrEqual(Self.packs.count, 7)
        let engine = SoundEngine()
        for pack in Self.packs {
            engine.load(pack: pack)
            XCTAssertFalse(listed(.row2, up: false, in: pack, of: engine).isEmpty, pack.id)
            assertPlaysWhatItLists(pack, engine)
        }
    }

    /// Going back to a set played a moment ago takes its sounds from the
    /// ones kept decoded, and going on to another leaves none of the last
    /// set's behind.
    func testTheSoundsFollowTheSetThatIsLoaded() throws {
        let cream = try XCTUnwrap(Self.packs.first { $0.id == "cream" })
        let oreo = try XCTUnwrap(Self.packs.first { $0.id == "oreo" })
        let engine = SoundEngine()
        engine.load(pack: cream)
        let creamSpace = played(.space, up: false, by: engine)
        engine.load(pack: oreo)
        assertPlaysWhatItLists(oreo, engine)
        XCTAssertTrue(played(.space, up: false, by: engine).isDisjoint(with: creamSpace))
        // Oreo has no release sounds; Cream's must not linger.
        XCTAssertNil(engine.sound(for: .space, up: true))
        engine.load(pack: cream)
        assertPlaysWhatItLists(cream, engine)
        XCTAssertEqual(played(.space, up: false, by: engine), creamSpace, "the same decoded sound as before")
    }

    func testNoSetLoadedIsNoSound() {
        let engine = SoundEngine()
        for keyClass in KeyClass.allCases {
            XCTAssertNil(engine.sound(for: keyClass, up: false))
            XCTAssertNil(engine.sound(for: keyClass, up: true))
        }
    }

    /// A set of the user's whose folder lost a recording, and whose space
    /// bar lists only that one: the other keys play what's left, the space
    /// bar nothing, as when each key looked for itself.
    func testASetWithARecordingMissingPlaysTheRest() throws {
        let cream = try XCTUnwrap(Self.packs.first { $0.id == "cream" })
        var manifest = cream.manifest
        let kept = try XCTUnwrap(manifest.keys["default"]?.down.first)
        manifest.keys["default"]?.down = ["press/GONE.mp3", kept]
        manifest.keys["space"]?.down = ["press/GONE.mp3"]
        let pack = SoundPack(manifest: manifest, url: cream.url)
        let engine = SoundEngine()
        engine.load(pack: pack)
        assertPlaysWhatItLists(pack, engine)
        XCTAssertEqual(played(.default, up: false, by: engine).count, 1)
        XCTAssertNil(engine.sound(for: .space, up: false))
        XCTAssertNotNil(engine.sound(for: .space, up: true))
    }
}
