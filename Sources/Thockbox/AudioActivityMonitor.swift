import AppKit
import CoreAudio

/// Reports whether another app is recording from a microphone, as during a
/// call, or playing audio, as with music or a video. Event-driven: CoreAudio
/// calls back when a process starts or stops, so nothing polls. Only reads
/// CoreAudio state; it never opens an input itself, so it doesn't trigger
/// the microphone indicator.
///
/// Needs macOS 14.2, which reports input and output per process. Older
/// versions only say whether a device is running at all, which ThockBox's
/// own sound (and "Hey Siri") would trip, so there it always reports false.
final class AudioActivityMonitor {
    enum Activity {
        /// Another app records from a microphone: a call or a recording.
        case recording
        /// Another app plays sound: music, a video, a game.
        case playing
    }

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// System services that listen all the time ("Hey Siri", Voice
    /// Control). Their input isn't a call.
    static let alwaysListening: Set<String> = [
        "com.apple.CoreSpeech", "com.apple.assistantd", "com.apple.siri",
        "com.apple.VoiceControl", "com.apple.speech.VoiceControl",
    ]

    /// System services that play short sounds or speech on their own
    /// (alerts, the power chime, VoiceOver). They aren't media.
    static let systemSounds: Set<String> = [
        "systemsoundserverd", "com.apple.PowerChime", "com.apple.VoiceOver",
        "com.apple.speech.speechsynthesisd", "com.apple.accessibility.heard",
    ]

    let activity: Activity
    /// The other apps doing it now, by bundle ID ("process:<name>" for a
    /// process without one), so the user can see and ignore them.
    private(set) var apps: Set<String> = []
    /// The processes among them that work for those apps, by their own
    /// bundle ID with the apps' (see `Found`).
    private(set) var helpers: [String: Set<String>] = [:]
    var inUse: Bool { !apps.isEmpty }
    private let onChange: (Set<String>) -> Void
    private var processList: SystemAudioListener?
    /// Listeners per audio process, kept while the process is listed.
    private var watched: [AudioObjectID: [SystemAudioListener]] = [:]

    init(_ activity: Activity, onChange: @escaping (Set<String>) -> Void) {
        self.activity = activity
        self.onChange = onChange
        if #available(macOS 14.2, *) {
            processList = SystemAudioListener(kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.processesChanged()
            }
        }
        processesChanged()
    }

    /// Watches processes that started using audio, drops ones that quit,
    /// then re-reads the state.
    private func processesChanged() {
        if #available(macOS 14.2, *) {
            let processes = Set(Self.objects(AudioObjectID(kAudioObjectSystemObject),
                                             kAudioHardwarePropertyProcessObjectList))
            watched = watched.filter { processes.contains($0.key) }
            for process in processes where watched[process] == nil {
                // macOS doesn't report a change to a process's input or
                // output state on its own, only that it started or stopped
                // running or changed devices, so watch those and re-read.
                watched[process] = [kAudioProcessPropertyIsRunning, kAudioProcessPropertyDevices,
                                    Self.selector(activity)].map {
                    SystemAudioListener($0, on: process) { [weak self] in self?.refresh() }
                }
            }
        }
        refresh()
    }

    private func refresh() {
        let now = Self.found(activity)
        guard now.apps != apps || now.helpers != helpers else { return }
        apps = now.apps
        helpers = now.helpers
        onChange(now.apps)
    }

    @available(macOS 14.2, *)
    private static func selector(_ activity: Activity) -> AudioObjectPropertySelector {
        switch activity {
        case .recording: kAudioProcessPropertyIsRunningInput
        case .playing: kAudioProcessPropertyIsRunningOutput
        }
    }

    /// What's recording or playing right now, apart from ThockBox.
    struct Found: Equatable {
        /// The apps, by bundle ID ("process:<name>" for a process without one).
        var apps: Set<String> = []
        /// The processes counted as another app, by their own bundle ID
        /// with the app's: "com.apple.WebKit.GPU" with the browser's, and
        /// with the mail app's too while a message plays a video.
        var helpers: [String: Set<String>] = [:]
    }

    /// Bundle IDs of the other apps recording or playing right now.
    static func others(_ activity: Activity) -> Set<String> {
        found(activity).apps
    }

    static func found(_ activity: Activity) -> Found {
        guard #available(macOS 14.2, *) else { return Found() }
        let me = getpid()
        var found = Found()
        for process in objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
            let running: UInt32 = value(process, selector(activity)) ?? 0
            guard running != 0 else { continue }
            let pid: pid_t = value(process, kAudioProcessPropertyPID) ?? me
            // Command-line players report an empty bundle ID, not none.
            let id = AudioDevices.stringProperty(process, kAudioProcessPropertyBundleID)
                .flatMap { $0.isEmpty ? nil : $0 }
            let counts = switch activity {
            case .recording: countsAsCall(recording: true, pid: pid, ownPID: me, bundleID: id)
            case .playing: countsAsMedia(playing: true, pid: pid, ownPID: me, bundleID: id)
            }
            guard counts else { continue }
            let own = id ?? Self.processKey(pid)
            let name = countedAs(bundleID: id, isApp: isRegularApp(pid), owner: responsibleApp(for: pid)) ?? own
            found.apps.insert(name)
            if name != own { found.helpers[own, default: []].insert(name) }
        }
        return found
    }

    /// The bundle ID a process's sound goes by: its own, unless it's a
    /// helper working for an app, which then counts as that app. A web
    /// page's sound is played by "com.apple.WebKit.GPU", and many apps
    /// built on a browser play theirs through a "Helper"; nobody opened
    /// either, and the list of what's playing said "com.apple.WebKit.GPU"
    /// where it meant the browser.
    ///
    /// An app in its own right keeps its name whoever started it (a game
    /// from its launcher). So does a process without a bundle ID, which
    /// gives nil here: a command-line player is "afplay", not "Terminal".
    static func countedAs(bundleID: String?, isApp: @autoclosure () -> Bool,
                          owner: @autoclosure () -> String?) -> String? {
        guard let bundleID, !isApp(), let owner = owner(), owner != bundleID else { return bundleID }
        return owner
    }

    /// Whether `pid` is an app someone can open and see: in the Dock, with
    /// windows of its own.
    static func isRegularApp(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
    }

    /// The app macOS holds responsible for `pid`, when that's another
    /// process: the one whose permissions a helper uses, and whose name
    /// Activity Monitor files it under.
    static func responsibleApp(for pid: pid_t) -> String? {
        guard let owner = responsiblePID?(pid), owner > 0, owner != pid else { return nil }
        return NSRunningApplication(processIdentifier: owner)?.bundleIdentifier
    }

    /// Whether macOS can be asked who a helper works for.
    static var namesHelpersByApp: Bool { responsiblePID != nil }

    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t

    /// macOS has no public way to ask, so like ScreenCapture this looks the
    /// call up at run time: if a future macOS drops it, helpers go by their
    /// own names again.
    private static let responsiblePID: ResponsiblePID? = {
        // Among everything already loaded (RTLD_DEFAULT): it's in libSystem.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePID.self)
    }()

    /// Whether one audio process means a call or recording: it's taking
    /// input, it isn't ThockBox, and it isn't a system service that listens
    /// all the time. The bundle ID is looked up last, only when needed.
    static func countsAsCall(recording: Bool, pid: pid_t, ownPID: pid_t,
                             bundleID: @autoclosure () -> String?) -> Bool {
        recording && pid != ownPID && !alwaysListening.contains(bundleID() ?? "")
    }

    /// Whether one audio process means media is playing: it's sending
    /// sound out, it isn't ThockBox, and it isn't a system alert or voice.
    static func countsAsMedia(playing: Bool, pid: pid_t, ownPID: pid_t,
                              bundleID: @autoclosure () -> String?) -> Bool {
        guard playing, pid != ownPID else { return false }
        // The "Hey Siri" and Voice Control services keep output open too.
        let id = bundleID() ?? ""
        return !systemSounds.contains(id) && !alwaysListening.contains(id)
    }

    /// Stands in for a bundle ID for a process without one (a command-line
    /// player, an audio daemon), so it can still be named and ignored.
    static let processPrefix = "process:"

    static func processKey(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        // Without a readable name it's still listed (and can be ignored).
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return processPrefix + "process \(pid)" }
        return processPrefix + String(cString: buffer)
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let result = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { result.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, result) == noErr else { return nil }
        return result.pointee
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
}
