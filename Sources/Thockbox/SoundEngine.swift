import Accelerate
import AppKit
import AVFoundation
import os.log

let klog = Logger(subsystem: "io.github.bruno-alumn.thockbox", category: "app")

/// Low-latency sample player. A fixed pool of player nodes (each with its own
/// varispeed unit for per-keystroke pitch randomization) feeds a master EQ
/// (the brightness tilt filter) and the main mixer.
final class SoundEngine {
    private let engine = AVAudioEngine()
    // Voices fan into a submixer (EQ has only one input bus) before the EQ.
    private let submix = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 2)
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    /// A varispeed resamples continuously whether or not anything is playing
    /// (and even at rate 1.0): 20 of them cost ~9% of a core while idle.
    /// Each voice's varispeed is bypassed while silent and only switched in
    /// for the duration of a keystroke. Pan goes back to center at the same
    /// time: an off-center mixer input keeps a costlier mixing path running
    /// on silence (~3% idle after typing vs ~0.8% centered).
    private final class Voice {
        let player = AVAudioPlayerNode()
        let varispeed = AVAudioUnitVarispeed()
        /// Bumped per scheduled buffer so a stale completion (from a buffer
        /// that was interrupted by a newer one) doesn't bypass a live sound.
        var generation = 0
        var isSounding = false
    }

    private var voices: [Voice] = []
    private var nextVoice = 0

    /// Spatial mode (headphones): keys come from around the listener in 3D.
    /// Its voices are players straight into an environment node, which
    /// renders them binaurally (HRTF); the player's own rate does the pitch
    /// variation a varispeed does in the normal path. Nothing spatial is
    /// attached while the mode is off, so the normal path costs the same.
    private let environment = AVAudioEnvironmentNode()
    private let monoFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private var spatialVoices: [Voice] = []
    private var nextSpatialVoice = 0
    /// Mono copies of the pack's samples, made the first time each plays in
    /// spatial mode (3D sources must be mono).
    private var monoBuffers: [ObjectIdentifier: AVAudioPCMBuffer] = [:]
    var spatial = false {
        didSet {
            guard spatial != oldValue else { return }
            configureSpatial()
        }
    }
    /// Whether keys are being placed around a listener: spatial, running,
    /// and with a key in the last `idlePauseDelay`. The headphones that
    /// report head movement are Bluetooth, where the engine runs on
    /// between keys, so this is what says that nobody is typing.
    private(set) var spatialInUse = false {
        didSet { if spatialInUse != oldValue { onSpatialUse?() } }
    }
    /// Called when `spatialInUse` changes.
    var onSpatialUse: (() -> Void)?

    /// The last key placed around the listener. Not `lastSound`: a click or
    /// a scroll tick isn't placed anywhere.
    private var lastPlaced = Date()

    /// Counts as a key: following the head was just asked for, and should
    /// start (and ask for Motion access) there and then.
    func spatialIsWanted() {
        guard spatial, !isSleeping else { return }
        lastSound = Date()
        if isIdlePaused { resumeFromIdle() }
        guard engine.isRunning else { return }
        lastPlaced = lastSound
        spatialInUse = true
    }

    /// Trimmed key samples last ≤ ~130 ms, so even fast typing keeps only a
    /// few voices busy; idle voices still cost CPU (8: ~0.8%, 20: ~1.2%).
    private let voiceCount = 8
    private(set) var outputDeviceID: AudioDeviceID?
    /// How often the engine was pointed at a device (each one restarts it),
    /// for tests.
    private(set) var outputDeviceChanges = 0
    /// A restart that failed (say, Bluetooth audio not ready after wake) is
    /// tried again a few times before giving up on the device.
    private var restartAttempts = 0
    private var restartRetry: DispatchWorkItem?
    /// Called when the picked device kept failing and sound moved to the
    /// system default, so the owner can record where it actually plays.
    var onFallbackToDefault: (() -> Void)?
    private var shouldRun = false
    private var isSleeping = false

    /// A start time already in the past, so a voice starts on the next
    /// render. Plain play(), and a start given only as a host time, first
    /// wait for the voice's next rendered cycle: 5 s when rendering is
    /// failing, and an uncatchable exception when no cycle arrives at all.
    /// That wait once froze the app for 80 s.
    private static let startNow = AVAudioTime(sampleTime: 0, atRate: 48_000)
    /// A voice's render clock at the watchdog's previous look, and when.
    private var renderCheck: (sample: AVAudioFramePosition, uptime: TimeInterval)?
    /// Restarts in a row the watchdog asked for; it gives up after three.
    private(set) var stallRestarts = 0

    /// A running engine wakes the CPU every I/O cycle (~2.7 ms) even when
    /// silent: ~0.6% of a core, around the clock. After this long without a
    /// sound it pauses (0% CPU) and the next sound resumes it, which adds
    /// ~8 ms to that one key. Bluetooth outputs fade in after the stream
    /// stops and would swallow the first keys, so there it pauses only
    /// while the display is asleep. It has to then: for as long as it runs,
    /// silent or not, macOS doesn't let the Mac go to sleep by itself.
    static let idlePauseDelay: TimeInterval = 30
    private var lastSound = Date()
    private(set) var isIdlePaused = false {
        didSet {
            guard !isIdlePaused else { return }
            displayTimer?.invalidate()
            displayTimer = nil
        }
    }
    private var idleTimer: Timer?
    /// Runs while the engine is paused for a display that's asleep.
    private var displayTimer: Timer?
    /// For tests.
    var looksForIdling: Bool { idleTimer != nil }

    /// Decoded buffers keyed by "<packId>/<relativePath>".
    private(set) var buffers: [String: AVAudioPCMBuffer] = [:]
    /// Recently used sets, decoded and leveled, so switching between apps
    /// with their own sets is instant. Keyed by the set's folder.
    private var decodedSets: [URL: DecodedSet] = [:]
    private var decodedOrder: [URL] = []
    private static let decodedSetLimit = 4
    private var currentPack: SoundPack?

    /// A set's sounds as they play, with the set's trim (its pack.json's
    /// "gainDb", as a factor) already in them.
    ///
    /// What differs from one sound to the next is in the samples, not in a
    /// voice's volume. The mixer doesn't jump to a new volume: it moves
    /// there at about 1.0 in 22 ms (measured), and a key's sound starts a
    /// millisecond after its volume is set and is over in a few. A sound
    /// whose level was far from the one before it on its voice played
    /// close to that one's instead: the first key after an app with a
    /// trimmed set came to the front, a scroll tick after typing (see
    /// `playExtra`). A voice's volume is left with the little that can't
    /// be known beforehand: how hard the key was struck, and its release.
    private struct DecodedSet {
        var buffers: [String: AVAudioPCMBuffer]
        var trim: Float
    }
    /// The loaded set's sounds for each kind of key, pressed and released,
    /// found once when the set loads. Each key used to find its own: the
    /// set's list for its kind, then "<set>/<file>" built and hashed for
    /// the one picked, about 230 ns a sound. From here it takes about 120,
    /// half of that drawing the random number.
    private var pressSounds: [KeyClass: [AVAudioPCMBuffer]] = [:]
    private var releaseSounds: [KeyClass: [AVAudioPCMBuffer]] = [:]

    /// Master volume, 0...1.
    var volume: Float = 0.55 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    /// Pitch offset applied to every keystroke, in cents (the Pitch slider).
    var pitchOffsetCents: Float = 0
    /// Random pitch spread, in ± cents.
    var pitchVariationCents: Float = 60
    /// Stereo spread amount 0...1 (spatial feel; pans by key position).
    var stereoSpread: Float = 0.7

    init() {
        let lowShelf = eq.bands[0]
        lowShelf.filterType = .lowShelf
        lowShelf.frequency = 250
        lowShelf.gain = 0
        lowShelf.bypass = false
        let highShelf = eq.bands[1]
        highShelf.filterType = .highShelf
        highShelf.frequency = 3_000
        highShelf.gain = 0
        highShelf.bypass = false

        engine.attach(submix)
        engine.attach(eq)
        engine.connect(submix, to: eq, format: format)
        engine.connect(eq, to: engine.mainMixerNode, format: format)
        for _ in 0..<voiceCount {
            let v = Voice()
            engine.attach(v.player)
            engine.attach(v.varispeed)
            engine.connect(v.player, to: v.varispeed, format: format)
            engine.connect(v.varispeed, to: submix, format: format)
            v.varispeed.bypass = true
            voices.append(v)
        }
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()

        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.outputConfigurationChanged()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.systemWillSleep()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.systemDidWake()
        }
    }

    // MARK: - Sleep, wake and a changed output

    /// The engine stops itself when the output route changes (headphones,
    /// Bluetooth, display sleep, another sample rate). Rebuild the output
    /// connection and restart. Internal, like the two below, so tests can
    /// say it happened: none of the three can be made to happen on cue.
    func outputConfigurationChanged() {
        klog.notice("output configuration changed")
        restart()
    }

    /// The Mac is going to sleep. Nothing starts the engine until it wakes:
    /// not a key, not the output changing, not a restart that was waiting
    /// to be tried again. Only sounds coming back does.
    func systemWillSleep() {
        isSleeping = true
        startedAsleep = false
        isIdlePaused = false
        // Tries that failed before the sleep aren't counted in it, as
        // those of the sleep aren't after it: an engine started during
        // the sleep had the one try they left it.
        forgetTries()
        stopIdleTimer()
        spatialInUse = false
        engine.stop()
    }

    /// The tries at a start are over: none waits to be made, none is
    /// counted, and a key that finds the engine stopped waits no longer
    /// than at first. For when what they were made on has changed: a
    /// sleep, a wake, sounds turned off, another device.
    private func forgetTries() {
        restartRetry?.cancel()
        restartRetry = nil
        restartAttempts = 0
        stallRestarts = 0
        revivalWait = Self.revivalInterval
    }

    /// Whether sounds came back during the sleep the Mac is in. A mute can
    /// end as the lid closes (the music stops, a call lets go of the
    /// microphone), and turning sounds off and on is what's left to do if
    /// a wake is ever missed. The engine is started there and then, and
    /// from then on kept going as on a Mac that's awake, whether or not
    /// that start worked: pointed elsewhere, started again when the output
    /// changes or a key finds it stopped, tried again when a start fails.
    /// It was left stopped by each of those, until sounds were turned off
    /// and on once more.
    private var startedAsleep = false

    /// Whether the sleep the Mac is in keeps the engine stopped.
    private var heldBySleep: Bool { isSleeping && !startedAsleep }

    /// The Mac woke. An engine that should be running is started again,
    /// and one that was stopped on purpose stays stopped.
    func systemDidWake() {
        isSleeping = false
        // Tries at a start that failed before the sleep, or during it,
        // say nothing about the device now. Counted on, they left the
        // first try after the wake as the last: the engine went over to
        // the Mac's own output with the picked device there again.
        forgetTries()
        // One started during the sleep is started again too. It was
        // running, so it was left as it was: on a device that may not be
        // there now, with nothing but the check for a stall to notice.
        let afresh = startedAsleep
        startedAsleep = false
        guard !engine.isRunning || afresh else { return }
        restart()
    }

    /// Whether the engine is running. For tests.
    var isRunning: Bool { engine.isRunning }

    /// How often the engine was started again. For tests.
    private(set) var restarts = 0

    /// Format to connect the mixer to the output node with: the hardware's
    /// own when mono or stereo, clamped to stereo for >2-channel interfaces
    /// (e.g. BlackHole 16ch/64ch or multi-channel DACs) so AVAudioEngine
    /// doesn't throw an Objective-C exception, and nil when the device
    /// reports no sample rate or zero channels.
    static func outputConnectionFormat(for hwFormat: AVAudioFormat) -> AVAudioFormat? {
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else { return nil }
        if hwFormat.channelCount > 2 {
            return AVAudioFormat(standardFormatWithSampleRate: hwFormat.sampleRate, channels: 2)
        }
        return hwFormat
    }

    private func connectOutput() -> Double {
        let hwFormat = engine.outputNode.outputFormat(forBus: 0)
        if let target = Self.outputConnectionFormat(for: hwFormat) {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: target)
        }
        return hwFormat.sampleRate
    }

    private func scheduleRetry() {
        spatialInUse = false
        restartAttempts += 1
        if restartAttempts <= 5 {
            let retry = DispatchWorkItem { [weak self] in self?.restart() }
            restartRetry = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay * pow(2, Double(restartAttempts - 1)),
                                          execute: retry)
        } else {
            restartAttempts = 0
            // Not while the Mac sleeps: a device that doesn't answer
            // then may only be asleep too, and waking tries it again.
            if outputDeviceID != nil, !isSleeping {
                setOutputDevice(nil)
                onFallbackToDefault?()
            }
        }
    }

    /// Schedules the usual backoff retry after a direct `start()` fails
    /// (for instance, Bluetooth still mid-transition back from a call).
    func scheduleStartRetry() {
        guard shouldRun, !heldBySleep, restartRetry == nil else { return }
        scheduleRetry()
    }

    /// Re-negotiate the mixer→output connection (the hardware format may have
    /// changed) and get every voice playing again.
    private func restart() {
        restartRetry?.cancel()
        restartRetry = nil
        guard shouldRun, !heldBySleep else { return }
        restarts += 1
        isIdlePaused = false
        stopIdleTimer()
        engine.stop()
        let sampleRate = connectOutput()
        prepareForLongCycles()
        do {
            try startEngine()
        } catch {
            klog.error("engine restart failed: \(error, privacy: .public)")
            scheduleRetry()
            return
        }
        restartAttempts = 0
        revivalWait = Self.revivalInterval
        startIdleTimer()
        reviveVoices()
        klog.notice("engine restarted (hw \(sampleRate, privacy: .public) Hz, output latency \(self.outputLatency * 1000, privacy: .public) ms)")
    }

    func start() throws {
        shouldRun = true
        guard !engine.isRunning else { return startIdleTimer() }
        // Started all the same while the Mac sleeps: turning sounds off
        // and on is what's left to do if a wake is ever missed. Waking
        // starts it afresh.
        startedAsleep = isSleeping
        isIdlePaused = false
        stopIdleTimer()
        // init() already prepared the graph; without a stop and a new
        // prepare the render size set below doesn't reach the nodes.
        engine.stop()
        // Hardware format may have changed while muted (e.g. a Bluetooth
        // call switching HFP↔A2DP or a DAC changing sample rate).
        if !engine.isInManualRenderingMode { _ = connectOutput() }
        prepareForLongCycles()
        try startEngine()
        // It runs: a try left waiting by a start that failed would stop
        // it and start it over, and the next key to find it stopped would
        // wait as long as the last that found nothing to start.
        forgetTries()
        startIdleTimer()
        reviveVoices()
        lastSound = Date()
        lastPlaced = lastSound
        // Sounds that come back during a sleep have nobody to hear them:
        // the next key says when there is.
        spatialInUse = spatial && !isSleeping
        klog.notice("engine started (output latency \(self.outputLatency * 1000, privacy: .public) ms)")
    }

    /// How long a restart that failed waits before it's tried again; each
    /// later try waits twice as long. Tests shorten it.
    var retryDelay: TimeInterval = 0.5

    /// What starting fails with, if a test says it does: a device that
    /// isn't ready can't be had on cue. Nothing in the app sets it.
    var startFailure: (() -> Error?)?

    private func startEngine() throws {
        if let failure = startFailure?() { throw failure }
        try engine.start()
    }

    /// Checks every 10 s rather than re-arming per key, so typing costs
    /// nothing extra. Only while the engine runs: paused, stopped, asleep
    /// or unable to start, there's nothing to look at, and the Mac isn't
    /// woken every 10 s for it.
    private func startIdleTimer() {
        // Not while rendering in memory: a test looks for a pause or a
        // stall itself, at times it makes up, and this one's look at the
        // real time came between them when a test ran for over 10 s.
        guard idleTimer == nil, !engine.isInManualRenderingMode else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.pauseIfIdle()
            self.restartIfStalled()
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func stopIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
        renderCheck = nil
    }

    func pauseIfIdle(now: Date = Date()) {
        if !engine.isRunning || now.timeIntervalSince(lastPlaced) >= Self.idlePauseDelay { spatialInUse = false }
        guard engine.isRunning, !isIdlePaused,
              now.timeIntervalSince(lastSound) >= Self.idlePauseDelay else { return }
        let fadesIn = outputLatency >= 0.05
        guard !fadesIn || displayIsAsleep() else { return }
        engine.pause()
        isIdlePaused = true
        stopIdleTimer()
        if fadesIn { resumeWithDisplay() }
    }

    /// Whoever wakes the display may type next, so an output that fades in
    /// is started again as soon as it's on. That has to be looked for:
    /// macOS 15 says when the display wakes, macOS 26 doesn't (the
    /// workspace's `screensDidWakeNotification`, tried on both).
    private func resumeWithDisplay() {
        let timer = Timer(timeInterval: displayLook, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard !self.displayIsAsleep() else { return }
            self.resumeFromIdle()
        }
        timer.tolerance = displayLook / 2
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    /// How often that is. Tests look more often.
    var displayLook: TimeInterval = 2

    /// Whether the display is asleep. Tests say so themselves.
    var displayIsAsleep: () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// The engine can report running while no voice is rendered. The output
    /// node's clock advances even then (and reading it can wait 5 s), so
    /// this watches a voice's clock.
    func restartIfStalled(uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // Not while the Mac sleeps: an engine started then runs on with
        // nothing rendered. Each look counted as a try, and the three
        // were spent before a stall after the wake could use one.
        guard engine.isRunning, !isSleeping else { renderCheck = nil; return }
        let sample = voices[0].player.lastRenderTime?.sampleTime ?? -1
        guard let last = renderCheck else { renderCheck = (sample, uptime); return }
        // Two timer fires can land together after the main thread was busy.
        guard uptime - last.uptime >= 2 else { return }
        renderCheck = (sample, uptime)
        guard sample == last.sample else { stallRestarts = 0; return }
        guard stallRestarts < 3 else { return }
        stallRestarts += 1
        klog.error("voices are not being rendered; restarting the engine")
        restart()
    }

    private func resumeFromIdle() {
        isIdlePaused = false
        do {
            try startEngine()
            startIdleTimer()
        } catch {
            klog.error("engine resume failed: \(error, privacy: .public)")
            restart()
        }
    }

    /// Hardware I/O cycle we ask for, in frames. The HAL default (512 frames,
    /// ~10.7 ms at 48 kHz) suits music playback, but a keystroke scheduled
    /// mid-cycle waits for the next one and then a full cycle more before it
    /// reaches the device: ~17 ms median from scheduleBuffer() to render.
    /// 128 frames brings that to ~5 ms and is still trivial for this graph.
    private static let ioBufferFrames: UInt32 = 128

    /// Longest I/O cycle the graph can render. prepare() otherwise sizes
    /// every node for the cycle in force right then, and a device that
    /// lengthens its cycle afterwards (AirPods just after connecting: 128
    /// to 256) makes every render fail while the engine still reports
    /// running. Every node keeps buffers this long: 1024 costs about
    /// 0.3 MB (3 MB with spatial audio); 4096 cost 6 MB and 11 MB.
    static let maxRenderFrames: UInt32 = 1024

    /// Applies to this process's I/O only; the device keeps serving other
    /// apps at their own sizes. Must run before engine.prepare(). Returns
    /// the render size it asked for, in frames.
    @discardableResult
    private func requestLowLatencyIO() -> UInt32 {
        // Rendering in memory asks nothing of the Mac's sound output: the
        // output node still has its unit then, and this set the cycle of
        // whatever device a test ran beside.
        guard !engine.isInManualRenderingMode, let unit = engine.outputNode.audioUnit else { return 0 }
        let size = UInt32(MemoryLayout<UInt32>.size)
        var frames = Self.ioBufferFrames
        var err = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize,
                                       kAudioUnitScope_Global, 0, &frames, size)
        if err != noErr {
            klog.error("could not set I/O buffer to \(frames, privacy: .public) frames: \(err, privacy: .public)")
        }
        // After the I/O size, which resets it, and again on every restart.
        // A device whose cycle is already longer gets its own size.
        var granted: UInt32 = 0
        var grantedSize = size
        AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize,
                             kAudioUnitScope_Global, 0, &granted, &grantedSize)
        var maxFrames = max(Self.maxRenderFrames, granted)
        err = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                   kAudioUnitScope_Global, 0, &maxFrames, size)
        if err != noErr {
            klog.error("could not set render size to \(maxFrames, privacy: .public) frames: \(err, privacy: .public)")
            return 0
        }
        return maxFrames
    }

    /// Asks for the short I/O cycle and prepares the stopped graph for the
    /// longest one, checking that it took.
    ///
    /// Changing the I/O size resets the output's render size, and when the
    /// size really changes that reset can arrive late, after the render
    /// size was set and before prepare() reads it. Every node is then
    /// sized for the short cycle, and a device that lengthens it (AirPods
    /// just after connecting) gets a graph that renders nothing while the
    /// engine reports running. Asking again changes nothing, so no second
    /// reset follows and the next prepare() takes the size.
    ///
    /// Seen only with a second engine running in the process, which the
    /// tests have and the app doesn't: about one restart in 30 there, none
    /// in 300 with one engine.
    private func prepareForLongCycles() {
        for attempt in 1...3 {
            let wanted = requestLowLatencyIO()
            beforePrepare?()
            engine.prepare()
            let prepared = preparedFrames
            guard prepared < wanted else { return }
            klog.error("the graph was prepared for \(prepared, privacy: .public) frames, not \(wanted, privacy: .public) (attempt \(attempt, privacy: .public))")
            preparedShort += 1
            engine.stop()
        }
        engine.prepare()
    }

    /// The longest I/O cycle the prepared graph can render, in frames: the
    /// smallest render size among its nodes.
    var preparedFrames: UInt32 {
        var nodes: [AVAudioNode] = [engine.mainMixerNode, submix]
        for v in voices { nodes += [v.player, v.varispeed] }
        if spatial { nodes += [environment] + spatialVoices.map(\.player) }
        return nodes.map { UInt32(clamping: $0.auAudioUnit.maximumFramesToRender) }.min() ?? 0
    }

    /// How often the graph came out of prepare() sized for the short cycle
    /// and was prepared again. For tests.
    private(set) var preparedShort = 0

    /// Runs between setting the render size and prepare(), where the late
    /// reset lands. For tests, which can't make the real one arrive on cue.
    var beforePrepare: (() -> Void)?

    /// Time from a sample leaving the engine to it reaching the speaker:
    /// the device's own latency plus its safety offset. Bluetooth outputs
    /// report well over 100 ms here, which no buffer setting can recover.
    var outputLatency: TimeInterval {
        latencyInstead ?? engine.outputNode.presentationLatency
    }

    /// The latency a test says the output has: Bluetooth headphones can't
    /// be connected on cue. Nothing in the app sets it.
    var latencyInstead: TimeInterval?

    private func configureSpatial() {
        let running = engine.isRunning
        engine.stop()
        if spatial {
            engine.attach(environment)
            environment.renderingAlgorithm = .HRTFHQ
            // Spatial mode is only on with headphones, so say so, rather
            // than leave the node to guess from the output device: rendered
            // for speakers, the 3D effect is lost on headphones.
            environment.outputType = .headphones
            environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
            environment.distanceAttenuationParameters.referenceDistance = 1
            engine.connect(environment, to: submix, fromBus: 0, toBus: submix.nextAvailableInputBus, format: format)
            for _ in 0..<voiceCount {
                let v = Voice()
                engine.attach(v.player)
                engine.connect(v.player, to: environment, format: monoFormat)
                v.player.renderingAlgorithm = .HRTFHQ
                spatialVoices.append(v)
            }
        } else {
            for v in spatialVoices {
                v.player.stop()
                engine.detach(v.player)
            }
            spatialVoices.removeAll()
            engine.detach(environment)
            monoBuffers.removeAll()
        }
        klog.notice("spatial audio \(self.spatial ? "on" : "off", privacy: .public)")
        if running || shouldRun { restart() }
        if spatial { spatialIsWanted() } else { spatialInUse = false }
    }

    /// Which way the listener faces in spatial mode, in degrees: head
    /// tracking turns it so keys stay put when the head turns.
    func setListenerOrientation(yaw: Float, pitch: Float) {
        environment.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: yaw, pitch: pitch, roll: 0)
    }

    /// Where a key sits around the listener: on an arc in front, about half
    /// a meter away, from 50° left (x = 0) to 50° right (x = 1).
    static func spatialPosition(x: Float, spread: Float) -> AVAudio3DPoint {
        let angle = (x - 0.5) * 2 * (50 * .pi / 180) * spread
        return AVAudio3DPoint(x: sin(angle) * 0.5, y: 0, z: -cos(angle) * 0.5)
    }

    /// A mono copy (the channels averaged) for a 3D source.
    static func mono(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let src = buffer.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        for i in 0..<frames {
            var sum: Float = 0
            for ch in 0..<channels { sum += src[ch][i] }
            dst[0][i] = sum / Float(channels)
        }
        return out
    }

    /// After any engine stop→start cycle, player nodes report a stale
    /// `isPlaying == true` and `play()` alone is a no-op — they render
    /// silence forever. A stop()+play() per node fully revives them.
    private func reviveVoices() {
        for v in spatialVoices + voices {
            v.player.stop()
            v.player.play(at: Self.startNow)
        }
    }

    func stop() {
        shouldRun = false
        startedAsleep = false
        isIdlePaused = false
        // A try left waiting was made once sounds were back, on an engine
        // that was running; and the count went on from where it was, so
        // the next start to fail could pass for the last.
        forgetTries()
        stopIdleTimer()
        spatialInUse = false
        engine.stop()
    }

    /// Tone: x, y in -1...1. X (Brightness) darkens/brightens via shelf tilt, Y (Pitch) shifts pitch.
    func setTone(x: Float, y: Float) {
        eq.bands[0].gain = -x * 6
        eq.bands[1].gain = x * 6
        pitchOffsetCents = y * 250
    }

    // MARK: - Pack loading

    /// Forgets decoded sets, after sets were added, removed or changed.
    func forgetDecodedSets() {
        decodedSets.removeAll()
        decodedOrder.removeAll()
    }

    func load(pack: SoundPack) {
        monoBuffers.removeAll()
        let trim = pow(10, (pack.manifest.gainDb ?? 0) / 20)
        if var cached = decodedSets[pack.url] {
            // The trim is read with the set each time, so one that was
            // changed since these were decoded is put right here.
            if cached.trim != trim {
                cached.buffers.values.forEach { Self.scale($0, by: trim / cached.trim) }
                cached.trim = trim
                decodedSets[pack.url] = cached
            }
            buffers = cached.buffers
            currentPack = pack
            findKeySounds(in: pack)
            decodedOrder.removeAll { $0 == pack.url }
            decodedOrder.append(pack.url)
            return
        }
        var newBuffers: [String: AVAudioPCMBuffer] = [:]
        var files = Set<String>()
        for entry in pack.manifest.keys.values {
            entry.down.forEach { files.insert($0) }
            entry.up?.forEach { files.insert($0) }
        }
        for rel in files {
            let url = pack.url.appendingPathComponent(rel)
            if let buf = Self.decode(url: url, to: format) {
                newBuffers["\(pack.id)/\(rel)"] = Self.trimNoise(buf)
            } else {
                klog.error("failed to decode \(url.path, privacy: .public)")
            }
        }
        // Recordings differ by almost 20 dB from pack to pack. Scale each
        // pack so a typical key press lands at the same level, so switching
        // packs doesn't jump in volume. Done once here, so playback is
        // untouched.
        let typical = (pack.manifest.keys["default"]?.down ?? []).compactMap { newBuffers["\(pack.id)/\($0)"] }
        let gain = Self.normalizingGain(for: typical, allPeaks: newBuffers.values.map(Self.samplePeak))
        if gain * trim != 1 {
            newBuffers.values.forEach { Self.scale($0, by: gain * trim) }
        }
        buffers = newBuffers
        decodedSets[pack.url] = DecodedSet(buffers: newBuffers, trim: trim)
        decodedOrder.removeAll { $0 == pack.url }
        decodedOrder.append(pack.url)
        while decodedOrder.count > Self.decodedSetLimit {
            decodedSets[decodedOrder.removeFirst()] = nil
        }
        currentPack = pack
        findKeySounds(in: pack)
        klog.notice("pack \(pack.id, privacy: .public): loudness gain \(20 * log10(gain), format: .fixed(precision: 1), privacy: .public) dB")
    }

    /// Fills in the sounds each kind of key plays, from `buffers`.
    private func findKeySounds(in pack: SoundPack) {
        for keyClass in KeyClass.allCases {
            pressSounds[keyClass] = Self.sounds(for: pack.samples(for: keyClass, up: false),
                                                packID: pack.id, in: buffers)
            releaseSounds[keyClass] = Self.sounds(for: pack.samples(for: keyClass, up: true),
                                                  packID: pack.id, in: buffers)
        }
    }

    /// Where a typical key press lands after normalizing: -32 dBFS, about
    /// where the default pack (Cream) already sits.
    static let targetLevel: Float = 0.025

    /// The gain that brings the median key press to `targetLevel`, limited
    /// so no sample in the pack goes above -1 dBFS.
    static func normalizingGain(for typical: [AVAudioPCMBuffer], allPeaks: [Float]) -> Float {
        let levels = typical.map(loudestLevel).filter { $0 > 0 }.sorted()
        guard !levels.isEmpty else { return 1 }
        let median = levels[levels.count / 2]
        let ceiling = 0.89 / max(allPeaks.max() ?? 0, 1e-6)
        return min(targetLevel / median, ceiling)
    }

    /// RMS of the loudest 10 ms of the louder channel: the click itself,
    /// regardless of how much quiet surrounds it. Every channel is looked
    /// at: a recording with its sound on the right only read as silent
    /// from the left, and its set wasn't leveled at all.
    static func loudestLevel(_ buf: AVAudioPCMBuffer) -> Float {
        guard let data = buf.floatChannelData else { return 0 }
        let frames = Int(buf.frameLength)
        let window = max(1, Int(buf.format.sampleRate * 0.01))
        guard frames >= window else { return 0 }
        var best: Float = 0
        for ch in 0..<Int(buf.format.channelCount) {
            var start = 0
            while start + window <= frames {
                var rms: Float = 0
                vDSP_rmsqv(data[ch] + start, 1, &rms, vDSP_Length(window))
                best = max(best, rms)
                start += window / 2
            }
        }
        return best
    }

    static func samplePeak(_ buf: AVAudioPCMBuffer) -> Float {
        guard let data = buf.floatChannelData else { return 0 }
        var peak: Float = 0
        for ch in 0..<Int(buf.format.channelCount) {
            var channelPeak: Float = 0
            vDSP_maxmgv(data[ch], 1, &channelPeak, vDSP_Length(buf.frameLength))
            peak = max(peak, channelPeak)
        }
        return peak
    }

    static func scale(_ buf: AVAudioPCMBuffer, by gain: Float) {
        guard let data = buf.floatChannelData else { return }
        var gain = gain
        for ch in 0..<Int(buf.format.channelCount) {
            vDSP_vsmul(data[ch], 1, &gain, data[ch], 1, vDSP_Length(buf.frameLength))
        }
    }

    /// The same sound at `gain` times the level, or nil if there's no
    /// memory for it.
    static func copy(_ buf: AVAudioPCMBuffer, scaledBy gain: Float) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: max(buf.frameLength, 1)),
              let from = buf.floatChannelData, let to = out.floatChannelData else { return nil }
        out.frameLength = buf.frameLength
        var gain = gain
        for ch in 0..<Int(buf.format.channelCount) {
            vDSP_vsmul(from[ch], 1, &gain, to[ch], 1, vDSP_Length(buf.frameLength))
        }
        return out
    }

    /// Reads a recording as `format`, or nil if it's empty or isn't audio.
    ///
    /// Only the start is read, as long as a key's sound can be. A set made
    /// by hand can list any file, and sets load on the main thread at every
    /// launch: a ten-minute recording was read whole (230 MB once decoded),
    /// and a file with more frames than a buffer's 32-bit count crashed.
    /// Nor is anything opened that isn't a file: see UserPacks.isFile.
    static func decode(url: URL, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard UserPacks.isFile(url), let file = try? AVAudioFile(forReading: url) else { return nil }
        var srcFormat = file.processingFormat
        let longest = UserPacks.longestSound * srcFormat.sampleRate
        guard file.length > 0, longest >= 1, longest < Double(AVAudioFrameCount.max) else { return nil }
        if Double(file.length) > longest {
            klog.notice("\(url.path, privacy: .public) is longer than \(Int(UserPacks.longestSound), privacy: .public) s; only its start is used")
        }
        let capacity = AVAudioFrameCount(min(Double(file.length), longest))
        guard var src = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: capacity),
              (try? file.read(into: src)) != nil else { return nil }
        // Before it's converted, which spreads one bad sample over those
        // around it.
        silenceBrokenSamples(in: src)
        if srcFormat == format { return src }
        // The converter turns more than two channels (a field recorder's
        // four, a 5.1 export) into silence without reporting an error, so
        // those are mixed to one channel first.
        if srcFormat.channelCount > 2 {
            guard let oneChannel = AVAudioFormat(standardFormatWithSampleRate: srcFormat.sampleRate, channels: 1),
                  let mixed = mono(src, format: oneChannel) else { return nil }
            src = mixed
            srcFormat = oneChannel
        }
        guard let converter = AVAudioConverter(from: srcFormat, to: format) else { return nil }
        let ratio = format.sampleRate / srcFormat.sampleRate
        let outCapacity = AVAudioFrameCount((Double(src.frameLength) * ratio).rounded(.up)) + 64
        guard let dst = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: dst, error: &error) { _, status in
            if fed {
                status.pointee = .endOfStream
                return nil
            }
            fed = true
            status.pointee = .haveData
            return src
        }
        return error == nil ? dst : nil
    }

    /// The most a sample can be and still be sound: a hundred times full
    /// scale, 40 dB over. A recording made hot in floating point goes a
    /// few times over, and is turned down with its set.
    static let wildestSample: Float = 100

    /// Puts silence where a recording holds something that isn't sound:
    /// "not a number", "infinite", or a value beyond `wildestSample`. A
    /// floating-point file can hold any of them, where the tool that wrote
    /// it went wrong or the file was damaged. Returns how many there were.
    ///
    /// They used to be played as they were. What isn't a number went out
    /// to the sound device with every press of that key. A single sample
    /// at 1e30 was taken for the set's loudest, and to keep it from
    /// clipping the whole set was turned down to nothing.
    @discardableResult
    static func silenceBrokenSamples(in buffer: AVAudioPCMBuffer) -> Int {
        guard let data = buffer.floatChannelData else { return 0 }
        var broken = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = UnsafeMutableBufferPointer(start: data[channel], count: Int(buffer.frameLength))
            // "Not a number" compares false with everything, so it fails
            // this as the others do.
            for i in samples.indices where !(abs(samples[i]) <= wildestSample) {
                samples[i] = 0
                broken += 1
            }
        }
        if broken > 0 { klog.notice("a recording had \(broken, privacy: .public) samples that aren't sound; they're played as silence") }
        return broken
    }

    /// Strip the recorded room noise before and after the keystroke. Most
    /// samples carry a low-frequency noise floor only ~30 dB under the click
    /// and end abruptly while it's still sounding; overlapping voices during
    /// fast typing stack those tails into an audible hiss/rumble bed.
    /// The room tone is measured from the sample's tail (a leading stretch of
    /// digital silence would otherwise read as the floor). Sound is kept from
    /// the first 2 ms window >6 dB above it until the level settles back near
    /// it for 6 ms after the last real hit, then a 1 ms fade-in and a 10 ms
    /// cosine fade-out are applied.
    static func trimNoise(_ buf: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard let data = buf.floatChannelData else { return buf }
        let channels = Int(buf.format.channelCount)
        let frames = Int(buf.frameLength)
        let sr = buf.format.sampleRate
        let hop = max(1, Int(sr * 0.002))
        let windows = frames / hop
        guard windows >= 8 else { return buf }

        var rms = [Float](repeating: 0, count: windows)
        for w in 0..<windows {
            var sum: Float = 0
            for c in 0..<channels {
                let ch = data[c]
                for i in (w * hop)..<((w + 1) * hop) { sum += ch[i] * ch[i] }
            }
            rms[w] = (sum / Float(hop * channels)).squareRoot()
        }
        guard let peakWin = rms.indices.max(by: { rms[$0] < rms[$1] }) else { return buf }
        let peak = rms[peakWin]
        let tail = rms[(windows - max(4, windows / 4))...].sorted()
        let noise = tail[tail.count / 2]
        // No clear click over the room tone: nothing safe to separate.
        guard peak > noise * 2.8 else { return buf } // 9 dB
        let threshold = max(noise * 2, peak * 0.001) // +6 dB, or -60 dB
        guard let firstWin = rms.firstIndex(where: { $0 > threshold }) else { return buf }
        // A later hit well over the room tone (Oreo's second knock) is real
        // sound, so only look for the cut after the last one.
        let lastHit = max(peakWin, rms.lastIndex(where: { $0 > noise * 5.6 }) ?? peakWin) // 15 dB
        let hold = 3 // 6 ms
        var endWin = windows
        for w in (lastHit + 1)..<max(lastHit + 1, windows - hold + 1)
        where rms[w..<(w + hold)].allSatisfy({ $0 < threshold }) {
            endWin = w
            break
        }

        let start = max(0, (firstWin - 1) * hop)
        let keepEnd = min(frames, endWin * hop)
        let end = min(frames, keepEnd + Int(sr * 0.010))
        let length = end - start
        guard length < frames,
              let out = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: AVAudioFrameCount(length)),
              let dst = out.floatChannelData else { return buf }
        out.frameLength = AVAudioFrameCount(length)

        // Only fade in where we cut into the recording; a click that starts
        // on sample 0 keeps its attack.
        let fadeIn = start > 0 ? min(length, Int(sr * 0.001)) : 0
        let fadeOut = end - keepEnd
        for c in 0..<channels {
            let src = data[c], o = dst[c]
            for i in 0..<length {
                var g: Float = 1
                if i < fadeIn { g = Float(i) / Float(fadeIn) }
                let k = i - (length - fadeOut)
                if fadeOut > 0, k >= 0 {
                    g *= 0.5 + 0.5 * cos(Float.pi * Float(k + 1) / Float(fadeOut))
                }
                o[i] = src[start + i] * g
            }
        }
        return out
    }

    // MARK: - Extras (shared one-off samples, e.g. the return-key ding)

    private var extras: [String: AVAudioPCMBuffer] = [:]

    private struct Leveled: Hashable {
        let name: String
        let gain: Float
    }
    /// The extras at the levels they've been played at, each made the
    /// first time it's wanted: the scroll tick is the mouse button's
    /// release at a third of the level.
    private var leveledExtras: [Leveled: AVAudioPCMBuffer] = [:]

    /// Load loose samples from Sounds/_extras/<name>.(wav|mp3|caf|aiff).
    func loadExtras(from dir: URL) {
        extras.removeAll()
        leveledExtras.removeAll()
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where ["wav", "mp3", "caf", "aiff", "m4a"].contains(url.pathExtension) {
            if let buf = Self.decode(url: url, to: format) {
                extras[url.deletingPathExtension().lastPathComponent] = buf
            }
        }
    }

    /// Plays an extra at `gain` times the level it was recorded at.
    ///
    /// The level is in the samples (see `DecodedSet`). As the voice's
    /// volume, the first scroll tick on each voice after typing came out
    /// nearly three times as loud as the ticks that followed (+9 dB), and
    /// the first key on each voice after scrolling 6 dB short of the rest.
    func playExtra(named name: String, gain: Float = 0.7) {
        guard let recorded = extras[name] else { return }
        // A click or a scroll tick finds a stopped engine as a key does,
        // and starts it under the same rule. With the mouse alone in use
        // they stayed silent until something was typed.
        if !engine.isRunning && !isIdlePaused {
            guard reviveForKey() else { return }
        }
        let key = Leveled(name: name, gain: gain)
        if let made = leveledExtras[key] {
            play(buffer: made, cents: 0, pan: 0.2, gain: 1)
        } else if let made = Self.copy(recorded, scaledBy: gain) {
            leveledExtras[key] = made
            play(buffer: made, cents: 0, pan: 0.2, gain: 1)
        } else {
            play(buffer: recorded, cents: 0, pan: 0.2, gain: gain)
        }
    }

    // MARK: - Playback

    /// Play a keystroke sound. `up` selects release samples; returns false if
    /// the pack has no sample for this class/direction.
    /// `velocity` (0...1) scales the gain; see TypingDynamics. Not `varied`,
    /// it plays at the Pitch slider's own pitch.
    @discardableResult
    func playKey(keyClass: KeyClass, up: Bool, x: Float, velocity: Float = 1, varied: Bool = true) -> Bool {
        guard let pack = currentPack else { return false }
        guard let buffer = sound(for: keyClass, up: up) else {
            if !up {
                klog.error("no sample for \(keyClass.rawValue, privacy: .public) in pack \(pack.id, privacy: .public)")
            }
            return false
        }
        if !engine.isRunning && !isIdlePaused {
            guard reviveForKey() else { return false }
        }

        let cents = pitchOffsetCents + (varied ? Float.random(in: -pitchVariationCents...pitchVariationCents) : 0)
        let gain = (up ? 0.8 : 1.0) * velocity
        if spatial {
            playSpatial(buffer: buffer, cents: cents, x: x, gain: gain)
        } else {
            let pan = (x - 0.5) * 2 * 0.35 * stereoSpread
            play(buffer: buffer, cents: cents, pan: pan, gain: gain)
        }
        return true
    }

    /// A key found the engine stopped though it should be running: every
    /// try at a restart failed (Bluetooth sound that wasn't ready after
    /// wake, with no other device to fall back to), or something stopped it
    /// without a word. Nothing else started it again, so ThockBox stayed
    /// silent until sounds were turned off and on. A key is when that is
    /// noticed, so it tries again here, every few seconds at most: a
    /// restart takes the main thread for a moment, and one that fails
    /// keeps trying for a while by itself. Returns whether it runs now.
    private func reviveForKey() -> Bool {
        guard shouldRun, !heldBySleep else {
            klog.error("play requested but engine not running")
            return false
        }
        let now = uptime()
        guard restartRetry == nil, now - lastRevival >= revivalWait else { return false }
        lastRevival = now
        revivals += 1
        klog.error("a key or a click found the engine stopped; starting it again")
        restart()
        // Nothing to start: the next key to try waits twice as long. With
        // no device that answers (and, the Mac taken to be asleep, with a
        // picked one that doesn't, which isn't given up then) typing made
        // six more tries as soon as the last six were over, some fifteen
        // seconds each time, for as long as it lasted.
        if !engine.isRunning { revivalWait = min(revivalWait * 2, Self.longestRevivalWait) }
        return engine.isRunning
    }

    /// The least time between two such tries, and the most: what the wait
    /// grows to while none of them starts anything.
    static let revivalInterval: TimeInterval = 5
    static let longestRevivalWait: TimeInterval = 60
    private var revivalWait = revivalInterval
    private var lastRevival: TimeInterval = -.infinity
    /// How often a key started the engine again. For tests.
    private(set) var revivals = 0
    /// The clock `reviveForKey` goes by; tests replace it.
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// Stops the engine the way an outside failure does: it should still be
    /// running, and isn't. For tests.
    func stopUnderneath() {
        engine.stop()
    }

    /// One of the loaded set's sounds for this kind of key, at random, or
    /// nil if it has none.
    func sound(for keyClass: KeyClass, up: Bool) -> AVAudioPCMBuffer? {
        guard let sounds = up ? releaseSounds[keyClass] : pressSounds[keyClass] else { return nil }
        // Most kinds of key have one recording, and no need of a random
        // number (about 60 ns) to pick it.
        return sounds.count == 1 ? sounds[0] : sounds.randomElement()
    }

    /// The decoded sounds among `candidates`, one of which plays. A file
    /// that's gone or didn't decode (a recording deleted from a set's
    /// folder, say) is left out, so another on the list plays in its place:
    /// picked blindly, it made its key stay silent every few presses. A file
    /// listed twice is here twice, and comes up twice as often, as before.
    static func sounds(for candidates: [String], packID: String,
                       in buffers: [String: AVAudioPCMBuffer]) -> [AVAudioPCMBuffer] {
        candidates.compactMap { buffers["\(packID)/\($0)"] }
    }

    /// Voices still rendering a sound (for tests: they must free up again).
    var busyVoiceCount: Int { (voices + spatialVoices).filter(\.isSounding).count }

    /// The output's render clock in samples, or nil before it has rendered.
    /// Tests use it to tell a slow or stalled audio device (CI runners) from
    /// voices that never free up.
    var renderedSamples: Double? {
        engine.outputNode.lastRenderTime.map { Double($0.sampleTime) }
    }

    /// The output's audio unit. Tests lengthen its I/O cycle under a running
    /// engine, the way a device does when it changes mode.
    var outputUnit: AudioUnit? { engine.outputNode.audioUnit }

    // MARK: - Rendering in memory (tests)

    /// Makes the engine render into memory instead of to a sound device, so
    /// a test can look at what a sound really comes out as. It's the same
    /// graph, and nothing depends on the Mac's sound output, on what else
    /// plays there or on the time of a device's cycles: the tests that
    /// need a device are skipped where there is none. Nothing is asked of
    /// that output either (a device, a cycle length), and no timer looks
    /// for a pause or a stall. Before `start()`.
    func renderInMemory() throws {
        engine.stop()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.maxRenderFrames)
    }

    /// The next `frames` of output, left and right, rendered a cycle at a
    /// time the way a device asks for them. A sound's end is reported on
    /// the main queue, as ever: let the run loop turn before counting on
    /// a voice being free again.
    func render(frames: Int) throws -> (left: [Float], right: [Float]) {
        guard let cycle = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                           frameCapacity: Self.ioBufferFrames) else { return ([], []) }
        var left: [Float] = [], right: [Float] = []
        left.reserveCapacity(frames)
        right.reserveCapacity(frames)
        while left.count < frames {
            let wanted = AVAudioFrameCount(min(frames - left.count, Int(Self.ioBufferFrames)))
            guard try engine.renderOffline(wanted, to: cycle) == .success, cycle.frameLength > 0,
                  let data = cycle.floatChannelData else { break }
            let count = Int(cycle.frameLength)
            left += UnsafeBufferPointer(start: data[0], count: count)
            right += UnsafeBufferPointer(start: data[cycle.format.channelCount > 1 ? 1 : 0], count: count)
        }
        return (left, right)
    }

    /// The next voice in turn that isn't sounding. Only when every voice is
    /// busy (e.g. under a long ding) does the next one in turn get cut off.
    static func voiceIndex(next: Int, count: Int, isBusy: (Int) -> Bool) -> Int {
        (0..<count).lazy.map { (next + $0) % count }.first { !isBusy($0) } ?? next
    }

    private func play(buffer: AVAudioPCMBuffer, cents: Float, pan: Float, gain: Float) {
        lastSound = Date()
        if isIdlePaused { resumeFromIdle() }
        guard engine.isRunning else { return }
        let index = Self.voiceIndex(next: nextVoice, count: voiceCount) { voices[$0].isSounding }
        let voice = voices[index]
        nextVoice = (index + 1) % voiceCount
        voice.isSounding = true
        voice.varispeed.rate = pow(2, cents / 1_200)
        voice.varispeed.bypass = false
        voice.player.pan = pan
        voice.player.volume = gain
        voice.generation &+= 1
        let generation = voice.generation
        // .dataRendered, not .dataPlayedBack: the voice is free once its sound
        // has been rendered, and tracking playback out to the speakers cost
        // ~40% of the per-key CPU (`make bench`: ~1,700 -> ~1,100 us/key).
        voice.player.scheduleBuffer(buffer, at: nil, options: .interrupts,
                                    completionCallbackType: .dataRendered) { [weak voice] _ in
            DispatchQueue.main.async {
                guard let voice, voice.generation == generation else { return }
                voice.isSounding = false
                voice.varispeed.bypass = true
                voice.player.pan = 0
            }
        }
        if !voice.player.isPlaying { voice.player.play(at: Self.startNow) }
    }

    private func playSpatial(buffer: AVAudioPCMBuffer, cents: Float, x: Float, gain: Float) {
        lastSound = Date()
        if isIdlePaused { resumeFromIdle() }
        guard engine.isRunning, !spatialVoices.isEmpty else { return }
        lastPlaced = lastSound
        if !spatialInUse { spatialInUse = true }
        let key = ObjectIdentifier(buffer)
        guard let mono = monoBuffers[key] ?? Self.mono(buffer, format: monoFormat) else { return }
        monoBuffers[key] = mono
        let index = Self.voiceIndex(next: nextSpatialVoice, count: spatialVoices.count) { spatialVoices[$0].isSounding }
        let voice = spatialVoices[index]
        nextSpatialVoice = (index + 1) % spatialVoices.count
        voice.isSounding = true
        voice.player.rate = pow(2, cents / 1_200)
        voice.player.position = Self.spatialPosition(x: x, spread: stereoSpread)
        voice.player.volume = gain
        voice.generation &+= 1
        let generation = voice.generation
        voice.player.scheduleBuffer(mono, at: nil, options: .interrupts,
                                    completionCallbackType: .dataRendered) { [weak voice] _ in
            DispatchQueue.main.async {
                guard let voice, voice.generation == generation else { return }
                voice.isSounding = false
            }
        }
        if !voice.player.isPlaying { voice.player.play(at: Self.startNow) }
    }

    // MARK: - Output device

    /// Route audio to a specific output device (nil = system default),
    /// and start there: ThockBox points the engine only while sounds are
    /// on, and at launch this is what starts it, with the tries a start
    /// has. The device has tries of its own: those that failed on the
    /// last one were counted against it.
    func setOutputDevice(_ deviceID: AudioDeviceID?, starting: Bool = false) {
        outputDeviceChanges += 1
        outputDeviceID = deviceID
        shouldRun = true
        if starting { startedAsleep = isSleeping }
        forgetTries()
        engine.stop()
        var id = deviceID ?? AudioDevices.defaultOutputDevice()
        if !engine.isInManualRenderingMode, let unit = engine.outputNode.audioUnit, id != kAudioObjectUnknown {
            let err = AudioUnitSetProperty(unit,
                                           kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global,
                                           0,
                                           &id,
                                           UInt32(MemoryLayout<AudioDeviceID>.size))
            if err != noErr {
                klog.error("could not select output device \(id, privacy: .public): \(err, privacy: .public)")
            }
        }
        restart()
        if starting, engine.isRunning {
            lastSound = Date()
            lastPlaced = lastSound
            spatialInUse = spatial && !isSleeping
        }
    }
}
