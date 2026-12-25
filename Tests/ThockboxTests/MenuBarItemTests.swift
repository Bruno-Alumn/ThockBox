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

    override func setUpWithError() throws {
        suite = TestStore.name()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        item = MenuBarItem(state)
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

    func testTheSameLookIsNotPublishedAgain() {
        item.show(item.look)
        XCTAssertEqual(looks, [])
        var other = item.look
        other.playing.toggle()
        item.show(other)
        XCTAssertEqual(looks, [other])
    }
}
