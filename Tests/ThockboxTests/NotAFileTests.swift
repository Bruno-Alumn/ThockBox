import AVFoundation
import XCTest
@testable import Thockbox

/// Things with a recording's name that aren't files: a named pipe, a
/// folder, a link to a device or to nothing. A pipe is the one that
/// mattered. Opening it waits for something to write to it, and nothing
/// ever does, so adding a folder that held one (or choosing a set that
/// listed one) left the app waiting for good.
final class NotAFileTests: XCTestCase {
    private var work: URL!
    private var library: URL { work.appendingPathComponent("Library") }
    private var pipes: [URL] = []
    private static let cream = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds/cream")

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("NotAFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        // Anything still waiting on a pipe is let go: a writer appears, and
        // leaves without writing.
        for pipe in pipes {
            let writer = open(pipe.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
        }
        pipes = []
        try? FileManager.default.removeItem(at: work)
    }

    private func folder(_ name: String, recordings: [String] = []) throws -> URL {
        let dir = work.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for recording in recordings {
            try FileManager.default.copyItem(at: Self.cream.appendingPathComponent("press/GENERIC_R1.mp3"),
                                             to: dir.appendingPathComponent(recording))
        }
        return dir
    }

    private func pipe(_ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        guard mkfifo(url.path, 0o644) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        pipes.append(url)
        return url
    }

    /// What `work` came to, off the main thread, or nil if it's still
    /// going after `seconds`: long enough for a busy Mac, and a wait on a
    /// pipe never ends.
    private func finished<T>(within seconds: TimeInterval = 30, _ work: @escaping () -> T) -> T? {
        let done = expectation(description: "finished")
        let lock = NSLock()
        var result: T?
        DispatchQueue.global().async {
            let value = work()
            lock.lock(); result = value; lock.unlock()
            done.fulfill()
        }
        guard XCTWaiter().wait(for: [done], timeout: seconds) == .completed else { return nil }
        lock.lock(); defer { lock.unlock() }
        return result
    }

    /// What a refused import left among the sets: nothing, not even a
    /// folder that was begun.
    private func leftBehind() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
    }

    /// Everything under `dir` that isn't a folder or a file with contents.
    private func oddities(in dir: URL) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
        let all = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys)?
            .compactMap { $0 as? URL } ?? []
        return all.filter {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            return values?.isRegularFile != true && values?.isDirectory != true
        }.map(\.lastPathComponent)
    }

    func testAPipeAmongRecordingsIsLeftOut() throws {
        let dropped = try folder("Takes", recordings: ["a.mp3", "b.mp3"])
        _ = try pipe("c.wav", in: dropped)
        try FileManager.default.createSymbolicLink(at: dropped.appendingPathComponent("d.wav"),
                                                   withDestinationURL: dropped.appendingPathComponent("c.wav"))
        let library = library
        let added = finished { Result { try UserPacks.importPack(from: [dropped], into: library) } }
        let id = try XCTUnwrap(added, "adding the folder never finished").get()

        let set = try XCTUnwrap(SoundPack.discover(in: library).first { $0.id == id })
        XCTAssertEqual(set.manifest.keys["default"]?.down, ["a.mp3", "b.mp3"], "the recordings, without the pipe")
        XCTAssertEqual(oddities(in: library), [], "and no pipe among the set's files")
    }

    func testOnlyAPipeIsRefusedLikeAnythingElseThatIsntAudio() throws {
        let dropped = try folder("Nothing")
        let url = try pipe("c.wav", in: dropped)
        let library = library
        let added = finished { Result { try UserPacks.importPack(from: [url], into: library) } }
        XCTAssertThrowsError(try XCTUnwrap(added, "adding the pipe never finished").get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("couldn't be read as audio"), error.localizedDescription)
        }
        XCTAssertEqual(leftBehind(), [], "nothing half-added")
    }

    func testASetListingAPipeIsRefused() throws {
        let dropped = try folder("Hand Made", recordings: ["a.mp3"])
        _ = try pipe("c.wav", in: dropped)
        let manifest = SoundPackManifest(id: "hand-made", name: "Hand Made", attribution: nil, license: nil,
                                         keys: ["default": .init(down: ["a.mp3", "c.wav"], up: nil)], gainDb: nil)
        try UserPacks.write(manifest, to: dropped)
        let library = library
        let added = finished { Result { try UserPacks.importPack(from: [dropped], into: library) } }
        XCTAssertThrowsError(try XCTUnwrap(added, "adding the set never finished").get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("c.wav"), error.localizedDescription)
        }
        XCTAssertEqual(leftBehind(), [], "nothing half-added")
    }

    func testAMechvibesPackWhoseRecordingIsAPipeIsRefused() throws {
        let dropped = try folder("Mechvibes")
        _ = try pipe("sound.ogg", in: dropped)
        let config = #"{"name": "Piped", "key_define_type": "single", "sound": "sound.ogg", "defines": {"30": [0, 80]}}"#
        try Data(config.utf8).write(to: dropped.appendingPathComponent("config.json"))
        let library = library
        let added = finished { Result { try UserPacks.importPack(from: [dropped], into: library) } }
        XCTAssertThrowsError(try XCTUnwrap(added, "adding the pack never finished").get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("sound.ogg"), error.localizedDescription)
        }
        XCTAssertEqual(leftBehind(), [], "nothing half-added")
    }

    /// A set already among yours is read at every launch. One with a pipe
    /// in it (put there by hand: adding a set never copies one) plays its
    /// other sounds.
    func testASetOnDiskWithAPipeLoadsItsOtherSounds() throws {
        let folder = try folder("Library/user-piped", recordings: ["a.mp3"])
        _ = try pipe("c.wav", in: folder)
        try UserPacks.write(SoundPackManifest(id: "user-piped", name: "Piped", attribution: nil, license: nil,
                                              keys: ["default": .init(down: ["a.mp3", "c.wav"], up: nil)], gainDb: nil), to: folder)
        let set = try XCTUnwrap(SoundPack.discover(in: library).first)
        let engine = SoundEngine()
        try engine.renderInMemory()
        engine.volume = 1
        // Off the main thread only so that a wait on the pipe fails the
        // test and doesn't stop the run; nothing else uses the engine yet.
        XCTAssertNotNil(finished { engine.load(pack: set) }, "loading the set never finished")
        try engine.start()
        defer { engine.stop() }
        var heard = 0
        for _ in 0..<8 where engine.playKey(keyClass: .default, up: false, x: 0.5) {
            let out = try engine.renderSound(frames: 9_600)
            for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
            if (out.left + out.right).contains(where: { $0 != 0 }) { heard += 1 }
        }
        XCTAssertEqual(heard, 8, "every key plays the recording that is one")
    }

    /// A pack.json or a config.json that isn't a file is refused too, and
    /// a set among yours whose pack.json isn't one is passed over. (These
    /// never waited: what reads a file whole refuses anything else.)
    func testAListOfSoundsThatIsntAFileIsRefused() throws {
        let fm = FileManager.default
        let library = library
        for (name, what) in [("pack.json", "pipe"), ("config.json", "pipe"), ("pack.json", "device"), ("config.json", "device")] {
            let dropped = try folder("\(what)-\(name)", recordings: ["a.mp3"])
            if what == "pipe" {
                _ = try pipe(name, in: dropped)
            } else {
                try fm.createSymbolicLink(atPath: dropped.appendingPathComponent(name).path, withDestinationPath: "/dev/zero")
            }
            for source in [dropped, dropped.appendingPathComponent(name)] {
                let added = finished { Result { try UserPacks.importPack(from: [source], into: library) } }
                XCTAssertThrowsError(try XCTUnwrap(added, "adding a set whose \(name) is a \(what) never finished").get())
                XCTAssertEqual(leftBehind(), [], "nothing half-added: \(what) \(name)")
            }
        }
        let good = try folder("Library/user-good", recordings: ["a.mp3"])
        try UserPacks.write(SoundPackManifest(id: "user-good", name: "Good", attribution: nil, license: nil,
                                              keys: ["default": .init(down: ["a.mp3"], up: nil)], gainDb: nil), to: good)
        _ = try pipe("pack.json", in: try folder("Library/user-pipe"))
        try fm.createSymbolicLink(atPath: try folder("Library/user-device").appendingPathComponent("pack.json").path,
                                  withDestinationPath: "/dev/zero")
        let found = finished { SoundPack.discover(in: library).map(\.id) }
        XCTAssertEqual(found, ["user-good"], "listing the sets never finished, or listed what isn't one")
    }

    /// The rest were already refused, each by whatever opens audio files.
    /// Now they're refused before anything is opened.
    func testOtherThingsThatArentFilesHaveNoLength() throws {
        let dir = try folder("Odd", recordings: ["real.mp3"])
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("folder.wav"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("zero.wav").path, withDestinationPath: "/dev/zero")
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("nothing.wav").path, withDestinationPath: "gone.wav")
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("round.wav").path, withDestinationPath: "round.wav")
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("linked.mp3").path, withDestinationPath: "real.mp3")
        for name in ["folder.wav", "zero.wav", "nothing.wav", "round.wav", "absent.wav"] {
            let url = dir.appendingPathComponent(name)
            XCTAssertEqual(finished { UserPacks.duration(of: url) == nil }, true, name)
        }
        XCTAssertNotNil(UserPacks.duration(of: dir.appendingPathComponent("real.mp3")))
        XCTAssertNotNil(UserPacks.duration(of: dir.appendingPathComponent("linked.mp3")), "a link to a recording is one")
    }
}
