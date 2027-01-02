import AVFoundation
import XCTest
@testable import Thockbox

/// What the engine does when the Mac sleeps and wakes, when its output
/// changes under it, and when it stops rendering: by what it then plays,
/// on the real graph rendered in memory. No sound device is needed, so
/// these run everywhere, and nothing is heard.
///
/// None of the three can be made to happen on cue, so each test says it
/// happened, the way the system's notification would.
final class SleepWakeTests: XCTestCase {
    private static let sounds = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds")

    /// An engine rendering in memory with Cream loaded, every press the
    /// same recording at the same pitch, from the middle.
    private func engine() throws -> SoundEngine {
        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.volume = 1
        engine.pitchVariationCents = 0
        engine.stereoSpread = 0
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: Self.sounds).first { $0.id == "cream" }))
        try engine.start()
        return engine
    }

    /// A sound's end is reported on the main queue, a moment after the
    /// render that ended it and from another thread. Once a fifth of a
    /// second has been rendered every key's sound is over, so its voice
    /// is waited for: a busy Mac takes its time to say so.
    private func settle(_ engine: SoundEngine, rendered: Bool) {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            CFRunLoopRunInMode(.defaultMode, 0.001, false)
        } while rendered && engine.busyVoiceCount > 0 && Date() < deadline
    }

    /// The loudest sample of a fifth of a second, in decibels; nil for silence.
    private func heard(_ engine: SoundEngine) throws -> Float? {
        let out = try engine.renderSound(frames: 9_600)
        settle(engine, rendered: !out.left.isEmpty)
        let peak = zip(out.left, out.right).reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
        return peak > 0 ? 20 * log10(peak) : nil
    }

    /// A key press, and how loud it came out; nil if it was refused or silent.
    private func press(_ engine: SoundEngine) throws -> Float? {
        guard engine.playKey(keyClass: .space, up: false, x: 0.5) else { return nil }
        return try heard(engine)
    }

    /// Keys play after a sleep as they did before it, on every voice.
    /// Nothing plays while the Mac sleeps, and the engine isn't started
    /// for a key that arrives then (the keys of the shortcut that put it
    /// to sleep are let go a moment later).
    func testKeysPlayAfterASleepAsTheyDidBefore() throws {
        let engine = try engine()
        defer { engine.stop() }
        let before = try XCTUnwrap(press(engine))

        engine.systemWillSleep()
        XCTAssertFalse(engine.isRunning)
        XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5), "asleep")
        XCTAssertFalse(engine.isRunning, "a key doesn't start it while the Mac sleeps")
        XCTAssertEqual(engine.revivals, 0)

        engine.systemDidWake()
        XCTAssertTrue(engine.isRunning)
        for voice in 0..<9 {
            XCTAssertEqual(try XCTUnwrap(press(engine), "key \(voice) after waking"), before, accuracy: 0.5)
        }
        XCTAssertEqual(engine.busyVoiceCount, 0)
    }

    /// Sounds cut off by a sleep don't keep their voices: every voice is
    /// free again after waking, for the next burst.
    func testSoundsCutOffBySleepFreeTheirVoices() throws {
        let engine = try engine()
        defer { engine.stop() }
        for _ in 0..<8 { XCTAssertTrue(engine.playKey(keyClass: .space, up: false, x: 0.5)) }
        XCTAssertEqual(engine.busyVoiceCount, 8)

        engine.systemWillSleep()
        engine.systemDidWake()
        _ = try heard(engine)
        XCTAssertEqual(engine.busyVoiceCount, 0)
        XCTAssertNotNil(try press(engine))
    }

    /// An engine paused for want of typing, then a sleep: it runs again
    /// after waking, and the next key plays.
    func testAPausedEngineRunsAgainAfterASleep() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
        try XCTSkipIf(!engine.isIdlePaused, "this engine doesn't pause")

        engine.systemWillSleep()
        XCTAssertFalse(engine.isIdlePaused, "stopped, not paused")
        engine.systemDidWake()
        XCTAssertTrue(engine.isRunning)
        XCTAssertNotNil(try press(engine))
    }

    // MARK: - The display asleep

    /// An engine on Bluetooth headphones, as their latency says, by a
    /// display that sleeps when the test says so.
    private func engineOnBluetooth(asleep: @escaping () -> Bool) throws -> SoundEngine {
        let engine = try engine()
        engine.latencyInstead = 0.2
        engine.displayIsAsleep = asleep
        engine.displayLook = 0.01
        return engine
    }

    /// As the engine's look every 10 s, once 30 s have gone by without a sound.
    private func lookWhenIdle(_ engine: SoundEngine) {
        engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
    }

    /// Time for a paused engine to look at the display, several times over.
    private func letItLook() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    /// On Bluetooth the engine keeps running between keys, which also keeps
    /// the Mac from going to sleep by itself. So it pauses while the
    /// display is asleep, and is back before the next key.
    func testOnBluetoothItPausesOnlyWhileTheDisplayIsAsleep() throws {
        var asleep = false
        let engine = try engineOnBluetooth { asleep }
        defer { engine.stop() }
        let before = try XCTUnwrap(press(engine))
        lookWhenIdle(engine)
        XCTAssertTrue(engine.isRunning, "someone may type")

        asleep = true
        engine.pauseIfIdle(now: Date().addingTimeInterval(5))
        XCTAssertTrue(engine.isRunning, "a key was pressed just now")
        lookWhenIdle(engine)
        XCTAssertTrue(engine.isIdlePaused)
        letItLook()
        XCTAssertFalse(engine.isRunning, "nothing keeps the Mac awake")

        // The output changing starts the engine, until the next look.
        engine.outputConfigurationChanged()
        XCTAssertTrue(engine.isRunning)
        lookWhenIdle(engine)
        XCTAssertFalse(engine.isRunning)

        asleep = false
        letItLook()
        XCTAssertTrue(engine.isRunning, "before anyone types")
        XCTAssertFalse(engine.isIdlePaused)
        lookWhenIdle(engine)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(try XCTUnwrap(press(engine)), before, accuracy: 0.5)
    }

    /// A key starts it there and then, whatever the display says, and ends
    /// the looking.
    func testAKeyStartsItWhateverTheDisplaySays() throws {
        var looks = 0
        let engine = try engineOnBluetooth { looks += 1; return true }
        defer { engine.stop() }
        let before = try XCTUnwrap(press(engine))
        lookWhenIdle(engine)
        letItLook()
        XCTAssertFalse(engine.isRunning)
        XCTAssertGreaterThan(looks, 2)
        XCTAssertEqual(try XCTUnwrap(press(engine)), before, accuracy: 0.5)
        XCTAssertTrue(engine.isRunning)
        looks = 0
        letItLook()
        XCTAssertEqual(looks, 0)
    }

    /// The Mac's own output doesn't fade in: it pauses whether or not the
    /// display is asleep, waits for a key, and nothing looks at the display.
    func testOnTheMacsOwnOutputOnlyAKeyStartsItAgain() throws {
        var looks = 0
        let engine = try engineOnBluetooth { looks += 1; return false }
        defer { engine.stop() }
        engine.latencyInstead = 0.01
        lookWhenIdle(engine)
        XCTAssertTrue(engine.isIdlePaused)
        letItLook()
        XCTAssertFalse(engine.isRunning, "nobody has typed")
        XCTAssertEqual(looks, 0)
        XCTAssertNotNil(try press(engine))
    }

    /// The display waking starts only an engine that is paused: not one
    /// that was turned off meanwhile, or is asleep with the Mac.
    func testTheDisplayWakingLeavesAStoppedEngineAlone() throws {
        for stop in [{ $0.stop() }, { $0.systemWillSleep() }] as [(SoundEngine) -> Void] {
            var asleep = true
            let engine = try engineOnBluetooth { asleep }
            defer { engine.stop() }
            lookWhenIdle(engine)
            XCTAssertTrue(engine.isIdlePaused)
            stop(engine)
            asleep = false
            letItLook()
            XCTAssertFalse(engine.isRunning)
        }
    }

    /// Sounds can come back while the Mac sleeps: a mute ends as the lid
    /// closes (the music stops, a call lets go of the microphone). The
    /// engine is started there and then, as it is whenever sounds come
    /// back, and so was running at the wake: it was taken for one that
    /// needed nothing, and went on as it was, on a device that may not be
    /// there by morning. It's started afresh, as one that was running
    /// when sleep came is.
    func testAnEngineStartedDuringASleepIsStartedAfreshOnWaking() throws {
        let engine = try engine()
        defer { engine.stop() }
        let before = try XCTUnwrap(press(engine))
        engine.stop()

        engine.systemWillSleep()
        try engine.start()
        var restarts = engine.restarts
        engine.systemDidWake()
        XCTAssertEqual(engine.restarts - restarts, 1, "started afresh")
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(try XCTUnwrap(press(engine)), before, accuracy: 0.5)

        // Once: a wake that follows no sleep leaves a running engine alone.
        restarts = engine.restarts
        engine.systemDidWake()
        XCTAssertEqual(engine.restarts - restarts, 0)
        // Nor does it one that sounds coming back started while awake.
        engine.stop()
        try engine.start()
        restarts = engine.restarts
        engine.systemDidWake()
        XCTAssertEqual(engine.restarts - restarts, 0)

        // And one turned off again before waking stays off.
        engine.systemWillSleep()
        try engine.start()
        engine.stop()
        engine.systemDidWake()
        XCTAssertFalse(engine.isRunning)

        // Sounds turned off and on start it even while it's taken to be
        // asleep: that's what is left to do if a wake is ever missed.
        engine.systemWillSleep()
        try engine.start()
        XCTAssertTrue(engine.isRunning)
        XCTAssertNotNil(try press(engine))
    }

    /// Stopped on purpose (sounds off, a mute) stays stopped through a
    /// sleep, a wake and a changed output, and starts when asked.
    func testAnEngineStoppedOnPurposeStaysStopped() throws {
        let engine = try engine()
        engine.stop()
        engine.systemWillSleep()
        engine.outputConfigurationChanged()
        engine.systemDidWake()
        engine.outputConfigurationChanged()
        XCTAssertFalse(engine.isRunning)
        XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5))
        XCTAssertEqual(engine.revivals, 0)

        try engine.start()
        defer { engine.stop() }
        XCTAssertNotNil(try press(engine))
    }

    /// The output changes while the Mac sleeps (a display with speakers
    /// going dark, headphones dropping their connection): the engine
    /// waits for the wake, and then plays.
    func testAChangedOutputDuringSleepWaitsForTheWake() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.systemWillSleep()
        engine.outputConfigurationChanged()
        XCTAssertFalse(engine.isRunning)
        engine.systemDidWake()
        XCTAssertNotNil(try press(engine))
    }

    /// A key that arrives during a sleep doesn't count as a try at
    /// starting the engine: the first key that finds it stopped after the
    /// wake starts it, with no few seconds' wait.
    func testAKeyDuringSleepDoesntUseUpTheNextTry() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.uptime = { 1_000 }
        engine.systemWillSleep()
        XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5))
        engine.systemDidWake()

        engine.stopUnderneath()
        XCTAssertNotNil(try press(engine), "the key that found it stopped plays")
        XCTAssertEqual(engine.revivals, 1)
    }

    /// The output changes under a running engine (headphones plugged in,
    /// another sample rate): keys play afterwards as before, on every
    /// voice, and the sounds it cut off free their voices.
    func testKeysPlayAfterTheOutputChanges() throws {
        let engine = try engine()
        defer { engine.stop() }
        let before = try XCTUnwrap(press(engine))
        for round in 0..<3 {
            for _ in 0..<4 { XCTAssertTrue(engine.playKey(keyClass: .space, up: false, x: 0.5)) }
            engine.outputConfigurationChanged()
            XCTAssertTrue(engine.isRunning)
            _ = try heard(engine)
            XCTAssertEqual(engine.busyVoiceCount, 0, "round \(round)")
            for voice in 0..<9 {
                XCTAssertEqual(try XCTUnwrap(press(engine), "round \(round), key \(voice)"), before, accuracy: 0.5)
            }
        }
    }

    /// The same in spatial mode, whose voices are others.
    func testSpatialKeysPlayAfterASleepAndAChangedOutput() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.spatial = true
        XCTAssertNotNil(try press(engine))
        engine.systemWillSleep()
        engine.systemDidWake()
        for voice in 0..<9 { XCTAssertNotNil(try press(engine), "key \(voice) after waking") }
        engine.outputConfigurationChanged()
        for voice in 0..<9 { XCTAssertNotNil(try press(engine), "key \(voice) after the output changed") }
        XCTAssertEqual(engine.busyVoiceCount, 0)
    }

    /// An engine that says it's running while its voices render nothing
    /// is started again by the watchdog: three times in a row at most,
    /// and from the beginning once the voices have rendered again.
    func testAnEngineThatStopsRenderingIsStartedAgain() throws {
        let engine = try engine()
        defer { engine.stop() }
        XCTAssertNotNil(try press(engine))

        // Nothing is rendered between these looks, as when a device stalls.
        var now: TimeInterval = 100
        engine.restartIfStalled(uptime: now)
        for expected in [1, 2, 3, 3, 3] {
            now += 10
            engine.restartIfStalled(uptime: now)
            XCTAssertEqual(engine.stallRestarts, expected)
            XCTAssertTrue(engine.isRunning)
            // The first look after a restart only notes where the voices are.
            now += 10
            engine.restartIfStalled(uptime: now)
        }

        XCTAssertNotNil(try press(engine), "and it plays, once it renders")
        now += 10
        engine.restartIfStalled(uptime: now)
        XCTAssertEqual(engine.stallRestarts, 0, "rendering again: it starts counting afresh")
    }

    /// Exhausted stall retries reset on sleep/wake, stop/start, and output
    /// device changes so stall recovery isn't permanently disabled.
    func testStallRestartsResetAfterSleepWakeStopAndDeviceChange() throws {
        let engine = try engine()
        defer { engine.stop() }
        var now: TimeInterval = 100
        engine.restartIfStalled(uptime: now)
        for _ in 0..<3 {
            now += 10
            engine.restartIfStalled(uptime: now)
            now += 10
            engine.restartIfStalled(uptime: now)
        }
        XCTAssertEqual(engine.stallRestarts, 3)

        engine.systemWillSleep()
        XCTAssertEqual(engine.stallRestarts, 0)
        engine.systemDidWake()
        now += 10
        engine.restartIfStalled(uptime: now)
        now += 10
        engine.restartIfStalled(uptime: now)
        XCTAssertEqual(engine.stallRestarts, 1, "recovers again after wake")

        engine.setOutputDevice(nil)
        XCTAssertEqual(engine.stallRestarts, 0, "recovers again after device change")

        engine.stop()
        XCTAssertEqual(engine.stallRestarts, 0, "recovers again after stop")
    }

    /// Multi-channel interfaces (>2 channels) are clamped to stereo and
    /// zero-channel / zero-rate formats are skipped instead of throwing an
    /// Objective-C exception in AVAudioEngine.connect.
    func testOutputConnectionFormatClampsMultiChannelAndSkipsEmpty() throws {
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        XCTAssertEqual(SoundEngine.outputConnectionFormat(for: mono)?.channelCount, 1)

        let stereo = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 96_000, channels: 2))
        let stereoOut = try XCTUnwrap(SoundEngine.outputConnectionFormat(for: stereo))
        XCTAssertEqual(stereoOut.channelCount, 2)
        XCTAssertEqual(stereoOut.sampleRate, 96_000)

        let layout16 = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 16))
        let sixteen = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout16)
        let clamped = try XCTUnwrap(SoundEngine.outputConnectionFormat(for: sixteen))
        XCTAssertEqual(clamped.channelCount, 2)
        XCTAssertEqual(clamped.sampleRate, 48_000)

        var zeroStream = AudioStreamBasicDescription()
        let empty = AVAudioFormat(streamDescription: &zeroStream)
        if let empty {
            XCTAssertNil(SoundEngine.outputConnectionFormat(for: empty))
        }
    }

    /// A direct start() failure schedules the exponential backoff retry so
    /// unmuting mid-Bluetooth transition recovers without waiting for a key.
    func testDirectStartFailureSchedulesRetry() throws {
        struct Transient: Error {}
        let engine = try engine()
        defer { engine.stop() }
        engine.stop()
        engine.retryDelay = 0.01
        var failures = 1
        engine.startFailure = {
            guard failures > 0 else { return nil }
            failures -= 1
            return Transient()
        }
        XCTAssertThrowsError(try engine.start())
        engine.scheduleStartRetry()
        let deadline = Date().addingTimeInterval(2)
        while !engine.isRunning, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(engine.isRunning, "recovered automatically after retry")
    }

    /// Two looks close together (two timer fires after the main thread
    /// was busy) aren't a stall.
    func testTwoLooksCloseTogetherArentAStall() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.restartIfStalled(uptime: 100)
        engine.restartIfStalled(uptime: 101)
        XCTAssertEqual(engine.stallRestarts, 0)
    }

    /// The watchdog leaves a sleeping Mac's engine alone.
    func testTheWatchdogDoesNothingWhileTheMacSleeps() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.restartIfStalled(uptime: 100)
        engine.systemWillSleep()
        engine.restartIfStalled(uptime: 110)
        engine.restartIfStalled(uptime: 120)
        XCTAssertEqual(engine.stallRestarts, 0)
        XCTAssertFalse(engine.isRunning)
    }

    /// A mouse click or a scroll tick finds a stopped engine as a key does,
    /// and starts it as a key does. Only keys did: with the mouse alone in
    /// use, clicks and scrolling stayed silent until something was typed.
    /// No more often than keys do, and the two count together.
    func testAClickStartsAStoppedEngineAgainAsAKeyDoes() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.loadExtras(from: Self.sounds.appendingPathComponent("_extras"))
        var now: TimeInterval = 1_000
        engine.uptime = { now }

        engine.stopUnderneath()
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.revivals, 1)
        XCTAssertNotNil(try heard(engine), "and the click that found it stopped is heard")
        engine.playExtra(named: "click_up", gain: 0.7)
        XCTAssertEqual(engine.revivals, 1, "running again: nothing more to do")
        XCTAssertNotNil(try heard(engine))

        engine.stopUnderneath()
        now += SoundEngine.revivalInterval - 1
        engine.playExtra(named: "click_up", gain: 0.3)
        XCTAssertFalse(engine.isRunning, "too soon after the last try")
        XCTAssertNil(try press(engine), "for a key as well")
        XCTAssertEqual(engine.revivals, 1)
        now += 1
        engine.playExtra(named: "click_up", gain: 0.3)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.revivals, 2)
        XCTAssertNotNil(try heard(engine))

        // A key's try counts against a click's.
        engine.stopUnderneath()
        now += SoundEngine.revivalInterval
        XCTAssertNotNil(try press(engine))
        XCTAssertEqual(engine.revivals, 3)
        engine.stopUnderneath()
        now += 1
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.revivals, 3)

        // A sound there isn't starts nothing.
        now += 100
        engine.playExtra(named: "no such sound")
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.revivals, 3)

        // Nor does a click while the Mac sleeps, or with sounds off.
        engine.systemWillSleep()
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertFalse(engine.isRunning)
        engine.systemDidWake()
        XCTAssertTrue(engine.isRunning)
        engine.stop()
        now += 100
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.revivals, 3)
    }

    /// An engine started during a sleep runs through it, and nothing is
    /// rendered then. The check for a stall counted each look as a try,
    /// though no restart is made while the Mac sleeps: its three were gone
    /// before the wake, and a stall after it was left as it was.
    func testTheWatchdogKeepsItsTriesForAfterTheWake() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.stop()
        engine.systemWillSleep()
        try engine.start()
        for now in stride(from: 100.0, through: 140, by: 10) { engine.restartIfStalled(uptime: now) }
        XCTAssertEqual(engine.stallRestarts, 0, "no tries are spent on a sleeping Mac")
        engine.systemDidWake()
        let restarts = engine.restarts
        engine.restartIfStalled(uptime: 200)
        engine.restartIfStalled(uptime: 210)
        XCTAssertEqual(engine.restarts - restarts, 1, "nothing rendered since the wake: started again")
        XCTAssertNotNil(try press(engine))
    }

    /// Turning sounds off and on is what's left if a wake is ever missed,
    /// and sound can have been sent elsewhere while they were off: the
    /// engine is pointed there next. That stopped it, and the restart that
    /// follows wasn't made on a Mac taken to be asleep, so the first off
    /// and on left silence.
    func testAnEnginePointedElsewhereWhileTakenToBeAsleepKeepsPlaying() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.stop()
        engine.systemWillSleep()
        try engine.start()
        let restarts = engine.restarts
        engine.setOutputDevice(nil)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.restarts - restarts, 1)
        XCTAssertNotNil(try press(engine))

        // One the sleep stopped stays stopped until the wake, as before.
        let asleep = try self.engine()
        defer { asleep.stop() }
        asleep.systemWillSleep()
        asleep.setOutputDevice(nil)
        XCTAssertFalse(asleep.isRunning)
        asleep.systemDidWake()
        XCTAssertTrue(asleep.isRunning)
        XCTAssertNotNil(try press(asleep))
    }

    private struct NotReady: Error {}

    /// Lets what waits on the main queue run, until `done` or for five
    /// seconds.
    private func wait(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
    }

    /// An engine sounds were turned off and on for while the Mac is taken
    /// to be asleep, as after a missed wake.
    private func engineStartedAsleep() throws -> SoundEngine {
        let engine = try engine()
        engine.stop()
        engine.systemWillSleep()
        try engine.start()
        return engine
    }

    /// Turning sounds off and on is what's left if a wake is ever missed.
    /// The engine it started was then looked after by halves: one whose
    /// start had failed wasn't started when pointed at where sound goes
    /// now, a restart that failed wasn't tried again, and one that stopped
    /// by itself stayed stopped for the output changing and for keys, each
    /// until sounds were turned off and on once more. From that start on
    /// it's kept going as on a Mac that's awake.
    func testAnEngineStartedWhileTakenToBeAsleepIsKeptGoing() throws {
        // The start failed (the device it was on had left), and it's
        // pointed at where sound goes now.
        let failed = try engine()
        defer { failed.stop() }
        failed.stop()
        failed.systemWillSleep()
        var failures = 1
        let failing: () -> Error? = {
            guard failures > 0 else { return nil }
            failures -= 1
            return NotReady()
        }
        failed.startFailure = failing
        XCTAssertThrowsError(try failed.start())
        failed.setOutputDevice(nil)
        XCTAssertTrue(failed.isRunning, "pointed elsewhere after a start that failed")
        XCTAssertNotNil(try press(failed))

        // Pointed elsewhere, and what it's pointed at isn't ready at once.
        let retried = try engineStartedAsleep()
        defer { retried.stop() }
        retried.retryDelay = 0.01
        failures = 1
        retried.startFailure = failing
        retried.setOutputDevice(nil)
        XCTAssertFalse(retried.isRunning)
        wait { retried.isRunning }
        XCTAssertTrue(retried.isRunning, "tried again")
        XCTAssertNotNil(try press(retried))

        // It stopped by itself: the output changing starts it, and so does
        // a key or a click, as often as on a Mac that's awake.
        let engine = try engineStartedAsleep()
        defer { engine.stop() }
        engine.loadExtras(from: Self.sounds.appendingPathComponent("_extras"))
        var now: TimeInterval = 1_000
        engine.uptime = { now }
        engine.stopUnderneath()
        engine.outputConfigurationChanged()
        XCTAssertTrue(engine.isRunning, "the output changed")
        XCTAssertNotNil(try press(engine))
        engine.stopUnderneath()
        XCTAssertNotNil(try press(engine), "a key found it stopped")
        XCTAssertEqual(engine.revivals, 1)
        engine.stopUnderneath()
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertFalse(engine.isRunning, "too soon after the last try")
        now += SoundEngine.revivalInterval
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertTrue(engine.isRunning, "a click found it stopped")
        XCTAssertEqual(engine.revivals, 2)

        // Until the Mac goes to sleep again: nothing starts it then.
        engine.systemWillSleep()
        now += 100
        engine.setOutputDevice(nil)
        engine.outputConfigurationChanged()
        XCTAssertNil(try press(engine))
        XCTAssertFalse(engine.isRunning, "a sleep after the one it was started in")
        XCTAssertEqual(engine.revivals, 2)
        engine.systemDidWake()
        XCTAssertTrue(engine.isRunning)
        XCTAssertNotNil(try press(engine))

        // Nor once sounds are turned off again.
        let off = try engineStartedAsleep()
        off.stop()
        off.outputConfigurationChanged()
        XCTAssertFalse(off.playKey(keyClass: .space, up: false, x: 0.5))
        XCTAssertFalse(off.isRunning)
        off.setOutputDevice(nil)
        XCTAssertFalse(off.isRunning, "pointed elsewhere with sounds off")
    }

    /// The same for one that had paused for want of typing: pointed
    /// elsewhere, it was left stopped and still taken to be paused, so the
    /// next key resumed it without getting its voices playing.
    func testAPausedEngineStartedWhileTakenToBeAsleepIsKeptGoing() throws {
        let engine = try engineStartedAsleep()
        defer { engine.stop() }
        engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
        try XCTSkipIf(!engine.isIdlePaused, "this engine doesn't pause")
        let restarts = engine.restarts
        engine.setOutputDevice(nil)
        XCTAssertEqual(engine.restarts - restarts, 1)
        XCTAssertFalse(engine.isIdlePaused)
        XCTAssertTrue(engine.isRunning)
        XCTAssertNotNil(try press(engine))
    }

    /// A device that won't start is given up for the Mac's own after six
    /// tries. Not while the Mac sleeps: what doesn't answer then may only
    /// be asleep too, and waking tries it again. A key does as well, if
    /// the Mac is only taken to be asleep.
    func testADeviceThatWontStartIsntGivenUpWhileTheMacSleeps() throws {
        for asleep in [false, true] {
            let engine = asleep ? try engineStartedAsleep() : try self.engine()
            defer { engine.stop() }
            engine.retryDelay = 0.001
            engine.uptime = { 1_000 }
            var fallbacks = 0
            engine.onFallbackToDefault = { fallbacks += 1 }
            var tries = 0
            var ready = false
            engine.startFailure = {
                guard !ready else { return nil }
                tries += 1
                return NotReady()
            }
            engine.setOutputDevice(42)
            // Six tries on the device; awake, six more on the Mac's own.
            let expected = asleep ? 6 : 12
            wait { tries >= expected }
            for _ in 0..<50 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
            XCTAssertEqual(tries, expected, asleep ? "asleep" : "awake")
            XCTAssertEqual(fallbacks, asleep ? 0 : 1)
            XCTAssertEqual(engine.outputDeviceID, asleep ? 42 : nil)
            XCTAssertFalse(engine.isRunning)

            ready = true
            XCTAssertNotNil(try press(engine), "a key finds it stopped and starts it")
            XCTAssertEqual(engine.outputDeviceID, asleep ? 42 : nil)
        }
    }

    /// A click on an engine paused for want of typing resumes it, as a key
    /// does. That isn't one found stopped: nothing is started again, and
    /// no try is used up.
    func testAClickResumesAPausedEngine() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.loadExtras(from: Self.sounds.appendingPathComponent("_extras"))
        engine.pauseIfIdle(now: Date().addingTimeInterval(SoundEngine.idlePauseDelay + 1))
        try XCTSkipIf(!engine.isIdlePaused, "this engine doesn't pause")
        let restarts = engine.restarts
        engine.playExtra(named: "click_down", gain: 0.9)
        XCTAssertFalse(engine.isIdlePaused)
        XCTAssertEqual(engine.revivals, 0)
        XCTAssertEqual(engine.restarts, restarts)
        XCTAssertNotNil(try heard(engine))
    }

    /// Tries at starting on a picked device that failed before or during
    /// a sleep were counted on after the wake: with five of them made (the
    /// device was going away as the lid closed), the first try on waking
    /// was the sixth, and the engine went over to the Mac's own output at
    /// once, though the device was there again. Settings still named the
    /// device. A sleep and a wake each start the count afresh.
    func testTriesSpentBeforeTheWakeArentCountedAfterIt() throws {
        for asleep in [true, false] {
            let engine = asleep ? try engineStartedAsleep() : try self.engine()
            defer { engine.stop() }
            engine.retryDelay = 3_600
            var fallbacks = 0
            engine.onFallbackToDefault = { fallbacks += 1 }
            var tries = 0
            engine.startFailure = {
                tries += 1
                return NotReady()
            }
            engine.setOutputDevice(42)
            for _ in 0..<4 { engine.outputConfigurationChanged() }
            XCTAssertEqual(tries, 5)
            if !asleep { engine.systemWillSleep() }
            engine.systemDidWake()
            XCTAssertEqual(tries, 6, "tried on waking")
            XCTAssertEqual(fallbacks, 0, asleep ? "tries made asleep" : "tries made before the sleep")
            XCTAssertEqual(engine.outputDeviceID, 42)

            // And given up after six of its own, as ever: not before.
            for _ in 0..<4 { engine.outputConfigurationChanged() }
            XCTAssertEqual(tries, 10)
            XCTAssertEqual(fallbacks, 0, "given up before its six tries")
            engine.outputConfigurationChanged()
            XCTAssertEqual(fallbacks, 1)
            XCTAssertNil(engine.outputDeviceID)
            XCTAssertEqual(tries, 12, "the sixth on the device, and one on the Mac's own")
        }
    }

    /// Going to sleep starts the count afresh as waking does. Five tries
    /// that failed before a sleep were still counted in it: an engine
    /// started during the sleep (sounds turned off and on, as after a
    /// missed wake) had one try where it has six, and was then left
    /// stopped until a key found it.
    func testTriesSpentBeforeASleepArentCountedDuringIt() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.retryDelay = 3_600
        var fallbacks = 0
        engine.onFallbackToDefault = { fallbacks += 1 }
        var tries = 0
        engine.startFailure = {
            tries += 1
            return NotReady()
        }
        engine.setOutputDevice(42)
        for _ in 0..<4 { engine.outputConfigurationChanged() }
        XCTAssertEqual(tries, 5)
        engine.systemWillSleep()
        engine.retryDelay = 0.001
        XCTAssertThrowsError(try engine.start())
        engine.outputConfigurationChanged()
        wait { tries >= 12 }
        for _ in 0..<50 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
        XCTAssertEqual(tries, 12, "five before the sleep, the start during it, and six after")
        XCTAssertEqual(fallbacks, 0)
        XCTAssertEqual(engine.outputDeviceID, 42)
    }

    /// Turning sounds off ends the tries at a start, and their count. A
    /// try left waiting was made all the same once sounds were back, and
    /// stopped and started an engine that was running; and the count went
    /// on from where it was, so the next start to fail could be taken for
    /// the last, and the engine went over to the Mac's own output with
    /// the picked device named in Settings.
    func testTurningSoundsOffEndsTheTriesAtAStart() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.retryDelay = 0.01
        var failing = true
        engine.startFailure = { failing ? NotReady() : nil }
        engine.outputConfigurationChanged()
        XCTAssertFalse(engine.isRunning, "and another try is waiting")
        engine.stop()
        failing = false
        try engine.start()
        let restarts = engine.restarts
        for _ in 0..<60 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
        XCTAssertEqual(engine.restarts, restarts, "the try left waiting was made on a running engine")
        XCTAssertTrue(engine.isRunning)
        XCTAssertNotNil(try press(engine))

        let counted = try self.engine()
        defer { counted.stop() }
        counted.retryDelay = 3_600
        var fallbacks = 0
        counted.onFallbackToDefault = { fallbacks += 1 }
        var tries = 0, ready = false
        counted.startFailure = {
            guard !ready else { return nil }
            tries += 1
            return NotReady()
        }
        counted.setOutputDevice(42)
        for _ in 0..<4 { counted.outputConfigurationChanged() }
        XCTAssertEqual(tries, 5)
        counted.stop()
        ready = true
        try counted.start()
        ready = false
        for _ in 0..<5 { counted.outputConfigurationChanged() }
        XCTAssertEqual(tries, 10)
        XCTAssertEqual(fallbacks, 0, "tries made before sounds were turned off were counted")
        XCTAssertEqual(counted.outputDeviceID, 42)
        counted.outputConfigurationChanged()
        XCTAssertEqual(fallbacks, 1, "six since")
        XCTAssertNil(counted.outputDeviceID)
    }

    /// A device the engine is pointed at has six tries of its own. One
    /// picked after five had failed on another had the sixth and no more.
    func testADeviceTheEngineIsPointedAtHasItsOwnTries() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.retryDelay = 3_600
        var fallbacks = 0
        engine.onFallbackToDefault = { fallbacks += 1 }
        var tries = 0
        engine.startFailure = {
            tries += 1
            return NotReady()
        }
        engine.setOutputDevice(42)
        for _ in 0..<4 { engine.outputConfigurationChanged() }
        XCTAssertEqual(tries, 5)
        engine.setOutputDevice(43)
        XCTAssertEqual(tries, 6)
        XCTAssertEqual(fallbacks, 0)
        XCTAssertEqual(engine.outputDeviceID, 43)
        for _ in 0..<4 { engine.outputConfigurationChanged() }
        XCTAssertEqual(fallbacks, 0, "43 was given up before its six tries")
        XCTAssertEqual(engine.outputDeviceID, 43)
        // Pointed at it once more (it left and came back): six again.
        engine.setOutputDevice(43)
        for _ in 0..<4 { engine.outputConfigurationChanged() }
        XCTAssertEqual(fallbacks, 0)
        engine.outputConfigurationChanged()
        XCTAssertEqual(fallbacks, 1)
        XCTAssertNil(engine.outputDeviceID)
    }

    /// At launch the engine is pointed at the output before anything
    /// has started it, and that is its start: with the tries a start
    /// has, and the Mac's own output after them. Left to the start that
    /// follows, it had one try, and a picked device that wasn't ready
    /// yet stayed silent until a key was pressed.
    func testPointingAnEngineThatHasntStartedIsItsStart() throws {
        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.load(pack: try XCTUnwrap(SoundPack.discover(in: Self.sounds).first { $0.id == "cream" }))
        defer { engine.stop() }
        engine.retryDelay = 0.0005
        var fallbacks = 0
        engine.onFallbackToDefault = { fallbacks += 1 }
        var tries = 0
        engine.startFailure = {
            tries += 1
            return tries <= 3 ? NotReady() : nil
        }
        engine.setOutputDevice(42)
        XCTAssertEqual(tries, 1)
        XCTAssertFalse(engine.isRunning, "not ready yet")
        let deadline = Date().addingTimeInterval(5)
        while !engine.isRunning, Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
        XCTAssertTrue(engine.isRunning, "tried again by itself, with no key pressed")
        XCTAssertEqual(tries, 4)
        XCTAssertEqual(engine.outputDeviceID, 42)
        XCTAssertEqual(fallbacks, 0)
        // The start that follows at launch finds it running.
        try engine.start()
        XCTAssertEqual(tries, 4)
        XCTAssertNotNil(try press(engine))
    }

    /// A start that works ends the tries left over from one that didn't.
    /// Sounds turned on while they're on (a shortcut's action, a script)
    /// start an engine that was waiting to try again: the try it was
    /// waiting for was still made, and stopped and started it; and a key
    /// that later found it stopped waited as long as the last one that
    /// found nothing to start.
    func testAStartThatWorksEndsTheTriesBeforeIt() throws {
        let engine = try engine()
        defer { engine.stop() }
        engine.retryDelay = 0.01
        var now: TimeInterval = 1_000
        engine.uptime = { now }
        var failing = true
        engine.startFailure = { failing ? NotReady() : nil }
        engine.outputConfigurationChanged()
        XCTAssertFalse(engine.isRunning, "and another try is waiting")
        failing = false
        try engine.start()
        XCTAssertTrue(engine.isRunning)
        let restarts = engine.restarts
        for _ in 0..<60 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
        XCTAssertEqual(engine.restarts, restarts, "the try left waiting was made on a running engine")
        XCTAssertNotNil(try press(engine))

        // Keys that find nothing to start: the wait grows to 20 s.
        engine.retryDelay = 0.0005
        failing = true
        engine.stopUnderneath()
        func roundOver() {
            let deadline = Date().addingTimeInterval(5)
            let before = engine.restarts
            while engine.restarts < before + 5, Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
            for _ in 0..<10 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
        }
        for wait in [SoundEngine.revivalInterval, 10] {
            now += wait
            let revivals = engine.revivals
            XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5))
            XCTAssertEqual(engine.revivals, revivals + 1)
            roundOver()
        }
        now += 10
        var revivals = engine.revivals
        XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5))
        XCTAssertEqual(engine.revivals, revivals, "20 s by now")
        // Sounds turned on again, and it starts: five seconds from here.
        failing = false
        try engine.start()
        XCTAssertTrue(engine.isRunning)
        failing = true
        engine.stopUnderneath()
        now += SoundEngine.revivalInterval
        revivals = engine.revivals
        XCTAssertFalse(engine.playKey(keyClass: .space, up: false, x: 0.5))
        XCTAssertEqual(engine.revivals, revivals + 1, "a key five seconds on tries")
        roundOver()
    }

    /// A key that finds the engine stopped starts it, and where no start
    /// works, the next key to try waits longer: twice as long each time,
    /// up to a minute. Typing made six more tries as soon as the last six
    /// were over, for as long as there was nothing to start: with no device at all,
    /// and (the Mac taken to be asleep, where a device that doesn't answer
    /// isn't given up) with a picked one that had gone. A start that
    /// works, a wake, sounds turned off and on, and another device each
    /// bring the wait back to five seconds.
    func testKeysThatFindNothingToStartTryLessAndLessOften() throws {
        for asleep in [false, true] {
            let engine = asleep ? try engineStartedAsleep() : try self.engine()
            defer { engine.stop() }
            engine.retryDelay = 0.0005
            var now: TimeInterval = 1_000
            engine.uptime = { now }
            var fallbacks = 0
            engine.onFallbackToDefault = { fallbacks += 1 }
            var tries = 0, ready = false
            engine.startFailure = {
                guard !ready else { return nil }
                tries += 1
                return NotReady()
            }
            /// Lets a round of six tries run out, or two: awake, a picked
            /// device is given up after its six for the Mac's own.
            func roundOver(from before: Int, rounds: Int = 1) {
                wait { tries >= before + 6 * rounds }
                for _ in 0..<30 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
                XCTAssertEqual(tries, before + 6 * rounds, "a round is six tries")
            }
            /// A key now: whether it set off a round, which is then run out.
            func keyTries() throws -> Bool {
                let before = tries, revivals = engine.revivals
                XCTAssertNil(try press(engine))
                guard engine.revivals > revivals else {
                    XCTAssertEqual(tries, before)
                    return false
                }
                roundOver(from: before)
                return true
            }
            // Asleep it's the picked device that won't start; awake there
            // is none to give up, and the Mac's own won't.
            if asleep {
                let before = tries
                engine.setOutputDevice(42)
                roundOver(from: before)
            } else {
                engine.stopUnderneath()
            }
            XCTAssertTrue(try keyTries(), "the first key to find it stopped")
            for wait in [10.0, 20, 40, 60, 60] {
                now += wait - 1
                XCTAssertFalse(try keyTries(), "tried again before \(wait) s were up")
                now += 1
                XCTAssertTrue(try keyTries(), "not tried again after \(wait) s")
            }
            XCTAssertEqual(fallbacks, 0)
            XCTAssertEqual(engine.outputDeviceID, asleep ? 42 : nil)

            // A start that works: five seconds again.
            ready = true
            now += 60
            XCTAssertNotNil(try press(engine))
            ready = false
            engine.stopUnderneath()
            now += SoundEngine.revivalInterval - 1
            XCTAssertFalse(try keyTries())
            now += 1
            XCTAssertTrue(try keyTries(), "back to five seconds once it has run")
            now += 10
            XCTAssertTrue(try keyTries())

            // The wait is 20 s by now. A wake: five again. The Mac is
            // awake from here on, and the picked device is given up.
            // (Of an engine started during a sleep, the wake alone.)
            var before = tries
            if !asleep { engine.systemWillSleep() }
            engine.systemDidWake()
            roundOver(from: before, rounds: asleep ? 2 : 1)
            XCTAssertEqual(fallbacks, asleep ? 1 : 0)
            XCTAssertNil(engine.outputDeviceID)
            now += SoundEngine.revivalInterval
            XCTAssertTrue(try keyTries(), "five seconds after a wake")
            now += 10
            XCTAssertTrue(try keyTries())

            // Another device: five again.
            before = tries
            engine.setOutputDevice(43)
            roundOver(from: before, rounds: 2)
            XCTAssertEqual(fallbacks, asleep ? 2 : 1)
            now += SoundEngine.revivalInterval
            XCTAssertTrue(try keyTries(), "five seconds after another device")
            now += 10
            XCTAssertTrue(try keyTries())

            // Sounds off and on: five again.
            engine.stop()
            XCTAssertThrowsError(try engine.start())
            now += SoundEngine.revivalInterval
            XCTAssertTrue(try keyTries(), "five seconds after sounds were turned off and on")
        }
    }

    /// With no picked device to give up, the wake alone is what brings the
    /// keys' wait back to five seconds, for an engine started in a sleep.
    func testAWakeAloneBringsTheKeysWaitBack() throws {
        let engine = try engineStartedAsleep()
        defer { engine.stop() }
        engine.retryDelay = 0.0005
        var now: TimeInterval = 1_000
        engine.uptime = { now }
        var tries = 0
        engine.startFailure = { tries += 1; return NotReady() }
        func roundOver(from before: Int) {
            wait { tries >= before + 6 }
            for _ in 0..<30 { CFRunLoopRunInMode(.defaultMode, 0.002, false) }
            XCTAssertEqual(tries, before + 6)
        }
        engine.stopUnderneath()
        for _ in 0..<2 {
            let before = tries
            XCTAssertNil(try press(engine))
            roundOver(from: before)
            now += 10
        }
        now -= 10
        let before = tries, revivals = engine.revivals
        engine.systemDidWake()
        roundOver(from: before)
        now += SoundEngine.revivalInterval
        XCTAssertNil(try press(engine))
        XCTAssertEqual(engine.revivals, revivals + 1, "five seconds after a wake")
    }
}
