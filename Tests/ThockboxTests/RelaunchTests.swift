import XCTest
@testable import Thockbox

final class RelaunchTests: XCTestCase {
    /// A restart is opened through Launch Services like any other launch.
    /// The new copy can only know it wasn't someone opening ThockBox, and
    /// whether Settings was up, from what the old copy puts on its command
    /// line.
    func testTellsTheNewCopyItIsARestart() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, own: []), ["--relaunch"])
        XCTAssertEqual(Relaunch.arguments(settingsOpen: true, own: []), ["--relaunch", "--settings-open"])
    }

    /// A version that installed itself says so, so the new copy opens no
    /// What's New window on a Mac nobody is sitting at.
    func testTellsTheNewCopyItInstalledItself() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, afterUnattendedUpdate: true, own: []),
                       ["--relaunch", "--updated-unattended"])
        XCTAssertEqual(Launch.kind(arguments: ["ThockBox", "--relaunch", "--updated-unattended"], opensApp: true,
                                   launchType: nil, opensAtLogin: false, sinceLogin: nil),
                       .relaunch(settingsWereOpen: false))
    }

    /// The copy `make test` launches for its health check stays one when it
    /// restarts itself. Without the mark the new copy would ask for
    /// Accessibility access and take the real app's shortcut.
    func testAHealthCheckCopyStaysOneAcrossARestart() {
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, own: ["ThockBox", "--health-check"]),
                       ["--relaunch", "--health-check"])
        XCTAssertEqual(Relaunch.arguments(settingsOpen: false, afterUnattendedUpdate: true,
                                          own: ["ThockBox", "--health-check"]),
                       ["--relaunch", "--updated-unattended", "--health-check"])
    }

    /// A second click on Reopen while the new copy is on its way opens no
    /// other one. If it couldn't be opened, that's said and the next click
    /// tries again.
    @MainActor
    func testASecondRestartWaitsForTheFirst() {
        SharedAppState.isolate()
        let real = Relaunch.open
        defer { Relaunch.open = real }
        var answers: [(Error?) -> Void] = []
        Relaunch.open = { _, _, done in answers.append(done) }
        var failures = 0
        let app = URL(fileURLWithPath: "/nowhere/ThockBox.app")
        // Only ever answered with a failure: the other quits what runs this.
        for _ in 0..<2 {
            let before = failures
            Relaunch.now(app) { _ in failures += 1 }
            Relaunch.now(app) { _ in failures += 1 }
            XCTAssertEqual(answers.count, before + 1)
            answers.last?(CocoaError(.fileNoSuchFile))
            let done = expectation(description: "main queue")
            DispatchQueue.main.async { done.fulfill() }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(failures, before + 1)
        }
    }

    /// Once the replacement copy launches, this copy terminates and stays
    /// marked underway so no second replacement can be spawned during teardown.
    @MainActor
    func testSuccessfulRelaunchTerminatesAndBlocksDuplicates() {
        SharedAppState.isolate()
        let realOpen = Relaunch.open
        let realTerminate = Relaunch.terminate
        defer {
            Relaunch.open = realOpen
            Relaunch.terminate = realTerminate
            Relaunch.resetForTesting()
        }
        var opens = 0, terminates = 0
        Relaunch.open = { _, _, done in opens += 1; done(nil) }
        Relaunch.terminate = { terminates += 1 }
        let app = URL(fileURLWithPath: "/nowhere/ThockBox.app")
        Relaunch.now(app)
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(terminates, 1)

        // A second call during teardown does not spawn a duplicate copy.
        Relaunch.now(app)
        XCTAssertEqual(opens, 1)
    }

    /// An open alert or file panel is closed first: macOS ignores quitting
    /// while one is up. One that won't close doesn't keep two copies running.
    func testAnOpenAlertIsClosedBeforeQuitting() {
        /// How often the alert was closed, and how ThockBox then quit, with
        /// an alert that takes `needed` closings.
        func quitting(_ needed: Int) -> (closed: Int, how: String?) {
            var closed = 0, how: String?
            let done = expectation(description: "quit")
            Relaunch.terminateNow(remainingAttempts: 3, retryDelay: 0.001, isModal: { closed < needed },
                                  abortModal: { closed += 1 },
                                  quit: { how = "quit"; done.fulfill() },
                                  quitHard: { how = "hard"; done.fulfill() })
            wait(for: [done], timeout: 10)
            return (closed, how)
        }
        XCTAssertTrue(quitting(0) == (0, "quit"), "nothing open")
        XCTAssertTrue(quitting(2) == (2, "quit"), "an alert over a file panel")
        XCTAssertTrue(quitting(.max) == (3, "hard"), "one that stays")
    }
}
