import AppKit
import XCTest
@testable import Thockbox

@MainActor
final class MenuVolumeItemTests: XCTestCase {
    /// VoiceOver is given the menu's volume as a percentage, and goes on
    /// being given it as the knob moves. With nothing said about its value,
    /// a slider that runs from 0 to 1 gives the number, 0.55.
    func testTheSliderSaysItsValueAsAPercentage() throws {
        _ = NSApplication.shared
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        XCTAssertEqual(state.volume, 0.55)
        MenuVolumeItem.shared.install(state: state)

        // The menu bar menu, as far as the slider cares: it goes under the
        // "Volume" heading, a moment after the menu opens. Quit is the
        // other item the menu is known by.
        let menu = NSMenu()
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        defer { NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu) }
        var slider: NSSlider?
        let deadline = Date().addingTimeInterval(2)
        while slider == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            slider = menu.items.lazy.compactMap { $0.view?.subviews.first as? NSSlider }.first
        }
        let added = try XCTUnwrap(slider, "the slider wasn't added to the menu")
        XCTAssertEqual(added.accessibilityLabel(), "Volume")
        XCTAssertEqual(added.accessibilityValueDescription(), "55%")

        // Moved, as a drag or VoiceOver's own step does it. Not across a
        // tenth, where the trackpad would tap.
        added.doubleValue = 0.58
        added.sendAction(added.action, to: added.target)
        XCTAssertEqual(added.accessibilityValueDescription(), "58%")
    }
}
