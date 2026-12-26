import AppKit
import XCTest
@testable import Thockbox

/// Which icon shows for which state: the three menu bar icons, and color or
/// graphite in the Dock. The icons are the only sign of on and off most
/// people ever look at.
final class IconChoiceTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The menu bar shows the icon with sound waves only while keys make a
    /// sound; otherwise the one without, dimmed if the user wants that.
    func testTheMenuBarIconForEachState() {
        XCTAssertTrue(MenuBarIcon.image(playing: true, dimWhenOff: true) === MenuBarIcon.on)
        XCTAssertTrue(MenuBarIcon.image(playing: true, dimWhenOff: false) === MenuBarIcon.on,
                      "never dimmed while playing")
        XCTAssertTrue(MenuBarIcon.image(playing: false, dimWhenOff: true) === MenuBarIcon.offDimmed)
        XCTAssertTrue(MenuBarIcon.image(playing: false, dimWhenOff: false) === MenuBarIcon.off)
    }

    /// With Increase Contrast on in System Settings the off icon is drawn
    /// solid whatever the dimming setting says.
    func testTheMenuBarIconIsNeverDimmedWithIncreaseContrast() {
        XCTAssertTrue(MenuBarIcon.image(playing: false, dimWhenOff: true, moreContrast: true) === MenuBarIcon.off)
        XCTAssertTrue(MenuBarIcon.image(playing: false, dimWhenOff: false, moreContrast: true) === MenuBarIcon.off)
        XCTAssertTrue(MenuBarIcon.image(playing: true, dimWhenOff: true, moreContrast: true) === MenuBarIcon.on)
        XCTAssertTrue(MenuBarIcon.image(playing: false, dimWhenOff: true, moreContrast: false) === MenuBarIcon.offDimmed,
                      "and dimmed as before without it")
    }

    /// How dark each pixel of an icon is drawn, 0 to 1, at twice its size.
    private func ink(_ image: NSImage) throws -> [Double] {
        let side = 36
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return (0..<side * side).map { Double(bitmap.colorAt(x: $0 % side, y: $0 / side)?.alphaComponent ?? 0) }
    }

    /// The three icons as they are drawn: sound waves only on the "on"
    /// icon, the same three keys on all of them, and the dimmed one
    /// fainter. All are template images, which macOS tints for a light or a
    /// dark menu bar, and say on or off to VoiceOver.
    func testTheMenuBarIconsAsDrawn() throws {
        let on = try ink(MenuBarIcon.on), off = try ink(MenuBarIcon.off), dimmed = try ink(MenuBarIcon.offDimmed)
        XCTAssertGreaterThan(off.reduce(0, +), 20, "the keys are drawn")
        XCTAssertGreaterThan(on.reduce(0, +), off.reduce(0, +) * 1.3, "the waves are on the on icon")
        for (a, b) in zip(on, off) {
            XCTAssertGreaterThanOrEqual(a, b - 0.02, "the on icon has everything the off icon has")
        }
        XCTAssertEqual(off.max() ?? 0, 1, accuracy: 0.02, "off is drawn solid")
        XCTAssertEqual(dimmed.max() ?? 0, 0.4, accuracy: 0.03, "dimmed is drawn at 40%")
        for (plain, faint) in zip(off, dimmed) {
            XCTAssertEqual(faint, plain * 0.4, accuracy: 0.03, "the same shape, fainter")
        }
        for icon in [MenuBarIcon.on, MenuBarIcon.off, MenuBarIcon.offDimmed] {
            XCTAssertTrue(icon.isTemplate)
            XCTAssertEqual(icon.size, NSSize(width: 18, height: 18))
        }
        XCTAssertEqual(MenuBarIcon.on.accessibilityDescription, "ThockBox, sounds on")
        XCTAssertEqual(MenuBarIcon.off.accessibilityDescription, "ThockBox, sounds off or muted")
        XCTAssertEqual(MenuBarIcon.offDimmed.accessibilityDescription, "ThockBox, sounds off or muted")
    }

    /// The Dock icon is in color or graphite as chosen, and with
    /// "Graphite while sounds are off" it's in color only while keys make
    /// a sound: not while muted, turned off, or without access.
    @MainActor
    func testTheDockIconForEachStyleAndState() {
        let state = AppState(defaults: defaults)
        state.setAccessibilityTrusted(true)
        func graphite() -> [Bool] {
            [DockIconStyle.color, .graphite, .followsSounds].map {
                state.dockIconStyle = $0
                return DockIcon.wantsGraphite(state)
            }
        }
        XCTAssertTrue(state.status.isPlaying)
        XCTAssertEqual(graphite(), [false, true, false], "playing")
        state.muteWhenLocked = true
        state.setScreenLocked(true)
        XCTAssertEqual(graphite(), [false, true, true], "muted")
        state.enabled = false
        XCTAssertEqual(graphite(), [false, true, true], "turned off")
        state.setAccessibilityTrusted(false)
        XCTAssertEqual(graphite(), [false, true, true], "no access")
    }

    /// Whether sounds are playing is only worked out for the style that
    /// follows it; the other two never ask.
    func testOnlyTheStyleThatFollowsSoundsAsksWhetherTheyPlay() {
        var asked = 0
        func playing(_ answer: Bool) -> Bool {
            asked += 1
            return answer
        }
        XCTAssertFalse(DockIconStyle.color.isGraphite(soundsPlaying: playing(true)))
        XCTAssertFalse(DockIconStyle.color.isGraphite(soundsPlaying: playing(false)))
        XCTAssertTrue(DockIconStyle.graphite.isGraphite(soundsPlaying: playing(true)))
        XCTAssertTrue(DockIconStyle.graphite.isGraphite(soundsPlaying: playing(false)))
        XCTAssertEqual(asked, 0)
        XCTAssertFalse(DockIconStyle.followsSounds.isGraphite(soundsPlaying: playing(true)))
        XCTAssertTrue(DockIconStyle.followsSounds.isGraphite(soundsPlaying: playing(false)))
        XCTAssertEqual(asked, 2)
    }

    /// The two icon choices are saved under these names. Renamed, the
    /// choice everybody made is forgotten at the next update; and a name
    /// that means nothing (from a newer version, or a settings file edited
    /// by hand) falls back to the first choice.
    func testIconChoicesAreSavedByNamesThatStay() {
        XCTAssertEqual(DockIconStyle.allCases.map(\.rawValue), ["color", "graphite", "followsSounds"])
        XCTAssertEqual(IconClickAction.allCases.map(\.rawValue), ["openMenu", "toggleSounds"])
        XCTAssertEqual(DockIconStyle.allCases.map(\.title), ["Color", "Graphite", "Graphite while sounds are off or muted"])
        XCTAssertEqual(IconClickAction.allCases.map(\.title), ["Opens the menu", "Turns sounds on or off"])

        defaults.set("graphite", forKey: "dockIconStyle")
        defaults.set("toggleSounds", forKey: "iconClickAction")
        var state = AppState(defaults: defaults)
        XCTAssertEqual(state.dockIconStyle, .graphite)
        XCTAssertEqual(state.iconClickAction, .toggleSounds)
        state.dockIconStyle = .followsSounds
        state.iconClickAction = .openMenu
        XCTAssertEqual(defaults.string(forKey: "dockIconStyle"), "followsSounds")
        XCTAssertEqual(defaults.string(forKey: "iconClickAction"), "openMenu")

        defaults.set("sepia", forKey: "dockIconStyle")
        defaults.set("doNothing", forKey: "iconClickAction")
        state = AppState(defaults: defaults)
        XCTAssertEqual(state.dockIconStyle, .color)
        XCTAssertEqual(state.iconClickAction, .openMenu)
    }
}
