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

    /// A new item and slider each time the menu opens: one carried over,
    /// whether from a menu that was rebuilt (as turning sounds off and on
    /// does) or from the same menu's last opening, draws in its inactive
    /// gray until it's dragged.
    private var item = NSMenuItem()
    /// Whether this opening already has its new slider; the menu calls
    /// back several times per opening, as its items arrive.
    private var isFresh = false
    private var slider = NSSlider()
    private weak var state: AppState?
    private var unsaved: Float?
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
        guard let state, menu.items.contains(where: { $0.title == Self.heading && $0 !== item }) else { return }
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
        slider = NSSlider(value: 0.55, minValue: 0, maxValue: 1, target: self, action: #selector(slid(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setAccessibilityLabel("Volume")
        // The usual menu inset, so the slider lines up with the item titles.
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        slider.frame = NSRect(x: 18, y: 3, width: 184, height: 20)
        slider.autoresizingMask = [.width]
        view.addSubview(slider)
        item = NSMenuItem()
        item.view = view
    }

    @objc private func slid(_ sender: NSSlider) {
        if SliderDetents.crossed(from: lastValue, to: sender.doubleValue, in: 0...1, step: 0.1) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastValue = sender.doubleValue
        unsaved = sender.floatValue
        // VoiceOver says "55%", as it does for the slider in Settings. A
        // slider that runs from 0 to 1 otherwise gives it the number, 0.55.
        sender.setAccessibilityValueDescription(SpokenValue.percent(sender.floatValue))
        state?.engine.volume = sender.floatValue
        // Play a sample once the knob is let go, so the new level can be heard.
        if NSApp.currentEvent?.type == .leftMouseUp { state?.playSwitchPreview() }
    }

    private func closed(_ menu: NSMenu?) {
        guard let menu, item.menu === menu || menu.items.contains(where: { $0.title == Self.heading }) else { return }
        isFresh = false
        guard let value = unsaved else { return }
        unsaved = nil
        state?.saveVolume(value)
    }
}
