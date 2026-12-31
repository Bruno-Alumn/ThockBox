import XCTest
@testable import Thockbox

/// The release scripts, run in throwaway folders with stand-in tools first
/// on PATH: nothing is signed, notarized or published, and "GitHub" is a
/// folder next to the checkout.
final class ReleaseScriptsTests: XCTestCase {
    private var work: URL!
    private var bin: URL { work.appendingPathComponent("bin") }
    private var checkout: URL { work.appendingPathComponent("checkout") }
    private static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let scripts = repository.appendingPathComponent("scripts")
    private let developerID = "Developer ID Application: Someone (TEAM)"

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("ReleaseScripts-\(UUID().uuidString)")
        try Self.makeRoot(work)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
    }

    override class func tearDown() {
        if let shared { try? FileManager.default.removeItem(at: shared) }
        shared = nil
        template = nil
        diskImages = nil
    }

    /// Where what several tests share is made, once: the checkout they each
    /// take a copy of, and the disk images.
    private static var shared: URL?

    private static func sharedFolder() throws -> URL {
        if let shared { return shared }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ReleaseScripts-shared-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        shared = folder
        return folder
    }

    /// A folder to run commands in: its `bin` comes first on PATH, and its
    /// `tmp` is their temporary folder.
    private static func makeRoot(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        if let git {
            try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("bin/git").path, withDestinationPath: git)
        }
    }

    /// git itself. /usr/bin/git finds it afresh every time it's called, and
    /// git calls itself to talk to a repository: that was a third of the
    /// time a release check took here.
    private static let git: String? = {
        guard let found = try? Updater.output("/usr/bin/xcrun", ["-f", "git"]) else { return nil }
        let path = String(decoding: found, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }()

    /// Shell commands with nothing of this Mac's in their environment: the
    /// stand-ins come first on PATH, Homebrew (and so the real gh) isn't on
    /// it, and git reads no settings and can't be pointed at the real
    /// repository by whatever started the tests.
    private static func shell(_ commands: String, in folder: URL, root: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-euc", commands]
        process.currentDirectoryURL = folder
        process.environment = [
            "PATH": "\(root.appendingPathComponent("bin").path):/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": root.appendingPathComponent("tmp").path,
            "SCRIPTS": scripts.path,
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        return process
    }

    private static func finish(_ process: Process) -> (status: Int32, output: String) {
        let pipe = process.standardOutput as? Pipe
        let output = String(decoding: pipe?.fileHandleForReading.readDataToEndOfFile() ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    @discardableResult
    private static func sh(_ commands: String, in folder: URL, root: URL) throws -> (status: Int32, output: String) {
        let process = shell(commands, in: folder, root: root)
        try process.run()
        return finish(process)
    }

    @discardableResult
    private func sh(_ commands: String, in folder: URL? = nil) throws -> (status: Int32, output: String) {
        try Self.sh(commands, in: folder ?? work, root: work)
    }

    /// A tool on PATH that does nothing but what `script` says.
    private static func standIn(_ name: String, _ script: String = "exit 0", root: URL) throws {
        let tool = root.appendingPathComponent("bin").appendingPathComponent(name)
        try "#!/bin/sh\n\(script)\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    }

    private func standIn(_ name: String, _ script: String = "exit 0") throws {
        try Self.standIn(name, script, root: work)
    }

    private func read(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    private func mode(of file: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    }

    // MARK: - release_check.sh

    /// An Info.plist laid out like the app's: a key on one line, its value
    /// on the next.
    private static func infoPlist(version: String, build: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>CFBundleIdentifier</key>
        \t<string>com.example.app</string>
        \t<key>CFBundleShortVersionString</key>
        \t<string>\(version)</string>
        \t<key>CFBundleVersion</key>
        \t<string>\(build)</string>
        \t<key>LSMinimumSystemVersion</key>
        \t<string>13.0</string>
        </dict>
        </plist>

        """
    }

    private static var template: URL?

    /// The checkout the tests each copy, made once: making it is a dozen
    /// git commands, and every test used to make its own.
    ///
    /// It's ready to release 9.9.9, build 12: on main, clean, at the same
    /// commit as "GitHub" (a bare repository beside it), which has released
    /// 9.9.8, build 11.
    private static func checkoutTemplate() throws -> URL {
        if let template { return template }
        let root = try sharedFolder().appendingPathComponent("template")
        try makeRoot(root)
        try infoPlist(version: "9.9.8", build: "11").write(to: root.appendingPathComponent("released.plist"), atomically: true, encoding: .utf8)
        try infoPlist(version: "9.9.9", build: "12").write(to: root.appendingPathComponent("next.plist"), atomically: true, encoding: .utf8)
        let made = try sh("""
            git init -q --bare -b main origin.git
            git init -q -b main checkout
            cd checkout
            mkdir scripts packaging Resources
            cp "$SCRIPTS/release_check.sh" "$SCRIPTS/release_notes.sh" scripts/
            cp ../released.plist Resources/Info.plist
            printf '# Changelog\\n\\n## 9.9.8\\n\\n- An older change.\\n' > CHANGELOG.md
            echo cask > packaging/thockbox.rb
            git add -A
            git commit -q -m 'Version 9.9.8'
            git remote add origin ../origin.git
            git push -q origin main
            # GitHub makes the tag when a release is published; a checkout
            # needn't have it.
            git push -q origin main:refs/tags/v9.9.8
            cp ../next.plist Resources/Info.plist
            printf '# Changelog\\n\\n## 9.9.9\\n\\n- A change.\\n\\n## 9.9.8\\n\\n- An older change.\\n' > CHANGELOG.md
            git commit -q -a -m 'Version 9.9.9'
            git push -q origin main
            """, in: root, root: root)
        guard made.status == 0 else { throw XCTSkip("couldn't make a checkout: \(made.output)") }
        template = root
        return root
    }

    /// A copy of that checkout and its "GitHub", with gh signed in and the
    /// checks passed there, Xcode selected and notarytool able to sign in.
    private func makeCheckout() throws {
        let template = try Self.checkoutTemplate()
        for name in ["origin.git", "checkout"] {
            try FileManager.default.copyItem(at: template.appendingPathComponent(name), to: work.appendingPathComponent(name))
        }
        try standInGitHub(checks: """
            completed success Unit tests
            completed success App bundle and launch check
            completed skipped No AI credits
            completed success test
            """)
        try standIn("xcrun")
    }

    /// gh, signed in, answering what GitHub says of the commit's checks:
    /// a line each, "<status> <conclusion> <name>", as release_check.sh
    /// asks for them.
    private func standInGitHub(checks: String) throws {
        try standIn("gh", """
            [ "$1" = api ] || exit 0
            cat <<'CHECKS'
            \(checks)
            CHECKS
            """)
    }

    private func releaseCheck(_ version: String = "9.9.9", identity: String? = nil) throws -> (status: Int32, output: String) {
        try sh("scripts/release_check.sh \(version) '\(identity ?? developerID)' '\(developerID)'", in: checkout)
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

    /// The version was raised and the build number left as it was, which
    /// by hand is easily done: nothing stopped that release. Here GitHub's
    /// newest release, 9.9.8, had build 11.
    func testTheBuildNumberHasToBeRaisedSinceTheLastRelease() throws {
        try makeCheckout()
        try Self.infoPlist(version: "9.9.9", build: "11")
            .write(to: checkout.appendingPathComponent("Resources/Info.plist"), atomically: true, encoding: .utf8)
        try sh("git commit -q -a -m 'Build number back' && git push -q origin main", in: checkout)
        let check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("the build number (CFBundleVersion in Resources/Info.plist) is 11, and v9.9.8 had 11: raise it"),
                      check.output)
    }

    /// Entries added to the changelog after its section was named, or a
    /// section named by hand with some left behind: they'd be in the app
    /// without being in its release notes or in What's New.
    func testEntriesLeftUnderUnreleasedStopTheRelease() throws {
        try makeCheckout()
        let changelog = checkout.appendingPathComponent("CHANGELOG.md")
        let rest = try read(changelog).replacingOccurrences(of: "# Changelog\n\n", with: "")
        try ("# Changelog\n\n## Unreleased\n\n- Left behind.\n\n" + rest).write(to: changelog, atomically: true, encoding: .utf8)
        try sh("git commit -q -a -m 'One more' && git push -q origin main", in: checkout)
        var check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("CHANGELOG.md still has entries under \"## Unreleased\""), check.output)

        // The heading alone, with nothing under it, leaves nothing out.
        try ("# Changelog\n\n## Unreleased\n\n" + rest).write(to: changelog, atomically: true, encoding: .utf8)
        try sh("git commit -q -a -m 'Moved' && git push -q origin main", in: checkout)
        check = try releaseCheck()
        XCTAssertEqual(check.status, 0, check.output)
    }

    /// What's released is the commit that is built, so its checks on GitHub
    /// have to have passed: main can be ahead of the last pull request that
    /// was checked, and a failure there used to stop nothing.
    func testTheChecksOnGitHubHaveToHavePassed() throws {
        try makeCheckout()
        let commit = try sh("git rev-parse --short HEAD", in: checkout).output.trimmingCharacters(in: .whitespacesAndNewlines)

        // As GitHub answered for main on 2026-11-17, when the unit tests hung.
        try standInGitHub(checks: """
            completed failure test
            completed skipped No AI credits
            completed success App bundle and launch check
            completed cancelled Unit tests
            """)
        var check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("the checks on GitHub didn't pass for \(commit): test (failure), Unit tests (cancelled)"),
                      check.output)

        try standInGitHub(checks: """
            completed success App bundle and launch check
            in_progress null Unit tests
            queued null test
            """)
        check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("the checks on GitHub haven't finished for \(commit): Unit tests, test"), check.output)

        try standIn("gh", #"[ "$1" != api ]"#)
        check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("GitHub didn't say whether the checks passed for \(commit)"), check.output)

        try standIn("gh")
        check = try releaseCheck()
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("no checks have run on GitHub for \(commit)"), check.output)
    }

    /// `make release VERSION=…` would tag and name the disk image by that
    /// version, while the app is built from Info.plist with another: the
    /// updater refuses such a download as not matching its release.
    func testTheVersionReleasedIsTheOneTheAppIsBuiltWith() throws {
        try makeCheckout()
        let check = try releaseCheck("9.9.10")
        XCTAssertEqual(check.status, 1, check.output)
        XCTAssertTrue(check.output.contains("Resources/Info.plist says version \"9.9.9\", not 9.9.10"), check.output)
    }

    // MARK: - bump_version.sh

    private var infoPlist: URL { work.appendingPathComponent("Resources/Info.plist") }
    private var changelog: URL { work.appendingPathComponent("CHANGELOG.md") }

    /// A folder with the two files the script changes: version 2.0.1,
    /// build 27, and a changelog with something unreleased.
    private func makeVersionFiles(plist: String? = nil, changelog text: String? = nil) throws {
        try FileManager.default.createDirectory(at: infoPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (plist ?? Self.infoPlist(version: "2.0.1", build: "27")).write(to: infoPlist, atomically: true, encoding: .utf8)
        try (text ?? "# Changelog\n\nWhat changed.\n\n## Unreleased\n\n- One change that\n  wraps.\n\n- Another.\n\n## 2.0.1\n\n- An older one.\n")
            .write(to: changelog, atomically: true, encoding: .utf8)
    }

    private func bump(_ version: String) throws -> (status: Int32, output: String) {
        try sh("\"$SCRIPTS/bump_version.sh\" '\(version)'")
    }

    /// Step 1 of a release, done by hand until now: the version and the
    /// build number go up, the Unreleased section takes the version's name,
    /// and nothing else in either file changes.
    func testBumpRaisesTheVersionAndTheBuildAndNamesTheSection() throws {
        try makeVersionFiles()
        let plistBefore = try read(infoPlist), changelogBefore = try read(changelog)
        let bumped = try bump("2.1.0")
        XCTAssertEqual(bumped.status, 0, bumped.output)
        XCTAssertTrue(bumped.output.contains("version 2.0.1 → 2.1.0, build 27 → 28"), bumped.output)

        XCTAssertEqual(try read(infoPlist), plistBefore
            .replacingOccurrences(of: "<string>2.0.1</string>", with: "<string>2.1.0</string>")
            .replacingOccurrences(of: "<string>27</string>", with: "<string>28</string>"))
        // No fresh "## Unreleased" is left: no release has left one, and
        // the next change brings the heading with it.
        XCTAssertEqual(try read(changelog), changelogBefore.replacingOccurrences(of: "## Unreleased", with: "## 2.1.0"))
        // Info.plist goes into the app as it is: one only its owner can
        // read would make an app other users of the Mac can't open.
        XCTAssertEqual(try mode(of: infoPlist), 0o644)
        XCTAssertEqual(try mode(of: changelog), 0o644)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.appendingPathComponent("tmp").path), [])

        // And release_notes.sh finds the section the release is published with.
        let notes = try sh("\"$SCRIPTS/release_notes.sh\" 2.1.0")
        XCTAssertEqual(notes.output, "- One change that\n  wraps.\n\n- Another.\n")
    }

    /// The app's own Info.plist is laid out the way the script expects.
    func testBumpReadsTheAppsOwnInfoPlist() throws {
        try makeVersionFiles(plist: try read(Self.repository.appendingPathComponent("Resources/Info.plist")))
        let before = try sh("/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist").output
        let build = try XCTUnwrap(Int(before.trimmingCharacters(in: .whitespacesAndNewlines)))
        let bumped = try bump("999.0.0")
        XCTAssertEqual(bumped.status, 0, bumped.output)
        let after = try sh("""
            /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' Resources/Info.plist
            plutil -lint Resources/Info.plist
            """)
        XCTAssertTrue(after.output.hasPrefix("999.0.0\n\(build + 1)\n"), after.output)
        XCTAssertEqual(after.status, 0, after.output)
    }

    /// Whatever is off, it says so and changes neither file.
    func testBumpChangesNothingWhenAnythingIsOff() throws {
        func assertRefused(_ version: String, _ reason: String, plist: String? = nil, changelog text: String? = nil,
                           line: UInt = #line) throws {
            try makeVersionFiles(plist: plist, changelog: text)
            let plistBefore = try read(infoPlist), changelogBefore = try read(changelog)
            let bumped = try bump(version)
            XCTAssertEqual(bumped.status, 1, bumped.output, line: line)
            XCTAssertTrue(bumped.output.hasPrefix("Nothing was changed:"), bumped.output, line: line)
            XCTAssertTrue(bumped.output.contains(reason), bumped.output, line: line)
            XCTAssertEqual(try read(infoPlist), plistBefore, line: line)
            XCTAssertEqual(try read(changelog), changelogBefore, line: line)
        }
        // A version that isn't higher: nobody would be offered the update.
        try assertRefused("2.0.1", "2.0.1 isn't higher than the current version, 2.0.1")
        try assertRefused("2.0.0", "2.0.0 isn't higher than the current version, 2.0.1")
        try assertRefused("1.99.99", "1.99.99 isn't higher than the current version, 2.0.1")
        // 2.0.10 is higher than 2.0.9, which comparing as text gets wrong.
        try assertRefused("2.0.9", "2.0.9 isn't higher than the current version, 2.0.10",
                          plist: Self.infoPlist(version: "2.0.10", build: "27"))
        for notAVersion in ["2.1", "v2.1.0", "2.01.0", ""] {
            try assertRefused(notAVersion, "\"\(notAVersion)\" isn't a version like 2.1.0")
        }
        try assertRefused("2.1.0", "the build number (CFBundleVersion) is \"27a\", not a whole number",
                          plist: Self.infoPlist(version: "2.0.1", build: "27a"))
        try assertRefused("2.1.0", "isn't laid out as expected",
                          plist: Self.infoPlist(version: "2.0.1", build: "27")
                              .replacingOccurrences(of: "</key>\n\t<string>27", with: "</key><string>27"))
        // Nothing to name, nothing in it, or the name already taken.
        try assertRefused("2.1.0", "CHANGELOG.md has no \"## Unreleased\" section to name 2.1.0",
                          changelog: "# Changelog\n\n## 2.0.1\n\n- An older one.\n")
        try assertRefused("2.1.0", "CHANGELOG.md has nothing under \"## Unreleased\"",
                          changelog: "# Changelog\n\n## Unreleased\n\n## 2.0.1\n\n- An older one.\n")
        try assertRefused("2.1.0", "CHANGELOG.md already has a \"## 2.1.0\" section",
                          changelog: "# Changelog\n\n## Unreleased\n\n- New.\n\n## 2.1.0\n\n- Named by hand.\n")
        try assertRefused("2.1.0", "CHANGELOG.md has more than one \"## Unreleased\" section",
                          changelog: "# Changelog\n\n## Unreleased\n\n- New.\n\n## Unreleased\n\n- Merged twice.\n")
    }

    /// 2.0.9 to 2.0.10, and on to the next first number.
    func testBumpComparesVersionsByNumber() throws {
        try makeVersionFiles(plist: Self.infoPlist(version: "2.0.9", build: "27"))
        var bumped = try bump("2.0.10")
        XCTAssertEqual(bumped.status, 0, bumped.output)
        try makeVersionFiles(plist: Self.infoPlist(version: "2.11.6", build: "27"))
        bumped = try bump("3.0.0")
        XCTAssertEqual(bumped.status, 0, bumped.output)
    }

    // MARK: - update_cask.sh

    private var cask: URL { work.appendingPathComponent("packaging/thockbox.rb") }

    /// The real cask in a folder of its own, and a file for the disk image.
    private func makeCask() throws -> String {
        try FileManager.default.createDirectory(at: cask.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.repository.appendingPathComponent("packaging/thockbox.rb"), to: cask)
        try FileManager.default.createDirectory(at: work.appendingPathComponent("dist"), withIntermediateDirectories: true)
        try Data("a disk image".utf8).write(to: work.appendingPathComponent("dist/ThockBox-9.9.9.dmg"))
        return try read(cask)
    }

    func testTheCaskGetsTheVersionAndTheDiskImagesChecksum() throws {
        let before = try makeCask()
        let updated = try sh("\"$SCRIPTS/update_cask.sh\" 9.9.9 dist/ThockBox-9.9.9.dmg")
        XCTAssertEqual(updated.status, 0, updated.output)
        let sum = try sh("shasum -a 256 dist/ThockBox-9.9.9.dmg | cut -d' ' -f1").output.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(sum.count, 64)
        let after = try read(cask)
        XCTAssertTrue(after.contains("  version \"9.9.9\"\n  sha256 \"\(sum)\"\n"), after)
        // Those two lines and nothing else.
        XCTAssertEqual(after.components(separatedBy: "\n").filter { !$0.hasPrefix("  version ") && !$0.hasPrefix("  sha256 ") },
                       before.components(separatedBy: "\n").filter { !$0.hasPrefix("  version ") && !$0.hasPrefix("  sha256 ") })
    }

    /// Given a path with no disk image at it, the cask got the new version
    /// and an empty sha256, and the script said it had worked.
    func testTheCaskIsLeftAloneWithoutTheDiskImage() throws {
        let before = try makeCask()
        for (arguments, reason) in [
            ("9.9.9 dist/ThockBox-9.9.9.dmgg", "isn't ThockBox-9.9.9.dmg"),
            ("9.9.9 elsewhere/ThockBox-9.9.9.dmg", "there's no disk image at elsewhere/ThockBox-9.9.9.dmg"),
            // Another version's image: the cask would download one file and
            // check it against the other's checksum.
            ("9.9.8 dist/ThockBox-9.9.9.dmg", "isn't ThockBox-9.9.8.dmg"),
            ("'' dist/ThockBox-9.9.9.dmg", "isn't a version"),
        ] {
            let updated = try sh("\"$SCRIPTS/update_cask.sh\" \(arguments)")
            XCTAssertEqual(updated.status, 1, updated.output)
            XCTAssertTrue(updated.output.contains(reason), updated.output)
            XCTAssertTrue(updated.output.contains("packaging/thockbox.rb is unchanged"), updated.output)
            XCTAssertEqual(try read(cask), before, "after: \(arguments)")
        }
        try Data().write(to: work.appendingPathComponent("dist/ThockBox-9.9.9.dmg"))
        let updated = try sh("\"$SCRIPTS/update_cask.sh\" 9.9.9 dist/ThockBox-9.9.9.dmg")
        XCTAssertEqual(updated.status, 1, "an empty file is no disk image: \(updated.output)")
        XCTAssertEqual(try read(cask), before)
    }

    // MARK: - sign_app.sh

    /// codesign, signing nothing: it notes how it was called, and answers
    /// for an app signed with a certificate of the kind in `kind`:
    /// "maintainer" meets every requirement, "own" (self-signed, the
    /// builder's) only one that names its certificate, and "apple" (issued
    /// by Apple, to another team) only that Apple issued it.
    private func standInCodesign(kind: String) throws {
        try kind.write(to: bin.appendingPathComponent("kind"), atomically: true, encoding: .utf8)
        try standIn("codesign", """
            here=$(dirname "$0")
            printf '%s\\n' "$*" >> "$here/codesign.log"
            mode=""
            requirement=""
            for argument in "$@"; do
                case "$argument" in
                    --verify) mode=verify ;;
                    -R=*) requirement=${argument#-R=} ;;
                    --extract-certificates=*) printf 'a certificate' > "${argument#--extract-certificates=}0" ;;
                    --verbose) echo "Identifier=io.github.bruno-alumn.thockbox" >&2 ;;
                esac
            done
            [ "$mode" = verify ] && [ -n "$requirement" ] || exit 0
            case $(cat "$here/kind") in
                maintainer) exit 0 ;;
                apple) [ "$requirement" = "anchor apple generic" ] ;;
                own)
                    leaf=$(printf 'a certificate' | shasum -a 1 | cut -d' ' -f1)
                    case "$requirement" in *"certificate leaf = H\\"$leaf\\""*) exit 0 ;; esac
                    exit 1 ;;
            esac
            """)
    }

    /// Signs with the stand-in, and returns how it went and each signing's
    /// arguments.
    private func signApp(as identity: String) throws -> (status: Int32, output: String, signings: [String]) {
        let signed = try sh("\"$SCRIPTS/sign_app.sh\" Some.app '\(identity)'")
        let log = (try? read(bin.appendingPathComponent("codesign.log"))) ?? ""
        return (signed.status, signed.output, log.components(separatedBy: "\n").filter { $0.contains("--sign") })
    }

    private func releaseRequirement() throws -> String {
        try read(Self.repository.appendingPathComponent("packaging/designated_requirement.txt"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A build signed with a certificate the release requirement names
    /// carries that requirement and no other.
    func testAReleaseIsSignedWithTheRequirementInPackaging() throws {
        try standInCodesign(kind: "maintainer")
        let signed = try signApp(as: "Developer ID Application: Bruno Cassina (22R95V8NA5)")
        XCTAssertEqual(signed.status, 0, signed.output)
        XCTAssertEqual(signed.signings.count, 1, signed.signings.joined(separator: "\n"))
        XCTAssertTrue(signed.signings[0].contains("-r=designated => \(try releaseRequirement()) --sign"), signed.signings[0])
        XCTAssertTrue(signed.signings[0].contains("--timestamp"), "notarization needs it")
        XCTAssertTrue(signed.signings[0].contains("--options runtime"))
    }

    /// `make signing-cert` then `make bundle SIGNING=thockbox` on a Mac that
    /// isn't the maintainer's stopped at "doesn't meet
    /// packaging/designated_requirement.txt": that requirement names the
    /// maintainer's certificates. A self-signed certificate of the
    /// builder's own now gets a requirement that accepts it as well, so its
    /// builds keep their Accessibility grant from one to the next.
    func testABuildersOwnCertificateGetsARequirementThatAcceptsIt() throws {
        try standInCodesign(kind: "own")
        let signed = try signApp(as: "E05926BB694A3409BA17634AABAEFF2B366020EA")
        XCTAssertEqual(signed.status, 0, signed.output)
        XCTAssertTrue(signed.output.contains("signed with your own certificate"), signed.output)

        let leaf = try sh("printf 'a certificate' | shasum -a 1 | cut -d' ' -f1").output.trimmingCharacters(in: .whitespacesAndNewlines)
        let own = "(\(try releaseRequirement())) or (identifier \"io.github.bruno-alumn.thockbox\" and certificate leaf = H\"\(leaf)\")"
        XCTAssertEqual(signed.signings.count, 2, signed.signings.joined(separator: "\n"))
        XCTAssertTrue(try XCTUnwrap(signed.signings.last).contains("-r=designated => \(own) --sign"), signed.signings.joined(separator: "\n"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.appendingPathComponent("tmp").path), [])
    }

    /// That's for self-signed certificates only. A Developer ID build that
    /// doesn't meet the requirement in packaging/ is still an error, however
    /// the identity is given: nothing a release is signed with gets a
    /// requirement made to fit it.
    func testADeveloperIDBuildStillHasToMeetTheRequirementInPackaging() throws {
        // By name, whatever the certificate behind it.
        try standInCodesign(kind: "own")
        var signed = try signApp(as: "Developer ID Application: Someone Else (OTHERTEAM1)")
        XCTAssertEqual(signed.status, 1, signed.output)
        XCTAssertTrue(signed.output.contains("doesn't meet packaging/designated_requirement.txt"), signed.output)
        XCTAssertEqual(signed.signings.count, 1, "not signed again with another requirement")

        // By its hash, which doesn't say what it is: Apple issued it.
        try FileManager.default.removeItem(at: bin.appendingPathComponent("codesign.log"))
        try standInCodesign(kind: "apple")
        signed = try signApp(as: "0123456789ABCDEF0123456789ABCDEF01234567")
        XCTAssertEqual(signed.status, 1, signed.output)
        XCTAssertTrue(signed.output.contains("doesn't meet packaging/designated_requirement.txt"), signed.output)
        XCTAssertEqual(signed.signings.count, 1, "not signed again with another requirement")
    }

    // MARK: - check_archs.sh

    /// One download has to open on Apple Silicon and on Intel. Built for
    /// one of them only, it is refused on the other kind of Mac, and the
    /// Mac that built it shows nothing wrong.
    func testABuildForOneProcessorIsNotTakenForBoth() throws {
        try Self.standIn("lipo", "echo 'x86_64 arm64'", root: work)
        var checked = try sh("\"$SCRIPTS/check_archs.sh\" app arm64 x86_64")
        XCTAssertEqual(checked.status, 0, checked.output)
        XCTAssertTrue(checked.output.contains("built for x86_64 arm64"), checked.output)

        try Self.standIn("lipo", "echo arm64", root: work)
        checked = try sh("\"$SCRIPTS/check_archs.sh\" app arm64 x86_64")
        XCTAssertEqual(checked.status, 1, checked.output)
        XCTAssertTrue(checked.output.contains("app is built for arm64, not for arm64 x86_64"), checked.output)

        // The other way round too: a build for one that an earlier build
        // for both was left in place of.
        try Self.standIn("lipo", "echo 'x86_64 arm64'", root: work)
        checked = try sh("\"$SCRIPTS/check_archs.sh\" app arm64")
        XCTAssertEqual(checked.status, 1, checked.output)

        try Self.standIn("lipo", "exit 1", root: work)
        checked = try sh("\"$SCRIPTS/check_archs.sh\" app arm64 x86_64")
        XCTAssertEqual(checked.status, 1, checked.output)
        XCTAssertTrue(checked.output.contains("isn't a program lipo can read"), checked.output)
    }

    /// `make bundle` checks what it built, and a release is built for both
    /// whatever ARCHS says.
    func testAReleaseIsBuiltForBothProcessors() throws {
        let makefile = try read(Self.repository.appendingPathComponent("Makefile"))
        XCTAssertTrue(makefile.contains("\nUNIVERSAL := arm64 x86_64\n"))
        XCTAssertTrue(makefile.contains("\n\tscripts/check_archs.sh $(BUNDLE)/Contents/MacOS/$(APP) $(ARCHS)\n"))
        XCTAssertTrue(makefile.contains("$(MAKE) cask ARCHS=\"$(UNIVERSAL)\"\n"))
    }

    // MARK: - The workflow

    /// A hung test held a runner for GitHub's six hours unless someone
    /// cancelled it, and the token every job gets could write to the
    /// repository though no job needs to.
    func testEveryJobHasATimeLimitAndTheTokenCanOnlyRead() throws {
        let workflow = try read(Self.repository.appendingPathComponent(".github/workflows/test.yml"))
        XCTAssertTrue(workflow.contains("\npermissions:\n  contents: read\n"), "no write access for any job")
        let jobs = try XCTUnwrap(workflow.components(separatedBy: "\njobs:\n").last)
        // A job starts at a name indented by two spaces.
        var blocks: [(name: String, body: String)] = []
        for line in jobs.components(separatedBy: "\n") {
            if line.hasPrefix("  "), !line.hasPrefix("   "), !line.hasPrefix("  #"), line.hasSuffix(":") {
                blocks.append((line.trimmingCharacters(in: .whitespaces), ""))
            } else if !blocks.isEmpty {
                blocks[blocks.count - 1].body += line + "\n"
            }
        }
        XCTAssertEqual(blocks.map(\.name), ["changes:", "unit:", "unit-intel:", "app:", "credits:", "test:"])
        for job in blocks {
            XCTAssertTrue(("\n" + job.body).contains("\n    timeout-minutes: "), "\(job.name) has no time limit")
        }
    }

    // MARK: - ci_changes.sh

    /// A repository with a cask on main, and what `ci_changes.sh` says of
    /// the commits `change` adds on a branch.
    private func macJobs(after change: String, base: String = "main") throws -> String {
        let made = try sh("""
            rm -rf changes
            git init -q -b main changes && cd changes
            mkdir packaging Sources
            printf 'cask "thockbox" do\\n  version "1.0.0"\\n  sha256 "%064d"\\n  app "ThockBox.app"\\nend\\n' 0 > packaging/thockbox.rb
            echo code > Sources/main.swift
            git add -A && git commit -q -m first
            git checkout -q -b topic
            \(change)
            git add -A && git commit -q -m change
            """)
        XCTAssertEqual(made.status, 0, made.output)
        let said = try sh("\"$SCRIPTS/ci_changes.sh\" \(base) topic", in: work.appendingPathComponent("changes"))
        XCTAssertEqual(said.status, 0, said.output)
        return said.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let newCask = #"sed -i '' -e 's/version "1.0.0"/version "1.1.0"/' -e 's/sha256 "0*"/sha256 "\#(String(repeating: "a", count: 64))"/' packaging/thockbox.rb"#

    /// The pull request after each release changes the cask's version and
    /// checksum and nothing else. The build, the tests and the launch
    /// checks ran for it all the same, and waited most of an hour for
    /// runners to say nothing about two lines no test reads.
    func testACaskThatOnlyGetsItsNewVersionSkipsTheMacJobs() throws {
        XCTAssertEqual(try macJobs(after: newCask), "code=false")
    }

    func testAnythingElseRunsEverything() throws {
        XCTAssertEqual(try macJobs(after: "echo more >> Sources/main.swift"), "code=true")
    }

    func testTheCaskWithAnotherFileRunsEverything() throws {
        XCTAssertEqual(try macJobs(after: newCask + " && echo more >> Sources/main.swift"), "code=true")
    }

    /// Where the download is and what installing does are the cask's other
    /// lines, and a change to those isn't the release's two.
    func testAnotherLineOfTheCaskRunsEverything() throws {
        XCTAssertEqual(try macJobs(after: newCask + #" && sed -i '' -e 's/ThockBox.app/Other.app/' packaging/thockbox.rb"#),
                       "code=true")
        XCTAssertEqual(try macJobs(after: #"sed -i '' -e 's/version "1.0.0"/version "1.1.0"; system "true"/' packaging/thockbox.rb"#),
                       "code=true", "more on the version's line")
    }

    /// A new branch has no commit before it, and GitHub says so with zeros.
    func testWithNothingToCompareWithEverythingRuns() throws {
        XCTAssertEqual(try macJobs(after: newCask, base: String(repeating: "0", count: 40)), "code=true")
    }

    /// What main gained since the branch was made isn't the branch's change.
    func testWhatMainGainedMeanwhileDoesNotCount() throws {
        let change = """
            git checkout -q main && echo more >> Sources/main.swift && git commit -q -a -m meanwhile
            git checkout -q topic
            \(newCask)
            """
        XCTAssertEqual(try macJobs(after: change), "code=false")
    }

    // MARK: - make_dmg.sh

    /// A minimal ThockBox.app, ad-hoc signed, that the updater would take
    /// as version 1.2.0 of the app running these tests.
    private static func makeApp(in root: URL) throws -> URL {
        let app = root.appendingPathComponent("built/ThockBox.app")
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

    /// One run of make_dmg.sh, in a folder of its own.
    private struct DiskImage {
        let root: URL
        let file: URL
        let status: Int32
        let output: String
    }

    private static var diskImages: [String: DiskImage]?

    /// The disk image as make_dmg.sh makes it with hdiutil, and as it makes
    /// it with diskutil where hdiutil fails (and this macOS has `diskutil
    /// image`). Both are made at the same time, when a test first asks:
    /// making one takes seconds, nearly all of them spent waiting for macOS
    /// to mount and unmount a scratch image, and that was most of the time
    /// these tests took.
    private static func makeDiskImages() throws -> [String: DiskImage] {
        if let diskImages { return diskImages }
        var tools = ["hdiutil"]
        // By what its help offers, not by the help being there: macOS 15
        // has `diskutil image create from`, but without what make_dmg.sh
        // asks of it (a folder as the source, a volume name, UDZO), and
        // refuses those as a wrong way to call it.
        if let help = try? Updater.output("/usr/sbin/diskutil", ["image", "create", "from", "--help"]),
           ["--volumeName", "UDZO", "folder"].allSatisfy(String(decoding: help, as: UTF8.self).contains) {
            tools.append("diskutil")
        }
        var running: [(tool: String, root: URL, file: URL, making: String, process: Process)] = []
        for tool in tools {
            let root = try sharedFolder().appendingPathComponent("image-\(tool)")
            try makeRoot(root)
            // macOS 27 marks `hdiutil create` deprecated; this is the day
            // it stops making images.
            if tool == "diskutil" { try standIn("hdiutil", "exit 1", root: root) }
            let app = try makeApp(in: root)
            let file = root.appendingPathComponent("ThockBox-1.2.0.dmg")
            let making = "\"$SCRIPTS/make_dmg.sh\" '\(app.path)' '\(file.path)'"
            let process = shell(making, in: root, root: root)
            try process.run()
            running.append((tool, root, file, making, process))
        }
        var made: [String: DiskImage] = [:]
        for run in running {
            let (status, output) = finish(run.process)
            // Worth a line where the tests are read: it's rare, and says
            // the Mac was busy, not that anything here is wrong.
            if output.contains(madeAgain) {
                FileHandle.standardError.write(Data("\(run.tool): \(madeAgain)\n".utf8))
            }
            made[run.tool] = DiskImage(root: run.root, file: run.file, status: status, output: output)
        }
        diskImages = made
        return made
    }

    /// What make_dmg.sh says when it makes the image again.
    private static let madeAgain = "note: macOS wouldn't eject the scratch disk image; making the image again"

    /// Checks the disk image is one a person can install from (the app
    /// beside a link to Applications) and one the updater in an installed
    /// copy takes the app out of.
    private func assertIsInstallable(_ image: DiskImage, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(image.status, 0, image.output, file: file, line: line)

        let mount = try Updater.attach(image.file)
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: mount.appendingPathComponent("Applications").path)
        Updater.detach(mount)
        XCTAssertEqual(link, "/Applications", file: file, line: line)

        let into = work.appendingPathComponent("into")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        XCTAssertEqual(try Updater.unpack(image.file, in: into, expecting: "1.2.0").lastPathComponent, "ThockBox.app",
                       file: file, line: line)
        // The staging folder is gone whichever tool made the image.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: image.root.appendingPathComponent("tmp").path), [],
                       file: file, line: line)
    }

    func testTheDiskImageHoldsTheAppBesideALinkToApplications() throws {
        try assertIsInstallable(try XCTUnwrap(Self.makeDiskImages()["hdiutil"]))
    }

    /// macOS 27 marks `hdiutil create` deprecated. Once it stops making
    /// images, `diskutil image create` makes this one, and it installs and
    /// updates the same (its volume is APFS, not HFS+).
    func testTheDiskImageIsMadeWithDiskutilWhenHdiutilFails() throws {
        let image = try Self.makeDiskImages()["diskutil"]
        try XCTSkipUnless(image != nil, "diskutil image needs a newer macOS")
        try assertIsInstallable(try XCTUnwrap(image))
        XCTAssertTrue(try XCTUnwrap(image).output.contains("making it with diskutil"), "hdiutil made it after all")
    }

    /// make_dmg.sh with a diskutil that fails as `failing` says, as many
    /// times as `times`, and then makes the image. Failing, it leaves what
    /// it had made of the image behind; `sleep` only notes how long.
    private func makingAnImage(failing: String, times: Int, exit: Int = 1)
        throws -> (status: Int32, output: String, runs: Int, waits: [String], image: String?) {
        let runs = work.appendingPathComponent("runs"), waits = work.appendingPathComponent("waits")
        let image = work.appendingPathComponent("ThockBox.dmg")
        for file in [runs, waits, image] { try? FileManager.default.removeItem(at: file) }
        try standIn("hdiutil", "exit 1")
        try standIn("sleep", "echo \"$1\" >> '\(waits.path)'")
        try standIn("diskutil", """
            echo run >> '\(runs.path)'
            for last; do :; done
            if [ "$(wc -l < '\(runs.path)')" -le \(times) ]; then
                echo part > "$last"
                echo "[100% completed] Error: Failed to create disk image: \(failing)" >&2
                exit \(exit)
            fi
            echo image > "$last"
            """)
        let app = work.appendingPathComponent("built/ThockBox.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let (status, output) = try sh("\"$SCRIPTS/make_dmg.sh\" '\(app.path)' '\(image.path)'")
        return (status, output, try read(runs).split(separator: "\n").count,
                ((try? read(waits)) ?? "").split(separator: "\n").map(String.init), try? read(image))
    }

    /// Under heavy load macOS once refused to eject the scratch image
    /// diskutil had filled ("Dissented with status 0xC010" in the system
    /// log: busy), and diskutil gave up the image it had all but made.
    /// That says nothing about the app or the script, so the script makes
    /// the image again a little later, twice at most; an eject still
    /// refused then, and any other failure, fail as before, with nothing
    /// left where the image was to be.
    func testABusyEjectIsTriedAgainTwiceAtMost() throws {
        let busy = "Disk image operation failed with error code 156"

        let once = try makingAnImage(failing: busy, times: 1)
        XCTAssertEqual(once.status, 0, once.output)
        XCTAssertEqual(once.runs, 2)
        XCTAssertEqual(once.waits, ["5"])
        XCTAssertTrue(once.output.contains(busy), "what went wrong the first time is still told")
        XCTAssertTrue(once.output.contains(Self.madeAgain), once.output)
        XCTAssertEqual(once.image, "image\n")

        let twice = try makingAnImage(failing: busy, times: 2)
        XCTAssertEqual(twice.status, 0, twice.output)
        XCTAssertEqual(twice.runs, 3)
        XCTAssertEqual(twice.waits, ["5", "10"], "a longer wait the second time")
        XCTAssertEqual(twice.image, "image\n")

        let always = try makingAnImage(failing: busy, times: 9)
        XCTAssertEqual(always.status, 1, always.output)
        XCTAssertEqual(always.runs, 3, "tried again more than twice, or less")
        XCTAssertEqual(always.waits, ["5", "10"], "and no wait after the last")
        XCTAssertNil(always.image, "what diskutil left of the image is cleared away")
        XCTAssertEqual(always.output.components(separatedBy: busy).count - 1, 3, "each failure is told: \(always.output)")

        // Said, but the image was made all the same: nothing to make again.
        let made = try makingAnImage(failing: busy, times: 1, exit: 0)
        XCTAssertEqual(made.status, 0, made.output)
        XCTAssertEqual(made.runs, 1)
        XCTAssertFalse(made.output.contains(Self.madeAgain), made.output)
        XCTAssertTrue(made.output.contains(busy), "what diskutil said is still passed on")

        for other in ["Disk image operation failed with error code 155", "No space left on device",
                      "Disk image operation failed with error code 1560",
                      "Disk image operation failed with error code 156 (again)"] {
            let failed = try makingAnImage(failing: other, times: 1)
            XCTAssertEqual(failed.status, 1, failed.output)
            XCTAssertEqual(failed.runs, 1, "\(other) was tried again")
            XCTAssertEqual(failed.waits, [])
            XCTAssertFalse(failed.output.contains(Self.madeAgain), failed.output)
            XCTAssertTrue(failed.output.contains(other), "what went wrong is told: \(failed.output)")
            XCTAssertNil(failed.image, "what diskutil left of the image is cleared away")
        }
    }

    /// diskutil has said the same in other words, on a Mac as busy: 16 is
    /// EBUSY. It's tried again for that too, and not for its neighbors.
    func testABusyImageIsTriedAgainInDiskutilsOtherWords() throws {
        let busy = "The operation couldn’t be completed. (OSStatus error 16.)"
        let once = try makingAnImage(failing: busy, times: 1)
        XCTAssertEqual(once.status, 0, once.output)
        XCTAssertEqual(once.runs, 2)
        XCTAssertEqual(once.waits, ["5"])
        XCTAssertTrue(once.output.contains(busy), "what went wrong is still told")
        XCTAssertEqual(once.image, "image\n")

        let always = try makingAnImage(failing: busy, times: 9)
        XCTAssertEqual(always.status, 1, always.output)
        XCTAssertEqual(always.runs, 3)
        XCTAssertNil(always.image)

        for other in ["(OSStatus error 160.)", "(OSStatus error 1.)", "(OSStatus error -16.)", "(OSStatus error 16.) then more"] {
            let failed = try makingAnImage(failing: "The operation couldn’t be completed. " + other, times: 1)
            XCTAssertEqual(failed.status, 1, failed.output)
            XCTAssertEqual(failed.runs, 1, "\(other) was tried again")
        }
    }

    /// The script fails with diskutil's own exit status, which is what
    /// tells one failure from another to whatever ran it, and not always
    /// with 1.
    func testAFailedImageFailsWithDiskutilsOwnStatus() throws {
        let other = try makingAnImage(failing: "No space left on device", times: 1, exit: 7)
        XCTAssertEqual(other.status, 7, other.output)
        XCTAssertEqual(other.runs, 1)

        let busy = try makingAnImage(failing: "Disk image operation failed with error code 156", times: 9, exit: 3)
        XCTAssertEqual(busy.status, 3, busy.output)
        XCTAssertEqual(busy.runs, 3)
        XCTAssertNil(busy.image)
    }

    /// With hdiutil making the image, diskutil isn't asked at all.
    func testDiskutilIsLeftAloneWhereHdiutilMakesTheImage() throws {
        let runs = work.appendingPathComponent("runs")
        try standIn("hdiutil", "for last; do :; done; echo image > \"$last\"")
        try standIn("diskutil", "echo run >> '\(runs.path)'; exit 1")
        let app = work.appendingPathComponent("built/ThockBox.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let made = try sh("\"$SCRIPTS/make_dmg.sh\" '\(app.path)' '\(work.path)/ThockBox.dmg'")
        XCTAssertEqual(made.status, 0, made.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runs.path))
        XCTAssertEqual(try read(work.appendingPathComponent("ThockBox.dmg")), "image\n")
    }
}
