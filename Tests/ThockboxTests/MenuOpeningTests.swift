import AppKit
import XCTest
@testable import Thockbox

/// The slider, the day's count and the graying of "Turn Off For" are added
/// to the menu bar menu as it opens. They hear every menu in the app open.
@MainActor
final class MenuOpeningTests: XCTestCase {
    private static var state: AppState?

    override func setUp() async throws {
        guard Self.state == nil else { return }
        let state = AppState(defaults: try XCTUnwrap(UserDefaults(suiteName: TestStore.name())))
        Self.state = state
        MenuStatsItem.shared.install(state: state)
        MenuVolumeItem.shared.install(state: state)
    }

    /// The menu bar menu, as SwiftUI builds it from MenuView.
    private func menuBarMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Off", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sounds On", action: nil, keyEquivalent: "")
        let turnOff = menu.addItem(withTitle: "Turn Off For", action: nil, keyEquivalent: "")
        turnOff.submenu = submenu(["15 Minutes", "1 Hour"], enabled: false)
        menu.addItem(withTitle: MenuVolumeItem.heading, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: nil, keyEquivalent: ",")
        menu.addItem(withTitle: MenuView.quitTitle, action: nil, keyEquivalent: "q")
        return menu
    }

    private func submenu(_ titles: [String], enabled: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for title in titles {
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = enabled
        }
        return menu
    }

    /// The Switch set pop-up in Settings › Sound, for someone with a set of
    /// their own named "Volume".
    private func switchSetPopUp() -> NSMenu {
        submenu(["Cream", "Oil King", MenuVolumeItem.heading], enabled: true)
    }

    /// Opens `menu` as far as the observers can tell, lets what they put
    /// off happen (the slider is added a moment later), and closes it.
    private func open(_ menu: NSMenu) {
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    }

    func testTheMenuBarMenuGetsItsItems() throws {
        let menu = menuBarMenu()
        XCTAssertTrue(MenuOpening.isMenuBarMenu(menu))
        open(menu)
        let titles = menu.items.map(\.title)
        XCTAssertEqual(titles.firstIndex { $0.hasPrefix("Today:") }, 1, "the day's count, under the status")
        let heading = try XCTUnwrap(titles.firstIndex(of: MenuVolumeItem.heading))
        XCTAssertTrue(menu.items[heading + 1].view?.subviews.first is NSSlider, "the slider, under its heading")
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "Turn Off For")).isEnabled, "nothing in it can be chosen")
    }

    /// A switch set named "Volume" made the Switch set pop-up in Settings
    /// look like the menu bar menu, which is found by an item with that
    /// title: the slider and the day's count were put in among the sets.
    func testASetNamedVolumeDoesNotMakeAPopUpTheMenuBarMenu() {
        let popUp = switchSetPopUp()
        XCTAssertFalse(MenuOpening.isMenuBarMenu(popUp))
        open(popUp)
        XCTAssertEqual(popUp.items.map(\.title), ["Cream", "Oil King", MenuVolumeItem.heading])
    }

    /// While Settings is open the app has a menu bar of its own, and it
    /// was treated like the menu bar menu: a menu whose commands were all
    /// unavailable when it was last looked at was grayed out, and stayed
    /// so, since a grayed menu can't be opened to be looked at again.
    func testTheAppsOwnMenusAreNeverGrayedOut() throws {
        let main = NSMenu()
        main.autoenablesItems = false
        for title in ["File", "View"] {
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu =
                submenu(["Close", "Enter Full Screen"], enabled: false)
        }
        open(main)
        XCTAssertTrue(try XCTUnwrap(main.item(withTitle: "File")).isEnabled)
        XCTAssertTrue(try XCTUnwrap(main.item(withTitle: "View")).isEnabled)
    }
}
