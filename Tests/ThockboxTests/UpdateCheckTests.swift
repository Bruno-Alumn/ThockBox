import XCTest
@testable import Thockbox

/// Answers every request with a canned GitHub reply.
private final class StubGitHub: URLProtocol {
    static var reply: Result<(status: Int, body: String), URLError> = .success((404, ""))
    static var lastRequest: URLRequest?
    static var requests = 0

    /// A reply is kept back from `hold()` to `letGo()`, so that what a test
    /// does during a check is done during one. Left to themselves the
    /// replies come at once, and on a busy Mac a check had been and gone
    /// before the test next looked.
    private static let gate = NSCondition()
    private static var isHeld = false

    static func hold() {
        gate.lock()
        isHeld = true
        gate.unlock()
    }

    static func letGo() {
        gate.lock()
        isHeld = false
        gate.broadcast()
        gate.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lastRequest = request
        Self.requests += 1
        // Not for ever: a test that forgot to let go fails, and the rest run.
        Self.gate.lock()
        let patience = Date() + 60
        while Self.isHeld, Self.gate.wait(until: patience) {}
        Self.gate.unlock()
        switch Self.reply {
        case .success(let reply):
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

@MainActor
final class UpdateCheckTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        StubGitHub.letGo()
        defaults.removePersistentDomain(forName: suite)
    }

    /// Starts a check and comes back with it under way, where it stays
    /// until `StubGitHub.letGo()`. The wait is by the clock: a count of
    /// turns given up ran out on a busy Mac.
    private func checkUnderWay(_ updater: Updater, asked: Bool = false) async -> Task<Void, Never> {
        StubGitHub.hold()
        let check = Task { await updater.check(userInitiated: asked) }
        await wait { updater.status == .checking }
        XCTAssertEqual(updater.status, .checking)
        return check
    }

    private func wait(until done: () -> Bool) async {
        let patience = Date() + 30
        while !done(), Date() < patience { await Task.yield() }
    }

    private func updater(version: String = "1.0.0") -> Updater {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubGitHub.self]
        return Updater(defaults: defaults, session: URLSession(configuration: config), currentVersion: version)
    }

    private func release(_ tag: String) -> String {
        """
        {"tag_name": "\(tag)", "html_url": "https://github.com/Bruno-Alumn/ThockBox/releases/tag/\(tag)",
         "body": "", "assets": [{"name": "ThockBox-1.1.0.zip", "browser_download_url": "https://example.com/a.zip"}]}
        """
    }

    /// Check Now tells VoiceOver how the check came out: the line that
    /// says so is beside the button, not on it.
    func testACheckAskedForSaysHowItCameOut() async {
        var said: [String] = []
        let updater = updater()
        StubGitHub.reply = .success((200, release("v1.0.0")))
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        XCTAssertEqual(said, ["You're up to date."])
        StubGitHub.reply = .failure(URLError(.notConnectedToInternet))
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        XCTAssertEqual(said.last, "Your Mac isn't connected to the internet.")
        StubGitHub.reply = .success((200, release("v1.1.0")))
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        XCTAssertEqual(said.last, "Version 1.1.0 is available.")
        XCTAssertEqual(said.count, 3, "one line for each check")
    }

    /// Check Now pressed while ThockBox is making a check of its own
    /// starts no second one. It said "Checking…" and nothing after: now it
    /// waits for the one under way and says how that came out.
    func testACheckAskedForDuringAnotherSaysHowThatOneCameOut() async {
        var said: [String] = []
        let updater = updater()
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let sent = StubGitHub.requests
        let own = await checkUnderWay(updater)
        // Nothing waits between the two lines: the press is in before the
        // reply let go can be heard.
        StubGitHub.letGo()
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        await own.value
        XCTAssertEqual(StubGitHub.requests, sent + 1, "the press came during the check, and started no other")
        XCTAssertEqual(said, ["Version 1.1.0 is available."])
    }

    /// One of ThockBox's own checks that fails says nothing. Once Check Now
    /// has been pressed it's a check that was asked for, and says why.
    func testACheckAskedForDuringOneThatFailsSaysWhy() async {
        var said: [String] = []
        let updater = updater()
        StubGitHub.reply = .failure(URLError(.notConnectedToInternet))
        let sent = StubGitHub.requests
        let own = await checkUnderWay(updater)
        // Nothing waits between the two lines: the press is in before the
        // reply let go can be heard.
        StubGitHub.letGo()
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        await own.value
        XCTAssertEqual(StubGitHub.requests, sent + 1, "the press came during the check, and started no other")
        XCTAssertEqual(said, ["Your Mac isn't connected to the internet."])
        XCTAssertEqual(updater.status, .failed("Your Mac isn't connected to the internet."))
        // And the next of its own is quiet again.
        StubGitHub.reply = .failure(URLError(.timedOut))
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.status, .failed("Your Mac isn't connected to the internet."), "left as it was")
    }

    /// An install can start while a check is under way: the quiet moment
    /// a found update was waiting for comes during one of ThockBox's own
    /// checks. The check then wrote how it came out over the install
    /// ("Version 1.1.0 is available", and its Install button, while that
    /// version was being downloaded), and a click there started a second
    /// install beside the first.
    func testACheckLeavesAnInstallThatStartedDuringItAlone() async {
        let replies: [Result<(status: Int, body: String), URLError>] = [
            .success((200, release("v1.1.0"))), .success((200, release("v1.0.0"))), .success((404, "")),
            .failure(URLError(.notConnectedToInternet)), .success((500, "")),
        ]
        for (index, reply) in replies.enumerated() {
            for asked in [false, true] {
                defaults.removeObject(forKey: "lastUpdateCheck")
                let updater = updater()
                StubGitHub.reply = reply
                let check = await checkUnderWay(updater, asked: asked)
                updater.downloadBegan()
                StubGitHub.letGo()
                await check.value
                XCTAssertEqual(updater.status, .downloading, "reply \(index), asked for: \(asked)")
                XCTAssertNil(defaults.object(forKey: "lastUpdateCheck"), "nothing came of it: it isn't the day's check")
                // And nothing else is started beside it.
                let requests = StubGitHub.requests
                await updater.check(userInitiated: true)
                XCTAssertEqual(StubGitHub.requests, requests)
                XCTAssertEqual(updater.status, .downloading)
            }
        }
    }

    /// An update already found stays found. Asked for, a check under way
    /// that failed would have put its failure where the update was: no
    /// Install button, and nothing installed by itself, until a later
    /// check got through.
    func testACheckAskedForDuringOneThatFailsKeepsTheUpdateFound() async {
        var said: [String] = []
        let updater = updater()
        StubGitHub.reply = .success((200, release("v1.1.0")))
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")
        StubGitHub.reply = .failure(URLError(.timedOut))
        let sent = StubGitHub.requests
        let own = await checkUnderWay(updater)
        // Nothing waits between the two lines: the press is in before the
        // reply let go can be heard.
        StubGitHub.letGo()
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        await own.value
        XCTAssertEqual(StubGitHub.requests, sent + 1, "the press came during the check, and started no other")
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")
        XCTAssertEqual(said, ["Version 1.1.0 is available."])
    }

    /// Nor does a check of one's own. Check Now isn't shown while an
    /// update waits, but a press of it can land a moment after a check
    /// that found one has ended: that check failing took the update away,
    /// and Install with it, until a later one found it again.
    func testACheckAskedForThatFailsKeepsTheUpdateFound() async {
        var said: [String] = []
        let updater = updater()
        StubGitHub.reply = .success((200, release("v1.1.0")))
        await updater.check(userInitiated: false)
        StubGitHub.reply = .failure(URLError(.timedOut))
        await UpdateStatusView.checkNow(updater) { said.append($0) }
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")
        XCTAssertEqual(said, ["Version 1.1.0 is available."])
        // With none found, it says what went wrong, as before.
        let other = self.updater()
        await UpdateStatusView.checkNow(other) { said.append($0) }
        XCTAssertEqual(said.last, "GitHub took too long to answer. Try again later.")
    }

    /// Check Now pressed again and again while one check runs is one
    /// check, and one answer: each press used to say it over again. The
    /// next check after it is answered like any other, however the last
    /// one went.
    func testOneAnswerHoweverOftenCheckNowIsPressed() async {
        var said: [String] = []
        let updater = updater()
        func press(times: Int) async {
            await withTaskGroup(of: Void.self) { presses in
                for _ in 0..<times {
                    presses.addTask { @MainActor in await UpdateStatusView.checkNow(updater) { said.append($0) } }
                }
            }
        }
        StubGitHub.reply = .success((200, release("v1.0.0")))
        StubGitHub.requests = 0
        await press(times: 3)
        XCTAssertEqual(said, ["You're up to date."])
        XCTAssertEqual(StubGitHub.requests, 1, "and one request")

        // After a check that failed.
        StubGitHub.reply = .failure(URLError(.notConnectedToInternet))
        await press(times: 2)
        XCTAssertEqual(said, ["You're up to date.", "Your Mac isn't connected to the internet."])
        // After that, one that finds an update, pressed while ThockBox is
        // making a check of its own.
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let sent = StubGitHub.requests
        let own = await checkUnderWay(updater)
        let pressed = Task { await press(times: 3) }
        await wait { updater.answerIsAwaited }
        StubGitHub.letGo()
        await pressed.value
        await own.value
        XCTAssertEqual(StubGitHub.requests, sent + 1, "the presses came during the check, and started no other")
        XCTAssertEqual(said.count, 3)
        XCTAssertEqual(said.last, "Version 1.1.0 is available.")
        // And once more, with nothing under way.
        await press(times: 1)
        XCTAssertEqual(said.count, 4)
        XCTAssertFalse(updater.answerIsAwaited)
    }

    /// The line under the version, for everything a check can come to.
    func testWhatTheUpdateRowSays() throws {
        let found = try JSONDecoder().decode(Release.self, from: Data(release("v1.1.0").utf8))
        func text(_ status: Updater.Status, quiet: Bool = false) -> String {
            UpdateStatusView.text(for: status, waitingForQuiet: quiet)
        }
        XCTAssertEqual(text(.idle), "Checks GitHub for new releases.")
        XCTAssertEqual(text(.checking), "Checking…")
        XCTAssertEqual(text(.upToDate), "You're up to date.")
        XCTAssertEqual(text(.available(found)), "Version 1.1.0 is available.")
        XCTAssertEqual(text(.available(found), quiet: true),
                       "Version 1.1.0 installs itself once nobody is using the Mac.")
        XCTAssertEqual(text(.failed("No."), quiet: true), "No.")
        XCTAssertEqual(text(.installFailed(found, "It didn't fit.")), "It didn't fit.")
        // And the update there is to install, while there is one.
        XCTAssertEqual(Updater.Status.available(found).release, found)
        XCTAssertEqual(Updater.Status.installFailed(found, "It didn't fit.").release, found)
        for none in [Updater.Status.idle, .checking, .upToDate, .downloading, .installing, .failed("No.")] {
            XCTAssertNil(none.release)
        }
    }

    func testNewerReleaseIsOffered() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let updater = updater()
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")
        XCTAssertNotNil(defaults.object(forKey: "lastUpdateCheck"), "a successful check is remembered")
        XCTAssertEqual(StubGitHub.lastRequest?.url?.path, "/repos/Bruno-Alumn/ThockBox/releases/latest")
        XCTAssertEqual(StubGitHub.lastRequest?.value(forHTTPHeaderField: "User-Agent"), "ThockBox/1.0.0")
    }

    func testSameOrOlderReleaseIsUpToDate() async {
        StubGitHub.reply = .success((200, release("v1.0.0")))
        let updater = updater()
        await updater.check(userInitiated: true)
        XCTAssertEqual(updater.status, .upToDate)
    }

    func testNoReleasesYetIsUpToDate() async {
        StubGitHub.reply = .success((404, #"{"message": "Not Found"}"#))
        let updater = updater()
        await updater.check(userInitiated: true)
        XCTAssertEqual(updater.status, .upToDate)
    }

    func testNetworkErrorsShowOnlyForManualChecks() async {
        StubGitHub.reply = .failure(URLError(.notConnectedToInternet))
        let updater = updater()
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.status, .idle, "a background failure stays quiet")
        XCTAssertNil(defaults.object(forKey: "lastUpdateCheck"), "and is retried later")
        await updater.check(userInitiated: true)
        guard case .failed = updater.status else { return XCTFail("got \(updater.status)") }
    }

    /// A background check that can't reach GitHub (the Mac just woke, and
    /// isn't online yet) leaves an update found earlier on offer. It used to
    /// drop out of the menu and Settings until a later check got through.
    func testAFailedBackgroundCheckKeepsTheUpdateOnOffer() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let updater = updater()
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")

        StubGitHub.reply = .failure(URLError(.notConnectedToInternet))
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")

        // One that gets through and finds nothing newer still clears it.
        StubGitHub.reply = .success((200, release("v1.0.0")))
        await updater.check(userInitiated: false)
        XCTAssertEqual(updater.status, .upToDate)
    }

    /// The daily check is due a day after the last one. It's also due when
    /// the last one is dated in the future: the clock was ahead when it ran
    /// and has been set back, and nothing would be checked until that date.
    func testACheckIsDueADayAfterTheLastOrWhenTheClockWentBack() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertTrue(Updater.isCheckDue(last: nil, now: now), "never checked")
        XCTAssertFalse(Updater.isCheckDue(last: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(Updater.isCheckDue(last: now.addingTimeInterval(-86_399), now: now))
        XCTAssertTrue(Updater.isCheckDue(last: now.addingTimeInterval(-86_400), now: now))
        XCTAssertTrue(Updater.isCheckDue(last: now.addingTimeInterval(365 * 86_400), now: now), "a year ahead")
    }

    func testServerErrorIsAFailure() async {
        StubGitHub.reply = .success((500, ""))
        let updater = updater()
        await updater.check(userInitiated: true)
        guard case .failed = updater.status else { return XCTFail("got \(updater.status)") }
    }

    /// Who signed this copy is the answer its signature gives, and a test
    /// can still give its own. (That it's read when first asked for, not
    /// as the updater is made, isn't something a test here can see: the
    /// faults macOS logged for it at launch were counted instead.)
    func testWhoSignedThisCopyIsItsSignaturesAnswerUnlessGiven() {
        let updater = updater()
        XCTAssertEqual(updater.signedAdHoc, Updater.isAdHocSigned)
        updater.signedAdHoc.toggle()
        XCTAssertNotEqual(updater.signedAdHoc, Updater.isAdHocSigned, "a value given stays")
    }

    // MARK: - Installing without being asked

    /// An updater that installs updates itself, on a Mac nobody has touched
    /// for `idle` seconds, with what it installed.
    private func selfInstalling(idle: TimeInterval = 3600) -> (Updater, installed: () -> [String]) {
        var installed: [String] = []
        let updater = updater()
        updater.installsAutomatically = true
        updater.signedAdHoc = false
        updater.idleSeconds = { idle }
        updater.losesSomething = { false }
        updater.installUnattended = { installed.append($0.version) }
        return (updater, { installed })
    }

    /// Lets what the updater put on the main queue for later run.
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    /// Until someone turns it on, an update waits for a click, as it always
    /// has: nothing installs itself on a Mac whose owner never said so.
    func testNothingInstallsItselfUnlessAskedTo() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        XCTAssertFalse(self.updater().installsAutomatically, "off on a new install")
        let (updater, installed) = selfInstalling()
        updater.installsAutomatically = false
        await updater.check(userInitiated: false)
        await settle()
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0")
        XCTAssertFalse(updater.isWaitingForQuiet)
        updater.installIfQuiet()
        XCTAssertEqual(installed(), [])
        XCTAssertFalse(Updater(defaults: defaults).installsAutomatically, "and off is what's saved")
    }

    /// With it on, an update the check finds while nobody is at the Mac is
    /// installed there and then: the hourly check mostly runs unwatched.
    func testAnUpdateFoundOnAQuietMacInstallsItself() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let (updater, installed) = selfInstalling(idle: 3600)
        await updater.check(userInitiated: false)
        await settle()
        XCTAssertEqual(installed(), ["1.1.0"])
        XCTAssertTrue(Updater(defaults: defaults).installsAutomatically, "the switch is saved")
    }

    /// Found while someone is typing, it waits: restarting costs a moment
    /// without key sounds. It goes in once the Mac has been left alone for
    /// five minutes, and never while one of ThockBox's windows is open.
    func testAnUpdateWaitsUntilNobodyIsUsingTheMac() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let (updater, installed) = selfInstalling(idle: 2)
        await updater.check(userInitiated: false)
        await settle()
        XCTAssertEqual(installed(), [], "someone is typing")
        XCTAssertTrue(updater.isWaitingForQuiet)

        updater.idleSeconds = { Updater.quietSeconds - 1 }
        updater.installIfQuiet()
        XCTAssertEqual(installed(), [], "not for long enough")

        updater.idleSeconds = { Updater.quietSeconds }
        updater.losesSomething = { true }
        updater.installIfQuiet()
        XCTAssertEqual(installed(), [], "Settings is open")

        updater.losesSomething = { false }
        updater.installIfQuiet()
        XCTAssertEqual(installed(), ["1.1.0"])
    }

    func testAQuietMomentIsFiveIdleMinutesWithNothingToLose() {
        XCTAssertEqual(Updater.quietSeconds, 300)
        XCTAssertTrue(Updater.isQuiet(idle: 300, losesSomething: false))
        XCTAssertFalse(Updater.isQuiet(idle: 299, losesSomething: false))
        XCTAssertFalse(Updater.isQuiet(idle: 9_000, losesSomething: true))
        XCTAssertTrue(Updater.isQuiet(idle: 0, losesSomething: false, needed: 0), "a test's own wait")
    }

    /// Either switch off stops the wait, and so does an ad-hoc build,
    /// whose every update needs Accessibility access allowed again.
    func testNothingWaitsWithChecksOffOrAnAdHocBuild() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let (updater, installed) = selfInstalling(idle: 2)
        await updater.check(userInitiated: false)
        XCTAssertTrue(updater.isWaitingForQuiet)
        updater.idleSeconds = { 3600 }

        updater.installsAutomatically = false
        XCTAssertFalse(updater.isWaitingForQuiet)
        updater.installIfQuiet()
        updater.installsAutomatically = true
        XCTAssertTrue(updater.isWaitingForQuiet)

        updater.signedAdHoc = true
        updater.installIfQuiet()
        XCTAssertEqual(installed(), [])
    }

    /// An update that can't be installed where this copy is (run from a
    /// build folder, here) isn't tried again every minute, and nobody is
    /// sent to the release page by an install they didn't ask for.
    func testAnUpdateThatCannotInstallItselfStopsWaiting() async {
        StubGitHub.reply = .success((200, release("v1.1.0")))
        let (updater, installed) = selfInstalling(idle: 2)
        await updater.check(userInitiated: false)
        let release = try? XCTUnwrap(updater.availableRelease)
        XCTAssertNotEqual(Bundle.main.bundleURL.pathExtension, "app", "the test runner isn't an app")
        if let release { await updater.install(release, unattended: true) }
        XCTAssertEqual(updater.availableRelease?.version, "1.1.0", "still there to install by hand")
        XCTAssertFalse(updater.isWaitingForQuiet)
        updater.idleSeconds = { 3600 }
        updater.installIfQuiet()
        XCTAssertEqual(installed(), [])
    }
}
