import XCTest
@testable import Thockbox

/// The charts' bars against what's behind them. A shape has to stand out
/// from its background by 3 to 1 to be made out (WCAG 1.4.11).
final class ChartColorTests: XCTestCase {
    private let white = Paint(red: 1, green: 1, blue: 1)
    private let black = Paint(red: 0, green: 0, blue: 0)
    /// A window's own gray in the light look, darker than a form's rows.
    private let lightWindow = Paint(red: 0.925, green: 0.925, blue: 0.925)
    /// A form's rows in the dark look, at their lightest.
    private let darkRow = Paint(red: 0.196, green: 0.196, blue: 0.196)

    func testContrastIsWorkedOutAsTheGuidelinesDo() {
        XCTAssertEqual(white.contrast(with: black), 21, accuracy: 0.001)
        XCTAssertEqual(black.contrast(with: white), 21, accuracy: 0.001, "either way round")
        XCTAssertEqual(white.contrast(with: white), 1, accuracy: 0.001)
        // #767676 on white: the gray the guidelines give as just 4.5 to 1.
        let gray = Paint(red: 118 / 255, green: 118 / 255, blue: 118 / 255)
        XCTAssertEqual(gray.contrast(with: white), 4.54, accuracy: 0.01)
        XCTAssertEqual(Paint(red: 1, green: 0, blue: 0).luminance, 0.2126, accuracy: 0.0001)
    }

    /// With Increase Contrast on, on a light background, the bars are a
    /// darker coral: past 4.5 to 1 on a form's white rows and on anything
    /// as dark as the window around them.
    func testTheBarsStandOutWithIncreaseContrast() {
        let bars = Paint.bars(moreContrast: true, dark: false)
        XCTAssertEqual(bars, .deepCoral)
        XCTAssertGreaterThanOrEqual(bars.contrast(with: white), 4.5)
        XCTAssertGreaterThanOrEqual(bars.contrast(with: lightWindow), 4.5)
        // Still a coral: red most, then green, then blue, as the logo's.
        XCTAssertGreaterThan(bars.red, bars.green)
        XCTAssertGreaterThan(bars.green, bars.blue)
    }

    /// On a dark background coral stands out as it is, with the setting or
    /// without: darker there would be harder to see, not easier.
    func testOnADarkBackgroundTheBarsStayCoral() {
        XCTAssertEqual(Paint.bars(moreContrast: true, dark: true), .coral)
        XCTAssertEqual(Paint.bars(moreContrast: false, dark: true), .coral)
        XCTAssertGreaterThanOrEqual(Paint.coral.contrast(with: darkRow), 4.5)
        XCTAssertLessThan(Paint.deepCoral.contrast(with: darkRow), 3, "what darker would come to")
    }

    /// Without the setting the bars are the logo's coral, as they were. On
    /// white that's 2.6 to 1, under what a shape should have: known, and
    /// left, since any other color there changes how ThockBox looks for
    /// everyone.
    func testWithoutTheSettingTheBarsAreTheLogosCoral() {
        XCTAssertEqual(Paint.bars(moreContrast: false, dark: false), .coral)
        XCTAssertEqual(Paint.coral, Paint(red: 1, green: 0.475, blue: 0.322))
        XCTAssertEqual(Paint.coral.contrast(with: white), 2.59, accuracy: 0.02)
    }
}
