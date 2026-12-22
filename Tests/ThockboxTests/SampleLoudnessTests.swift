import AVFoundation
import XCTest
@testable import Thockbox

/// Matching a set's loudness to the others, on buffers made here.
final class SampleLoudnessTests: XCTestCase {
    private let stereo48k = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    /// 100 ms with a 1 kHz tone at `left` and `right` in the two channels.
    private func tone(left: Float, right: Float) throws -> AVAudioPCMBuffer {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: stereo48k, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        for i in 0..<4_800 {
            let wave = sin(2 * Float.pi * 1_000 * Float(i) / 48_000)
            buffer.floatChannelData![0][i] = left * wave
            buffer.floatChannelData![1][i] = right * wave
        }
        return buffer
    }

    /// A stereo recording with its sound on the right only (a microphone on
    /// an interface's second input) read as silent, so the set wasn't
    /// leveled at all and played as loud as it was recorded, some 20 dB
    /// over the other sets.
    func testASoundInOneChannelIsLeveledLikeAnyOther() throws {
        let both = try tone(left: 0.5, right: 0.5)
        let rightOnly = try tone(left: 0, right: 0.5)
        let expected = SoundEngine.normalizingGain(for: [both], allPeaks: [0.5])
        XCTAssertLessThan(expected, 0.1, "a loud recording is turned down")
        XCTAssertEqual(SoundEngine.normalizingGain(for: [rightOnly], allPeaks: [0.5]), expected, accuracy: 0.001)
        XCTAssertEqual(SoundEngine.loudestLevel(rightOnly), SoundEngine.loudestLevel(both), accuracy: 0.0001)
    }

    /// A quiet left channel beside a loud right one is measured by the loud
    /// one. Measured by the left, the gain would rise until the right side
    /// reached the ceiling.
    func testTheLouderChannelSetsTheLevel() throws {
        let lopsided = try tone(left: 0.005, right: 0.5)
        XCTAssertEqual(SoundEngine.normalizingGain(for: [lopsided], allPeaks: [0.5]),
                       SoundEngine.normalizingGain(for: [try tone(left: 0.5, right: 0.5)], allPeaks: [0.5]),
                       accuracy: 0.001)
    }
}
