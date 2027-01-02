import AppKit
import Combine
import SwiftUI

/// The settings window, laid out like System Settings: a sidebar of pages
/// with colored icons, and the page's grouped form beside it. ThockBox
/// normally lives only in the menu bar (LSUIElement); while this window is
/// open it also shows a Dock icon and app menu, like a regular app, and goes
/// back to menu-bar-only on close.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    private var window: NSWindow?
    private var titleUpdates: AnyCancellable?
    let navigation = SettingsNavigation()

    /// Whether Settings has been opened and not closed since. Minimized
    /// counts as open.
    private(set) var isOpen = false

    /// Whether `object` is the Settings window itself: views inside it live
    /// past close (`isReleasedWhenClosed = false`), so they use window
    /// notifications to stop and restart hardware watchers.
    func isSettingsWindow(_ object: Any?) -> Bool {
        guard let window, let other = object as? NSWindow else { return false }
        return other === window
    }

    /// Brings up the window, on `page` if given. `askingForAccess` when it
    /// opens because this build needs Accessibility access again: macOS's
    /// prompt follows the window.
    func show(_ page: SettingsPage? = nil, askingForAccess: Bool = false) {
        let window = self.window ?? makeWindow()
        self.window = window
        isOpen = true
        if let page { navigation.page = page }
        followCounts(true)
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if askingForAccess { Self.askForAccessOverWindow() }
    }

    /// Set by the updater when the new build can't keep its Accessibility
    /// grant: the next launch opens Settings, which says why.
    nonisolated static let needsAccessAgainKey = "showSettingsAfterUpdate"

    /// Whether a window that opens at launch asks for Accessibility access
    /// once it's up, so startup mustn't ask before it: the welcome window
    /// on a new install, Settings after an update that lost the grant.
    nonisolated static func launchWindowAsksForAccess(defaults: UserDefaults) -> Bool {
        WelcomeWindow.isNeeded(defaults: defaults) || defaults.bool(forKey: needsAccessAgainKey)
    }

    /// macOS's Accessibility prompt, after a window of ours is up: asked
    /// any earlier, the window opens over it and hides its buttons. The
    /// prompt only comes forward once ThockBox steps back from the front.
    static func askForAccessOverWindow() {
        guard !Permissions.isTrusted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            _ = Permissions.requestIfNeeded()
            NSApp.deactivate()
        }
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: SettingsWindowView(navigation: navigation, state: AppState.shared))
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // A unified toolbar lets the sidebar run up under the title bar and
        // puts the page title beside it, as in System Settings. On macOS 14
        // and later SwiftUI builds it, so its sections line up with the split
        // view's columns (a toolbar added by hand leaves a seam above the
        // sidebar's edge) and the page title reaches the window.
        if #available(macOS 14, *) {
            host.sceneBridgingOptions = [.toolbars, .title]
        } else {
            window.toolbar = NSToolbar(identifier: "Settings")
        }
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(SettingsWindowView.idealSize)
        window.center()
        // Reopens where it was left (and at the size it was left); centered
        // the first time.
        window.setFrameAutosaveName("SettingsWindow")
        // navigationTitle doesn't reach a window hosting the view through
        // NSHostingController, which leaves it "Untitled" in the title bar,
        // the Window menu and Mission Control.
        titleUpdates = navigation.$page.sink { [weak window] page in window?.title = page.title }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        followCounts(false)
        problemsSeen()
        Self.backToMenuBar(closing: notification.object as? NSWindow)
    }

    /// Says whether the window is open, which is when its Activity page
    /// follows the keystroke counts (see StatsStore.windowIsOpen); tests
    /// replace it.
    var followCounts: (Bool) -> Void = { AppState.shared.stats.windowIsOpen = $0 }

    /// A closed window keeps its page, which would show what went wrong
    /// with adding a place again the next time; tests replace it.
    var problemsSeen: () -> Void = { AppState.shared.placeProblemSeen() }

    /// What looks again at things that change outside ThockBox; tests
    /// replace it.
    var refresh: () -> Void = { AppState.shared.refreshSettingsOnOpen() }

    /// A page looks when it opens, but the window is often left open while
    /// the change is made elsewhere: Calendars access allowed in System
    /// Settings (as the Muting page asks), Open at login switched there, a
    /// set deleted in Finder, a password field left in the app that paused
    /// sounds. Coming back to the window looks again, and so does opening
    /// it again after it was closed.
    func windowDidBecomeKey(_ notification: Notification) {
        refresh()
        // Also here: a script can bring a closed window back without `show`.
        followCounts(true)
    }

    /// Hides the Dock icon and app menu again, unless another ThockBox
    /// window (Settings or the welcome window) is still open.
    static func backToMenuBar(closing: NSWindow?) {
        if !keepsDockIcon(shared.windows(except: closing)) { NSApp.setActivationPolicy(.accessory) }
    }

    /// One of the app's windows, as far as its Dock icon goes.
    struct Shown: Equatable {
        var visible: Bool
        var minimized = false
        /// Has a title bar: Settings, Welcome, What's New, an alert, a file
        /// panel. The menu bar item sits in a window of its own without one.
        var titled = true
    }

    private func windows(except closing: NSWindow?) -> [Shown] {
        NSApp.windows.filter { $0 !== closing }.map {
            // Settings closed while it was minimized (from its Dock tile)
            // is closed, whatever the window still says of itself.
            Shown(visible: $0.isVisible, minimized: $0.isMiniaturized && ($0 !== window || isOpen),
                  titled: $0.styleMask.contains(.titled))
        }
    }

    /// Whether any of ThockBox's windows is open: Settings, Welcome, What's
    /// New, an alert or a file panel, minimized ones too.
    static var hasOpenWindow: Bool { keepsDockIcon(shared.windows(except: nil)) }

    /// Whether ThockBox stays in the Dock with these windows left. A
    /// minimized window is still open, though it doesn't count as visible:
    /// without the Dock icon there'd be nowhere to bring it back from.
    nonisolated static func keepsDockIcon(_ others: [Shown]) -> Bool {
        others.contains { $0.titled && ($0.visible || $0.minimized) }
    }

    /// Whether opening ThockBox again, or a click on its Dock icon, should
    /// bring up Settings.
    static var reopenOpensSettings: Bool {
        reopenOpensSettings(welcomeUp: WelcomeWindow.shared.isUp, whatsNewUp: WhatsNewWindow.shared.isUp)
    }

    /// With the Welcome or What's New window up, opening ThockBox again
    /// just brings it forward: Settings used to open on top, covering the
    /// welcome window someone clicked the Dock icon to get back to.
    /// Otherwise it opens Settings, or brings it back from the Dock.
    nonisolated static func reopenOpensSettings(welcomeUp: Bool, whatsNewUp: Bool) -> Bool {
        !welcomeUp && !whatsNewUp
    }
}

/// Which page the settings window shows; remembered between launches, like
/// other Mac settings windows.
@MainActor
final class SettingsNavigation: ObservableObject {
    nonisolated static let lastPageKey = "settingsLastTab"
    private let defaults: UserDefaults

    @Published var page: SettingsPage {
        didSet {
            if let index = SettingsPage.allCases.firstIndex(of: page) {
                defaults.set(index, forKey: Self.lastPageKey)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let last = defaults.integer(forKey: Self.lastPageKey)
        page = SettingsPage.allCases.indices.contains(last) ? SettingsPage.allCases[last] : .sound
    }
}

struct SettingsWindowView: View {
    static let idealSize = NSSize(width: 720, height: 560)

    @ObservedObject var navigation: SettingsNavigation
    let state: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { navigation.page }, set: { if let page = $0 { navigation.page = page } })) {
                SettingsSidebarHeader(state: state)
                ForEach(SettingsPage.allCases) { page in
                    SettingsSidebarLabel(page: page)
                        .tag(Optional(page))
                }
            }
            // After hidingSidebarToggle: its `if #available` wrapper hides an
            // earlier column width, leaving the sidebar at 144pt.
            .hidingSidebarToggle()
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            SettingsPageView(page: navigation.page, state: state)
                .id(navigation.page)
                .navigationTitle(navigation.page.title)
        }
        .frame(minWidth: 640, minHeight: 440)
    }
}

/// The app at the top of the sidebar, with what it's doing right now, like
/// the account row at the top of System Settings.
private struct SettingsSidebarHeader: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("ThockBox")
                    .font(.headline)
                Text(state.status.title)
                    .accessibilityLabel(state.status.spokenTitle())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// A page in the sidebar: a white symbol on a colored rounded square, the
/// way System Settings marks its panes.
struct SettingsSidebarLabel: View {
    let page: SettingsPage

    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            SettingsIcon(symbol: page.sidebarSymbol, color: page.color)
        }
    }
}

struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

private extension View {
    /// The sidebar is always shown; there's nothing to hide it for.
    @ViewBuilder func hidingSidebarToggle() -> some View {
        if #available(macOS 14, *) {
            toolbar(removing: .sidebarToggle)
        } else {
            self
        }
    }
}
