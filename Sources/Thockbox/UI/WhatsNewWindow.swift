import AppKit
import SwiftUI

/// The release notes for one version, read from the CHANGELOG.md bundled
/// with the app, so the window always matches what shipped.
struct WhatsNew: Equatable {
    let version: String
    /// One entry per bullet, as Markdown (bold and code spans).
    let items: [String]

    private static let lastVersionKey = "lastLaunchedVersion"

    /// The section for `version`, or the newest released one when `version`
    /// is nil. Nil if there's no such section.
    static func parse(changelog: String, version: String? = nil) -> WhatsNew? {
        var found: String?
        var items: [String] = []
        // Whether the next line can still belong to the last bullet, and
        // whether an empty line has come since it.
        var inBullet = false
        var afterBlank = false
        // By line break, not by its characters: a file saved with Windows
        // line endings would otherwise have an empty line after every line.
        for line in changelog.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.hasPrefix("## ") {
                if found != nil { break }
                let heading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let released = heading.first?.isNumber ?? false
                if heading == version || (version == nil && released) { found = heading }
            } else if found != nil {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("- ") {
                    items.append(String(line.dropFirst(2)))
                    inBullet = true
                    afterBlank = false
                } else if trimmed.isEmpty {
                    afterBlank = true
                } else if inBullet, !afterBlank || line.first?.isWhitespace == true, let last = items.popLast() {
                    // A bullet that wraps onto the next lines, or goes on
                    // in an indented paragraph of its own.
                    items.append(last + " " + trimmed)
                    afterBlank = false
                } else {
                    // Text of its own after an empty line: a title over a
                    // group of bullets ("**Muting**" in 1.1.0), or a closing
                    // paragraph. It used to be read as more of the bullet
                    // above, which then ended "…its own volume. **Muting**".
                    inBullet = false
                }
            }
        }
        guard let found, !items.isEmpty else { return nil }
        return WhatsNew(version: found, items: items)
    }

    /// Everything new since `last`, up to and including `current`, newest
    /// first, so skipping a version (1.2.0 straight to 1.2.2) still shows
    /// what the skipped one brought. Just `current` when `last` is unknown.
    static func since(changelog: String, after last: String?, upTo current: String) -> WhatsNew? {
        // An unknown or non-numeric last version (a beta, a dev build): just
        // this version's notes.
        guard let last, isNewer(last, than: "0") else { return parse(changelog: changelog, version: current) }
        let versions = changelog.components(separatedBy: .newlines)
            .filter { $0.hasPrefix("## ") }
            .map { String($0.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            .filter { isNewer($0, than: last) && !isNewer($0, than: current) }
        let items = versions.compactMap { parse(changelog: changelog, version: $0)?.items }.flatMap { $0 }
        return items.isEmpty ? nil : WhatsNew(version: current, items: items)
    }

    /// Whether a note is a fix ("Fixed: …", or in bold, "**Fixed on macOS
    /// 27:** …") rather than something new; the window marks the two with
    /// different icons.
    static func isFix(_ item: String) -> Bool {
        item.hasPrefix("Fixed") || item.hasPrefix("**Fixed")
    }

    /// Compares dotted version numbers ("1.10.0" is newer than "1.9.2").
    /// Headings that aren't version numbers ("Unreleased") are never newer.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int]? {
            let parts = v.split(separator: ".").map { Int($0) }
            return parts.contains(nil) || parts.isEmpty ? nil : parts.compactMap { $0 }
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    static var bundledChangelog: String? {
        Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static func bundled(version: String? = nil) -> WhatsNew? {
        bundledChangelog.flatMap { parse(changelog: $0, version: version) }
    }

    /// Only after an update: not on a new install, and not when the version
    /// is the same as last launch.
    static func isUpdate(lastVersion: String?, current: String, usedBefore: Bool) -> Bool {
        if let lastVersion { return lastVersion != current }
        // Versions before this one didn't record themselves.
        return usedBefore
    }

    /// Records this launch's version; returns the notes to show, if this
    /// launch is the first after an update and the notes cover it.
    /// The version and the changelog are parameters so tests can give
    /// their own: the test runner has neither.
    ///
    /// `unattended` when the update installed itself with nobody there
    /// (see Updater.installIfQuiet). No window opens by itself then, so
    /// this returns nothing and keeps the notes for the menu to offer (see
    /// `unseen`). Notes kept that way and still unopened at the next
    /// update are shown with that one's.
    static func afterLaunch(defaults: UserDefaults = .standard, usedBefore: Bool, unattended: Bool = false,
                            now: Date = Date(), version: String? = runningVersion,
                            changelog: String? = bundledChangelog) -> WhatsNew? {
        guard let current = version else { return nil }
        let last = defaults.string(forKey: lastVersionKey)
        defaults.set(current, forKey: lastVersionKey)
        guard isUpdate(lastVersion: last, current: current, usedBefore: usedBefore) else { return nil }
        let waiting = defaults.object(forKey: unseenDateKey) != nil
        let from = waiting ? defaults.string(forKey: unseenSinceKey) : last
        let notes = changelog.flatMap { since(changelog: $0, after: from, upTo: current) }
        guard unattended, notes != nil else {
            markSeen(defaults: defaults)
            return notes
        }
        if !waiting, let last { defaults.set(last, forKey: unseenSinceKey) }
        defaults.set(now, forKey: unseenDateKey)
        return nil
    }

    static var runningVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// The version before the first update whose notes nobody has opened,
    /// and when the latest such update started.
    private static let unseenSinceKey = "whatsNewUnseenSince"
    private static let unseenDateKey = "whatsNewUnseenDate"
    /// How long the menu offers notes nobody opens.
    static let unseenDays = 14.0

    /// The notes of updates that installed themselves and that nobody has
    /// opened yet, for the menu's "What's New" line. Nil, and forgotten,
    /// once they are two weeks old.
    /// The changelog is only read if there are any: this is asked hourly.
    static func unseen(defaults: UserDefaults = .standard, now: Date = Date(), version: String? = runningVersion,
                       changelog: @autoclosure () -> String? = bundledChangelog) -> WhatsNew? {
        guard let kept = defaults.object(forKey: unseenDateKey) as? Date else { return nil }
        guard now.timeIntervalSince(kept) < unseenDays * 86_400, let current = version else {
            markSeen(defaults: defaults)
            return nil
        }
        return changelog().flatMap { since(changelog: $0, after: defaults.string(forKey: unseenSinceKey), upTo: current) }
    }

    /// The notes were opened, or are too old to offer.
    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: unseenSinceKey)
        defaults.removeObject(forKey: unseenDateKey)
    }
}

@MainActor
final class WhatsNewWindow: NSObject, NSWindowDelegate {
    static let shared = WhatsNewWindow()

    private var window: NSWindow?

    /// On screen right now.
    var isUp: Bool { window?.isVisible == true }

    /// The notes given; without any, those of updates that installed
    /// themselves and haven't been opened, or else the newest ones.
    func show(_ notes: WhatsNew? = nil) {
        guard let notes = notes ?? Updater.shared.unseenNotes ?? WhatsNew.bundled() else { return }
        Updater.shared.sawNotes()
        window?.close()
        let host = NSHostingController(rootView: WhatsNewView(notes: notes) { [weak self] in
            self?.window?.close()
        })
        host.sizingOptions = .preferredContentSize
        let window = Self.window(showing: host, delegate: self)
        self.window = window
        NSApp.setActivationPolicy(.regular)
        // Its full size before centering: SwiftUI sizes the window later,
        // and it would grow down from a spot picked for a smaller one,
        // under the Dock on a short screen.
        window.setContentSize(window.contentViewController?.view.fittingSize ?? window.frame.size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The window, not yet on screen.
    static func window(showing content: NSViewController, delegate: NSWindowDelegate?) -> NSWindow {
        let window = ClosedByEscape(contentViewController: content)
        window.title = "What's New in ThockBox"
        window.titleVisibility = .hidden
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        return window
    }

    func windowWillClose(_ notification: Notification) {
        MainWindow.backToMenuBar(closing: notification.object as? NSWindow)
    }
}

/// A window with something to read and a Done button, which Escape closes
/// as Done does. Left to itself a window passes Escape by: with nothing in
/// it that takes keys, the press comes to the window, which does nothing
/// with it but sound the alert.
final class ClosedByEscape: NSWindow {
    static let escape: UInt16 = 53

    /// Escape on its own, or Command-period: the two keys that mean
    /// Cancel. Escape with a modifier held is something else (⌥⌘Esc is
    /// Force Quit). The period goes by its character: it's another key on
    /// other layouts.
    ///
    /// `typed` is what the key types with Command held, which is what
    /// menus go by for their own shortcuts: a Russian or Hebrew layout
    /// types Latin then, and "Dvorak – QWERTY ⌘" types QWERTY.
    ///
    /// With Shift held too it's the period only where the period takes
    /// Shift, as on a French layout. Command drops Shift on a U.S. one,
    /// so the key for ">" types "." with both held, and isn't it. `alone`
    /// is what the key types with Command and no Shift, where the layout
    /// can say: Shift is the period's if that's something else. (Not by
    /// what Shift types without Command: on a Tifinagh layout that's ">",
    /// and the period takes Shift only with Command held.) Where it can't
    /// say, `plain` stands in: what the key types with Shift and no
    /// Command, a period on the French layout and its like.
    static func closes(keyCode: UInt16, typed: String? = nil, plain: String? = nil, alone: String? = nil,
                       flags: NSEvent.ModifierFlags) -> Bool {
        let held = flags.intersection([.command, .control, .option, .shift])
        if keyCode == escape { return held.isEmpty }
        guard typed == ".", held.subtracting(.shift) == [.command] else { return false }
        guard held.contains(.shift) else { return true }
        if let alone { return alone != "." }
        return plain == "."
    }

    /// Caps Lock is no part of Command-period, and changes what the
    /// event says was typed: with it on, Command and the period's key
    /// type Ю on a "Russian – PC" layout and ">" or ":" on others, and
    /// did nothing, while Command-slash types "." on a Kyrgyz one and
    /// closed the window. With Caps Lock on, the layout is asked what the
    /// key types without it (`typing`, which holds Command and Shift as
    /// the event does); where it can't say, the event stands.
    private static func closes(_ event: NSEvent, keyName: Shortcut.KeyName = Shortcut.layoutKeyName,
                               typing: Shortcut.KeyName = Shortcut.layoutTyped) -> Bool {
        let flags = event.modifierFlags
        var typed = event.characters, plain = event.charactersIgnoringModifiers
        if flags.contains(.capsLock) {
            typed = typing(event.keyCode, flags.intersection([.command, .shift])) ?? typed
            plain = typing(event.keyCode, flags.intersection(.shift)) ?? plain
        }
        return closes(keyCode: event.keyCode, typed: typed, plain: plain,
                      alone: flags.contains(.shift) ? keyName(event.keyCode, .command) : nil, flags: flags)
    }

    /// Whether a key offered as a command is one the window takes: the
    /// press of Command-period.
    static func takesAsCommand(_ event: NSEvent, keyName: Shortcut.KeyName = Shortcut.layoutKeyName,
                               typing: Shortcut.KeyName = Shortcut.layoutTyped) -> Bool {
        event.type == .keyDown && event.modifierFlags.contains(.command)
            && closes(event, keyName: keyName, typing: typing)
    }

    override func keyDown(with event: NSEvent) {
        if Self.closes(event) {
            close()
        } else {
            super.keyDown(with: event)
        }
    }

    /// A key with Command held is offered as a command first, to the
    /// window and then to the menu bar. Command-period was nobody's, and
    /// came back as a key press that nothing took: the alert sound.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard Self.takesAsCommand(event) else { return super.performKeyEquivalent(with: event) }
        close()
        return true
    }

    /// What Escape and Command-period are for wherever keys are read as
    /// commands, as in a text field.
    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

struct WhatsNewView: View {
    let notes: WhatsNew
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            WindowHeader(state: AppState.shared, title: "What's New", subtitle: "ThockBox \(notes.version)")

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 12) {
                            let fix = WhatsNew.isFix(item)
                            SettingsIcon(symbol: fix ? "wrench.and.screwdriver.fill" : "sparkles",
                                         color: fix ? .gray : .orange, size: 22)
                            Text(LocalizedStringKey(item))
                                .accessibilityLabel(LocalizedStringKey(SpokenValue.path(item)))
                                .fixedSize(horizontal: false, vertical: true)
                                // Lines the first line up with the icon's middle.
                                .padding(.top, 3)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Link("All Release Notes", destination: URL(string: "https://github.com/Bruno-Alumn/ThockBox/releases")!)
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460)
        .inWholePoints()
    }
}
