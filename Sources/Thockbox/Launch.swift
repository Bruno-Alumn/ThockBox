import AppKit

/// How this copy of ThockBox came to be started. With the menu bar icon
/// hidden, a launch someone made has to show something, or ThockBox runs
/// with no sign of it; a launch nobody made (at login, or ThockBox
/// restarting itself) must not put a window on screen.
enum Launch: Equatable {
    /// Opened by hand: Finder, Spotlight, Launchpad, the Dock, `open`, or
    /// run from a shell.
    case byUser
    /// Started by macOS at login, because Open at login is on.
    case atLogin
    /// Started by the copy that ran before it (see Relaunch), with whether
    /// that copy had Settings open.
    case relaunch(settingsWereOpen: Bool)
    /// Not a plain open: the health-check copy, or a launch macOS marks as
    /// made for a service.
    case other

    /// How long after logging in a launch still counts as the login's own.
    static let loginWindow: TimeInterval = 120

    /// - Parameters:
    ///   - opensApp: the launch answers macOS's "open application" event,
    ///     the one a plain open sends.
    ///   - launchType: what that event says about the launch, if anything:
    ///     macOS marks one it made for a login item.
    ///   - opensAtLogin: Open at login is on.
    ///   - sinceLogin: how long ago this user logged in, if that's known.
    static func kind(arguments: [String], opensApp: Bool, launchType: OSType?,
                     opensAtLogin: Bool, sinceLogin: TimeInterval?) -> Launch {
        if arguments.contains("--health-check") { return .other }
        // The command line first: a restart is opened like any other app,
        // and only its arguments tell it apart.
        if arguments.contains(Relaunch.argument) {
            return .relaunch(settingsWereOpen: arguments.contains(Relaunch.settingsOpenArgument))
        }
        guard opensApp else { return .other }
        switch launchType {
        case OSType(keyAELaunchedAsLogInItem): return .atLogin
        // Started by a system service rather than a person.
        case OSType(keyAELaunchedAsServiceItem): return .other
        default: break
        }
        // macOS's mark is all that tells its launch at login from an open
        // by hand. Should it ever be missing, a window would open at every
        // login, so the clock gets a say too: with Open at login on, a
        // launch right after logging in is the login's. (Opened by hand in
        // that time it shows nothing, as every launch used to.)
        if opensAtLogin, let sinceLogin, (0..<loginWindow).contains(sinceLogin) { return .atLogin }
        return .byUser
    }

    /// This launch. Only right while the app finishes launching: the event
    /// that started it is the current one until then.
    static func current(opensAtLogin: Bool) -> Launch {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let opensApp = event?.eventClass == AEEventClass(kCoreEventClass)
            && event?.eventID == AEEventID(kAEOpenApplication)
        let launchType = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        let sinceLogin = consoleLogin().map { Date().timeIntervalSince($0) }
        // What there was to go by, for when a window opens that nobody
        // asked for: a launch at login can't be tried without logging out.
        klog.notice("launch event: \(opensApp ? "open" : "not an open", privacy: .public), mark \(launchType.map(code) ?? "none", privacy: .public), \(sinceLogin.map { "\(Int($0)) s" } ?? "an unknown time", privacy: .public) after login")
        return kind(arguments: CommandLine.arguments, opensApp: opensApp, launchType: launchType,
                    opensAtLogin: opensAtLogin, sinceLogin: sinceLogin)
    }

    /// A four-character code as its letters ("lgit"), or as a number if it
    /// isn't made of letters.
    static func code(_ type: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: type >> $0) }
        guard bytes.allSatisfy({ (0x20...0x7e).contains($0) }) else { return String(type) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// When this user last logged in at the Mac itself (not over ssh or in
    /// a terminal window), from the system's record of logins.
    static func consoleLogin() -> Date? {
        setutxent()
        defer { endutxent() }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        let me = NSUserName()
        var latest: Date?
        while let entry = getutxent()?.pointee {
            guard Int32(entry.ut_type) == USER_PROCESS, text(entry.ut_line) == "console", text(entry.ut_user) == me
            else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(entry.ut_tv.tv_sec))
            if latest.map({ date > $0 }) ?? true { latest = date }
        }
        return latest
    }

    /// Whether this launch opens Settings by itself, having nothing else to
    /// show. With the menu bar icon shown it never does: ThockBox starts in
    /// the menu bar.
    ///
    /// With the icon hidden there is no menu bar to start in. Opening
    /// ThockBox by hand then shows Settings, as the hint under "Show in menu
    /// bar" says; it used to take a second open, the first one having
    /// started ThockBox with nothing to see. So does a restart made with
    /// Settings open (importing settings that hide the icon, or allowing
    /// access from there), which otherwise looks as if ThockBox had quit.
    /// A launch at login stays out of sight.
    static func opensSettings(iconShown: Bool, launch: Launch) -> Bool {
        !iconShown && (launch == .byUser || launch == .relaunch(settingsWereOpen: true))
    }
}
