import Foundation

/// Audio Player: the saved track list and settings, and the pure play-order rules (shuffle, repeat, previous,
/// crossfade timing). No UI and no decoding, so tests/audioplayer runs it standalone. Design:
/// docs/research/audio-player-design.md.

struct AudioTrack: Codable, Equatable, Identifiable {
    var id = UUID()
    var path: String
    var name: String { (path as NSString).lastPathComponent }
}

enum AudioRepeat: String, Codable, CaseIterable {
    case off, all, one
    /// The repeat key cycles off → all → one → off.
    var next: AudioRepeat { self == .off ? .all : self == .all ? .one : .off }
}

/// One playlist (a tab in the player).
struct AudioPlaylist: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var tracks: [AudioTrack] = []
    static let fileExtension = "hmaudiolist"

    init(name: String, tracks: [AudioTrack] = []) { self.name = name; self.tracks = tracks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        tracks = (try? c.decodeIfPresent([AudioTrack].self, forKey: .tracks)) ?? []
    }
}

/// What the project saves (`audioPlayer`): never the position or whether it plays.
struct AudioPlayerDoc: Codable, Equatable {
    var lists: [AudioPlaylist] = [AudioPlaylist(name: "Playlist 1")]
    var shown = 0                      // the tab on screen (▶ from stopped plays from it)
    var shuffle = false
    var repeatMode: AudioRepeat = .off
    var crossfade: Double = 3          // seconds; 0 = straight cut
    static let maxCrossfade: Double = 12

    /// The shown playlist's tracks.
    var tracks: [AudioTrack] {
        get { lists.indices.contains(shown) ? lists[shown].tracks : [] }
        set { if lists.indices.contains(shown) { lists[shown].tracks = newValue } }
    }
    var allTracks: [AudioTrack] { lists.flatMap(\.tracks) }

    /// The last playlist stays. The tab on screen stays the same playlist (removing one left of it moved the index
    /// on to another list, and ▶ played that one).
    mutating func removeList(_ k: Int) {
        guard lists.count > 1, lists.indices.contains(k) else { return }
        let to = k < shown ? shown - 1 : min(shown, lists.count - 2)
        lists.remove(at: k)
        shown = to
    }

    init() {}
    private enum CodingKeys: String, CodingKey { case lists, shown, shuffle, repeatMode, crossfade, tracks }
    init(from decoder: Decoder) throws {   // every field optional: older / newer files load
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let l = try? c.decodeIfPresent([AudioPlaylist].self, forKey: .lists), !l.isEmpty {
            lists = l
        } else {                            // first version: one list of tracks
            lists = [AudioPlaylist(name: "Playlist 1", tracks: (try? c.decodeIfPresent([AudioTrack].self, forKey: .tracks)) ?? [])]
        }
        shown = min(max(0, (try? c.decodeIfPresent(Int.self, forKey: .shown)) ?? 0), lists.count - 1)
        shuffle = (try? c.decodeIfPresent(Bool.self, forKey: .shuffle)) ?? false
        repeatMode = (try? c.decodeIfPresent(AudioRepeat.self, forKey: .repeatMode)) ?? .off
        crossfade = min(Self.maxCrossfade, max(0, (try? c.decodeIfPresent(Double.self, forKey: .crossfade)) ?? 3))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(lists, forKey: .lists)
        try c.encode(shown, forKey: .shown)
        try c.encode(shuffle, forKey: .shuffle)
        try c.encode(repeatMode, forKey: .repeatMode)
        try c.encode(crossfade, forKey: .crossfade)
    }
}

enum AudioPlayOrder {
    static let audioExtensions: Set<String> = ["mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "caf", "ogg", "opus"]

    /// The order tracks play in: the list, or a shuffle of it that starts with `first` (the playing track).
    static func order(_ ids: [UUID], shuffle: Bool, first: UUID?, using rng: inout some RandomNumberGenerator) -> [UUID] {
        guard shuffle else { return ids }
        var rest = ids.filter { $0 != first }.shuffled(using: &rng)
        if let first, ids.contains(first) { rest.insert(first, at: 0) }
        return rest
    }

    /// The track after `current` when it ends (`manual` = the ⏭ key). nil = stop.
    /// Repeat one loops the track at its end; ⏭ still moves on. At the end of the order repeat all starts over.
    static func next(after current: UUID?, in order: [UUID], repeatMode: AudioRepeat, manual: Bool) -> UUID? {
        guard !order.isEmpty else { return nil }
        guard let current, let i = order.firstIndex(of: current) else { return order[0] }
        if repeatMode == .one && !manual { return current }
        if i + 1 < order.count { return order[i + 1] }
        return repeatMode == .off ? nil : order[0]
    }

    /// ⏮: more than 3 s in restarts the track; otherwise the one before (the last with repeat all, else the first).
    static func previous(before current: UUID?, position: Double, in order: [UUID], repeatMode: AudioRepeat) -> UUID? {
        guard !order.isEmpty else { return nil }
        guard let current, let i = order.firstIndex(of: current) else { return order[0] }
        if position > 3 || i == 0 && repeatMode != .all { return current }
        return order[i == 0 ? order.count - 1 : i - 1]
    }

    /// When the next track starts: `crossfade` seconds before this one ends (never before it has played half).
    static func crossfadeStart(duration: Double, crossfade: Double) -> Double {
        guard duration > 0 else { return .infinity }
        return max(duration / 2, duration - max(0, crossfade))
    }

    /// Equal-power crossfade at progress p (0…1): (outgoing, incoming) gains, so the loudness stays even.
    static func crossfadeGains(_ p: Double) -> (out: Double, in: Double) {
        let t = min(1, max(0, p)) * .pi / 2
        return (cos(t), sin(t))
    }

    /// Dropped files and folders → audio files (a folder: its audio files sorted by name, one level deep).
    static func audioFiles(in urls: [URL], fileManager fm: FileManager = .default) -> [String] {
        var out: [String] = []
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let names = ((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                out += names.filter { audioExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.map { u.appendingPathComponent($0).path }
            } else if audioExtensions.contains(u.pathExtension.lowercased()) {
                out.append(u.path)
            }
        }
        return out
    }
}
