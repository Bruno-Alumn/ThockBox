import SwiftUI

/// What the row that picks keyboards to be quiet for says.
enum QuietKeyboards {
    /// The keyboards its menu lists, in order of their names: those
    /// connected, and picked ones that aren't, so they can be let go.
    static func listed(connected: Set<String>, picked: Set<String>) -> [(name: String, label: String)] {
        connected.union(picked)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { ($0, connected.contains($0) ? $0 : "\($0) (Not Connected)") }
    }

    /// The menu's label: the picked ones, by name if it's one.
    static func summary(_ picked: Set<String>, locale: Locale = .current) -> String {
        switch picked.count {
        case 0: return "None"
        case 1: return picked.first!
        // In the region's digits, like the other counts on the page.
        default: return "\(picked.count.formatted(.number.locale(locale))) keyboards"
        }
    }
}

/// Which keyboards ThockBox is quiet for while they're connected. None
/// until picked: plenty that isn't a keyboard says it's one (the receiver
/// of a mouse, a security key), and so does a quiet one.
struct KeyboardChoice: View {
    @ObservedObject var state: AppState
    @State private var connected: Set<String> = []
    @State private var monitor: ConnectedKeyboards?

    private var summary: String { QuietKeyboards.summary(state.quietKeyboards) }

    var body: some View {
        LabeledContent("Another keyboard is connected") {
            Menu {
                let keyboards = QuietKeyboards.listed(connected: connected, picked: state.quietKeyboards)
                if keyboards.isEmpty {
                    Text("No Other Keyboards Connected")
                }
                ForEach(keyboards, id: \.name) { keyboard in
                    Toggle(keyboard.label, isOn: Binding(
                        get: { state.quietKeyboards.contains(keyboard.name) },
                        set: { quiet in
                            if quiet { state.quietKeyboards.insert(keyboard.name) }
                            else { state.quietKeyboards.remove(keyboard.name) }
                        }))
                }
            } label: {
                Text(summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityLabel("Another keyboard is connected")
            .accessibilityValue(summary)
            .help(state.quietKeyboards.isEmpty
                  ? ""
                  : state.quietKeyboards.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", "))
        }
        .onAppear { startWatching() }
        .onDisappear { stopWatching() }
        // Closing Settings keeps this view alive (isReleasedWhenClosed = false),
        // so stop watching on close and re-arm + refresh on reopen.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if MainWindow.shared.isSettingsWindow(note.object) { stopWatching() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if MainWindow.shared.isSettingsWindow(note.object) { startWatching() }
        }
    }

    private func startWatching() {
        connected = state.listKeyboards()
        guard monitor == nil, state.watchesKeyboards else { return }
        let state = self.state
        let connectedBinding = $connected
        monitor = ConnectedKeyboards { connectedBinding.wrappedValue = state.listKeyboards() }
    }

    private func stopWatching() {
        monitor = nil
    }
}
