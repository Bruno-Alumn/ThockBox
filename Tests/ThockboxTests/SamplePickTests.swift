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
        for _ in 0..<200 {
            let picked = SoundEngine.sample(from: ["gone.wav", "a.wav", "damaged.wav"], packID: "mine", in: buffers)
            XCTAssertTrue(picked === kept)
        }
    }

    func testEveryRecordingOnTheListGetsItsTurn() throws {
        let a = try buffer(), b = try buffer(), c = try buffer()
        let buffers = ["mine/a.wav": a, "mine/b.wav": b, "mine/c.wav": c, "other/a.wav": try buffer()]
        var picked: Set<ObjectIdentifier> = []
        for _ in 0..<200 {
            let sound = try XCTUnwrap(SoundEngine.sample(from: ["a.wav", "b.wav", "c.wav"], packID: "mine", in: buffers))
            picked.insert(ObjectIdentifier(sound))
        }
        XCTAssertEqual(picked, [ObjectIdentifier(a), ObjectIdentifier(b), ObjectIdentifier(c)])
    }

    /// Nothing listed, or nothing on the list decoded: the key has no sound.
    func testNoRecordingAtAllIsNoSound() throws {
        let buffers = ["mine/a.wav": try buffer()]
        XCTAssertNil(SoundEngine.sample(from: [], packID: "mine", in: buffers))
        XCTAssertNil(SoundEngine.sample(from: ["gone.wav"], packID: "mine", in: buffers))
        XCTAssertNil(SoundEngine.sample(from: ["a.wav"], packID: "other", in: buffers))
    }
}
