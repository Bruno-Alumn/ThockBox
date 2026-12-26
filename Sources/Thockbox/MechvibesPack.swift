import AVFoundation

/// Imports a Mechvibes sound pack (github.com/hainguyents13/mechvibes): a
/// folder with a config.json and its audio. Both config formats are read:
///
/// - v2 ("definitions"): keys named like "KeyA" or "Space", each with
///   [[pressStart, pressEnd], [releaseStart, releaseEnd]] in milliseconds,
///   in one shared audio file or a file of its own.
/// - v1 ("defines"): keys as scancodes, each [start, length] in one sprite
///   file ("single") or the name of its own file ("multi").
///
/// Each slice is written out as a WAV in a user pack, so the result loads,
/// trims and loudness-matches like any other switch set.
enum MechvibesPack {
    struct Clip: Hashable {
        let keyClass: KeyClass
        let up: Bool
        let file: String
        /// Milliseconds into `file`; nil means the whole file.
        let span: ClosedRange<Double>?
    }

    static func isPack(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path)
    }

    /// The pack's name and every sound it defines, from its config.json.
    static func plan(config data: Data) throws -> (name: String?, clips: [Clip]) {
        guard let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UserPacks.ImportError(errorDescription: "The pack's config.json couldn't be read.")
        }
        // An empty name would be a blank row in every list of sets; the
        // folder's name is used for one that's missing.
        let name = (config["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var clips: [Clip] = []

        // A key left empty (null) is skipped like any other the pack doesn't
        // define. One such key used to make the whole pack unreadable.
        if let definitions = config["definitions"] as? [String: Any],
           definitions.values.contains(where: { $0 is [String: Any] }) {
            let shared = config["audio_file"] as? String
            // What each key says: its recording, and which parts of it are
            // its press and its release.
            var keys: [(keyClass: KeyClass, file: String, timing: [[Double]])] = []
            for (code, value) in inOrder(definitions) {
                guard let definition = value as? [String: Any],
                      let file = definition["audio_file"] as? String ?? shared else { continue }
                // Each part by itself: a release that isn't there (null)
                // left the key without its press. Without a press that can
                // be read there's no timing: a release alone is no key.
                let pairs = (definition["timing"] as? [Any])?.map { $0 as? [Double] } ?? []
                let timing = pairs.first.flatMap { $0 } == nil ? [] : pairs.map { $0 ?? [] }
                keys.append((keyClass(forCode: code), file, timing))
            }
            func parts(_ timing: [[Double]]) -> [(up: Bool, span: ClosedRange<Double>)] {
                timing.prefix(2).enumerated().compactMap { index, pair in
                    pair.count == 2 && pair[1] > pair[0] ? (index == 1, pair[0]...pair[1]) : nil
                }
            }
            // By the file, however it's spelled ("a.wav", "./a.wav").
            func path(_ file: String) -> String {
                URL(fileURLWithPath: "/").appendingPathComponent(file).standardizedFileURL.path
            }
            // A recording that keys' presses are cut from in different
            // places holds several keys. Presses that overlap are of one
            // click, cut shorter for some.
            var presses: [String: (firstEnd: Double, lastStart: Double)] = [:]
            for key in keys {
                guard let press = parts(key.timing).first(where: { !$0.up })?.span else { continue }
                let so = presses[path(key.file)] ?? (press.upperBound, press.lowerBound)
                presses[path(key.file)] = (min(so.firstEnd, press.upperBound), max(so.lastStart, press.lowerBound))
            }
            let severalKeys = Set(presses.filter { $0.value.firstEnd <= $0.value.lastStart }.keys)
            for key in keys {
                // No timing, or none that can be read, is the whole file:
                // one click for every key, or a file of the key's own. Not
                // the whole of a recording several keys are cut from, which
                // is every key in it, played for this one.
                if key.timing.isEmpty, !severalKeys.contains(path(key.file)) {
                    clips.append(Clip(keyClass: key.keyClass, up: false, file: key.file, span: nil))
                }
                for (up, span) in parts(key.timing) {
                    clips.append(Clip(keyClass: key.keyClass, up: up, file: key.file, span: span))
                }
            }
        } else if let defines = config["defines"] as? [String: Any] {
            let sprite = config["sound"] as? String
            for (code, value) in inOrder(defines) {
                let keyClass = Int(code).map(keyClass(forScancode:)) ?? .default
                if let file = value as? String {
                    clips.append(Clip(keyClass: keyClass, up: false, file: file, span: nil))
                } else if let slice = value as? [Double], slice.count == 2, slice[1] > 0, let sprite {
                    clips.append(Clip(keyClass: keyClass, up: false, file: sprite, span: slice[0]...(slice[0] + slice[1])))
                }
            }
        } else {
            throw UserPacks.ImportError(errorDescription: "This config.json doesn't look like a Mechvibes pack.")
        }
        guard clips.contains(where: { !$0.up }) else {
            throw UserPacks.ImportError(errorDescription: "The pack doesn't define any key sounds.")
        }
        return (name?.isEmpty == false ? name : nil, clips)
    }

    /// A config.json's keys in the order of their names ("9" before "10").
    /// As they come out of the file they're in a different order at each
    /// launch, and the order decides which sounds are numbered first and
    /// which recordings there's still room for: the same pack was added
    /// one time and refused the next.
    static func inOrder(_ keys: [String: Any]) -> [(key: String, value: Any)] {
        keys.sorted { one, other in
            switch one.key.compare(other.key, options: .numeric) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return one.key < other.key
            }
        }
    }

    /// The most sound a pack's recordings come to, in samples as they're
    /// held once read (four bytes each): ten minutes of stereo at 48 kHz,
    /// about 230 MB. One recording often holds every key a few tenths of
    /// a second apart, so it can run a minute or two, and each was read
    /// whole whatever its length: ten minutes took 254 MB and stopped the
    /// app while it was read, and an hour would take six times that.
    static let mostSamples = 10 * 60 * 48_000 * 2

    static func importPack(from folder: URL, into directory: URL, mostSamples: Int = mostSamples,
                           mostSeconds: TimeInterval = UserPacks.mostSeconds) throws -> String {
        let config = folder.appendingPathComponent("config.json")
        guard (UserPacks.size(of: config) ?? .max) <= UserPacks.largestManifest else {
            throw UserPacks.ImportError(errorDescription: "This pack's config.json is larger than a pack's can be.")
        }
        let plan = try plan(config: Data(contentsOf: config))
        // Each sound is a slice written out as a file of its own. A pack
        // has a press and a release for each key at most; a config.json
        // with thousands isn't a keyboard (see UserPacks.mostSounds).
        let sounds = Set(plan.clips.map { Clip(keyClass: .default, up: $0.up, file: $0.file, span: $0.span) }).count
        guard sounds <= UserPacks.mostSounds else {
            throw UserPacks.ImportError.tooMany("This pack defines \(sounds.formatted()) sounds.")
        }
        let (id, pack) = try UserPacks.makeFolder(named: plan.name ?? folder.lastPathComponent, in: directory)
        do {
            // By the file, not by how the config.json spells it: "a.wav"
            // and "./a.wav" are one recording, and were read once each.
            var audio: [String: AVAudioPCMBuffer] = [:]
            var held = 0
            // And what's cut from them, which has the same room: each sound
            // is a file in the set, held whole while the set is in use. A
            // short recording cut into hundreds of long keys that overlap
            // came to far more than the recording.
            var cut = 0
            // And in seconds, which is what a set's sounds are held by
            // once it plays, whatever they were recorded at: a set that
            // was added here can be exported and added again.
            var seconds: TimeInterval = 0
            // Many keys share one recording, often across rows; write each
            // slice once and point every key that uses it at the same file.
            struct Slice: Hashable { let file: String; let span: ClosedRange<Double>?; let up: Bool }
            var written: [Slice: String?] = [:]
            var files: [(Clip, String)] = []
            // Community packs often name a file or two that isn't there.
            // Those keys fall back to the pack's other sounds; the import
            // fails only if nothing usable is left.
            var unusable: [String: Error] = [:]
            for clip in plan.clips where unusable[clip.file] == nil {
                let key = Slice(file: clip.file, span: clip.span, up: clip.up)
                if written[key] == nil {
                    let source: AVAudioPCMBuffer
                    let path = folder.appendingPathComponent(clip.file).standardizedFileURL.path
                    if let read = audio[path] {
                        source = read
                    } else {
                        do {
                            source = try decode(clip.file, in: folder, room: mostSamples - held)
                        } catch {
                            klog.error("Mechvibes import: skipping \(clip.file, privacy: .public): \(error.localizedDescription, privacy: .public)")
                            unusable[clip.file] = error
                            continue
                        }
                        // What was set aside for it, which is what it said
                        // it holds: a file can hold far less than that.
                        held += Int(source.frameCapacity) * Int(source.format.channelCount)
                        audio[path] = source
                    }
                    var name: String?
                    if let slice = slice(source, clip.span) {
                        cut += Int(slice.frameLength) * Int(slice.format.channelCount)
                        seconds += Double(slice.frameLength) / slice.format.sampleRate
                        guard cut <= mostSamples, UserPacks.fits(seconds, in: mostSeconds) else {
                            throw UserPacks.ImportError(errorDescription:
                                "This pack's sounds come to more than about ten minutes in all.")
                        }
                        name = "\(clip.up ? "release" : "press")-\(written.count + 1).wav"
                        try write(slice, to: pack.appendingPathComponent(name!))
                    }
                    written[key] = .some(name)
                }
                if let name = written[key] ?? nil { files.append((clip, name)) }
            }
            let manifest: SoundPackManifest
            do {
                manifest = try self.manifest(id: id, name: plan.name ?? folder.lastPathComponent, clips: files)
            } catch {
                // Say what went wrong with the files, not just that no sounds are left.
                throw unusable.sorted { $0.key < $1.key }.first?.value ?? error
            }
            try UserPacks.write(manifest, to: pack)
            return id
        } catch {
            try? FileManager.default.removeItem(at: pack)
            throw error
        }
    }

    /// Specials get their own sounds, rows theirs, and any key without one
    /// draws from every non-special press (and release) sound.
    static func manifest(id: String, name: String, clips: [(Clip, String)]) throws -> SoundPackManifest {
        var down: [KeyClass: [String]] = [:]
        var up: [KeyClass: [String]] = [:]
        let specials: Set<KeyClass> = [.space, .enter, .backspace]
        for (clip, file) in clips {
            var targets = [clip.keyClass]
            if !specials.contains(clip.keyClass) && clip.keyClass != .default { targets.append(.default) }
            for target in targets {
                if clip.up {
                    up[target, default: []].append(file)
                } else {
                    down[target, default: []].append(file)
                }
            }
        }
        guard down[.default]?.isEmpty == false else {
            throw UserPacks.ImportError(errorDescription: "The pack has no sounds for ordinary keys.")
        }
        var keys: [String: SoundPackManifest.KeySounds] = [:]
        for (keyClass, files) in down {
            keys[keyClass.rawValue] = .init(down: Array(Set(files)).sorted(),
                                            up: up[keyClass].map { Array(Set($0)).sorted() })
        }
        return SoundPackManifest(id: id, name: name, attribution: "Imported Mechvibes pack",
                                 license: nil, keys: keys, gainDb: nil)
    }

    // MARK: - Audio

    /// Reads a recording whole, if it's no more than `room` samples: what
    /// is left of `mostSamples` after the pack's other recordings.
    private static func decode(_ name: String, in folder: URL, room: Int) throws -> AVAudioPCMBuffer {
        let url = folder.appendingPathComponent(name).standardizedFileURL
        guard url.path.hasPrefix(folder.standardizedFileURL.path + "/"),
              FileManager.default.fileExists(atPath: url.path) else {
            throw UserPacks.ImportError(errorDescription: "The pack's sound file \(name) is missing.")
        }
        let unreadable = UserPacks.ImportError(errorDescription:
            "Couldn't read \(url.lastPathComponent). This version of macOS may not support its audio format.")
        // Not a pipe, which is never done being opened (UserPacks.isFile).
        guard UserPacks.isFile(url), let file = try? AVAudioFile(forReading: url) else { throw unreadable }
        // A damaged or made-up file can claim more audio than a buffer
        // holds (a 4 KB file saying it runs for years): that length
        // doesn't fit the buffer's count, and converting it crashed.
        guard let capacity = AVAudioFrameCount(exactly: file.length) else { throw unreadable }
        // Before any of it is read.
        let samples = Int(capacity).multipliedReportingOverflow(by: Int(file.processingFormat.channelCount))
        guard !samples.overflow, samples.partialValue <= room else {
            throw UserPacks.ImportError(errorDescription:
                "\(url.lastPathComponent) is too long to add. A pack's recordings can come to about ten minutes in all.")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity),
              (try? file.read(into: buffer)) != nil else { throw unreadable }
        // The slices are written as 16-bit files, where a sample that
        // isn't a number comes out as anything: a bang at full scale.
        SoundEngine.silenceBrokenSamples(in: buffer)
        return buffer
    }

    /// The span's frames with a short fade-out, or nil if it's silent, too
    /// short to be a key, or longer than one (see UserPacks.longestSound):
    /// a key given the pack's whole recording would play every key in it.
    static func slice(_ source: AVAudioPCMBuffer, _ span: ClosedRange<Double>?) -> AVAudioPCMBuffer? {
        let rate = source.format.sampleRate
        let total = Int(source.frameLength)
        // A config.json can say anything: a time before the start, past the
        // end, or too large to be a frame number at all. Each is kept within
        // the recording; they used to read outside it or crash the import.
        func frame(_ milliseconds: Double) -> Int {
            Int(min(max(milliseconds / 1000 * rate, 0), Double(total)))
        }
        let start = span.map { frame($0.lowerBound) } ?? 0
        let end = span.map { frame($0.upperBound) } ?? total
        let frames = end - start
        guard frames >= Int(rate * 0.005), Double(frames) <= rate * UserPacks.longestSound,
              let out = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: AVAudioFrameCount(frames)),
              let from = source.floatChannelData, let to = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        let fade = min(frames, Int(rate * 0.003))
        var peak: Float = 0
        for channel in 0..<Int(source.format.channelCount) {
            for i in 0..<frames {
                var sample = from[channel][start + i]
                if i >= frames - fade { sample *= Float(frames - i) / Float(fade) }
                to[channel][i] = sample
                peak = max(peak, abs(sample))
            }
        }
        return peak > 1e-4 ? out : nil
    }

    private static func write(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: buffer.format.sampleRate,
            AVNumberOfChannelsKey: buffer.format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: buffer.format.commonFormat,
                                   interleaved: buffer.format.isInterleaved)
        try file.write(from: buffer)
    }

    // MARK: - Key names

    /// v2 names (KeyboardEvent.code) to rows, laid out like a Mac keyboard.
    static func keyClass(forCode code: String) -> KeyClass {
        switch code {
        case "Space": return .space
        case "Enter", "NumpadEnter": return .enter
        case "Backspace", "Delete": return .backspace
        case "Escape", "Backquote", "Minus", "Equal", "IntlBackslash": return .row0
        case "Tab", "BracketLeft", "BracketRight", "Backslash": return .row1
        case "CapsLock", "Semicolon", "Quote": return .row2
        case "ShiftLeft", "ShiftRight", "Comma", "Period", "Slash": return .row3
        case "ControlLeft", "ControlRight", "AltLeft", "AltRight", "MetaLeft", "MetaRight",
             "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Fn": return .row4
        default: break
        }
        if code.hasPrefix("Digit") || (code.hasPrefix("F") && Int(code.dropFirst()) != nil) { return .row0 }
        if code.hasPrefix("Key"), let letter = code.last {
            if "QWERTYUIOP".contains(letter) { return .row1 }
            if "ASDFGHJKL".contains(letter) { return .row2 }
            if "ZXCVBNM".contains(letter) { return .row3 }
        }
        return .default
    }

    /// v1 scancodes (iohook, PC set 1) to rows.
    static func keyClass(forScancode code: Int) -> KeyClass {
        switch code {
        case 57: return .space
        case 28, 3612: return .enter
        case 14, 3667: return .backspace
        case 1...13, 41, 59...68, 87, 88: return .row0
        case 15...27, 43: return .row1
        case 30...40, 58: return .row2
        case 42, 44...54: return .row3
        case 29, 56, 3613, 3640, 3675, 3676, 57416, 57419, 57421, 57424: return .row4
        default: return .default
        }
    }
}
