import Foundation

// 3.0.8 Mac link, Replay: what the main Mac sends (tests/replaylink). Nothing of it is ever saved on the sub Mac.

/// An input as the Replay window needs it.
struct ReplaySource: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var number: Int
    var name: String
    var hasAudio = false
    var soundOnly = false
    var size = ""
    var title: String { "\(number). \(name)" }
}

/// What the Replay window shows around the engine's own state.
struct ReplayPlace: Codable, Equatable, Sendable {
    var sources: [ReplaySource] = []    // every input but Replay A / B
    var buses: [Int] = []               // the visible ones, 0 = Master
    var loops: [Int] = []               // these carry a Replay input
    var stingers: [Bool] = []           // Stinger 1–4 have their media
    var width = 1920, height = 1080     // Program
    var scaled = false                  // recorded smaller than Program
    var chip = "", proRes = true
    var cuePlayers = 1
    var delayOnMixes = false, delayFollowsStrip = false
    func source(_ id: UUID?) -> ReplaySource? { id.flatMap { i in sources.first { $0.id == i } } }
}

struct ReplayRoomLeft: Codable, Equatable, Sendable {
    var perHour: Int64 = 0, hours = 0.0, free: Int64 = 0
}

/// How the disk is shared (Replay settings).
struct ReplayStoragePlan: Codable, Equatable, Sendable {
    var replay: Int64, other: Int64, keep: Int64       // bytes: Replay's share, unused, left free
    var rewind: Double                                  // seconds Replay can go back once it is full
    var record: Double?                                 // seconds the recordings go on after that; nil = none on this disk
    var short: Bool, total: Int64                       // the chosen reserve does not fit; free + what Replay holds
}

struct ReplayMacClip: Codable, Equatable {
    var event: ReplayEvent
    var ai: ReplayAIClipState?
    var export: Double?
    var inTime: Double?, outTime: Double?
}

struct ReplayMacState: Codable, Equatable {
    var settings = ReplaySettings()
    var recording = false
    var started: Double?
    var number = 0
    var clips: [ReplayMacClip] = []
    var exportMessage = "", aiInfo = ""
    var pendingIn: Int64?, pendingChannel: Int?
    var questions: [ReplayDelayPending?] = [nil, nil]
    var air: [String?] = [nil, nil]
    var recSlots: [UUID?] = []
    var footage: [Bool] = []
    var clock = ReplayClock()           // first and head come with the fast part
    var locked = false                  // Show Lock on the main Mac
    var place = ReplayPlace()
    var room: [ReplayRoomLeft] = []     // for 1 … 4 cameras
    var plan: ReplayStoragePlan?
    var guess = false
    var load: Double?                   // expected use of its video encoders
    var export = ReplayExportOptions()
}

struct ReplayMacFast: Codable, Equatable {
    var channels: [ReplayChannelUI]
    var status: ReplayStatus
    var first: Int64, head: Int64
    var cams: [[Float]]                 // sound recorded with CAM 1–4 …
    var ins: [[Float]], outs: [[Float]] // … and of deck A / B: the source, the Replay input
    /// What the window reads by index is there.
    var whole: Bool { channels.count == 2 && cams.count == 4 && ins.count == 2 && outs.count == 2 && (cams + ins + outs).allSatisfy { $0.count == 2 }
        && channels.allSatisfy { (0..<4).contains($0.camera) && $0.clip?.whole != false } }
}

extension ReplayMacState {
    var whole: Bool { questions.count == 2 && air.count == 2 && room.count == 4 && clock.fps.isFinite && clock.fps >= 1 && clock.fps <= 1000 }
}

enum ReplayVerb: String {
    case record, clear, settings, onMixes, followStrip, source, sound, camera, live, playPause, frames, seconds, speed, reverse, seek
    case markIn, markOut, quick, playEvent, playLast, take, delete, rename, points, angle, cue, export
    case mode, delay, delayBoth, delayLive, hold, nudge, lock, drop, picture
}

enum ReplayRemote {
    /// Only what the settings page changes. Sources, sounds and the delays have commands of their own.
    static let settingKeys: Set<String> = ["quality", "codec", "hevcQuality", "smoothSlow", "aiSlow", "folder", "maxGB", "keepGB", "autoDelete", "audioFollowsCamera",
                                           "autoReturn", "inTransition", "inDurationMs", "outTransition", "outDurationMs", "toVideoCue", "videoCuePlayer", "preRoll"]

    /// The settings after a change from the sub Mac; nil = refused.
    static func settings(_ now: ReplaySettings, patch: Data, players: Int) -> ReplaySettings? {
        guard let old = try? JSONEncoder().encode(now), let merged = ReplayPatch.merge(old, patch, allowed: settingKeys),
              var s = try? JSONDecoder().decode(ReplaySettings.self, from: merged), let back = try? JSONEncoder().encode(s),
              ReplayPatch.arrived(patch, in: back) else { return nil }
        guard (1000...400_000).contains(s.quality), ["h264", "hevc", "prores_proxy", "prores_lt"].contains(s.codec), (1...100).contains(s.hevcQuality),
              s.maxGB.isFinite, s.maxGB >= 0, s.maxGB <= 1e9, (0...5).contains(s.preRoll), (1...max(1, players)).contains(s.videoCuePlayer) || s.videoCuePlayer == now.videoCuePlayer,
              (100...5000).contains(s.inDurationMs), (100...5000).contains(s.outDurationMs) else { return nil }
        if s.folder != now.folder { guard s.folder.isEmpty || ReplayCmd.isFolder(s.folder) else { return nil } }
        s.folder = s.folder.trimmingCharacters(in: .newlines)
        return s
    }

    static func export(_ d: Data?) -> ReplayExportOptions? {
        guard let d, var o = try? JSONDecoder().decode(ReplayExportOptions.self, from: d), (0...2).contains(o.aspect), (0...1).contains(o.cropX),
              (0...2).contains(o.speed), (0...2).contains(o.pad), ["h264", "hevc", "prores"].contains(o.codec), ReplayCmd.isFolder(o.folder) else { return nil }
        o.folder = (o.folder as NSString).expandingTildeInPath
        return o
    }
}
