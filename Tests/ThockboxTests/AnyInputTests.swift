import AVFoundation
import XCTest
@testable import Thockbox

/// What nobody writes on purpose: a config.json, a pack.json, a recording
/// and saved settings made of anything at all, thousands of each. Every one
/// is read or refused, and none crashes or plays something that isn't
/// sound. The same ones each run, so a failure can be found again.
///
/// A run takes a few seconds. `FUZZ=20 swift test --filter AnyInputTests`
/// makes twenty times as many of each, for a longer look.
final class AnyInputTests: XCTestCase {
    private static let depth = max(1, Int(ProcessInfo.processInfo.environment["FUZZ"] ?? "") ?? 1)

    /// SplitMix64: the same sequence from the same seed.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private var work: URL!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("AnyInputTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    // MARK: - JSON of any shape

    private static let numbers = [
        "0", "-1", "1", "12.5", "250", "4.9", "5", "30000", "10001", "1e9", "-1e9", "1e308", "-1e308",
        "1.7e308", "-1.7e308", "9223372036854775807", "9223372036854775808", "-9223372036854775809",
        "-0.0", "1e-320", "0.0000001", "4294967296", "2147483648",
    ]
    private static let words = [
        "", " ", "a.wav", "b.wav", "missing.wav", "../a.wav", "/etc/hosts", "sub/a.wav", ".", "..",
        "name", "default", "space", "KeyA", "Space", "Enter", "57", "28", "14", "-3", "99999999999999999999",
        "\u{0}", "é", String(repeating: "x", count: 300),
    ]

    /// The words as JSON, quotes and all.
    private static let quoted = words.map { word in
        String(String(decoding: try! JSONSerialization.data(withJSONObject: [word]), as: UTF8.self).dropFirst().dropLast())
    }

    private func text(_ dice: inout Dice) -> String { Self.quoted.randomElement(using: &dice)! }

    private func number(_ dice: inout Dice) -> String { Self.numbers.randomElement(using: &dice)! }

    private func list(_ dice: inout Dice, upTo most: Int, _ item: (inout Dice) -> String) -> String {
        "[" + (0..<Int.random(in: 0...most, using: &dice)).map { _ in item(&dice) }.joined(separator: ",") + "]"
    }

    /// Any JSON value, lists and groups a few levels deep.
    private func anything(_ dice: inout Dice, depth: Int = 0) -> String {
        switch Int.random(in: 0..<(depth < 3 ? 10 : 6), using: &dice) {
        case 0: return "null"
        case 1: return Bool.random(using: &dice) ? "true" : "false"
        case 2, 3: return text(&dice)
        case 4, 5: return number(&dice)
        case 6: return list(&dice, upTo: 3) { self.number(&$0) }
        case 7: return list(&dice, upTo: 3) { dice in self.list(&dice, upTo: 3) { self.number(&$0) } }
        case 8: return list(&dice, upTo: 3) { self.anything(&$0, depth: depth + 1) }
        default:
            let entries = (0..<Int.random(in: 0...3, using: &dice)).map { _ in
                "\(text(&dice)):\(anything(&dice, depth: depth + 1))"
            }
            return "{" + entries.joined(separator: ",") + "}"
        }
    }

    /// What the entry usually is, most of the time; anything, the rest.
    private func mostly(_ dice: inout Dice, oneIn rarely: Int = 4, _ usual: (inout Dice) -> String) -> String {
        Int.random(in: 0..<rarely, using: &dice) == 0 ? anything(&dice) : usual(&dice)
    }

    private func group(_ entries: [(String, String)]) -> String {
        "{" + entries.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}"
    }

    // MARK: - Mechvibes packs

    private func mechvibesConfig(_ dice: inout Dice) -> String {
        var entries: [(String, String)] = []
        if Bool.random(using: &dice) { entries.append(("name", mostly(&dice) { self.text(&$0) })) }
        if Bool.random(using: &dice) { entries.append(("audio_file", mostly(&dice) { self.text(&$0) })) }
        if Bool.random(using: &dice) { entries.append(("sound", mostly(&dice) { self.text(&$0) })) }
        let pair: (inout Dice) -> String = { "[\(self.number(&$0)),\(self.number(&$0))]" }
        if Int.random(in: 0..<3, using: &dice) > 0 {
            entries.append(("definitions", mostly(&dice) { dice in
                let keys = (0..<Int.random(in: 0...6, using: &dice)).map { _ in
                    "\(self.text(&dice)):" + self.mostly(&dice) { dice in
                        var definition: [(String, String)] = []
                        if Bool.random(using: &dice) { definition.append(("audio_file", self.text(&dice))) }
                        if Bool.random(using: &dice) {
                            definition.append(("timing", self.mostly(&dice) { self.list(&$0, upTo: 3, pair) }))
                        }
                        return self.group(definition)
                    }
                }
                return "{" + keys.joined(separator: ",") + "}"
            }))
        }
        if Int.random(in: 0..<3, using: &dice) > 0 {
            entries.append(("defines", mostly(&dice) { dice in
                let keys = (0..<Int.random(in: 0...6, using: &dice)).map { _ in
                    "\(self.text(&dice)):" + self.mostly(&dice) { Bool.random(using: &$0) ? pair(&$0) : self.text(&$0) }
                }
                return "{" + keys.joined(separator: ",") + "}"
            }))
        }
        return group(entries)
    }

    private func tone(frames: Int, channels: UInt32 = 2, rate: Double = 48_000) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(frames, 1))))
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(channels) {
            for i in 0..<frames { buffer.floatChannelData![channel][i] = 0.3 * sin(Float(i) * 0.2) }
        }
        return buffer
    }

    /// A config.json is read, or refused with a reason. And every part of
    /// the recording it names is within the recording.
    func testAConfigOfAnythingIsReadOrRefused() throws {
        var dice = Dice(state: 1)
        let source = try tone(frames: 4_800)
        var read = 0
        for _ in 0..<2_000 * Self.depth {
            let config = mechvibesConfig(&dice)
            guard let plan = try? MechvibesPack.plan(config: Data(config.utf8)) else { continue }
            read += 1
            XCTAssertNotEqual(plan.name, "", config)
            XCTAssertTrue(plan.clips.contains { !$0.up }, config)
            for clip in plan.clips {
                guard let slice = MechvibesPack.slice(source, clip.span) else { continue }
                XCTAssertLessThanOrEqual(slice.frameLength, source.frameLength, config)
                XCTAssertGreaterThan(slice.frameLength, 0, config)
            }
        }
        XCTAssertGreaterThan(read, 100, "the test made configs that can be read")
    }

    /// The part of a recording between any two times is within it.
    func testAnySpanOfARecordingIsWithinIt() throws {
        var dice = Dice(state: 2)
        let times: [Double] = [
            -.infinity, -.greatestFiniteMagnitude, -1e18, -1, -0.0, 0, .leastNonzeroMagnitude, 0.01, 4.9, 5, 50,
            99.99, 100, 101, 10_000, 10_001, 1e18, .greatestFiniteMagnitude, .infinity,
        ]
        for frames in [0, 1, 239, 240, 4_800] {
            for rate in [8_000.0, 44_100, 48_000, 192_000] {
                let source = try tone(frames: frames, channels: UInt32.random(in: 1...2, using: &dice), rate: rate)
                XCTAssertLessThanOrEqual(MechvibesPack.slice(source, nil)?.frameLength ?? 0, source.frameLength)
                for lower in times {
                    for upper in times where upper >= lower {
                        let slice = MechvibesPack.slice(source, lower...upper)
                        XCTAssertLessThanOrEqual(slice?.frameLength ?? 0, source.frameLength, "\(lower)...\(upper)")
                    }
                }
            }
        }
    }

    // MARK: - Recordings

    /// A recording of any length and shape: silence, a single sample, a
    /// steady level, clicks, noise, as loud as a sample is let be.
    private func recording(_ dice: inout Dice) throws -> AVAudioPCMBuffer {
        let rate = [8_000.0, 11_025, 22_050, 44_100, 48_000, 96_000, 192_000].randomElement(using: &dice)!
        let frames = [0, 1, 2, 7, Int(rate * 0.002), Int(rate * 0.01) - 1, Int(rate * 0.01), Int(rate * 0.016),
                      Int.random(in: 0...Int(rate * 0.2), using: &dice)].randomElement(using: &dice)!
        let channels = UInt32.random(in: 1...2, using: &dice)
        let buffer = try tone(frames: frames, channels: channels, rate: rate)
        let kind = Int.random(in: 0..<7, using: &dice)
        let level = [0, 1e-30, 1e-6, 0.01, 0.5, 1, 12, SoundEngine.wildestSample].randomElement(using: &dice)!
        for channel in 0..<Int(channels) {
            let silent = kind == 6 && channel == 0
            for i in 0..<frames {
                let value: Float
                switch kind {
                case 0: value = 0
                case 1: value = level
                case 2: value = i == frames / 2 ? level : 0
                case 3: value = i % max(1, frames / 5) == 0 ? -level : 0
                case 4: value = Float.random(in: -1...1, using: &dice) * level
                case 5: value = Float.random(in: -1...1, using: &dice) * level * exp(-Float(i) / Float(rate) * 80)
                default: value = silent ? 0 : Float.random(in: -1...1, using: &dice) * level
                }
                buffer.floatChannelData![channel][i] = value
            }
        }
        return buffer
    }

    private func isSound(_ buffer: AVAudioPCMBuffer) -> Bool {
        (0..<Int(buffer.format.channelCount)).allSatisfy { channel in
            (0..<Int(buffer.frameLength)).allSatisfy { abs(buffer.floatChannelData![channel][$0]) <= 4 * SoundEngine.wildestSample }
        }
    }

    /// Leveling and trimming take a recording of any length and shape, and
    /// give back sound: a level that's a number, and no more of the
    /// recording than there was.
    func testARecordingOfAnyShapeIsLeveledAndTrimmed() throws {
        var dice = Dice(state: 3)
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        for round in 0..<1_000 * Self.depth {
            let buffers = try (0..<Int.random(in: 1...3, using: &dice)).map { _ in try recording(&dice) }
            let peaks = buffers.map(SoundEngine.samplePeak)
            let gain = SoundEngine.normalizingGain(for: buffers, allPeaks: peaks)
            XCTAssertTrue(gain.isFinite && gain > 0, "round \(round): gain \(gain)")
            for buffer in buffers {
                let level = SoundEngine.loudestLevel(buffer)
                XCTAssertTrue(level.isFinite && level >= 0, "round \(round): level \(level)")
                let trimmed = SoundEngine.trimNoise(buffer)
                XCTAssertLessThanOrEqual(trimmed.frameLength, buffer.frameLength, "round \(round)")
                XCTAssertTrue(isSound(trimmed), "round \(round)")
                XCTAssertLessThanOrEqual(SoundEngine.samplePeak(trimmed), SoundEngine.samplePeak(buffer) * 1.0001, "round \(round)")
                let copy = try XCTUnwrap(SoundEngine.copy(trimmed, scaledBy: gain))
                XCTAssertEqual(copy.frameLength, trimmed.frameLength)
                if buffer.format.sampleRate == 48_000 {
                    XCTAssertEqual(SoundEngine.mono(buffer, format: mono)?.frameLength, buffer.frameLength)
                }
                XCTAssertEqual(SoundEngine.silenceBrokenSamples(in: buffer), 0, "round \(round): none of these is broken")
            }
        }
    }

    // MARK: - Sets

    /// A pack.json of anything, in a folder with two recordings ("a.wav"
    /// and "sub/a.wav") and a file that isn't one ("b.wav"). One entry in
    /// twelve is of the wrong kind, and half the files it lists aren't there.
    private func manifest(_ dice: inout Dice, id: String) -> String {
        let file: (inout Dice) -> String = { dice in
            Bool.random(using: &dice) ? ["\"a.wav\"", "\"sub/a.wav\""].randomElement(using: &dice)! : self.text(&dice)
        }
        let files: (inout Dice) -> String = { dice in self.list(&dice, upTo: 4, file) }
        var entries: [(String, String)] = []
        if Int.random(in: 0..<10, using: &dice) > 0 { entries.append(("id", mostly(&dice, oneIn: 12) { _ in "\"\(id)\"" })) }
        if Int.random(in: 0..<10, using: &dice) > 0 { entries.append(("name", mostly(&dice, oneIn: 12) { self.text(&$0) })) }
        if Bool.random(using: &dice) { entries.append(("gainDb", mostly(&dice, oneIn: 12) { self.number(&$0) })) }
        if Bool.random(using: &dice) { entries.append(("attribution", mostly(&dice, oneIn: 12) { self.text(&$0) })) }
        entries.append(("keys", mostly(&dice, oneIn: 12) { dice in
            let classes = ["default", "default", "default", "space", "enter", "backspace", "row0", "row4", "nothing"]
            let chosen = Set((0..<Int.random(in: 1...4, using: &dice)).map { _ in classes.randomElement(using: &dice)! })
            return self.group(chosen.sorted().map { name in
                (name, self.mostly(&dice, oneIn: 12) { dice in
                    var sounds = [("down", self.mostly(&dice, oneIn: 12, files))]
                    if Bool.random(using: &dice) { sounds.append(("up", self.mostly(&dice, oneIn: 12, files))) }
                    return self.group(sounds)
                })
            })
        }))
        return group(entries)
    }

    /// Every pack.json is read or skipped, and a set that's read loads and
    /// plays: sound or nothing, whatever its files are.
    func testASetOfAnythingLoadsAndPlaysOrIsSkipped() throws {
        var dice = Dice(state: 4)
        let recordings = [work.appendingPathComponent("one.wav"), work.appendingPathComponent("two.wav")]
        for (file, rate) in zip(recordings, [48_000.0, 44_100]) {
            let click = try tone(frames: Int(rate * 0.03), rate: rate)
            try AVAudioFile(forWriting: file, settings: click.format.settings).write(from: click)
        }
        for index in 0..<400 * Self.depth {
            let folder = work.appendingPathComponent("set-\(index)")
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: recordings[0], to: folder.appendingPathComponent("a.wav"))
            try FileManager.default.copyItem(at: recordings[1], to: folder.appendingPathComponent("sub/a.wav"))
            try Data("not a recording".utf8).write(to: folder.appendingPathComponent("b.wav"))
            try Data(manifest(&dice, id: "set-\(index)").utf8).write(to: folder.appendingPathComponent("pack.json"))
        }
        for file in recordings { try FileManager.default.removeItem(at: file) }
        let sets = SoundPack.discover(in: work)
        XCTAssertGreaterThan(sets.count, 20, "the test made sets that can be read")
        XCTAssertEqual(Set(sets.map(\.id)).count, sets.count, "one of each id")

        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.volume = 1
        try engine.start()
        defer { engine.stop() }
        var played = 0
        for set in sets {
            XCTAssertFalse(set.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, set.id)
            XCTAssertTrue(SoundPackManifest.gainRange.contains(set.manifest.gainDb ?? 0), "\(set.id): \(String(describing: set.manifest.gainDb))")
            engine.load(pack: set)
            for keyClass in KeyClass.allCases {
                for up in [false, true] where engine.playKey(keyClass: keyClass, up: up, x: 0.5) { played += 1 }
            }
            let out = try engine.render(frames: 1_024)
            for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
            XCTAssertTrue((out.left + out.right).allSatisfy { abs($0) <= 64 }, "\(set.id) played something that isn't sound")
        }
        XCTAssertGreaterThan(played, 100, "the test made sets that play")
    }

    // MARK: - Saved settings

    /// Any value a settings file can hold.
    private func savedValue(_ dice: inout Dice, depth: Int = 0) -> Any {
        let numbers: [Double] = [0, 1, -1, 0.5, 60, 1_440, -1e9, 1e19, -1e19, 1e300, .greatestFiniteMagnitude]
        switch Int.random(in: 0..<(depth < 2 ? 12 : 8), using: &dice) {
        case 0: return Bool.random(using: &dice)
        case 1: return numbers.randomElement(using: &dice)!
        case 2: return [Int.min, -1, 0, 1, 7, 24 * 60, Int.max].randomElement(using: &dice)!
        case 3: return Self.words.randomElement(using: &dice)!
        case 4: return Date(timeIntervalSince1970: [0, 1.9e9, 2.1e9, -6e10, 2.5e11, 1e19].randomElement(using: &dice)!)
        case 5: return Data((0..<Int.random(in: 0...8, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) })
        case 6: return Data(anything(&dice).utf8)
        case 7: return Float(numbers.randomElement(using: &dice)!)
        case 8, 9: return (0..<Int.random(in: 0...4, using: &dice)).map { _ in savedValue(&dice, depth: depth + 1) }
        default:
            var group: [String: Any] = [:]
            for _ in 0..<Int.random(in: 0...4, using: &dice) {
                group[Self.words.randomElement(using: &dice)!] = savedValue(&dice, depth: depth + 1)
            }
            return group
        }
    }

    /// Everything ThockBox saves, written as anything else: the wrong kind
    /// of value, or the right kind and far out of range. The app starts on
    /// them, with each setting within what it can be, and goes on working:
    /// a set loads, keys are counted, and the settings are saved again.
    /// (As far as a test goes: the app's own start, with its hotkeys and
    /// its sound device, isn't run here.)
    @MainActor
    func testSavedSettingsOfAnyKindStartTheApp() throws {
        var dice = Dice(state: 5)
        let keys = Array(Set(SettingsTransfer.keys).union(SavedSettingsCensusTests.staysOnThisMac.keys)).sorted()
        XCTAssertGreaterThan(keys.count, 60)
        let sounds = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
        var travelled = 0
        for round in 0..<60 * Self.depth {
            let suite = TestStore.name()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            for key in keys where Int.random(in: 0..<3, using: &dice) > 0 {
                defaults.set(savedValue(&dice), forKey: key)
            }
            // The keys below would each tap the trackpad of the Mac the tests run on.
            defaults.set(false, forKey: "hapticFeedback")

            let state = AppState(defaults: defaults)
            XCTAssertTrue((0...1).contains(state.volume), "round \(round): volume \(state.volume)")
            XCTAssertTrue((-1...1).contains(state.toneX) && (-1...1).contains(state.toneY), "round \(round)")
            XCTAssertTrue((0...150).contains(state.pitchVariation), "round \(round)")
            XCTAssertTrue((0..<24 * 60).contains(state.quietStart) && (0..<24 * 60).contains(state.quietEnd), "round \(round)")
            XCTAssertGreaterThanOrEqual(state.idleTimeoutMinutes, 0, "round \(round)")

            // Whatever set they name, one loads.
            state.reloadPacks(bundled: sounds, added: work.appendingPathComponent("none"))
            XCTAssertNotNil(state.playingPack, "round \(round)")
            state.selectedPackID = try XCTUnwrap(state.packs.last).id
            XCTAssertNotNil(state.playingPack, "round \(round)")

            for code in [UInt16(0), 36, 49, 51, 122] {
                state.handle(.keyDown(keycode: code, isRepeat: false, flags: []))
                state.handle(.keyUp(keycode: code))
            }
            state.stats.flush()
            _ = state.stats.shown.wordsPerMinute
            _ = state.stats.shown.bestDay
            _ = state.stats.shown.dailyAverage
            _ = state.stats.shown.streak()
            _ = state.stats.shown.lastWeek()
            _ = state.stats.shown.csv()
            // What a launch reads before any of that.
            _ = WelcomeWindow.isNeeded(defaults: defaults)
            _ = MainWindow.launchWindowAsksForAccess(defaults: defaults)
            let notes = "## 9.9.9\n- New.\n\n## 1.0\n- Old.\n"
            _ = WhatsNew.unseen(defaults: defaults, version: "9.9.9", changelog: notes)
            _ = WhatsNew.afterLaunch(defaults: defaults, usedBefore: true, unattended: Bool.random(using: &dice),
                                     version: "9.9.9", changelog: notes)

            // Exported and brought back in, where a file can hold them: a
            // date ten billion years off can't be written down in one.
            let other = TestStore.name()
            let target = try XCTUnwrap(UserDefaults(suiteName: other))
            defer { target.removePersistentDomain(forName: other) }
            if let exported = try? SettingsTransfer.export(from: defaults),
               (try? SettingsTransfer.importSettings(exported, into: target)) != nil {
                travelled += 1
                let there = AppState(defaults: target)
                XCTAssertTrue((0...1).contains(there.volume), "round \(round): volume \(there.volume)")
            }
        }
        XCTAssertGreaterThan(travelled, 3, "the test made settings that can be exported")
    }
}
