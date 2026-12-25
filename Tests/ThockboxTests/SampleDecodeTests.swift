import AVFoundation
import XCTest
@testable import Thockbox

/// Reading a recording into the 48 kHz stereo the engine plays. Nothing here
/// starts an engine or plays a sound: files are written to a temporary
/// folder and decoded from there.
final class SampleDecodeTests: XCTestCase {
    private var work: URL!
    private let stereo48k = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("SampleDecodeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// Writes a 16-bit WAV from a closure giving each channel's value at time t (s).
    private func recording(_ name: String, seconds: Double, rate: Double, channels: AVAudioChannelCount,
                           layout: AudioChannelLayoutTag? = nil,
                           _ value: (_ channel: Int, _ t: Double) -> Float) throws -> URL {
        let url = work.appendingPathComponent(name)
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        if let layout {
            // A layout named by its tag alone, in memory that is all its
            // own: the one AVAudioChannelLayout makes for a tag is shorter
            // than the struct (it has no channel descriptions), and copying
            // the struct's size out of it read past its end.
            var described = AudioChannelLayout()
            described.mChannelLayoutTag = layout
            settings[AVChannelLayoutKey] = Data(bytes: &described, count: MemoryLayout<AudioChannelLayout>.size)
        }
        // The file is complete once `file` is released, at the return.
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let frames = AVAudioFrameCount(seconds * rate)
        guard frames > 0 else { return url }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            for i in 0..<Int(frames) { buffer.floatChannelData![channel][i] = value(channel, Double(i) / rate) }
        }
        try file.write(from: buffer)
        return url
    }

    /// A 2 kHz click decaying over ~10 ms.
    private func click(_ t: Double) -> Float {
        guard t >= 0 else { return 0 }
        return Float(0.5 * sin(2 * .pi * 2_000 * t) * exp(-t / 0.005))
    }

    private func peak(_ buffer: AVAudioPCMBuffer, channel: Int) -> Float {
        (0..<Int(buffer.frameLength)).reduce(0) { max($0, abs(buffer.floatChannelData![channel][$1])) }
    }

    /// A CAF file whose header promises `frames` of 8-bit mono sound at
    /// 8 kHz, with none of it written after the header.
    private func headerOnly(_ name: String, promising frames: Int64) throws -> (url: URL, headerSize: Int) {
        var header = Data()
        func bigEndian<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.bigEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: Array("caff".utf8)); bigEndian(UInt16(1)); bigEndian(UInt16(0))
        header.append(contentsOf: Array("desc".utf8)); bigEndian(Int64(32))
        bigEndian(Double(8_000).bitPattern)
        header.append(contentsOf: Array("lpcm".utf8)); bigEndian(UInt32(0))
        // Bytes and frames per packet, channels, bits per channel.
        bigEndian(UInt32(1)); bigEndian(UInt32(1)); bigEndian(UInt32(1)); bigEndian(UInt32(8))
        header.append(contentsOf: Array("data".utf8)); bigEndian(frames + 4); bigEndian(UInt32(0))
        let url = work.appendingPathComponent(name)
        try header.write(to: url)
        return (url, header.count)
    }

    /// A set made by hand can list any file, and it's decoded on the main
    /// thread at every launch. A ten-minute recording used to be read whole
    /// (230 MB once decoded); only the start, as long as a key's sound can
    /// be, is read now.
    func testALongRecordingIsReadOnlyAsFarAsAKeyCanLast() throws {
        let url = try recording("take.wav", seconds: UserPacks.longestSound + 2, rate: 8_000, channels: 1) { _, t in
            self.click(t - 0.1)
        }
        let sound = try XCTUnwrap(SoundEngine.decode(url: url, to: stereo48k))
        XCTAssertLessThanOrEqual(Double(sound.frameLength), UserPacks.longestSound * 48_000 + 64)
        XCTAssertGreaterThan(Double(sound.frameLength), (UserPacks.longestSound - 0.1) * 48_000, "its start is all there")
        XCTAssertGreaterThan(peak(sound, channel: 0), 0.4, "and still sounds")
    }

    /// A recording right at the limit, which Add Your Own accepts, isn't cut.
    func testARecordingAtTheLimitIsReadWhole() throws {
        let url = try recording("ten.wav", seconds: UserPacks.longestSound, rate: 8_000, channels: 1) { _, t in
            self.click(t - (UserPacks.longestSound - 0.05))
        }
        let sound = try XCTUnwrap(SoundEngine.decode(url: url, to: stereo48k))
        XCTAssertEqual(Double(sound.frameLength), UserPacks.longestSound * 48_000, accuracy: 64)
        XCTAssertGreaterThan(peak(sound, channel: 0), 0.4, "the click in its last 50 ms is there")
    }

    /// A buffer counts its frames in 32 bits. A file with more (over a day
    /// of sound, or a header that's wrong about its length) crashed ThockBox
    /// at launch, every launch, while its set was the selected one.
    func testAFileWithMoreFramesThanABufferCanCountIsRead() throws {
        let values = try work.resourceValues(forKeys: [.volumeSupportsSparseFilesKey])
        try XCTSkipUnless(values.volumeSupportsSparseFiles == true, "needs a file with a hole in it")
        // 5 billion frames, and a file as long as that with nothing stored
        // behind its header.
        let frames: Int64 = 5_000_000_000
        let (url, headerSize) = try headerOnly("endless.caf", promising: frames)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(headerSize) + UInt64(frames))
        try handle.close()
        XCTAssertGreaterThan(try AVAudioFile(forReading: url).length, AVAudioFramePosition(UInt32.max))

        let sound = try XCTUnwrap(SoundEngine.decode(url: url, to: stereo48k))
        XCTAssertLessThanOrEqual(Double(sound.frameLength), UserPacks.longestSound * 48_000 + 64)
    }

    /// Recordings come mono or stereo and at any sample rate; each plays on
    /// both sides, as long and as loud as it was.
    func testMonoAndOtherSampleRatesKeepTheirLengthAndLevel() throws {
        for (rate, channels) in [(8_000.0, 1), (11_025, 1), (22_050, 2), (44_100, 1), (48_000, 2), (96_000, 1), (192_000, 2)] {
            let name = "\(Int(rate))-\(channels).wav"
            let url = try recording(name, seconds: 0.2, rate: rate, channels: AVAudioChannelCount(channels)) { _, t in
                // Slow enough for the lowest rate to carry.
                Float(0.5 * sin(2 * .pi * 500 * t) * exp(-max(0, t - 0.05) / 0.02))
            }
            let sound = try XCTUnwrap(SoundEngine.decode(url: url, to: stereo48k), name)
            XCTAssertEqual(sound.format, stereo48k, name)
            XCTAssertEqual(Double(sound.frameLength), 0.2 * 48_000, accuracy: 64, name)
            XCTAssertEqual(peak(sound, channel: 0), 0.5, accuracy: 0.03, name)
            XCTAssertEqual(peak(sound, channel: 1), 0.5, accuracy: 0.03, name)
        }
    }

    /// A recording with more than two channels (a field recorder's four, a
    /// 5.1 export) used to decode to silence: the set was added, listed and
    /// selected like any other, and its keys played nothing.
    func testMoreThanTwoChannelsAreMixedDownNotSilenced() throws {
        let quad = try recording("quad.wav", seconds: 0.2, rate: 44_100, channels: 4,
                                 layout: kAudioChannelLayoutTag_Quadraphonic) { _, t in self.click(t - 0.05) }
        var sound = try XCTUnwrap(SoundEngine.decode(url: quad, to: stereo48k))
        XCTAssertEqual(sound.format, stereo48k)
        XCTAssertEqual(Double(sound.frameLength), 0.2 * 48_000, accuracy: 64)
        XCTAssertEqual(peak(sound, channel: 0), 0.5, accuracy: 0.03, "the same sound in every channel keeps its level")
        XCTAssertEqual(peak(sound, channel: 1), 0.5, accuracy: 0.03)

        // Sound in one channel only, and not one of the first two.
        let surround = try recording("surround.wav", seconds: 0.2, rate: 48_000, channels: 6,
                                     layout: kAudioChannelLayoutTag_MPEG_5_1_A) { channel, t in
            channel == 4 ? self.click(t - 0.05) : 0
        }
        sound = try XCTUnwrap(SoundEngine.decode(url: surround, to: stereo48k))
        XCTAssertGreaterThan(peak(sound, channel: 0), 0.05, "a sixth of the level, which loudness matching makes up for")
        XCTAssertGreaterThan(peak(sound, channel: 1), 0.05)
    }

    /// An empty, missing or damaged file isn't a sound: the key says so in
    /// the log instead of being handed a buffer with no frames to play.
    func testAnEmptyFileIsNotASound() throws {
        let url = try recording("empty.wav", seconds: 0, rate: 48_000, channels: 2) { _, _ in 0 }
        XCTAssertNil(SoundEngine.decode(url: url, to: stereo48k))
        XCTAssertNil(SoundEngine.decode(url: work.appendingPathComponent("missing.wav"), to: stereo48k))
        // A damaged file: its header promises sound that isn't there.
        let damaged = try headerOnly("damaged.caf", promising: 1_000).url
        XCTAssertEqual(try AVAudioFile(forReading: damaged).length, 1_000)
        XCTAssertNil(SoundEngine.decode(url: damaged, to: stereo48k))
    }
}
