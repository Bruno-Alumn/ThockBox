import AppKit
import SwiftUI

/// Names for the apps the media mute sees, and the label for its menu.
enum MediaApps {
    /// The app's name from its bundle ID, or the process name for one
    /// without a bundle.
    static func name(_ bundleID: String) -> String {
        processName(bundleID)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(MutedAppsList.appName)
            ?? bundleID
    }

    /// The same, from names already looked up.
    static func name(_ bundleID: String, in lookup: AppLookup) -> String {
        processName(bundleID) ?? lookup.app(bundleID).name
    }

    private static func processName(_ id: String) -> String? {
        guard id.hasPrefix(AudioActivityMonitor.processPrefix) else { return nil }
        let process = id.dropFirst(AudioActivityMonitor.processPrefix.count)
        return process.isEmpty ? "Other audio" : String(process)
    }

    /// The apps the menu lists, in order of their names. Each is named
    /// once: a name asks Launch Services, the menu is made again whenever
    /// any setting changes, and sorting by `name` asked for every app again
    /// at each comparison.
    static func listed(_ apps: Set<String>, name: (String) -> String) -> [(id: String, name: String)] {
        apps.filter { $0 != AudioActivityMonitor.processPrefix }
            .map { (id: $0, name: name($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// What the menu's label says: the apps that count now, by name if one.
    static func summary(playing: Set<String>, ignored: Set<String>, locale: Locale = .current,
                        name: (String) -> String) -> String {
        let counting = playing.subtracting(ignored)
        switch counting.count {
        case 0: return "None"
        case 1: return name(counting.first!)
        // In the region's digits, like the numbers beside it.
        default: return "\(counting.count.formatted(.number.locale(locale))) apps"
        }
    }
}

/// Which apps' sound counts for the media mute. Lists what's playing now
/// plus any already ignored, so an app can be let back in.
struct MediaAppsChoice: View {
    @ObservedObject var state: AppState
    // Kept: the row is made again whenever any setting changes.
    @State private var lookup = AppLookup()

    var body: some View {
        let apps = MediaApps.listed(state.playingApps.union(state.ignoredMediaApps)) { MediaApps.name($0, in: lookup) }
        let summary = MediaApps.summary(playing: state.playingApps, ignored: state.ignoredMediaApps) { id in
            apps.first { $0.id == id }?.name ?? MediaApps.name(id, in: lookup)
        }
        LabeledContent("Playing now") {
            Menu {
                if apps.isEmpty {
                    Text("No Apps Playing Sound")
                }
                ForEach(apps, id: \.id) { app in
                    Toggle(app.name, isOn: Binding(
                        get: { !state.ignoredMediaApps.contains(app.id) },
                        set: { counts in
                            if counts { state.ignoredMediaApps.remove(app.id) }
                            else { state.ignoredMediaApps.insert(app.id) }
                        }))
                }
            } label: {
                Text(summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityLabel("Playing now")
            .accessibilityValue(summary)
        }
    }
}
