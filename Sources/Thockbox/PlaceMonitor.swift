import CoreLocation

/// A place the user saved, for muting by location.
struct Place: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    let latitude: Double
    let longitude: Double
    /// Meters. Wide enough for a Mac's Wi-Fi-based location.
    var radius: Double = 200
}

/// Reports which saved places the Mac is at, using macOS's own region
/// monitoring: the system watches the places and wakes ThockBox only when
/// the Mac arrives or leaves, so it never polls or keeps location running.
/// A Mac has no low-power location hardware, so those arrivals can be late
/// or missed while it sleeps in a bag; a location fix at launch and after
/// each wake settles where it is.
/// It exists only while muting by place is on (with no places yet too, so
/// one can be added), and asks for Location access when that is turned on.
final class PlaceMonitor: NSObject, CLLocationManagerDelegate {
    enum Access { case unknown, granted, denied }

    static var isAvailable: Bool {
        CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    }

    private let manager: CLLocationManager
    private var places: [Place] = []
    /// Places the Mac is inside, by ID, as far as macOS has said so far.
    private(set) var inside: Set<UUID> = []
    /// Those of them a location fix put the Mac in. That macOS can't watch a
    /// place says nothing against it: each failed try played sounds there.
    private var insideByFix: Set<UUID> = []
    /// Whether macOS has reported on every place yet; until then nothing
    /// mutes, so a slow answer never silences keys by mistake.
    private var reported: Set<UUID> = []
    private let onChange: (Set<UUID>, Bool) -> Void
    private let onAccess: (Access) -> Void
    private var pendingLocation: ((CLLocation?) -> Void)?
    /// The location fix being waited for, so an old timeout can't end a newer one.
    private var locationRequest: UUID?
    /// Places whose state was asked for and not answered yet.
    private var asked: Set<UUID> = []

    init(manager: CLLocationManager = CLLocationManager(),
         onChange: @escaping (_ inside: Set<UUID>, _ known: Bool) -> Void, onAccess: @escaping (Access) -> Void) {
        self.manager = manager
        self.onChange = onChange
        self.onAccess = onAccess
        super.init()
        manager.delegate = self
    }

    deinit {
        fixRetry?.cancel()
        watchRetry?.cancel()
        // Switched off while it was looking, to add a place.
        manager.stopUpdatingLocation()
        for region in manager.monitoredRegions { manager.stopMonitoring(for: region) }
    }

    /// Whether Location Services is on for the whole Mac.
    static var servicesEnabled: Bool { CLLocationManager.locationServicesEnabled() }

    static func access(_ status: CLAuthorizationStatus) -> Access {
        switch status {
        case .authorizedAlways, .authorized: .granted
        case .denied, .restricted: .denied
        default: .unknown
        }
    }

    var access: Access { Self.access(authorization()) }

    /// What macOS allows, and asking it for one fix. Tests replace them.
    lazy var authorization: () -> CLAuthorizationStatus = { [manager] in manager.authorizationStatus }
    lazy var requestFix: () -> Void = { [manager] in manager.requestLocation() }

    /// Watches these places (at most 20, macOS's limit for one app).
    func watch(_ places: [Place]) { watch(places, again: false) }

    /// `again` is whether to have another try at those macOS couldn't watch,
    /// and `looks` whether to look for the Mac with every place answered.
    private func watch(_ places: [Place], again: Bool, looks: Bool = false) {
        self.places = Array(places.prefix(20))
        let ids = Set(self.places.map(\.id.uuidString))
        for region in manager.monitoredRegions where !ids.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        inside = inside.filter { id in self.places.contains { $0.id == id } }
        insideByFix.formIntersection(inside)
        reported = reported.filter { id in self.places.contains { $0.id == id } }
        let hadUnwatched = !unwatched.isEmpty
        unwatched = unwatched.filter { id in self.places.contains { $0.id == id } }
        // Nothing to look for, or not allowed to: no try is left waiting.
        if self.places.isEmpty || access != .granted { forgetFix() }
        // How often places that are gone failed says nothing of the next.
        if hadUnwatched, unwatched.isEmpty { watchFailures = 0 }
        if unwatched.isEmpty || access != .granted { forgetWatchRetry() }
        guard access == .granted else { report(); return }
        if askForStates(again: again) || looks { refresh() }
        report()
    }

    /// Asks for every place without an answer, and says whether there was
    /// one. Those macOS couldn't watch wait for their own try.
    @discardableResult
    private func askForStates(again: Bool) -> Bool {
        var started: Set<UUID> = []
        if again {
            forgetWatchRetry()
            started = unwatched
            // Before they're tried, so one that fails there and then counts.
            unwatched = []
            asked.subtract(started)
            for place in places where started.contains(place.id) {
                let region = Self.region(for: place)
                manager.stopMonitoring(for: region)
                manager.startMonitoring(for: region)
            }
        }
        // macOS keeps watching an app's regions across launches, so a place
        // can be watched already and still have no state in this run: ask
        // for every place without an answer (once), not only new ones.
        // Renaming a place changes nothing here.
        let watched = Set(manager.monitoredRegions.map(\.identifier))
        var askedSome = false
        for place in places
        where !reported.contains(place.id) && !asked.contains(place.id) && !unwatched.contains(place.id) {
            let region = Self.region(for: place)
            asked.insert(place.id)
            askedSome = true
            if !started.contains(place.id), !watched.contains(place.id.uuidString) {
                manager.startMonitoring(for: region)
                // It may say there and then that it can't.
                if unwatched.contains(place.id) { continue }
            }
            manager.requestState(for: region)
        }
        return askedSome
    }

    /// Checks where the Mac is with one location fix: at launch, when a
    /// place is added, and after the Mac wakes, when region monitoring alone
    /// may not have noticed a move.
    ///
    /// A fix often fails at first, and most of all after a wake: a Mac finds
    /// itself by the Wi-Fi around it, which isn't back yet. One try was all
    /// there was, so a Mac carried somewhere else asleep could go on being
    /// muted, or not, for the place it had left. It's tried again a few
    /// times, further and further apart, and then left to the next wake.
    func refresh() {
        fixRetry?.cancel()
        fixRetry = nil
        failedFixes = 0
        lookForFix()
    }

    private var isAsleep = false

    /// The Mac is going to sleep: the tries that are due are left to the
    /// wake, and no new one is made until then. A Mac wakes by itself for
    /// moments of a sleep, and a try fell due then with nobody there and,
    /// as a rule, no Wi-Fi.
    func macWillSleep() {
        isAsleep = true
        forgetFix()
        forgetWatchRetry()
    }

    /// The Mac woke, and may have moved.
    func macWoke() {
        isAsleep = false
        lookAgain()
    }

    /// Location Services was turned on for the whole Mac. Off, access
    /// couldn't be asked for, and what was tried was refused.
    func servicesTurnedOn() {
        hasAsked = false
        // Seen as macOS says what's allowed, which looks by itself after.
        looksOnceHeard = isHearingAccess
        let before = timesHeard
        requestAccess(servicesEnabled: true)
        // Answered there and then, that has looked already.
        if !isHearingAccess, timesHeard == before { lookAgain() }
    }

    /// It was turned off: nothing will be found, and a prompt that's out
    /// may never be answered.
    func servicesTurnedOff() {
        finishLocation(nil)
        // After it: a search that ends like that has the next try made.
        forgetFix()
        forgetWatchRetry()
    }

    private var isHearingAccess = false
    private var looksOnceHeard = false
    private var timesHeard = 0

    private func lookAgain() {
        watchFailures = 0
        if access == .granted, !unwatched.isEmpty { askForStates(again: true) }
        refresh()
    }

    private func forgetFix() {
        fixRetry?.cancel()
        fixRetry = nil
        awaitsFix = false
    }

    private func forgetWatchRetry() {
        watchRetry?.cancel()
        watchRetry = nil
    }

    /// How long each fix that failed is followed by the next try. Tests
    /// shorten them.
    var fixRetryDelays: [TimeInterval] = [5, 15, 45, 120]
    private var failedFixes = 0
    private var fixRetry: DispatchWorkItem?
    /// Whether a fix `refresh` asked for hasn't come yet.
    private var awaitsFix = false
    /// Whether another try is on its way. For tests.
    var willRetryFix: Bool { fixRetry != nil }

    private func lookForFix() {
        guard access == .granted, !places.isEmpty, !isAsleep else { return }
        awaitsFix = true
        // The one being looked for to add a place does for both.
        if pendingLocation == nil { requestFix() }
    }

    private func fixFailed() {
        guard awaitsFix else { return }
        awaitsFix = false
        guard failedFixes < fixRetryDelays.count else { return }
        let retry = DispatchWorkItem { [weak self] in
            self?.fixRetry = nil
            self?.lookForFix()
        }
        fixRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + fixRetryDelays[failedFixes], execute: retry)
        failedFixes += 1
    }

    /// Places macOS said it couldn't watch, not tried again yet.
    private var unwatched: Set<UUID> = []
    private var watchFailures = 0
    private var watchRetry: DispatchWorkItem?
    /// When the last of those tries was made.
    private var lastWatchRetry: Date?
    /// How long until the places that couldn't be watched are tried again;
    /// the last is for every try from then on. It was a minute each time,
    /// with a look for where the Mac is to go with it, for as long as
    /// macOS refused. Tests shorten them.
    var watchRetryDelays: [TimeInterval] = [60, 300, 900, 3600]
    /// Whether another try is on its way. For tests.
    var willWatchAgain: Bool { watchRetry != nil }

    /// One try for all of them, however many times macOS says it. None
    /// where it isn't allowed: a wake, and being allowed again, bring one.
    /// `now` is a parameter so tests can say when it is.
    func watchFailed(_ id: UUID, isRefusal: Bool, now: Date = Date()) {
        guard places.contains(where: { $0.id == id }) else { return }
        unwatched.insert(id)
        // Nor is one that was waiting made: it would be refused too.
        if isRefusal { forgetWatchRetry() }
        guard !isRefusal, !isAsleep, watchRetry == nil, access == .granted,
              let longest = watchRetryDelays.last else { return }
        // The last try held for longer than any wait: this is a new trouble.
        if let lastWatchRetry, now.timeIntervalSince(lastWatchRetry) > longest { watchFailures = 0 }
        let delay = watchFailures < watchRetryDelays.count ? watchRetryDelays[watchFailures] : longest
        watchFailures += 1
        let retry = DispatchWorkItem { [weak self] in
            guard let self else { return }
            lastWatchRetry = Date()
            watch(self.places, again: true)
        }
        watchRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: retry)
    }

    /// The fixes worth trusting: recent, and no vaguer than a few blocks.
    static func isUsable(_ location: CLLocation, now: Date = Date()) -> Bool {
        location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= 500
            && now.timeIntervalSince(location.timestamp) < 120
    }

    /// What a fix says about a place: inside or outside when the fix's
    /// uncertainty leaves no doubt, otherwise nil, and region monitoring's
    /// answer stands. A fix "within 300 m" that lands 250 m from a place
    /// with a 200 m radius doesn't show the Mac has left it.
    static func contains(_ place: Place, _ location: CLLocation) -> Bool? {
        let distance = location.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude))
        let doubt = max(location.horizontalAccuracy, 0)
        if distance + doubt <= place.radius { return true }
        if distance - doubt > place.radius { return false }
        // A sharp fix near the edge still counts: the edge isn't that exact.
        return doubt <= 50 ? distance <= place.radius : nil
    }

    static func region(for place: Place) -> CLCircularRegion {
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
            radius: place.radius, identifier: place.id.uuidString)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        return region
    }

    /// Asks for Location access if the user hasn't answered yet: as soon as
    /// muting by place is turned on, so the prompt comes when it makes sense.
    func requestAccess(servicesEnabled: Bool = PlaceMonitor.servicesEnabled) {
        guard access == .unknown, servicesEnabled, !hasAsked else { return }
        hasAsked = true
        manager.requestAlwaysAuthorization()
    }

    /// Whether that prompt is out, so it's asked for once until it's answered.
    private var hasAsked = false

    /// One location fix, for adding the current place. Asks for access first
    /// if needed; nil if it's refused or the Mac can't tell where it is.
    /// For a Mac with Location Services on, which the caller looks at.
    func currentLocation(_ done: @escaping (CLLocation?) -> Void) {
        pendingLocation = done
        switch access {
        case .granted: startFix()
        case .denied: finishLocation(nil)
        // The fix (and its timeout) starts once the prompt is answered, so
        // taking a while over it doesn't end in "couldn't find your location".
        case .unknown:
            hasAsked = true
            manager.requestAlwaysAuthorization()
        }
    }

    /// Keeps trying until a fix arrives or 20 seconds pass: a single request
    /// often fails at first on a Mac, while Wi-Fi is still being scanned.
    private func startFix() {
        let request = UUID()
        locationRequest = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if self?.locationRequest == request { self?.finishLocation(nil) }
        }
        manager.startUpdatingLocation()
    }

    private func finishLocation(_ location: CLLocation?) {
        guard pendingLocation != nil else { return }
        manager.stopUpdatingLocation()
        let done = pendingLocation
        pendingLocation = nil
        locationRequest = nil
        klog.notice("location fix: \(location.map { "within \(Int($0.horizontalAccuracy)) m" } ?? "none", privacy: .public)")
        done?(location)
        if location == nil { fixFailed() }
    }

    /// `known` is whether every place has an answer; the places reported
    /// inside count either way.
    private func report() {
        guard access == .granted else { return onChange([], false) }
        let known = places.allSatisfy { reported.contains($0.id) }
        onChange(inside, known)
    }

    private func set(_ state: CLRegionState, for region: CLRegion) {
        guard let id = UUID(uuidString: region.identifier), places.contains(where: { $0.id == id }) else { return }
        reported.insert(id)
        asked.remove(id)
        switch state {
        case .inside: inside.insert(id)
        case .outside:
            inside.remove(id)
            insideByFix.remove(id)
        case .unknown:
            reported.remove(id)
            if !insideByFix.contains(id) { inside.remove(id) }
        @unknown default: break
        }
        report()
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        klog.notice("location access: \(String(describing: self.access), privacy: .public)")
        if access != .unknown { hasAsked = false }
        timesHeard += 1
        let this = timesHeard
        let wasHearing = isHearingAccess
        isHearingAccess = true
        onAccess(access)
        isHearingAccess = wasHearing
        // Said anew meanwhile, which has seen to all of it.
        guard this == timesHeard else { return }
        let looks = looksOnceHeard
        looksOnceHeard = false
        // Granted again after a refusal: every place needs asking again.
        asked = []
        if access != .granted { reported = []; inside = []; insideByFix = [] }
        if pendingLocation != nil {
            switch access {
            case .granted: startFix()
            case .denied: finishLocation(nil)
            case .unknown: break
            }
        }
        watchFailures = 0
        watch(places, again: true, looks: looks)
    }

    func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        set(state, for: region)
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        set(.inside, for: region)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        set(.outside, for: region)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, Self.isUsable(location) else {
            // Adding a place goes on looking by itself.
            if pendingLocation == nil { fixFailed() }
            return
        }
        awaitsFix = false
        fixRetry?.cancel()
        fixRetry = nil
        // A fix can settle every place at once; where it's too vague to say,
        // what region monitoring reported stands.
        for place in places {
            guard let isInside = Self.contains(place, location) else { continue }
            if isInside {
                inside.insert(place.id)
                insideByFix.insert(place.id)
            } else {
                inside.remove(place.id)
                insideByFix.remove(place.id)
            }
            reported.insert(place.id)
            asked.remove(place.id)
        }
        if pendingLocation != nil { finishLocation(location) }
        report()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        klog.notice("location failed: \(error.localizedDescription, privacy: .public)")
        // Not allowed, which asking again doesn't change: macOS says when
        // it is, and the next wake looks too.
        if (error as? CLError)?.code == .denied { forgetFix() }
        // One fix was asked for, and this is the end of it.
        if pendingLocation == nil { return fixFailed() }
        // "Unknown" means not yet: keep waiting for the fix or the timeout.
        if (error as? CLError)?.code == .locationUnknown { return }
        finishLocation(nil)
    }

    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        guard let region, let id = UUID(uuidString: region.identifier) else { return }
        klog.notice("watching a place failed: \(error.localizedDescription, privacy: .public)")
        set(.unknown, for: region)
        // Tried again later rather than left unknown.
        let code = (error as? CLError)?.code
        watchFailed(id, isRefusal: code == .regionMonitoringDenied || code == .denied)
    }
}
