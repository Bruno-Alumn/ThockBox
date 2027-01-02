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
        state.areLocationServicesOn = { false }
        state.addCurrentPlace { message = $0 }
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
        state.areLocationServicesOn = { false }
        PlacesList.add(using: { state.addCurrentPlace($0) }, places: { state.places },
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

    /// What macOS says of access, and how often it was asked for, without
    /// the prompt.
    private final class AskedManager: CLLocationManager {
        var status = CLAuthorizationStatus.notDetermined
        var asked = 0, fixes = 0, states = 0
        override var authorizationStatus: CLAuthorizationStatus { status }
        override var monitoredRegions: Set<CLRegion> { [] }
        private(set) var isUpdating = false
        override func startUpdatingLocation() { isUpdating = true }
        override func stopUpdatingLocation() { isUpdating = false }
        override func requestAlwaysAuthorization() {
            asked += 1
            onAsk?()
        }
        var onAsk: (() -> Void)?
        override func requestLocation() { fixes += 1 }
        override func startMonitoring(for region: CLRegion) {}
        override func stopMonitoring(for region: CLRegion) {}
        override func requestState(for region: CLRegion) { states += 1 }
        // What macOS has to say of the real one stays out of it.
        override var delegate: CLLocationManagerDelegate? {
            get { nil }
            set { said = newValue }
        }
        weak var said: CLLocationManagerDelegate?
        func answer(_ status: CLAuthorizationStatus) {
            self.status = status
            said?.locationManagerDidChangeAuthorization?(self)
        }
    }

    private func makeState(asking mac: AskedManager, servicesOn: @escaping () -> Bool) -> AppState {
        let state = makeState()
        state.watchesPlaces = true
        state.makeLocationManager = { mac }
        state.areLocationServicesOn = servicesOn
        return state
    }

    /// With Location Services off as muting by place is switched on, access
    /// is asked for once it's on, and Settings stops saying it's off.
    func testAccessIsAskedForOnceLocationServicesIsOn() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        var isOn = false
        let state = makeState(asking: mac) { isOn }
        XCTAssertTrue(state.locationServicesOn, "of no interest yet")
        state.muteByPlace = true
        XCTAssertFalse(state.locationServicesOn)
        XCTAssertEqual(mac.asked, 0, "there's no prompt with it off")
        state.refreshOnOpen()
        XCTAssertEqual(mac.asked, 0)

        isOn = true
        state.refreshOnOpen()
        XCTAssertTrue(state.locationServicesOn)
        XCTAssertEqual(mac.asked, 1)
        state.refreshOnOpen()
        mac.answer(.notDetermined)
        XCTAssertEqual(mac.asked, 1, "once, until it's answered")
        mac.answer(.authorizedAlways)
        XCTAssertEqual(state.locationAccess, .granted)
        XCTAssertEqual(mac.asked, 1)
        XCTAssertEqual(mac.fixes, 1, "and the Mac is looked for")
    }

    /// Off, macOS can say access is refused, and only a moment after it's
    /// on that it was never decided.
    func testAccessIsAskedForWhenMacOSSaysLateThatItsUndecided() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .denied
        var isOn = false
        let state = makeState(asking: mac) { isOn }
        state.muteByPlace = true
        isOn = true
        state.refreshLocationServices()
        XCTAssertTrue(state.locationServicesOn)
        XCTAssertEqual(mac.asked, 0, "still said to be refused")
        mac.answer(.notDetermined)
        XCTAssertEqual(mac.asked, 1)

        // Turned off and on with ThockBox in the background: macOS's word
        // about access is enough.
        isOn = false
        mac.answer(.denied)
        XCTAssertFalse(state.locationServicesOn)
        isOn = true
        mac.answer(.notDetermined)
        XCTAssertTrue(state.locationServicesOn)
        XCTAssertEqual(mac.asked, 2)
        mac.answer(.denied)
        state.refreshOnOpen()
        XCTAssertEqual(mac.asked, 2, "a no is a no")
    }

    /// Location Services off and on with access given: the Mac is looked
    /// for once, whether macOS says so or Settings sees it first.
    func testTheMacIsLookedForOnceAsLocationServicesComesBack() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        var isOn = true
        let state = makeState(asking: mac) { isOn }
        state.muteByPlace = true
        XCTAssertEqual(mac.fixes, 1)
        XCTAssertEqual(mac.states, 2)
        isOn = false
        mac.answer(.denied)
        XCTAssertFalse(state.locationServicesOn)
        isOn = true
        mac.answer(.authorizedAlways)
        XCTAssertTrue(state.locationServicesOn)
        XCTAssertEqual(mac.fixes, 2, "once, not twice")
        XCTAssertEqual(mac.states, 4, "and each place asked about once")

        // Every place has its answer, and only Settings saw it go off.
        let here = CLLocation(latitude: office.latitude, longitude: office.longitude)
        mac.said?.locationManager?(mac, didUpdateLocations: [CLLocation(
            coordinate: here.coordinate, altitude: 0, horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Date())])
        XCTAssertTrue(state.placesKnown)
        isOn = false
        state.refreshOnOpen()
        isOn = true
        mac.answer(.authorizedAlways)
        XCTAssertEqual(mac.fixes, 3, "it may have moved meanwhile")
        XCTAssertEqual(mac.states, 4)
        isOn = false
        state.refreshOnOpen()
        isOn = true
        state.refreshOnOpen()
        XCTAssertEqual(mac.fixes, 4)
        mac.answer(.authorizedAlways)
        XCTAssertEqual(mac.fixes, 4, "nothing is left over for the next answer")
    }

    /// With Location Services off no place can be added, which the line
    /// under the toggle says, and goes once it's on. A click said it again
    /// below, and that stayed.
    func testNoPlaceIsAddedWithLocationServicesOff() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        var isOn = true
        let state = makeState(asking: mac) { isOn }
        state.muteByPlace = true
        XCTAssertNil(PlacesList.obstacle(in: state))

        // Turned off behind Settings' back: the click finds out.
        isOn = false
        var message: String?
        state.addCurrentPlace { message = $0 }
        let problem = try XCTUnwrap(message)
        XCTAssertFalse(state.locationServicesOn)
        XCTAssertTrue(problem.contains("Location Services is off"), problem)
        XCTAssertNil(state.placeProblem, "said under the toggle")
        XCTAssertFalse(state.isAddingPlace)
        XCTAssertEqual(PlacesList.obstacle(in: state), "Turn on Location Services first")

        isOn = true
        state.refreshOnOpen()
        XCTAssertNil(PlacesList.obstacle(in: state))
        mac.answer(.denied)
        XCTAssertEqual(PlacesList.obstacle(in: state), "Allow ThockBox to use your location first")
        mac.answer(.authorizedAlways)
        state.places = (0..<20).map { Place(name: "\($0)", latitude: Double($0), longitude: 0) }
        XCTAssertEqual(PlacesList.obstacle(in: state), "macOS watches at most 20 places")
    }

    /// What went wrong stays until the next try, or until the page is left,
    /// and goes once the line under the toggle says something else.
    func testAStaleProblemGoes() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        var isOn = true
        let state = makeState(asking: mac) { isOn }
        state.muteByPlace = true
        let fail = {
            state.addCurrentPlace { _ in }
            XCTAssertTrue(state.isAddingPlace)
            XCTAssertNil(state.placeProblem, "the last one's is gone")
            mac.said?.locationManager?(mac, didFailWithError: CLError(.network))
            XCTAssertFalse(state.isAddingPlace)
            XCTAssertEqual(state.placeProblem, "Couldn't find your location. Check that Wi-Fi is on, then try again.")
        }
        fail()
        fail()
        isOn = false
        state.refreshOnOpen()
        XCTAssertNil(state.placeProblem)
        isOn = true
        state.refreshOnOpen()
        XCTAssertNil(state.placeProblem, "nor does it come back")
        fail()
        mac.answer(.denied)
        XCTAssertNil(state.placeProblem)
        mac.answer(.authorizedAlways)
        fail()
        state.muteByPlace = false
        state.muteByPlace = true
        XCTAssertNil(state.placeProblem, "switched off and on")
        fail()
        state.placeProblemSeen()
        XCTAssertNil(state.placeProblem)
    }

    /// A search that fails with Settings closed is told of as it's opened,
    /// unless that's long after.
    func testAProblemFromLongAgoIsForgotten() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        let state = makeState(asking: mac) { true }
        state.muteByPlace = true
        state.addCurrentPlace { _ in }
        state.placeProblemSeen()
        XCTAssertTrue(state.isAddingPlace, "closing Settings doesn't end the search")
        mac.said?.locationManager?(mac, didFailWithError: CLError(.network))
        state.refreshSettingsOnOpen()
        XCTAssertNotNil(state.placeProblem, "opened soon after")
        state.forgetOldPlaceProblem(now: Date().addingTimeInterval(590))
        XCTAssertNotNil(state.placeProblem)
        state.forgetOldPlaceProblem(now: Date().addingTimeInterval(610))
        XCTAssertNil(state.placeProblem)
    }

    /// The menu closes as it opens when something it follows changes then,
    /// so only Settings forgets the problem.
    func testOnlySettingsForgetsAnOldProblem() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        let state = makeState(asking: mac) { true }
        state.muteByPlace = true
        state.addCurrentPlace { _ in }
        mac.said?.locationManager?(mac, didFailWithError: CLError(.network))
        state.placeProblemSince = Date().addingTimeInterval(-700)
        state.refreshOnOpen()
        XCTAssertNotNil(state.placeProblem, "the menu opened")
        state.refreshSettingsOnOpen()
        XCTAssertNil(state.placeProblem)
    }

    func testAProblemFromBeforeTheClockWasSetBackIsForgotten() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        let state = makeState(asking: mac) { true }
        state.muteByPlace = true
        state.addCurrentPlace { _ in }
        mac.said?.locationManager?(mac, didFailWithError: CLError(.network))
        state.forgetOldPlaceProblem(now: Date().addingTimeInterval(-3600))
        XCTAssertNil(state.placeProblem)
    }

    /// Location Services turned off while the Mac is looked for: macOS
    /// says access is refused then, and VoiceOver was told to allow it.
    func testLocationServicesTurnedOffDuringASearchSaysSo() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        var isOn = true
        let state = makeState(asking: mac) { isOn }
        state.muteByPlace = true
        var said: [String] = []
        let add = {
            said = []
            PlacesList.add(using: { state.addCurrentPlace($0) }, places: { state.places },
                           announce: { said.append($0) }) { _ in }
        }
        let off = "Location Services is off for this Mac. Turn it on in System Settings, "
            + "Privacy & Security, Location Services, then try again."
        // By the report of access, by the search failing first, and by
        // Settings seeing it with the prompt still out.
        add()
        isOn = false
        mac.answer(.denied)
        XCTAssertEqual(said, ["Finding your location.", off])

        isOn = true
        mac.answer(.authorizedAlways)
        add()
        isOn = false
        mac.said?.locationManager?(mac, didFailWithError: CLError(.denied))
        XCTAssertEqual(said, ["Finding your location.", off])
        XCTAssertNil(state.placeProblem)

        isOn = true
        mac.answer(.notDetermined)
        add()
        XCTAssertTrue(state.isAddingPlace)
        isOn = false
        state.refreshOnOpen()
        XCTAssertEqual(said, ["Finding your location.", off])
        XCTAssertFalse(state.isAddingPlace)

        // Refused with it on is still said to be that.
        isOn = true
        mac.answer(.authorizedAlways)
        add()
        mac.answer(.denied)
        XCTAssertEqual(said, ["Finding your location.", "ThockBox can't use your location. Allow it in "
                              + "System Settings, Privacy & Security, Location Services."])
    }

    /// One search at a time, whichever page Settings shows meanwhile, and
    /// none that goes on with location switched off.
    func testAPlaceIsAddedOnceAndOnlyWhileWanted() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        let mac = AskedManager()
        mac.status = .authorizedAlways
        let state = makeState(asking: mac) { true }
        var name: ((String?) -> Void)?
        state.nameOfLocation = { name = $1 }
        state.muteByPlace = true
        let fix = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 40, longitude: -3), altitude: 0,
                             horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Date())
        var answers = 0
        state.addCurrentPlace { _ in answers += 1 }
        state.addCurrentPlace { _ in XCTFail("the first is still looking") }
        mac.said?.locationManager?(mac, didUpdateLocations: [fix])
        XCTAssertTrue(state.isAddingPlace, "without a name yet")
        state.addCurrentPlace { _ in XCTFail("and still is") }
        try XCTUnwrap(name)("Home")
        XCTAssertEqual(state.places.map(\.name), ["Office", "Library", "Home"])
        XCTAssertEqual(answers, 1)
        XCTAssertFalse(state.isAddingPlace)

        state.addCurrentPlace { _ in answers += 1 }
        mac.said?.locationManager?(mac, didUpdateLocations: [fix])
        state.muteByPlace = false
        XCTAssertFalse(state.isAddingPlace)
        try XCTUnwrap(name)("Too late")
        XCTAssertEqual(state.places.count, 3)
        XCTAssertEqual(answers, 1)

        state.muteByPlace = true
        state.addCurrentPlace { _ in XCTFail("called off") }
        XCTAssertTrue(mac.isUpdating)
        state.muteByPlace = false
        XCTAssertFalse(mac.isUpdating, "called off before it was found")
        state.muteByPlace = true
        state.addCurrentPlace { _ in answers += 1 }
        mac.said?.locationManager?(mac, didUpdateLocations: [fix])
        try XCTUnwrap(name)(nil)
        XCTAssertEqual(state.places.last?.name, "Place 4", "macOS has no name for it")
        XCTAssertEqual(answers, 2)
    }

    /// No try is left waiting once Location Services is off, whether for
    /// where the Mac is or for a place macOS couldn't watch.
    func testNothingIsTriedWithLocationServicesOff() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        monitor.watch([office])
        monitor.locationManager(mac, didFailWithError: CLError(.network))
        monitor.watchFailed(office.id, isRefusal: false)
        XCTAssertTrue(monitor.willRetryFix)
        XCTAssertTrue(monitor.willWatchAgain)
        monitor.servicesTurnedOff()
        XCTAssertFalse(monitor.willRetryFix)
        XCTAssertFalse(monitor.willWatchAgain)

        // Nor by a search that ends as it's turned off.
        monitor.refresh()
        var answers = 0
        monitor.currentLocation { location in
            XCTAssertNil(location)
            answers += 1
        }
        monitor.servicesTurnedOff()
        XCTAssertEqual(answers, 1)
        XCTAssertFalse(monitor.willRetryFix)

        mac.started = []
        monitor.servicesTurnedOn()
        XCTAssertEqual(mac.started, [office.id.uuidString], "the place has its try as it's back")
    }

    /// An answer that comes while access is still being asked for is the
    /// one that counts, and looks for the Mac once.
    func testAnAnswerThereAndThenLooksOnce() throws {
        try XCTSkipUnless(PlaceMonitor.isAvailable)
        for bySettings in [true, false] {
            let mac = AskedManager()
            var isOn = false
            let state = makeState(asking: mac) { isOn }
            state.muteByPlace = true
            mac.onAsk = { mac.answer(.authorizedAlways) }
            isOn = true
            if bySettings { state.refreshOnOpen() } else { mac.answer(.notDetermined) }
            XCTAssertEqual(state.locationAccess, .granted)
            XCTAssertEqual(mac.asked, 1)
            XCTAssertEqual(mac.fixes, 1, "by Settings: \(bySettings)")
            XCTAssertEqual(mac.states, 2)
            mac.answer(.authorizedAlways)
            XCTAssertEqual(mac.fixes, 2, "its places asked about anew, as before")
        }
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

    /// When macOS reports `.unknown` for a place (or monitoring fails), the
    /// place is cleared from `inside` so ThockBox never stays stuck muted.
    func testUnknownRegionStateClearsStaleInsidePlace() {
        let office = Place(name: "Office", latitude: 40, longitude: -3)
        var inside: Set<UUID> = []
        var known = false
        let mac = QuietManager()
        let monitor = PlaceMonitor(manager: mac, onChange: { now, all in
            inside = now
            known = all
        }, onAccess: { _ in })
        mac.delegate = nil
        monitor.authorization = { .authorizedAlways }
        monitor.watch([office])

        let region = PlaceMonitor.region(for: office)
        monitor.locationManager(mac, didDetermineState: .inside, for: region)
        XCTAssertEqual(inside, [office.id])
        XCTAssertTrue(known)

        monitor.locationManager(mac, didDetermineState: .unknown, for: region)
        XCTAssertTrue(inside.isEmpty, "unknown state clears stale inside place")
        XCTAssertFalse(known)
    }

    /// A place a location fix put the Mac in stays so when macOS can't
    /// watch it, until a fix or macOS says the Mac has left.
    func testAFixOutlastsAPlaceThatCantBeWatched() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        func fix(latitude: Double) {
            monitor.locationManager(mac, didUpdateLocations: [CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: office.longitude), altitude: 0,
                horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Date())])
        }
        let region = PlaceMonitor.region(for: office)
        monitor.watch([office])
        for left in [{ fix(latitude: self.office.latitude + 1) },
                     { monitor.locationManager(mac, didExitRegion: region) }] {
            fix(latitude: office.latitude)
            fail(office, monitor, mac)
            monitor.locationManager(mac, didDetermineState: .unknown, for: region)
            XCTAssertEqual(monitor.inside, [office.id])
            left()
            XCTAssertEqual(monitor.inside, [])

            // What the earlier fix said is over.
            monitor.locationManager(mac, didEnterRegion: region)
            fail(office, monitor, mac)
            XCTAssertEqual(monitor.inside, [])
        }
        // It's still looked for at the next try.
        fix(latitude: office.latitude)
        fail(office, monitor, mac)
        var asked = 0
        monitor.requestFix = { asked += 1 }
        monitor.locationManagerDidChangeAuthorization(mac)
        XCTAssertEqual(asked, 1)
        monitor.authorization = { .denied }
        monitor.locationManagerDidChangeAuthorization(mac)
        XCTAssertEqual(monitor.inside, [])
    }

    /// A location manager that only notes what it's asked to watch.
    private final class QuietManager: CLLocationManager {
        var started: [String] = []
        var onStart: ((CLRegion) -> Void)?
        var states: [String] = []
        override var monitoredRegions: Set<CLRegion> { [] }
        override func startMonitoring(for region: CLRegion) {
            started.append(region.identifier)
            onStart?(region)
        }
        override func stopMonitoring(for region: CLRegion) {}
        override func requestState(for region: CLRegion) { states.append(region.identifier) }
        override func startUpdatingLocation() {}
        override func stopUpdatingLocation() {}
        override func requestLocation() {}
    }

    private func quietMonitor(_ mac: QuietManager) -> PlaceMonitor {
        let monitor = PlaceMonitor(manager: mac, onChange: { _, _ in }, onAccess: { _ in })
        mac.delegate = nil
        monitor.authorization = { .authorizedAlways }
        return monitor
    }

    /// No try is left waiting once there's nothing to look for: not in a
    /// sleep, not without places, and not without access.
    func testNoFixIsTriedAgainOnceItsNoUse() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        var asked = 0
        monitor.requestFix = { asked += 1 }
        let fail = { (code: CLError.Code) in monitor.locationManager(mac, didFailWithError: CLError(code)) }
        monitor.watch([office])
        XCTAssertEqual(asked, 1)
        fail(.locationUnknown)
        XCTAssertTrue(monitor.willRetryFix)

        monitor.macWillSleep()
        XCTAssertFalse(monitor.willRetryFix, "asleep")
        monitor.macWoke()
        XCTAssertEqual(asked, 2)
        monitor.macWillSleep()
        fail(.locationUnknown)
        XCTAssertFalse(monitor.willRetryFix, "one that failed as the Mac went to sleep")

        monitor.macWoke()
        fail(.locationUnknown)
        XCTAssertTrue(monitor.willRetryFix)
        monitor.watch([])
        XCTAssertFalse(monitor.willRetryFix, "no places")

        monitor.watch([library])
        fail(.denied)
        XCTAssertFalse(monitor.willRetryFix, "Location Services is off")
        monitor.macWoke()
        fail(.locationUnknown)
        XCTAssertTrue(monitor.willRetryFix, "the next wake looks again")
        monitor.authorization = { .denied }
        monitor.locationManagerDidChangeAuthorization(mac)
        XCTAssertFalse(monitor.willRetryFix, "access was taken back")
    }

    /// Places macOS can't watch are tried again together, later and later,
    /// and at once when the Mac wakes or access is given.
    func testPlacesThatCantBeWatchedAreTriedAgainLessAndLess() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        XCTAssertEqual(monitor.watchRetryDelays, monitor.watchRetryDelays.sorted())
        monitor.watchRetryDelays = [0, 0, 3600]
        let fail = { (place: Place) in
            monitor.locationManager(mac, monitoringDidFailFor: PlaceMonitor.region(for: place),
                                    withError: CLError(.regionMonitoringFailure))
        }
        let settle = { [self] in
            let done = expectation(description: "main queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        monitor.watch([office, library])
        mac.started = []
        fail(office); fail(office); fail(library)
        settle()
        XCTAssertEqual(mac.started, [office, library].map(\.id.uuidString), "one try for both, however often it's said")
        XCTAssertFalse(monitor.willWatchAgain)
        fail(office)
        settle()
        XCTAssertFalse(monitor.willWatchAgain)
        mac.started = []
        fail(office)
        settle()
        XCTAssertEqual(mac.started, [], "much later by now")
        XCTAssertTrue(monitor.willWatchAgain)

        monitor.macWillSleep()
        XCTAssertFalse(monitor.willWatchAgain, "asleep")
        var asked = 0
        monitor.requestFix = { asked += 1 }
        fail(library)
        settle()
        XCTAssertFalse(monitor.willWatchAgain, "nor for one that fails during the sleep")
        XCTAssertEqual(mac.started, [])
        monitor.refresh()
        XCTAssertEqual(asked, 0, "and the Mac isn't looked for")
        monitor.macWoke()
        XCTAssertEqual(mac.started, [office, library].map(\.id.uuidString), "at once after a wake")
        XCTAssertEqual(asked, 1, "with one look for where it is")
        mac.started = []
        fail(office)
        settle()
        XCTAssertTrue(mac.started.contains(office.id.uuidString), "and soon again if that fails")

        monitor.authorization = { .denied }
        fail(office)
        XCTAssertFalse(monitor.willWatchAgain, "not without access")
        mac.started = []
        monitor.authorization = { .authorizedAlways }
        monitor.locationManagerDidChangeAuthorization(mac)
        XCTAssertTrue(mac.started.contains(office.id.uuidString), "given again")

        monitor.watchRetryDelays = [3600]
        fail(library)
        XCTAssertTrue(monitor.willWatchAgain)
        monitor.watch([office])
        XCTAssertFalse(monitor.willWatchAgain, "the one that failed is gone")
        fail(office)
        XCTAssertTrue(monitor.willWatchAgain)
        monitor.watch([])
        XCTAssertFalse(monitor.willWatchAgain, "no places")
    }

    /// Refused, as with Location Services off, a place isn't tried again
    /// until the Mac wakes or access changes. And a failure long after the
    /// last try that held starts from the first wait.
    func testARefusedPlaceWaitsAndALaterFailureStartsOver() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        monitor.watch([office])
        for code in [CLError.Code.regionMonitoringDenied, .denied] {
            mac.started = []
            monitor.locationManager(mac, monitoringDidFailFor: PlaceMonitor.region(for: office), withError: CLError(code))
            XCTAssertFalse(monitor.willWatchAgain)
            monitor.macWoke()
            XCTAssertEqual(mac.started, [office.id.uuidString])
        }

        monitor.watchRetryDelays = [0, 3600]
        let settle = { [self] in
            let done = expectation(description: "main queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        monitor.watchFailed(office.id, isRefusal: false)
        settle()
        XCTAssertFalse(monitor.willWatchAgain, "tried")
        monitor.watchFailed(office.id, isRefusal: false, now: Date().addingTimeInterval(4000))
        settle()
        XCTAssertFalse(monitor.willWatchAgain, "the first wait again")
        monitor.watchFailed(office.id, isRefusal: false)
        settle()
        XCTAssertTrue(monitor.willWatchAgain, "the second")
    }

    private func fail(_ place: Place, _ monitor: PlaceMonitor, _ mac: QuietManager,
                      code: CLError.Code = .regionMonitoringFailure) {
        monitor.locationManager(mac, monitoringDidFailFor: PlaceMonitor.region(for: place), withError: CLError(code))
    }

    /// Renaming or adding a place leaves one that couldn't be watched to
    /// its own try.
    func testEditingPlacesLeavesAFailedOneToItsTry() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        var asked = 0
        monitor.requestFix = { asked += 1 }
        monitor.watch([office])
        fail(office, monitor, mac)
        XCTAssertTrue(monitor.willWatchAgain)
        mac.started = []
        asked = 0
        var renamed = office
        renamed.name = "Work"
        monitor.watch([renamed])
        XCTAssertEqual(mac.started, [])
        XCTAssertEqual(asked, 0)
        monitor.watch([renamed, library])
        XCTAssertEqual(mac.started, [library.id.uuidString], "only the new one")
        XCTAssertTrue(monitor.willWatchAgain, "and the try is still to come")

        fail(office, monitor, mac, code: .regionMonitoringDenied)
        mac.started = []
        monitor.watch([office, library])
        XCTAssertEqual(mac.started, [], "refused, it waits as well")
        monitor.macWoke()
        XCTAssertEqual(mac.started, [office.id.uuidString])
    }

    /// Location Services turned off while a try is waiting: it isn't made.
    func testARefusalCallsOffTheTryThatWasWaiting() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        for code in [CLError.Code.regionMonitoringDenied, .denied] {
            monitor.watch([office, library])
            fail(office, monitor, mac)
            XCTAssertTrue(monitor.willWatchAgain)
            fail(library, monitor, mac, code: code)
            XCTAssertFalse(monitor.willWatchAgain)
            mac.started = []
            monitor.macWoke()
            XCTAssertEqual(mac.started, [office, library].map(\.id.uuidString), "both after a wake")
        }
    }

    /// A try called off because its place was removed doesn't make the next
    /// place that fails wait longer.
    func testARemovedPlaceDoesntLengthenTheNextWait() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        monitor.watchRetryDelays = [0, 3600]
        monitor.watch([office, library])
        fail(office, monitor, mac)
        monitor.watch([library])
        XCTAssertFalse(monitor.willWatchAgain)
        fail(library, monitor, mac)
        let done = expectation(description: "main queue")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertFalse(monitor.willWatchAgain, "the first wait, which is over")
    }

    /// Nor does one removed after a refusal called its try off.
    func testPlacesRemovedAfterARefusalDontLengthenTheNextWait() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        monitor.watchRetryDelays = [0, 3600]
        monitor.watch([office])
        fail(office, monitor, mac)
        fail(office, monitor, mac, code: .regionMonitoringDenied)
        monitor.watch([library])
        fail(library, monitor, mac)
        let done = expectation(description: "main queue")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertFalse(monitor.willWatchAgain, "the first wait, which is over")
    }

    /// A new place that fails as it's first tried isn't asked about as
    /// well; the Mac is still looked for, which can settle it.
    func testAPlaceThatFailsAtOnceIsntAskedAbout() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        var asked = 0
        monitor.requestFix = { asked += 1 }
        mac.onStart = { [self] region in
            if region.identifier == office.id.uuidString { fail(office, monitor, mac) }
        }
        monitor.watch([office, library])
        XCTAssertEqual(mac.states, [library.id.uuidString])
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(monitor.willWatchAgain)
    }

    /// A place that fails again while it's being tried is tried later.
    func testAFailureDuringATryIsNotMissed() {
        let mac = QuietManager()
        let monitor = quietMonitor(mac)
        monitor.watch([office])
        fail(office, monitor, mac)
        mac.onStart = { [self] _ in fail(office, monitor, mac) }
        mac.started = []
        monitor.macWoke()
        XCTAssertEqual(mac.started, [office.id.uuidString], "once")
        XCTAssertTrue(monitor.willWatchAgain)
        mac.onStart = nil
        monitor.macWoke()
        XCTAssertEqual(mac.started.count, 2, "still known to need one")
        XCTAssertFalse(monitor.willWatchAgain)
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
