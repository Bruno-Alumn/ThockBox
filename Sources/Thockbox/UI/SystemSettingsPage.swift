import AppKit
import SwiftUI

/// The pages of System Settings where something ThockBox was refused is
/// allowed, each opened by a button next to what says so.
enum SystemSettingsPage: CaseIterable {
    case accessibility, motion, calendars, location, notifications

    /// `bundleID` is ThockBox's own: Notifications goes straight to its
    /// entry, and to the list of apps without one.
    func url(bundleID: String? = Bundle.main.bundleIdentifier) -> URL {
        let privacy = "com.apple.preference.security?Privacy_"
        let page = switch self {
        case .accessibility: privacy + "Accessibility"
        case .motion: privacy + "Motion"
        case .calendars: privacy + "Calendars"
        case .location: privacy + "LocationServices"
        case .notifications: "com.apple.Notifications-Settings.extension" + (bundleID.map { "?id=" + $0 } ?? "")
        }
        return URL(string: "x-apple.systempreferences:" + page)!
    }

    var buttonTitle: String {
        switch self {
        case .accessibility: "Open System Settings"
        case .motion: "Open Motion Settings…"
        case .calendars: "Open Calendar Settings…"
        case .location: "Open Location Settings…"
        case .notifications: "Open Notification Settings…"
        }
    }

    func open() {
        NSWorkspace.shared.open(url())
    }

    /// The button in a row of its own, under the setting it's for.
    var row: some View {
        LabeledContent("") { Button(buttonTitle, action: open) }
    }
}
