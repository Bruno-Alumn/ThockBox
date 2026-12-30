import Foundation

/// Manifest describing one switch sound set. Lives as `pack.json` inside the
/// pack's folder under Resources/Sounds/<id>/.
struct SoundPackManifest: Codable {
    struct KeySounds: Codable {
        var down: [String]
        var up: [String]?
    }

    var id: String
    var name: String
    var attribution: String?
    var license: String?
    /// Map of KeyClass raw value -> sample files (relative to pack folder).
    /// "default" is required; other classes fall back to it.
    var keys: [String: KeySounds]
    /// Optional master gain trim for this pack, in decibels.
    var gainDb: Float?

    /// What a trim can be. Sets are leveled as they load, a key press to the
    /// same loudness in each, so the trim is a matter of taste on top of
    /// that. At +12 dB, four times the level, an ordinary press peaks at
    /// about half of full scale with the volume all the way up and a set's
    /// loudest keys reach it; a pack.json that said 40 played every key a
    /// hundred times over, at full scale wherever the volume slider was.
    /// Under -24 dB a set is close to silent, with nothing to say why.
    static let gainRange: ClosedRange<Float> = -24...12

    /// What's wrong with a pack.json that couldn't be read, for the person
    /// who wrote it: which entry, and what it should have been.
    static func problem(in error: Error) -> String {
        func entry(_ path: [CodingKey]) -> String {
            "\"" + path.map(\.stringValue).joined(separator: " › ") + "\""
        }
        switch error as? DecodingError {
        case .keyNotFound(let key, let context)?:
            return "\(entry(context.codingPath + [key])) is missing"
        case .valueNotFound(_, let context)?:
            return "\(entry(context.codingPath)) is empty"
        case .typeMismatch(let type, let context)?:
            // The decoder names a list and a group by these two types,
            // whatever they hold.
            let wanted = type == String.self ? "text in quotes"
                : type == Float.self ? "a number"
                : type == [Any].self ? "a list in [ ]"
                : type == [String: Any].self ? "a group in { }"
                : "another kind of value"
            return "\(entry(context.codingPath)) should be \(wanted)"
        default:
            return "it isn't valid JSON"
        }
    }
}

struct SoundPack: Identifiable {
    let manifest: SoundPackManifest
    let url: URL

    var id: String { manifest.id }
    var name: String { manifest.name }

    /// Resolve the sample list for a key class and stroke direction, falling
    /// back per-direction to the default class when the pack has no specific
    /// mapping (a class may define only `down` and inherit `default`'s `up`).
    func samples(for keyClass: KeyClass, up: Bool) -> [String] {
        let entry = manifest.keys[keyClass.rawValue]
        let fallback = manifest.keys[KeyClass.default.rawValue]
        if up { return entry?.up ?? fallback?.up ?? [] }
        // A press list left empty is no mapping either: taken as one, that
        // key would be the only silent one on the board.
        if let down = entry?.down, !down.isEmpty { return down }
        return fallback?.down ?? []
    }

    static func discover(in soundsDir: URL) -> [SoundPack] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: soundsDir,
                                                        includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var packs: [SoundPack] = []
        // Sorted so that, with duplicate ids, the same folder always wins.
        for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let manifestURL = dir.appendingPathComponent("pack.json")
            // Folders without a manifest (e.g. _extras) aren't packs.
            guard fm.fileExists(atPath: manifestURL.path) else { continue }
            let name = dir.lastPathComponent
            // Read whole, each time the sets are looked over.
            guard (UserPacks.size(of: manifestURL) ?? .max) <= UserPacks.largestManifest else {
                klog.error("skipping pack \(name, privacy: .public): its pack.json is larger than one can be")
                continue
            }
            var manifest: SoundPackManifest
            do {
                manifest = try JSONDecoder().decode(SoundPackManifest.self,
                                                    from: Data(contentsOf: manifestURL))
            } catch {
                klog.error("skipping pack \(name, privacy: .public): bad pack.json: \(error, privacy: .public)")
                continue
            }
            // Without default press sounds most keys would be silent.
            guard manifest.keys[KeyClass.default.rawValue]?.down.isEmpty == false else {
                klog.error("skipping pack \(name, privacy: .public): no \"default\" sounds")
                continue
            }
            guard !packs.contains(where: { $0.id == manifest.id }) else {
                klog.error("skipping pack \(name, privacy: .public): duplicate id \(manifest.id, privacy: .public)")
                continue
            }
            // The name is a row in every list of sets: not a blank one.
            // Add Your Own names a set after its folder too.
            if manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { manifest.name = name }
            // The number goes straight to a player's volume, which takes
            // any: see SoundPackManifest.gainRange.
            let range = SoundPackManifest.gainRange
            if let trim = manifest.gainDb, !range.contains(trim) {
                manifest.gainDb = min(max(trim, range.lowerBound), range.upperBound)
                klog.notice("pack \(name, privacy: .public): gainDb \(trim, privacy: .public) is outside \(range.lowerBound, privacy: .public) to \(range.upperBound, privacy: .public); using \(manifest.gainDb ?? 0, privacy: .public)")
            }
            packs.append(SoundPack(manifest: manifest, url: dir))
        }
        return packs.sorted { $0.name < $1.name }
    }

    /// The sets every list shows, in the order it shows them: the bundled
    /// ones and the ones the user added.
    static func discover(bundled: URL, added: URL) -> [SoundPack] {
        let builtIn = discover(in: bundled)
        // A bundled set's id is its own. A folder among the user's sets
        // that has one too (a copy of "cream" put there by hand) was a
        // second row under the same id in every list: only one of the two
        // could ever be chosen, and Remove on the copy also dropped every
        // app's choice of the bundled set.
        let builtInIDs = Set(builtIn.map(\.id))
        let own = discover(in: added).filter { pack in
            guard builtInIDs.contains(pack.id) else { return true }
            klog.error("skipping pack \(pack.url.lastPathComponent, privacy: .public): \(pack.id, privacy: .public) is a built-in set's id; Add Your Own gives a set one of its own")
            return false
        }
        return (builtIn + own).sorted(by: isListedBefore)
    }

    /// By name, the way Finder sorts in the Mac's language: "Set 2" before
    /// "Set 10", capitals aside. Two sets can have one name (the same
    /// folder added twice), and those go by id, so the order is the same
    /// each time the sets are read. The menu reads them again as it opens,
    /// and a different order is a change, which closes it.
    static func isListedBefore(_ a: SoundPack, _ b: SoundPack) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a.id < b.id
        }
    }
}
