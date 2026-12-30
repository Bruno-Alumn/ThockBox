import SwiftUI
import XCTest
@testable import Thockbox

/// The app icon in Settings and Welcome is pressed like a key. How it
/// shows that depends on Reduce Motion.
final class IconPressTests: XCTestCase {
    func testItSinksAndComesBackOverAMoment() {
        let down = IconPress(pressed: true, reduceMotion: false)
        XCTAssertEqual(down.scale, 0.92)
        XCTAssertEqual(down.opacity, 1)
        XCTAssertEqual(down.animation, .easeOut(duration: 0.08))
        let up = IconPress(pressed: false, reduceMotion: false)
        XCTAssertEqual(up.scale, 1)
        XCTAssertEqual(up.opacity, 1)
        XCTAssertEqual(up.animation, .easeOut(duration: 0.08), "back the way it went")
    }

    /// Nothing changes size or place, and nothing is animated: the press
    /// still shows, as a dimmer icon.
    func testWithReduceMotionNothingMoves() {
        let down = IconPress(pressed: true, reduceMotion: true)
        XCTAssertEqual(down.scale, 1)
        XCTAssertNil(down.animation)
        XCTAssertLessThan(down.opacity, 1, "a press still shows")
        XCTAssertGreaterThan(down.opacity, 0.5, "and the icon stays plain to see")
        let up = IconPress(pressed: false, reduceMotion: true)
        XCTAssertEqual(up, IconPress(pressed: false, reduceMotion: false).still, "at rest it's the icon as it is")
    }
}

private extension IconPress {
    /// The same look with nothing animated.
    var still: IconPress {
        var copy = self
        copy.animation = nil
        return copy
    }
}
