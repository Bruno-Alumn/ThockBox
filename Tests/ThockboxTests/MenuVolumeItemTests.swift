import AppKit
import XCTest
@testable import Thockbox

@MainActor
final class MenuVolumeItemTests: XCTestCase {
    private static let sounds = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Sounds")

    /// A menu open as far as the slider cares, with the slider in it.
    private struct Open {
        let item: MenuVolumeItem
        let state: AppState
        let slider: VolumeSlider
        /// Ends the opening, as the menu closing does.
        let close: () -> Void
    }

    /// Runs the main queue until `done` says so, for a few seconds at most.
    private func wait(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
    }

    /// A slider of its own for each test, on an app that makes no sound:
    /// its engine plays into memory. No sample is left due when the test
    /// ends, and the trackpad isn't tapped.
    private func openMenu() throws -> Open {
        _ = NSApplication.shared
        let suite = TestStore.name()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let state = AppState(defaults: defaults)
        try state.engine.renderInMemory()
        let item = MenuVolumeItem()
        item.previewDelay = 0.05
        item.currentEvent = { nil }
        item.tap = {}
        item.install(state: state)

        // The menu bar menu, as far as the slider cares: it goes under the
        // "Volume" heading, a moment after the menu opens. Quit is the
        // other item the menu is known by.
        let menu = NSMenu()
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        var isOpen = true
        let close = {
            guard isOpen else { return }
            isOpen = false
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        }
        addTeardownBlock { @MainActor [self] in
            close()
            wait { !item.previewIsDue }
            XCTAssertFalse(item.previewIsDue, "a sample was left due")
            defaults.removePersistentDomain(forName: suite)
        }
        // This test's own, not one that another test's app put there.
        var slider: VolumeSlider?
        wait {
            slider = menu.items.lazy.compactMap { $0.view?.subviews.first as? VolumeSlider }
                .first { $0.target === item }
            return slider != nil
        }
        return Open(item: item, state: state, slider: try XCTUnwrap(slider, "the slider wasn't added to the menu"),
                    close: close)
    }

    /// VoiceOver is given the menu's volume as a percentage, and goes on
    /// being given it as the knob moves. With nothing said about its value,
    /// a slider that runs from 0 to 1 gives the number, 0.55.
    func testTheSliderSaysItsValueAsAPercentage() throws {
        let open = try openMenu()
        XCTAssertEqual(open.state.volume, 0.55)
        XCTAssertEqual(open.slider.accessibilityLabel(), "Volume")
        XCTAssertEqual(open.slider.accessibilityValueDescription(), "55%")

        // Moved, as a drag or VoiceOver's own step does it.
        open.slider.doubleValue = 0.58
        open.slider.sendAction(open.slider.action, to: open.slider.target)
        XCTAssertEqual(open.slider.accessibilityValueDescription(), "58%")
    }

    /// VoiceOver moves the knob a step at a time, with no mouse to let go
    /// of it. A sample follows once the steps stop: one for a run of them.
    /// There used to be none, so the level set could only be heard by
    /// closing the menu and typing.
    func testASampleFollowsAStepThatIsNotTheMouses() throws {
        let open = try openMenu()
        let (item, state, slider) = (open.item, open.state, open.slider)

        // As VoiceOver steps it. (What this returns says nothing: it's
        // false though the knob has moved.)
        _ = slider.accessibilityPerformIncrement()
        XCTAssertGreaterThan(slider.floatValue, 0.55, "a step up")
        XCTAssertEqual(state.engine.volume, slider.floatValue, "heard at once")
        XCTAssertEqual(slider.accessibilityValueDescription(), SpokenValue.percent(slider.floatValue))
        XCTAssertEqual(item.previews, 0, "not while it may still be stepped")
        XCTAssertTrue(item.previewIsDue)
        XCTAssertEqual(state.volume, 0.55, "and saved only when the menu closes")
        wait { item.previews > 0 }
        XCTAssertEqual(item.previews, 1)
        XCTAssertFalse(item.previewIsDue)

        // Three steps down, one after another: one sample, after the last.
        for _ in 0..<3 { _ = slider.accessibilityPerformDecrement() }
        XCTAssertLessThan(slider.floatValue, 0.55)
        XCTAssertEqual(item.previews, 1)
        wait { item.previews > 1 }
        XCTAssertEqual(item.previews, 2)
        XCTAssertFalse(item.previewIsDue, "and no more to come")

        // Saved as the menu closes, not before: a change while it's open
        // makes the menu again, which closes it.
        XCTAssertEqual(state.volume, 0.55)
        open.close()
        XCTAssertEqual(state.volume, slider.floatValue)
    }

    /// The same for anything else that isn't a drag: the action sent with
    /// no mouse on the knob, as the arrow keys or a scroll send it,
    /// whatever event the app is on.
    func testASampleFollowsTheKnobMovedAnyOtherWay() throws {
        let open = try openMenu()
        open.item.currentEvent = { .leftMouseUp }
        open.slider.doubleValue = 0.31
        open.slider.sendAction(open.slider.action, to: open.slider.target)
        XCTAssertEqual(open.state.engine.volume, 0.31)
        XCTAssertEqual(open.item.previews, 0)
        wait { open.item.previews > 0 }
        XCTAssertEqual(open.item.previews, 1)
    }

    /// With the mouse it's as it was: nothing while the knob is dragged,
    /// and a sample at once when it's let go.
    func testTheMouseGetsItsSampleWhenItLetsGo() throws {
        let open = try openMenu()
        let (item, slider) = (open.item, open.slider)
        // A step first, so that a sample is due as the mouse takes hold.
        _ = slider.accessibilityPerformIncrement()
        XCTAssertTrue(item.previewIsDue)

        slider.held {
            // Pressed, then dragged: the action is sent each time.
            for (event, value) in [(NSEvent.EventType.leftMouseDown, 0.2), (.leftMouseDragged, 0.3), (.leftMouseDragged, 0.4)] {
                item.currentEvent = { event }
                slider.doubleValue = value
                slider.sendAction(slider.action, to: slider.target)
            }
            XCTAssertEqual(item.previews, 0, "nothing while it's dragged")
            XCTAssertFalse(item.previewIsDue, "nor the sample the step was due, in the middle of the drag")
            XCTAssertEqual(open.state.engine.volume, 0.4, "though it's heard in what's typed")
            // Let go.
            item.currentEvent = { .leftMouseUp }
            slider.sendAction(slider.action, to: slider.target)
            XCTAssertEqual(item.previews, 1, "at once")
            XCTAssertFalse(item.previewIsDue)
        }
        XCTAssertFalse(slider.isDragged)
    }

    /// When a sample plays, by what moved the knob and the event the app
    /// is on.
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

    /// The sample is a key's sound, at the new volume: heard here in what
    /// the engine plays into memory.
    func testTheSampleIsHeard() throws {
        let open = try openMenu()
        let state = open.state
        state.reloadPacks(bundled: Self.sounds, added: FileManager.default.temporaryDirectory
            .appendingPathComponent("MenuVolumeItemTests-no-sets-\(UUID().uuidString)"))
        // Chosen, which loads it.
        state.selectedPackID = "cream"
        try state.engine.start()
        XCTAssertTrue(state.engine.isRunning)
        func heard() throws -> Bool {
            let out = try state.engine.renderSound(frames: 4_800)
            return zip(out.left, out.right).contains { $0.0 != 0 || $0.1 != 0 }
        }
        XCTAssertFalse(try heard(), "silence before")
        _ = open.slider.accessibilityPerformIncrement()
        XCTAssertFalse(try heard(), "and until the steps have stopped")
        wait { open.item.previews > 0 }
        XCTAssertTrue(try heard())
    }

    /// The trackpad taps as the knob crosses a tenth, as in Settings, and
    /// not between.
    func testTheTrackpadTapsAtATenth() throws {
        let open = try openMenu()
        var taps = 0
        open.item.tap = { taps += 1 }
        func move(to value: Double) {
            open.slider.doubleValue = value
            open.slider.sendAction(open.slider.action, to: open.slider.target)
        }
        move(to: 0.58)
        XCTAssertEqual(taps, 0, "from 55% to 58%")
        move(to: 0.62)
        XCTAssertEqual(taps, 1, "past 60%")
        move(to: 0.69)
        XCTAssertEqual(taps, 1)
        move(to: 0.58)
        XCTAssertEqual(taps, 2, "and back")
    }

    /// A press of the mouse on the slider, in a window that's never shown:
    /// while the slider follows it, it says the mouse has hold of it. (How
    /// a made-up press ends is macOS's business and differs between
    /// versions, so only that much is looked at; a release is posted over
    /// and over until the press is done with, so it can't go on for good.)
    func testTheSliderSaysWhenTheMouseHasIt() throws {
        let open = try openMenu()
        let slider = open.slider
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 240, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let held = try XCTUnwrap(slider.superview)
        window.contentView?.addSubview(held)
        defer { held.removeFromSuperview() }

        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            let point = slider.convert(NSPoint(x: slider.bounds.width * 0.8, y: slider.bounds.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // What the slider says each time it sends its action, and a
        // release for the press to end on.
        @MainActor final class Asked: NSObject {
            var answers: [Bool] = []
            var release: NSEvent?
            @objc func slid(_ sender: VolumeSlider) { answers.append(sender.isDragged) }
            @objc func letGo() { release.map { NSApp.postEvent($0, atStart: true) } }
        }
        let asked = Asked()
        asked.release = try mouse(.leftMouseUp)
        let (target, action) = (slider.target, slider.action)
        slider.target = asked
        slider.action = #selector(Asked.slid(_:))
        defer { (slider.target, slider.action) = (target, action) }

        let letGo = Timer(timeInterval: 0.05, target: asked, selector: #selector(Asked.letGo), userInfo: nil, repeats: true)
        RunLoop.current.add(letGo, forMode: .eventTracking)
        RunLoop.current.add(letGo, forMode: .default)
        defer {
            letGo.invalidate()
            NSApp.discardEvents(matching: .leftMouseUp, before: nil)
        }
        asked.letGo()
        XCTAssertFalse(slider.isDragged)
        slider.mouseDown(with: try mouse(.leftMouseDown))
        XCTAssertFalse(slider.isDragged, "let go")
        try XCTSkipIf(asked.answers.isEmpty, "this macOS sends nothing for a made-up press")
        XCTAssertEqual(Set(asked.answers), [true])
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
