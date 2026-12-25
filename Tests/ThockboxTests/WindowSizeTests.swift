import AppKit
import SwiftUI
import XCTest
@testable import Thockbox

/// The Welcome and What's New windows are as large as what's in them.
@MainActor
final class WindowSizeTests: XCTestCase {
    /// What a window that takes its size from `view` is asked to be. In a
    /// window, though one that's never shown: SwiftUI rounds to the pixels
    /// of the window's screen, which on a Retina display are half points.
    private func size<Content: View>(of view: Content) -> NSSize {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        return host.view.fittingSize
    }

    private func assertWholePoints(_ size: NSSize, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(size.height, 100, what, file: file, line: line)
        XCTAssertEqual(size.width, size.width.rounded(), "\(what): \(size.width) points wide", file: file, line: line)
        XCTAssertEqual(size.height, size.height.rounded(), "\(what): \(size.height) points high", file: file, line: line)
    }

    /// Lines of text and controls add up to half points: 2.3.0's notes
    /// came to 542.5 points high. A window is a whole number of them, so
    /// it can be 542 or 543 and never what was asked for. Built with the
    /// current macOS SDK, the window then switched between the two until
    /// macOS stopped ThockBox, each time What's New opened.
    func testWhatsNewAsksForAWholeNumberOfPoints() throws {
        SharedAppState.isolate()
        let line = "ThockBox can install its updates by itself, once nobody has used the Mac for a while. "
        for count in 1...8 {
            let items = (1...count).map { String(repeating: line, count: 1 + $0 % 3) + "**Bold** and `code`." }
            assertWholePoints(size(of: WhatsNewView(notes: WhatsNew(version: "9.9.9", items: items)) {}),
                              "\(count) notes")
        }
    }

    /// And for what every release really said.
    func testEveryReleasesNotesAskForAWholeNumberOfPoints() throws {
        SharedAppState.isolate()
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md")
        let changelog = try String(contentsOf: url, encoding: .utf8)
        let versions = changelog.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("## ") && $0.dropFirst(3).first?.isNumber == true }
            .map { String($0.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
        // Not every heading has notes under it: 1.0.0 is a paragraph.
        let notes = versions.compactMap { WhatsNew.parse(changelog: changelog, version: $0) }
        XCTAssertGreaterThan(notes.count, 10)
        for notes in notes {
            assertWholePoints(size(of: WhatsNewView(notes: notes) {}), "the notes of \(notes.version)")
        }
    }

    /// The welcome window changes as it's used: access is allowed, and the
    /// button to open System Settings becomes a check mark.
    func testTheWelcomeWindowAsksForAWholeNumberOfPoints() throws {
        SharedAppState.isolate()
        assertWholePoints(size(of: WelcomeView(state: AppState.shared) {}), "the welcome window")
    }

    func testSizesAreRoundedUpSoNothingIsCutOff() {
        let rounded = size(of: WholePoints { Color.clear.frame(width: 120.25, height: 200.5) })
        XCTAssertEqual(rounded, NSSize(width: 121, height: 201))
        let whole = size(of: WholePoints { Color.clear.frame(width: 120, height: 200) })
        XCTAssertEqual(whole, NSSize(width: 120, height: 200))
    }
}
