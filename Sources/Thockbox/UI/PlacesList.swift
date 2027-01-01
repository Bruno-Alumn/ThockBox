import SwiftUI

/// The saved places as rows of the settings form, each renamable and
/// removable, then a button to add where the Mac is now.
///
/// Plain rows rather than a List: a scrolling List nested in the Form, shown
/// only once "Use your location" is on, laid out wrong (its rows drew over
/// the row above and its + and − buttons were cut off).
struct PlacesList: View {
    @ObservedObject var state: AppState
    /// Tells VoiceOver how adding a place went.
    var announce: (String) -> Void = Announcement.say
    @State private var adding = false
    @State private var problem: String?

    var body: some View {
        ForEach(state.places) { place in
            let here = state.placesInside.contains(place.id)
            HStack(spacing: 8) {
                Image(systemName: here ? "location.fill" : "mappin")
                    .foregroundStyle(here ? Color.accentColor : .secondary)
                    .frame(width: 16)
                    .help(here ? "You're here now" : "")
                    .accessibilityLabel(here ? "You're here now" : "")
                    .accessibilityHidden(!here)
                TextField("Name", text: Self.name(of: place.id, in: state))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .accessibilityLabel("Place name")
                Button {
                    remove(place)
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove \(place.name)")
                .accessibilityLabel("Remove \(place.name)")
            }
        }
        HStack(spacing: 8) {
            let obstacle = Self.obstacle(in: state)
            Button("Add Current Location", action: addHere)
                .disabled(adding || obstacle != nil)
                .help(obstacle ?? "Save where this Mac is now")
            if adding {
                ProgressView().controlSize(.small)
                Text("Finding your location…").foregroundStyle(.secondary)
            }
            Spacer()
        }
        if let problem {
            pathText(problem).font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// A place's name, found by the place's ID each time it's read or
    /// written. `ForEach($state.places)` gives each row "the place in row
    /// n" instead, and a name field being edited can write once more as
    /// its row goes away. With its place just removed, that write lands on
    /// the place that moved up into the row, or past the end of the list,
    /// which has stopped apps on some versions of SwiftUI. Here it goes
    /// nowhere, whatever SwiftUI does.
    static func name(of id: UUID, in state: AppState) -> Binding<String> {
        Binding(
            get: { state.places.first { $0.id == id }?.name ?? "" },
            set: { name in
                guard let row = state.places.firstIndex(where: { $0.id == id }) else { return }
                state.places[row].name = name
            })
    }

    /// Asks first: a place is where the Mac was when it was added, so one
    /// removed by a stray click can only be added again by going back there.
    private func remove(_ place: Place) {
        let alert = NSAlert()
        alert.messageText = place.name.isEmpty ? "Remove This Place?" : "Remove \(place.name)?"
        alert.informativeText = "To add it again, this Mac has to be there."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        state.places.removeAll { $0.id == place.id }
    }

    private func addHere() {
        adding = true
        problem = nil
        Self.add(using: { state.addCurrentPlace($0) }, places: { state.places }, announce: announce) { message in
            adding = false
            problem = Self.shown(message, in: state)
        }
    }

    /// Whether the line under the toggle already says what's in the way.
    private static func isExplained(in state: AppState) -> Bool {
        !state.locationServicesOn || state.locationAccess == .denied
    }

    /// Why no place can be added now, as the button's help says it. A click
    /// with access refused found nothing and said nothing.
    static func obstacle(in state: AppState) -> String? {
        if !state.locationServicesOn { return "Turn on Location Services first" }
        if state.locationAccess == .denied { return "Allow ThockBox to use your location first" }
        return state.places.count >= 20 ? "macOS watches at most 20 places" : nil
    }

    /// What's shown of what went wrong. What the line under the toggle says
    /// too stays out: that line goes once it's put right, and this one
    /// stayed, saying Location Services was off with it on.
    static func shown(_ problem: String?, in state: AppState) -> String? {
        isExplained(in: state) ? nil : problem
    }

    /// Looks for where the Mac is with `search`, which answers with what
    /// went wrong or with nothing once the place is among `places`, and
    /// tells VoiceOver how it went. The button it's on says nothing when
    /// pressed, the search takes up to 20 seconds, and its answer is a new
    /// row or a line of small print, neither of them where VoiceOver is.
    static func add(using search: (@escaping (String?) -> Void) -> Void, places: @escaping () -> [Place],
                    announce: @escaping (String) -> Void, done: @escaping (String?) -> Void) {
        let before = Set(places().map(\.id))
        var answered = false
        search { problem in
            answered = true
            done(problem)
            announce(spoken(problem: problem, added: places().last { !before.contains($0.id) }))
        }
        // Only for an answer that's waited for.
        if !answered { announce("Finding your location.") }
    }

    /// What VoiceOver is told once the search is over.
    static func spoken(problem: String?, added: Place?) -> String {
        if let problem { return SpokenValue.path(problem) }
        guard let name = added?.name, !name.isEmpty else { return "Added this place." }
        return "Added \(name)."
    }
}
