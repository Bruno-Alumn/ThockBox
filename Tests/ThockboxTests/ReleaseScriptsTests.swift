import XCTest
@testable import Thockbox

/// The release scripts, run in throwaway folders with stand-in tools first
/// on PATH: nothing is signed, notarized or published, and "GitHub" is a
/// folder next to the checkout.
final class ReleaseScriptsTests: XCTestCase {
    private var work: URL!
    private var bin: URL { work.appendingPathComponent("bin") }
    private var checkout: URL { work.appendingPathComponent("checkout") }
    private let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts")
    private let developerID = "Developer ID Application: Someone (TEAM)"

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("ReleaseScripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work.appendingPathComponent("tmp"), withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    /// Runs shell commands with nothing of this Mac's in their environment:
    /// the stand-ins come first on PATH, Homebrew (and so the real gh) isn't
    /// on it, and git reads no settings and can't be pointed at the real
    /// repository by whatever started the tests.
    @discardableResult
    private func sh(_ commands: String, in folder: URL? = nil) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-euc", commands]
        process.currentDirectoryURL = folder ?? work
        process.environment = [
            "PATH": "\(bin.path):/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": work.appendingPathComponent("tmp").path,
            "SCRIPTS": scripts.path,
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    /// A tool on PATH that does nothing but exit as `script` says.
    private func standIn(_ name: String, _ script: String = "exit 0") throws {
        let tool = bin.appendingPathComponent(name)
        try "#!/bin/sh\n\(script)\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    }

    // MARK: - release_check.sh

    /// A checkout ready to release 9.9.9: on main, clean, at the same commit
    /// as "GitHub" (a bare repository beside it), with gh signed in, Xcode
    /// selected and notarytool able to sign in.
    private func makeCheckout() throws {
        try standIn("gh")
        try standIn("xcrun")
        let made = try sh("""
            git init -q --bare -b main origin.git
            git init -q -b main checkout
            cd checkout
            mkdir scripts packaging
            cp "$SCRIPTS/release_check.sh" "$SCRIPTS/release_notes.sh" scripts/
            printf '# Changelog\\n\\n## 9.9.9\\n\\n- A change.\\n' > CHANGELOG.md
            echo cask > packaging/thockbox.rb
            git add -A
            git commit -q -m first
            git remote add origin ../origin.git
            git push -q origin main
            """)
        XCTAssertEqual(made.status, 0, made.output)
    }

    private func releaseCheck(identity: String? = nil) throws -> (status: Int32, output: String) {
        try sh("scripts/release_check.sh 9.9.9 '\(identity ?? developerID)' '\(developerID)'", in: checkout)
    }

    /// The other tests each put one thing in the way; this is the same
    /// checkout with nothing in it.
    func testACleanMainThatMatchesGitHubIsReady() throws {
        try makeCheckout()
        let check = try releaseCheck()
        XCTAssertEqual(check.status, 0, check.output)
        XCTAssertTrue(check.output.hasPrefix("Ready to release 9.9.9"), check.output)
    }

    /// A tag made by hand that GitHub doesn't have. gh refuses to publish
    /// while it's there, and that's the last step: after the build, both
    /// notarizations, and the cask pointed at an image that isn't published.
    func testATagOnlyThisCheckoutHasIsFoundBeforeAnythingIsBuilt() throws {
        try makeCheckout()
        try sh("git tag v9.9.9", in: checkout)
        var check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("this checkout has a tag v9.9.9 that GitHub doesn't"), check.output)

        // Once GitHub has it too, it's the version that wasn't raised.
        try sh("git push -q origin v9.9.9", in: checkout)
        check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("v9.9.9 is already published"), check.output)
        XCTAssertFalse(check.output.contains("GitHub doesn't"), check.output)
    }

    /// The command line tools alone compile, sign and notarize, so a release
    /// went through without Xcode selected, with no Shortcuts actions in it.
    func testXcodeHasToBeSelected() throws {
        try makeCheckout()
        try standIn("xcrun", #"[ "$1" != --find ]"#)
        let check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("Xcode isn't selected, so the app would have no Shortcuts actions"),
                      check.output)
    }

    /// Everything in the way is listed in one go, not found one run at a
    /// time: here a branch with a stray file, an ad-hoc build, and neither
    /// gh nor notarytool signed in.
    func testEverythingInTheWayIsListedAtOnce() throws {
        try makeCheckout()
        try standIn("gh", "exit 1")
        try standIn("xcrun", #"[ "$1" = --find ]"#)
        try sh("git checkout -q -b topic && echo x > stray.txt && echo changed > packaging/thockbox.rb", in: checkout)
        let check = try releaseCheck(identity: "-")
        XCTAssertEqual(check.status, 1, check.output)
        for problem in ["so the build would be signed with \"-\"", "this checkout is on topic, not main",
                        "?? stray.txt", "gh isn't signed in to GitHub", "notarytool can't sign in"] {
            XCTAssertTrue(check.output.contains(problem), "missing \"\(problem)\" in:\n\(check.output)")
        }
        // The cask is the one file an earlier attempt leaves changed.
        XCTAssertFalse(check.output.contains("thockbox.rb"), check.output)
    }

    // MARK: - make_dmg.sh

    /// A minimal ThockBox.app, ad-hoc signed, that the updater would take
    /// as version 1.2.0 of the app running these tests.
    private func makeApp() throws -> URL {
        let app = work.appendingPathComponent("built/ThockBox.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: macOS.appendingPathComponent("ThockBox"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: macOS.appendingPathComponent("ThockBox").path)
        let info: [String: Any] = ["CFBundleIdentifier": Bundle.main.bundleIdentifier ?? "com.apple.dt.xctest.tool",
                                   "CFBundleShortVersionString": "1.2.0",
                                   "CFBundleExecutable": "ThockBox", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Updater.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return app
    }

    /// Makes the disk image with make_dmg.sh and checks it's one a person
    /// can install from (the app beside a link to Applications) and one the
    /// updater in an installed copy takes the app out of.
    private func assertMakesAnInstallableDiskImage(file: StaticString = #filePath, line: UInt = #line) throws {
        let app = try makeApp()
        let dmg = work.appendingPathComponent("ThockBox-1.2.0.dmg")
        let made = try sh("\"$SCRIPTS/make_dmg.sh\" '\(app.path)' '\(dmg.path)'")
        XCTAssertEqual(made.status, 0, made.output, file: file, line: line)

        let mount = try Updater.attach(dmg)
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: mount.appendingPathComponent("Applications").path)
        Updater.detach(mount)
        XCTAssertEqual(link, "/Applications", file: file, line: line)

        let into = work.appendingPathComponent("into")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        XCTAssertEqual(try Updater.unpack(dmg, in: into, expecting: "1.2.0").lastPathComponent, "ThockBox.app",
                       file: file, line: line)
        // The staging folder is gone whichever tool made the image.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.appendingPathComponent("tmp").path), [],
                       file: file, line: line)
    }

    func testTheDiskImageHoldsTheAppBesideALinkToApplications() throws {
        try assertMakesAnInstallableDiskImage()
    }

    /// macOS 27 marks `hdiutil create` deprecated. Once it stops making
    /// images, `diskutil image create` makes this one, and it installs and
    /// updates the same (its volume is APFS, not HFS+).
    func testTheDiskImageIsMadeWithDiskutilWhenHdiutilFails() throws {
        try XCTSkipUnless((try? Updater.output("/usr/sbin/diskutil", ["image", "create", "from", "--help"])) != nil,
                          "diskutil image needs a newer macOS")
        try standIn("hdiutil", "exit 1")
        try assertMakesAnInstallableDiskImage()
    }
}
