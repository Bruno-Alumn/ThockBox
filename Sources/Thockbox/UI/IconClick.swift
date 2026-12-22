import AppKit

/// What a plain click on the menu bar icon does. Control-click always opens
/// the menu, so it's never out of reach; Option-click toggles sounds either
/// way (see KeyListener).
enum IconClickAction: String, CaseIterable, Identifiable {
    case openMenu
    case toggleSounds

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openMenu: "Opens the menu"
        case .toggleSounds: "Turns sounds on or off"
        }
    }

    /// Whether a click with these modifiers should toggle instead of
    /// opening the menu.
    func toggles(with modifiers: NSEvent.ModifierFlags) -> Bool {
        self == .toggleSounds
            && modifiers.intersection([.control, .option, .command, .shift]).isEmpty
    }
}

/// Which mouse events on the menu bar icon ThockBox keeps from the icon and
/// from its own click sounds.
struct IconClickFilter {
    enum Verdict: Equatable {
        case pass
        /// Kept, and sounds go on or off.
        case toggle
        /// Kept: the release of a press that was.
        case swallow
    }

    /// A press was kept, and its release is still to come.
    private(set) var awaitsRelease = false

    /// A press that toggles is kept, so the menu doesn't open, and so is
    /// its release: with mouse click sounds on, the release alone played a
    /// click each time a click on the icon turned sounds on. (The press
    /// never reached the click sounds, and by the release sounds were on.)
    /// `toggles` is only asked for a press on the icon.
    mutating func verdict(press: Bool, onIcon: Bool, toggles: @autoclosure () -> Bool) -> Verdict {
        guard press else {
            defer { awaitsRelease = false }
            return awaitsRelease ? .swallow : .pass
        }
        // A new press: a release still awaited never came through here,
        // and the one after this press isn't it.
        awaitsRelease = onIcon && toggles()
        return awaitsRelease ? .toggle : .pass
    }
}

/// Catches clicks on ThockBox's own menu bar item before the menu opens.
/// SwiftUI's MenuBarExtra has no click handler of its own; its item lives in
/// an NSStatusBarWindow, and a local monitor sees that window's events first.
///
/// Monitors are asked newest first, and an event one keeps never reaches
/// the others. This one is added after the key listener's (see AppDelegate),
/// which is what keeps a click from its mouse sounds.
@MainActor
enum IconClick {
    private static var monitor: Any?
    private static var filter = IconClickFilter()

    static func install(state: AppState) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak state] event in
            guard let state else { return event }
            let press = event.type == .leftMouseDown
            let onIcon = press && event.window.map { String(describing: type(of: $0)).contains("StatusBarWindow") } == true
            switch filter.verdict(press: press, onIcon: onIcon,
                                  toggles: state.iconClickAction.toggles(with: event.modifierFlags)) {
            case .pass:
                return event
            case .toggle:
                state.enabled.toggle()
                return nil
            case .swallow:
                return nil
            }
        }
    }
}
