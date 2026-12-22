import XCTest
@testable import Thockbox

final class SoundPackTests: XCTestCase {
    private func pack(_ keys: [String: SoundPackManifest.KeySounds]) -> SoundPack {
        SoundPack(manifest: SoundPackManifest(id: "t", name: "T", keys: keys),
                  url: URL(fileURLWithPath: "/"))
    }

    func testClassFallsBackToDefaultPerDirection() {
        let p = pack([
            "default": .init(down: ["d.wav"], up: ["u.wav"]),
            "space": .init(down: ["space.wav"], up: nil),
        ])
        XCTAssertEqual(p.samples(for: .space, up: false), ["space.wav"])
        XCTAssertEqual(p.samples(for: .space, up: true), ["u.wav"], "missing up uses default's up")
        XCTAssertEqual(p.samples(for: .enter, up: false), ["d.wav"], "missing class uses default")
    }

    /// A hand-written pack.json can leave a key's press list empty. The key
    /// plays the default sounds; it used to be the one silent key.
    func testAnEmptyPressListUsesTheDefault() {
        let p = pack([
            "default": .init(down: ["d.wav"], up: ["u.wav"]),
            "space": .init(down: [], up: nil),
        ])
        XCTAssertEqual(p.samples(for: .space, up: false), ["d.wav"])
        XCTAssertEqual(p.samples(for: .space, up: true), ["u.wav"])
    }

    func testDownOnlyPackHasNoReleaseSamples() {
        let p = pack(["default": .init(down: ["d.wav"], up: nil)])
        XCTAssertEqual(p.samples(for: .row2, up: true), [])
    }

    /// Every bundled pack must have a default press sound and only point at
    /// files that exist.
    func testBundledPacksAreComplete() throws {
        let sounds = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
        let packs = SoundPack.discover(in: sounds)
        XCTAssertGreaterThanOrEqual(packs.count, 7)
        for p in packs {
            XCTAssertFalse(p.samples(for: .default, up: false).isEmpty, "\(p.id) has no default sound")
            for entry in p.manifest.keys.values {
                for file in entry.down + (entry.up ?? []) {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: p.url.appendingPathComponent(file).path),
                                  "\(p.id): missing \(file)")
                }
            }
        }
    }
}

final class SoundPackDiscoveryTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThockboxTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// A set's folder with only its pack.json: discovery doesn't open the sounds.
    private func set(_ folder: String, id: String, name: String, in sets: String) throws {
        let dir = root.appendingPathComponent(sets).appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = SoundPackManifest(id: id, name: name, keys: ["default": .init(down: ["a.wav"], up: nil)])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("pack.json"))
    }

    private func discovered() -> [SoundPack] {
        SoundPack.discover(bundled: root.appendingPathComponent("Bundled"), added: root.appendingPathComponent("Added"))
    }

    /// A bundled set's id is its own. A copy of its folder put among your
    /// sets by hand used to be a second row with the same id in every list,
    /// and removing that row dropped every app's choice of the bundled set.
    func testAFolderWithABundledSetsIDIsNotASecondRow() throws {
        try set("cream", id: "cream", name: "Cream", in: "Bundled")
        try set("oreo", id: "oreo", name: "Oreo", in: "Bundled")
        try set("cream", id: "cream", name: "A Cream of My Own", in: "Added")
        try set("user-board", id: "user-board", name: "Board", in: "Added")
        let found = discovered()
        XCTAssertEqual(found.map(\.id), ["user-board", "cream", "oreo"])
        XCTAssertEqual(found.first { $0.id == "cream" }?.name, "Cream", "the bundled one")
    }

    /// The order every list of sets shows, and the one the next-set shortcut
    /// and a set each day step through: by name as Finder sorts, numbers by
    /// value and capitals aside. (Names that sort alike in every language.)
    func testSetsAreListedByNameAsFinderSorts() throws {
        try set("oreo", id: "oreo", name: "Oreo", in: "Bundled")
        try set("cream", id: "cream", name: "cream 10", in: "Bundled")
        try set("user-b", id: "user-b", name: "holy panda", in: "Added")
        try set("user-a", id: "user-a", name: "Cream 2", in: "Added")
        XCTAssertEqual(discovered().map(\.name), ["Cream 2", "cream 10", "holy panda", "Oreo"])
    }

    /// Two sets can have one name: the same folder added twice. They're
    /// listed by id, whichever folder is read first, so the order is the
    /// same each time the menu reads the sets as it opens.
    func testSetsWithOneNameAreListedByID() throws {
        try set("a", id: "user-board-2", name: "Board", in: "Added")
        try set("b", id: "user-board", name: "Board", in: "Added")
        try set("board", id: "board", name: "Board", in: "Bundled")
        XCTAssertEqual(discovered().map(\.id), ["board", "user-board", "user-board-2"])
    }

    func testSkipsBrokenPacksAndKeepsGoodOnes() throws {
        func pack(_ folder: String, _ json: String?) throws {
            let dir = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let json { try json.write(to: dir.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8) }
        }
        let good = #"{"id":"good","name":"Good","keys":{"default":{"down":["a.wav"]}}}"#
        try pack("good", good)
        try pack("copy-of-good", good)                                              // duplicate id
        try pack("typo", #"{"id":"typo","name":"Typo","keys":{"default":{"down":["a.wav"]}"#)  // malformed
        try pack("no-default", #"{"id":"nd","name":"No Default","keys":{"space":{"down":["s.wav"]}}}"#)
        try pack("empty-default", #"{"id":"ed","name":"Empty","keys":{"default":{"down":[]}}}"#)
        try pack("_extras", nil)                                                    // not a pack

        let found = SoundPack.discover(in: root)
        XCTAssertEqual(found.map(\.id), ["good"])
    }
}
