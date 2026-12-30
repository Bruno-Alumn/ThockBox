import AVFoundation
import XCTest
@testable import Thockbox

/// Recordings holding samples that aren't sound: a floating-point file can
/// say "not a number", "infinite" or a value far beyond full scale, where
/// a tool that wrote it went wrong or the file was damaged.
final class BrokenSampleTests: XCTestCase {
    private var work: URL!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("BrokenSampleTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// A tenth of a second of a decaying 1 kHz click as a 32-bit float WAV,
    /// with `broken` written over some of its samples (left channel).
    @discardableResult
    private func recording(_ url: URL, rate: Double = 48_000, broken: [Int: Float] = [:]) throws -> URL {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let frames = AVAudioFrameCount(rate / 10)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let wave = 0.3 * sin(2 * Float.pi * 1_000 * Float(i) / Float(rate)) * exp(-Float(i) / Float(rate / 60))
            buffer.floatChannelData![0][i] = broken[i] ?? wave
            buffer.floatChannelData![1][i] = wave
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The file is complete once `file` is released, at the return.
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        return url
    }

    private func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        (0..<Int(buffer.format.channelCount)).flatMap {
            Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength)))
        }
    }

    private static let broken: [Int: Float] = [100: .nan, 200: .infinity, 300: -.infinity, 400: 1e30, 500: -3e12]

    /// Each such sample is a dropout: silence in its place, and the rest
    /// of the recording as it was. They used to be played. What isn't a
    /// number went out to the sound device with every press of the key,
    /// and a file read at another rate had it spread over the samples
    /// around it.
    func testSamplesThatArentSoundBecomeSilence() throws {
        let engineFormat = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        for rate in [48_000.0, 44_100.0, 96_000.0] {
            let whole = try XCTUnwrap(SoundEngine.decode(url: try recording(work.appendingPathComponent("whole-\(rate).wav"), rate: rate),
                                                         to: engineFormat))
            let url = try recording(work.appendingPathComponent("broken-\(rate).wav"), rate: rate, broken: Self.broken)
            let decoded = try XCTUnwrap(SoundEngine.decode(url: url, to: engineFormat), "\(rate)")
            let got = samples(decoded)
            XCTAssertTrue(got.allSatisfy(\.isFinite), "\(rate) Hz: \(got.filter { !$0.isFinite }.count) samples aren't numbers")
            XCTAssertLessThan(got.map(abs).max() ?? 0, 0.5, "\(rate) Hz: nothing louder than the click itself")
            // The click is still there: as loud as in the same recording without the damage.
            XCTAssertEqual(SoundEngine.loudestLevel(decoded), SoundEngine.loudestLevel(whole), accuracy: 0.01, "\(rate) Hz")
        }
        // Read at the engine's own rate, nothing but those samples changes.
        let untouched = try XCTUnwrap(SoundEngine.decode(url: work.appendingPathComponent("whole-48000.0.wav"), to: engineFormat))
        let mended = try XCTUnwrap(SoundEngine.decode(url: work.appendingPathComponent("broken-48000.0.wav"), to: engineFormat))
        for i in 0..<Int(mended.frameLength) {
            XCTAssertEqual(mended.floatChannelData![0][i],
                           Self.broken[i] == nil ? untouched.floatChannelData![0][i] : 0, "left, sample \(i)")
        }
        XCTAssertEqual(samples(mended).suffix(Int(mended.frameLength)), samples(untouched).suffix(Int(untouched.frameLength)),
                       "the right channel had nothing wrong with it")
    }

    /// A recording's own loudness is no reason to change it: one recorded
    /// hot, at several times full scale, is turned down with its set.
    func testALoudRecordingIsLeftAsItIs() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let url = try recording(work.appendingPathComponent("hot.wav"), broken: [50: 12, 51: -12])
        let decoded = try XCTUnwrap(SoundEngine.decode(url: url, to: format))
        XCTAssertEqual(decoded.floatChannelData![0][50], 12)
        XCTAssertEqual(decoded.floatChannelData![0][51], -12)
    }

    /// A set with such a recording plays at the level of any other. One
    /// sample at 1e30 was taken for the set's loudest, and to keep it from
    /// clipping the whole set was turned down to nothing: every key silent.
    func testASetWithABrokenSampleIsLeveledAndPlays() throws {
        let folder = work.appendingPathComponent("Sets/broken")
        try recording(folder.appendingPathComponent("key.wav"), broken: Self.broken)
        try #"{"id":"broken","name":"Broken","keys":{"default":{"down":["key.wav"]}}}"#
            .write(to: folder.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8)
        let pack = try XCTUnwrap(SoundPack.discover(in: work.appendingPathComponent("Sets")).first)

        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.volume = 1
        engine.pitchVariationCents = 0
        engine.load(pack: pack)
        let sound = try XCTUnwrap(engine.buffers.values.first)
        XCTAssertEqual(20 * log10(SoundEngine.loudestLevel(sound) / SoundEngine.targetLevel), 0, accuracy: 0.5,
                       "leveled like any other set")
        try engine.start()
        defer { engine.stop() }
        XCTAssertTrue(engine.playKey(keyClass: .row2, up: false, x: 0.5))
        let out = try engine.renderSound(frames: 9_600)
        XCTAssertTrue((out.left + out.right).allSatisfy(\.isFinite), "only numbers reach the sound device")
        XCTAssertGreaterThan(out.left.map(abs).max() ?? 0, 0.01, "and the key is heard")
    }

    /// A Mechvibes pack's recording is cut into a file for each key, and
    /// those are 16-bit: what isn't a number has no place in one.
    func testAMechvibesPackWithBrokenSamplesImportsWithoutThem() throws {
        let source = work.appendingPathComponent("Mechvibes")
        try recording(source.appendingPathComponent("a.wav"), broken: Self.broken)
        let config: [String: Any] = ["name": "Broken", "key_define_type": "multi", "defines": ["30": "a.wav"]]
        try JSONSerialization.data(withJSONObject: config).write(to: source.appendingPathComponent("config.json"))
        let library = work.appendingPathComponent("Library")
        let id = try MechvibesPack.importPack(from: source, into: library)
        let pack = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        let file = try XCTUnwrap(pack.manifest.keys["default"]?.down.first)
        let written = try AVAudioFile(forReading: pack.url.appendingPathComponent(file))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: written.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(written.length)))
        try written.read(into: buffer)
        let got = samples(buffer)
        XCTAssertTrue(got.allSatisfy(\.isFinite))
        // The click peaks at 0.3. A sample that was 1e30 or infinite came
        // out as full scale: a bang in the middle of the key's sound.
        XCTAssertLessThan(got.map(abs).max() ?? 0, 0.5)
        XCTAssertEqual(buffer.floatChannelData![0][400], 0, accuracy: 0.001)
    }
}
