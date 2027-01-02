import AVFoundation
import Foundation

/// Switch sets made from the user's own recordings. Each is a folder in
/// ~/Library/Application Support/ThockBox/Sounds/ with the copied files and
/// a generated pack.json, so it survives app updates and loads like any
/// bundled set (trimming and loudness matching included).
enum UserPacks {
    static let directory = directory(forBundleID: Bundle.main.bundleIdentifier)

    /// ThockBox keeps the added sets in "ThockBox", and so does a bare
    /// build, which has no bundle ID. A copy with an ID of its own (the
    /// launch check's, or one made to try a build beside the installed
    /// app) keeps its own sets, as it keeps its own settings. It used to
    /// share the installed app's: a set added or removed while trying a
    /// build was added or removed for real.
    static func directory(forBundleID id: String?) -> URL {
        let folder = id.flatMap { $0 == "io.github.bruno-alumn.thockbox" ? nil : $0 } ?? "ThockBox"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folder).appendingPathComponent("Sounds")
    }

    static let audioExtensions: Set<String> = ["wav", "mp3", "caf", "aif", "aiff", "m4a"]

    /// The longest recording taken as one key's sound, in seconds. A key is
    /// over in well under one; a whole take of typing, or a song, would be
    /// held in memory decoded and start again on every key.
    static let longestSound: TimeInterval = 10

    /// The most recordings one set takes. A full keyboard with a press and
    /// a release recorded for every key, which is as much as a Mechvibes
    /// pack defines, comes to about 220; the largest bundled set has 23.
    /// Each one is opened as the set is added, and decoded when it's chosen
    /// and at every launch after: a folder of thousands made all three take
    /// that long, and held them all in memory.
    static let mostSounds = 500

    /// The most bytes taken as one recording. Ten seconds of sound as large
    /// as a recorder writes it (192 kHz, 32 bits, eight channels) is 61 MB;
    /// a file larger than this holds something besides a key's sound.
    static let largestSound = 64_000_000

    /// The most sound a set's recordings come to, in seconds: ten
    /// minutes, which is what a Mechvibes pack's may (see
    /// MechvibesPack.mostSamples). Each recording can be as long as a
    /// key and there can be hundreds: five hundred of ten seconds were
    /// taken, read whole when the set was chosen and at every launch
    /// after, and held (about 1.9 GB).
    static let mostSeconds = TimeInterval(MechvibesPack.mostSamples) / (48_000 * 2)

    /// Whether recordings of `seconds` in all are within `limit`: to a
    /// hundredth, since five hundred lengths added up don't come out even.
    static func fits(_ seconds: TimeInterval, in limit: TimeInterval) -> Bool {
        seconds - limit <= 0.01
    }

    /// The most bytes read as a set's pack.json, or a Mechvibes pack's
    /// config.json. Five hundred sounds under the longest names a file
    /// can have, each listed for several kinds of key, come to half of
    /// this. The file is read whole, whatever its size was.
    static let largestManifest = 4_000_000

    /// Whether `url` is a file with contents, once any link is followed:
    /// not a folder, a device or a named pipe. Asked before a recording is
    /// opened. Opening a pipe waits until something writes to it, and for
    /// one named like a recording nothing ever does: a folder holding one
    /// left the app waiting for good as it was added.
    static func isFile(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    /// How many bytes `file` holds once any link is followed, or nil if
    /// it can't be asked.
    static func size(of file: URL) -> Int? {
        var info = stat()
        return stat(file.path, &info) == 0 ? Int(info.st_size) : nil
    }

    /// How long `file` plays, or nil if it's empty or can't be read as
    /// audio. Read, and not only opened: a file can open and say how long
    /// it is with nothing after its header (a copy that stopped part-way).
    /// Taken at its word, it was a set that was added, selected, and
    /// silent on every key.
    static func duration(of file: URL) -> TimeInterval? {
        guard isFile(file), let audio = try? AVAudioFile(forReading: file), audio.length > 0,
              let start = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 64),
              (try? audio.read(into: start)) != nil, start.frameLength > 0 else { return nil }
        return Double(audio.length) / audio.fileFormat.sampleRate
    }

    static func isUserPack(_ pack: SoundPack, in directory: URL = directory) -> Bool {
        pack.url.deletingLastPathComponent().standardizedFileURL.path
            == directory.standardizedFileURL.path
    }

    struct ImportError: LocalizedError {
        let errorDescription: String?

        static func tooLong(_ name: String) -> ImportError {
            ImportError(errorDescription: "\(name) is longer than \(Int(longestSound)) seconds. Add recordings of single key presses.")
        }

        static func tooLarge(_ name: String) -> ImportError {
            ImportError(errorDescription: "\(name) is larger than \(largestSound / 1_000_000) MB. Add recordings of single key presses.")
        }

        /// The set couldn't be put where the sets are kept.
        static func notSaved(in directory: URL) -> ImportError {
            let place = (directory.path as NSString).abbreviatingWithTildeInPath
            return ImportError(errorDescription: "ThockBox couldn't save the set where it keeps yours, in \(place). "
                + "Check that it's a folder ThockBox can write to, then add the set again.")
        }

        static let tooMuch = ImportError(errorDescription:
            "These recordings come to more than \(Int(mostSeconds / 60)) minutes in all. Add recordings of single key presses.")

        static let noRoom = ImportError(errorDescription: "There isn't enough room on the disk to add this set.")

        /// `found` says how many there are: "This set lists 3,214 sounds."
        static func tooMany(_ found: String) -> ImportError {
            ImportError(errorDescription: "\(found) A switch set takes up to \(mostSounds).")
        }
    }

    /// What to say for `error`, which stopped a set being added to
    /// `directory`. Most of what goes wrong is said in ThockBox's words
    /// where it's found. What's left is the system's: readable when it's
    /// about a file of the person's own ("…you don’t have permission to
    /// view it"), and left as it is. Put in other words are the ones about
    /// ThockBox's own folders, which name places nobody chose ("The file
    /// “Sounds” couldn’t be saved in the folder “ThockBox”…"), and the
    /// ones that are a number in brackets. Not what's wrong with a name
    /// among the sets (one too long for the disk, one that's there
    /// already): the folder can be written to, and the system says which
    /// name and why.
    static func explained(_ error: Error, saving directory: URL) -> Error {
        var chain = [error as NSError]
        while chain.count < 8, let under = chain[chain.count - 1].userInfo[NSUnderlyingErrorKey] as? NSError { chain.append(under) }
        let isFull = chain.contains { one in
            (one.domain == NSCocoaErrorDomain && one.code == NSFileWriteOutOfSpaceError)
                || (one.domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains(one.code))
        }
        if isFull { return ImportError.noRoom }
        let top = chain[0]
        // Among the sets, or the folder they're in, or one that is in.
        if let about = (top.userInfo[NSFilePathErrorKey] as? String) ?? (top.userInfo[NSURLErrorKey] as? URL)?.path {
            let place = URL(fileURLWithPath: about).standardizedFileURL.path
            let sets = directory.standardizedFileURL.path
            let isAboutAName = top.domain == NSCocoaErrorDomain
                && [NSFileWriteInvalidFileNameError, NSFileWriteFileExistsError].contains(top.code)
            if place.hasPrefix(sets + "/") {
                if !isAboutAName { return ImportError.notSaved(in: directory) }
            } else if place == sets || sets.hasPrefix(place + "/") {
                return ImportError.notSaved(in: directory)
            }
        }
        // "The operation couldn’t be completed. (… error -54.)"
        if top.localizedDescription.range(of: #"\(.+ error -?\d+\.\)$"#, options: .regularExpression) != nil {
            return ImportError(errorDescription: "One of this set's sounds couldn't be read or saved. (\(top.domain) error \(top.code))")
        }
        return error
    }

    /// Copies the audio files in `sources` (files, or folders of them) into
    /// a new pack and returns its id. A Mechvibes pack folder (one with a
    /// config.json) is converted instead; see MechvibesPack.
    static func importPack(from sources: [URL], into directory: URL = directory,
                           mostSeconds: TimeInterval = mostSeconds) throws -> String {
        do {
            return try add(sources, to: directory, mostSeconds: mostSeconds)
        } catch {
            let said = explained(error, saving: directory)
            if !(error is ImportError) { klog.error("a set wasn't added: \(String(describing: error), privacy: .public)") }
            throw said
        }
    }

    private static func add(_ sources: [URL], to directory: URL, mostSeconds: TimeInterval) throws -> String {
        let fm = FileManager.default
        // A dropped config.json or pack.json stands for its folder.
        let sets = sources.map { source -> URL in
            let name = source.lastPathComponent
            return name == "config.json" || name == "pack.json" ? source.deletingLastPathComponent() : source
        }
        var oneSet = sets.count == 1 ? sets[0] : nil
        if sets.count > 1, let set = sets.first(where: { isThockBoxPack($0) || MechvibesPack.isPack($0) }) {
            // Several things that are one set: its folder, its pack.json,
            // the recordings in it (everything in the folder, selected),
            // and no other set that lies there.
            let folder = set.standardizedFileURL.path
            let isOneSet = zip(sources, sets).allSatisfy { source, stoodFor in
                stoodFor.standardizedFileURL.path == folder
                    || source.deletingLastPathComponent().standardizedFileURL.path == folder
                    && !isThockBoxPack(stoodFor) && !MechvibesPack.isPack(stoodFor)
            }
            // Chosen or dropped with others, it was taken for a folder of
            // recordings: its pack.json passed over, and its sounds given
            // keys by their names, in one set with the rest.
            guard isOneSet else {
                throw ImportError(errorDescription:
                    "“\(set.lastPathComponent)” is a switch set of its own. Add it by itself, one switch set at a time.")
            }
            oneSet = set
        }
        if let oneSet {
            if isThockBoxPack(oneSet) { return try importThockBoxPack(from: oneSet, into: directory, mostSeconds: mostSeconds) }
            if MechvibesPack.isPack(oneSet) {
                return try MechvibesPack.importPack(from: oneSet, into: directory, mostSeconds: mostSeconds)
            }
        }
        let found = sources.flatMap { source -> [URL] in
            var isFolder: ObjCBool = false
            fm.fileExists(atPath: source.path, isDirectory: &isFolder)
            guard isFolder.boolValue else { return [source] }
            // Not the hidden "._" copies a USB stick keeps beside each file:
            // they have the same extension and aren't audio.
            return (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil,
                                                options: .skipsHiddenFiles)) ?? []
        }
        .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !found.isEmpty else {
            throw ImportError(errorDescription: "No audio files found. Use WAV, MP3, CAF, AIFF or M4A files, or a Mechvibes pack folder.")
        }
        // Before any is opened: a music folder dropped here by mistake had
        // every song in it opened to find out how long it is.
        guard found.count <= mostSounds else {
            throw ImportError.tooMany("There are \(found.count.formatted()) audio files here.")
        }
        // Only what can be one key's sound. A file that doesn't open would
        // be a key that sometimes stays silent, and a long one isn't a key.
        // Nor is one that holds more than a key's sound can come to.
        var refused: ImportError?
        var inAll: TimeInterval = 0
        let files = found.filter { file in
            guard let seconds = duration(of: file) else { return false }
            if seconds > longestSound {
                refused = refused ?? .tooLong(file.lastPathComponent)
            } else if isTooLarge(file) {
                refused = refused ?? .tooLarge(file.lastPathComponent)
            } else {
                inAll += seconds
                return true
            }
            return false
        }
        guard !files.isEmpty else {
            throw refused ?? ImportError(errorDescription:
                "These files couldn't be read as audio. This version of macOS may not support their format.")
        }
        guard fits(inAll, in: mostSeconds) else { throw ImportError.tooMuch }

        // Named after the chosen folder, or the folder the files are in.
        let single = sources.count == 1 ? sources[0] : nil
        let isFolder = single.map { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true } ?? false
        let name = (isFolder ? single! : files[0].deletingLastPathComponent()).lastPathComponent
        let (id, folder) = try makeFolder(named: name, in: directory)
        do {
            var copied: [String] = []
            var cut: [String: String] = [:]
            for file in files {
                // Two folders can hold files with the same name. The disk is
                // asked, not the list: to a Mac's disk "Key.wav" and "key.wav"
                // are one name, and the second copy failed the whole import.
                let target = targetName(for: file.lastPathComponent) {
                    fm.fileExists(atPath: folder.appendingPathComponent($0).path)
                }
                try copySound(file, to: folder.appendingPathComponent(target))
                copied.append(target)
                // The key it plays for is read from its whole name: one cut
                // to fit can have lost the word that says so ("release").
                if !target.hasSuffix(file.lastPathComponent) { cut[target] = file.lastPathComponent }
            }
            try write(manifest(id: id, name: name, files: copied, named: cut), to: folder)
            return id
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// The most a file's name holds. A Mac's disk is given the name with
    /// its accents written apart ("é" as "e" and the accent, a Hangul
    /// syllable as its letters), and takes 255 UTF-16 units of that (asked
    /// of an APFS disk: 125 of "é" before ".mp3" are a name, 126 aren't;
    /// 83 of "한" are, 84 aren't). Counted in bytes it cut names that fit:
    /// a hundred 鍵 lost seventeen.
    private static let longestName = 255

    /// The name a recording called `name` is copied under: its own, or
    /// with "2-", "3-" and so on before it while `isTaken` says that one
    /// is. Cut to fit either way: its own name fits the disk it came
    /// from, and a USB stick's holds accents in one piece that are
    /// written apart, and so longer, here.
    static func targetName(for name: String, isTaken: (String) -> Bool) -> String {
        var target = fitting(name, after: "")
        var suffix = 2
        while isTaken(target) {
            target = fitting(name, after: "\(suffix)-")
            suffix += 1
        }
        return target
    }

    /// `name` with `prefix` before it, cut before its extension to the
    /// length a file's name can have. A name as long as that already was
    /// too long with "2-" before it, and its copy failed the whole import
    /// in the disk's words. Cut between characters: half of one isn't a
    /// name.
    static func fitting(_ name: String, after prefix: String) -> String {
        let ending = (name as NSString).pathExtension.isEmpty ? "" : "." + (name as NSString).pathExtension
        var stem = (name as NSString).deletingPathExtension
        func isTooLong() -> Bool {
            (prefix + stem + ending).decomposedStringWithCanonicalMapping.utf16.count > longestName
        }
        while isTooLong(), !stem.isEmpty { stem.removeLast() }
        return prefix + stem + ending
    }

    /// A folder with a pack.json: a set exported from ThockBox, or one made
    /// by hand as described in the README.
    static func isThockBoxPack(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("pack.json").path)
    }

    /// Copies a ThockBox set's sounds as its pack.json lists them, under an
    /// id of its own so it never replaces a set you already have: the one
    /// it has, if it's one given here and nothing has it, and else one made
    /// from its name.
    private static func importThockBoxPack(from source: URL, into directory: URL, mostSeconds: TimeInterval) throws -> String {
        let listing = source.appendingPathComponent("pack.json")
        guard (size(of: listing) ?? .max) <= largestManifest else {
            throw ImportError(errorDescription: "This folder's pack.json is larger than a switch set's can be.")
        }
        let data = try Data(contentsOf: listing)
        // With what's wrong, for a pack.json written by hand: "isn't valid"
        // alone left its writer to guess which entry.
        let invalid = "This folder's pack.json isn't a valid ThockBox switch set"
        var manifest: SoundPackManifest
        do {
            manifest = try JSONDecoder().decode(SoundPackManifest.self, from: data)
        } catch {
            throw ImportError(errorDescription: "\(invalid): \(SoundPackManifest.problem(in: error)).")
        }
        guard manifest.keys[KeyClass.default.rawValue]?.down.isEmpty == false else {
            throw ImportError(errorDescription: "\(invalid): \"keys\" needs a \"default\" with at least one \"down\" sound.")
        }
        let sounds = listedFiles(in: manifest)
        guard sounds.count <= mostSounds else {
            throw ImportError.tooMany("This set lists \(sounds.count.formatted()) sounds.")
        }
        let unusable = unusableFiles(in: manifest, at: source)
        guard unusable.isEmpty else {
            let more = unusable.count > 1 ? " and \(unusable.count - 1) more" : ""
            throw ImportError(errorDescription: "This set lists sounds that are missing or can't be played: \(unusable[0])\(more).")
        }
        // The limit loose recordings have. A set is loaded whole when it's
        // chosen and again at every launch, so one long file made each of
        // those slow, or with a length only its header claims, crashed them.
        let lengths = sounds.map { duration(of: source.appendingPathComponent($0)) ?? 0 }
        if let long = zip(sounds, lengths).first(where: { $0.1 > longestSound }) {
            throw ImportError.tooLong(long.0)
        }
        // And the limit they have in all.
        guard fits(lengths.reduce(0, +), in: mostSeconds) else { throw ImportError.tooMuch }
        // The name is a row in every list of sets: not a blank one.
        let name = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        manifest.name = name.isEmpty ? source.lastPathComponent : name
        // Under the id it had where it was exported, if that's free: the
        // settings from that Mac name it by that id, for the set selected
        // and the sets chosen for apps. Made from the name alone, the id
        // of "Desk Board" came out "user-desk-board" where the other Mac
        // had "user-desk-board-2", and those choices never found it.
        let (id, folder) = try makeFolder(named: manifest.name, keeping: manifest.id, in: directory)
        do {
            let fm = FileManager.default
            // Only what the set plays. The folder can hold anything else: a
            // pack.json dropped from Downloads took all of Downloads along,
            // and exporting the set then passed that on.
            for sound in sounds {
                let target = folder.appendingPathComponent(sound)
                // Listed twice under two spellings ("a.wav", "./a.wav").
                guard !fm.fileExists(atPath: target.path) else { continue }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try copySound(source.appendingPathComponent(sound), to: target)
            }
            // And the licence its sounds came with, as the bundled sets have:
            // a file, and no larger than a licence is. Whatever else has
            // the name (a disk image, a film) stays where it was. So does
            // a licence that can't be found or read: the set plays without
            // it, and used not to be added at all.
            let beside = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])) ?? []
            for item in beside
            where item.deletingPathExtension().lastPathComponent.uppercased() == "LICENSE"
                && !fm.fileExists(atPath: folder.appendingPathComponent(item.lastPathComponent).path) {
                let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true, let size = values?.fileSize, size <= largestLicense else { continue }
                // Its text, and nothing attached to it: a copy of the file
                // brings its resource fork, which has no size to look at
                // here and can be any size at all.
                guard let text = try? Data(contentsOf: item) else {
                    klog.notice("\(item.path, privacy: .public) can't be read; the set is added without it")
                    continue
                }
                try text.write(to: folder.appendingPathComponent(item.lastPathComponent))
            }
            manifest.id = id
            try write(manifest, to: folder)
            return id
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Whether `file` holds more than a recording can. One that can't be
    /// asked is: nothing is copied on a guess.
    private static func isTooLarge(_ file: URL) -> Bool {
        (size(of: file) ?? .max) > largestSound
    }

    /// Copies one recording into a set. A link is followed to the file it
    /// stands for: copied as a link, one that points beside itself ("../a.wav")
    /// points at nothing from the set's folder, and that key stays silent.
    ///
    /// What the file holds is copied, and nothing attached to it: a copy of
    /// the file brings its resource fork and whatever else is kept on it,
    /// which have no size to look at and can be any size at all. And no
    /// more is read than a recording can be, whatever size the file was a
    /// moment ago when it was asked.
    static func copySound(_ file: URL, to target: URL) throws {
        let handle = try FileHandle(forReadingFrom: file.resolvingSymlinksInPath())
        defer { try? handle.close() }
        var sound = Data()
        while sound.count <= largestSound,
              let more = try handle.read(upToCount: largestSound + 1 - sound.count), !more.isEmpty {
            sound.append(more)
        }
        guard sound.count <= largestSound else { throw ImportError.tooLarge(file.lastPathComponent) }
        try sound.write(to: target)
    }

    /// Every file a manifest names, once each.
    private static func listedFiles(in manifest: SoundPackManifest) -> [String] {
        Set(manifest.keys.values.flatMap { $0.down + ($0.up ?? []) }).sorted()
    }

    /// The files a manifest lists that don't exist inside `folder` or can't
    /// be opened as audio, so a set that would play nothing isn't added.
    static func unusableFiles(in manifest: SoundPackManifest, at folder: URL) -> [String] {
        let root = folder.standardizedFileURL.path + "/"
        return listedFiles(in: manifest).filter { name in
            let url = folder.appendingPathComponent(name).standardizedFileURL
            // No ".." at all, even one that comes back in ("../Sets/a.wav"
            // from a folder called Sets): each sound is copied under the name
            // it's listed by, and that one would land outside the new set.
            guard url.path.hasPrefix(root), !name.split(separator: "/").contains("..") else { return true }
            return duration(of: url) == nil
        }
    }

    /// The folder name a set is offered under when it's exported: its name,
    /// as a file name. A set's name can be anything a Mechvibes pack's
    /// config.json or a pack.json says. "/" and ":" separate folders (in
    /// paths, and in Finder), so "Cream/Lubed" asked for a folder inside
    /// another, and a name that starts with a dot is a hidden folder,
    /// which Finder then can't show.
    static func exportName(for pack: SoundPack) -> String {
        func fileName(_ text: String) -> String {
            var name = String(text.map { character -> Character in
                let separates = character == "/" || character == ":"
                let control = character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
                return separates ? "-" : control ? " " : character
            })
            name = String(name.trimmingCharacters(in: .whitespaces).drop { $0 == "." })
                .trimmingCharacters(in: .whitespaces)
            // A file name holds 255 bytes; the save panel refuses a longer one.
            while name.utf8.count > 200 { name.removeLast() }
            return name
        }
        return [pack.name, pack.id].lazy.map(fileName).first { !$0.isEmpty } ?? "Switch Set"
    }

    /// Copies a set to `target`, a folder ready to share and to add again
    /// with Add Your Own. Something already there was confirmed for
    /// replacing in the save panel. It goes to the Trash, not away for
    /// good: the name offered is the set's, which is often the name of the
    /// folder its recordings came from, and that folder can hold more than
    /// the set took (the takes that were too long, a project file).
    static func export(_ pack: SoundPack, as target: URL,
                       moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let fm = FileManager.default
        let target = target.standardizedFileURL
        // The set's folder, and not a link to it: a set kept somewhere
        // else, with a link among the sets, was exported as the link,
        // which leads nowhere on another Mac.
        let source = pack.url.resolvingSymlinksInPath()
        // Neither into itself nor over an ancestor folder that holds it
        // (which would trash the ancestor and every other set inside), and
        // case-insensitive on standard APFS volumes.
        func canonical(_ url: URL) -> String {
            var current = url.standardizedFileURL
            var tail: [String] = []
            while !fm.fileExists(atPath: current.path) {
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path { break }
                tail.append(current.lastPathComponent)
                current = parent
            }
            let resolved = current.resolvingSymlinksInPath()
            var base = (try? resolved.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? resolved.path
            for component in tail.reversed() {
                base = (base as NSString).appendingPathComponent(component)
            }
            return base
        }
        let sourcePath = canonical(source)
        let targetParent = canonical(target.deletingLastPathComponent())
        let targetPath = (targetParent as NSString).appendingPathComponent(target.lastPathComponent)
        let caseSensitive = (try? source.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames == true
        let normSource = caseSensitive ? sourcePath : sourcePath.lowercased()
        let normTarget = caseSensitive ? targetPath : targetPath.lowercased()
        guard normTarget != normSource,
              normTarget != "/",
              !normTarget.hasPrefix(normSource + "/"),
              !normSource.hasPrefix(normTarget + "/") else {
            throw ImportError(errorDescription: "A set can't be exported into its own folder. Choose another place for it.")
        }
        guard fm.fileExists(atPath: target.path) else {
            // Whether anything at all has the name: a link to nowhere
            // isn't there to be replaced, and is there to be left alone.
            var info = stat()
            let isNew = lstat(target.path, &info) != 0
            do {
                try fm.copyItem(at: source, to: target)
            } catch {
                // Not half a set, which a copy that stops leaves: under
                // the set's name it looks like the whole of it.
                if isNew { try? fm.removeItem(at: target) }
                throw error
            }
            return
        }
        // The new copy is made first, so what's there only moves once
        // there's something to put in its place.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: staging) }
        let copy = staging.appendingPathComponent(target.lastPathComponent)
        try fm.copyItem(at: source, to: copy)
        do {
            try moveToTrash(target)
        } catch {
            // A disk without a Trash (some network volumes): swapped out in
            // one step, as the save panel said it would be.
            _ = try fm.replaceItemAt(target, withItemAt: copy)
            return
        }
        try fm.moveItem(at: copy, to: target)
    }

    /// The largest file taken along as a set's licence, in bytes. The
    /// bundled sets' are about 1 KB and the longest licences in use some
    /// 35 KB, so this is one with a great deal said besides.
    static let largestLicense = 1_000_000

    /// The most bytes of a set's name that go into its id, and so into its
    /// folder's name: room to spare under a folder name's 255.
    static let longestID = 100

    /// What a letter or digit in an id is made of: letters, digits, the
    /// marks written on them, and the two joiners that scripts such as
    /// Persian put between letters.
    private static let idScalars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "\u{200C}\u{200D}"))

    /// What every id given here starts with.
    private static let own = "user-"

    /// `name` as the letters and digits of an id, with one hyphen wherever
    /// something else was. Letters and digits, through and through: a few
    /// letters join whatever follows them into a single character, which
    /// is still a letter, and took a "/" or a "." into the id with them.
    private static func slug(_ name: String) -> String {
        String(name.lowercased().map { character -> Character in
            let whole = character.unicodeScalars.allSatisfy { idScalars.contains($0) }
            return (character.isLetter || character.isNumber) && whole ? character : "-"
        }).split(separator: "-").joined(separator: "-")
    }

    /// Whether `id` is one a set can be given here: "user-", then what a
    /// name is made into, no longer than that and a number after it can
    /// be. A pack.json can say anything, and its id names a folder: not
    /// "../x", and not the id of a bundled set, which don't start so.
    static func canBeGiven(_ id: String) -> Bool {
        guard id.hasPrefix(own) else { return false }
        let rest = String(id.dropFirst(own.count))
        return !rest.isEmpty && slug(rest) == rest && rest.utf8.count <= longestID + 12
    }

    /// A new, empty pack folder with an id made from `name` ("My Board" →
    /// "user-my-board", then "user-my-board-2" if that's taken), or with
    /// the id in `keeping` if a set can be given it and nothing has it.
    static func makeFolder(named name: String, keeping wanted: String? = nil,
                           in directory: URL) throws -> (id: String, url: URL) {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var slug = slug(name)
        // A folder's name holds 255 bytes and a set's name can be longer
        // (a pack.json's can be anything; a folder's own, once "user-" is
        // before it). The folder was refused, in the disk's words. Its
        // name is cut to fit; the set's own name is in its pack.json.
        while slug.utf8.count > longestID { slug.removeLast() }
        while slug.hasSuffix("-") { slug.removeLast() }
        let base = own + (slug.isEmpty ? "switches" : slug)
        var id = base
        var suffix = 2
        // A folder put here by hand keeps the id in its pack.json, whatever
        // the folder is called. A new set given the same id is skipped as a
        // duplicate from then on: added, and never listed.
        let taken = Set(SoundPack.discover(in: directory).map(\.id))
        // Anything there takes it, and a link is asked about itself: one
        // to a folder that's gone (a set kept on a drive that's unplugged)
        // was taken for nothing, and the set's folder couldn't be made.
        func isTaken(_ id: String) -> Bool {
            (try? fm.attributesOfItem(atPath: directory.appendingPathComponent(id).path)) != nil || taken.contains(id)
        }
        if let wanted, canBeGiven(wanted), !isTaken(wanted) {
            id = wanted
        } else {
            while isTaken(id) {
                id = "\(base)-\(suffix)"
                suffix += 1
            }
        }
        let folder = directory.appendingPathComponent(id)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        return (id, folder)
    }

    static func write(_ manifest: SoundPackManifest, to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let listing = try encoder.encode(manifest)
        // As it's written, which is longer than as it was read: one that
        // was within the limit and came out over it was added, and then
        // passed over each time the sets were listed.
        guard listing.count <= largestManifest else {
            throw ImportError(errorDescription: "This folder's pack.json is larger than a switch set's can be.")
        }
        try listing.write(to: folder.appendingPathComponent("pack.json"))
    }

    /// Sorts files by name: "space", "enter"/"return" and "backspace"/
    /// "delete" play for those keys, and "up"/"release" mark the sound of a
    /// key being let go. Everything else is a press sound for any key.
    static func manifest(id: String, name: String, files: [String], named: [String: String] = [:]) throws -> SoundPackManifest {
        var down: [KeyClass: [String]] = [:]
        var up: [KeyClass: [String]] = [:]
        for file in files {
            let words = Set(((named[file] ?? file) as NSString).deletingPathExtension.lowercased()
                .split(whereSeparator: { !$0.isLetter }).map(String.init))
            let keyClass: KeyClass
            if words.contains("space") || words.contains("spacebar") {
                keyClass = .space
            } else if words.contains("enter") || words.contains("return") {
                keyClass = .enter
            } else if words.contains("backspace") || words.contains("delete") {
                keyClass = .backspace
            } else {
                keyClass = .default
            }
            if words.contains("up") || words.contains("release") || words.contains("released") {
                up[keyClass, default: []].append(file)
            } else {
                down[keyClass, default: []].append(file)
            }
        }
        // A key with only release sounds would be silent when pressed, so
        // those join the general release sounds instead.
        for (keyClass, files) in up where keyClass != .default && down[keyClass] == nil {
            up[.default, default: []] += files
            up[keyClass] = nil
        }
        guard !down.isEmpty else {
            throw ImportError(errorDescription: "Only release sounds were found. Add at least one key-press recording.")
        }
        // Without general press sounds, letters would be silent: use
        // everything that was found.
        if down[.default] == nil { down[.default] = down.values.flatMap { $0 }.sorted() }

        var keys: [String: SoundPackManifest.KeySounds] = [:]
        for (keyClass, files) in down {
            keys[keyClass.rawValue] = .init(down: files, up: up[keyClass])
        }
        return SoundPackManifest(id: id, name: name, attribution: nil, license: nil, keys: keys, gainDb: nil)
    }

    /// Moves a user pack's folder to the Trash.
    static func remove(_ pack: SoundPack) throws {
        try FileManager.default.trashItem(at: pack.url, resultingItemURL: nil)
    }
}
