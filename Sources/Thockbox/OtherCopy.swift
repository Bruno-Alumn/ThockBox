import AppKit

/// One copy of ThockBox at a time. A second one (the copy inside a newly
/// downloaded disk image, or one in a build folder, opened while the one in
/// Applications runs) used to start beside the first: two menu bar icons,
/// every key sounding twice, and both writing the same settings and counts.
enum OtherCopy {
    /// A running app with ThockBox's bundle ID, as far as giving way goes.
    struct Running: Equatable {
        var bundle: URL?
        var finishedLaunching: Bool
    }

    /// Whether this copy gives way to `other`.
    ///
    /// Not to one at this copy's own place: Launch Services never starts
    /// the app at one place twice by itself, so that is ThockBox restarting.
    /// Relaunch opens the new copy before the old one quits, and so did the
    /// versions before this check, which pass no argument to tell by; a new
    /// copy that quit here would leave nothing running after an update.
    /// Not to one still launching either: two copies opened in the same
    /// moment would each give way to the other. And not to one whose place
    /// is unknown: two copies are better than none.
    static func givesWay(to other: Running, own: URL, arguments: [String]) -> Bool {
        // The health-check copy has a bundle ID of its own, but must never
        // quit by itself: the check would report that it failed to launch.
        guard !arguments.contains("--health-check"), !arguments.contains(Relaunch.argument) else { return false }
        guard other.finishedLaunching, let place = other.bundle else { return false }
        return !isSamePlace(place, own)
    }

    /// Whether two paths are the same app on disk, however each is spelled.
    static func isSamePlace(_ a: URL, _ b: URL) -> Bool {
        func canonical(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
        if canonical(a) == canonical(b) { return true }
        // One reached through another spelling of its path (capitals on a
        // volume that ignores them) is still the same folder.
        guard let first = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let second = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return first.isEqual(second)
    }

    /// If another copy is running, brings its Settings forward and quits
    /// this one. Called before anything reads or writes the settings the
    /// two would share.
    static func giveWayIfRunning() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            $0.processIdentifier != me && !$0.isTerminated
                && givesWay(to: Running(bundle: $0.bundleURL, finishedLaunching: $0.isFinishedLaunching),
                            own: Bundle.main.bundleURL, arguments: CommandLine.arguments)
        }
        guard let running, let place = running.bundleURL else { return }
        klog.notice("already running from \(place.path, privacy: .public): showing its Settings and quitting this copy")
        // Opening the running copy again is what shows its Settings, in
        // every version (applicationShouldHandleReopen). Launch Services
        // hands the open to the copy running from that place.
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: place, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            // Its app is gone from disk: bring it forward as it is.
            if error != nil { running.activate() }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        exit(0)
    }
}
