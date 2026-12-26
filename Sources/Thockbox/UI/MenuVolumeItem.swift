import AppKit

/// A volume slider in the menu bar menu, like the one in the system Sound
/// menu. SwiftUI menus can't hold a slider, so it's an AppKit menu item put
/// under the menu's "Volume" heading each time the menu opens.
///
/// Dragging sets the engine's volume right away but saves it only when the
/// menu closes: saving publishes a change, and any change while the menu is
/// open makes SwiftUI rebuild the menu, which closes it.
@MainActor
final class MenuVolumeItem: NSObject {
    static let shared = MenuVolumeItem()

    /// The SwiftUI menu item the slider goes under.
    static let heading = "Volume"

    /// The space left and right of the slider, and the width it asks the
    /// menu for at least.
    static let inset: CGFloat = 18
    static let narrowest: CGFloat = 220

    /// A new item and slider each time the menu opens: one carried over,
    /// whether from a menu that was rebuilt (as turning sounds off and on
    /// does) or from the same menu's last opening, draws in its inactive
    /// gray until it's dragged.
    private var item = NSMenuItem()
    /// Whether this opening already has its new slider; the menu calls
    /// back several times per opening, as its items arrive.
    private var isFresh = false
    private var slider: NSSlider = VolumeSlider()
    private weak var state: AppState?
    private var unsaved: Float?
    /// A sample that's due once the knob has stopped being stepped.
    private var duePreview: DispatchWorkItem?
    var previewIsDue: Bool { duePreview != nil }
    /// How many samples were played for a new volume (for tests).
    private(set) var previews = 0
    /// How long after a step its sample plays: long enough that a run of
    /// steps is one sample. (A variable so tests need not wait for it.)
    var previewDelay: TimeInterval = 0.3
    /// The event the app is on as the slider sends its action, and the
    /// trackpad's tap at each tenth: here so tests can stand in for them.
    var currentEvent: () -> NSEvent.EventType? = { NSApp.currentEvent?.type }
    var tap: () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    /// Where the knob was, for a trackpad tap at each 10% (as in Settings).
    private var lastValue: Double = 0.55

    func install(state: AppState) {
        self.state = state

        let center = NotificationCenter.default
        MenuOpening.observe { [weak self] menu in self?.opened(menu) }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated { self?.closed(menu) }
        }
    }

    private func opened(_ menu: NSMenu) {
        guard let state, MenuOpening.isMenuBarMenu(menu) else { return }
        guard item.menu !== menu || !isFresh else { return sync(with: state) }
        isFresh = true
        item.menu?.removeItem(item)
        // Added a moment after the menu is on screen: a slider already in
        // the menu when it appears draws in its inactive gray.
        openMenu = menu
        perform(#selector(addSlider), with: nil, afterDelay: 0, inModes: [.common, .eventTracking])
    }

    private weak var openMenu: NSMenu?

    @objc private func addSlider() {
        guard let state, let menu = openMenu, isFresh,
              let heading = menu.items.firstIndex(where: { $0.title == Self.heading }) else { return }
        item.menu?.removeItem(item)
        makeItem()
        menu.insertItem(item, at: heading + 1)
        sync(with: state)
    }

    private func sync(with state: AppState) {
        // Not while a drag is unsaved: items still arriving would snap the
        // knob back to the saved volume.
        if unsaved == nil {
            slider.floatValue = state.volume
            lastValue = slider.doubleValue
        }
        slider.isEnabled = state.enabled
        slider.setAccessibilityValueDescription(SpokenValue.percent(slider.floatValue))
    }

    private func makeItem() {
        slider = VolumeSlider(value: 0.55, minValue: 0, maxValue: 1, target: self, action: #selector(slid(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setAccessibilityLabel("Volume")
        // Across the menu with the same space at both ends, like the slider
        // in the system's Sound menu. The menu is as wide as its longest
        // line ("Mute in Google Chrome", a count beside the day's speed),
        // and the view has to be told to follow it: it stayed 220 points
        // wide, so in a wider menu the slider stopped short on the right.
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.narrowest, height: 26))
        view.autoresizingMask = [.width]
        slider.frame = NSRect(x: Self.inset, y: 3, width: Self.narrowest - 2 * Self.inset, height: 20)
        slider.autoresizingMask = [.width]
        view.addSubview(slider)
        item = NSMenuItem()
        item.view = view
    }

    @objc private func slid(_ sender: NSSlider) {
        if SliderDetents.crossed(from: lastValue, to: sender.doubleValue, in: 0...1, step: 0.1) { tap() }
        lastValue = sender.doubleValue
        unsaved = sender.floatValue
        // VoiceOver says "55%", as it does for the slider in Settings. A
        // slider that runs from 0 to 1 otherwise gives it the number, 0.55.
        sender.setAccessibilityValueDescription(SpokenValue.percent(sender.floatValue))
        state?.engine.volume = sender.floatValue
        switch Self.preview(dragged: (sender as? VolumeSlider)?.isDragged == true, event: currentEvent()) {
        case .now:
            duePreview?.cancel()
            duePreview = nil
            playPreview()
        case .soon:
            duePreview?.cancel()
            let due = DispatchWorkItem { [weak self] in
                self?.duePreview = nil
                self?.playPreview()
            }
            duePreview = due
            DispatchQueue.main.asyncAfter(deadline: .now() + previewDelay, execute: due)
        case .none:
            // The mouse has the knob, and gets its sample when it lets go:
            // one still due from a step just before isn't played in the
            // middle of the drag.
            duePreview?.cancel()
            duePreview = nil
        }
    }

    private func playPreview() {
        previews += 1
        state?.playSwitchPreview()
    }

    /// When a sample plays, so the new level can be heard.
    enum Preview: Equatable {
        case now, soon, none
    }

    /// With the mouse, once the knob is let go. Moved any other way, a
    /// moment after it stops: by VoiceOver, which steps it a tenth at a
    /// time, by the arrow keys or by scrolling. Those used to play nothing,
    /// so the level they set could only be heard by closing the menu and
    /// typing.
    static func preview(dragged: Bool, event: NSEvent.EventType?) -> Preview {
        guard dragged else { return .soon }
        return event == .leftMouseUp ? .now : .none
    }

    private func closed(_ menu: NSMenu?) {
        guard let menu, item.menu === menu || MenuOpening.isMenuBarMenu(menu) else { return }
        isFresh = false
        guard let value = unsaved else { return }
        unsaved = nil
        state?.saveVolume(value)
    }
}

/// The menu's slider, which knows while the mouse has hold of it. What
/// moved the knob can't be told from the event the app is on: a step from
/// VoiceOver isn't one, and leaves the last one standing, a click as likely
/// as not.
final class VolumeSlider: NSSlider {
    private(set) var isDragged = false

    /// Returns when the button is let go: the slider follows the mouse
    /// from in here, sending its action as it goes and once more at the end.
    override func mouseDown(with event: NSEvent) {
        held { super.mouseDown(with: event) }
    }

    /// Runs `follow` with the slider saying the mouse has hold of it.
    func held(_ follow: () -> Void) {
        isDragged = true
        defer { isDragged = false }
        follow()
    }
}
