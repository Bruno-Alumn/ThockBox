import AVFoundation
import XCTest
@testable import Thockbox

/// The level each sound comes out at, on the engine's real graph rendered
/// in memory: no sound device is needed, so these run everywhere.
final class SoundLevelTests: XCTestCase {
    private static let sounds = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds")
    private var work: URL!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("SoundLevelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// An engine rendering in memory with Cream loaded, every press the
    /// same recording at the same pitch, from the middle.
    private func engine() throws -> SoundEngine {
        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.volume = 1
        engine.pitchVariationCents = 0
        engine.stereoSpread = 0
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: Self.sounds).first { $0.id == "cream" }))
        engine.loadExtras(from: Self.sounds.appendingPathComponent("_extras"))
        try engine.start()
        return engine
    }

    /// The loudest sample of what `play` starts, in decibels. A fifth of a
    /// second is rendered: the sound, and silence until every voice is
    /// free for the next one.
    private func level(_ engine: SoundEngine, _ play: () -> Void) throws -> Float {
        play()
        let out = try engine.renderSound(frames: 9_600)
        // A sound's end is reported on the main queue.
        for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
        let peak = zip(out.left, out.right).reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
        XCTAssertGreaterThan(peak, 0, "nothing was rendered")
        return 20 * log10(peak)
    }

    private func levels(_ engine: SoundEngine, _ count: Int, _ play: () -> Void) throws -> [Float] {
        try (0..<count).map { _ in try level(engine, play) }
    }

    private func press(_ engine: SoundEngine) -> () -> Void {
        { engine.playKey(keyClass: .space, up: false, x: 0.5) }
    }

    /// A sound that begins as the rendered frames end is measured whole.
    func testASoundThatBeginsLateIsMeasuredWhole() throws {
        let sound: [Float] = [0.001, 0.5, -0.9, 0.2] + Array(repeating: 0, count: 96)
        let all = Array(repeating: Float(0), count: 98) + sound
        var asked = 0
        let late = (left: Array(all[..<100]), right: Array(all[..<100]))
        let out = SoundEngine.fromTheSound(late) { frames in
            asked += frames
            return (Array(all[100..<(100 + frames)]), Array(all[100..<(100 + frames)]))
        }
        XCTAssertEqual(asked, 98)
        XCTAssertEqual(out.left, sound)
        XCTAssertEqual(out.right, sound)

        // Heard on one side only, it begins there.
        let oneSided = SoundEngine.fromTheSound((left: [0, 0, 0], right: [0, 0.5, 0])) { frames in
            (Array(repeating: 0, count: frames), Array(repeating: 0, count: frames))
        }
        XCTAssertEqual(oneSided.left, [0, 0, 0])
        XCTAssertEqual(oneSided.right, [0.5, 0, 0])
        let silence = SoundEngine.fromTheSound((left: [0, 0], right: [0, 0])) { _ in
            XCTFail("nothing to wait for")
            return ([], [])
        }
        XCTAssertEqual(silence.left, [0, 0])
    }

    /// The scroll tick is a soft one, at a third of the level of the mouse
    /// button it's taken from. A voice's level was set as its sound began,
    /// and the mixer moves to a new level over some twenty milliseconds:
    /// a tick is over by then. So the first tick on each voice after
    /// typing played close to a key's level, nearly three times as loud
    /// as the ticks after it.
    func testAScrollTickAfterTypingIsAsSoftAsTheOthers() throws {
        let engine = try engine()
        defer { engine.stop() }
        let tick = { engine.playExtra(named: "click_up", gain: 0.3) }
        _ = try levels(engine, 8, press(engine))
        let afterTyping = try levels(engine, 8, tick)
        let settled = try levels(engine, 8, tick)
        for (first, later) in zip(afterTyping, settled) {
            XCTAssertEqual(first, later, accuracy: 0.5, "\(afterTyping) then \(settled)")
        }
    }

    /// And the other way round: the first key on each voice after
    /// scrolling started at the tick's level, about 6 dB short of the
    /// keys after it.
    func testAKeyAfterScrollingIsAsLoudAsTheOthers() throws {
        let engine = try engine()
        defer { engine.stop() }
        let before = try levels(engine, 8, press(engine))
        _ = try levels(engine, 16) { engine.playExtra(named: "click_up", gain: 0.3) }
        let afterScrolling = try levels(engine, 8, press(engine))
        for (first, usual) in zip(afterScrolling, before) {
            XCTAssertEqual(first, usual, accuracy: 0.5, "\(before) then \(afterScrolling)")
        }
    }

    /// A tick at a third of the level is that much softer than the same
    /// recording at full level: about 10 dB.
    func testAnExtraPlaysAtTheLevelItIsGiven() throws {
        let engine = try engine()
        defer { engine.stop() }
        let full = try levels(engine, 8) { engine.playExtra(named: "click_up", gain: 1) }
        let soft = try levels(engine, 8) { engine.playExtra(named: "click_up", gain: 0.3) }
        for (full, soft) in zip(full, soft) {
            XCTAssertEqual(soft - full, 20 * log10(0.3), accuracy: 0.5)
        }
    }

    /// A copy of Cream with a trim in its pack.json.
    private func cream(trimmedBy decibels: Float, id: String) throws -> SoundPack {
        let folder = work.appendingPathComponent(id)
        try FileManager.default.copyItem(at: Self.sounds.appendingPathComponent("cream"), to: folder)
        let file = folder.appendingPathComponent("pack.json")
        var manifest = try JSONDecoder().decode(SoundPackManifest.self, from: Data(contentsOf: file))
        manifest.id = id
        manifest.gainDb = decibels
        try JSONEncoder().encode(manifest).write(to: file)
        return try XCTUnwrap(SoundPack.discover(in: work).first { $0.id == id })
    }

    /// A set's trim ("gainDb") holds from its first key. An app with a set
    /// of its own switches sets as it comes to the front, and the first
    /// key on each voice then played at the level of the set before.
    func testASetsTrimHoldsFromItsFirstKey() throws {
        let engine = try engine()
        defer { engine.stop() }
        let usual = try levels(engine, 8, press(engine))
        engine.load(pack: try cream(trimmedBy: -12, id: "quiet"))
        let quiet = try levels(engine, 16, press(engine))
        for (index, level) in quiet.enumerated() {
            XCTAssertEqual(level - usual[index % 8], -12, accuracy: 0.5, "key \(index): \(quiet)")
        }
        // And back, from a set that's still decoded.
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: Self.sounds).first { $0.id == "cream" }))
        let back = try levels(engine, 8, press(engine))
        for (level, usual) in zip(back, usual) {
            XCTAssertEqual(level, usual, accuracy: 0.5, "\(back)")
        }
    }

    /// The trim is read again with the set: one changed in its pack.json
    /// applies though the set's sounds are still decoded.
    func testAChangedTrimAppliesToASetThatIsStillDecoded() throws {
        let engine = try engine()
        defer { engine.stop() }
        let quiet = try cream(trimmedBy: -12, id: "quiet")
        engine.load(pack: quiet)
        let before = try levels(engine, 8, press(engine))
        var manifest = quiet.manifest
        manifest.gainDb = -6
        engine.load(pack: SoundPack(manifest: manifest, url: quiet.url))
        let after = try levels(engine, 8, press(engine))
        for (after, before) in zip(after, before) {
            XCTAssertEqual(after - before, 6, accuracy: 0.5)
        }
    }

    /// A release is a little softer than its press, and a light press
    /// softer than a full one, as before. The set here plays one
    /// recording for both, so the levels can be compared.
    func testReleasesAndLightPressesStaySofter() throws {
        let folder = work.appendingPathComponent("same")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.sounds.appendingPathComponent("cream/press/GENERIC_R1.mp3"),
                                         to: folder.appendingPathComponent("a.mp3"))
        try UserPacks.write(SoundPackManifest(id: "same", name: "Same", attribution: nil, license: nil,
                                              keys: ["default": .init(down: ["a.mp3"], up: ["a.mp3"])], gainDb: nil), to: folder)
        let engine = try engine()
        defer { engine.stop() }
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: work).first { $0.id == "same" }))
        let key: (Bool, Float) -> () -> Void = { up, velocity in
            { engine.playKey(keyClass: .default, up: up, x: 0.5, velocity: velocity) }
        }
        let full = try level(engine, key(false, 1))
        // Twice on every voice, so each has settled at the lighter level.
        let light = try levels(engine, 16, key(false, 0.8))
        XCTAssertEqual(try XCTUnwrap(light.last) - full, 20 * log10(0.8), accuracy: 0.3)
        let released = try levels(engine, 16, key(true, 1))
        XCTAssertEqual(try XCTUnwrap(released.last) - full, 20 * log10(0.8), accuracy: 0.3, "a release")
        let lightlyReleased = try levels(engine, 16, key(true, 0.8))
        XCTAssertEqual(try XCTUnwrap(lightlyReleased.last) - full, 20 * log10(0.64), accuracy: 0.3, "a light release")
    }
}
