import AppKit
import XCTest
@testable import Thockbox

final class IconClickTests: XCTestCase {
    func testPlainClickTogglesOnlyWhenChosen() {
        XCTAssertFalse(IconClickAction.openMenu.toggles(with: []))
        XCTAssertTrue(IconClickAction.toggleSounds.toggles(with: []))
    }

    /// The menu stays reachable with Control-click. Option-click is left to
    /// KeyListener, which toggles sounds whatever this setting says.
    func testModifierClicksOpenTheMenu() {
        for flags: NSEvent.ModifierFlags in [.control, .option, .command, .shift] {
            XCTAssertFalse(IconClickAction.toggleSounds.toggles(with: flags), "\(flags)")
        }
        XCTAssertTrue(IconClickAction.toggleSounds.toggles(with: [.capsLock]), "Caps Lock doesn't count")
    }

    func testTheChoiceSurvivesARelaunch() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppState(defaults: defaults).iconClickAction, .openMenu, "the default")
        AppState(defaults: defaults).iconClickAction = .toggleSounds
        XCTAssertEqual(AppState(defaults: defaults).iconClickAction, .toggleSounds)
    }
}

final class IconClickFilterTests: XCTestCase {
    /// With "Turns sounds on or off" and mouse click sounds on, a click on
    /// the icon that turned sounds on played a lone release click: only
    /// the press was kept from the click sounds.
    func testAClickThatTogglesIsKeptWithItsRelease() {
        var filter = IconClickFilter()
        XCTAssertEqual(filter.verdict(press: true, onIcon: true, toggles: true), .toggle)
        XCTAssertEqual(filter.verdict(press: false, onIcon: false, toggles: false), .swallow)
        XCTAssertEqual(filter.verdict(press: false, onIcon: false, toggles: false), .pass, "only that one release")
    }

    /// A click that opens the menu, and clicks anywhere else in ThockBox's
    /// windows, go through untouched.
    func testOtherClicksPass() {
        var filter = IconClickFilter()
        XCTAssertEqual(filter.verdict(press: true, onIcon: true, toggles: false), .pass)
        XCTAssertEqual(filter.verdict(press: false, onIcon: false, toggles: false), .pass)
        XCTAssertEqual(filter.verdict(press: true, onIcon: false, toggles: true), .pass, "not on the icon")
        XCTAssertEqual(filter.verdict(press: false, onIcon: false, toggles: false), .pass)
    }

    /// A release that never arrives mustn't cost a later click its own.
    func testALostReleaseIsForgottenAtTheNextPress() {
        var filter = IconClickFilter()
        XCTAssertEqual(filter.verdict(press: true, onIcon: true, toggles: true), .toggle)
        XCTAssertEqual(filter.verdict(press: true, onIcon: false, toggles: false), .pass)
        XCTAssertEqual(filter.verdict(press: false, onIcon: false, toggles: false), .pass)
    }
}
