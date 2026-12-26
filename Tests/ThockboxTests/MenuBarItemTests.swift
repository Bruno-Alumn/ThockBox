import Combine
import XCTest
@testable import Thockbox

/// The menu bar item is made again only when what it shows changes. Each
/// time it's made, macOS draws it again along with the copies it keeps of
/// it, which took about 8 ms at every switch to another app while the
/// scene watched the app's whole state.
final class MenuBarItemTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var state: AppState!
    private var item: MenuBarItem!
    private var looks: [MenuBarLook] = []
    private var watch: AnyCancellable?
    /// Stands in for macOS saying that a display setting changed, and for
    /// the setting: nothing here reads or changes this Mac's own.
    private var displayOptions = NotificationCenter()
    private var moreContrast = false
    private var askedForContrast = 0

    override func setUpWithError() throws {
        suite = TestStore.name()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        displayOptions = NotificationCenter()
        moreContrast = false
        askedForContrast = 0
        item = MenuBarItem(state, displayOptions: displayOptions) { [unowned self] in
            askedForContrast += 1
            return moreContrast
        }
        looks = []
        // Every look published from here on (not the one it starts with).
        watch = item.$look.dropFirst().sink { [unowned self] in looks.append($0) }
    }

    override func tearDown() {
        watch = nil
        item = nil
        state = nil
        defaults.removePersistentDomain(forName: suite)
    }

    /// Lets the item look at the state again: it does so on the main queue,
    /// a moment after each change.
    private func settle() {
        let settled = expectation(description: "the main queue has run")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 2)
    }

    func testItStartsWithWhatTheStateSays() {
        XCTAssertEqual(item.look, MenuBarLook(isShown: true, playing: true, dimWhenOff: true,
                                              count: false, speed: false))
    }

    /// The change that comes most often, and shows nothing new.
    func testAnotherAppInFrontLeavesTheItemAlone() {
        for (id, name) in [("com.apple.Safari", "Safari"), ("com.apple.finder", "Finder"),
                           ("com.apple.Terminal", "Terminal"), ("com.apple.Safari", "Safari")] {
            state.setFrontApp(id: id, name: name)
            settle()
        }
        XCTAssertEqual(looks, [], "nothing it shows has changed")
    }

    func testOtherSettingsLeaveTheItemAlone() {
        state.volume = 0.3
        state.mouseClicks = true
        state.selectedPackID = "oreo"
        settle()
        XCTAssertEqual(looks, [])
    }

    func testTurningSoundsOffAndOnChangesTheIcon() {
        state.enabled = false
        settle()
        XCTAssertEqual(looks.map(\.playing), [false])
        state.enabled = true
        settle()
        XCTAssertEqual(looks.map(\.playing), [false, true])
    }

    /// An app on the muted list comes to the front: the icon goes off with
    /// the sound, and comes back with it.
    func testAMutedAppInFrontChangesTheIcon() {
        state.setMuted(true, appID: "com.apple.Terminal")
        state.setFrontApp(id: "com.apple.Terminal", name: "Terminal")
        settle()
        XCTAssertEqual(looks.map(\.playing), [false])
        state.setFrontApp(id: "com.apple.Safari", name: "Safari")
        settle()
        XCTAssertEqual(looks.map(\.playing), [false, true])
    }

    func testHidingTheIconTakesTheItemAway() {
        state.showMenuBarIcon = false
        settle()
        XCTAssertEqual(looks.map(\.isShown), [false])
        XCTAssertFalse(item.look.isShown)
    }

    func testTheIconsOwnSettingsChangeIt() {
        state.dimIconWhenOff = false
        settle()
        state.showKeystrokesInMenuBar = true
        settle()
        state.showSpeedInMenuBar = true
        settle()
        XCTAssertEqual(looks.map(\.dimWhenOff), [false, false, false])
        XCTAssertEqual(looks.map(\.count), [false, true, true])
        XCTAssertEqual(looks.map(\.speed), [false, false, true])
    }

    /// Several changes that came together are one new look, not one each.
    func testChangesThatCancelOutAreNotShown() {
        state.enabled = false
        state.enabled = true
        settle()
        XCTAssertEqual(looks, [], "it's playing, as it was when last looked at")
    }

    /// Increase Contrast turned on while the app runs: the icon is drawn
    /// again, solid, and faint again once it's off.
    func testIncreaseContrastChangesTheIcon() {
        XCTAssertFalse(item.look.moreContrast)
        moreContrast = true
        displayOptions.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle()
        XCTAssertEqual(looks.map(\.moreContrast), [true])
        // Another display setting changed, Reduce Motion say: nothing new.
        displayOptions.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle()
        XCTAssertEqual(looks.map(\.moreContrast), [true])
        moreContrast = false
        displayOptions.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle()
        XCTAssertEqual(looks.map(\.moreContrast), [true, false])
    }

    /// What the item draws for a look: with sounds off and dimming on, the
    /// faint icon, and the solid one with Increase Contrast.
    func testTheIconDrawnForALook() {
        var look = MenuBarLook(isShown: true, playing: false, dimWhenOff: true, count: false, speed: false)
        XCTAssertTrue(look.icon === MenuBarIcon.offDimmed)
        look.moreContrast = true
        XCTAssertTrue(look.icon === MenuBarIcon.off)
        look.playing = true
        XCTAssertTrue(look.icon === MenuBarIcon.on)
        look.moreContrast = false
        look.playing = false
        look.dimWhenOff = false
        XCTAssertTrue(look.icon === MenuBarIcon.off)
    }

    /// An item made while Increase Contrast is on starts that way.
    func testItStartsWithIncreaseContrastIfItIsOn() {
        let other = MenuBarItem(state, displayOptions: displayOptions) { true }
        XCTAssertTrue(other.look.moreContrast)
    }

    /// The setting is asked for at the start and when macOS says a display
    /// setting changed, and kept in between: not at every change to the
    /// app's state, the app in front among them, nor while the icon is drawn.
    func testIncreaseContrastIsKeptBetweenChanges() {
        XCTAssertEqual(askedForContrast, 1, "once, at the start")
        moreContrast = true
        displayOptions.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle()
        XCTAssertEqual(askedForContrast, 2)
        state.setFrontApp(id: "com.apple.Safari", name: "Safari")
        state.enabled = false
        settle()
        state.dimIconWhenOff = false
        settle()
        XCTAssertEqual(askedForContrast, 2, "the state changed, the setting didn't")
        XCTAssertEqual(looks.map(\.moreContrast), [true, true, true], "and it's still what was last heard")
        XCTAssertEqual(looks.map(\.playing), [true, false, false])
    }

    func testTheSameLookIsNotPublishedAgain() {
        item.show(item.look)
        XCTAssertEqual(looks, [])
        var other = item.look
        other.playing.toggle()
        item.show(other)
        XCTAssertEqual(looks, [other])
    }
}
