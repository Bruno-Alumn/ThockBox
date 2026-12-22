import XCTest

/// Fails if `text` writes any number in digits other than the ones the
/// Mac's region uses. Where the region writes numbers in its own digits
/// (Arabic, Persian, Hindi), a number put into a text as it is stays in
/// Western digits, beside the formatted ones: "١٢ · 62 wpm".
///
/// In a region with Western digits this can't fail, so these tests are
/// also run under another one:
/// xcrun xctest -XCTest <classes> -AppleLanguages '(ar)' -AppleLocale ar_SA .build/debug/ThockboxTests.xctest
func XCTAssertDigitsOfTheRegion(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
    let own = Set((0...9).map { $0.formatted() })
    let others = text.filter { $0.isNumber && !own.contains(String($0)) }
    XCTAssertTrue(others.isEmpty, "“\(text)” has digits that aren't the region's: \(others)", file: file, line: line)
}
