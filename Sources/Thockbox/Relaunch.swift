import AppKit

/// Starts a fresh copy of ThockBox, then quits this one.
///
/// The new copy is opened through Launch Services before this one quits.
/// A helper process left to reopen the app after it exits doesn't work:
/// launchd ends everything an app started when the app quits, so the helper
/// dies with it and ThockBox stays closed.
enum Relaunch {
    /// On the new copy's command line: it was started by the copy before
    /// it, not by someone opening ThockBox (see Launch).
    static let argument = "--relaunch"
    /// And Settings was open in that copy.
    static let settingsOpenArgument = "--settings-open"
    /// And it is a new version that installed itself with nobody there
    /// (see Updater.installIfQuiet), so it shows no window of its own.
    static let unattendedUpdateArgument = "--updated-unattended"
    /// The copy `make test` launches for its health check, which asks for
    /// nothing and takes no shortcut from the real app.
    static let healthCheckArgument = "--health-check"

    /// What the new copy is told about this restart. A health-check copy
    /// stays one: restarted without the mark, it would ask for
    /// Accessibility access and take the real app's shortcut.
    static func arguments(settingsOpen: Bool, afterUnattendedUpdate: Bool = false,
                          own: [String] = CommandLine.arguments) -> [String] {
        [argument]
            + (settingsOpen ? [settingsOpenArgument] : [])
            + (afterUnattendedUpdate ? [unattendedUpdateArgument] : [])
            + (own.contains(healthCheckArgument) ? [healthCheckArgument] : [])
    }

    /// How the new copy is opened; tests replace it.
    static var open: (URL, NSWorkspace.OpenConfiguration, @escaping (Error?) -> Void) -> Void = { app, config, done in
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, error in done(error) }
    }

    /// Ends this copy once the new one has launched; tests replace it.
    static var terminate: () -> Void = { terminateNow() }

    /// AppKit silently drops `NSApp.terminate(nil)` while a modal alert or
    /// file panel is open, leaving two copies of ThockBox running side by
    /// side. Abort any modal session and yield briefly back to the run loop
    /// so AppKit can unwind it, with a bounded fallback if it won't close.
    ///
    /// What it asks of AppKit are parameters, so tests can answer.
    static func terminateNow(remainingAttempts: Int = 20, retryDelay: TimeInterval = 0.05,
                             isModal: @escaping () -> Bool = { NSApp?.modalWindow != nil },
                             abortModal: @escaping () -> Void = { NSApp?.abortModal() },
                             quit: @escaping () -> Void = { NSApp?.terminate(nil) },
                             quitHard: @escaping () -> Void = {
                                 AppState.shared.flushStats()
                                 Updater.clearAway()
                                 exit(0)
                             }) {
        guard isModal() else { return quit() }
        guard remainingAttempts > 0 else { return quitHard() }
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) {
            terminateNow(remainingAttempts: remainingAttempts - 1, retryDelay: retryDelay, isModal: isModal,
                         abortModal: abortModal, quit: quit, quitHard: quitHard)
        }
        abortModal()
    }

    /// A new copy is on its way. A second click on a button that restarts
    /// ThockBox opened another, and both stayed.
    private static var isUnderway = false

    /// Internal for tests that exercise the success path without terminating.
    static func resetForTesting() {
        isUnderway = false
    }

    static func now(_ app: URL = Bundle.main.bundleURL, afterUnattendedUpdate: Bool = false,
                    failed: @escaping (Error) -> Void = { _ in }) {
        guard !isUnderway else { return }
        isUnderway = true
        // Save the counts first, so the new copy starts from them.
        AppState.shared.flushStats()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        // Every restart starts on the main thread: a timer, a button.
        config.arguments = arguments(settingsOpen: MainActor.assumeIsolated { MainWindow.shared.isOpen },
                                     afterUnattendedUpdate: afterUnattendedUpdate)
        open(app, config) { error in
            DispatchQueue.main.async {
                if let error {
                    isUnderway = false
                    klog.error("relaunch failed: \(error, privacy: .public)")
                    failed(error)
                } else {
                    terminate()
                }
            }
        }
    }
}
