import XCTest
@testable import Thockbox

/// What the updater accepts from a download before it touches the installed
/// app: exactly one app, ours, of the release's version, correctly signed.
@MainActor
final class UpdateUnpackTests: XCTestCase {
    private var work: URL!
    /// The updater compares against the running app's bundle ID; under XCTest
    /// that's the test runner's.
    private let ownID = Bundle.main.bundleIdentifier ?? "com.apple.dt.xctest.tool"

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("UnpackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    override class func tearDown() {
        if let shared { try? FileManager.default.removeItem(at: shared.deletingLastPathComponent()) }
        shared = nil
    }

    /// A minimal app bundle, ad-hoc signed.
    private func makeApp(id: String, version: String, in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("ThockBox.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: macOS.appendingPathComponent("ThockBox"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macOS.appendingPathComponent("ThockBox").path)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version,
                                   "CFBundleExecutable": "ThockBox", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Updater.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return app
    }

    private func zip(_ app: URL) throws -> URL {
        let archive = work.appendingPathComponent("update.zip")
        try Updater.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
        return archive
    }

    private static var shared: URL?

    /// A disk image like the one a release ships, holding version 1.2.0 of
    /// the app running these tests. Made once for all of them: making one
    /// takes seconds (hdiutil mounts a scratch image to fill it), which was
    /// most of the time these tests took, and they only read it.
    private func diskImage() throws -> URL {
        if let shared = Self.shared { return shared }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("UnpackTests-image-\(UUID().uuidString)")
        let app = try makeApp(id: ownID, version: "1.2.0", in: folder.appendingPathComponent("stage"))
        let dmg = folder.appendingPathComponent("update.dmg")
        try Updater.run("/usr/bin/hdiutil", ["create", "-volname", "ThockBox", "-srcfolder", app.deletingLastPathComponent().path,
                                            "-fs", "HFS+", "-format", "UDZO", "-ov", "-quiet", dmg.path])
        Self.shared = dmg
        return dmg
    }

    private func unpack(_ download: URL, expecting version: String = "1.2.0") throws -> URL {
        let into = work.appendingPathComponent("into-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        return try Updater.unpack(download, in: into, expecting: version)
    }

    private func assertRefused(_ download: URL, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try unpack(download), file: file, line: line) { error in
            XCTAssertEqual((error as? UpdateError)?.message, message, file: file, line: line)
        }
    }

    private func stage() throws -> URL {
        let folder = work.appendingPathComponent("stage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Which volume is mounted at `mount`, nil if none is. Asked through a
    /// new URL each time: one that was asked before answers from memory.
    private func volumeID(at mount: URL) -> String? {
        try? URL(fileURLWithPath: mount.path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    func testAcceptsOurSignedAppFromAZip() throws {
        let app = try makeApp(id: ownID, version: "1.2.0", in: try stage())
        XCTAssertEqual(try unpack(zip(app)).lastPathComponent, "ThockBox.app")
    }

    func testAcceptsOurSignedAppFromADiskImage() throws {
        XCTAssertEqual(try unpack(diskImage()).lastPathComponent, "ThockBox.app")
    }

    /// A symlink named ThockBox.app inside a zip or disk image is rejected:
    /// `ditto` follows top-level symlinks (bypassing size limits) and
    /// `replaceItemAt` would swap the installed app for a link.
    func testRejectsASymlinkNamedAppInZipAndDiskImage() throws {
        let realApp = try makeApp(id: ownID, version: "1.2.0", in: try stage())

        // Zip containing a symlink ThockBox.app -> realApp.
        let zipFolder = try stage()
        let zipLink = zipFolder.appendingPathComponent("ThockBox.app")
        try FileManager.default.createSymbolicLink(at: zipLink, withDestinationURL: realApp)
        let archive = work.appendingPathComponent("link-\(UUID().uuidString).zip")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = zipFolder
        zipProc.arguments = ["-qry", archive.path, "ThockBox.app"]
        try zipProc.run()
        zipProc.waitUntilExit()
        XCTAssertEqual(zipProc.terminationStatus, 0)
        let zipInto = work.appendingPathComponent("zip-link-into")
        try FileManager.default.createDirectory(at: zipInto, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Updater.unpack(archive, in: zipInto, expecting: "1.2.0")) { error in
            XCTAssertEqual((error as? UpdateError)?.message, "The download doesn't contain the app.")
        }

        // Disk image containing a symlink ThockBox.app -> realApp.
        let dmgFolder = try stage()
        let dmgLink = dmgFolder.appendingPathComponent("ThockBox.app")
        try FileManager.default.createSymbolicLink(at: dmgLink, withDestinationURL: realApp)
        let dmg = work.appendingPathComponent("link-\(UUID().uuidString).dmg")
        try Updater.run("/usr/bin/hdiutil", ["create", "-volname", "ThockBox", "-srcfolder", dmgFolder.path,
                                             "-fs", "HFS+", "-format", "UDZO", "-ov", "-quiet", dmg.path])
        let dmgInto = work.appendingPathComponent("dmg-link-into")
        try FileManager.default.createDirectory(at: dmgInto, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Updater.unpack(dmg, in: dmgInto, expecting: "1.2.0")) { error in
            XCTAssertEqual((error as? UpdateError)?.message, "The download doesn't contain the app.")
        }
    }

    /// The limit on the download says nothing about what it unpacks to: a
    /// disk image of a few megabytes can hold more than the disk has room
    /// for. What's in it is measured first, and nothing is copied out of
    /// one that holds too much. (Here the app, a few files, is too much.)
    func testNothingIsCopiedOutOfADiskImageThatHoldsTooMuch() throws {
        let into = work.appendingPathComponent("into")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Updater.unpack(diskImage(), in: into, expecting: "1.2.0", limit: 8192)) { error in
            XCTAssertEqual((error as? UpdateError)?.message, "The download is too large to be ThockBox.")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: into.path), [], "nothing was copied")
    }

    /// A zip can't be measured before it's unpacked, so what comes out is
    /// measured as it does. This one is a few kilobytes and holds a file
    /// of 64 MB.
    func testAZipThatUnpacksToTooMuchIsRefused() throws {
        let app = try makeApp(id: ownID, version: "1.2.0", in: try stage())
        let filler = app.appendingPathComponent("Contents/Resources/filler")
        try FileManager.default.createDirectory(at: filler.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        try handle.truncate(atOffset: 64 * 1024 * 1024)
        try handle.close()
        let archive = try zip(app)
        XCTAssertLessThan(try XCTUnwrap(archive.resourceValues(forKeys: [.fileSizeKey]).fileSize), 1024 * 1024)

        let into = work.appendingPathComponent("into")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Updater.unpack(archive, in: into, expecting: "1.2.0", limit: 1024 * 1024)) { error in
            XCTAssertEqual((error as? UpdateError)?.message, "The download is too large to be ThockBox.")
        }
    }

    /// Unpacking doesn't run to its end first: it's stopped as soon as the
    /// folder it fills holds too much. (The tool here would take a minute,
    /// and the folder already holds more than it may.)
    func testAToolFillingAFolderIsStoppedOnceItHoldsTooMuch() throws {
        let folder = try stage()
        try Data(count: 10_000).write(to: folder.appendingPathComponent("a"))
        let started = Date()
        XCTAssertThrowsError(try Updater.run("/bin/sleep", ["60"], filling: folder, upTo: 9_000))
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        // Left alone while there's room.
        XCTAssertNoThrow(try Updater.run("/usr/bin/true", [], filling: folder, upTo: 1_000_000))
    }

    /// Size is what the files hold, not the room they take: a file that's
    /// one long gap takes none here, and a disk image stores it in next to
    /// nothing, but copying it out writes every byte.
    func testSizeCountsWhatFilesHoldAndStopsAtTheLimit() throws {
        let folder = try stage()
        try Data(count: 10_000).write(to: folder.appendingPathComponent("a"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data(count: 5).write(to: folder.appendingPathComponent("sub/b"))
        // The folder itself, "a", "sub" and "sub/b": 4 KB at least for each.
        XCTAssertEqual(Updater.size(of: folder, upTo: 1_000_000), 4096 + 10_000 + 4096 + 4096)
        XCTAssertEqual(Updater.size(of: folder, upTo: 4096 + 10_000 + 4096 + 4096), 4096 + 10_000 + 4096 + 4096)
        XCTAssertNil(Updater.size(of: folder, upTo: 4096 + 10_000 + 4096 + 4095))

        let gap = folder.appendingPathComponent("gap")
        FileManager.default.createFile(atPath: gap.path, contents: nil)
        let handle = try FileHandle(forWritingTo: gap)
        try handle.truncate(atOffset: 50 * 1024 * 1024 * 1024)
        try handle.close()
        XCTAssertNil(Updater.size(of: folder, upTo: Updater.maxUnpackedBytes))
        XCTAssertGreaterThanOrEqual(Updater.maxUnpackedBytes, Updater.maxDownloadBytes,
                                    "a download within its limit may hold as much uncompressed")
    }

    /// Quitting while an update installs used to leave its disk image
    /// mounted and its scratch folder in place until restart: the steps
    /// that put them away never got to end. What a step did put away is
    /// left alone.
    func testQuittingMidInstallUnmountsTheImageAndDeletesTheScratchFolder() throws {
        let finished = try stage()
        Updater.underWay.add(folder: finished)
        Updater.underWay.remove(folder: finished)
        let scratch = try stage()
        Updater.underWay.add(folder: scratch)
        let mount = try Updater.attach(diskImage())
        let volume = try XCTUnwrap(volumeID(at: mount))

        // Longer than quitting waits: unmounting takes a fraction of a
        // second, but seconds when other tests keep the disks busy.
        Updater.clearAway(waiting: 60)
        XCTAssertNotEqual(volumeID(at: mount), volume, "still mounted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.path))
        let left = try XCTUnwrap(Updater.underWay.takeAll(waiting: 1))
        XCTAssertTrue(left.mounts.isEmpty && left.folders.isEmpty, "nothing is cleared away twice")
    }

    /// Quitting unmounts on the main thread's time. An unmount that hangs
    /// (a disk that stopped answering) would have kept ThockBox from
    /// quitting at all.
    func testQuittingDoesntWaitForAnUnmountThatHangs() throws {
        let scratch = try stage()
        Updater.underWay.add(folder: scratch)
        _ = Updater.underWay.mounting { URL(fileURLWithPath: "/Volumes/ThockBox that isn't there") }
        let hanging = (tool: "/bin/sh", arguments: ["-c", "sleep 4"])

        let start = Date()
        Updater.clearAway(waiting: 0.5, using: [hanging])
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.path), "it's deleted after the unmount")
    }

    /// If hdiutil can't mount it (macOS 27 deprecates `hdiutil attach`),
    /// `diskutil image attach` does, and its output reads the same.
    func testMountsWithDiskutilWhenHdiutilFails() throws {
        try XCTSkipUnless((try? Updater.output("/usr/sbin/diskutil", ["image", "attach", "--help"])) != nil,
                          "diskutil image needs a newer macOS")
        let failing = (tool: "/usr/bin/false", arguments: [String]())
        let mount = try Updater.attach(diskImage(), using: [failing, Updater.attachCommands[1]])
        defer { Updater.detach(mount) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: mount.appendingPathComponent("ThockBox.app").path))
    }

    /// The same for unmounting: macOS 27 deprecates `hdiutil detach` too,
    /// and a disk image left mounted would show up as a second ThockBox.
    func testUnmountsWithDiskutilWhenHdiutilFails() throws {
        let mount = try Updater.attach(diskImage())
        // The volume, not what's at its path: once this one is unmounted,
        // macOS gives "/Volumes/ThockBox" to the next disk image of that
        // name, and the tests in another checkout mount theirs at any moment.
        let volume = try XCTUnwrap(volumeID(at: mount))
        let failing = (tool: "/usr/bin/false", arguments: [String]())
        Updater.detach(mount, using: [failing, Updater.detachCommands[1]])
        XCTAssertNotEqual(volumeID(at: mount), volume, "still mounted")
        // And quitting has nothing left to unmount.
        XCTAssertEqual(Updater.underWay.takeAll(waiting: 1)?.mounts, [])
    }

    /// An app opened straight from its disk image can't be replaced (nor
    /// one opened from Downloads without being moved, which macOS runs from
    /// a read-only copy). It says to move it, before anything is downloaded;
    /// it used to say "The update couldn't be installed." at every try.
    func testAnAppOnAReadOnlyVolumeSaysToMoveIt() throws {
        let mount = try Updater.attach(diskImage())
        defer { Updater.detach(mount) }
        XCTAssertThrowsError(try Updater.scratchFolder(for: mount.appendingPathComponent("ThockBox.app"))) { error in
            XCTAssertEqual((error as? UpdateError)?.message, "ThockBox can't be updated where it is. "
                + "Move it to your Applications folder, open it from there, then try again.")
        }
    }

    /// An app moved or renamed while it runs isn't where it was opened from
    /// any more. The swap would put the new version back at the old place
    /// and leave the copy that was moved as old as it was, so it's refused.
    func testAnAppThatWasMovedIsntUpdatedAtItsOldPlace() throws {
        let folder = try stage()
        let app = folder.appendingPathComponent("ThockBox.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let scratch = try Updater.scratchFolder(for: app)
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.path, isDirectory: &isFolder) && isFolder.boolValue)
        try FileManager.default.removeItem(at: scratch)

        try FileManager.default.moveItem(at: app, to: folder.appendingPathComponent("Moved.app"))
        XCTAssertThrowsError(try Updater.scratchFolder(for: app)) { error in
            XCTAssertEqual((error as? UpdateError)?.message,
                           "ThockBox was moved or renamed since it was opened. Quit and reopen it, then try again.")
        }
    }

    func testRefusesAnotherVersion() throws {
        let app = try makeApp(id: ownID, version: "1.1.9", in: try stage())
        assertRefused(try zip(app), "The download doesn't match the release.")
    }

    func testRefusesAnotherApp() throws {
        let app = try makeApp(id: "com.example.other", version: "1.2.0", in: try stage())
        assertRefused(try zip(app), "The download doesn't match the release.")
    }

    func testRefusesAnAppChangedAfterSigning() throws {
        let app = try makeApp(id: ownID, version: "1.2.0", in: try stage())
        try "#!/bin/sh\necho changed\n".write(to: app.appendingPathComponent("Contents/MacOS/ThockBox"),
                                             atomically: true, encoding: .utf8)
        assertRefused(try zip(app), "The download's signature is invalid.")
    }

    func testRefusesAnArchiveWithoutTheApp() throws {
        let folder = try stage()
        try "notes".write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        let archive = work.appendingPathComponent("update.zip")
        try Updater.run("/usr/bin/ditto", ["-c", "-k", folder.path, archive.path])
        assertRefused(archive, "The download doesn't contain the app.")
    }

    /// A release build only installs an update signed with its own
    /// certificate; an ad-hoc local build accepts any valid signature.
    func testOnlyOurSignatureIsAccepted() {
        XCTAssertNil(Updater.refusal(signedByUs: true, notarized: false, runningAdHoc: false, runningNotarized: false))
        XCTAssertEqual(Updater.refusal(signedByUs: false, notarized: true, runningAdHoc: false, runningNotarized: false),
                       "The download isn't signed by ThockBox's release certificate.")
        XCTAssertNil(Updater.refusal(signedByUs: false, notarized: false, runningAdHoc: true, runningNotarized: false))
    }

    /// A notarized copy only takes a notarized update, so the certificate
    /// alone isn't enough to ship one. Copies that aren't notarized
    /// (releases before 1.11.5, local builds) keep updating as they did.
    func testANotarizedCopyOnlyTakesANotarizedUpdate() {
        XCTAssertNil(Updater.refusal(signedByUs: true, notarized: true, runningAdHoc: false, runningNotarized: true))
        XCTAssertEqual(Updater.refusal(signedByUs: true, notarized: false, runningAdHoc: false, runningNotarized: true),
                       "The download isn't notarized by Apple.")
        XCTAssertNil(Updater.refusal(signedByUs: true, notarized: false, runningAdHoc: false, runningNotarized: false))
    }

    /// Apple has no ticket for an app signed ad hoc a moment ago.
    func testAnAdHocAppIsntNotarized() throws {
        XCTAssertFalse(Updater.isNotarized(try makeApp(id: ownID, version: "1.2.0", in: try stage())))
    }

    /// The forged-update case: an ad-hoc signed app with the right bundle
    /// ID and version gets through unpacking (its signature is valid) but
    /// doesn't meet a certificate-signed app's requirement, so it's refused.
    /// Under XCTest the "running app" is the Apple-signed test runner.
    func testAnAdHocDownloadDoesntMeetACertificateSignedRequirement() throws {
        let folder = work.appendingPathComponent("src")
        let app = try makeApp(id: ownID, version: "1.2.0", in: folder)
        let unpacked = try unpack(zip(app))
        XCTAssertFalse(Updater.satisfiesOwnRequirement(unpacked))
        XCTAssertNotNil(Updater.refusal(signedByUs: Updater.satisfiesOwnRequirement(unpacked), notarized: false,
                                        runningAdHoc: false, runningNotarized: false))
    }

    /// An ad-hoc signature has no certificate, so nobody signed it as far
    /// as a grant goes (and the grant is reset).
    func testAnAdHocDownloadHasNoSigner() throws {
        let folder = work.appendingPathComponent("src")
        let app = try makeApp(id: ownID, version: "1.2.0", in: folder)
        let unpacked = try unpack(zip(app))
        XCTAssertNil(Updater.signer(of: unpacked))
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: Updater.ownSigner, download: Updater.signer(of: unpacked)))
    }

    /// A certificate is read from a signature that has one, here a tool
    /// that comes with macOS. Apple signs those itself and not as a
    /// developer team, so like a self-signed build it has none.
    func testASignersCertificateIsRead() throws {
        let tool = URL(fileURLWithPath: "/usr/bin/codesign")
        let signer = try XCTUnwrap(Updater.signer(of: tool))
        XCTAssertFalse(signer.certificate.isEmpty)
        XCTAssertNil(signer.team)
        // The same each time it's read. (Not the same as another tool's:
        // on macOS 15 Apple signs its tools with more than one certificate.)
        XCTAssertEqual(Updater.signer(of: tool), signer)
        XCTAssertTrue(Updater.keepsGrant(signedByUs: true, running: signer, download: signer))
    }

    /// When an update keeps the Accessibility grant. It was "only with the
    /// very same certificate", written for the one move from the
    /// self-signed certificate to the Developer ID; but a Developer ID is
    /// renewed every five years, the renewed one is another certificate of
    /// the same team, and macOS goes by the team. Everyone would have been
    /// sent to grant access again for nothing.
    func testWhichUpdatesKeepTheGrant() {
        let selfSigned = Updater.Signer(certificate: Data([1]), team: nil)
        let developerID = Updater.Signer(certificate: Data([2]), team: "22R95V8NA5")
        let renewed = Updater.Signer(certificate: Data([3]), team: "22R95V8NA5")
        let anotherTeam = Updater.Signer(certificate: Data([4]), team: "OTHERTEAM1")
        let anotherSelfSigned = Updater.Signer(certificate: Data([5]), team: nil)

        // The same certificate, whichever kind.
        XCTAssertTrue(Updater.keepsGrant(signedByUs: true, running: selfSigned, download: selfSigned))
        XCTAssertTrue(Updater.keepsGrant(signedByUs: true, running: developerID, download: developerID))
        // A renewed Developer ID of the same team.
        XCTAssertTrue(Updater.keepsGrant(signedByUs: true, running: developerID, download: renewed))
        // From the self-signed certificate to the Developer ID (1.11.4 to
        // 1.11.5): a grant from 1.11.3 or earlier names only the first.
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: selfSigned, download: developerID))
        // Another team, or another self-signed certificate.
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: developerID, download: anotherTeam))
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: selfSigned, download: anotherSelfSigned))
        // Nothing that doesn't meet the running app's requirement, and
        // nothing to or from an ad-hoc build.
        XCTAssertFalse(Updater.keepsGrant(signedByUs: false, running: developerID, download: developerID))
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: nil, download: developerID))
        XCTAssertFalse(Updater.keepsGrant(signedByUs: true, running: developerID, download: nil))
    }
}
