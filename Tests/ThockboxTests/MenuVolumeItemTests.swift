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
        // Nothing is heard: a step is followed by a sample.
        try state.engine.renderInMemory()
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

    /// A state that makes no sound, its menu open as far as the slider
    /// cares, and the slider in it. `close` ends the opening.
    private func openMenu() throws -> (state: AppState, slider: NSSlider, close: () -> Void) {
        _ = NSApplication.shared
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        MenuVolumeItem.shared.install(state: state)
        let menu = NSMenu()
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        let close = {
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
            defaults.removePersistentDomain(forName: suite)
        }
        var slider: NSSlider?
        let deadline = Date().addingTimeInterval(2)
        while slider == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            slider = menu.items.lazy.compactMap { $0.view?.subviews.first as? NSSlider }.first
        }
        guard let slider else {
            close()
            throw XCTSkip("the slider wasn't added to the menu")
        }
        return (state, slider, close)
    }

    /// Lets `seconds` pass with the main queue running.
    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// VoiceOver moves the knob a step at a time, with no mouse to let go
    /// of it. A sample follows once the steps stop: one for a run of them.
    /// There used to be none, so the level set could only be heard by
    /// closing the menu and typing.
    func testASampleFollowsAStepThatIsNotTheMouses() throws {
        let (state, slider, close) = try openMenu()
        defer { close() }
        let item = MenuVolumeItem.shared
        let before = item.previews

        // As VoiceOver steps it. (What this returns says nothing: it's
        // false though the knob has moved.)
        _ = slider.accessibilityPerformIncrement()
        XCTAssertGreaterThan(slider.floatValue, 0.55, "a step up")
        XCTAssertEqual(state.engine.volume, slider.floatValue, "heard at once")
        XCTAssertEqual(slider.accessibilityValueDescription(), SpokenValue.percent(slider.floatValue))
        XCTAssertEqual(item.previews, before, "not while it may still be stepped")
        XCTAssertEqual(state.volume, 0.55, "and saved only when the menu closes")
        wait(MenuVolumeItem.previewDelay + 0.2)
        XCTAssertEqual(item.previews, before + 1)

        // Three steps down, quickly: one sample, after the last.
        for _ in 0..<3 {
            _ = slider.accessibilityPerformDecrement()
            wait(0.05)
        }
        XCTAssertLessThan(slider.floatValue, 0.55)
        XCTAssertEqual(item.previews, before + 1)
        wait(MenuVolumeItem.previewDelay + 0.2)
        XCTAssertEqual(item.previews, before + 2)
        wait(MenuVolumeItem.previewDelay + 0.2)
        XCTAssertEqual(item.previews, before + 2, "and no more")
    }

    /// The same for anything else that isn't a drag: the action sent with
    /// no mouse on the knob, as the arrow keys or a scroll send it.
    func testASampleFollowsTheKnobMovedAnyOtherWay() throws {
        let (state, slider, close) = try openMenu()
        defer { close() }
        let before = MenuVolumeItem.shared.previews
        slider.doubleValue = 0.31
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(state.engine.volume, 0.31)
        wait(MenuVolumeItem.previewDelay + 0.2)
        XCTAssertEqual(MenuVolumeItem.shared.previews, before + 1)
    }

    /// With the mouse it's as it was: nothing while the knob is dragged,
    /// and a sample at once when it's let go.
    func testWhenASamplePlays() {
        XCTAssertEqual(MenuVolumeItem.preview(dragged: true, event: .leftMouseDragged), .none)
        XCTAssertEqual(MenuVolumeItem.preview(dragged: true, event: .leftMouseDown), .none)
        XCTAssertEqual(MenuVolumeItem.preview(dragged: true, event: .leftMouseUp), .now)
        XCTAssertEqual(MenuVolumeItem.preview(dragged: true, event: nil), .none)
        // Not dragged: whatever event the app happens to be on, a click
        // that opened the menu among them.
        for event in [NSEvent.EventType.leftMouseUp, .leftMouseDown, .keyDown, .scrollWheel] {
            XCTAssertEqual(MenuVolumeItem.preview(dragged: false, event: event), .soon)
        }
        XCTAssertEqual(MenuVolumeItem.preview(dragged: false, event: nil), .soon)
    }

    /// A press of the mouse on the slider, in a window that's never shown.
    /// The action it sends comes while the slider says the mouse has hold
    /// of it, so nothing plays for it, then or a moment later. (Letting go
    /// can't be played out here: with no button really down, macOS ends
    /// the press without the release that plays the sample.)
    func testNothingPlaysWhileTheMouseHasTheKnob() throws {
        let (state, slider, close) = try openMenu()
        defer { close() }
        let dragged = try XCTUnwrap(slider as? VolumeSlider)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 240, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let held = try XCTUnwrap(slider.superview)
        window.contentView?.addSubview(held)
        defer { held.removeFromSuperview() }

        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let point = slider.convert(NSPoint(x: x, y: slider.bounds.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let before = MenuVolumeItem.shared.previews
        XCTAssertFalse(dragged.isDragged)
        NSApp.postEvent(try mouse(.leftMouseUp, x: slider.bounds.width * 0.8), atStart: false)
        slider.mouseDown(with: try mouse(.leftMouseDown, x: slider.bounds.width * 0.8))
        XCTAssertFalse(dragged.isDragged, "let go")
        XCTAssertGreaterThan(slider.floatValue, 0.7, "the knob went where the mouse was")
        XCTAssertEqual(state.engine.volume, slider.floatValue, "and its action was sent")
        wait(MenuVolumeItem.previewDelay + 0.2)
        XCTAssertEqual(MenuVolumeItem.shared.previews, before, "the mouse's sample is the one for letting go")
    }

    /// The menu is as wide as its longest line, and wider than the slider
    /// asks for whenever there's an app to mute or a count to show. The
    /// slider stayed 184 points wide at the left: on macOS 26, 20 points
    /// from the menu's left edge and 34 from its right.
    func testTheSliderRunsAcrossTheMenuWithTheSameSpaceAtBothEnds() throws {
        _ = NSApplication.shared
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Kept until the end: the slider doesn't hold on to it.
        let state = AppState(defaults: defaults)
        defer { withExtendedLifetime(state) {} }
        try state.engine.renderInMemory()
        MenuVolumeItem.shared.install(state: state)

        let menu = NSMenu()
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        defer { NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu) }
        var view: NSView?
        let deadline = Date().addingTimeInterval(2)
        while view == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            view = menu.items.lazy.compactMap(\.view).first
        }
        let item = try XCTUnwrap(view, "the slider wasn't added to the menu")
        let slider = try XCTUnwrap(item.subviews.first as? NSSlider)

        // What tells the menu to make the view as wide as itself.
        XCTAssertTrue(item.autoresizingMask.contains(.width))
        for width in [MenuVolumeItem.narrowest, 234, 320] {
            item.setFrameSize(NSSize(width: width, height: item.frame.height))
            XCTAssertEqual(slider.frame.minX, MenuVolumeItem.inset, "in a menu \(width) points wide")
            XCTAssertEqual(item.bounds.width - slider.frame.maxX, MenuVolumeItem.inset, "in a menu \(width) points wide")
        }
    }
}
