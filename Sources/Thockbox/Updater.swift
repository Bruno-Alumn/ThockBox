import AppKit
import Foundation
import Security

/// A GitHub release, as much of it as the updater needs.
struct Release: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let downloadURL: URL
        /// In bytes, as GitHub states it.
        let size: Int64?

        enum CodingKeys: String, CodingKey {
            case name
            case downloadURL = "browser_download_url"
            case size
        }
    }

    let tagName: String
    let pageURL: URL
    let notes: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case pageURL = "html_url"
        case notes = "body"
        case assets
    }

    /// "v1.2.0" → "1.2.0".
    var version: String {
        tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
    }

    /// The notes as a few plain lines for Settings, one per change. Release
    /// notes are the version's CHANGELOG.md section: "- " bullets that wrap
    /// onto indented lines, with **bold** lead-ins. Older releases have
    /// GitHub's generated "* Title by @user in <PR link>" lines instead.
    var notesPreview: String? {
        var items: [String] = []
        for raw in (notes ?? "").components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("**Full Changelog**") else { continue }
            if let by = line.range(of: " by @", options: .backwards) { line = String(line[..<by.lowerBound]) }
            line = line.replacingOccurrences(of: "**", with: "")
            if line.hasPrefix("* ") || line.hasPrefix("- ") {
                items.append("• " + line.dropFirst(2))
            } else if let last = items.popLast() {
                // A bullet that wraps onto the next lines.
                items.append(last + " " + line)
            } else {
                items.append(line)
            }
        }
        return items.isEmpty ? nil : items.joined(separator: "\n")
    }

    /// The app's download: the disk image `make release` publishes
    /// (ThockBox-<version>.dmg), or a zip from an older release.
    var appArchive: Asset? {
        let ours = assets.filter { $0.name.hasPrefix("ThockBox") }
        return ours.first { $0.name.hasSuffix(".dmg") } ?? ours.first { $0.name.hasSuffix(".zip") }
    }
}

enum AppVersion {
    /// The running app's version, from Info.plist.
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Compares dotted version numbers: "1.10" is newer than "1.9", and
    /// "1.0" equals "1.0.0". Anything after a "-" is ignored.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = components(candidate), b = components(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func components(_ version: String) -> [Int] {
        let core = version.split(separator: "-", maxSplits: 1).first ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}

/// Checks GitHub for a newer release and installs it in place: download the
/// disk image, check it holds a ThockBox of the expected version that is
/// signed and notarized like this one, swap it in for the running app and
/// relaunch.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading
        case installing
        case failed(String)
        /// Installing didn't work; the release is kept so the user can
        /// retry or download it by hand.
        case installFailed(Release, String)

        /// The update there is to install, if one has been found.
        var release: Release? {
            switch self {
            case .available(let release), .installFailed(let release, _): return release
            default: return nil
            }
        }
    }

    @Published private(set) var status: Status = .idle {
        didSet { watchForQuiet() }
    }
    @Published var checksAutomatically: Bool {
        didSet {
            defaults.set(checksAutomatically, forKey: "checkForUpdates")
            scheduleChecks()
            watchForQuiet()
        }
    }
    /// Whether an update that a check finds is installed without asking,
    /// the next time nobody is using the Mac (see `installIfQuiet`). Off
    /// unless someone turns it on: until then an update waits in the menu
    /// and in Settings for a click.
    @Published var installsAutomatically: Bool {
        didSet {
            defaults.set(installsAutomatically, forKey: Self.installsAutomaticallyKey)
            watchForQuiet()
        }
    }
    nonisolated static let installsAutomaticallyKey = "installUpdatesAutomatically"

    var availableRelease: Release? { status.release }

    private let defaults: UserDefaults
    private let session: URLSession
    private let currentVersion: String
    private var timer: Timer?
    private var quietTimer: Timer?
    /// A release that isn't installed without asking after all: it has no
    /// download, its download turned out to need Accessibility access
    /// allowed again, or this copy isn't an app that can be replaced. The
    /// release as the check gave it, so one that changes (its download is
    /// added) gets its try.
    private var heldBack: Release? {
        didSet { watchForQuiet() }
    }

    /// The GitHub API. Debug builds can point it elsewhere with the
    /// `updateFeedURL` default, for testing against a local server; release
    /// builds ignore it, so another program can't redirect updates.
    private var feedURL: URL {
        #if DEBUG
        if let custom = defaults.string(forKey: "updateFeedURL").flatMap(URL.init(string:)) {
            return custom
        }
        #endif
        return URL(string: "https://api.github.com/repos/Bruno-Alumn/ThockBox/releases/latest")!
    }

    init(defaults: UserDefaults = .standard, session: URLSession = .shared,
         currentVersion: String = AppVersion.current) {
        self.defaults = defaults
        self.session = session
        self.currentVersion = currentVersion
        defaults.register(defaults: ["checkForUpdates": true])
        checksAutomatically = defaults.bool(forKey: "checkForUpdates")
        installsAutomatically = defaults.bool(forKey: Self.installsAutomaticallyKey)
    }

    func startUp() {
        // Whether this copy is ad-hoc signed is read from its signature:
        // 12 to 16 ms for the bundle, measured in a process that hadn't
        // read one before. That was on the main thread as the app
        // started, and macOS logged two faults for it at every launch
        // ("should not be called on the main thread"). Read here, it's
        // usually ready before Settings or an update asks; one that asks
        // first waits for it, as before.
        DispatchQueue.global(qos: .utility).async { _ = Self.isAdHocSigned }
        scheduleChecks()
    }

    /// At most one automatic check a day. The hourly timer only looks at
    /// when the last check was, so a Mac that sleeps a lot still checks.
    private func scheduleChecks() {
        timer?.invalidate()
        timer = nil
        guard checksAutomatically else { return }
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        // Any time around then will do, so it can share a wake with others.
        timer?.tolerance = 600
    }

    private func checkIfDue() {
        // Hourly, which is often enough for notes that expire in weeks.
        refreshUnseenNotes()
        guard Self.isCheckDue(last: defaults.object(forKey: "lastUpdateCheck") as? Date, now: Date()) else { return }
        Task { await check(userInitiated: false) }
    }

    /// Whether a day has passed since the last check. A last check dated in
    /// the future counts as due: the clock was ahead when it ran and has
    /// been put right since, and waiting for that date to come round could
    /// mean months without a check.
    nonisolated static func isCheckDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        let since = now.timeIntervalSince(last)
        return since >= 86_400 || since < 0
    }

    /// Whether a press of Check Now is waiting to say how the check under
    /// way came out, so that pressing it again says nothing more.
    var answerIsAwaited = false

    /// Whether the check under way has been asked for since it started:
    /// Check Now, pressed during one of ThockBox's own.
    private var checkWasAskedFor = false

    func check(userInitiated: Bool) async {
        switch status {
        case .checking:
            // No second one, but the one under way is now somebody's: if
            // it fails it says so, where it would have said nothing.
            if userInitiated { checkWasAskedFor = true }
            return
        case .downloading, .installing: return
        default: break
        }
        let before = status
        status = .checking
        checkWasAskedFor = false
        do {
            let release = try await fetchLatest()
            // An install can have started meanwhile: the quiet moment an
            // update was waiting for came while this was asking. How
            // things stand is the install's to say from here. Written
            // over it, "available" put the Install button back beside a
            // download under way, and a click there started a second.
            guard status == .checking else { return }
            defaults.set(Date(), forKey: "lastUpdateCheck")
            if let release, AppVersion.isNewer(release.version, than: currentVersion) {
                status = .available(release)
            } else {
                status = .upToDate
            }
        } catch {
            klog.error("update check failed: \(error.localizedDescription, privacy: .public)")
            guard status == .checking else { return }
            // A failed background check isn't worth showing; a manual one is.
            // It changes nothing either: an update found yesterday is still
            // there to install when today's check can't reach GitHub (as
            // when the Mac has just woken and isn't online yet).
            // Nor does one that was asked for, at its start or while it
            // was under way, take away an update already found: Install
            // stays where it was.
            let says = (userInitiated || checkWasAskedFor) && before.release == nil
            status = says ? .failed(Self.checkFailure(error)) : before
        }
    }

    /// Returns once no check is under way.
    func checkEnded() async {
        guard status == .checking else { return }
        for await next in $status.values where next != .checking { break }
    }

    /// What a failed manual check says, by what actually went wrong.
    static func checkFailure(_ error: Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed:
                return "Your Mac isn't connected to the internet."
            case .timedOut:
                return "GitHub took too long to answer. Try again later."
            default:
                return "Couldn't reach GitHub. Try again later."
            }
        }
        if let error = error as? HTTPStatusError {
            switch error.code {
            case 403, 429:
                return "GitHub is limiting update checks from your network. Try again in an hour."
            case 500...:
                return "GitHub isn't working right now. Try again later."
            default:
                return "GitHub returned an error (\(error.code)). Try again later."
            }
        }
        return "GitHub's answer couldn't be read. Try again later."
    }

    /// The latest published release, or nil when the repo has none yet.
    private func fetchLatest() async throws -> Release? {
        var request = URLRequest(url: feedURL, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ThockBox/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard code == 200 else { throw HTTPStatusError(code: code) }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    /// An install has something to download and is under way. On its own
    /// for tests, whose runner isn't an app that can be replaced.
    func downloadBegan() {
        status = .downloading
    }

    /// `unattended` when nobody asked for it just now (see `installIfQuiet`):
    /// nothing is then put on screen, and the installed app is only
    /// replaced if that takes nothing from the person using it.
    func install(_ release: Release, unattended: Bool = false) async {
        // One at a time: a second click, or the quiet moment arriving while
        // a click's install is under way.
        switch status {
        case .downloading, .installing: return
        default: break
        }
        let target = Bundle.main.bundleURL
        // Without a zip to install, or when not running from an app bundle
        // (`swift run`), send the user to the release page instead.
        guard let archive = release.appArchive, target.pathExtension == "app" else {
            if unattended { heldBack = release } else { NSWorkspace.shared.open(release.pageURL) }
            return
        }
        downloadBegan()
        do {
            guard archive.size ?? 0 <= Self.maxDownloadBytes else { throw UpdateError.tooLarge }
            let work = try Self.scratchFolder(for: target)
            Self.clearsAwayOnQuit()
            Self.underWay.add(folder: work)
            defer {
                try? FileManager.default.removeItem(at: work)
                Self.underWay.remove(folder: work)
            }
            let file = work.appendingPathComponent("update." + (archive.name as NSString).pathExtension)
            try await Self.download(archive.downloadURL, to: file, limit: Self.maxDownloadBytes, session: session)
            status = .installing
            // hdiutil, ditto and codesign take seconds: off the main thread,
            // so typing keeps its sound and the menu stays responsive.
            let version = release.version
            let runningAdHoc = Self.isAdHocSigned
            let (newApp, keepsGrant, refusal) = try await Task.detached {
                let app = try Self.unpack(file, in: work, expecting: version)
                let signedByUs = Self.satisfiesOwnRequirement(app)
                return (app,
                        Self.keepsGrant(signedByUs: signedByUs, running: Self.ownSigner, download: Self.signer(of: app)),
                        Self.refusal(signedByUs: signedByUs, notarized: Self.isNotarized(app),
                                     runningAdHoc: runningAdHoc,
                                     runningNotarized: Self.isNotarized(Bundle.main.bundleURL)))
            }.value
            if let refusal { throw UpdateError(refusal) }
            if unattended {
                // Sound would stop until access is allowed again, with
                // nobody there to allow it: this one waits for a click.
                guard keepsGrant else {
                    klog.notice("\(release.version, privacy: .public) needs Accessibility access allowed again; it waits to be installed by hand")
                    heldBack = release
                    status = .available(release)
                    return
                }
                // Downloading took a while. Someone back at the Mac keeps
                // their sound and their window; it waits for the next lull.
                guard isQuietNow else {
                    klog.notice("the Mac is in use again; \(release.version, privacy: .public) waits")
                    status = .available(release)
                    return
                }
            }

            do {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: newApp)
            } catch CocoaError.fileWriteNoPermission {
                throw UpdateError("ThockBox doesn't have permission to replace itself in \(target.deletingLastPathComponent().lastPathComponent).")
            }
            klog.notice("updated to \(release.version, privacy: .public), keeps grant: \(keepsGrant, privacy: .public)")
            // If the grant doesn't carry over (an ad-hoc build, or the first
            // update to a Developer ID release; see keepsGrant), it would
            // quietly do nothing, so clear it and let the new build ask, with
            // Settings open to explain why.
            if !keepsGrant, let id = Bundle.main.bundleIdentifier {
                try? Self.run("/usr/bin/tccutil", ["reset", "Accessibility", id])
                defaults.set(true, forKey: "showSettingsAfterUpdate")
            }
            relaunch(target, afterUnattendedUpdate: unattended)
        } catch {
            let reason = (error as? UpdateError)?.message
            klog.error("update failed: \(reason ?? error.localizedDescription, privacy: .public)")
            status = .installFailed(release, reason ?? "The update couldn't be installed.")
        }
    }

    /// A scratch folder on the same volume as the app, so the final swap is
    /// a rename rather than a copy. Asked for before anything is downloaded,
    /// which is also when an app that can't be replaced where it is shows.
    nonisolated static func scratchFolder(for target: URL) throws -> URL {
        // Moved, renamed or put in the Trash while running: the swap would
        // put the new version back where the app used to be, and leave the
        // copy that was moved as old as it was.
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw UpdateError("ThockBox was moved or renamed since it was opened. Quit and reopen it, then try again.")
        }
        // Opened straight from its disk image, or from Downloads without
        // being moved, which macOS runs from a read-only copy. Trying again
        // can't help; moving it can.
        if (try? target.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            throw UpdateError("ThockBox can't be updated where it is. Move it to your Applications folder, open it from there, then try again.")
        }
        return try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                           appropriateFor: target, create: true)
    }

    /// The most a download may weigh. The disk image is about 4 MB, so no
    /// release comes near this; it's there so that a wrong file, or one
    /// from someone who got at the release, can't fill the disk.
    nonisolated static let maxDownloadBytes: Int64 = 200 * 1024 * 1024

    /// Downloads `url` into `file`, and gives up as soon as it's more than
    /// `limit` bytes: by the size the server states, or without one, once
    /// that much has arrived.
    nonisolated static func download(_ url: URL, to file: URL, limit: Int64, session: URLSession) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let watch = DownloadWatch()
            let task = session.downloadTask(with: url) { location, response, error in
                watch.observation?.invalidate()
                done.resume(with: Result {
                    // Nothing else cancels it, so cancelled means over the limit.
                    if (error as? URLError)?.code == .cancelled { throw UpdateError.tooLarge }
                    if let error {
                        klog.error("update download failed: \(error.localizedDescription, privacy: .public)")
                        throw UpdateError("The download didn't finish. Check your connection, then try again.")
                    }
                    guard let location, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw UpdateError("The download failed.")
                    }
                    // All of it can arrive before the cancel takes hold.
                    let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard Int64(size) <= limit else { throw UpdateError.tooLarge }
                    // The system deletes its copy when this returns.
                    try FileManager.default.moveItem(at: location, to: file)
                })
            }
            watch.observation = task.observe(\.countOfBytesReceived) { task, _ in
                if max(task.countOfBytesReceived, task.countOfBytesExpectedToReceive) > limit { task.cancel() }
            }
            task.resume()
        }
    }

    /// Keeps the size watch alive for as long as its download runs.
    private final class DownloadWatch: @unchecked Sendable {
        var observation: NSKeyValueObservation?
    }

    /// Ways to mount a disk image, tried in order. hdiutil works on every
    /// supported macOS; macOS 27 marks `hdiutil attach` deprecated in favor
    /// of `diskutil image attach` (which older versions lack), so that's the
    /// fallback. Both print the same plist.
    nonisolated static let attachCommands: [(tool: String, arguments: [String])] = [
        ("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist"]),
        ("/usr/sbin/diskutil", ["image", "attach", "--plist", "--readOnly", "--nobrowse"]),
    ]

    /// Mounts `image` read-only and out of sight in Finder, and returns
    /// where. The system picks the mount point (a volume mounted inside the
    /// temporary items folder can't be read).
    nonisolated static func attach(_ image: URL, using commands: [(tool: String, arguments: [String])] = attachCommands)
        throws -> URL {
        try underWay.mounting {
            for (tool, arguments) in commands where FileManager.default.isExecutableFile(atPath: tool) {
                guard let info = try? output(tool, arguments + [image.path]) else { continue }
                let entities = (try? PropertyListSerialization.propertyList(from: info, format: nil)
                    as? [String: Any])?["system-entities"] as? [[String: Any]] ?? []
                if let mountPath = entities.lazy.compactMap({ $0["mount-point"] as? String }).first {
                    return URL(fileURLWithPath: mountPath)
                }
            }
            throw UpdateError("The download couldn't be opened.")
        }
    }

    /// Ways to unmount it again, tried in order: macOS 27 marks
    /// `hdiutil detach` deprecated too, in favor of `diskutil eject`.
    nonisolated static let detachCommands: [(tool: String, arguments: [String])] = [
        ("/usr/bin/hdiutil", ["detach", "-force"]),
        ("/usr/sbin/diskutil", ["eject"]),
    ]

    nonisolated static func detach(_ mount: URL, using commands: [(tool: String, arguments: [String])] = detachCommands) {
        underWay.remove(mount: mount)
        for (tool, arguments) in commands where FileManager.default.isExecutableFile(atPath: tool) {
            if (try? run(tool, arguments + [mount.path])) != nil { return }
        }
        klog.error("couldn't unmount the update's disk image")
    }

    /// What an install has out at the moment: its scratch folder and the
    /// disk image it mounted. Each is put away when its step ends, but a
    /// step doesn't end when ThockBox quits in the middle of it, and then
    /// the image stayed mounted and the folder stayed until restart.
    final class UnderWay: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: Set<URL> = []
        private var mounts: Set<URL> = []

        func add(folder: URL) { lock.lock(); folders.insert(folder); lock.unlock() }
        func remove(folder: URL) { lock.lock(); folders.remove(folder); lock.unlock() }
        func remove(mount: URL) { lock.lock(); mounts.remove(mount); lock.unlock() }

        /// Mounts an image and lists where. The lock is held for as long as
        /// mounting takes, so that quitting at that moment waits to learn
        /// where the image went instead of leaving it mounted.
        func mounting(_ mount: () throws -> URL) rethrows -> URL {
            lock.lock()
            defer { lock.unlock() }
            let mounted = try mount()
            mounts.insert(mounted)
            return mounted
        }

        /// Everything listed, which is then no longer listed. Nil if an
        /// image has been mounting for seconds on end: a mount that hangs
        /// mustn't keep ThockBox from quitting.
        func takeAll(waiting: TimeInterval) -> (mounts: Set<URL>, folders: Set<URL>)? {
            guard lock.lock(before: Date().addingTimeInterval(waiting)) else { return nil }
            defer { lock.unlock() }
            defer { mounts = []; folders = [] }
            return (mounts, folders)
        }
    }

    nonisolated static let underWay = UnderWay()

    /// Unmounts and deletes what an install has out. Run as ThockBox quits,
    /// which waits for it only so long: an unmount that hangs mustn't keep
    /// ThockBox from quitting either.
    /// The installed app isn't involved: it's replaced on the main thread,
    /// where quitting happens too, so never while this runs.
    nonisolated static func clearAway(waiting: TimeInterval = 5,
                                      using commands: [(tool: String, arguments: [String])] = detachCommands) {
        guard let (mounts, folders) = underWay.takeAll(waiting: waiting) else { return }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            // The image first: its file is in the folder.
            for mount in mounts { detach(mount, using: commands) }
            for folder in folders { try? FileManager.default.removeItem(at: folder) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + waiting)
    }

    /// Has quitting clear away an install under way. Asked for by each
    /// install; set up by the first.
    private nonisolated static func clearsAwayOnQuit() { _ = quitObserver }

    private nonisolated static let quitObserver: Void = {
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                   object: nil, queue: nil) { _ in clearAway() }
    }()

    /// The most a download may unpack to. ThockBox is about 10 MB, and the
    /// limit on the download doesn't see to this: a few megabytes of disk
    /// image or zip can hold more than the disk has room for.
    nonisolated static let maxUnpackedBytes: Int64 = 1024 * 1024 * 1024

    /// How many bytes copying `item` would write, or nil once that's more
    /// than `limit`: it stops counting there, so a folder of millions of
    /// files doesn't take long to refuse. Counts what the files hold, not
    /// the room they take where they are (a disk image stores them
    /// compressed), and at least 4 KB for each file and folder, roughly
    /// what an empty one costs. What can't be read isn't counted, and
    /// can't be copied either.
    nonisolated static func size(of item: URL, upTo limit: Int64) -> Int64? {
        var total: Int64 = 4096
        let files = FileManager.default.enumerator(at: item, includingPropertiesForKeys: [.totalFileSizeKey],
                                                   options: [], errorHandler: { _, _ in true })
        while total <= limit, let file = files?.nextObject() as? URL {
            total += max(Int64((try? file.resourceValues(forKeys: [.totalFileSizeKey]))?.totalFileSize ?? 0), 4096)
        }
        return total > limit ? nil : total
    }

    /// A real `.app` directory, not a symbolic link: `ditto` follows a
    /// top-level symlink and `replaceItemAt` would swap the installed app
    /// for a link.
    nonisolated private static func isAppDirectory(_ url: URL) -> Bool {
        guard url.pathExtension == "app" else { return false }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    /// Takes the app out of the download (a disk image or a zip) and checks
    /// it's a signed ThockBox of the version the release says, before
    /// anything touches the installed app.
    nonisolated static func unpack(_ download: URL, in work: URL, expecting version: String,
                                   limit: Int64 = maxUnpackedBytes) throws -> URL {
        let out = work.appendingPathComponent("unpacked")
        if download.pathExtension == "dmg" {
            // Mounted just long enough to copy the app out.
            let mount = try attach(download)
            defer { detach(mount) }
            let apps = try FileManager.default.contentsOfDirectory(
                at: mount, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            ).filter { isAppDirectory($0) }
            guard apps.count == 1, let app = apps.first else {
                throw UpdateError("The download doesn't contain the app.")
            }
            // Measured before anything is copied, and bounded while copying.
            guard size(of: app, upTo: limit) != nil else { throw UpdateError.tooLarge }
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            do {
                try run("/usr/bin/ditto", [app.path, out.appendingPathComponent(app.lastPathComponent).path],
                        filling: out, upTo: limit)
            } catch {
                guard size(of: out, upTo: limit) != nil else { throw UpdateError.tooLarge }
                throw UpdateError("The download couldn't be unpacked.")
            }
            guard size(of: out, upTo: limit) != nil else { throw UpdateError.tooLarge }
        } else {
            // A zip can't be measured first: what it says its files hold
            // needn't be true. So what comes out of it is measured while it
            // unpacks, and that stops once it's too much.
            do {
                try run("/usr/bin/ditto", ["-x", "-k", download.path, out.path], filling: out, upTo: limit)
            } catch {
                guard size(of: out, upTo: limit) != nil else { throw UpdateError.tooLarge }
                throw UpdateError("The download couldn't be unpacked.")
            }
            // All of it can come out between two looks.
            guard size(of: out, upTo: limit) != nil else { throw UpdateError.tooLarge }
        }
        let apps = try FileManager.default.contentsOfDirectory(
            at: out, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ).filter { isAppDirectory($0) }
        guard apps.count == 1, let app = apps.first, let bundle = Bundle(url: app) else {
            throw UpdateError("The download doesn't contain the app.")
        }
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw UpdateError("The download doesn't match the release.")
        }
        do {
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        } catch {
            throw UpdateError("The download's signature is invalid.")
        }
        return app
    }

    /// Opens the new copy, then quits.
    private func relaunch(_ app: URL, afterUnattendedUpdate: Bool) {
        Relaunch.now(app, afterUnattendedUpdate: afterUnattendedUpdate) { [weak self] _ in
            self?.status = .failed("Updated. Quit and reopen ThockBox to finish.")
        }
    }

    // MARK: - Installing without being asked

    /// What changed in updates that installed themselves, until someone
    /// opens it: the menu offers it as "What's New in …".
    @Published private(set) var unseenNotes: WhatsNew?

    func refreshUnseenNotes() {
        let notes = WhatsNew.unseen(defaults: defaults)
        if notes != unseenNotes { unseenNotes = notes }
    }

    /// The What's New window opened.
    func sawNotes() {
        WhatsNew.markSeen(defaults: defaults)
        if unseenNotes != nil { unseenNotes = nil }
    }

    /// How long nobody must have touched the Mac before an update installs
    /// itself. Restarting takes under a second, but it's a second without
    /// key sounds, and the menu bar icon blinks.
    nonisolated static let quietSeconds: TimeInterval = 300
    /// How often a waiting update looks whether the Mac is quiet yet.
    nonisolated static let quietPoll: TimeInterval = 60

    /// Whether this is a moment to restart unasked: nobody at the keyboard
    /// or mouse for a while, and nothing a restart would take away (see
    /// `losesSomething`).
    nonisolated static func isQuiet(idle: TimeInterval, losesSomething: Bool,
                                    needed: TimeInterval = quietSeconds) -> Bool {
        !losesSomething && idle >= needed
    }

    /// Seconds since the last key press, click, mouse move or scroll, in
    /// any app. Tests replace it.
    var idleSeconds: () -> TimeInterval = {
        // "Any input event", which Swift's CGEventType has no case for.
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    /// Whether a restart would take something away: one of ThockBox's
    /// windows is open, or a mute is being played through (Play Anyway),
    /// which the new copy wouldn't know of. Tests replace it.
    var losesSomething: () -> Bool = { MainWindow.hasOpenWindow || AppState.shared.isPlayingAnyway }

    /// Installs a release nobody asked for just now, for tests to replace;
    /// nil installs it for real.
    var installUnattended: ((Release) -> Void)?

    /// Whether this copy is ad-hoc signed. Tests replace it: what signed
    /// the test runner isn't theirs to say. Read when it's first asked
    /// for, not as the app starts: see `startUp`.
    lazy var signedAdHoc = Updater.isAdHocSigned

    private var neededQuiet: TimeInterval {
        #if DEBUG
        if let custom = defaults.object(forKey: "updateQuietSeconds") as? Double { return custom }
        #endif
        return Self.quietSeconds
    }

    private var isQuietNow: Bool {
        Self.isQuiet(idle: idleSeconds(), losesSomething: losesSomething(), needed: neededQuiet)
    }

    /// The release to install without asking, if there is one: found by a
    /// check, with both switches on. Not for an ad-hoc build, whose every
    /// update loses the Accessibility grant.
    private var unattendedCandidate: Release? {
        guard installsAutomatically, checksAutomatically, !signedAdHoc,
              case .available(let release) = status, release != heldBack else { return nil }
        return release
    }

    /// Looks for a quiet moment for as long as a release waits for one, and
    /// not at all otherwise. One that fails to install is no longer waiting
    /// (see `Status.installFailed`): the next day's check offers it again,
    /// so it's tried once a day and not once a minute.
    private func watchForQuiet() {
        let waiting = unattendedCandidate != nil
        guard waiting != (quietTimer != nil) else { return }
        quietTimer?.invalidate()
        quietTimer = nil
        guard waiting else { return }
        let timer = Timer(timeInterval: Self.quietPoll, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.installIfQuiet() }
        }
        timer.tolerance = Self.quietPoll / 2
        RunLoop.main.add(timer, forMode: .common)
        quietTimer = timer
        // The hourly check often finds an update while nobody is there.
        Task { @MainActor [weak self] in self?.installIfQuiet() }
    }

    /// Whether a release is waiting for a quiet moment. For tests.
    var isWaitingForQuiet: Bool { quietTimer != nil }

    /// Installs the waiting release if nobody is using the Mac right now.
    func installIfQuiet() {
        guard let release = unattendedCandidate, isQuietNow else { return }
        klog.notice("nobody is using the Mac: installing \(release.version, privacy: .public)")
        if let installUnattended {
            installUnattended(release)
        } else {
            Task { await install(release, unattended: true) }
        }
    }

    /// Why a download can't be installed, or nil when it can. A valid
    /// signature isn't enough: it has to be ThockBox's own (the running
    /// app's designated requirement, which names the release certificate),
    /// or anyone able to publish a release asset could ship code. Ad-hoc
    /// builds (made locally without the certificate) have no identity to
    /// compare against, so they accept any valid signature and the update
    /// asks for Accessibility access again.
    /// Releases carry one requirement that accepts both the old "ThockBox
    /// Signing" certificate and the maintainer's Developer ID
    /// (packaging/designated_requirement.txt), so updates move between the
    /// two without a manual download.
    /// A notarized copy also only takes a notarized update. Nothing else
    /// would check: a download the app makes itself never passes Gatekeeper,
    /// so the signing certificate alone would be enough to ship an update.
    /// Copies that aren't notarized themselves (releases before 1.11.5,
    /// local Developer ID builds) take updates as before.
    nonisolated static func refusal(signedByUs: Bool, notarized: Bool,
                                    runningAdHoc: Bool, runningNotarized: Bool) -> String? {
        if runningAdHoc { return nil }
        guard signedByUs else { return "The download isn't signed by ThockBox's release certificate." }
        guard notarized || !runningNotarized else { return "The download isn't notarized by Apple." }
        return nil
    }

    /// Whether Apple notarized `app`, going by the ticket stapled to it (as
    /// releases have) or one macOS already knows of.
    nonisolated static func isNotarized(_ app: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("notarized" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// Whether `app` meets the running app's designated requirement, the
    /// same check macOS uses to decide if an Accessibility grant still
    /// applies. Ad-hoc requirements name an exact build, so this is false
    /// whenever the running app is ad-hoc signed.
    nonisolated static func satisfiesOwnRequirement(_ app: URL) -> Bool {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var requirement: SecRequirement?
        var other: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopyDesignatedRequirement(staticMe, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &other) == errSecSuccess, let other else {
            return false
        }
        return SecStaticCodeCheckValidity(other, [], requirement) == errSecSuccess
    }

    /// Who signed a build, as far as a permission goes.
    struct Signer: Equatable {
        /// The certificate it was signed with.
        let certificate: Data
        /// The Apple developer team that certificate was issued to. Nil for
        /// a self-signed one, like "ThockBox Signing".
        let team: String?
    }

    /// Whether an Accessibility grant made to the running app still counts
    /// for an update signed by `download`.
    ///
    /// macOS keeps a grant for builds that meet the requirement recorded
    /// when it was granted, which may be an older one than the running app
    /// carries now. A requirement names its signer in one of two ways: one
    /// self-signed certificate, exactly, or any Developer ID certificate
    /// Apple issued to one team. So the grant carries over when the update
    /// is signed with the same certificate, or with another certificate of
    /// the same team, as it is after a Developer ID is renewed (they last
    /// five years). It doesn't from the self-signed certificate to a
    /// Developer ID: builds up to 1.11.3 recorded a requirement naming only
    /// "ThockBox Signing", so a grant from then is lost on the first
    /// Developer ID build even though that build meets today's requirement.
    /// Nor to another team's certificate, should the requirement ever come
    /// to accept two.
    nonisolated static func keepsGrant(signedByUs: Bool, running: Signer?, download: Signer?) -> Bool {
        // Ad-hoc signatures have no signer, and no grant outlasts them.
        guard signedByUs, let running, let download else { return false }
        if running.certificate == download.certificate { return true }
        return running.team != nil && running.team == download.team
    }

    /// Who signed `app`. Nil if that can't be read, or for an ad-hoc
    /// signature, which has no certificate.
    nonisolated static func signer(of app: URL) -> Signer? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return signer(of: code)
    }

    /// Who signed the running app.
    nonisolated static var ownSigner: Signer? {
        var me: SecCode?
        var staticMe: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe else { return nil }
        return signer(of: staticMe)
    }

    private nonisolated static func signer(of code: SecStaticCode) -> Signer? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess, let info = info as? [String: Any],
              let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        // Signing puts the team in the signature only for a certificate
        // Apple issued; a self-signed one leaves it out.
        return Signer(certificate: SecCertificateCopyData(leaf) as Data,
                      team: info[kSecCodeInfoTeamIdentifier as String] as? String)
    }

    /// Whether this build is ad-hoc signed, so an update will need the
    /// Accessibility grant again. If the signature can't be read it answers
    /// no, so the updater insists on the release certificate (fails closed)
    /// rather than accepting any signature.
    /// Read once: a running app's signature doesn't change, and Settings
    /// asks each time it draws the Updates section.
    nonisolated static let isAdHocSigned: Bool = {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopySigningInformation(staticMe, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }
        return flags & SecCodeSignatureFlags.adhoc.rawValue != 0
    }()

    /// Runs a tool and returns what it printed.
    nonisolated static func output(_ tool: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError("\((tool as NSString).lastPathComponent) failed")
        }
        return data
    }

    /// Runs a tool. With a folder that it fills, it's stopped (and has
    /// failed) as soon as the folder holds more than `limit` bytes.
    nonisolated static func run(_ tool: String, _ arguments: [String],
                                filling folder: URL? = nil, upTo limit: Int64 = .max) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        if let folder {
            while process.isRunning, size(of: folder, upTo: limit) != nil { usleep(20_000) }
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError("\((tool as NSString).lastPathComponent) failed")
        }
    }
}

struct UpdateError: Error {
    let message: String
    init(_ message: String) { self.message = message }

    static let tooLarge = UpdateError("The download is too large to be ThockBox.")
}

struct HTTPStatusError: LocalizedError {
    let code: Int
    var errorDescription: String? { "GitHub returned HTTP \(code)" }
}
