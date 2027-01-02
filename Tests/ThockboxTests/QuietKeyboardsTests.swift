import IOKit.hid
import XCTest
@testable import Thockbox

/// Staying quiet while a keyboard that was picked is connected.
final class QuietKeyboardsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The keyboards at a desk, to plug in and out.
    private final class Desk {
        var keyboards: Set<String> = []
        private(set) var looks = 0
        func list() -> Set<String> {
            looks += 1
            return keyboards
        }
    }

    private func makeState(at desk: Desk) -> AppState {
        let state = AppState(defaults: defaults)
        state.watchesKeyboards = false
        state.listKeyboards = desk.list
        return state
    }

    func testQuietWhileAPickedKeyboardIsConnected() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2", "USB Receiver"]
        let state = makeState(at: desk)
        state.keyboardsChanged()
        XCTAssertNil(state.automaticMute, "connected, but none was picked")
        XCTAssertEqual(desk.looks, 0, "and nobody looked")

        state.quietKeyboards = ["Keychron K2"]
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"), "as soon as it's picked")
        desk.keyboards = ["USB Receiver"]
        state.keyboardsChanged()
        XCTAssertNil(state.automaticMute, "unplugged")
        desk.keyboards = ["USB Receiver", "Keychron K2"]
        state.keyboardsChanged()
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"), "back at the desk")
        state.quietKeyboards = []
        XCTAssertNil(state.automaticMute, "no longer picked")
    }

    /// macOS says what comes and goes, and is asked to only while a
    /// keyboard is picked.
    func testItWatchesOnlyWhileAKeyboardIsPicked() {
        let desk = Desk(), state = makeState(at: desk)
        state.watchesKeyboards = true
        XCTAssertNil(state.keyboardMonitor)
        state.quietKeyboards = ["Keychron K2"]
        let monitor = state.keyboardMonitor
        XCTAssertNotNil(monitor)
        desk.keyboards = ["Keychron K2"]
        monitor?.onChange()
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"))
        state.quietKeyboards.insert("Ergodox")
        XCTAssertTrue(state.keyboardMonitor === monitor, "one is enough")
        state.quietKeyboards = []
        XCTAssertNil(state.keyboardMonitor)
    }

    /// Two picked ones at once: the status names one that's really there,
    /// in the same case-insensitive order the menu uses.
    func testTheStatusNamesAConnectedOne() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2", "hhkb"]
        let state = makeState(at: desk)
        state.quietKeyboards = ["Keychron K2", "hhkb", "Ergodox"]
        XCTAssertEqual(state.automaticMute, .keyboard("hhkb"))
        desk.keyboards = ["Keychron K2"]
        state.keyboardsChanged()
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"))
    }

    /// Play Anyway lasts until it's unplugged, whatever else is plugged in,
    /// and unchecking then re-picking the keyboard mutes again.
    func testPlayAnywayLastsUntilItsUnplugged() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2"]
        let state = makeState(at: desk)
        state.quietKeyboards = ["Keychron K2", "HHKB-Hybrid"]
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        desk.keyboards.insert("HHKB-Hybrid")
        state.keyboardsChanged()
        XCTAssertNil(state.automaticMute, "a second one doesn't undo it")
        desk.keyboards = []
        state.keyboardsChanged()
        desk.keyboards = ["Keychron K2"]
        state.keyboardsChanged()
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"), "the next time it's connected")

        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        state.quietKeyboards = []
        state.quietKeyboards = ["Keychron K2"]
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"), "re-picked after unchecking")
    }

    /// Waking up re-checks what's connected in case a keyboard left while
    /// the Mac was asleep.
    func testWakingUpRechecksConnectedKeyboards() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2"]
        let state = makeState(at: desk)
        state.quietKeyboards = ["Keychron K2"]
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"))
        desk.keyboards = []
        state.macWoke()
        XCTAssertNil(state.automaticMute, "unplugged while asleep")
    }

    /// A call is what the status says, then the keyboard.
    func testOtherReasonsStillCount() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2"]
        let state = makeState(at: desk)
        state.quietKeyboards = ["Keychron K2"]
        state.watchesAudioActivity = false
        state.muteDuringCalls = true
        state.setMicrophoneInUse(true)
        XCTAssertEqual(state.automaticMute, .call)
        desk.keyboards = []
        state.keyboardsChanged()
        XCTAssertEqual(state.automaticMute, .call)
        desk.keyboards = ["Keychron K2"]
        state.keyboardsChanged()
        state.setMicrophoneInUse(false)
        XCTAssertEqual(state.automaticMute, .keyboard("Keychron K2"))
    }

    func testThePickIsSaved() {
        let desk = Desk()
        desk.keyboards = ["Keychron K2"]
        makeState(at: desk).quietKeyboards = ["Keychron K2", "Ergodox"]
        let relaunched = makeState(at: desk)
        XCTAssertEqual(relaunched.quietKeyboards, ["Keychron K2", "Ergodox"])
        relaunched.watchKeyboards()  // as starting up does
        XCTAssertEqual(relaunched.automaticMute, .keyboard("Keychron K2"))
    }

    // MARK: - What macOS says is connected

    private func name(_ properties: [String: Any]) -> String? {
        ConnectedKeyboards.name { properties[$0] }
    }

    /// What the I/O Registry has for each, as read on a MacBook Pro with
    /// Karabiner, and for a keyboard on a cable and on Bluetooth.
    func testTheMacsOwnAndVirtualKeyboardsAreLeftOut() {
        XCTAssertNil(name([kIOHIDProductKey: "Apple Internal Keyboard / Trackpad", kIOHIDTransportKey: "SPI",
                           kIOHIDBuiltInKey: true]))
        XCTAssertNil(name([kIOHIDProductKey: "Apple Internal Keyboard / Trackpad", kIOHIDTransportKey: "FIFO",
                           kIOHIDBuiltInKey: 1 as NSNumber]), "a number, as its header has it")
        XCTAssertNil(name([kIOHIDProductKey: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0"]), "connected to nothing")
        XCTAssertNil(name([kIOHIDProductKey: "A Remapper's Keyboard", kIOHIDTransportKey: "Virtual"]))
        XCTAssertNil(name([kIOHIDProductKey: "Nameless", kIOHIDTransportKey: "   "]), "blank transport")
        XCTAssertEqual(name([kIOHIDProductKey: "Keychron K2", kIOHIDTransportKey: "USB"]), "Keychron K2")
        XCTAssertEqual(name([kIOHIDProductKey: "Magic Keyboard", kIOHIDTransportKey: "Bluetooth",
                             kIOHIDBuiltInKey: false]), "Magic Keyboard")
    }

    /// Cheap ones leave their name out, or pad it with spaces or newlines.
    func testAKeyboardWithoutANameIsCalledAfterItsConnection() {
        XCTAssertEqual(name([kIOHIDProductKey: " USB  Keyboard \n\t Pro ", kIOHIDTransportKey: "USB"]), "USB Keyboard Pro")
        XCTAssertEqual(name([kIOHIDProductKey: "  ", kIOHIDTransportKey: "USB"]), "USB Keyboard")
        XCTAssertEqual(name([kIOHIDTransportKey: "Bluetooth"]), "Bluetooth Keyboard")
    }

    /// Asks the Mac that runs the tests, which changes nothing there. What's
    /// connected is its own business, but its own keyboard isn't listed.
    func testAskingMacOS() {
        let names = ConnectedKeyboards.names()
        print("QuietKeyboardsTests: connected here: \(names.sorted())")
        XCTAssertFalse(names.contains { $0.hasPrefix("Apple Internal Keyboard") || $0.isEmpty }, "\(names)")
        var monitor: ConnectedKeyboards? = ConnectedKeyboards {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNotNil(monitor)
        monitor = nil
    }

    /// A disk in memory comes and goes in place of a keyboard, which can't
    /// be plugged in on cue: macOS tells of both in the same way, each time,
    /// and no more once nobody asks. On GitHub's Macs, where the disk shows
    /// up on nobody's desktop.
    func testMacOSSaysWhatComesAndGoes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true", "someone may be using this Mac")
        func hdiutil(_ arguments: String...) throws -> String {
            let tool = Process(), output = Pipe()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            tool.arguments = arguments
            tool.standardOutput = output
            try tool.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            tool.waitUntilExit()
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var changes = 0
        func waitForMore(than before: Int) {
            let end = Date().addingTimeInterval(20)
            while changes <= before, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        var monitor: ConnectedKeyboards? = ConnectedKeyboards(IOServiceMatching("IOMedia")) { changes += 1 }
        XCTAssertNotNil(monitor)
        XCTAssertEqual(changes, 0, "what's there already isn't a change")
        for round in 1...2 {
            let before = changes
            let disk = try hdiutil("attach", "-nomount", "ram://2048")
            XCTAssertTrue(disk.hasPrefix("/dev/disk"), disk)
            waitForMore(than: before)
            XCTAssertGreaterThan(changes, before, "came, round \(round)")
            let there = changes
            _ = try hdiutil("detach", disk)
            waitForMore(than: there)
            XCTAssertGreaterThan(changes, there, "went, round \(round)")
        }
        monitor = nil
        let last = changes
        let disk = try hdiutil("attach", "-nomount", "ram://2048")
        _ = try hdiutil("detach", disk)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(changes, last, "released")
    }

    // MARK: - The row in Settings

    func testTheMenuListsConnectedAndPickedOnes() {
        let listed = QuietKeyboards.listed(connected: ["USB Receiver", "hhkb"], picked: ["Keychron K2", "hhkb"])
        XCTAssertEqual(listed.map(\.name), ["hhkb", "Keychron K2", "USB Receiver"])
        XCTAssertEqual(listed.map(\.label), ["hhkb", "Keychron K2 (Not Connected)", "USB Receiver"])
        XCTAssertTrue(QuietKeyboards.listed(connected: [], picked: []).isEmpty)
    }

    func testTheLabelSaysWhatsPicked() {
        XCTAssertEqual(QuietKeyboards.summary([]), "None")
        XCTAssertEqual(QuietKeyboards.summary(["Keychron K2"]), "Keychron K2")
        XCTAssertEqual(QuietKeyboards.summary(["a", "b"], locale: Locale(identifier: "de_DE")), "2 keyboards")
        XCTAssertEqual(QuietKeyboards.summary(["a", "b"], locale: Locale(identifier: "en@numbers=arab")), "٢ keyboards")
    }
}
