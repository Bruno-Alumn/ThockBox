import XCTest
@testable import Thockbox

final class SliderDetentsTests: XCTestCase {
    private func crossed(_ old: Double, _ new: Double, _ range: ClosedRange<Double> = 0...1, step: Double = 0.1) -> Bool {
        SliderDetents.crossed(from: old, to: new, in: range, step: step)
    }

    func testVolumeTapsEveryTenPercent() {
        XCTAssertTrue(crossed(0.48, 0.52), "passes 50%")
        XCTAssertFalse(crossed(0.51, 0.55), "between notches")
        XCTAssertTrue(crossed(0.55, 0.62))
        XCTAssertTrue(crossed(0.62, 0.58), "moving down too")
    }

    /// Stopping on a notch and then moving on is one tap, whichever way.
    /// Going down it was two, and some notches were missed going up: 70%
    /// made from a Float is a hair below seven tenths.
    func testEachNotchTapsOnce() {
        for notch in stride(from: Float(10), through: 90, by: 10) {
            let on = Double(notch / 100)
            XCTAssertTrue(crossed(on - 0.05, on), "up to \(notch)%")
            XCTAssertFalse(crossed(on, on + 0.05), "on from \(notch)%")
            XCTAssertTrue(crossed(on + 0.05, on), "down to \(notch)%")
            XCTAssertFalse(crossed(on, on - 0.05), "further down from \(notch)%")
        }
        XCTAssertTrue(crossed(0.1, 0, -1...1, step: 1))
        XCTAssertFalse(crossed(0, -0.1, -1...1, step: 1), "a tone leaving the middle")
    }

    func testTheEndsTap() {
        XCTAssertTrue(crossed(0.05, 0))
        XCTAssertTrue(crossed(0.97, 1))
        XCTAssertFalse(crossed(1, 1), "no movement, no tap")
    }

    /// Tone sliders have one notch, at the middle.
    func testToneTapsAtTheCenter() {
        XCTAssertTrue(crossed(-0.1, 0.1, -1...1, step: 1))
        XCTAssertTrue(crossed(-0.1, 0, -1...1, step: 1), "landing on it")
        XCTAssertFalse(crossed(0.2, 0.5, -1...1, step: 1))
    }

    func testAToneSettlesInTheMiddle() {
        XCTAssertEqual(letGo(0.6, 0.04), 0)
        XCTAssertEqual(letGo(-1, -0.04), 0)
        XCTAssertEqual(letGo(0.6, 0.06), 0.06)
        XCTAssertEqual(letGo(0, 0.02), 0.02, "on its way out")
        XCTAssertEqual(letGo(0, 0.6, 0.02), 0, "out and back")
    }

    /// How far away it was before Reset Tone, or before it was last let go
    /// of, doesn't count.
    func testAToneSettlesOnlyForTheMoveItsIn() {
        var middle = ToneMiddle()
        middle.moved(from: 0, to: 0.5)
        middle.moved(from: 0, to: 0.03)
        XCTAssertEqual(middle.letGo(at: 0.03), 0.03, "put back by something else in between")

        middle.moved(from: 0.03, to: 0.5)
        middle.moved(from: 0.5, to: 0.02)
        XCTAssertEqual(middle.letGo(at: 0.02), 0)
        middle.moved(from: 0, to: 0.02)
        XCTAssertEqual(middle.letGo(at: 0.02), 0.02, "let go of in between")

        middle.moved(from: 0.02, to: 0.5)
        middle.moved(from: 0.5, to: 0)
        middle.putBack()
        middle.moved(from: 0, to: 0.03)
        XCTAssertEqual(middle.letGo(at: 0.03), 0.03, "reset from 0 to 0")
    }

    /// A slider moved through each of `places`, then let go of.
    private func letGo(_ places: Float...) -> Float {
        var middle = ToneMiddle()
        for (old, new) in zip(places, places.dropFirst()) { middle.moved(from: old, to: new) }
        return middle.letGo(at: places.last!)
    }
}
