import AVFoundation
import XCTest
@testable import Thockbox

/// A device can lengthen its I/O cycle under an engine that was prepared
/// for a shorter one (AirPods just after connecting: 128 frames to 256).
/// Every render then fails while the engine still reports running, and a
/// player's plain play() waits 5 s for a render that never comes: 2.0.0
/// froze for 80 s that way, and then for 5 s on every key.
final class SoundEngineIOCycleTests: XCTestCase {
    private static let packs = SoundPack.discover(
        in: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds"))

    /// No call on the main thread may take longer than this. A player that
    /// waits for a render takes 5 s, so the margin is wide on both sides.
    private static let longestCall: TimeInterval = 0.5
    /// Restarting the engine and its eight players may take longer than a
    /// key: 0.8 s has been seen on a hosted runner with nothing waiting.
    /// Still half of what one player waiting for a render takes.
    private static let longestRestart: TimeInterval = 2.5
    private static let longerCycle: UInt32 = 512

    private func ioCycle(_ unit: AudioUnit) -> UInt32 {
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, &size)
        return frames
    }

    private func seconds(_ body: () -> Void) -> TimeInterval {
        let start = ProcessInfo.processInfo.systemUptime
        body()
        return ProcessInfo.processInfo.systemUptime - start
    }

    /// Plays a few keys 30 ms apart; none may block.
    private func playKeys(on engine: SoundEngine, _ what: String) {
        for i in 0..<6 {
            var played = false
            let took = seconds { played = engine.playKey(keyClass: .row2, up: false, x: Float(i) / 6) }
            XCTAssertTrue(played, "\(what), key \(i)")
            XCTAssertLessThan(took, Self.longestCall, "\(what), key \(i) blocked the main thread")
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
    }

    /// True once every voice has freed up, which a voice only does when its
    /// sound has been rendered (the completion arrives on the main queue).
    private func voicesFree(_ engine: SoundEngine) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while engine.busyVoiceCount > 0, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return engine.busyVoiceCount == 0
    }

    /// The keys just played were rendered. If not, an output that renders
    /// nothing at all (a stalled virtual device on CI) says nothing about
    /// the engine and skips the test; an output whose clock runs while the
    /// voices stay busy is the failure this test is about. The clock is
    /// only read here, after everything timed: reading it can itself wait
    /// 5 s when no cycle arrives.
    private func assertRendered(_ engine: SoundEngine, _ what: String) throws {
        guard !voicesFree(engine) else { return }
        let busy = engine.busyVoiceCount
        let before = engine.renderedSamples
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let after = engine.renderedSamples
        try XCTSkipIf(after == nil || after == before, "the audio output stopped rendering (a stalled virtual device on CI)")
        XCTFail("\(what): the output is running, but \(busy) keys were never rendered")
    }

    func testALongerIOCycleNeitherBlocksNorSilencesTheEngine() throws {
        let engine = SoundEngine()
        engine.volume = 0
        engine.load(pack: try XCTUnwrap(Self.packs.first { $0.id == "cream" }))
        do { try engine.start() } catch { throw XCTSkip("no audio output (CI)") }
        defer { engine.stop() }
        // A regression blocks for 5 s per player and per key: stop at the first.
        continueAfterFailure = false

        XCTAssertTrue(engine.playKey(keyClass: .row2, up: false, x: 0.5))
        try XCTSkipIf(!voicesFree(engine), "the audio output isn't rendering (a stalled virtual device on CI)")

        // The cycle grows under the running engine. Only this process's I/O
        // changes; the device keeps serving other apps at their own sizes.
        let unit = try XCTUnwrap(engine.outputUnit)
        let before = ioCycle(unit)
        var frames = Self.longerCycle
        let size = UInt32(MemoryLayout<UInt32>.size)
        let err = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, size)
        try XCTSkipIf(err != noErr || before >= Self.longerCycle || ioCycle(unit) != Self.longerCycle,
                      "the output doesn't take a longer I/O cycle (\(before) to \(ioCycle(unit)) frames, error \(err))")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        playKeys(on: engine, "longer cycle")
        try assertRendered(engine, "longer cycle")

        // From here on the cycle grows again each time the output starts,
        // after the engine has prepared for the short cycle it asked for:
        // the device that changes mode right after a restart.
        let context = UnsafeMutableRawPointer(bitPattern: UInt(Self.longerCycle))
        XCTAssertEqual(AudioUnitAddPropertyListener(unit, kAudioOutputUnitProperty_IsRunning, lengthenCycleOnStart, context), noErr)
        defer { AudioUnitRemovePropertyListenerWithUserData(unit, kAudioOutputUnitProperty_IsRunning, lengthenCycleOnStart, context) }

        // Switching spatial audio restarts the engine and every player.
        let on = seconds { engine.spatial = true }
        XCTAssertLessThan(on, Self.longestRestart, "switching spatial audio on blocked the main thread")
        try XCTSkipIf(ioCycle(unit) != Self.longerCycle, "the cycle didn't grow at the restart")
        playKeys(on: engine, "spatial")
        try assertRendered(engine, "spatial")

        let off = seconds { engine.spatial = false }
        XCTAssertLessThan(off, Self.longestRestart, "switching spatial audio off blocked the main thread")
        try XCTSkipIf(ioCycle(unit) != Self.longerCycle, "the cycle didn't grow at the restart")
        playKeys(on: engine, "spatial off again")
        try assertRendered(engine, "spatial off again")
    }

    /// Puts the output's render size back to the short cycle just before
    /// prepare(), as the late reset does, the first `times` times.
    private func resetRenderSize(of engine: SoundEngine, times: Int) {
        var left = times
        engine.beforePrepare = { [unowned engine] in
            guard left > 0, let unit = engine.outputUnit else { return }
            left -= 1
            var frames: UInt32 = 128
            let size = UInt32(MemoryLayout<UInt32>.size)
            XCTAssertEqual(AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                                kAudioUnitScope_Global, 0, &frames, size), noErr)
        }
    }

    /// Asking for the short cycle resets the output's render size, and with
    /// other engines running in the process that reset can land after the
    /// render size was set. The graph then came out of prepare() sized for
    /// 128 frames, about once in 30 restarts, and rendered nothing once the
    /// cycle grew: the "keys were never rendered" the test above failed
    /// with now and then, in a full run only.
    func testAGraphPreparedForTheShortCycleIsPreparedAgain() throws {
        let engine = SoundEngine()
        engine.volume = 0
        engine.load(pack: try XCTUnwrap(Self.packs.first { $0.id == "cream" }))
        resetRenderSize(of: engine, times: 1)
        do { try engine.start() } catch { throw XCTSkip("no audio output (CI)") }
        defer { engine.stop() }
        XCTAssertEqual(engine.preparedShort, 1)
        XCTAssertGreaterThanOrEqual(engine.preparedFrames, SoundEngine.maxRenderFrames)

        // And so a cycle that grows afterwards is still rendered.
        XCTAssertTrue(engine.playKey(keyClass: .row2, up: false, x: 0.5))
        try XCTSkipIf(!voicesFree(engine), "the audio output isn't rendering (a stalled virtual device on CI)")
        let unit = try XCTUnwrap(engine.outputUnit)
        let before = ioCycle(unit)
        var frames = Self.longerCycle
        let err = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0,
                                       &frames, UInt32(MemoryLayout<UInt32>.size))
        try XCTSkipIf(err != noErr || before >= Self.longerCycle || ioCycle(unit) != Self.longerCycle,
                      "the output doesn't take a longer I/O cycle (\(before) to \(ioCycle(unit)) frames, error \(err))")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        playKeys(on: engine, "longer cycle")
        try assertRendered(engine, "longer cycle")

        // A restart is checked the same way.
        resetRenderSize(of: engine, times: 1)
        engine.spatial = true
        XCTAssertEqual(engine.preparedShort, 2)
        XCTAssertGreaterThanOrEqual(engine.preparedFrames, SoundEngine.maxRenderFrames)
    }

    /// A render size that won't stay set is given up on after three tries,
    /// and the engine starts with the graph it has.
    func testARenderSizeThatWontStayIsGivenUpOn() throws {
        let engine = SoundEngine()
        engine.volume = 0
        resetRenderSize(of: engine, times: .max)
        do { try engine.start() } catch { throw XCTSkip("no audio output (CI)") }
        defer { engine.stop() }
        XCTAssertEqual(engine.preparedShort, 3)
        XCTAssertLessThan(engine.preparedFrames, SoundEngine.maxRenderFrames)
    }
}

/// Lengthens the I/O cycle to the frame count passed as its context the
/// moment the output starts. That is told on the thread that starts the
/// engine, from inside engine.start(), and there the cycle is lengthened.
/// The output also tells of its running from its own I/O thread, and a
/// call into the unit from there waits for a lock that a stop() on the main
/// thread holds while it waits for that very thread: the test then never
/// ended. Nothing is asked of the unit from any thread but the main one.
private let lengthenCycleOnStart: AudioUnitPropertyListenerProc = { context, unit, _, _, _ in
    guard Thread.isMainThread else { return }
    var size = UInt32(MemoryLayout<UInt32>.size)
    var running: UInt32 = 0
    AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size)
    var now: UInt32 = 0
    AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &now, &size)
    var frames = UInt32(UInt(bitPattern: context))
    guard running != 0, now != frames else { return }
    AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, size)
}
