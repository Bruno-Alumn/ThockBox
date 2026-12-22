import AppKit
import Carbon.HIToolbox

/// Which app, if any, has Secure Input on. AppState checks this when the
/// menu or Settings opens.
enum SecureInput {
    /// Whether any app has Secure Input on. Much cheaper than `holder()`,
    /// which also finds out which app.
    static var isOn: Bool { IsSecureEventInputEnabled() }

    /// The app holding Secure Input, if any. While it's on (a focused
    /// password field, Terminal's Secure Keyboard Entry, or an app that
    /// forgot to turn it off), macOS sends no key events to other apps, so
    /// sounds stop with no other sign.
    static func holder() -> String? {
        holder(isOn: IsSecureEventInputEnabled(),
               session: CGSessionCopyCurrentDictionary() as? [String: Any],
               app: { pid in
                   NSRunningApplication(processIdentifier: pid).map { ($0.bundleIdentifier, $0.localizedName) }
               })
    }

    /// What `holder()` makes of what it read, apart from the reading, so
    /// tests can say what macOS answered: whether Secure Input is on, the
    /// login session's dictionary, and the app with a process ID, if any.
    static func holder(isOn: Bool, session: [String: Any]?,
                       app: (pid_t) -> (bundleID: String?, name: String?)?) -> String? {
        guard isOn else { return nil }
        // A process that isn't an app (a command-line tool), or one that has
        // quit since, has no name to show: "Another app".
        let found = (session?["kCGSSessionSecureInputPID"] as? Int).flatMap(pid_t.init(exactly:)).flatMap(app)
        return holderName(bundleID: found?.bundleID, name: found?.name)
    }

    /// The lock screen always holds Secure Input; that's covered by the
    /// screen-lock mute, so it isn't reported.
    static func holderName(bundleID: String?, name: String?) -> String? {
        guard bundleID != "com.apple.loginwindow" else { return nil }
        return name ?? "Another app"
    }
}
