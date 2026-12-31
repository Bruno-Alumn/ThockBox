import CoreLocation
import XCTest
@testable import Thockbox

@MainActor
final class PlacesTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = TestStore.name()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private let office = Place(name: "Office", latitude: 51.5, longitude: -0.12)
    private let library = Place(name: "Library", latitude: 51.6, longitude: -0.1)

    private func makeState() -> AppState {
        let state = AppState(defaults: defaults)
        state.watchesPlaces = false
        state.places = [office, library]
        return state
    }

    func testMutesAtAPlaceOnlyWhenTurnedOn() {
        let state = makeState()
        state.setPlaces(inside: [office.id], known: true)
        XCTAssertNil(state.automaticMute, "muting by place is off")
        state.muteByPlace = true
        state.setPlaces(inside: [office.id], known: true)
        XCTAssertEqual(state.automaticMute, .place("Office"))
        state.setPlaces(inside: [], known: true)
        XCTAssertNil(state.automaticMute)
    }

    func testPlayOnlyAtPlacesMutesEverywhereElse() {
        let state = makeState()
        state.muteByPlace = true
        state.playOnlyAtPlaces = true
        state.setPlaces(inside: [], known: true)
        XCTAssertEqual(state.automaticMute, .place(nil))
        state.setPlaces(inside: [library.id], known: true)
        XCTAssertNil(state.automaticMute)
    }

    func testNothingMutesUntilMacOSHasReported() {
        let state = makeState()
        state.muteByPlace = true
        state.playOnlyAtPlaces = true
        state.setPlaces(inside: [], known: false)
        XCTAssertNil(state.automaticMute, "no answer yet, or no Location access")
    }

    func testMutesAtAPlaceBeforeEveryPlaceHasAnAnswer() {
        let state = makeState()
        state.muteByPlace = true
        state.setPlaces(inside: [office.id], known: false)
        XCTAssertEqual(state.automaticMute, .place("Office"), "the library still has no answer")
    }

    func testRenamingAPlaceKeepsPlayAnyway() {
        let state = makeState()
        state.muteByPlace = true
        state.setPlaces(inside: [office.id], known: true)
        state.playAnyway()
        state.places[0].name = "Work"
        XCTAssertNil(state.automaticMute)
    }

    func testNoPlacesNeverMutes() {
        let state = AppState(defaults: defaults)
        state.watchesPlaces = false
        state.muteByPlace = true
        state.playOnlyAtPlaces = true
        state.setPlaces(inside: [], known: true)
        XCTAssertNil(state.automaticMute)
    }

    func testTurningOffForgetsWhereTheMacIs() {
        let state = makeState()
        state.muteByPlace = true
        state.setPlaces(inside: [office.id], known: true)
        state.muteByPlace = false
        XCTAssertNil(state.automaticMute)
        XCTAssertTrue(state.placesInside.isEmpty)
    }

    func testPlayAnywayPlaysThroughAPlace() {
        let state = makeState()
        state.muteByPlace = true
        state.setPlaces(inside: [office.id], known: true)
        state.playAnyway()
        XCTAssertNil(state.automaticMute)
        // Leaving and coming back mutes again.
        state.setPlaces(inside: [], known: true)
        state.setPlaces(inside: [office.id], known: true)
        XCTAssertEqual(state.automaticMute, .place("Office"))
    }

    func testOtherReasonsStillCountAtAPlace() {
        let state = makeState()
        state.readsCalendars = false
        state.muteByPlace = true
        state.muteDuringMeetings = true
        state.setPlaces(inside: [office.id], known: true)
        state.setInCalendarEvent(true)
        XCTAssertEqual(state.automaticMute, .meeting, "a meeting comes first")
        state.setInCalendarEvent(false)
        XCTAssertEqual(state.automaticMute, .place("Office"))
    }

    func testPlacesAreSavedAndRenamesKeepTheirID() {
        let state = makeState()
        state.places[0].name = "Work"
        let reloaded = AppState(defaults: defaults)
        XCTAssertEqual(reloaded.places.map(\.name), ["Work", "Library"])
        XCTAssertEqual(reloaded.places[0].id, office.id)
    }

    /// Location Services off for the whole Mac is its own cause, and the
    /// message names it. Add Current Location used to say "Check that Wi-Fi
    /// is on" when ThockBox had never been asked about location.
    func testAddingAPlaceWithLocationServicesOffSaysSo() throws {
        let state = makeState()
        var message: String?
        state.addCurrentPlace(servicesEnabled: false) { message = $0 }
        let said = try XCTUnwrap(message, "answers at once: there's nothing to wait for")
        XCTAssertTrue(said.contains("Location Services is off for this Mac"), said)
        XCTAssertFalse(said.contains("Wi-Fi"), said)
        XCTAssertEqual(state.places.count, 2, "nothing was added")
    }

    /// Add Current Location tells VoiceOver that it's looking, and then
    /// what it found: the new place by name.
    func testAddingAPlaceIsSpoken() {
        var places = [office, library]
        var said: [String] = [], shown: [String?] = []
        var answer: ((String?) -> Void)?
        PlacesList.add(using: { answer = $0 }, places: { places }, announce: { said.append($0) }) { shown.append($0) }
        XCTAssertEqual(said, ["Finding your location."])
        XCTAssertEqual(shown.count, 0, "still looking")
        places.append(Place(name: "Kitchen Table", latitude: 51.7, longitude: -0.2))
        answer?(nil)
        XCTAssertEqual(said, ["Finding your location.", "Added Kitchen Table."])
        XCTAssertEqual(shown, [nil])

        // The new one is the one that wasn't there, wherever the list has
        // it: first, here.
        said = []
        PlacesList.add(using: { answer = $0 }, places: { places }, announce: { said.append($0) }) { _ in }
        places.insert(Place(name: "Cabin", latitude: 60.1, longitude: 10.2), at: 0)
        answer?(nil)
        XCTAssertEqual(said.last, "Added Cabin.")
    }

    /// What went wrong is spoken as it's shown. An answer that comes at
    /// once, as with Location Services off, isn't said to be looked for.
    func testAPlaceThatCouldNotBeAddedIsSpoken() {
        let state = makeState()
        var said: [String] = [], shown: [String?] = []
        PlacesList.add(using: { state.addCurrentPlace(servicesEnabled: false, $0) }, places: { state.places },
                       announce: { said.append($0) }) { shown.append($0) }
        XCTAssertEqual(said, ["Location Services is off for this Mac. Turn it on in System Settings, "
                              + "Privacy & Security, Location Services, then try again."],
                       "where to go, as a voice can say it: \"›\" is said as its name, or left out")
        XCTAssertEqual(shown, ["Location Services is off for this Mac. Turn it on in System Settings › "
                               + "Privacy & Security › Location Services, then try again."])

        var answer: ((String?) -> Void)?
        said = []
        PlacesList.add(using: { answer = $0 }, places: { state.places }, announce: { said.append($0) }) { _ in }
        answer?("Couldn't find your location. Check that Wi-Fi is on, then try again.")
        XCTAssertEqual(said, ["Finding your location.",
                              "Couldn't find your location. Check that Wi-Fi is on, then try again."],
                       "not \"Added\": the places are as they were")
    }

    /// The place added is the one that wasn't there before, wherever the
    /// list has it, and a place macOS has no name for is still spoken of.
    func testThePlaceAddedIsTheNewOne() {
        XCTAssertEqual(PlacesList.spoken(problem: nil, added: office), "Added Office.")
        XCTAssertEqual(PlacesList.spoken(problem: nil, added: Place(name: "", latitude: 0, longitude: 0)),
                       "Added this place.")
        XCTAssertEqual(PlacesList.spoken(problem: nil, added: nil), "Added this place.")
        XCTAssertEqual(PlacesList.spoken(problem: "No.", added: office), "No.")
        XCTAssertEqual(PlacesList.spoken(problem: "Allow it in System Settings › Privacy & Security › Location Services.",
                                         added: nil),
                       "Allow it in System Settings, Privacy & Security, Location Services.")
    }

    /// A name field writes to its own place wherever that place now is in
    /// the list, and nowhere once the place is removed. Tied to its row, a
    /// write from a field still being edited as its place is removed goes
    /// to the place that moved up, or past the end of the list.
    func testANameFieldWritesOnlyToItsOwnPlace() {
        let state = makeState()
        let officeName = PlacesList.name(of: office.id, in: state)
        let libraryName = PlacesList.name(of: library.id, in: state)
        officeName.wrappedValue = "Work"
        XCTAssertEqual(state.places.map(\.name), ["Work", "Library"])

        state.places.removeAll { $0.id == office.id }
        officeName.wrappedValue = "Work again"
        XCTAssertEqual(state.places.map(\.name), ["Library"], "not the place that moved up into its row")
        XCTAssertEqual(officeName.wrappedValue, "")
        libraryName.wrappedValue = "Reading room"
        XCTAssertEqual(state.places.map(\.name), ["Reading room"], "found in its new row")

        state.places.removeAll()
        libraryName.wrappedValue = "Gone"
        XCTAssertTrue(state.places.isEmpty, "the last row's field has no row to write past")
    }

    /// The one fix after a wake often fails, with Wi-Fi not back yet. It's
    /// tried again until one comes, a few times at most, and says then
    /// where the Mac is.
    func testAFixThatFailsIsTriedAgain() {
        let home = Place(name: "Home", latitude: 40, longitude: -3)
        var inside: Set<UUID>?
        let mac = CLLocationManager()
        let monitor = PlaceMonitor(manager: mac, onChange: { now, _ in inside = now }, onAccess: { _ in })
        // What macOS has to say of the real one stays out of it.
        mac.delegate = nil
        monitor.authorization = { .notDetermined }
        monitor.watch([home])
        monitor.authorization = { .authorizedAlways }
        var asked = 0
        monitor.requestFix = { asked += 1 }
        monitor.fixRetryDelays = [0, 0, 0]
        let fail = { monitor.locationManager(mac, didFailWithError: CLError(.locationUnknown)) }
        let arrive = { (accuracy: Double) in
            monitor.locationManager(mac, didUpdateLocations: [CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 40, longitude: -3), altitude: 0,
                horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date())])
        }
        let settle = { [self] in
            let done = expectation(description: "main queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }

        fail()
        XCTAssertFalse(monitor.willRetryFix, "none was asked for")
        monitor.refresh()
        XCTAssertEqual(asked, 1)
        fail()
        XCTAssertTrue(monitor.willRetryFix)
        settle()
        XCTAssertEqual(asked, 2)
        arrive(5_000)
        settle()
        XCTAssertEqual(asked, 3, "too vague to use is a failure too")
        XCTAssertNil(inside.flatMap { $0.isEmpty ? nil : $0 })
        arrive(30)
        XCTAssertEqual(inside, [home.id])
        XCTAssertFalse(monitor.willRetryFix)
        fail()
        settle()
        XCTAssertEqual(asked, 3, "there's one now")

        monitor.refresh()
        for _ in 0..<6 { fail(); settle() }
        XCTAssertEqual(asked, 7, "the first and three more, and no further")
        monitor.refresh()
        fail()
        monitor.refresh()
        settle()
        XCTAssertEqual(asked, 9, "a wake starts over, without the try that was due")
        monitor.authorization = { .denied }
        fail()
        settle()
        XCTAssertEqual(asked, 9, "not without access")
    }

    func testRegionMatchesThePlace() {
        let region = PlaceMonitor.region(for: office)
        XCTAssertEqual(region.identifier, office.id.uuidString)
        XCTAssertEqual(region.radius, 200)
        XCTAssertTrue(region.notifyOnEntry && region.notifyOnExit)
    }

    private func fix(metersNorth: Double, accuracy: Double) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: office.latitude + metersNorth / 111_000,
                                                      longitude: office.longitude),
                   altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date())
    }

    func testASharpFixSettlesAPlace() {
        XCTAssertEqual(PlaceMonitor.contains(office, fix(metersNorth: 110, accuracy: 40)), true)
        XCTAssertEqual(PlaceMonitor.contains(office, fix(metersNorth: 1000, accuracy: 40)), false)
        // Near the edge a sharp fix still decides.
        XCTAssertEqual(PlaceMonitor.contains(office, fix(metersNorth: 180, accuracy: 40)), true)
        XCTAssertEqual(PlaceMonitor.contains(office, fix(metersNorth: 220, accuracy: 40)), false)
    }

    /// A fix "within 300 m" that lands 250 m away doesn't show the Mac left.
    func testAVagueFixNearAPlaceDecidesNothing() {
        XCTAssertNil(PlaceMonitor.contains(office, fix(metersNorth: 250, accuracy: 300)))
        XCTAssertNil(PlaceMonitor.contains(office, fix(metersNorth: 100, accuracy: 300)))
        // Far enough away, even a vague fix is sure.
        XCTAssertEqual(PlaceMonitor.contains(office, fix(metersNorth: 2000, accuracy: 300)), false)
    }

    func testVagueOrOldFixesAreIgnored() {
        let here = CLLocationCoordinate2D(latitude: 40, longitude: -3)
        func fix(accuracy: Double, age: TimeInterval) -> CLLocation {
            CLLocation(coordinate: here, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1,
                       timestamp: Date(timeIntervalSinceNow: -age))
        }
        XCTAssertTrue(PlaceMonitor.isUsable(fix(accuracy: 65, age: 5)))
        XCTAssertFalse(PlaceMonitor.isUsable(fix(accuracy: 3000, age: 5)))
        XCTAssertFalse(PlaceMonitor.isUsable(fix(accuracy: -1, age: 5)))
        XCTAssertFalse(PlaceMonitor.isUsable(fix(accuracy: 65, age: 600)))
    }

    /// Play Anyway through one app's music holds when another app chimes in.
    func testMediaStaysTheSameReasonWhicheverAppsPlay() {
        XCTAssertTrue(AutomaticMute.media("Spotify").isSame(as: .media(nil)))
        XCTAssertFalse(AutomaticMute.media("Spotify").isSame(as: .call))
    }

    func testStatusNamesThePlace() {
        XCTAssertEqual(PlaybackStatus.muted(.place("Office")).title, "Muted at Office")
        XCTAssertEqual(PlaybackStatus.muted(.place(nil)).title, "Muted away from your places")
    }

    func testPlacesStayOutOfExportedSettings() throws {
        let state = makeState()
        state.muteByPlace = true
        let data = try SettingsTransfer.export(from: defaults)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("muteByPlace"))
        XCTAssertFalse(text.contains("Library"), "coordinates and names aren't exported")
    }
}
