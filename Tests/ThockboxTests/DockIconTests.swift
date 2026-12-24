import AppKit
import XCTest
@testable import Thockbox

final class DockIconTests: XCTestCase {
    func testStyles() {
        XCTAssertFalse(DockIconStyle.color.isGraphite(soundsPlaying: false))
        XCTAssertTrue(DockIconStyle.graphite.isGraphite(soundsPlaying: true))
        XCTAssertFalse(DockIconStyle.followsSounds.isGraphite(soundsPlaying: true))
        XCTAssertTrue(DockIconStyle.followsSounds.isGraphite(soundsPlaying: false))
    }

    @MainActor
    func testGraphiteHasNoColor() throws {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor(srgbRed: 1, green: 0.475, blue: 0.322, alpha: 1).setFill()
            rect.fill()
            return true
        }
        let gray = try XCTUnwrap(DockIcon.desaturated(image))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(gray.tiffRepresentation)))
        let c = try XCTUnwrap(rep.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
        XCTAssertEqual(c.redComponent, c.greenComponent, accuracy: 0.02)
        XCTAssertEqual(c.greenComponent, c.blueComponent, accuracy: 0.02)
    }

    /// The color icon is the app's own, which macOS draws (Liquid Glass on
    /// macOS 26): nothing is set for it at launch, and leaving graphite
    /// gives it back instead of a picture of it.
    @MainActor
    func testTheAppsOwnIconIsNeverReplacedByACopy() {
        XCTAssertNil(DockIcon.change(wanted: false, shown: false), "color at launch: nothing to set")
        XCTAssertEqual(DockIcon.change(wanted: true, shown: false), true, "graphite is set")
        XCTAssertNil(DockIcon.change(wanted: true, shown: true))
        XCTAssertEqual(DockIcon.change(wanted: false, shown: true), false, "back to the app's own")
    }

    /// The icon macOS hands out holds every size from 16 points up. The
    /// graphite one is made from it at full size, not from the smallest.
    @MainActor
    func testGraphiteIsMadeAtFullSize() throws {
        let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app")
        let gray = try XCTUnwrap(DockIcon.desaturated(icon))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(gray.tiffRepresentation)))
        XCTAssertEqual(rep.pixelsWide, 512)
        XCTAssertEqual(rep.pixelsHigh, 512)
        XCTAssertTrue(gray.representations.allSatisfy { $0 is NSBitmapImageRep },
                      "pixels, not a filter that runs again for every drawing")
        // Something is drawn, and it is gray.
        var opaque = 0
        for (x, y) in [(256, 256), (150, 150), (350, 200), (200, 350), (300, 300)] {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
            opaque += 1
            XCTAssertEqual(c.redComponent, c.greenComponent, accuracy: 0.02)
            XCTAssertEqual(c.greenComponent, c.blueComponent, accuracy: 0.02)
        }
        XCTAssertGreaterThan(opaque, 2, "the icon fills the picture")
    }

    func testTheChoiceSurvivesARelaunch() {
        let suite = TestStore.name()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppState(defaults: defaults).dockIconStyle, .color)
        AppState(defaults: defaults).dockIconStyle = .followsSounds
        XCTAssertEqual(AppState(defaults: defaults).dockIconStyle, .followsSounds)
    }
}
