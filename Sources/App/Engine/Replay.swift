import Foundation
import Accelerate
import Combine
import CoreVideo
import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import Metal

// MARK: - Instant Replay
//
// Recording: up to 4 sources (CAM 1–4) are rendered at the program format each frame, encoded intra-only
// (H.264, or ProRes on the hardware ProRes engine) and written frame-indexed into the replay store
// (segment files on disk). Master audio is stored per frame as PCM. Frame numbers are the engine's
// render ticks, so all angles line up. The 4 slots are fixed streams: a slot's source can be changed
// or added while recording without touching the other cameras or the timecode.
// Wall-clock time of every recorded frame comes from anchors (tick → time) taken while recording,
// so it stays correct after the oldest footage is deleted or recording is stopped and restarted.
// Playback: two channels (Deck A / Deck B, shown in the window and on Replay A/B inputs). Slow motion
// is smoothed: AI-interpolated clip (background) → real-time AI (fast Macs) → GPU frame blending.

struct ReplaySettings: Codable, Equatable {
    var cameraIDs: [String] = Array(repeating: "", count: ReplaySettings.maxCameras)  // CAM 1–4, "" = empty
    var quality: Int = 100_000            // kbps per camera (H.264 intra)
    var codec: String = "hevc"            // "hevc" (default), "h264", "prores_proxy", "prores_lt"
    var hevcQuality: Int = 65             // HEVC intra constant quality (VideoToolbox 1–100)
    var formatRev = 2                     // 2 = HEVC default (1.3.37); older projects are migrated
    var smoothSlow = true                 // GPU blending between frames in slow motion
    var audioFollowsCamera = true         // replay plays the shown angle's own audio (else program audio)
    var aiSlow = false                    // AI frame interpolation for slow motion (heavy on the GPU: off by default)
    var folder: String = ""               // "" = ~/Movies/HongMix/Replay
    var maxGB: Double = 0                 // 0 = use the free space (minus a reserve)
    var keepGB = 30                       // 3.0.2: left free on the disk, so a recording can go on when Replay is full (it was 5)
    var autoDelete = true                 // delete the oldest footage when the limit is reached
    var autoReturn = true                 // "Replay → Program" cuts back when the event ends
    var preRoll: Double = 0               // seconds added before Mark In when playing events
    var toVideoCue = false                // every new clip (Mark Out) also goes to Video Cue › "Replays"
    var videoCuePlayer = 1                // … of this Video Cue player
    // 2.9.6 (#132, otiumvisuals): how "Replay → Program" goes in and comes back. Default: cut both ways (as before).
    var inTransition: ReplayTake = .cut
    var inDurationMs = 500
    var outTransition: ReplayTake = .cut
    var outDurationMs = 500
    // 3.0.2 Simple Delay (idea: Doug, PokerGO): channel A / B plays the recording at "now − N" (off = Replay)
    var delayMode: [Bool] = [false, false]
    var delaySeconds: [Double] = [600, 600]
    var delayUnits: [Int] = [1, 1]        // unit shown: 0 = s, 1 = min, 2 = h
    var delayCamera: [Int] = [0, 0]       // the camera each Delay channel plays: after a restart table 2 must not come back as table 1

    // After 3.0.2: what each CAM records as its sound (ReplayCamSound.text; "" = the camera's own, as before)
    var cameraAudio: [String] = ["", "", "", ""]

    static let maxCameras = 4
    static let keepChoices = [5, 10, 20, 30, 50, 100]

    var folderPath: String {
        ((folder.isEmpty ? "~/Movies/HongMix/Replay" : folder) as NSString).expandingTildeInPath
    }

    /// CAM 1–4 → input ID (nil = empty slot).
    var slots: [UUID?] {
        (0..<Self.maxCameras).map { i in i < cameraIDs.count ? UUID(uuidString: cameraIDs[i]) : nil }
    }

    /// CAM 1–4 → what it records as its sound.
    var sounds: [ReplayCamSound] { Self.normalized(cameraAudio).map { ReplayCamSound($0) } }

    /// The maximum size in bytes, 0 = none. A typed 99999999999 GB is more than an Int64 holds (the app stopped there).
    var maxBytes: Int64 { ReplayRoom.bytes(gb: maxGB) }

    var assignedCount: Int { slots.compactMap { $0 }.count }
    var isProRes: Bool { codec.hasPrefix("prores") }
    var isHEVC: Bool { codec == "hevc" }
    /// Decoder family for a stored session: 0 = H.264, 1 = ProRes Proxy, 2 = HEVC, 3 = ProRes LT.
    static func codecKind(_ codec: String) -> Int { codec == "prores_lt" ? 3 : codec.hasPrefix("prores") ? 1 : (codec == "hevc" ? 2 : 0) }
    /// Value for mc_output_config.video_kbps (negative = constant quality).
    var encoderKbps: Int32 { isHEVC ? -Int32(hevcQuality) : Int32(quality) }

    static func normalized(_ ids: [String]) -> [String] {
        var a = Array(ids.prefix(maxCameras))
        while a.count < maxCameras { a.append("") }
        return a
    }

    /// Approximate video bitrate per camera (kbps) at the given program format.
    func kbpsPerCamera(width: Int, height: Int, fps: Double) -> Double {
        let scale = Double(width * height) / (1920 * 1080) * max(1, fps) / 59.94
        if isHEVC {
            // measured on 1080p59.94 poker footage (VideoToolbox HEVC intra, constant quality)
            let table: [(Int, Double)] = [(55, 30_000), (65, 42_000), (72, 59_000), (80, 85_000)]
            let base = table.min(by: { abs($0.0 - hevcQuality) < abs($1.0 - hevcQuality) })?.1 ?? 42_000
            return base * scale
        }
        guard isProRes else { return Double(quality) }
        // Apple ProRes white paper, 1920×1080 at 29.97: Proxy 45, LT 102 Mb/s; scales with pixels × rate.
        let base: Double = codec == "prores_proxy" ? 45_000 : 102_000
        return base * Double(width * height) / (1920 * 1080) * max(1, fps) / 29.97
    }

    var codecLabel: String {
        switch codec {
        case "prores_proxy": return "ProRes 422 Proxy"
        case "prores_lt": return "ProRes 422 LT"
        case "hevc": return "HEVC Intra q\(hevcQuality)"
        default: return "H.264 Intra \(quality / 1000)Mb"
        }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReplaySettings()
        cameraIDs = Self.normalized(c.value(.cameraIDs, d.cameraIDs))
        cameraAudio = Self.normalized(c.value(.cameraAudio, d.cameraAudio))
        quality = c.value(.quality, d.quality)
        codec = c.value(.codec, d.codec)
        hevcQuality = c.value(.hevcQuality, d.hevcQuality)
        // Before 1.3.37 the default was H.264 Intra 35 Mb/s, which measured soft (SSIM 0.968):
        // move those projects to HEVC Intra (same size class, ProRes-Proxy-like quality).
        if c.value(.formatRev, 1) < 2 && codec == "h264" { codec = "hevc" }
        formatRev = 2
        smoothSlow = c.value(.smoothSlow, d.smoothSlow)
        aiSlow = c.value(.aiSlow, d.aiSlow)
        audioFollowsCamera = c.value(.audioFollowsCamera, d.audioFollowsCamera)
        folder = c.value(.folder, d.folder)
        maxGB = c.value(.maxGB, d.maxGB)
        keepGB = c.value(.keepGB, d.keepGB)
        if !Self.keepChoices.contains(keepGB) { keepGB = d.keepGB }
        autoDelete = c.value(.autoDelete, d.autoDelete)
        autoReturn = c.value(.autoReturn, d.autoReturn)
        preRoll = c.value(.preRoll, d.preRoll)
        toVideoCue = c.value(.toVideoCue, d.toVideoCue)
        videoCuePlayer = c.value(.videoCuePlayer, d.videoCuePlayer)
        inTransition = c.value(.inTransition, d.inTransition)
        inDurationMs = c.value(.inDurationMs, d.inDurationMs)
        outTransition = c.value(.outTransition, d.outTransition)
        outDurationMs = c.value(.outDurationMs, d.outDurationMs)
        delayMode = Self.two(c.value(.delayMode, d.delayMode), false)
        delaySeconds = Self.two(c.value(.delaySeconds, d.delaySeconds), 600).map { min(max(1, $0.isFinite ? $0 : 600), 30 * 86400) }
        delayUnits = Self.two(c.value(.delayUnits, d.delayUnits), 1).map { max(0, min(2, $0)) }
        delayCamera = Self.two(c.value(.delayCamera, d.delayCamera), 0).map { max(0, min(Self.maxCameras - 1, $0)) }
    }

    /// Exactly two values (channel A, B).
    static func two<T>(_ a: [T], _ fill: T) -> [T] {
        var r = Array(a.prefix(2))
        while r.count < 2 { r.append(fill) }
        return r
    }
}

/// 2.9.6 (#132): the switch "Replay → Program" uses (in, and the automatic return).
enum ReplayTake: String, Codable, CaseIterable, Identifiable {
    case cut, mix, wipe, stinger1, stinger2, stinger3, stinger4
    var id: String { rawValue }
    var stingerSlot: Int? {
        switch self {
        case .stinger1: return 1
        case .stinger2: return 2
        case .stinger3: return 3
        case .stinger4: return 4
        default: return nil
        }
    }
    var label: String {
        switch self {
        case .cut: return L("컷")
        case .mix: return "Mix"
        case .wipe: return "Wipe"
        default: return "Stinger \(stingerSlot ?? 1)"
        }
    }
    var hasDuration: Bool { self == .mix || self == .wipe }
    var direct: SwitcherEngine.DirectTake {
        switch self {
        case .cut: return .cut
        case .mix: return .transition(.fade)
        case .wipe: return .transition(.wipe)
        default: return .stinger(stingerSlot ?? 1)
        }
    }
}
struct ReplayEvent: Identifiable, Equatable, Codable {
    var id = UUID()
    var number: Int
    var inFrame: Int64
    var outFrame: Int64
    var camera: Int
    var name: String = ""
}

/// Background AI slow-motion render of one clip.
struct ReplayAIClipState: Equatable, Codable {
    var camera: Int
    var progress: Double = 0
    var ready = false
    var failed = false
    /// Waiting because Program is busy (the background render gives way to the live picture).
    var paused = false
}

/// What the UI shows for one channel (published ~10×/s).
struct ReplayChannelUI: Equatable, Codable {
    var live = true
    var camera = 0
    var playing = false
    var speed: Double = 1
    var reverse = false
    var position: Int64 = 0
    var behindLive: Double = 0      // seconds behind the recording head
    var eventNumber: Int?
    var attached = false            // a Replay A/B input exists
    var smoothing = ""              // "", "BLEND", "AI", "AI RT"
    // 3.0.2 Simple Delay
    var delay = false
    var target: Int64 = 0           // applied delay (frames)
    var distance: Int64 = 0         // shown picture behind the recording head (frames)
    var held = false
    var building = false            // the delay was raised past the footage: waits until the distance reaches it
    var locked = false
    var head: Int64 = -1            // newest recorded frame (the incoming picture's TC)
    var late = ReplayLate()         // a Delay's pictures and sound that came late, since HongMix started
    var clip: ReplayDeckClip?       // 3.0.8: a clip file of the other Mac is on the deck; `position` counts its pictures
}

/// A running Delay that could not go on in time: pictures that stayed on air for another tick, the longest such stay (ticks),
/// frames without their sound.
struct ReplayLate: Equatable, Codable {
    var pictures = 0, longest = 0, sound = 0
    var any: Bool { pictures > 0 || sound > 0 }
}

struct ReplayStatus: Equatable, Codable {
    var cameras = 0
    var bufferedSeconds: Double = 0
    var bytes: Int64 = 0
    var free: Int64 = 0
    var hoursLeft: Double = 0
    var limitBytes: Int64 = 0
    var error: String?
    var delayMax: Double?           // 3.0.2: longest Simple Delay the buffer keeps now (s), nil = unknown
    var delayWarning: String?       // 3.0.2: the buffer can no longer keep a running delay comfortably
}

/// 3.0.2: pictures the video encoders lost, since HongMix started. One log line per second and output while it
/// happens; the totals are in the API state (<encoderLoss>).
enum EncoderLoss {
    enum Kind: String, CaseIterable {
        case replay, recording, stream, multiCorder
        case fileEnd                                 // files whose end could not be written
        case replayDisk, streamOffline, sound        // packets the replay disk was too slow for; pictures while not connected; ms of sound
        case delay, delaySound                       // a running Delay: pictures that stayed on air for another tick; frames without their sound
    }
    private static let lock = NSLock()
    private static var seen: [UInt: Int64] = [:]            // running encoder -> count already reported
    private static var totals: [Kind: Int64] = [:]
    private static var last: Date?

    /// One output that lost something: what a notice needs (3.0.2: read through the API, nothing on screen uses it yet).
    struct Output {
        let kind: Kind, name: String
        var total: Int64 = 0            // since HongMix started
        var since = Date()              // start of the latest run of losses (a pause of 5 s ends one)
        var inRun: Int64 = 0            // lost in that run
        var last = Date()
        var encoder: Int64 = 0, disk: Int64 = 0         // pictures whose reason is known
        fileprivate var recent: [(at: Date, n: Int64)] = []
        /// Counts come once a second: two without a loss = over.
        func losing(_ now: Date = Date()) -> Bool { now.timeIntervalSince(last) < 2.5 }
        func recentLost(_ now: Date = Date()) -> Int64 { recent.reduce(0) { now.timeIntervalSince($1.at) < 10 ? $0 + $1.n : $0 } }
    }
    private static var byOutput: [String: Output] = [:]
    static var outputs: [Output] { lock.lock(); defer { lock.unlock() }; return byOutput.values.sorted { $0.name < $1.name } }
    /// Lock held.
    private static func remember(_ kind: Kind, _ name: String, _ n: Int64) {
        let now = Date(), key = kind.rawValue + "|" + name
        var o = byOutput[key] ?? Output(kind: kind, name: name)
        if now.timeIntervalSince(o.last) > 5 { o.since = now; o.inRun = 0 }
        o.total += n; o.inRun += n; o.last = now
        o.recent.removeAll { now.timeIntervalSince($0.at) >= 10 }
        o.recent.append((now, n))
        byOutput[key] = o
    }

    private static var seenWhy: [UInt: (Int64, Int64)] = [:]
    /// After note(): what its pictures waited for.
    static func why(_ kind: Kind, key k: UInt, name: String, stats st: mc_output_stats, closing: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        let was = seenWhy[k] ?? (0, 0)
        if closing { seenWhy[k] = nil } else if st.lost_encode != was.0 || st.lost_write != was.1 { seenWhy[k] = (st.lost_encode, st.lost_write) }
        byOutput[kind.rawValue + "|" + name]?.encoder += max(0, st.lost_encode - was.0)
        byOutput[kind.rawValue + "|" + name]?.disk += max(0, st.lost_write - was.1)
    }

    static func note(_ kind: Kind, key: UInt, name: String, lost: Int64, closing: Bool = false) {
        lock.lock()
        let new = lost - (seen[key] ?? 0)
        if closing { seen[key] = nil } else if new != 0 { seen[key] = lost }
        if new > 0 { totals[kind, default: 0] += new; last = Date(); remember(kind, name, new) }
        lock.unlock()
        guard new > 0 else { return }
        switch kind {
        case .delay, .delaySound: break          // one line for both decks (ReplayEngine.reportLate)
        case .replayDisk: AppLog.info("REPLAY DISK LOST FOOTAGE: \(name): \(new) packets (since it started: \(lost)) - the disk was too slow or a write failed")
        case .fileEnd: AppLog.info("FILE NOT COMPLETE: \(name): the end of \(new) file(s) could not be written")
        case .streamOffline: AppLog.info("STREAM NOT CONNECTED: \(name): \(new) frames not sent (since it started: \(lost))")
        case .sound: AppLog.info("SOUND LOST: \(name): \(new) ms (since it started: \(lost) ms) - the encoder or the disk was behind")
        case .stream: AppLog.info("STREAM LOST FRAMES: \(name): \(new) (since it started: \(lost)) - on their way when the connection broke, or the encoder could not keep up")
        default: AppLog.info("ENCODER LOST FRAMES: \(name): \(new) (since it started: \(lost)) - the video encoder could not keep up")
        }
    }

    /// Files still being completed after a stop. Quitting right after "Stop" did not wait for them.
    private static let closing = DispatchGroup()
    static func closeLater(_ work: @escaping () -> Void) {
        closing.enter()
        DispatchQueue.global(qos: .userInitiated).async { work(); closing.leave() }
    }
    static func waitForFiles(until t: DispatchTime, most: DispatchTime) {
        if !wait(closing, until: t, most: most) { NSLog("[output] a file was still being completed at quit (stalled disk?) - not waiting") }
    }
    /// Until `t`; longer, but never beyond `most`, while a recording still writes its end (a long delay): that would be lost.
    /// A disk that takes nothing (asleep, a NAS) gets the 60 s it has after a normal stop, and 5 more for the core to end the file itself.
    static func wait(_ g: DispatchGroup, until t: DispatchTime, most: DispatchTime) -> Bool {
        while true {
            if g.wait(timeout: .now() + 0.25) == .success { return true }
            let now = DispatchTime.now()
            if now < t { continue }
            var stalled: Int32 = 0
            if now >= most || mc_output_finishing(nil, &stalled) < 0 || stalled >= 65_000 { return false }
        }
    }

    /// Recordings get their index after the stop (mc_movie.c). What is not ready in time stays as it was recorded: whole, in fragments.
    static func waitForIndexes(until t: DispatchTime) {
        let now = DispatchTime.now().uptimeNanoseconds, left = t.uptimeNanoseconds > now ? (t.uptimeNanoseconds - now) / 1_000_000 : 0
        let n = mc_movie_finish_wait(Int32(min(left, 12_000)))
        if n > 0 { AppLog.info("Quit: \(n) recording(s) left in fragments, not indexed yet (nothing is lost)") }
    }
    static func logIndexes() {
        mc_movie_finish_log { path, result, info in
            guard let path, let i = info?.pointee, result != 1 else { return }
            let name = (String(cString: path) as NSString).lastPathComponent
            if result == 0 {
                AppLog.info("Recording \(name): index ready in \(i.total_us / 1000) ms (\(i.fragments) fragments, \(i.index_bytes / 1024) KB)")
            } else {
                let why = withUnsafeBytes(of: i.why) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                AppLog.error("Recording \(name) stays in fragments, nothing is lost: \(why)")
            }
        }
    }

    /// Closes the output and counts what it lost up to its very last picture.
    @discardableResult static func close(_ kind: Kind, _ output: OpaquePointer, name: String) -> mc_output_stats {
        var cur = [CChar](repeating: 0, count: 1024)
        mc_output_current_file(output, &cur, Int32(cur.count))
        var st = mc_output_stats(); mc_output_finish(output, &st)
        note(kind, output: output, name: name, stats: st, closing: true)
        if st.no_picture != 0 {        // 3.0.7: paused before its first picture and ended like that
            AppLog.info("\(name): ended without a picture, the empty file is removed: \((String(cString: cur) as NSString).lastPathComponent)")
            DispatchQueue.main.async { SwitcherEngine.main?.lastMessage = "\(name): " + L("녹화된 화면이 없어 빈 파일을 지웠습니다") }
        }
        guard st.close_errors > 0 || st.end_lost > 0 else { return st }
        note(.fileEnd, key: UInt(bitPattern: output) &+ 3, name: name, lost: Int64(st.close_errors), closing: true)
        // after a stop nobody reads this output's warnings any more: the same line the recording safety warnings use
        let lost = st.end_lost, file = (String(cString: cur) as NSString).lastPathComponent
        if lost > 0 { AppLog.error("END OF THE RECORDING LOST: \(name): \(file): \(lost) pictures - the disk took nothing for 60 s, or failed") }
        DispatchQueue.main.async {
            SwitcherEngine.main?.lastMessage = "⚠︎ \(name): " + (lost > 0 ? Lf("녹화의 끝부분(프레임 %@개)이 파일에 없습니다: %@", "\(lost)", file)
                                                                            : L("이전 녹화 파일 마무리 중 쓰기 실패"))
        }
        return st
    }

    /// Everything one output can lose, from its counters.
    static func note(_ kind: Kind, output: OpaquePointer, name: String, stats st: mc_output_stats, closing: Bool = false) {
        let k = UInt(bitPattern: output)
        note(kind, key: k, name: name, lost: st.frames_lost, closing: closing)
        why(kind, key: k, name: name, stats: st, closing: closing)
        note(.sound, key: k &+ 1, name: name, lost: st.audio_lost / 48, closing: closing)
        if kind != .stream { behind(name, st) }
        if kind == .stream { note(.streamOffline, key: k &+ 2, name: name, lost: st.frames_offline, closing: closing) }
    }

    /// Files the disk is slow for: nothing is lost while it catches up. One log line each time one falls over a second behind.
    struct Waiting { var nowMs = 0, mostMs = 0, bytes: Int64 = 0 }
    private static var waiting: [String: Waiting] = [:]
    static var filesWaiting: [(name: String, w: Waiting)] { lock.lock(); defer { lock.unlock() }; return waiting.filter { $0.value.mostMs >= 1000 }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
    private static func behind(_ name: String, _ st: mc_output_stats) {
        lock.lock()
        var w = waiting[name] ?? Waiting()
        let was = w.mostMs >= 1000 && w.nowMs >= 1000, most = max(w.mostMs, Int(st.write_behind_most_ms)), worse = most >= 1000 && most > w.mostMs
        w.nowMs = Int(st.write_behind_ms); w.bytes = st.write_waiting_bytes; w.mostMs = most
        waiting[name] = w
        lock.unlock()
        if worse, !was { AppLog.info("DISK BEHIND: \(name): up to \(most) ms, \(w.bytes / 1_000_000) MB waiting - nothing is lost while it catches up") }
    }

    static func total(_ k: Kind) -> Int64 { lock.lock(); defer { lock.unlock() }; return totals[k] ?? 0 }
    static var lastDate: Date? { lock.lock(); defer { lock.unlock() }; return last }
}

/// 3.0.2: scales one Replay camera to the recorded size (program larger than 1080p) off the render thread, in order.
final class ReplayFeed {
    let width: Int, height: Int
    private let queue: DispatchQueue
    private let scaler: OutputScaler
    private let lock = NSLock()
    private var waiting = 0
    private var count: Int64 = 0
    private let name: String

    init(cam: Int, width: Int, height: Int) {
        self.width = width; self.height = height
        name = "Replay CAM \(cam + 1) (scaling)"
        queue = DispatchQueue(label: "replay.scale.\(cam + 1)", qos: .userInteractive)
        scaler = OutputScaler(width: width, height: height)
    }

    /// Render thread: never waits. The caller closes `out` only after drain().
    func push(_ pb: CVPixelBuffer, to out: OpaquePointer, tick: Int64) {
        lock.lock(); let full = waiting >= 8; if !full { waiting += 1 }; lock.unlock()
        if full { lost(); return }
        queue.async { [self] in
            if let s = scaler.scale(pb) { mc_output_push_pixelbuffer(out, Unmanaged.passUnretained(s).toOpaque(), tick) } else { lost() }
            lock.lock(); waiting -= 1; lock.unlock()
        }
    }

    func drain() { queue.sync {} }

    private func lost() {
        lock.lock(); count += 1; let n = count; lock.unlock()
        let key = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()), name = name
        DispatchQueue.main.async { EncoderLoss.note(.replay, key: key, name: name, lost: n) }
    }
}

/// 3.0.2 Simple Delay: what a channel asks the operator (in the window, never a modal dialog).
enum ReplayDelayPending: Equatable, Codable {
    case change(seconds: Double)                                     // the channel is on air
    case live                                                        // LIVE on air
    case tooBig(seconds: Double, needed: Int64, usable: Int64, max: Double)
    case mode(delay: Bool)                                           // 3.0.2 review: Replay ↔ Simple Delay on air
}

/// 3.0.2: how much Replay really writes per camera. The larger of the last 3 minutes and the whole recording; up at once,
/// down slowly (1 % every 10 s), so the numbers and the longest delay do not jump about. Needs a minute of recording.
struct ReplaySizeMeter {
    static let audioTrack = 48_000.0 * 8           // bytes per second: stereo, 32 bit float
    private var key = "", run = ""
    private var rows: [(t: Double, bytes: Int64)] = []
    private var value: Double?                     // video bytes per second and camera
    private var changed = 0.0

    func perCamera(_ k: String) -> Double? { k == key ? value : nil }

    mutating func add(key k: String, run r: String, cameras: Int, written: Int64, now: Double) {
        if k != key || r != run { self = ReplaySizeMeter(); key = k; run = r }       // another camera, format or recording
        guard cameras > 0 else { self = ReplaySizeMeter(); return }                   // stopped
        if let l = rows.last, now - l.t < 0.9 { return }
        rows.append((now, written))
        guard let first = rows.first, now - first.t >= 60, written > first.bytes else { return }
        let n = Double(cameras), sound = Self.audioTrack * (n + 1)
        func rate(_ a: (t: Double, bytes: Int64)) -> Double { max(0, (Double(written - a.bytes) / (now - a.t) - sound) / n) }
        let recent = rows.first { now - $0.t <= 180 } ?? first
        let seen = max(rate(first), now - recent.t >= 60 ? rate(recent) : 0)
        if rows.count > 400 { rows.removeSubrange(1..<200) }                          // the first one stays: the whole recording
        guard let v = value else { value = seen; changed = now; return }
        if seen > v * 1.02 { value = seen; changed = now }
        else if seen < v * 0.98, now - changed >= 10 { value = max(seen, v * 0.99); changed = now }
    }
}

/// 3.0.2 Simple Delay: durations as people read them ("3시간 50분" / "3 h 50 min", "30초" / "30 s").
enum ReplayText {
    static func duration(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s >= 3600 {
            let h = Int(s / 3600), m = Int((s - Double(h) * 3600) / 60)
            return m > 0 ? Lf("%@시간", "\(h)") + " " + Lf("%@분", "\(m)") : Lf("%@시간", "\(h)")
        }
        if s >= 60 {
            let all = Int(s.rounded()), m = all / 60, r = all % 60      // 119.7 → 2 min, not "1 min 60 s"
            return r > 0 && m < 10 ? Lf("%@분", "\(m)") + " " + Lf("%@초", "\(r)") : Lf("%@분", "\(m)")
        }
        let t = s < 10 ? (s * 10).rounded() / 10 : s.rounded()       // 5.03 → "5", 4.96 → "5", 7.45 → "7.5"
        let v = t == t.rounded() ? "\(Int(t))" : String(format: "%.1f", t)
        return Lf("%@초", v)
    }
}

/// Replay A / Replay B: shows what its replay channel plays.
final class ReplayInput: InputSource {
    fileprivate var upcoming: [Upcoming] = []     // upcomingLock
    fileprivate let upcomingLock = NSLock()
    fileprivate var countsHolds = false           // upcomingLock
    fileprivate var givenThrough: UInt64 = 0      // upcomingLock: the tick whose picture the render thread took itself last
    fileprivate var lastPicture: UnsafeRawPointer?, hold = 0      // render thread; the slot keeps that picture alive until it has a new one
    var channel: Int { max(0, min(1, config.replayChannel)) }
    override func start() {
        ReplayEngine.shared.attach(self, channel: channel)
        postStatus(Int32(MC_STATE_RUNNING), channel == 0 ? "Replay A" : "Replay B")
    }
    override func stop() {
        ReplayEngine.shared.detach(self)
        dropPictures()
        audio.clear()
    }
}

extension ReplayInput {
    typealias Upcoming = (pb: CVPixelBuffer, due: UInt64, frame: Int64)

    /// 3.0.2: the pictures for the next render ticks, handed over early. If the player is late (a busy Mac), Program
    /// still gets the right frame instead of repeating one.
    func setUpcoming(_ u: [Upcoming]) {
        upcomingLock.lock(); upcoming = u; upcomingLock.unlock()
    }

    /// Nothing of before may go out any more, not even a picture that waits for its tick.
    func dropPictures() {
        upcomingLock.lock(); upcoming = []; countsHolds = false; video.clear(); upcomingLock.unlock()
    }

    /// The player's picture for tick `due`. `running` (a Delay or a replay that moves on with every tick): not when the render thread has taken that
    /// tick's picture itself already, or a later one. A player that was late put the older one back on air: one repeat, one skip.
    func show(_ pb: CVPixelBuffer, due: UInt64, running: Bool) {
        upcomingLock.lock(); defer { upcomingLock.unlock() }
        if running, givenThrough >= due { return }
        video.ingest(pixelBuffer: pb)
        upcoming.removeAll { $0.due <= due }
    }

    /// The player, end of its tick. `counts`: a running Delay, whose picture has to change with every tick from here on.
    func countHolds(_ counts: Bool) { upcomingLock.lock(); countsHolds = counts; upcomingLock.unlock() }

    /// Render thread, start of a tick, before the picture is picked. Only exactly on its tick: never an old one.
    func showUpcomingIfDue() {
        upcomingLock.lock()
        let now = VideoSlot.renderTickID, u = upcoming.first { $0.due == now }, counts = countsHolds
        upcoming.removeAll { $0.due <= now }
        if let u { video.ingest(pixelBuffer: u.pb); givenThrough = now }        // under the lock: dropPictures() cannot come in between
        upcomingLock.unlock()
        if let u { ReplayTrace.note(channel == 0 ? .rescue : .rescueB, u.frame) }
        // what goes out now, not what the player meant to do: the same picture as a tick ago is one that came late
        let pb = video.latest().map { UnsafeRawPointer(Unmanaged.passUnretained($0).toOpaque()) }
        hold = counts && pb != nil && pb == lastPicture ? hold + 1 : 0
        lastPicture = pb
        if hold > 0 { ReplayEngine.shared.noteHold(channel, hold) }
    }
}

/// QC only (API TestReplayTrace): when Program picks its pictures, when a frame is recorded, when Deck A hands one over.
enum ReplayTrace {
    enum Kind: Int { case pick = 0, hook, show, camStart, camHook, rescue, showB, rescueB, slowTick, early, earlyB, behind }
    nonisolated(unsafe) static var on = false
    private static let lock = NSLock()
    nonisolated(unsafe) private static var rows: [(Int, Double, Int64)] = []
    static func note(_ k: Kind, _ v: Int64) {
        guard on else { return }
        let t = CACurrentMediaTime()
        lock.lock(); rows.append((k.rawValue, t, v)); lock.unlock()
    }
    static func start() { mc_replay_slow_on(1); lock.lock(); rows.removeAll(); rows.reserveCapacity(400_000); lock.unlock(); on = true }
    static func dump(_ path: String) -> Bool {
        on = false
        _ = mc_replay_slow_dump(path + ".slow.csv")
        lock.lock(); let r = rows; rows = []; lock.unlock()
        let names = ["pick", "hook", "show", "camStart", "camHook", "rescue", "showB", "rescueB", "slowTick", "early", "earlyB", "behind"]
        let text = r.map { "\(names[$0.0]),\(String(format: "%.6f", $0.1)),\($0.2)" }.joined(separator: "\n")
        return (try? text.write(toFile: path, atomically: true, encoding: .utf8)) != nil
    }
}

/// Fast-changing Replay window state, observed only by the small views that show it.
final class ReplayLiveState: ObservableObject {
    @Published var channels = [ReplayChannelUI(), ReplayChannelUI()]
    @Published var status = ReplayStatus()
    /// ReplayMirror only: the main Mac's oldest and newest recorded frame.
    struct Reach: Equatable { var first: Int64 = -1, head: Int64 = -1 }
    @Published var reach = Reach()
}

final class ReplayEngine: ObservableObject {
    static let shared = ReplayEngine()
    static let cams = ReplaySettings.maxCameras
    // Store streams: 0…3 = CAM 1–4 video, 4 = program (master) audio, 5…8 = CAM 1–4 source audio.
    private static let audioStream = Int32(ReplaySettings.maxCameras)
    private static func camAudioStream(_ k: Int) -> Int32 { Int32(ReplaySettings.maxCameras + 1 + k) }
    private static let streamCount = Int32(ReplaySettings.maxCameras * 2 + 1)
    private static let silence: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 48_000 * 2)
        p.initialize(repeating: 0, count: 48_000 * 2)
        return p
    }()

    @Published var settings = ReplaySettings() { didSet { if settings != oldValue { settingsChanged(oldValue) } } }
    @Published private(set) var recording = false
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var events: [ReplayEvent] = []
    /// Deck positions (~10×/s) and status (1×/s) live in `live`, not in this object's own published state:
    /// otherwise every update rebuilt the whole Replay window, clip list included, on the main thread.
    let live = ReplayLiveState()
    var channelsUI: [ReplayChannelUI] { live.channels }
    private(set) var status: ReplayStatus {
        get { live.status }
        set { live.status = newValue }
    }
    @Published private(set) var pendingIn: Int64?
    @Published private(set) var aiClips: [UUID: ReplayAIClipState] = [:]
    /// Clip export (Replay › ⬇): progress 0…1 per event being exported, last result message.
    @Published private(set) var exports: [UUID: Double] = [:]
    @Published private(set) var exportMessage = ""
    let exportQueue = DispatchQueue(label: "replay.export", qos: .utility)
    var lastExportError = ""          // export queue only
    /// How slow motion is smoothed on this Mac (shown in the settings).
    @Published private(set) var aiInfo = ""
    /// Channels the transport buttons act on (A, B or both).
    @Published var selected: Set<Int> = [0]
    /// 3.0.2 Simple Delay: the question a channel shows (on-air change / LIVE, too long for the buffer).
    @Published var delayPending: [ReplayDelayPending?] = [nil, nil]

    /// Deck A / Deck B pictures for the replay window (filled even without Replay A/B inputs).
    let deckSlots = [VideoSlot(), VideoSlot()]

    weak var engine: SwitcherEngine?

    // MARK: State shared with the render thread / player queue (lock)
    private struct ChannelState {
        var live = true
        var camera = 0
        var playing = false
        var speed: Double = 1
        var reverse = false
        var pos: Double = 0
        var stopFrame: Int64?
        var eventNumber: Int?
        var shown: Int64 = -1
        var shownCamera = -1
        var shownSmooth = false
        var shownPos: Double = -1
        var smoothing = ""
        var gen = 0                 // bumped by every user change (player never overwrites a newer change)
        // 3.0.2 Simple Delay: plays the recording at head − target; the player keeps pos there
        var delay = false
        var target: Int64 = 0
        var held = false
        var building = false
        var locked = false
        // 3.0.8: a clip file of the other Mac instead of the recording (pos counts its pictures); one that is being opened
        var file: ReplayClipFile?, coming: ReplayClipFile?
        mutating func noFile() { file?.stop(); coming?.stop(); file = nil; coming = nil }
    }
    private struct AIClipRef {
        let id: UUID
        let inFrame: Int64
        let outFrame: Int64
        let camera: Int
        let store: OpaquePointer
    }
    private let lock = NSLock()
    private var ch = [ChannelState(), ChannelState()]
    private var inputsByChannel: [Int: [ReplayInput]] = [:]
    private var store: OpaquePointer?
    private var outs = [OpaquePointer?](repeating: nil, count: ReplayEngine.cams)
    /// 2.9.2 (lock): render hooks started / finished. renderHook pushes into the encoders it copied after
    /// letting go of the lock, so an encoder taken out of `outs` is closed only once every hook that might
    /// still hold it has finished (closing it mid-push freed it under the render thread).
    private var hooksStarted: UInt64 = 0, hooksFinished: UInt64 = 0
    private var sinks = [OpaquePointer?](repeating: nil, count: ReplayEngine.cams)
    private var feeds: [ReplayFeed] = []         // 3.0.2 (lock): one per CAM when the program is larger than 1080p, else empty
    private var recCameras = [UUID?](repeating: nil, count: ReplayEngine.cams)   // source of each CAM slot
    private var recSounds = [UUID?](repeating: nil, count: ReplayEngine.cams)    // lock: mixer feed each CAM slot records (nil = silence)
    private var tickSounds = [UUID?](repeating: nil, count: ReplayEngine.cams)   // lock: recSounds as this tick's mix was asked for
    private var soundWas = [UUID?](repeating: nil, count: ReplayEngine.cams)     // lock: … and recorded in the last tick
    private var recCodec = "h264"
    private var liveFrames = [CVPixelBuffer?](repeating: nil, count: ReplayEngine.cams)
    private var head: Int64 = -1                   // newest frame recorded
    private var clockAnchors: [(tick: Int64, time: Double)] = []
    private var needAnchor = true
    private var aiIndex: [AIClipRef] = []
    /// lock. Bumped by every scheduleAI/dropAI of an event: a render whose generation is no longer current is
    /// cancelled. (A set of cancelled ids lost the cancel when the camera changed mid-render: dropAI inserted,
    /// scheduleAI removed it at once, and the stale render published a clip that was then never closed.)
    private var aiGeneration: [UUID: Int] = [:]
    private var aiEpoch = 0
    private var playerSmooth = true
    private var playerAI = true
    private var playerAudioFollow = true
    private var fps: Double = 59.94
    private var format = VideoFormat.defaultFormat
    private let encoderCloses = DispatchGroup()     // encoder closes in flight (they still write into the store)
    private var reportedDrops: Int64 = 0            // main thread: store drop / write-error counts already reported
    private var reportedWriteErrors: Int64 = 0
    private var reportedRefused: Int64 = 0
    private var reportedDead = 0
    private var refusedAt = -1.0e9                  // when the last packet was refused: the warning goes 10 s later
    /// Main thread: the render thread was started anew, its frame numbers begin at 0 again (startRecording).
    private var framesRestarted = false
    func frameNumbersRestart() { framesRestarted = true }

    // player
    /// The decks' clock: it never waits for a deck. What has to come after a running tick goes to the deck's own queue (Deck).
    private let queue = DispatchQueue(label: "replay.player", qos: .userInteractive)
    /// After 3.0.4: a deck plays on its own queue. Both took turns on one: what B read or decoded after a jump (0.6 s while the
    /// disk changed files) held up the Delay on A.
    private final class Deck {
        let c: Int
        let queue: DispatchQueue
        let kick: DispatchSourceUserDataAdd
        var due = 0                             // ReplayEngine.lock: frames to move on
        var ticks = 0                           // ReplayEngine.lock: the same in Program ticks (a clip file has a rate of its own)
        // the rest: `queue`
        var recording: [Bool] = []              // CAMs being recorded, as of this tick
        var decoder: OpaquePointer?, decoderKind = -1, aiDecoder: OpaquePointer?
        var cache: [(frame: Int64, cam: Int, pb: CVPixelBuffer)] = []
        var sound = SoundOut()
        var readsAhead = true                   // false: no thread to be had, the deck reads the disk itself
        var began: Int?                         // Delay: the ChannelState.gen whose first picture is on air (or half a second late); from then on a picture can be late
        var gen = -1, waits = 0, silent = 0     // Delay: the gen of this tick; ticks it has waited for its first picture, for its first sound
        var gaps: [(from: Int64, to: Int64)] = [], camGaps: [[(from: Int64, to: Int64)]] = [], camFed: [Int64] = []       // recordingGaps …, as of this tick
        var was: Int64 = -1                     // Delay: the frame of the last tick
        var head: Int64 = -1, leapt: Int64 = 0  // the newest frame at the last tick; how far recording again after a pause moved every delay on
        var qcTicks = 0
        var file: ReplayClipFile?, fileWaits = 0        // the clip file it plays; ticks its next picture has been missing
        init(_ c: Int) {
            self.c = c
            queue = DispatchQueue(label: c == 0 ? "replay.deck.A" : "replay.deck.B", qos: .userInteractive)
            kick = DispatchSource.makeUserDataAddSource(queue: queue)
        }
        func records(_ cam: Int) -> Bool { recording.indices.contains(cam) && recording[cam] }
        func has(_ f: Int64, _ cam: Int) -> Bool { cache.contains { $0.frame == f && $0.cam == cam } }
        /// Nothing is missing: Replay did not record then (a camera's first picture comes a little after its first sound).
        func paused(_ f: Int64, got: Int64, cam: Int) -> Bool {
            guard camGaps.indices.contains(cam), camFed.indices.contains(cam) else { return false }
            return f > camFed[cam] || (gaps + camGaps[cam]).contains { got < $0.from && f >= $0.from && f < $0.to + 60 }
        }
    }
    private let decks = [Deck(0), Deck(1)]
    /// After the ticks that are running now, on both decks. Waits for nothing.
    private func afterTicks(_ work: @escaping () -> Void) { decks[0].queue.async { self.decks[1].queue.async(execute: work) } }

    private let lateLock = NSLock()             // a leaf: the render thread takes it
    private var late = [ReplayLate(), ReplayLate()]
    private var lateLogged = [ReplayLate(), ReplayLate()]       // main thread
    /// Since HongMix started, A then B.
    var lateReads: [ReplayLate] { lateLock.lock(); defer { lateLock.unlock() }; return late }
    /// Render thread: the picture on air stays for the `run`-th extra tick.
    fileprivate func noteHold(_ c: Int, _ run: Int) {
        lateLock.lock(); late[c].pictures += 1; late[c].longest = max(late[c].longest, run); lateLock.unlock()
    }
    private func noteSoundGap(_ c: Int, _ frames: Int) { lateLock.lock(); late[c].sound += frames; lateLock.unlock() }
    /// Main thread, about once a second: the frame-loss notice, the totals, one log line for both decks.
    private func reportLate() {
        let now = lateReads
        guard now != lateLogged else { return }
        var text: [String] = []
        for c in 0..<2 where now[c] != lateLogged[c] {
            let name = c == 0 ? "Replay A" : "Replay B", was = lateLogged[c]
            EncoderLoss.note(.delay, key: UInt(1 + c), name: name, lost: Int64(now[c].pictures))
            EncoderLoss.note(.delaySound, key: UInt(3 + c), name: name, lost: Int64(now[c].sound))
            text.append("\(name): \(now[c].pictures - was.pictures) picture(s) shown again, \(now[c].sound - was.sound) frame(s) of sound missing (since start: \(now[c].pictures), longest \(now[c].longest), sound \(now[c].sound))")
        }
        lateLogged = now
        AppLog.info("DELAY LATE: " + text.joined(separator: "; "))
    }
    private var timer: DispatchSourceTimer?
    /// 3.0.2: the render clock drives the player (renderHook, right after a frame is recorded). Its own timer ran at
    /// the same rate but at a random distance from the render tick: when the two fell close together, a delayed or
    /// replayed picture missed its tick every now and then (one frame repeated, the next one skipped, on air).
    private var kick: DispatchSourceUserDataAdd?    // lock
    private var lastHook: CFTimeInterval = 0        // lock; when the render thread last came by
    private var hookTickID: UInt64 = 0              // lock; VideoSlot.renderTickID of that tick
    static let qcTimerOnly = ProcessInfo.processInfo.environment["HONGMIX_QC_REPLAY_TIMER"] == "1"   // QC A/B: the old clock
    private static let qcLateMs = UInt32(ProcessInfo.processInfo.environment["HONGMIX_QC_REPLAY_LATE_MS"] ?? "") ?? 0   // QC: a busy Mac
    /// 3.0.2: a deck that has caught up with the recording cannot show the newest picture: it is still being compressed (3
    /// pictures as a rule; 11 to 12 with nine HEVC encoders at work). Asking too early gave the picture before it: one
    /// repeated, the next one skipped. Every tick notes how far the recording of each camera is behind; a deck stays one
    /// picture further back than the worst of the last 10 to 20 s, and from the start no less than the most measured for the
    /// format. Both decks share one distance, so A and B at the edge show the same moment. At the edge it only ever steps back: closing up again
    /// would skip pictures on air. That waits until the user moves the deck or it has left the edge.
    /// An encoder has at most 60 pictures waiting (VQ_SLOTS; 49 measured with nine H.264 encoders, which lost pictures by then).
    /// Further back the deck does not go: it then shows the newest picture there is.
    private static let edgeMost: Int64 = 62
    private static func edgeStart(_ kind: Int) -> Int64 { kind == 1 || kind == 3 ? 6 : 12 }       // most measured on 282: ProRes 5, H.264 and HEVC 12 (nine encoders)
    nonisolated(unsafe) static var qcEdge: Int64?   // QC: TestReplayTrace Value=edge=<pictures> (0 = as before)
    private var behind: Int64 = 0, atEdge: [(pos: Double, cam: Int)?] = [nil, nil]      // lock
    private var lagNow = [Int64](repeating: 0, count: ReplayEngine.cams), lagBefore = [Int64](repeating: 0, count: ReplayEngine.cams), lagTicks = 0
    /// Player queue, each tick, for the cameras being recorded (`h` = the tick just taken in).
    private func noteLag(_ st: OpaquePointer, _ h: Int64) {
        lagTicks += 1
        if lagTicks >= Int(10 * fps) { lagTicks = 0; lagBefore = lagNow; lagNow = lagNow.map { _ in 0 } }
        for k in 0..<Self.cams where recCams[k] {
            let last = mc_replay_store_newest(st, Int32(k))
            if last >= 0, h - last <= Self.edgeMost { lagNow[k] = max(lagNow[k], h - last) }
        }
    }
    /// Start of a tick: one distance for both decks. `states` before they move.
    private func setBehind(_ st: OpaquePointer, _ h: Int64, _ states: [ChannelState], _ kind: Int) {
        if let q = Self.qcEdge { behind = q; return }
        for c in 0..<2 {        // the user moved it, or changed its angle
            if let e = atEdge[c], states[c].live || states[c].delay || !states[c].playing || e.pos != states[c].pos || e.cam != min(states[c].camera, Self.cams - 1) { atEdge[c] = nil }
        }
        let held = atEdge.compactMap { $0?.cam }
        if held.isEmpty {       // any camera may be picked next: the slowest one counts
            behind = min(Self.edgeMost, max(Self.edgeStart(kind), (0..<Self.cams).map { recCams[$0] ? max(lagNow[$0], lagBefore[$0]) + 1 : 0 }.max() ?? 0))
            return
        }
        for k in held where recordingCam(k) {
            let last = mc_replay_store_last(st, Int32(k))
            if last >= 0, h - last > behind, behind < Self.edgeMost {
                behind = min(Self.edgeMost, h - last)
                ReplayTrace.note(.behind, behind)
            }
        }
    }
    private var deckTight = false                   // lock: the last thing logged about it
    private var onAirDeck = [false, false]          // lock: what delayOnAir said last (main thread, once a second)
    private var earlyCount = 0, gapCount = 0        // lock: pictures asked for too early / never recorded (an older one stands in)
    private static let ahead: Int64 = 3             // pictures (and frames of sound) in reserve against a late player
    private let slowLock = NSLock()                 // pool, blender, rtAI: slow motion only, both decks (a Delay never waits for it)
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private let blender = FrameBlender()
    private var rtAI: AIInterpolator?              // slowLock (fast Macs)
    private var uiCounter = 0
    private var back = ReplayReturn()              // main thread: where Program goes when the clip that was taken ends
    private var backWatch: AnyCancellable?
    private var statusTimer: Timer?

    // background AI
    private let aiQueue = DispatchQueue(label: "replay.ai", qos: .utility)          // clip renders (cancel fast)
    private let pictureQueue = DispatchQueue(label: "replay.pictures", qos: .utility)
    private let aiLoadQueue = DispatchQueue(label: "replay.ai.load", qos: .utility) // ML model loading (slow)
    private var bgAI: AIInterpolator?              // lock; used only on aiQueue
    private var aiPreparedSize = (0, 0)            // lock

    var frameRate: Double { fps }

    // MARK: Inputs

    func attach(_ input: ReplayInput, channel: Int) {
        lock.lock()
        var list = inputsByChannel[channel] ?? []
        if !list.contains(where: { $0 === input }) { list.append(input) }
        inputsByChannel[channel] = list
        lock.unlock()
        // The player hands over only new pictures: an input made anew (renamed) while the deck stands or a Delay holds or builds up
        // stayed black. It starts with the picture its deck shows.
        decks[max(0, min(1, channel))].queue.async { [weak self, weak input] in
            guard let self, let input, self.deckSlots.indices.contains(channel), let pb = self.deckSlots[channel].latest() else { return }
            self.lock.lock(); let there = self.inputsByChannel[channel]?.contains { $0 === input } ?? false; self.lock.unlock()
            if there { input.video.ingest(pixelBuffer: pb) }
        }
        startPlayer()
        publishUI()
    }

    func detach(_ input: ReplayInput) {
        lock.lock()
        for k in inputsByChannel.keys { inputsByChannel[k]?.removeAll { $0 === input } }
        lock.unlock()
        publishUI()
    }

    /// Render thread: replay needs camera frames this tick — while recording, or when a deck shows a
    /// live angle (replay window open or a Replay A/B input exists). Idle replay costs no GPU time.
    var wantsFrames: Bool {
        lock.lock(); defer { lock.unlock() }
        guard store != nil else { return false }
        if outs.contains(where: { $0 != nil }) { return true }
        let seen = windowVisible || macWatches || CACurrentMediaTime() - picturesAskedAt < 1
        let liveDeck = ch.indices.contains { ch[$0].live && (seen || !(inputsByChannel[$0] ?? []).isEmpty) }
        return liveDeck
    }

    /// What CAM slot `k` records as its sound now (peak, falling 20 dB a second); not recording: the mixer's meter of that feed.
    func camLevel(_ k: Int) -> (Float, Float) {
        lock.lock()
        let rec = outs[k] != nil, l = camLevels[k], feed = recSounds[k]
        lock.unlock()
        if rec { return l }
        guard let feed, let m = engine?.audioMixer else { return (0, 0) }
        return ReplayCamSound.bus(of: feed).map { m.busMeter($0) } ?? m.meter(for: feed)
    }
    private var camLevels = [(Float, Float)](repeating: (0, 0), count: ReplayEngine.cams)   // lock

    /// Changes with every new recording buffer: frame numbers start again.
    var recordingNumber: Int { lock.lock(); defer { lock.unlock() }; return aiEpoch }

    private var windowVisible = false
    private var macWatches = false                  // lock: a sub Mac's window shows this Replay
    private var picturesAskedAt = -1.0e9            // lock: a MultiView shows Replay cells
    private var slotIDs = [UUID?](repeating: nil, count: ReplayEngine.cams)     // lock: settings.slots
    private var sendsCode = false                   // lock
    /// The replay window reports whether its deck monitors are on screen.
    func setWindowVisible(_ on: Bool) {
        lock.lock(); windowVisible = on; lock.unlock()
        if on { startPlayer() }
    }

    /// Render thread, once a tick before the mix: the mixer feeds (pre-fader inputs, buses) the recording CAMs need in this
    /// tick's renderHook; one that was just changed fades out once more.
    func tickAudioIDs() -> Set<UUID> {
        lock.lock(); defer { lock.unlock() }
        tickSounds = recSounds
        var ids = Set<UUID>()
        for k in 0..<Self.cams where outs[k] != nil {
            if let id = recSounds[k] { ids.insert(id) }
            if let id = soundWas[k] { ids.insert(id) }
        }
        return ids
    }

    /// Main thread: the feeds of the CAMs, after a change of source, sound or inputs.
    func updateSounds() {
        let sounds = settings.sounds, slots = settings.slots, e = engine
        let feeds = (0..<Self.cams).map { k in sounds[k].feed(camera: slots[k]) { e?.input(withID: $0) != nil } }
        lock.lock(); recSounds = feeds; lock.unlock()
    }

    /// CAM slot `k` records this as its sound (while recording: from the next frame, faded over 5 ms).
    func setSound(_ k: Int, _ s: ReplayCamSound) {
        guard k >= 0, k < Self.cams else { return }
        var a = ReplaySettings.normalized(settings.cameraAudio)
        a[k] = s.text
        settings.cameraAudio = a
    }

    /// Inputs the render hook asks a frame for this tick (CAM slots with a source).
    var renderCameraIDs: [UUID] {
        lock.lock(); defer { lock.unlock() }
        return recCameras.compactMap { $0 }
    }

    /// Sources of the current recording, CAM 1–4 (nil = empty).
    var recordingSlots: [UUID?] {
        lock.lock(); defer { lock.unlock() }
        return recCameras
    }

    // MARK: Sources (CAM 1–4)

    /// Assigns an input to a CAM slot (nil clears it). An input already used by another slot moves.
    func setSource(_ slot: Int, _ id: UUID?) {
        guard slot >= 0, slot < Self.cams else { return }
        var ids = ReplaySettings.normalized(settings.cameraIDs)
        if let id = id {
            for k in ids.indices where ids[k] == id.uuidString { ids[k] = "" }
            ids[slot] = id.uuidString
        } else {
            ids[slot] = ""
        }
        var next = settings
        next.cameraIDs = ids
        next.cameraAudio = ReplaySettings.normalized(next.cameraAudio)
        for k in ids.indices where ids[k].isEmpty { next.cameraAudio[k] = "" }     // an emptied CAM starts again with its own sound
        settings = next
    }

    /// CAM slot (0…3) an input is assigned to.
    func slot(of id: UUID) -> Int? {
        settings.slots.firstIndex(where: { $0 == id })
    }

    private func settingsChanged(_ old: ReplaySettings) {
        lock.lock()
        playerSmooth = settings.smoothSlow
        playerAI = settings.aiSlow
        playerAudioFollow = settings.audioFollowsCamera
        slotIDs = settings.slots
        lock.unlock()
        if settings.slots != old.slots && !loadingProject { applySlots() }
        else if settings.cameraAudio != old.cameraAudio { updateSounds() }
        if settings.delayMode != old.delayMode { syncDelayModes() }
        else if settings.delaySeconds != old.delaySeconds && !rememberingDelay {   // 3.0.2 review: a loaded project's delay
            for c in 0..<2 where settings.delayMode[c] {
                let f = Int64((settings.delaySeconds[c] * fps).rounded())
                lock.lock(); let t = ch[c].target; lock.unlock()
                if t != f { setTarget(c, frames: f) }
            }
        }
        if settings.aiSlow && !old.aiSlow { prepareAI() }
        if settings.keepGB != old.keepGB || settings.folder != old.folder {     // applies at once, also while recording
            keepShort = nil
            shrinkTo = nil
            decideKeep()
            if settings.keepGB > old.keepGB, recording, let free = cachedFreeSpace(), free < keepBytes(free) {
                shrinkTo = max(0, usedBytes() - (keepBytes(free) - free))
            }
        }
        refreshLimit()
    }

    /// 3.0.2, main thread: a project opens. Its inputs do not exist yet, so the cameras wait for projectInputsReady (looked up
    /// now, none was found and every encoder closed while REC stayed lit). nil = an empty project: the settings stay.
    func loadProject(_ r: ReplaySettings?) {
        loadingProject = true
        lateStart.cancel()
        if let r { settings = r }
        // LIVE and Hold are not saved. Same settings as before = settingsChanged did nothing: the delay is set here.
        for c in 0..<2 where settings.delayMode[c] {
            let f = Int64((settings.delaySeconds[c] * fps).rounded())
            lock.lock()
            if r != nil { ch[c].camera = settings.delayCamera[c] }
            let again = ch[c].target != f || ch[c].held
            lock.unlock()
            if again { setTarget(c, frames: f) }
            delayPending[c] = nil
            decks[c].queue.async { self.deckSlots[c].clear() }       // what the last project showed (LIVE, maybe) is not for this one's inputs
        }
    }
    private var loadingProject = false

    /// The project's inputs are there: Replay goes on with its cameras. None of them records: REC goes off and says so.
    func projectInputsReady() {
        loadingProject = false
        applySlots()
        guard recording else { return }
        lock.lock(); let any = outs.contains { $0 != nil }; lock.unlock()
        if any { return }
        stopRecording()
        let t = L("리플레이 녹화를 멈췄습니다: 이 프로젝트에 녹화할 리플레이 카메라가 없습니다")
        engine?.blackbox.record(.outputError, t)
        engine?.lastMessage = t
    }

    /// While recording, start/stop per-slot encoders so a source can be added, swapped or removed live.
    private func applySlots() {
        guard let e = engine else { return }
        updateSounds()
        let want = settings.slots.map { id in id.flatMap { e.input(withID: $0) != nil ? $0 : nil } }
        lock.lock()
        let st = store
        if st != nil { recCameras = want }
        let current = outs
        lock.unlock()
        guard recording, let st = st else { return }
        var closing: [(OpaquePointer, OpaquePointer?)] = []
        for k in 0..<Self.cams {
            if want[k] != nil && current[k] == nil {
                if let (o, s) = openEncoder(slot: k, store: st) {
                    lock.lock(); outs[k] = o; sinks[k] = s; lock.unlock()
                }
            } else if want[k] == nil, let o = current[k] {
                lock.lock(); let s = sinks[k]; outs[k] = nil; sinks[k] = nil; lock.unlock()
                closing.append((o, s))
            }
        }
        if !closing.isEmpty {
            let mark = hooksMark()
            lock.lock(); let scale = feeds; lock.unlock()
            encoderCloses.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                if self.waitForHooks(mark, store: st) {
                    scale.forEach { $0.drain() }
                    for (o, s) in closing { Self.closeEncoder(o, nil); if let s = s { mc_replay_sink_free(s) } }
                }
                self.encoderCloses.leave()
            }
        }
        refreshStatus()
    }

    // MARK: Recording

    /// 3.0.2: Replay records at most 1080p worth of pixels (counted in pixels, so vertical programs too), at the
    /// program's frame rate. 4K on several cameras at once is more than the Mac's video encoder keeps up with.
    static func recordFormat(_ f: VideoFormat) -> VideoFormat {
        let limit = 1920 * 1080
        guard f.width * f.height > limit else { return f }
        let k = (Double(limit) / Double(f.width * f.height)).squareRoot()
        var r = f
        r.width = Int((Double(f.width) * k).rounded()) & ~1
        r.height = Int((Double(f.height) * k).rounded()) & ~1
        return r
    }

    private func openEncoder(slot k: Int, store st: OpaquePointer) -> (OpaquePointer, OpaquePointer?)? {
        guard let sink = mc_replay_sink_new(st, Int32(k)) else { return nil }
        var cfg = mc_output_config()
        cfg.width = Int32(format.width); cfg.height = Int32(format.height)
        cfg.fps_num = Int32(format.fpsNum); cfg.fps_den = Int32(format.fpsDen)
        cfg.video_kbps = settings.encoderKbps
        cfg.audio_kbps = 64
        cfg.keyint_frames = 1                   // intra-only: every frame decodes on its own
        cfg.hardware = 1
        cfg.pixelbuffer_input = 1
        cfg.packet_cb = mc_replay_sink_cb
        cfg.packet_user = UnsafeMutableRawPointer(sink)
        cfg.priority = 1                        // 3.0.2: raised by renderHook for a camera that is or will be on air
        let u = strdup("replay:"), f = strdup("null"), v = strdup(recCodec)
        cfg.url = UnsafePointer(u); cfg.format = UnsafePointer(f); cfg.video_codec = UnsafePointer(v)
        let h = mc_output_open(&cfg, nil, nil)
        free(u); free(f); free(v)
        guard let h = h else { mc_replay_sink_free(sink); return nil }
        return (h, sink)
    }

    func startRecording() -> String? {
        guard let e = engine else { return "Engine not ready" }
        if recording { return nil }
        EncoderTestRun.shared.stopForWork()
        if clearing { return L("리플레이를 지우는 중입니다 — 잠시 뒤 다시 누르세요") }
        let slots = settings.slots.map { id in id.flatMap { e.input(withID: $0) != nil ? $0 : nil } }
        guard slots.contains(where: { $0 != nil }) else { return L("리플레이 소스(CAM 1–4)를 먼저 고르세요") }
        let fmt = Self.recordFormat(e.format)
        // before the old buffer is closed. A disk that hangs froze the whole app here.
        let folder = settings.folderPath, id = lateStart.ask()
        guard let made = SlowDisk.makeFolder(folder, late: { [weak self] in        // it was asleep: starts now
            guard let self, self.lateStart.take(id), !self.recording, self.settings.folderPath == folder else { return }
            if let err = self.startRecording() { self.engine?.lastMessage = err }
        }) else { startBusy = false; return SlowDisk.noAnswer(folder, startsLate: true) }
        lateStart.cancel()
        if !made { startBusy = false; return Lf("리플레이 폴더를 만들 수 없음: %@", folder) }
        lock.lock()
        // 3.0.2: the store takes rising frame numbers only. Counted from 0 again (new render thread) = a new store, also when
        // the recorded size stays the same (4K and 1080p programs both record 1080p).
        let sameSetup = store != nil && !framesRestarted && recCodec == settings.codec && format.width == fmt.width && format.height == fmt.height
            && format.fpsNum == fmt.fpsNum && format.fpsDen == fmt.fpsDen
        lock.unlock()
        // 2.9.3: never wait long on the main thread for encoders still closing (a stuck one: up to 10 s)
        // 2.9.5: the old buffer is closed and deleted in the background (closeStore): never waits here. New
        // encoders still wait until the old ones have closed (hardware encoder sessions): the caller retries.
        if !sameSetup {
            guard encoderCloses.wait(timeout: .now()) == .success else {
                startBusy = true; return L("리플레이 인코더를 정리하는 중 — 잠시 뒤 다시 누르세요")
            }
            closeStore()
        }
        startBusy = false
        format = fmt
        let oldFps = fps
        fps = fmt.fps
        ratesChanged()
        if oldFps != fps {      // 3.0.2: a Simple Delay is kept in frames: the same seconds at the new rate
            lock.lock()
            for c in 0..<2 where ch[c].delay { ch[c].target = Int64((Double(ch[c].target) / oldFps * fps).rounded()) }
            lock.unlock()
        }
        if !sameSetup {
            // 2.9.3: after a store was left open (abandoned encoder) its writer may still use "session":
            // the next one gets a folder of its own. 2.9.5: the same while the old one is still being deleted
            // in the background (it would delete the new files of the same name).
            let dir = sessionDir(in: folder)
            // The store's writer thread does the disk I/O; this queue absorbs disk stalls (~2.5 s at full
            // bitrate for all CAM slots, which can be added live) before packets get dropped.
            let perSecond = settings.kbpsPerCamera(width: fmt.width, height: fmt.height, fps: fmt.fps) * 1000 / 8
                * Double(Self.cams) + 48_000 * 8 * Double(Self.cams + 1)
            let queueBytes = Int64(min(512e6, max(64e6, perSecond * 2.5)))
            guard let st = mc_replay_store_open2(dir, Self.streamCount, Int32((Self.segmentSeconds * fps).rounded()), queueBytes, 0) else {
                return L("리플레이 저장소를 열 수 없음")
            }
            storeDir = dir
            openFolder = folder
            lock.lock()
            store = st
            framesRestarted = false
            reportedDrops = 0
            reportedWriteErrors = 0
            reportedRefused = 0
            reportedDead = 0
            refusedAt = -1.0e9
            recCodec = settings.codec
            liveFrames = Array(repeating: nil, count: Self.cams)
            head = -1
            clockAnchors = []
            lock.unlock()
            events.removeAll()
            pendingIn = nil; pendingChannel = nil
        }
        let needScale = fmt.width != e.format.width || fmt.height != e.format.height
        lock.lock()
        if !needScale { feeds = [] }
        else if feeds.first.map({ $0.width != fmt.width || $0.height != fmt.height }) ?? true {
            feeds = (0..<Self.cams).map { ReplayFeed(cam: $0, width: fmt.width, height: fmt.height) }
        }
        recCameras = slots
        soundWas = Array(repeating: nil, count: Self.cams)
        if !sameSetup {      // a camera without a source any more: back to the first one, as before
            for c in 0..<2 where !ch[c].delay && (!slots.indices.contains(ch[c].camera) || slots[ch[c].camera] == nil) { ch[c].camera = 0 }
        }
        needAnchor = true
        let st = store
        lock.unlock()
        guard let st = st else { return L("리플레이 저장소를 열 수 없음") }
        var opened = 0
        for k in 0..<Self.cams where slots[k] != nil {
            if let (o, s) = openEncoder(slot: k, store: st) {
                lock.lock(); outs[k] = o; sinks[k] = s; lock.unlock()
                opened += 1
            }
        }
        guard opened > 0 else { return L("리플레이 인코더를 시작할 수 없음") }
        recSizeKey = sizeKey(fmt)
        sizeMeter = ReplaySizeMeter()
        recording = true
        recordingStartedAt = Date()
        keepShort = nil
        shrinkTo = nil
        // how much is free has to be measured now: the last figure can be from the last time a Replay window was open
        freeLock.lock(); freeValue = nil; freeLock.unlock()
        lastLimitRefresh = .distantPast
        refreshLimit()
        startPlayer()
        prepareAI()
        if statusTimer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshStatus() }
            RunLoop.main.add(t, forMode: .common)
            statusTimer = t
        }
        return nil
    }

    private var lateStart = LateStart()
    func stopRecording() {
        lateStart.cancel()
        guard recording else { return }
        keepShort = nil
        shrinkTo = nil
        lock.lock()
        let o = outs, s = sinks, scale = feeds
        outs = Array(repeating: nil, count: Self.cams)
        sinks = Array(repeating: nil, count: Self.cams)
        let mark = hooksStarted
        let st = store
        lock.unlock()
        recording = false
        encoderCloses.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            if self.waitForHooks(mark, store: st) {
                scale.forEach { $0.drain() }
                for (k, h) in o.enumerated() { if let h { Self.closeEncoder(h, k) } }   // flushes the last frames into the store
                for k in s.compactMap({ $0 }) { mc_replay_sink_free(k) }
            }
            self.encoderCloses.leave()
        }
        refreshStatus()
    }

    /// Deletes all recorded footage and events.
    /// 2.9.5: the buffer is detached at once and deleted in the background (closeStore); a restarted recording
    /// writes into a folder of its own meanwhile, so it never waits for the old encoders or a slow disk.
    func clearAll() {
        if clearing { return }
        let was = recording
        stopRecording()
        clearing = true
        closeStore()
        clearing = false
        events.removeAll()
        pendingIn = nil; pendingChannel = nil
        refreshStatus()
        if was { restartRecording() }
    }

    /// Starts recording again once the old encoders have closed (retried every 0.5 s for up to ~15 s, never
    /// blocking the main thread). `failure`: message format for a start that did not work.
    private func restartRecording(failure: String = "%@") {
        func attempt(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if self.recording { return }
                let err = self.startRecording()
                if err != nil, self.startBusy, left > 0 { attempt(left - 1); return }
                if let err { self.engine?.lastMessage = String(format: failure, err) }
            }
        }
        attempt(30)
    }

    /// 2.9.3: the program format changed — record again in the new one, once the old encoders have closed
    /// (retried for up to ~15 s, never blocking the main thread).
    func restartForNewFormat() {
        ratesChanged()
        guard recording else { return }
        stopRecording()
        func attempt(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if self.recording { return }
                let err = self.startRecording()
                if err != nil, self.startBusy, left > 0 { attempt(left - 1); return }
                // 2.9.4: say so when replay could not start again in the new format (it stayed off silently)
                if let err { self.engine?.lastMessage = Lf("리플레이를 새 포맷으로 다시 시작하지 못했습니다: %@", err) }
            }
        }
        attempt(30)
    }

    /// Quit (Settings › Storage › clear the replay buffer on quit): stop recording, let the encoders finish, delete
    /// the buffer files. Called after the render loop stopped, so nothing writes into the store any more.
    func finishForQuit() {
        stopRecording()
        closeStore()
        // quit only: the files must be gone before the process exits (bounded, as before: encoders up to ~10 s)
        // 3.0.2: with what is left of the quit's 15 s, at least 3; what is not deleted by then goes at the next start
        let t = max(3, QuitScreen.left)
        QuitScreen.wait("replay buffer", atMost: t) {
            if self.storeCloses.wait(timeout: .now() + t) == .timedOut { AppLog.info("Quit: the replay buffer is deleted at the next start") }
        }
    }

    /// 3.0.2, main thread: Replay records and for 3 s every write failed and nothing reached the disk (RecordingStop).
    private(set) var fault: (text: String, n: Int)?
    private var faultSeen: (store: OpaquePointer?, written: Int64, errors: Int64, seconds: Int) = (nil, 0, 0, 0)
    private var faults = 0
    private func noteFault(_ st: OpaquePointer, written: Int64, errors: Int64) {
        guard recording else { fault = nil; faultSeen = (st, written, errors, 0); return }
        if faultSeen.store != st || written > faultSeen.written { fault = nil; faultSeen = (st, written, errors, 0); return }
        guard errors > faultSeen.errors else { return }         // blocked is not failed
        faultSeen.errors = errors; faultSeen.seconds += 1
        if faultSeen.seconds >= 3, fault == nil { faults += 1; fault = ("리플레이 쓰기 실패", faults) }
    }

    /// 3.0.2: something recorded is there to lose.
    var hasFootage: Bool {
        lock.lock(); defer { lock.unlock() }
        if !aiIndex.isEmpty { return true }
        guard let st = store else { return false }
        let first = firstFrame(st)
        return first >= 0 && head >= first
    }

    /// 3.0.2: opening this project really deletes it: Replay is recording and has to start a new buffer there
    /// (every format change does: see restartForNewFormat, startRecording. Without a camera in the new project the old buffer stays).
    func isDeleted(opening p: ProjectFile, from now: VideoFormat) -> Bool {
        let f = VideoFormat.preset(id: p.formatID)
        guard recording, f != now, let r = p.replay, hasFootage else { return false }
        let ids = Set(p.inputs.map(\.id))
        return r.slots.contains(where: { $0.map(ids.contains) ?? false })
    }

    /// A replay buffer is open (recording, or footage kept for playback).
    var hasStore: Bool {
        lock.lock(); defer { lock.unlock() }
        return store != nil
    }

    /// 2.9.5: closes the replay buffer without blocking the main thread (before: up to 0.3 s / 10 s on main, plus
    /// a running clip export and the file deletion on a stalled disk). The store is detached here at once (the
    /// render hook and the player stop using it under `lock`); the rest runs in order on `closeQueue`:
    /// player decoders closed, running AI renders / exports end (epoch), encoders still flushing into the store
    /// finish (`encoderCloses`), then the store and its files go. A store an encoder was abandoned on (stuck
    /// render hook, see waitForHooks) is still never freed (leaked by design) and its folder is never reused.
    private func closeStore() {
        openFolder = nil
        lock.lock()
        let st = store
        store = nil
        recCameras = Array(repeating: nil, count: Self.cams)
        liveFrames = Array(repeating: nil, count: Self.cams)
        head = -1
        clockAnchors = []
        let clips = aiIndex
        aiIndex = []
        aiEpoch += 1
        for i in 0..<2 {
            let old = ch[i]
            if old.file != nil || old.coming != nil, !settings.delayMode[i] { continue }        // not this recording's: it plays on
            ch[i] = ChannelState()
            ch[i].gen = old.gen + 1        // never one a running tick, a cue or the late count still knows
            ch[i].camera = old.camera      // 3.0.2: the camera chosen for A / B stays (startRecording checks it still has a source)
            // 3.0.2: a Simple Delay channel stays one across a new recording (start, clear, format change):
            // re-armed from its saved delay, waiting ("building") until the new recording reaches it
            if settings.delayMode[i] {
                ch[i].delay = true; ch[i].live = false; ch[i].camera = old.camera; ch[i].locked = old.locked
                ch[i].target = old.delay ? old.target : Int64((settings.delaySeconds[i] * fps).rounded())
                ch[i].building = ch[i].target > 0
            }
        }
        recordingGaps = []; camGaps = Array(repeating: [], count: Self.cams); camFed = Array(repeating: -1, count: Self.cams)
        lock.unlock()
        aiClips = [:]
        let dir = storeDir
        if st != nil { closingDirs.insert(dir) }
        storeCloses.enter()
        closeQueue.async {
            // decoders first: a long export must not leave the player on the old buffer's decoders
            self.closeDecoders()
            self.aiQueue.sync {}      // a running clip render sees the new epoch within one frame and stops
            self.exportQueue.sync {}  // a running clip export too (same epoch check)
            self.pictureQueue.sync {} // … and a clip picture
            self.closeDecoders()      // (one the player opened meanwhile from an AI clip)
            for clip in clips { mc_replay_store_close(clip.store, 1) }
            var leaked = false
            if let st {
                // encoders still flushing write into the store from their threads: let them finish first
                while self.encoderCloses.wait(timeout: .now() + 10) == .timedOut {
                    NSLog("[replay] buffer close: encoders still closing after 10 s — waiting")
                }
                self.lock.lock(); leaked = self.abandonedStores.remove(st) != nil; self.lock.unlock()
                if leaked { NSLog("[replay] store kept open (an encoder could not be closed)") }
                else { mc_replay_store_close(st, 1) }
            }
            self.storeCloses.leave()
            DispatchQueue.main.async {
                if st != nil && !leaked { self.closingDirs.remove(dir) }   // leaked: that folder is never reused
            }
        }
    }

    /// Not on a deck's queue: waits for the tick each deck is in.
    private func closeDecoders() {
        for d in decks {
            d.queue.sync {
                if let x = d.decoder { mc_replay_dec_close(x) }
                if let x = d.aiDecoder { mc_replay_dec_close(x) }
                d.decoder = nil; d.aiDecoder = nil
                d.cache = []; d.began = nil; d.was = -1; d.head = -1
            }
        }
    }

    /// Main thread: folders of buffers that are open, still being deleted, or left open for good (Storage never touches them).
    var foldersInUse: Set<String> { storeDir.isEmpty ? closingDirs : closingDirs.union([storeDir]) }

    /// Main thread: "session", or a folder of its own while "session" is still being closed (or was leaked).
    private func sessionDir(in folder: String) -> String {
        var name = "session"
        if closingDirs.contains((folder as NSString).appendingPathComponent(name)) {
            sessionSerial += 1
            name = StorageRules.replayFolderName(at: Date(), serial: sessionSerial)
        }
        return (folder as NSString).appendingPathComponent(name)
    }

    /// Render thread, once per tick (after the audio mix).
    func renderHook(tick: Int64, air: (Int) -> Bool, audio: UnsafePointer<Float>, frames n: Int,
                    sourceAudio: (UUID) -> UnsafePointer<Float>?, render: (UUID) -> CVPixelBuffer?) {
        lock.lock()
        let cams = recCameras, o = outs, st = store, scale = feeds, sound = tickSounds, was = soundWas, watched = windowVisible || macWatches
        // What a Simple Delay shows now was recorded its delay ago: its camera counts as on air as soon as the delay is on, not
        // only when it is cut to Program. An ordinary replay shows new pictures only within about two seconds of the newest.
        var important = [Bool](repeating: false, count: Self.cams), edge = important
        for c in 0..<2 where ch[c].camera < Self.cams {
            let near = !ch[c].live && ch[c].file == nil && Double(head) - ch[c].pos < 2 * fps
            if ch[c].delay ? ch[c].target > 0 : near && air(c) { important[ch[c].camera] = true }
            if near, ch[c].delay || air(c) { edge[ch[c].camera] = true }
        }
        if st != nil { hooksStarted += 1 }
        lock.unlock()
        guard let st = st else { return }
        var live = [CVPixelBuffer?](repeating: nil, count: Self.cams)
        var recordingNow = false
        for k in 0..<Self.cams {
            guard let id = cams[k], let pb = render(id) else { continue }
            live[k] = pb
            if let out = o[k] {
                mc_output_set_priority(out, important[k] ? 2 : 1)
                mc_output_hold(out, edge[k] ? 1 : 0)      // shown from its newest pictures: no pause for other encoders
                if k < scale.count { scale[k].push(pb, to: out, tick: tick) }
                else { mc_output_push_pixelbuffer(out, Unmanaged.passUnretained(pb).toOpaque(), tick) }
                recordingNow = true
            }
        }
        // each CAM's audio (silence for a source without audio): its own, so a replay angle sounds like its camera, or the chosen one
        var camAudio = [UnsafePointer<Float>?](repeating: nil, count: Self.cams)
        var fades: [[Float]] = [], fadeOf = [Int?](repeating: nil, count: Self.cams)
        if recordingNow, n > 0, n <= 48_000 {
            for k in 0..<Self.cams where o[k] != nil && cams[k] != nil {
                let new = sound[k].flatMap(sourceAudio) ?? UnsafePointer(Self.silence)
                camAudio[k] = new
                guard was[k] != sound[k] else { continue }      // changed: 5 ms from the old one to the new one
                let old = was[k].flatMap(sourceAudio) ?? UnsafePointer(Self.silence)
                var mixed = [Float](UnsafeBufferPointer(start: new, count: n * 2))
                for i in 0..<min(240, n) {
                    let g = Float(i) / 240
                    for x in [i * 2, i * 2 + 1] { mixed[x] = new[x] * g + old[x] * (1 - g) }
                }
                fadeOf[k] = fades.count; fades.append(mixed)
            }
        }
        var peaks = [(Float, Float)](repeating: (0, 0), count: Self.cams)       // the window's meters
        if watched {
            for k in 0..<Self.cams {
                guard let p = camAudio[k] else { continue }
                vDSP_maxmgv(p, 2, &peaks[k].0, vDSP_Length(n)); vDSP_maxmgv(p + 1, 2, &peaks[k].1, vDSP_Length(n))
            }
        }
        lock.lock()
        // The store writes only copy into its queue (its writer thread does the disk I/O), so they are cheap
        // enough to do under the lock — which keeps closeStore from freeing the store mid-write.
        if recordingNow, n > 0, store == st {
            let bytes = Int32(n * 2 * MemoryLayout<Float>.size)
            mc_replay_store_write(st, Self.audioStream, tick, UnsafeRawPointer(audio).assumingMemoryBound(to: UInt8.self), bytes)
            for k in 0..<Self.cams {
                guard let p = camAudio[k] else { continue }
                if let f = fadeOf[k] {
                    fades[f].withUnsafeBytes { _ = mc_replay_store_write(st, Self.camAudioStream(k), tick, $0.bindMemory(to: UInt8.self).baseAddress!, bytes) }
                } else {
                    mc_replay_store_write(st, Self.camAudioStream(k), tick, UnsafeRawPointer(p).assumingMemoryBound(to: UInt8.self), bytes)
                }
                soundWas[k] = sound[k]
            }
        }
        if watched {
            let fall = Float(pow(10, -1 / fps))
            for k in 0..<Self.cams { camLevels[k] = (max(peaks[k].0, camLevels[k].0 * fall), max(peaks[k].1, camLevels[k].1 * fall)) }
        }
        liveFrames = live
        hooksFinished += 1
        lastHook = CACurrentMediaTime()
        hookTickID = VideoSlot.renderTickID
        let wake = kick
        if recordingNow {
            // 3.0.2: recording stopped and started again on the same buffer: the frames in between were never recorded
            if head >= 0 && tick - head > 2 {
                let first = firstFrame(st)
                recordingGaps.removeAll { $0.to <= first }       // that footage is gone
                for k in 0..<Self.cams { camGaps[k].removeAll { $0.to <= first } }
                if recordingGaps.count >= 1000 { recordingGaps.removeFirst() }
                recordingGaps.append((head + 1, tick))
            }
            head = tick
            for k in 0..<Self.cams where o[k] != nil && live[k] != nil {
                if camFed[k] >= 0, tick - camFed[k] > 2 { camGaps[k] = camGaps[k].suffix(999) + [(camFed[k] + 1, tick)] }
                camFed[k] = tick
            }
            // Re-anchor tick → wall clock every second: render-loop catch-ups never accumulate.
            if needAnchor || (clockAnchors.last.map { tick - $0.tick >= 60 } ?? true) {
                clockAnchors.append((tick, Date().timeIntervalSince1970))
                needAnchor = false
            }
        }
        lock.unlock()
        ReplayTrace.note(.hook, tick)
        if !Self.qcTimerOnly { wake?.add(data: 1) }     // the player gets nearly the whole frame period (calls coalesce)
    }

    nonisolated(unsafe) private var filesOn = false     // a deck has a clip file (publishUI)
    /// Render thread, where renderHook is not needed (nothing recorded): a clip file on a deck keeps the render clock.
    func fileHook() {
        guard filesOn else { return }
        lock.lock(); lastHook = CACurrentMediaTime(); hookTickID = VideoSlot.renderTickID; let wake = kick; lock.unlock()
        if !Self.qcTimerOnly { wake?.add(data: 1) }
    }

    /// Hooks started so far (taken right after encoders leave `outs`).
    private func hooksMark() -> UInt64 { lock.lock(); defer { lock.unlock() }; return hooksStarted }

    /// Off the main thread: waits until every render hook started before `mark` has finished. 2.9.3: closing an
    /// encoder a hook is still writing into would crash, so after 1 s it keeps waiting (logged) up to 10 s and
    /// then answers false: the caller leaves that encoder open (a small leak instead of a crash on air).
    /// 2.9.3: an encoder was left open (stuck render hook): it may still write into its store, so that store is
    /// never freed (closeStore leaks it instead). 2.9.5: per store (a close now runs in the background, while a
    /// new recording may already have its own encoders). lock.
    private var abandonedStores: Set<OpaquePointer> = []
    /// Clear is detaching the buffer (re-entry guard).
    private var clearing = false
    /// 2.9.3: the last startRecording gave up because encoders were still closing (2.9.5: no longer happens)
    private var startBusy = false
    /// 2.9.5 (main): folder of the open store; folders whose store is still closing in the background (or leaked)
    private var storeDir = ""
    private var closingDirs: Set<String> = []
    private var sessionSerial = 0
    private let closeQueue = DispatchQueue(label: "replay.close", qos: .utility)
    private let storeCloses = DispatchGroup()

    private func waitForHooks(_ mark: UInt64, store st: OpaquePointer?) -> Bool {
        let start = CACurrentMediaTime()
        var logged = false
        while true {
            lock.lock(); let done = hooksFinished >= mark; lock.unlock()
            if done { return true }
            let waited = CACurrentMediaTime() - start
            if waited > 1, !logged {
                NSLog("[replay] encoder close: render hook still running after 1 s — waiting")
                logged = true
            }
            if waited > 10 {
                NSLog("[replay] encoder close: render hook stuck 10 s — encoder left open (not closed under it)")
                if let st { lock.lock(); abandonedStores.insert(st); lock.unlock() }
                return false
            }
            usleep(1000)
        }
    }

    /// Wall-clock time a frame was recorded (nil before anything was recorded).
    func wallTime(_ frame: Int64) -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard !clockAnchors.isEmpty else { return nil }
        var lo = 0, hi = clockAnchors.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if clockAnchors[mid].tick <= frame { lo = mid } else { hi = mid - 1 }
        }
        let a = clockAnchors[lo]
        return Date(timeIntervalSince1970: a.time + Double(frame - a.tick) / fps)
    }

    private func firstFrame(_ st: OpaquePointer) -> Int64 { mc_replay_store_first(st, Self.audioStream) }

    // MARK: Disk limit / status

    /// The least that stays free. What the operator chose (settings.keepGB) counts, unless the disk had less when recording started.
    private static let keepLeast: Int64 = 5_000_000_000
    /// How much of the old footage may go at once when the buffer has to shrink (a larger reserve, a smaller maximum): per 5 s.
    private static let shrinkStep: Int64 = 2_000_000_000
    private var keepShort: Bool?            // main thread: decided once per recording; nil = not recording, or not measured yet
    private var shrinkTo: Int64?            // main thread: the operator chose a larger reserve: the size the buffer goes down to
    private var writesPerSecond: (key: String, value: Double)?      // main thread: what the recordings on Replay's disk write
    static var qcFreeOffset: Int64 = 0      // QC (API TestReplayTrace Value=freegb=N): pretend N GB are free now

    private func usedBytes() -> Int64 {
        lock.lock(); let st = store; lock.unlock()
        return st.map { mc_replay_store_bytes($0) } ?? 0
    }

    /// The chosen reserve does not fit on this disk now.
    private func keepDoesNotFit(_ free: Int64) -> Bool {
        let want = Int64(settings.keepGB) * 1_000_000_000
        return want > Self.keepLeast && free + usedBytes() < want + 10_000_000_000      // Replay itself needs some too: 31 GB free left it 1 GB
    }

    /// Bytes Replay leaves free.
    private func keepBytes(_ free: Int64) -> Int64 {
        keepShort ?? keepDoesNotFit(free) ? Self.keepLeast : Int64(settings.keepGB) * 1_000_000_000
    }

    static func keepShortText(_ free: Int64) -> String {
        Lf("남은 공간이 %@뿐이라 이번에는 5 GB만 남깁니다. 방송 전에 공간을 비우거나 다른 디스크를 고르세요.", OutputConfig.bytesText(free))
    }

    /// Once per recording (and when the operator picks another value): it must not change by itself on air.
    private func decideKeep() {
        guard recording, keepShort == nil, let free = cachedFreeSpace() else { return }
        let short = keepDoesNotFit(free)
        keepShort = short
        guard short else { return }
        let t = "Replay: " + Self.keepShortText(free + usedBytes())
        engine?.blackbox.record(.outputError, t)
        engine?.lastMessage = t
    }

    /// How the disk is shared: all numbers from the settings as they are now.
    typealias StoragePlan = ReplayStoragePlan
    /// nil = free space not measured yet.
    func storagePlan() -> StoragePlan? {
        guard let free = cachedFreeSpace() else { return nil }
        let total = free + usedBytes(), keep = min(keepBytes(free), total)
        var share = total - keep
        if settings.maxBytes > 0 { share = min(share, settings.maxBytes) }
        let bps = bytesPerSecond, rec = recordWrites()
        return StoragePlan(replay: share, other: total - keep - share, keep: keep, rewind: bps > 0 ? Double(share) / bps : 0,
                           record: rec > 0 ? Double(total - share) / rec : nil,
                           short: keepShort ?? keepDoesNotFit(free), total: total)
    }

    /// Bytes/s that the recordings (and MultiCorder) set up to go to Replay's disk write. The volumes are looked up in the background.
    private func recordWrites() -> Double {
        guard let e = engine else { return 0 }
        let configs = e.outputs.map(\.config).filter { $0.kind == .record }, iso = e.multiCorderSettings, fmt = e.format
        let isoRate = iso.bytesPerSecond(files: e.inputs.filter(\.multiCorder).count, format: fmt)
        let rates = configs.map { "\($0.recordFolder)|\($0.backupFolder)|\(Int($0.estimatedRecordBytesPerSecond(format: fmt)))" }
        let key = rates.joined(separator: ";") + ";\(iso.folder)|\(Int(isoRate));" + spaceFolder
        if writesPerSecond?.key != key {
            let folder = spaceFolder
            writesPerSecond = (key, 0)
            freeQueue.async { [weak self] in
                let v = RecordDisk.neededBytesPerSecond(onVolumeOf: folder, configs: configs, format: fmt, extra: [(iso.folder, isoRate)])
                DispatchQueue.main.async { if self?.writesPerSecond?.key == key { self?.writesPerSecond = (key, v) } }
            }
        }
        return writesPerSecond?.value ?? 0
    }

    /// Free space of the replay folder, measured in the background at most every 3 s. The volume query
    /// (`volumeAvailableCapacityForImportantUsage`) can take hundreds of ms while the disk is busy writing
    /// replay footage; it used to run on the main thread on every redraw of the Replay window (~10×/s),
    /// stalling the UI for up to 2 s. nil = not measured yet.
    private let freeLock = NSLock()
    private var freeValue: (path: String, bytes: Int64)?
    private var freeAt: CFTimeInterval = 0
    private var freeQuerying = false
    private let freeQueue = DispatchQueue(label: "HongMix.replay.freespace", qos: .utility)

    /// Main thread: the disk that counts: the open buffer's own (another folder chosen meanwhile is for the next one), else the chosen one.
    private var openFolder: String?
    private var spaceFolder: String { openFolder ?? settings.folderPath }

    private func cachedFreeSpace() -> Int64? {
        let path = spaceFolder
        freeLock.lock()
        let v = freeValue?.path == path ? freeValue?.bytes : nil
        let stale = v == nil || CACurrentMediaTime() - freeAt > 3
        let start = stale && !freeQuerying
        if start { freeQuerying = true }
        freeLock.unlock()
        if start {
            freeQueue.async { [weak self] in
                let bytes = max(0, (OutputConfig.freeSpace(at: path) ?? 0) + ReplayEngine.qcFreeOffset)
                guard let self = self else { return }
                self.freeLock.lock()
                self.freeValue = (path, bytes); self.freeAt = CACurrentMediaTime(); self.freeQuerying = false
                self.freeLock.unlock()
            }
        }
        return v
    }

    private func refreshLimit() {
        lock.lock(); let st = store; lock.unlock()
        guard let st = st else { return }
        let used = mc_replay_store_bytes(st)
        // not measured yet: keep the current limit (a 0 here would shrink the buffer and delete footage), and ask again in a second
        guard let free = cachedFreeSpace() else { lastLimitRefresh = .distantPast; return }
        decideKeep()
        let keep = keepBytes(free)
        var limit: Int64 = 0
        if settings.autoDelete {
            // Full: Replay stays at its size and the recordings use up what was left free for them.
            var room = used + max(0, free - keep)
            if let to = shrinkTo {
                if used <= to || free >= keep { shrinkTo = nil } else { room = min(room, to) }
            }
            // That is used up too: the recordings come first, Replay gives its oldest footage back.
            if free < ReplayEngine.keepLeast { room = min(room, used - (ReplayEngine.keepLeast - free)) }
            limit = settings.maxBytes > 0 ? min(settings.maxBytes, room) : room
            limit = max(limit, used - ReplayEngine.shrinkStep, 1_000_000_000)
        } else {
            limit = settings.maxBytes
        }
        // Auto-delete off: nothing is deleted, Replay stops at the maximum (stopWhenFull). Only while a channel is a Delay it goes
        // on at that size: stopping would stop the delayed picture.
        mc_replay_store_set_limit(st, settings.autoDelete || settings.delayMode.contains(true) ? limit : 0)
        status.limitBytes = limit
    }

    private var lastLimitRefresh = Date.distantPast

    func refreshStatus() {
        lock.lock()
        let st = store, cams = recCameras.compactMap { $0 }.count, h = head, encoders = outs
        if let st = st {
            // drop clock anchors older than the oldest footage (keep the one that covers it)
            let first = firstFrame(st)
            if first >= 0, clockAnchors.count > 2,
               let k = clockAnchors.lastIndex(where: { $0.tick <= first }), k > 0 {
                clockAnchors.removeFirst(k)
            }
        }
        lock.unlock()
        // main thread only, as is taking an encoder out of `outs`; not under `lock`: the render thread takes that one
        var dead: [Int] = []        // an encoder that gave up (3.0.2): its camera is not stored any more
        for (k, o) in encoders.enumerated() {
            guard let o else { continue }
            var es = mc_output_stats(); mc_output_get_stats(o, &es)
            if es.state == Int32(MC_STATE_ERROR) { dead.append(k + 1) }
            EncoderLoss.note(.replay, key: UInt(bitPattern: o), name: "Replay CAM \(k + 1)", lost: es.frames_lost)
            EncoderLoss.why(.replay, key: UInt(bitPattern: o), name: "Replay CAM \(k + 1)", stats: es)
        }
        var s = status
        s.cameras = cams
        if let st = st {
            let first = firstFrame(st)
            s.bufferedSeconds = first >= 0 && h >= first ? Double(h - first) / fps : 0
            s.bytes = mc_replay_store_bytes(st)
            // The disk could not keep up (queue full → packets dropped) or failed: say so, never stall the program.
            var qs = mc_replay_store_stats()
            mc_replay_store_get_stats(st, &qs)
            lock.lock(); let ids = recCameras.map { $0?.uuidString ?? "-" }.joined(), codec = recCodec; lock.unlock()
            sizeMeter.add(key: recSizeKey,          // as recorded, whatever the settings say by now
                          run: "\(UInt(bitPattern: st)) \(ids) \(codec)", cameras: cams, written: qs.written_bytes, now: CACurrentMediaTime())
            noteFault(st, written: qs.written_bytes, errors: qs.write_errors + qs.refused_packets)
            var problems: [String] = []
            EncoderLoss.note(.replayDisk, key: UInt(bitPattern: st), name: "Replay", lost: qs.dropped_packets + qs.write_errors + qs.refused_packets)
            if qs.dropped_packets > 0 { problems.append(Lf("리플레이 디스크가 느려 패킷 %@개를 버림", "\(qs.dropped_packets)")) }
            if qs.write_errors > 0 { problems.append(Lf("리플레이 디스크 쓰기 실패 %@회", "\(qs.write_errors)")) }
            if qs.refused_packets > reportedRefused { refusedAt = CACurrentMediaTime() }
            if qs.refused_packets > 0, CACurrentMediaTime() - refusedAt < 10 { problems.append(Lf("리플레이가 저장하지 못한 패킷 %@개", "\(qs.refused_packets)")) }
            if !dead.isEmpty { problems.append(Lf("리플레이 카메라 %@ 저장이 멈췄습니다. 리플레이를 껐다가 켜 주세요", dead.map(String.init).joined(separator: ", "))) }
            s.error = problems.isEmpty ? nil : problems.joined(separator: " · ")
            let newDead = dead.count > reportedDead
            reportedDead = dead.count
            if newDead || qs.dropped_packets > reportedDrops || qs.write_errors > reportedWriteErrors || qs.refused_packets > reportedRefused {
                reportedDrops = qs.dropped_packets
                reportedRefused = qs.refused_packets
                reportedWriteErrors = qs.write_errors
                engine?.blackbox.record(.outputError, s.error ?? "")
                engine?.lastMessage = s.error ?? ""
            }
        } else {
            s.bufferedSeconds = 0; s.bytes = 0; s.error = nil
            fault = nil
            sizeMeter = ReplaySizeMeter()
        }
        s.free = cachedFreeSpace() ?? status.free
        delayStatus(&s)
        let perHour = Double(estimate(cameras: max(1, cams > 0 ? cams : settings.assignedCount)).perHour)
        s.hoursLeft = perHour > 0 ? Double(max(0, s.free - keepBytes(s.free))) / perHour : 0
        if s != status { status = s }
        if Date().timeIntervalSince(lastLimitRefresh) > 5 { lastLimitRefresh = Date(); refreshLimit() }
        stopWhenFull()
    }

    /// Auto-delete is off: Replay stops at its maximum size or where the reserve begins, whichever comes first (it used to delete the
    /// oldest footage at the maximum, or write until the disk was full and took the recordings with it).
    /// A Delay on a channel goes on (its picture would stop).
    private func stopWhenFull() {
        guard recording, let free = cachedFreeSpace(),
              let full = ReplayRoom.full(autoDelete: settings.autoDelete, delay: settings.delayMode.contains(true), used: usedBytes(),
                                         maximum: settings.maxBytes, free: free, keep: keepBytes(free)) else { return }
        let t = full == .maximum ? Lf("리플레이 녹화를 멈췄습니다 — 최대 용량 %@에 닿았습니다 (자동 삭제 꺼짐)", OutputConfig.bytesText(settings.maxBytes))
                                 : Lf("리플레이 녹화를 멈췄습니다 — 디스크에 %@만 남았습니다 (남겨 둘 공간)", OutputConfig.bytesText(free))
        stopRecording()
        engine?.blackbox.record(.outputError, t)
        engine?.lastMessage = t
    }

    /// Estimated recording time for the given settings and disk (shown before recording starts).
    /// What was measured holds only for this: format, size, rate, and the same recording (a new one starts over).
    private func sizeKey(_ fmt: VideoFormat) -> String {
        "\(settings.codec) \(settings.encoderKbps) \(fmt.width)x\(fmt.height) \(fmt.fps)"
    }
    private var sizeMeter = ReplaySizeMeter()      // main thread
    /// QC (API TestReplayTrace Value=size): what the window says now.
    var qcSize: String {
        let n = recCameras.compactMap { $0 }.count, e = estimate(cameras: max(1, n > 0 ? n : settings.assignedCount))
        return "perHour=\(e.perHour) hours=\(e.hours) free=\(e.free) measured=\(sizeMeter.perCamera(sizeKey(Self.recordFormat(engine?.format ?? format))) ?? 0) delayMax=\(delayMaxSeconds() ?? -1) limit=\(status.limitBytes) used=\(status.bytes) keep=\(keepBytes(e.free)) short=\(keepShort.map { "\($0)" } ?? "-") shrinkTo=\(shrinkTo ?? -1) warning=\(status.delayWarning ?? "")"
    }
    private var recSizeKey = ""                    // main thread: sizeKey of the recording that runs

    /// Nothing measured yet and the size goes by the picture (HEVC at constant quality): the table is one kind of show.
    var sizeIsGuess: Bool { settings.isHEVC && sizeMeter.perCamera(sizeKey(engine.map { Self.recordFormat($0.format) } ?? format)) == nil }

    func estimate(cameras: Int) -> (perHour: Int64, hours: Double, free: Int64) {
        let fmt = engine.map { Self.recordFormat($0.format) } ?? format
        let free = cachedFreeSpace() ?? status.free
        let kbps = settings.kbpsPerCamera(width: fmt.width, height: fmt.height, fps: fmt.fps)
        // 3.0.2: sound is one track for Program and one per camera (it counted one in all), and once a minute is recorded
        // what really went to disk counts, not the table: HEVC at constant quality takes far more for a detailed picture.
        let n = Double(max(1, cameras))
        let videoBytesPerSec: Double = (sizeMeter.perCamera(sizeKey(fmt)) ?? kbps * 1000 / 8) * n
        let perHour = Int64((videoBytesPerSec + ReplaySizeMeter.audioTrack * (n + 1)) * 3600)
        let afterReserve: Int64 = free - keepBytes(free)
        let usable: Int64 = settings.maxBytes > 0 ? min(settings.maxBytes, afterReserve) : afterReserve
        let hours: Double = perHour > 0 ? Double(max(0, usable)) / Double(perHour) : 0
        return (perHour, hours, free)
    }

    // MARK: Player

    private func startPlayer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        let rate = max(1, engine?.format.fps ?? 59.94)
        lock.lock(); programFps = rate; let interval = 1 / max(1, store == nil ? rate : fps); lock.unlock()
        t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.timerTick() }
        t.resume()
        timer = t
        let k = DispatchSource.makeUserDataAddSource(queue: queue)
        // render ticks that came while the player was busy arrive as one call: ordinary replay moves on by all of them
        k.setEventHandler { [weak self, weak k] in self.map { let n = max(1, min(10, Int(k?.data ?? 1))); $0.playerTick(steps: $0.deckSteps(n), ticks: n) } }
        k.resume()
        for d in decks {
            d.kick.setEventHandler { [weak self, unowned d] in self?.deckTick(d) }
            d.kick.activate()
        }
        lock.lock(); kick = k; lock.unlock()
    }

    /// Main thread, the program or the footage has another rate now. The player's own timer keeps the footage's (it kept the first
    /// one it had); the render clock ticks at the program's (deckSteps).
    private func ratesChanged() {
        guard let rate = engine.map({ max(1, $0.format.fps) }) else { return }
        lock.lock(); programFps = rate; let interval = 1 / max(1, fps); lock.unlock()
        timer?.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(1))
    }
    private var programFps: Double = 59.94          // lock
    private var pace = ReplayPace()                 // player queue
    /// Player queue: frames the decks move on for `n` render ticks. Footage kept from before a format change has its own rate.
    private func deckSteps(_ n: Int) -> Int {
        lock.lock(); let footage = fps, program = programFps; lock.unlock()
        return pace.steps(n, footage: footage, program: program)
    }

    /// 3.0.2: closes a CAM's encoder; pictures it lost go to the log and the API (EncoderLoss). cam nil = a CAM removed while recording.
    private static func closeEncoder(_ o: OpaquePointer, _ cam: Int?) {
        EncoderLoss.close(.replay, o, name: cam.map { "Replay CAM \($0 + 1)" } ?? "Replay")
    }

    /// QC: stored pictures and missing frame numbers per CAM ("stored/missing").
    func qcHoles() -> String {
        lock.lock(); defer { lock.unlock() }
        return (0..<Self.cams).map { var n: Int64 = 0; let m = mc_replay_store_holes(store, Int32($0), &n); return "\(n)/\(m)" }.joined(separator: " ")
    }

    /// QC: where the Replay encoders' frames waited and were lost, per CAM.
    func qcEncoders() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return outs.enumerated().compactMap { k, o in
            guard let o = o else { return nil }
            var b = [CChar](repeating: 0, count: 512)
            _ = mc_output_timing_text(o, &b, 512)
            return "Replay CAM \(k + 1): " + String(cString: b)
        }
    }

    /// API state: pictures a deck asked for before they were recorded, and ones missing in the recording.
    var deckReads: (early: Int, missing: Int) { lock.lock(); defer { lock.unlock() }; return (earlyCount, gapCount) }

    /// Player queue. Only when the render thread has nothing for replay (recording off and no live angle shown).
    private func timerTick() {
        lock.lock()
        let driven = !Self.qcTimerOnly && CACurrentMediaTime() - lastHook < 2.5 / max(1, min(fps, programFps))      // slower program: its ticks are further apart
        lock.unlock()
        if !driven { playerTick() }
    }

    /// slowLock held.
    private func pixelBuffer() -> CVPixelBuffer? {
        let w = format.width, h = format.height
        if pool == nil || poolSize != (w, h) {
            pool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 10)
            poolSize = (w, h)
        }
        guard let p = pool else { return nil }
        return PixelBufferFactory.makeBuffer(pool: p)
    }

    private static func decodeInto(_ dec: OpaquePointer, _ data: UnsafeMutablePointer<UInt8>, _ n: Int32, _ pb: CVPixelBuffer,
                                   _ w: Int, _ h: Int) -> Bool {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
        return mc_replay_dec_decode(dec, data, n, base.assumingMemoryBound(to: UInt8.self),
                                    Int32(CVPixelBufferGetBytesPerRow(pb)), Int32(w), Int32(h)) == 0
    }

    /// Hardware (VideoToolbox) decode → NV12 IOSurface the GPU reads directly; software → BGRA.
    private static func decodeHW(_ dec: OpaquePointer, _ data: UnsafeMutablePointer<UInt8>, _ n: Int32, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        var out: UnsafeMutableRawPointer?
        guard mc_replay_dec_decode_pb(dec, data, n, Int32(w), Int32(h), &out) == 0, let p = out else { return nil }
        return Unmanaged<CVPixelBuffer>.fromOpaque(p).takeRetainedValue()
    }

    private var recCams = [Bool](repeating: false, count: ReplayEngine.cams)       // lock: what the last tick found recording
    private var lastHead: Int64 = -1, headStill = 0         // lock: ticks since a frame was recorded
    private func recordingCam(_ k: Int) -> Bool { recCams.indices.contains(k) && recCams[k] }      // lock

    /// The deck's queue: decoded recorded frame (cached: slow motion reuses the last few frames). `delay`: only what the read-ahead
    /// has in memory, never the disk; nil = not there yet.
    private func frame(_ f: Int64, cam: Int, st: OpaquePointer, deck d: Deck, kind: Int, ahead: Bool = false, delay: Bool = false) -> CVPixelBuffer? {
        if let hit = d.cache.first(where: { $0.frame == f && $0.cam == cam }) { return hit.pb }
        var data: UnsafeMutablePointer<UInt8>?
        var got: Int64 = 0
        var n: Int32
        let mine = delay && d.readsAhead
        if mine {
            n = mc_replay_store_ready(st, Int32(d.c), 0, Int32(cam), f, &data, &got)
        } else {
            n = mc_replay_store_read(st, Int32(cam), f, &data, &got)
        }
        if n > 0, got != f {      // the store gives the newest picture up to f
            let last = mc_replay_store_last(st, Int32(cam))
            if !mine, last == f {                   // it came in between the two calls
                free(data); data = nil
                n = mc_replay_store_read(st, Int32(cam), f, &data, &got)
            } else if ahead, last < f {                 // prepared ahead of time, not there yet: the next tick asks again (nothing is late)
                free(data); return nil
            } else if last < f, d.records(cam), f - last <= Self.edgeMost {     // not recorded yet: never show (or remember) another picture as this one
                ReplayTrace.note(d.c == 0 ? .early : .earlyB, f - last)
                lock.lock(); earlyCount += 1; lock.unlock()
                if Self.qcEdge != 0 { free(data); return nil }
            } else if last > f, !d.paused(f, got: got, cam: cam) {        // lost while recording (counted there): the one before it
                lock.lock(); gapCount += 1; lock.unlock()
                if delay, d.began == d.gen { noteHold(d.c, Int(clamping: f - got)) }       // on air as another copy of it: showUpcomingIfDue cannot tell
            }
        }
        guard n > 0, let p = data else { return nil }
        defer { free(p) }
        if d.decoderKind != kind {
            if let x = d.decoder { mc_replay_dec_close(x) }
            d.decoder = nil
            d.decoderKind = kind
        }
        if d.decoder == nil { d.decoder = mc_replay_dec_open_hw(Int32(kind)) }
        guard let dec = d.decoder, let pb = Self.decodeHW(dec, p, n, format.width, format.height) else { return nil }
        d.cache.append((f, cam, pb))
        if d.cache.count > 4 + Int(Self.ahead) { d.cache.removeFirst() }
        return pb
    }

    /// The deck's queue: AI-rendered in-between frame of a clip (quarter phases 1…3).
    private func aiFrame(_ clip: AIClipRef, frame f: Int64, quarter k: Int, deck: Deck) -> CVPixelBuffer? {
        let idx = (f - clip.inFrame) * 4 + Int64(k)
        var data: UnsafeMutablePointer<UInt8>?
        var got: Int64 = 0
        let n = mc_replay_store_read(clip.store, 0, idx, &data, &got)
        guard n > 0, let d = data else { return nil }
        defer { free(d) }
        guard got == idx else { return nil }
        if deck.aiDecoder == nil { deck.aiDecoder = mc_replay_dec_open_hw(2) }
        return deck.aiDecoder.flatMap { Self.decodeHW($0, d, n, format.width, format.height) }
    }

    /// Player queue, each tick: what both decks share, then each deck goes to work on its own queue. `steps`: frames to move on (0 = none
    /// this time, footage of a slower rate).
    private func playerTick(steps: Int = 1, ticks: Int = 1) {
        lock.lock()
        let h = head
        recCams = outs.map { $0 != nil }
        headStill = h == lastHead ? min(headStill + 1, 1000) : 0
        lastHead = h
        if let st = store, h >= 0 { noteLag(st, h); setBehind(st, h, ch, ReplaySettings.codecKind(recCodec)) }
        for d in decks { d.due = max(steps, min(10, d.due + steps)); d.ticks = min(10, d.ticks + ticks) }
        lock.unlock()
        for d in decks { d.kick.add(data: 1) }
        uiCounter += 1
        if uiCounter % 6 == 0 {
            let second = uiCounter % 60 == 0
            DispatchQueue.main.async { self.publishUI(); if second { self.reportLate() } }
        }
    }

    /// The deck's queue. Ticks that came while it was busy arrive as one, with the frames to move on added up.
    private func deckTick(_ d: Deck) {
        let c = d.c
        let tickStart = ReplayTrace.on ? Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) : 0
        if ReplayTrace.on { lock.lock(); let due = lastHook; lock.unlock(); mc_replay_slow_note(8, Int64(due * 1e9)) }
        defer { if tickStart > 0 { mc_replay_slow_note(9, tickStart) } }
        if Self.qcLateMs > 0 { d.qcTicks += 1; if d.qcTicks % 97 == 0 { usleep(min(200, Self.qcLateMs) * 1000) } }
        lock.lock()
        let steps = d.due, ticks = d.ticks
        d.due = 0; d.ticks = 0
        let store = self.store, h = head, live = liveFrames
        let kind = ReplaySettings.codecKind(recCodec)
        let first = store.map { firstFrame($0) } ?? -1
        let pressure = store.map { mc_replay_store_pressure($0) } ?? 0
        let tickID = hookTickID
        d.leapt = recordingGaps.reduce(0) { $1.to > d.head ? $0 + $1.to - $1.from : $0 }
        d.head = h
        d.gaps = recordingGaps; d.camGaps = camGaps; d.camFed = camFed
        d.recording = recCams
        let grows = recCams.contains(true) && headStill < 10     // no new frames: a Delay's picture stands, its sound stops
        let behind = self.behind, wasAt = atEdge[c]?.pos
        var s = ch[c]
        let ins = inputsByChannel[c] ?? []
        if d.gen != s.gen { d.waits = 0; d.silent = 0 }
        d.gen = s.gen
        let clips = aiIndex
        let smooth = playerSmooth, useAI = playerAI, audioFollow = playerAudioFollow
        let program = programFps
        let sameRate = abs(fps / max(1, programFps) - 1) < 0.0005     // else a picture is not one render tick: none goes out ahead of its time
        lock.unlock()
        if let x = s.file { fileTick(d, s, x, ticks: ticks, program: program, tickID: tickID, smooth: smooth, ai: useAI, store: store, to: ins); return }
        if d.file != nil {              // back to the recording: the clip's sound fades like any other
            d.file = nil
            if store == nil { sound(d, nil, nil, camera: 0, follow: audioFollow, upTo: nil, to: ins) }
        }
        var finished = false
        var edge: (pos: Double, cam: Int)?
        let cam = min(s.camera, Self.cams - 1)
        /// `plain`: the next picture of a replay that plays at normal speed.
        func show(_ pb: CVPixelBuffer, plain: Bool = false) {
            let running = plain || s.delay && !s.held && !s.building && s.target > 0
            deckSlots[c].ingest(pixelBuffer: pb)
            for i in ins { i.show(pb, due: tickID &+ 1, running: running) }
        }
        // what the read-ahead gets next (-1 = nothing), and how (mc_replay_store_ahead_lane)
        var nextPicture: Int64 = -1, nextSound: Int64 = -1, how: Int32 = 0
        var counts = false
        play: if s.delay {
            // 3.0.2 Simple Delay: the recording at head − target, every tick; sound handed out frame by frame
            s.smoothing = ""
            guard let st = store, h >= 0 else { d.began = nil; break play }
            if !s.held {
                let want = Double(h - s.target)
                if s.target <= 0 || want >= s.pos { s.pos = want; s.building = false }
                else { s.building = true }               // raised past the footage: wait here until the distance is there
            }
            if first >= 0, s.pos < Double(first) { s.pos = Double(first); if s.target > 0 { s.building = true } }
            let f = Int64(s.pos)
            // nothing was recorded then: the picture before the pause stands, and what comes after it is read already
            let pause = d.gaps.last { f >= $0.from && f < $0.to }
            let filling = s.building && pause == nil && f != s.shown      // not old enough yet: the picture on air stays, never a newer one
            if pause != nil { s.building = true }
            let showing = pause.map { $0.from - 1 } ?? f
            // a camera that is not recorded any more ends with its last picture
            let from = d.records(cam) ? showing : min(showing, mc_replay_store_last(st, Int32(cam)))
            let camFirst = mc_replay_store_first(st, Int32(cam))
            if !s.held, s.target <= 0, s.camera < live.count, let pb = live[s.camera] {
                show(pb); s.shown = -1                   // LIVE: the camera as it comes in
            } else if !filling, showing != s.shown || s.camera != s.shownCamera {
                if let pb = frame(from, cam: cam, st: st, deck: d, kind: kind, delay: true) {
                    show(pb); s.shown = showing; s.shownCamera = s.camera; s.shownSmooth = false
                }
            } else if filling, !s.held, s.pos - Double(h - s.target) < 2 * fps {
                // the delay is full in 2 s: open the decoder and have the first pictures ready (kept in the cache, not
                // shown, one a tick), or the first came a tick late and the one after it was skipped
                // The sound is recorded a few frames before the camera's first picture: ask for pictures that are there.
                let from = max(f, camFirst)
                if let k = (0...Self.ahead).first(where: { from + $0 < h && !d.has(from + $0, cam) }) {
                    _ = frame(from + k, cam: cam, st: st, deck: d, kind: kind, ahead: true, delay: true)
                }
            }
            let there = s.shown == showing && s.shownCamera == s.camera, runs = !s.held && !s.building && s.target > 0
            // the first picture of a change may take a moment; half a second without it is late as well
            d.waits = !runs || there || camFirst < 0 || f < camFirst ? 0 : d.waits + 1        // (before its first picture a camera has none to wait for)
            if !runs { d.began = nil; d.silent = 0 } else if there || d.waits >= 30 { d.began = s.gen }
            counts = runs && d.began == s.gen && f != d.was && from == f
            d.was = f
            if s.held || s.target > 0 {
                how = 1
                if !(s.held && there) { nextPicture = max(there ? pause?.to ?? from + 1 : from, camFirst) }
                if !s.held, grows { nextSound = pause?.to ?? max(0, f - 1) }
            }
            ReplayTrace.note(c == 0 ? .show : .showB, f)
            // at LIVE nothing is read ahead: the newest sound, out of the store like its picture out of the camera
            sound(d, st, s.held || s.building || !grows ? nil : f, camera: s.camera, follow: audioFollow, upTo: nil, delay: s.target > 0, gen: s.gen, to: ins)
        } else if s.live {
            if let st = store { sound(d, st, nil, camera: s.camera, follow: audioFollow, upTo: nil, to: ins) }
            if s.camera < live.count, let pb = live[s.camera] { show(pb) }
            s.smoothing = ""
        } else if let st = store {
            if s.playing {
                s.pos += (s.reverse ? -1 : 1) * s.speed * Double(steps)
                // Under 6 GB free (see mc_replay_store_pressure): it closes up with the recording, a picture now and then,
                // instead of being thrown forward when its footage is deleted. With more room slow motion keeps its speed.
                if !s.reverse, pressure > 1, first >= 0, s.pos - Double(first) < 30 * fps {
                    s.pos += max(0, 1.125 - s.speed) * Double(steps)
                }
                if let stop = s.stopFrame, !s.reverse, s.pos >= Double(stop) {
                    s.pos = Double(stop); s.playing = false; finished = true
                }
                if s.reverse, first >= 0, s.pos <= Double(first) { s.pos = Double(first); s.playing = false }
                if !s.reverse, h >= 0 {
                    if d.records(cam) {
                        let most = h - behind
                        if s.pos >= Double(most) {
                            s.pos = max(wasAt ?? 0, Double(most))      // never backwards: the same picture until it is far enough
                            edge = (s.pos, cam)
                        }
                    } else if s.pos >= Double(h) { s.pos = Double(h) }          // stopped: up to the last picture
                }
            }
            // a still picture stays on air when its footage is deleted; only playing on (or another angle) needs new footage
            if first >= 0, s.playing || s.shown != Int64(s.pos.rounded(.down)) || s.shownCamera != s.camera {
                s.pos = max(Double(first), s.pos)
            }
            let f = Int64(s.pos.rounded(.down))
            let phase = s.pos - Double(f)
            var smoothed: CVPixelBuffer?
            var mode = ""
            // Slow motion between two recorded frames: AI clip → real-time AI → GPU blend.
            let unchangedStill = !s.playing && s.shownSmooth && s.shownPos == s.pos && s.shownCamera == s.camera
            if s.speed < 0.99, phase > 0.02, phase < 0.98, h < 0 || f + 1 <= h, !unchangedStill {
                let k = Int((phase * 4).rounded())
                if useAI, k >= 1, k <= 3,
                   let clip = clips.first(where: { $0.camera == s.camera && f >= $0.inFrame && f < $0.outFrame }),
                   let pb = aiFrame(clip, frame: f, quarter: k, deck: d) {
                    smoothed = pb; mode = "AI"
                } else if let a = frame(f, cam: s.camera, st: st, deck: d, kind: kind),
                          let b = frame(f + 1, cam: s.camera, st: st, deck: d, kind: kind) {
                    slowLock.lock()
                    // Real-time AI only while the program has room: for 30 s after a dropped or tight program
                    // frame, slow motion uses GPU blending (the AI pass competes with the program mix for the GPU).
                    if useAI, !(engine?.programStressed(within: 30) ?? false), let rt = rtAI, let p = pool,
                       let out = rt.interpolate(a, b, phases: [Float(phase)], bgraPool: p)?.first {
                        smoothed = out; mode = "AI RT"
                    } else if smooth, let dst = pixelBuffer(), blender.blend(a, b, phase: phase, into: dst) {
                        smoothed = dst; mode = "BLEND"
                    }
                    slowLock.unlock()
                }
            }
            if let pb = smoothed {
                show(pb)
                s.shown = f; s.shownCamera = s.camera; s.shownSmooth = true; s.shownPos = s.pos
            } else if unchangedStill {
                mode = s.smoothing
            } else if f != s.shown || s.camera != s.shownCamera || s.shownSmooth {
                if let pb = frame(f, cam: cam, st: st, deck: d, kind: kind) {
                    show(pb, plain: s.playing && !s.reverse && abs(s.speed - 1) < 0.001 && sameRate && s.camera == s.shownCamera
                            && !s.shownSmooth && f > s.shown && f - s.shown <= Int64(max(1, steps)))
                    s.shown = f; s.shownCamera = s.camera; s.shownSmooth = false
                }
            }
            s.smoothing = mode
            if s.speed == 1, !s.reverse { ReplayTrace.note(c == 0 ? .show : .showB, s.shown) }
            // audio only at normal forward speed (no time-stretch)
            let heard = s.playing && !s.reverse && abs(s.speed - 1) < 0.001
            if s.playing { nextPicture = s.reverse ? f - 1 : f + 1; how = s.reverse ? -1 : 0 }
            if heard { nextSound = f }
            sound(d, st, heard ? f : nil, camera: s.camera, follow: audioFollow, upTo: s.stopFrame, to: ins)
        }
        // The next pictures are decoded now and go out with their tick numbers: the render thread takes them itself while
        // the player is late. At most two new pictures are decoded per tick: one keeps pace, the other fills the reserve after a jump.
        if !Self.qcTimerOnly {
            let f = Int64(s.pos)
            let runs = s.delay ? !s.held && !s.building
                               : !s.live && s.playing && !s.reverse && abs(s.speed - 1) < 0.001 && sameRate
            var up: [ReplayInput.Upcoming] = []
            if runs, let st = store, s.shown == f, s.camera < Self.cams {
                let last = min(mc_replay_store_last(st, Int32(s.camera)), s.delay ? .max : s.stopFrame ?? .max)
                var decoded = 0
                for k in Int64(1)...Self.ahead where f + k <= last {
                    let cached = d.has(f + k, s.camera)
                    if !cached && decoded >= 2 { break }
                    guard let pb = frame(f + k, cam: s.camera, st: st, deck: d, kind: kind, delay: s.delay) else { break }
                    if !cached { decoded += 1 }
                    up.append((pb, tickID &+ 1 &+ UInt64(k), f + k))
                }
            }
            for i in ins { i.setUpcoming(up); i.countHolds(counts && i === ins.first) }
        }
        if let st = store {
            d.readsAhead = mc_replay_store_ahead_lane(st, Int32(c), 0, Int32(cam), -1, nextPicture, how) != 0 || nextPicture < 0
            _ = mc_replay_store_ahead_lane(st, Int32(c), 1, audioFollow ? Self.camAudioStream(cam) : Self.audioStream,
                                           audioFollow ? Self.audioStream : -1, nextSound, how > 0 ? 1 : 0)
        }
        lock.lock()
        // keep the user's latest changes; only take over what the player advanced
        if !s.delay, !s.live, store != nil { atEdge[c] = edge }
        ch[c].smoothing = s.smoothing
        if ch[c].gen == s.gen && !s.live {
            ch[c].building = s.building
            ch[c].pos = s.pos
            ch[c].shown = s.shown
            ch[c].shownCamera = s.shownCamera
            ch[c].shownSmooth = s.shownSmooth
            ch[c].shownPos = s.shownPos
            ch[c].playing = s.playing
        }
        lock.unlock()
        if finished { DispatchQueue.main.async { self.eventFinished(channels: [c]) } }
    }

    /// Its deck's queue. What each channel's inputs have been given (their rings play one block per render tick).
    private struct SoundOut {
        var next: Int64 = -1                        // next frame to hand over (-1 = silent)
        var camera = -1
        var blocks: [(frame: Int64, pcm: [Float])] = []   // the newest blocks handed over: what a jump fades out of
        var off = 0                                 // ticks in a row the sound was 2+ frames away from its picture
        var late = 0, tried = false                 // a delay: ticks in a row one frame behind; put right already (once per jump)
    }

    /// 3.0.2: the sound of frame `f` goes out with its picture. `f` was just shown, so its block has to be the next one
    /// the mixer reads; the blocks after it (already recorded) wait behind it as a reserve against a late player tick.
    /// At LIVE nothing later is recorded: the sound then runs one frame behind, which is its reserve.
    /// nil, a jump or another angle: what is left of the old sound fades out over 5 ms while the new one fades in.
    /// `delay`: only what the read-ahead has in memory. A jump then starts when its first block is there; while the Delay runs a block
    /// that is not there when it has to play is silence, and counted.
    private func sound(_ d: Deck, _ st: OpaquePointer?, _ f: Int64?, camera: Int, follow: Bool, upTo: Int64?, delay: Bool = false, gen: Int = 0, to ins: [ReplayInput]) {
        var o = d.sound
        defer { d.sound = o }
        guard let first = ins.first else { o = SoundOut(); return }
        /// The block the mixer would play next if nothing changed.
        func pending() -> [Float]? {
            var left = first.audio.available
            for b in o.blocks.reversed() { left -= b.pcm.count / 2; if left <= 0 { return left > -b.pcm.count / 2 ? b.pcm : nil } }
            return nil
        }
        func write(_ pcm: [Float]) {
            pcm.withUnsafeBufferPointer { p in for i in ins { i.noteAudioFrame(); i.audio.write(p.baseAddress!, frames: pcm.count / 2) } }
        }
        let fade = 240
        func stop() {
            if o.next >= 0 {
                let old = pending()
                for i in ins { i.audio.clear() }
                if var t = old {
                    for k in 0..<(t.count / 2) { let g = max(0, 1 - Float(k) / Float(fade)); t[k * 2] *= g; t[k * 2 + 1] *= g }
                    write(t + [Float](repeating: 0, count: 256))     // a little more than one tick reads: it starts for sure
                }
            }
            o = SoundOut()
        }
        guard let f = f, let st else { stop(); return }
        let last = mc_replay_store_last(st, Self.audioStream)
        let lead = Self.ahead
        let end = min(f + lead, upTo.map { max(f, $0) } ?? .max, last)
        var again = false
        var jump = o.next < 0 || o.camera != camera || o.next < f - 1 || o.next > f + lead + 1
        if !jump, let n = o.blocks.last.map({ $0.pcm.count / 2 }), n > 0 {       // after a stall: is the sound still with the picture?
            let plays = o.next - Int64((Double(first.audio.available) / Double(n)).rounded())
            o.off = abs(plays - f) >= 2 ? o.off + 1 : 0
            if o.off >= 15 { jump = true }
            // A delay that was just set: its first picture had to be read and decoded, the mixer was one block further,
            // and the sound stayed one frame behind for hours. Once, after half a second: start it again on its picture.
            o.late = delay && !o.tried && plays == f - 1 && last >= f + lead ? o.late + 1 : 0
            if o.late >= 30 { jump = true; again = true }
        }
        if delay, d.began == gen, o.next >= 0, o.next < f, o.camera == camera { noteSoundGap(d.c, Int(max(0, f - o.next - d.leapt))) }     // the mixer ran out of it
        let start = f + 1 > last ? max(0, f - 1) : f
        if jump, delay, audioBlock(st, deck: d, camera: camera, frame: start, follow: follow, delay: true) == nil {
            if !again {
                stop()
                d.silent += 1                   // the first sound of a change may take a moment, like its picture
                if d.began == gen, d.silent > 30 { noteSoundGap(d.c, 1) }
                return
            }
            jump = false; again = false
        }
        var old: [Float]?
        if jump {
            old = o.next >= 0 ? pending() : nil
            for i in ins { i.audio.clear() }
            o = SoundOut(); o.camera = camera; o.tried = again
            o.next = start
        }
        while o.next <= end {
            let block = audioBlock(st, deck: d, camera: camera, frame: o.next, follow: follow, delay: delay)
            if block == nil {
                if o.next > f { break }                 // there is time: the next tick asks again
                if o.next == f, d.began == gen { noteSoundGap(d.c, 1) }
            }
            var pcm = block ?? silentBlock
            if jump {
                for k in 0..<min(fade, pcm.count / 2) {
                    let g = Float(k) / Float(fade)
                    for x in [k * 2, k * 2 + 1] { pcm[x] = pcm[x] * g + (old.map { x < $0.count ? $0[x] : 0 } ?? 0) * (1 - g) }
                }
                jump = false
            }
            write(pcm)
            o.blocks.append((o.next, pcm))
            if o.blocks.count > Int(lead) + 3 { o.blocks.removeFirst() }
            o.next += 1
        }
    }

    /// One recorded frame of sound: the shown angle's own, else Program's; silence for a frame that has none (the
    /// frames after it keep their place).
    /// nil (a Delay only): not read yet.
    private func audioBlock(_ st: OpaquePointer, deck d: Deck, camera: Int, frame f: Int64, follow: Bool, delay: Bool) -> [Float]? {
        let mine = delay && d.readsAhead
        // the read-ahead has looked in Program's sound itself where the camera has none
        for stream in (follow ? mine ? [Self.camAudioStream(camera)] : [Self.camAudioStream(camera), Self.audioStream] : [Self.audioStream]) {
            var data: UnsafeMutablePointer<UInt8>?
            var got: Int64 = 0
            let n = mine ? mc_replay_store_ready(st, Int32(d.c), 1, stream, f, &data, &got) : mc_replay_store_read(st, stream, f, &data, &got)
            defer { if let p = data { free(p) } }
            if mine, n < 0 { return nil }
            if n >= 8, got == f, let p = data {
                return p.withMemoryRebound(to: Float.self, capacity: Int(n) / 4) { Array(UnsafeBufferPointer(start: $0, count: Int(n) / 8 * 2)) }
            }
        }
        return silentBlock
    }

    // MARK: A clip file of the other Mac on a deck (3.0.8)

    /// deckTick for a deck that plays a file. Everything comes out of memory (ReplayClipFile): what is not there yet is waited for with
    /// the picture that is on, and the clip goes on from there; nothing of it is skipped.
    private func fileTick(_ d: Deck, _ was: ChannelState, _ x: ReplayClipFile, ticks: Int, program: Double, tickID: UInt64, smooth: Bool, ai: Bool,
                          store: OpaquePointer?, to ins: [ReplayInput]) {
        let c = d.c
        var s = was, finished = false
        if d.file !== x {
            d.file = x; d.fileWaits = 0
            d.began = nil; d.was = -1
            if d.sound.next >= 0 { d.sound.camera = -2 }        // what plays now fades into the clip
            if let st = store { for lane in [Int32(0), 1] { _ = mc_replay_store_ahead_lane(st, Int32(c), lane, 0, -1, -1, 0) } }
        }
        let end = Double(x.count - 1), step = ReplayClipFile.step(clip: x.rate, program: program), normal = abs(s.speed - 1) < 0.001
        var to = s.pos
        if s.playing, s.shown >= 0 { to += (s.reverse ? -1 : 1) * s.speed * step * Double(ticks) }      // its first picture is shown first
        let ends = s.playing && (s.reverse ? to <= 0 && s.shown >= 0 : to >= end)
        to = min(end, max(0, to))
        let f = Int64((to + 1e-6).rounded(.down)), phase = max(0, to - Double(f))
        let still = !s.playing && s.shownSmooth && s.shownPos == to
        let between = (smooth || ai) && s.speed < 0.99 && phase > 0.02 && phase < 0.98 && !still
        x.ask(f, back: s.reverse, runs: s.playing, sound: normal && !s.reverse)
        func show(_ pb: CVPixelBuffer, plain: Bool = false) {
            deckSlots[c].ingest(pixelBuffer: pb)
            for i in ins { i.show(pb, due: tickID &+ 1, running: plain) }
        }
        let a = x.picture(f), b = between ? x.picture(f + 1) : nil
        var heard: Int64?, up: [ReplayInput.Upcoming] = []
        if let a, !between || b != nil {
            var mixed: CVPixelBuffer?, mode = still ? s.smoothing : ""
            if let b {
                let size = (CVPixelBufferGetWidth(a), CVPixelBufferGetHeight(a))
                slowLock.lock()
                if ai, !(engine?.programStressed(within: 30) ?? false), let rt = rtAI, rt.width == size.0, rt.height == size.1, let p = pool,
                   let out = rt.interpolate(a, b, phases: [Float(phase)], bgraPool: p)?.first {
                    mixed = out; mode = "AI RT"
                } else if smooth, let dst = filePicture(size), blender.blend(a, b, phase: phase, into: dst) {
                    mixed = dst; mode = "BLEND"
                }
                slowLock.unlock()
            }
            if let mixed { show(mixed) }
            else if !still, f != s.shown || s.shownSmooth { show(a, plain: s.playing && !s.reverse && normal && s.shown >= 0 && f > s.shown && !s.shownSmooth) }
            s.shown = f; s.shownSmooth = mixed != nil || still; s.shownPos = to
            s.smoothing = mode
            s.pos = to
            if ends { s.playing = false; finished = !s.reverse }
            if s.playing, !s.reverse, normal {
                heard = Int64((to / x.rate * ReplayClipFile.soundRate).rounded())
                // as for the recording: the next pictures go out with their tick numbers
                var now = f
                for k in 1...Self.ahead where !Self.qcTimerOnly {
                    let g = Int64((to + step * Double(k) + 1e-6).rounded(.down))
                    if g == now { continue }
                    guard Double(g) <= end, let pb = x.picture(g) else { break }
                    up.append((pb, tickID &+ 1 &+ UInt64(k), g)); now = g
                }
            }
            d.fileWaits = 0
            if x.lost { x.lost = false }
        } else {
            d.fileWaits += ticks
            if d.fileWaits >= Int(program), !x.lost {           // a second
                x.lost = true
                AppLog.info("Replay \(c == 0 ? "A" : "B"): no picture \(f) from \((x.path as NSString).lastPathComponent)")
                DispatchQueue.main.async { self.engine?.lastMessage = Lf("덱 %@: 클립 파일을 읽을 수 없어 마지막 화면에 멈춰 있습니다. 파일이 다시 열리면 이어서 재생합니다", c == 0 ? "A" : "B") }
            }
        }
        for i in ins { i.setUpcoming(up); i.countHolds(false) }
        fileSound(d, x, heard, tick: Self.soundTick(program), to: ins)
        lock.lock()
        if ch[c].gen == s.gen, ch[c].file === x {
            ch[c].smoothing = s.smoothing
            ch[c].pos = s.pos; ch[c].playing = s.playing
            ch[c].shown = s.shown; ch[c].shownSmooth = s.shownSmooth; ch[c].shownPos = s.shownPos
        } else { finished = false }
        lock.unlock()
        if finished { DispatchQueue.main.async { self.eventFinished(channels: [c]) } }
    }
    private static func soundTick(_ program: Double) -> Double { ReplayClipFile.soundRate / max(1, program) }

    /// slowLock held. In-between pictures have the size of the clip.
    private func filePicture(_ size: (Int, Int)) -> CVPixelBuffer? {
        if filePool == nil || filePoolSize != size { filePool = PixelBufferFactory.makePool(width: size.0, height: size.1, minimumCount: 6); filePoolSize = size }
        return filePool.flatMap { PixelBufferFactory.makeBuffer(pool: $0) }
    }
    private var filePool: CVPixelBufferPool?, filePoolSize = (0, 0)     // slowLock

    /// sound() for a clip file, counted in samples: sample `at` belongs to the picture just shown, so the mixer has to read it next.
    /// nil = none: what is left fades out over 5 ms.
    private func fileSound(_ d: Deck, _ x: ReplayClipFile, _ at: Int64?, tick: Double, to ins: [ReplayInput]) {
        var o = d.sound
        defer { d.sound = o }
        guard let first = ins.first else { o = SoundOut(); return }
        func write(_ pcm: [Float]) {
            pcm.withUnsafeBufferPointer { p in for i in ins { i.noteAudioFrame(); i.audio.write(p.baseAddress!, frames: pcm.count / 2) } }
        }
        let fade = 240
        /// The rest of the old sound, 5 ms of it, going down.
        func tail() -> [Float] {
            var left = first.audio.available
            guard o.next >= 0, let b = o.blocks.reversed().first(where: { left -= $0.pcm.count / 2; return left <= 0 }) else { return [] }
            let from = -left
            guard from >= 0, from < b.pcm.count / 2 else { return [] }
            var t = Array(b.pcm[(from * 2)...].prefix(fade * 2))
            for k in 0..<(t.count / 2) { let g = 1 - Float(k) / Float(fade); t[k * 2] *= g; t[k * 2 + 1] *= g }
            return t
        }
        guard let at, x.hasSound else {
            if o.next >= 0 {
                let t = tail()
                for i in ins { i.audio.clear() }
                if !t.isEmpty { write(t + [Float](repeating: 0, count: Int(tick.rounded(.up)) * 2 + 32)) }       // more than one tick reads: it starts for sure
            }
            o = SoundOut()
            return
        }
        let off = Double(o.next - Int64(first.audio.available) - at) / tick         // what plays next against the picture, in ticks
        o.off = abs(off) >= 1.5 ? o.off + 1 : 0
        let jump = o.next < 0 || o.camera != -3 || abs(off) > 4 || o.off >= 15
        let n = Int((at + Int64((tick * Double(Self.ahead + 1)).rounded(.up))) - (jump ? at : o.next))
        guard n > 0, var pcm = x.sound(jump ? at : o.next, n) else { return }       // not read yet: the next tick asks again
        if jump {
            let t = tail()
            for k in 0..<min(fade, n) { let g = Float(k) / Float(fade); pcm[k * 2] *= g; pcm[k * 2 + 1] *= g }
            for k in 0..<min(t.count, pcm.count) { pcm[k] += t[k] }
            for i in ins { i.audio.clear() }
            o = SoundOut(); o.camera = -3; o.next = at
        }
        write(pcm)
        o.next += Int64(n)
        o.blocks.append((o.next, pcm))
        if o.blocks.count > Int(Self.ahead) + 3 { o.blocks.removeFirst() }
    }

    private var silentBlock: [Float] { [Float](repeating: 0, count: Int((48_000 / max(1, fps)).rounded()) * 2) }

    private func publishUI() {
        lock.lock()
        let h = head
        var ui = [ReplayChannelUI(), ReplayChannelUI()]
        for c in 0..<2 {
            let s = ch[c]
            ui[c] = ReplayChannelUI(live: s.live, camera: s.camera, playing: s.playing, speed: s.speed, reverse: s.reverse,
                                    position: s.live ? max(0, h) : Int64(s.pos),
                                    behindLive: s.live || h < 0 ? 0 : Double(h) / fps - s.pos / fps,
                                    eventNumber: s.eventNumber, attached: !(inputsByChannel[c] ?? []).isEmpty,
                                    smoothing: s.smoothing, delay: s.delay, target: s.target,
                                    distance: s.delay && h >= 0 ? max(0, h - Int64(s.pos)) : 0,
                                    held: s.held, building: s.building, locked: s.locked, head: h, late: lateReads[c])
            if let x = s.file {
                ui[c].clip = x.clip
                ui[c].clip?.count = x.count; ui[c].clip?.rate = x.rate; ui[c].clip?.lost = x.lost
                ui[c].behindLive = 0
            }
        }
        filesOn = ch.contains { $0.file != nil }
        lock.unlock()
        if ui != channelsUI { live.channels = ui }
    }

    /// Replay transport on the selected (or given) channels. A channel in Simple Delay mode is left alone unless
    /// `delayToo` (camera pick): play / pause / jump / speed / events / LIVE never move a running delay.
    private func modify(_ channels: Set<Int>? = nil, delayToo: Bool = false, _ f: (inout ChannelState, Int64) -> Void) {
        if channels == nil, !delayToo, Thread.isMainThread, transportOff {
            engine?.lastMessage = L("고른 덱이 딜레이 중이라 재생 조작을 하지 않습니다")
            return
        }
        lock.lock()
        let h = head
        for c in channels ?? selected where c < 2 && (delayToo || !ch[c].delay) { f(&ch[c], h); ch[c].gen += 1 }
        if let st = store { mc_replay_store_protect_deck(st, deckFrameLocked()) }     // before the writer can delete the new position
        lock.unlock()
        publishUI()
    }

    /// Main thread: every selected deck is a Delay. Play, jump, speed and LIVE do nothing then (the windows dim them).
    var transportOff: Bool { !selected.isEmpty && selected.allSatisfy { settings.delayMode.indices.contains($0) && settings.delayMode[$0] } }

    // MARK: AI slow motion

    /// Loads the ML interpolator for the program size in the background, measures this Mac once,
    /// and decides between real-time AI and background AI clips.
    /// When ReplayEngine.shared was created: at launch.
    private let createdAt = CACurrentMediaTime()

    func prepareAI() {
        guard settings.aiSlow else { return }
        // Loading the model builds Metal libraries. While HongMix is still starting (window prewarm, the
        // browser engine and the monitors build Metal state too) this crashed inside Metal (2.4.0 test
        // build 191). Wait until the app has been up for 20 s; the request is kept and runs then.
        let wait = 20 - (CACurrentMediaTime() - createdAt)
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.prepareAI() }
            return
        }
        guard ReplayCaps.aiSupported else {
            aiInfo = L("이 맥/macOS 는 AI 보간 미지원 — GPU 블렌딩으로 부드럽게")
            return
        }
        let fmt = engine.map { Self.recordFormat($0.format) } ?? format
        let w = fmt.width, h = fmt.height, rate = fmt.fps
        lock.lock(); let ready = bgAI != nil && aiPreparedSize == (w, h); lock.unlock()
        if ready { return }
        aiInfo = L("AI 모델 준비 중… (이 맥에서 처음 한 번 10초 정도)")
        aiLoadQueue.async {
            lock_: do {
                self.lock.lock(); let done = self.bgAI != nil && self.aiPreparedSize == (w, h); self.lock.unlock()
                if done { break lock_ }
                guard let ai = AIInterpolator(width: w, height: h),
                      let p = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 4) else {
                    DispatchQueue.main.async { self.aiInfo = L("AI 보간을 시작할 수 없음 — GPU 블렌딩 사용") }
                    return
                }
                let cost = ReplayCaps.aiCostMs(width: w, height: h) ?? ai.measure(bgraPool: p) ?? 999
                self.lock.lock(); self.bgAI = ai; self.aiPreparedSize = (w, h); self.lock.unlock()
                let realtime = ReplayCaps.aiRealtime(width: w, height: h, fps: rate)
                if realtime {
                    let rt = AIInterpolator(width: w, height: h)
                    self.slowLock.lock(); self.rtAI = rt; self.slowLock.unlock()
                }
                DispatchQueue.main.async {
                    self.aiInfo = realtime
                        ? Lf("AI 실시간 보간 (%@ · %@ ms/프레임)", ReplayCaps.chip, String(format: "%.0f", cost))
                        : Lf("AI 클립 백그라운드 렌더 + 실시간 GPU 블렌딩 (%@ · %@ ms/프레임)", ReplayCaps.chip, String(format: "%.0f", cost))
                }
            }
        }
    }

    private var aiRealtimeActive: Bool {
        let fmt = engine.map { Self.recordFormat($0.format) } ?? format
        return ReplayCaps.aiRealtime(width: fmt.width, height: fmt.height, fps: fmt.fps)
    }

    /// Renders AI in-between frames (¼, ½, ¾) of a clip in the background. Slow Macs only; on fast
    /// Macs playback interpolates in real time instead.
    private func scheduleAI(_ e: ReplayEvent) {
        guard settings.aiSlow, ReplayCaps.aiSupported, !aiRealtimeActive else { return }
        lock.lock()
        let st = store, epoch = aiEpoch
        let kind = ReplaySettings.codecKind(recCodec)
        aiGeneration[e.id, default: 0] += 1
        let gen = aiGeneration[e.id] ?? 0
        lock.unlock()
        guard let st = st, e.outFrame > e.inFrame else { return }
        aiClips[e.id] = ReplayAIClipState(camera: e.camera)
        let fmt = format, quality = settings.quality
        let dir = (settings.folderPath as NSString).appendingPathComponent("session-ai/\(e.id.uuidString)")
        aiQueue.async { [weak self] in
            self?.renderAIClip(e, store: st, kind: kind, epoch: epoch, gen: gen, fmt: fmt, quality: quality, dir: dir)
        }
    }

    private func renderAIClip(_ e: ReplayEvent, store st: OpaquePointer, kind: Int, epoch: Int, gen: Int, fmt: VideoFormat,
                              quality: Int, dir: String) {
        func cancelled() -> Bool {
            lock.lock(); defer { lock.unlock() }
            return aiEpoch != epoch || aiGeneration[e.id] != gen
        }
        func finish(failed: Bool) {
            DispatchQueue.main.async {
                if failed { self.aiClips[e.id]?.failed = true }
            }
        }
        // The model loads on aiLoadQueue; wait for it here, staying cancellable.
        var model: AIInterpolator?
        for _ in 0..<1200 {
            if cancelled() { return }
            lock.lock()
            if aiPreparedSize == (fmt.width, fmt.height) { model = bgAI }
            lock.unlock()
            if model != nil { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard let ai = model, let pool = PixelBufferFactory.makePool(width: fmt.width, height: fmt.height, minimumCount: 8),
              let dec = mc_replay_dec_open_codec(Int32(kind)) else { return finish(failed: true) }
        defer { mc_replay_dec_close(dec) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // offline render: wait for the disk rather than drop frames
        guard let ast = mc_replay_store_open2(dir, 1, 4 * 3600, 32_000_000, 1),
              let sink = mc_replay_sink_new(ast, 0) else { return finish(failed: true) }
        var cfg = mc_output_config()
        cfg.width = Int32(fmt.width); cfg.height = Int32(fmt.height)
        cfg.fps_num = Int32(fmt.fpsNum); cfg.fps_den = Int32(fmt.fpsDen)
        cfg.video_kbps = -72                    // HEVC intra, constant quality (high)
        cfg.audio_kbps = 64
        cfg.keyint_frames = 1
        cfg.hardware = 1
        cfg.pixelbuffer_input = 1
        cfg.packet_cb = mc_replay_sink_cb
        cfg.packet_user = UnsafeMutableRawPointer(sink)
        cfg.priority = -1                       // offline: never gives way to live outputs, never slows them
        let u = strdup("replay:"), f = strdup("null"), v = strdup("hevc")
        cfg.url = UnsafePointer(u); cfg.format = UnsafePointer(f); cfg.video_codec = UnsafePointer(v)
        let out = mc_output_open(&cfg, nil, nil)
        free(u); free(f); free(v)
        guard let out = out else {
            mc_replay_sink_free(sink); mc_replay_store_close(ast, 1)
            return finish(failed: true)
        }
        func decode(_ frame: Int64) -> CVPixelBuffer? {
            var data: UnsafeMutablePointer<UInt8>?
            var got: Int64 = 0
            let n = mc_replay_store_read(st, Int32(e.camera), frame, &data, &got)
            guard n > 0, let d = data else { return nil }
            defer { free(d) }
            guard let pb = PixelBufferFactory.makeBuffer(pool: pool),
                  Self.decodeInto(dec, d, n, pb, fmt.width, fmt.height) else { return nil }
            return pb
        }
        var ok = true
        var prev = decode(e.inFrame)
        let total = Double(e.outFrame - e.inFrame)
        for fr in e.inFrame..<e.outFrame {
            if cancelled() { ok = false; break }
            // Background work: pause while the program is dropping or tight, resume when it has room again.
            if engine?.programStressed(within: 5) == true {
                DispatchQueue.main.async { self.aiClips[e.id]?.paused = true }
                while engine?.programStressed(within: 5) == true && !cancelled() { usleep(200_000) }
                DispatchQueue.main.async { self.aiClips[e.id]?.paused = false }
            }
            if cancelled() { ok = false; break }
            let next = decode(fr + 1)
            if let a = prev, let b = next {
                let t0 = CACurrentMediaTime()
                if let mids = ai.interpolate(a, b, phases: [0.25, 0.5, 0.75], bgraPool: pool) {
                    for (k, pb) in mids.enumerated() {
                        mc_output_push_pixelbuffer(out, Unmanaged.passUnretained(pb).toOpaque(), (fr - e.inFrame) * 4 + Int64(k + 1))
                    }
                }
                // Leave GPU time for the live program: never use more than ~2/3 of the GPU.
                let spent = CACurrentMediaTime() - t0
                Thread.sleep(forTimeInterval: max(0.004, spent * 0.5))
                // keep the encoder queue (8 frames) from overflowing
                var stt = mc_output_stats()
                for _ in 0..<50 {
                    mc_output_get_stats(out, &stt)
                    if stt.queue_depth <= 3 { break }
                    Thread.sleep(forTimeInterval: 0.005)
                }
            }
            prev = next
            if (fr - e.inFrame) % 15 == 0 {
                let p = Double(fr - e.inFrame) / max(1, total)
                DispatchQueue.main.async { self.aiClips[e.id]?.progress = p }
            }
        }
        mc_output_close(out)                // flush the last frames into the clip store
        mc_replay_sink_free(sink)
        mc_replay_store_seal(ast)           // on disk, read-only: frees the 32 MB write queue (it piled up per clip)
        lock.lock()
        let stillValid = ok && aiEpoch == epoch && aiGeneration[e.id] == gen
        if stillValid {
            aiIndex.removeAll { $0.id == e.id }
            aiIndex.append(AIClipRef(id: e.id, inFrame: e.inFrame, outFrame: e.outFrame, camera: e.camera, store: ast))
        }
        lock.unlock()
        if !stillValid {
            mc_replay_store_close(ast, 1)
            return
        }
        DispatchQueue.main.async {
            if self.aiClips[e.id] != nil {
                self.aiClips[e.id]?.progress = 1
                self.aiClips[e.id]?.ready = true
            }
        }
    }

    /// Drops an event's AI clip (deleted, or its angle changed).
    private func dropAI(_ id: UUID) {
        lock.lock()
        aiGeneration[id, default: 0] += 1
        let clips = aiIndex.filter { $0.id == id }
        aiIndex.removeAll { $0.id == id }
        lock.unlock()
        aiClips[id] = nil
        // close after the decks' queues (a tick may hold the clip from its snapshot) and the export queue
        // (a running slow-motion export reads it until it ends)
        afterTicks { self.exportQueue.async { for c in clips { mc_replay_store_close(c.store, 1) } } }
    }

    // MARK: Transport (selected channels)

    func goLive(_ channels: Set<Int>? = nil) {
        let files = decksWithFile.intersection(channels ?? selected)
        modify(channels) { s, _ in s.live = true; s.playing = false; s.stopFrame = nil; s.eventNumber = nil; s.noFile() }
        if !files.isEmpty { fileLeft(files) }
    }

    /// Leaves live mode at the current moment (frozen on "now").
    private func enterReplay(_ s: inout ChannelState, _ h: Int64) {
        if s.live { s.live = false; s.pos = Double(max(0, h)); s.shown = -1 }
    }

    // `on`: these decks instead of the selected ones (a sub Mac has its own selection)
    func playPause(on c: Set<Int>? = nil) {
        modify(c) { s, h in
            self.enterReplay(&s, h)
            if s.file != nil { Self.fromTheStart(&s) }
            else if !s.playing, let stop = s.stopFrame, s.pos >= Double(stop) { s.stopFrame = nil }
            s.playing.toggle()
        }
    }

    func play() { modify { s, h in self.enterReplay(&s, h); Self.fromTheStart(&s); s.playing = true } }
    func pause() { modify { s, h in self.enterReplay(&s, h); s.playing = false } }

    func jump(frames: Int, on c: Set<Int>? = nil) { jump(frames: frames, seconds: nil, on: c) }
    private func jump(frames: Int, seconds: Double?, on c: Set<Int>?) {
        modify(c) { s, h in
            if let x = s.file {
                s.pos = min(Double(x.count - 1), max(0, (s.pos + 1e-6).rounded(.down) + (seconds.map { ($0 * x.rate).rounded() } ?? Double(frames))))
                return
            }
            self.enterReplay(&s, h)
            s.pos = min(Double(max(h, 0)), max(0, s.pos.rounded(.down) + Double(frames)))
            s.stopFrame = nil
        }
    }

    func jump(seconds: Double, on c: Set<Int>? = nil) { jump(frames: Int((seconds * fps).rounded()), seconds: seconds, on: c) }

    func setSpeed(_ v: Double, on c: Set<Int>? = nil) { modify(c) { s, _ in s.speed = max(0.05, min(4, v)) } }
    func changeSpeed(by d: Double) { modify { s, _ in s.speed = max(0.05, min(4, s.speed + d)) } }
    func setReverse(_ on: Bool, on c: Set<Int>? = nil) { modify(c) { s, _ in s.reverse = on } }

    /// Main thread: CAM slot `k` has something to show on the selected decks: a source, or (not on LIVE) footage from before.
    func canShow(_ k: Int) -> Bool {
        guard settings.slots.indices.contains(k) else { return false }
        if settings.slots[k] != nil { return true }
        lock.lock(); defer { lock.unlock() }
        guard let st = store, mc_replay_store_last(st, Int32(k)) >= 0 else { return false }
        return selected.allSatisfy { c in c > 1 || !(ch[c].live || (ch[c].delay && ch[c].target <= 0 && !ch[c].held)) }
    }

    /// A deck that plays recorded pictures keeps its camera when CAM `k` has none for where it is: the old camera's picture
    /// stood on air under the new CAM's name. Returns the decks (0 = A) that kept theirs; the message line says so.
    @discardableResult
    func setCamera(_ k: Int, channels: Set<Int>? = nil) -> [Int] {
        let k = max(0, min(ReplaySettings.maxCameras - 1, k))
        var kept: [Int] = [], ended = false
        var start: Int64 = -1                   // its oldest picture
        lock.lock()
        let clips = (channels ?? selected).filter { $0 >= 0 && $0 < 2 && ch[$0].file != nil }      // the file has one camera
        let to = (channels ?? selected).filter { $0 >= 0 && $0 < 2 && !clips.contains($0) }
        if let st = store, head >= 0 {
            let first = Double(firstFrame(st)), last = mc_replay_store_last(st, Int32(k)), on = recCams.indices.contains(k) && recCams[k]
            start = mc_replay_store_first(st, Int32(k))
            kept = to.sorted().filter { c in
                let s = ch[c]
                // LIVE needs no recording; a Delay that is still building takes the camera for when it begins
                if s.camera == k || s.live || (s.delay && (s.locked || (!s.held && (s.target <= 0 || s.building)))) { return false }
                let pos = max(s.pos, first), runs = s.delay ? !s.held : s.playing && !s.reverse
                guard ReplayDeck.hasPicture(first: start, at: pos, soon: ReplayDeck.wait(runs: runs, delay: s.delay, pos: pos, first: first, rate: fps)) else { return true }
                if !on, ReplayDeck.ended(last: last, at: pos, rate: fps) { ended = true }
                return false
            }
        }
        lock.unlock()
        modify(to.subtracting(kept), delayToo: true) { s, _ in
            if s.camera == k || (s.delay && s.locked) { return }
            s.camera = k
            // at the very oldest footage a CAM's first picture can be a few frames later: a deck that stands goes to it
            if !s.delay, !s.live, !(s.playing && !s.reverse), start >= 0, Double(start) > s.pos { s.pos = Double(start) }
        }
        if Thread.isMainThread { rememberDelayCameras() } else { DispatchQueue.main.async { self.rememberDelayCameras() } }
        if ended || !kept.isEmpty {
            let text = !kept.isEmpty ? Lf("CAM %@에는 이 시점에 녹화된 화면이 없어 카메라를 바꾸지 않았습니다", "\(k + 1)")
                : Lf("CAM %@의 녹화는 이 시점보다 먼저 끝났습니다. 마지막 화면이 나옵니다.", "\(k + 1)")
            let say: () -> Void = { [weak self] in self?.engine?.lastMessage = text }
            if Thread.isMainThread { say() } else { DispatchQueue.main.async(execute: say) }
        }
        if !clips.isEmpty {
            let text = Lf("덱 %@: 다른 맥에서 받은 클립이라 카메라가 하나뿐입니다", clips.sorted().map { $0 == 0 ? "A" : "B" }.joined(separator: ", "))
            DispatchQueue.main.async { [weak self] in self?.engine?.lastMessage = text }
        }
        return kept + clips.sorted()
    }

    /// Main thread: a Delay channel's camera is saved with the project.
    private func rememberDelayCameras() {
        lock.lock(); let now = (0..<2).map { ch[$0].delay ? ch[$0].camera : settings.delayCamera[$0] }; lock.unlock()
        if now != settings.delayCamera { settings.delayCamera = now }
    }

    // MARK: Simple Delay (3.0.2, idea: Doug, PokerGO)
    //
    // A channel in Simple Delay mode plays Replay's own recording at "now − N", continuously: no second encoder,
    // no extra disk writes. Settings and storage stay Replay's. While a channel delays, the store never deletes
    // footage it has not shown yet (mc_replay_store_protect_from); the longest delay is what the buffer keeps now.

    static let delayMinSeconds = 1.0
    /// Longest value Apply / the API takes at all (30 days): keeps the byte math far from Int64 overflow.
    static let delayLimitSeconds = 30.0 * 86400
    /// lock: frames never recorded (Replay recording stopped and started on the same buffer). A delay showing
    /// them holds the last picture and says it is building, instead of a wrong distance.
    /// Every pause within the footage that is kept, oldest first.
    private var recordingGaps: [(from: Int64, to: Int64)] = []
    /// lock: the same for one camera that was taken out, or had no picture, while the others went on; the last frame each one gave.
    private var camGaps = [[(from: Int64, to: Int64)]](repeating: [], count: ReplayEngine.cams)
    private var camFed = [Int64](repeating: -1, count: ReplayEngine.cams)
    /// Seconds per file of the store, which deletes whole files: the buffer gets shorter by this much at a time. 3.0.2: 10 s, it was a
    /// minute (8.7 GB of 4 cameras at once). The index is in memory only: files left by another version are just deleted.
    static let segmentSeconds = ProcessInfo.processInfo.environment["HONGMIX_QC_REPLAY_SEGMENT"].flatMap(Double.init) ?? 10.0
    /// Room kept on top of the delay: one file, plus the frames in flight and time to react (kept at what it was with 1-minute files).
    static let delayMarginSeconds = 90.0

    private var delayWarnLevel = 0      // main: 0 none, 1 low, 2 can't keep the delay

    func isDelay(_ c: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return c >= 0 && c < 2 && ch[c].delay }

    /// Channel modes follow the settings (the picker, a loaded project). Off = Replay, live at once.
    private func syncDelayModes() {
        lock.lock()
        let h = head, st = store
        let first = st.map { firstFrame($0) } ?? -1
        var wentOn = [false, false]
        for c in 0..<2 {
            let on = settings.delayMode[c]
            guard ch[c].delay != on else { continue }
            wentOn[c] = on
            if on {
                ch[c].delay = true
                ch[c].noFile()
                ch[c].live = false; ch[c].playing = false; ch[c].stopFrame = nil; ch[c].eventNumber = nil
                ch[c].speed = 1; ch[c].reverse = false; ch[c].held = false
                ch[c].target = Int64((settings.delaySeconds[c] * fps).rounded())
                ch[c].pos = Double(max(h - ch[c].target, first >= 0 ? first : max(0, h)))
                ch[c].shown = -1
            } else {
                ch[c].delay = false; ch[c].held = false; ch[c].building = false; ch[c].locked = false
                ch[c].live = true; ch[c].playing = false
            }
            ch[c].gen += 1
        }
        lock.unlock()
        for c in 0..<2 where !settings.delayMode[c] { delayPending[c] = nil }
        // just switched on and not on air: what it showed last may be live; an output given this channel now must not send it
        for c in 0..<2 where wentOn[c] && !delayOnAir(c) {
            let shown = (engine?.inputs ?? []).compactMap { $0 as? ReplayInput }.filter { $0.channel == c }
            decks[c].queue.async { [self] in          // after a player tick that is running now: it could put one live picture back
                deckSlots[c].clear()
                shown.forEach { $0.dropPictures() }
            }
        }
        updateProtection()
        publishUI()
    }

    /// The mode picker (saved with the project). Simple Delay reads Replay's recording: while it is off the
    /// channel says so and offers to start it.
    /// On air it asks first (the picture would jump); `confirmed` = the answer, or the API.
    func setDelayMode(_ c: Int, _ on: Bool, confirmed: Bool = false) {
        guard c >= 0, c < 2, settings.delayMode[c] != on else { return }
        lock.lock(); let locked = ch[c].delay && ch[c].locked; lock.unlock()
        if locked { return }                                        // 3.0.2 review: Lock holds the mode too
        if !confirmed && delayOnAir(c) { delayPending[c] = .mode(delay: on); return }
        var s = settings
        s.delayMode[c] = on
        settings = s
        rememberDelayCameras()
        delayPending[c] = nil
    }

    /// Bytes Replay writes per second now (cameras recording, or set up) — the delay's cost.
    var bytesPerSecond: Double {
        lock.lock(); let cams = recCameras.compactMap { $0 }.count; lock.unlock()
        return Double(estimate(cameras: max(1, cams > 0 ? cams : settings.assignedCount)).perHour) / 3600
    }

    /// Where Replay writes and how much a second, for the disk test: with the cameras set up now. No camera = nothing.
    var diskNeed: (folder: String, bytesPerSecond: Double) { (spaceFolder, settings.assignedCount > 0 || recording ? bytesPerSecond : 0) }

    /// 3.0.2: what the buffer still takes of its disk, for the recording time left: up to its size limit, and with automatic
    /// deletion never into the last `reserve` bytes (then it only replaces old footage). nil = not recording.
    func diskWriter() -> (path: String, writer: DiskForecast.Writer)? {
        lock.lock(); let st = store; lock.unlock()
        guard recording, let st else { return nil }
        let most: Double? = settings.maxBytes > 0 ? max(0, Double(settings.maxBytes - mc_replay_store_bytes(st))) : nil
        return (spaceFolder, .init(id: "replay", disk: 0, rate: max(1, bytesPerSecond), most: most,
                                           keepsFree: settings.autoDelete ? Double(keepBytes(Int64.max / 4)) : 0, isRecording: false))
    }

    /// What the buffer can keep now (bytes), the same rule as refreshLimit: auto-delete = free space − reserve
    /// (+ what it already holds) capped by the maximum size, at least 1 GB; else the maximum size, or (no limit,
    /// nothing is deleted) what fits on the disk. nil = free space not measured yet.
    func delayRetentionBytes() -> Int64? {
        guard let free = cachedFreeSpace() else { return nil }
        lock.lock(); let st = store; lock.unlock()
        let used = st.map { mc_replay_store_bytes($0) } ?? 0
        let room = used + max(0, free - keepBytes(free))
        let maxBytes = settings.maxBytes
        if settings.autoDelete { return max(maxBytes > 0 ? min(maxBytes, room) : room, 1_000_000_000) }
        return maxBytes > 0 ? min(maxBytes, used + free) : room
    }

    /// Longest Simple Delay the buffer keeps now (s): retention − margin. nil = unknown.
    func delayMaxSeconds() -> Double? {
        guard let r = delayRetentionBytes() else { return nil }
        let bps = bytesPerSecond
        guard bps > 0 else { return nil }
        return max(0, Double(r) / bps - Self.delayMarginSeconds)
    }

    /// Bytes a delay of `seconds` needs in the buffer.
    func delayNeededBytes(_ seconds: Double) -> Int64 {
        let s = min(max(0, seconds.isFinite ? seconds : 0), Self.delayLimitSeconds)
        return Int64((s + Self.delayMarginSeconds) * max(0, bytesPerSecond))
    }

    /// A Replay A/B input of this channel goes out: on air, or straight to an output or display (Output 2–4 on their own card).
    func delayOnAir(_ c: Int) -> Bool {
        guard let e = engine else { return false }
        return e.inputs.contains { ($0 as? ReplayInput)?.channel == c && e.delayGoesOut($0.id) }
    }
    /// What the window writes next to it: on air ("PGM"), or on another output only ("OUT"). nil = goes nowhere.
    func delayAirTag(_ c: Int) -> String? {
        guard delayOnAir(c), let e = engine else { return nil }
        return e.inputs.contains { ($0 as? ReplayInput)?.channel == c && e.isOnAir($0.id) } ? "PGM" : "OUT"
    }

    enum DelayResult: Equatable { case applied, asked, locked, refused }

    /// Apply (window, API). On air it asks first (`confirmed` = the answer, or the API); never more than the buffer keeps.
    @discardableResult
    func applyDelay(_ c: Int, seconds raw: Double, confirmed: Bool = false) -> DelayResult {
        guard c >= 0, c < 2, isDelay(c) else { return .refused }
        lock.lock(); let locked = ch[c].locked; lock.unlock()
        if locked { return .locked }
        let seconds = min(max(Self.delayMinSeconds, raw.isFinite ? raw : 0), Self.delayLimitSeconds)
        if let mx = delayMaxSeconds(), seconds > mx + 0.5 {
            delayPending[c] = .tooBig(seconds: seconds, needed: delayNeededBytes(seconds),
                                      usable: delayRetentionBytes() ?? 0, max: mx)
            return .asked
        }
        if !confirmed && delayOnAir(c) { delayPending[c] = .change(seconds: seconds); return .asked }
        setTarget(c, frames: Int64((seconds * fps).rounded()))
        delayPending[c] = nil
        return .applied
    }

    /// Both channels (the Monitor tab's "Apply the same delay to both"): each as its own Apply.
    func applyDelayBoth(seconds: Double, confirmed: Bool = false) -> [DelayResult] {
        (0..<2).map { isDelay($0) ? applyDelay($0, seconds: seconds, confirmed: confirmed) : .refused }
    }

    /// LIVE: no delay (dump). On air it asks first.
    @discardableResult
    func delayLive(_ c: Int, confirmed: Bool = false) -> DelayResult {
        guard c >= 0, c < 2, isDelay(c) else { return .refused }
        lock.lock(); let locked = ch[c].locked, already = ch[c].target == 0 && !ch[c].held; lock.unlock()
        if locked { return .locked }
        if already { return .applied }
        if !confirmed && delayOnAir(c) { delayPending[c] = .live; return .asked }
        lock.lock()
        ch[c].held = false; ch[c].target = 0; ch[c].building = false; ch[c].shown = -1; ch[c].gen += 1
        lock.unlock()
        delayPending[c] = nil
        AppLog.info("Replay \(c == 0 ? "A" : "B") Delay: LIVE")
        updateProtection(); publishUI()
        return .applied
    }

    /// Hold: the picture stops, the delay grows by the hold. Release: plays on from there.
    @discardableResult
    func delayHold(_ c: Int, _ on: Bool? = nil) -> DelayResult {
        guard c >= 0, c < 2, isDelay(c) else { return .refused }
        lock.lock()
        if ch[c].locked { lock.unlock(); return .locked }
        let hold = on ?? !ch[c].held
        if hold != ch[c].held {
            if hold {
                ch[c].held = true
            } else {
                ch[c].held = false
                ch[c].target = max(ch[c].target, head - Int64(ch[c].pos))   // grew by the hold (a build-up still pending stays)
                ch[c].building = false
            }
            ch[c].gen += 1
        }
        let t = ch[c].target
        lock.unlock()
        if !hold { rememberDelay(c, frames: t) }
        publishUI()
        return .applied
    }

    /// −10 s / +10 s: shorter jumps ahead, longer goes back as far as the footage reaches.
    @discardableResult
    func delayNudge(_ c: Int, seconds: Double) -> DelayResult {
        guard c >= 0, c < 2, isDelay(c) else { return .refused }
        lock.lock(); let locked = ch[c].locked, t = ch[c].target, held = ch[c].held, pos = ch[c].pos, h = head; lock.unlock()
        if locked { return .locked }
        let now = held ? Double(max(0, h - Int64(pos))) / fps : Double(t) / fps
        let want = max(0, now + seconds)
        if want > now, let mx = delayMaxSeconds(), want > mx + 0.5 {
            delayPending[c] = .tooBig(seconds: want, needed: delayNeededBytes(want), usable: delayRetentionBytes() ?? 0, max: mx)
            return .asked
        }
        if want < Self.delayMinSeconds { return delayLive(c) }     // 3.0.2 review: to 0 = LIVE, with its on-air question
        if held { lock.lock(); ch[c].held = false; lock.unlock() }
        setTarget(c, frames: Int64((want * fps).rounded()))
        return .applied
    }

    /// API / Companion state, channel A then B: mode, applied delay and distance from live (s), held, building,
    /// locked, on air, camera (1–4), max (s, -1 = unknown).
    func delayState() -> [[String: Any]] {
        let ui = channelsUI
        let mx = live.status.delayMax.map { ($0 * 10).rounded() / 10 } ?? -1
        return (0..<min(2, ui.count)).map { c -> [String: Any] in
            let u = ui[c]
            let r = { (f: Int64) in (Double(f) / self.fps * 100).rounded() / 100 }
            return ["channel": c == 0 ? "A" : "B", "mode": u.delay ? "delay" : "replay",
                    "delay": u.delay ? r(u.target) : 0, "distance": u.delay ? r(u.distance) : 0,
                    "held": u.held, "building": u.building, "locked": u.locked,
                    "onAir": delayOnAir(c), "camera": u.camera + 1, "max": mx,
                    "late": u.late.pictures, "lateLongest": u.late.longest, "lateSound": u.late.sound,
                    "warning": u.delay ? (live.status.delayWarning ?? "") : ""]
        }
    }

    /// 3.0.2: a locked Delay also holds the recording it plays (Stop recording, Delete all). nil = none, or nothing records
    /// (Lock can only be switched off while recording).
    var lockedDelay: Int? {
        guard recording else { return nil }
        lock.lock(); defer { lock.unlock() }
        return ch.indices.first { ch[$0].delay && ch[$0].locked }
    }

    func setDelayLocked(_ c: Int, _ on: Bool) {
        guard c >= 0, c < 2 else { return }
        lock.lock(); ch[c].locked = on; lock.unlock()     // the player doesn't use it: no gen bump
        if on { delayPending[c] = nil }
        publishUI()
    }

    /// New delay (frames). Longer: back as far as the footage goes, the rest builds up (the picture waits).
    private func setTarget(_ c: Int, frames: Int64) {
        lock.lock()
        let h = head, st = store
        let first = st.map { firstFrame($0) } ?? -1
        let old = ch[c].target
        ch[c].target = max(0, frames)
        ch[c].held = false
        if h >= 0 && (frames > old || old == 0) {
            let want = h - frames
            ch[c].pos = Double(max(want, first >= 0 ? first : want))
            ch[c].building = want < (first >= 0 ? first : want)
        }
        ch[c].shown = -1
        ch[c].gen += 1
        if let st { mc_replay_store_protect_from(st, protectionFrameLocked()) }   // before the writer can delete the new position
        lock.unlock()
        rememberDelay(c, frames: frames)
        AppLog.info("Replay \(c == 0 ? "A" : "B") Delay: \(String(format: "%.2f", Double(frames) / fps)) s")
        updateProtection()
        publishUI()
    }

    /// The applied delay is saved with the project (the value field shows it).
    /// Set while rememberDelay saves the applied value, so settingsChanged doesn't apply it again.
    private var rememberingDelay = false
    private func rememberDelay(_ c: Int, frames: Int64) {
        let secs = Double(frames) / fps
        guard secs >= Self.delayMinSeconds else { return }
        rememberingDelay = true
        defer { rememberingDelay = false }
        var s = settings
        s.delaySeconds[c] = secs
        let units: [Double] = [1, 60, 3600]
        let inUnit = secs / units[s.delayUnits[c]]
        if abs(inUnit * 100 - (inUnit * 100).rounded()) > 0.01 {     // more than two decimals: the largest even unit
            s.delayUnits[c] = secs.truncatingRemainder(dividingBy: 3600) == 0 ? 2 : (secs.truncatingRemainder(dividingBy: 60) == 0 ? 1 : 0)
        }
        settings = s
    }

    /// Footage a delay channel has not shown yet is never deleted (a few seconds of slack before it).
    private func updateProtection() {
        let air = (0..<2).map { delayOnAir($0) }
        lock.lock()
        onAirDeck = air
        if let st = store {                             // locked: the buffer may be closed on another thread
            mc_replay_store_protect_from(st, protectionFrameLocked())
            mc_replay_store_protect_deck(st, deckFrameLocked())
        }
        lock.unlock()
    }

    /// lock: oldest frame an ordinary replay still needs: one that plays, or stands on Program. -1 = none.
    private func deckFrameLocked() -> Int64 {
        var from: Int64 = -1
        let tight = store.map { mc_replay_store_pressure($0) > 1 } ?? false
        let first = store.map { firstFrame($0) } ?? -1
        if tight != deckTight { deckTight = tight; AppLog.info("Replay buffer: \(tight ? "no more room to hold back footage for a deck" : "room again")") }
        for c in 0..<2 where !ch[c].delay && !ch[c].live && ch[c].file == nil && (ch[c].playing || onAirDeck[c]) {
            // No more room: only a deck playing forward is worth holding back for (it keeps up from now on). A still picture stays
            // on air without its footage; footage that is gone already needs nothing.
            if tight && (!ch[c].playing || ch[c].reverse) { continue }
            if first >= 0, ch[c].pos < Double(first) { continue }
            let slack = ch[c].playing && ch[c].reverse ? 2 + 2 * ch[c].speed : 2      // asked again once a second
            let p = max(0, Int64(ch[c].pos - slack * fps))
            from = from < 0 ? p : min(from, p)
        }
        return from
    }

    /// lock: oldest frame a delay channel still needs (2 s of slack), -1 = none.
    private func protectionFrameLocked() -> Int64 {
        var from: Int64 = -1
        for c in 0..<2 where ch[c].delay {
            let p = max(0, Int64(ch[c].pos) - Int64(2 * fps))
            from = from < 0 ? p : min(from, p)
        }
        return from
    }

    /// Status (1×/s): the longest delay now, and an early warning when the buffer shrinks under a running delay.
    private func delayStatus(_ s: inout ReplayStatus) {
        updateProtection()
        s.delayMax = delayMaxSeconds()
        lock.lock()
        let longest = (0..<2).filter { ch[$0].delay }.map { max(ch[$0].target, ch[$0].held ? head - Int64(ch[$0].pos) : 0) }.max()
        lock.unlock()
        guard let longest, longest > 0, let mx = s.delayMax else { s.delayWarning = nil; delayWarnLevel = 0; return }
        let need = Double(longest) / fps
        var level = mx < need ? 2 : (mx < need * 1.25 + 300 ? 1 : 0)
        // 3.0.2: the maximum follows the measured size: a warning goes away only with clear room, not back and forth
        if level < delayWarnLevel {
            if delayWarnLevel == 2, mx < need * 1.05 { level = 2 } else if mx < need * 1.35 + 360 { level = max(level, 1) }
        }
        defer { delayWarnLevel = level }
        if mx < Self.delayMinSeconds {       // no room at all (disk nearly full, or a new empty buffer on a full disk)
            s.delayWarning = Lf("리플레이 디스크에 딜레이를 담을 공간이 없습니다 — 지금 딜레이(%@)의 남은 구간은 지우지 않고 지키지만, 새 녹화가 실패할 수 있습니다. 공간을 비우거나 리플레이 설정 › 저장 위치를 바꾸세요.",
                                ReplayText.duration(need))
        } else if level == 2 {
            s.delayWarning = Lf("리플레이 버퍼가 줄어 지금 딜레이(%@)를 다 담지 못합니다 — 남은 딜레이 구간은 지우지 않고 지키지만, 새 녹화가 실패할 수 있습니다. 딜레이를 %@ 이하로 줄이거나 공간을 비우세요.",
                                ReplayText.duration(need), ReplayText.duration(mx))
        } else if level == 1 {
            s.delayWarning = Lf("리플레이 버퍼 여유가 줄고 있습니다 — 지금 최대 딜레이 %@ (적용 %@).",
                                ReplayText.duration(mx), ReplayText.duration(need))
        } else {
            s.delayWarning = nil
        }
        if level > delayWarnLevel, let w = s.delayWarning {      // logged once per step up, not on every number change
            engine?.blackbox.record(.outputError, w)
            engine?.lastMessage = w
        }
    }

    // MARK: Events

    /// Mark In at the replay position (when replaying) or at "now" (live). 3.0.2: `channel` = that channel's
    /// picture (a Simple Delay channel marks the delayed picture), else the selected one.
    /// 3.0.8, a sub Mac: `deck` = its selected one, `at` = the frame it meant for a channel (nil = now).
    func markIn(channel: Int? = nil, deck: Int? = nil, at: ((Int) -> Int64?)? = nil) {
        let at = markPoint(channel ?? deck, at)
        pendingIn = at
        pendingChannel = channel
        lock.lock(); pendingFrom = channel ?? deck ?? selected.min() ?? 0; lock.unlock()
    }
    /// The channel whose timeline the pending IN was taken from (an OUT on another channel can't pair with it).
    private var pendingFrom = 0

    @discardableResult
    func markOut(channel: Int? = nil, deck: Int? = nil, at: ((Int) -> Int64?)? = nil) -> String? {
        let c = channel ?? pendingChannel          // OUT on the channel the IN was marked on
        if let channel, pendingIn != nil, channel != pendingFrom {
            markIn(channel: channel, at: at)       // 3.0.2 review: another channel's timeline — this is a fresh IN
            return nil
        }
        let out = markPoint(c ?? deck, at)
        guard let i = pendingIn else { return markInOut(seconds: 5, channel: c ?? deck, at: at) }
        pendingIn = nil
        pendingChannel = nil
        return addEvent(inFrame: min(i, out), outFrame: max(i, out), channel: c ?? deck)
    }
    private(set) var pendingChannel: Int?

    /// Event of the last N seconds (one button, like "-5 s / -10 s / -20 s").
    @discardableResult
    func markInOut(seconds: Double, channel: Int? = nil, at: ((Int) -> Int64?)? = nil) -> String? {
        let out = markPoint(channel, at)
        pendingIn = nil
        pendingChannel = nil
        return addEvent(inFrame: max(0, out - Int64(seconds * fps)), outFrame: out, channel: channel)
    }

    private func markPoint(_ channel: Int? = nil, _ at: ((Int) -> Int64?)? = nil) -> Int64 {
        if let f = at?(channel ?? selected.min() ?? 0) { return f }
        lock.lock(); defer { lock.unlock() }
        let c = channel ?? selected.min() ?? 0
        return ch[c].live || ch[c].file != nil ? head : Int64(ch[c].pos)       // on another Mac's clip: now
    }

    /// 2.9.6: no clip without pictures (right after Start Recording the marks were before the first frame:
    /// an empty event with TC 00:00:00:00). IN is moved to the first recorded frame.
    @discardableResult
    private func addEvent(inFrame rawIn: Int64, outFrame: Int64, channel: Int? = nil) -> String? {
        lock.lock(); let st = store; lock.unlock()
        let first = st.map { firstFrame($0) } ?? -1
        guard first >= 0, outFrame > first else { return "No replay video recorded yet" }
        let inFrame = gapsNow.reduce(max(rawIn, first)) { ReplayDeck.afterGap($0, $1) }      // nothing was recorded there: it stood on the picture before
        guard outFrame > inFrame, outFrame >= 0 else { return "Clip too short" }
        lock.lock(); let cam = ch[channel ?? selected.min() ?? 0].camera; lock.unlock()
        let n = (events.map { $0.number }.max() ?? 0) + 1
        let e = ReplayEvent(number: n, inFrame: inFrame, outFrame: outFrame, camera: cam)
        events.append(e)
        scheduleAI(e)
        ReplayMacHooks.clipMade?(e)
        // after the export's run-out after OUT has been recorded, so the clip ends like a manual export
        if settings.toVideoCue {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(ReplayExportOptions.saved.pad) + 0.5) { [weak self] in
                guard let self, let e = self.events.first(where: { $0.id == e.id }) else { return }   // deleted meanwhile; IN / OUT as they are now
                self.sendToVideoCue([e])
            }
        }
        return nil
    }

    /// Clips as files (16:9, the clip's angle, normal speed; the export folder and codec) at the end of the
    /// Video Cue playlist "Replays" of the player set in the replay settings.
    func sendToVideoCue(_ evs: [ReplayEvent]) {
        // a clip still exporting isn't exported a second time (double click, API GO twice): no duplicate cue
        let evs = evs.filter { exports[$0.id] == nil }
        guard !evs.isEmpty else { return }
        var o = ReplayExportOptions.saved
        o.aspect = 0; o.allAngles = false; o.speed = 0
        let player = settings.videoCuePlayer
        export(evs, options: o) { paths in
            // a player that isn't there (set to 3 with two players): player 1, never a new empty player
            (VideoCueEngine.players.first { $0.number == player } ?? .shared).addClips(paths, toList: "Replays")
        }
    }

    func deleteEvent(_ id: UUID) {
        events.removeAll { $0.id == id }
        dropAI(id)
    }

    func renameEvent(_ id: UUID, _ name: String) {
        guard let i = events.firstIndex(where: { $0.id == id }) else { return }
        events[i].name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    /// New IN / OUT of a saved clip. nil = done, else why not (nothing changed). A clip that is playing keeps its old end.
    @discardableResult
    func setEventPoints(_ id: UUID, in inFrame: Int64, out outFrame: Int64) -> String? {
        guard let i = events.firstIndex(where: { $0.id == id }) else { return "No replay clip" }
        guard events[i].inFrame != inFrame || events[i].outFrame != outFrame else { return nil }     // only the name changed
        let (first, h) = recordedRange()
        switch ReplayTrim.check(inFrame, outFrame, first: first, head: h) {
        case .order?: return L("OUT이 IN보다 뒤에 있어야 합니다")
        case .notRecorded?: return L("그 시각은 녹화되어 있지 않습니다")
        case nil: break
        }
        events[i].inFrame = inFrame
        events[i].outFrame = outFrame
        dropAI(id)
        scheduleAI(events[i])
        return nil
    }

    /// First and newest recorded frame (-1 = nothing recorded).
    func recordedRange() -> (Int64, Int64) {
        lock.lock(); let st = store, h = head; lock.unlock()
        return (st.map { firstFrame($0) } ?? -1, h)
    }

    /// What was typed for IN / OUT → the frame. `now` = the point's present frame (the day of a time of day; + and − count from it).
    func trimFrame(_ text: String, now: Int64) -> Int64? {
        let rate = max(1, Int(fps.rounded()))
        switch ReplayTrim.parse(text, rate: rate) {
        case nil: return nil
        case .shift(let s)?: return now + Int64((s * fps).rounded())
        case .clock(let h, let m, let s, let f)?:
            let (first, last) = recordedRange()
            guard first >= 0, let at = wallTime(now),
                  let day = Calendar.current.date(bySettingHour: h, minute: m, second: s, of: at) else { return nil }
            let days = [-1, 0, 1].compactMap { Calendar.current.date(byAdding: .day, value: $0, to: day) }
            guard let near = days.min(by: { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) }) else { return nil }
            return ReplayTrim.frame(at: near.timeIntervalSince1970 + Double(f) / Double(rate), from: first, to: last) { self.wallTime($0)?.timeIntervalSince1970 }
        }
    }

    // MARK: Clip pictures

    /// A small picture of a recorded frame for the clip list. Never in a hurry: one at a time, and not while Program is busy.
    func clipPicture(_ frame: Int64, camera: Int, done: @escaping (CGImage?) -> Void) {
        lock.lock()
        let st = store, epoch = aiEpoch, kind = ReplaySettings.codecKind(recCodec)
        lock.unlock()
        let w = 192, h = max(2, Int(192.0 * Double(format.height) / Double(max(1, format.width)))) & ~1
        guard let st, w > 0, h <= 400 else { return done(nil) }
        pictureQueue.async { [weak self] in
            guard let self else { return }
            func stale() -> Bool { self.lock.lock(); defer { self.lock.unlock() }; return self.aiEpoch != epoch }
            var made: CGImage?
            for _ in 0..<25 where !stale() && self.engine?.programStressed(within: 2) == true { usleep(200_000) }
            if !stale() {
                var data: UnsafeMutablePointer<UInt8>?
                var got: Int64 = 0
                let n = mc_replay_store_read(st, Int32(camera), frame, &data, &got)
                if n > 0, let d = data, abs(got - frame) < 600, let dec = mc_replay_dec_open_codec(Int32(kind)) {
                    let row = w * 4
                    var px = [UInt8](repeating: 0, count: row * h)
                    if mc_replay_dec_decode(dec, d, n, &px, Int32(row), Int32(w), Int32(h)) == 0, let p = CGDataProvider(data: Data(px) as CFData) {
                        made = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                       provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                    }
                    mc_replay_dec_close(dec)
                }
                if let d = data { free(d) }
            }
            DispatchQueue.main.async { done(made) }
        }
    }

    func deleteLastEvent() {
        if let e = events.last { deleteEvent(e.id) }
    }

    func setEventCamera(_ id: UUID, _ cam: Int) {
        guard let i = events.firstIndex(where: { $0.id == id }), events[i].camera != cam else { return }
        events[i].camera = cam
        dropAI(id)
        scheduleAI(events[i])
    }

    /// 3.0.2: the channel clips go to: the first one that is a Replay deck (A when both are). nil = both run a Delay.
    var clipChannel: Int? { (0..<2).first { !isDelay($0) } }

    /// channels nil = the selected decks. A deck running a Delay is never touched: then the other one plays the clip.
    /// nil = it plays, else why not (also shown in the message line).
    @discardableResult
    func playEvent(_ e: ReplayEvent, channels: Set<Int>? = nil, paused: Bool = false) -> String? {
        var to = (channels ?? selected).filter { !isDelay($0) }
        if to.isEmpty, channels == nil {
            guard let c = clipChannel else { engine?.lastMessage = L(Self.noClipDeck); return L(Self.noClipDeck) }
            to = [c]
        }
        if let why = clipGone(e) { engine?.lastMessage = why; return why }
        let from = gapsNow.reduce(max(0, e.inFrame - Int64(settings.preRoll * fps))) { ReplayDeck.afterGap($0, $1) }
        modify(to) { s, _ in
            s.noFile()
            s.live = false
            s.camera = e.camera
            s.pos = Double(from)
            s.stopFrame = e.outFrame
            s.playing = !paused
            s.reverse = false
            s.shown = -1
            s.eventNumber = e.number
        }
        return nil
    }

    // MARK: Loading a clip file of the other Mac (3.0.8)

    /// Plays the file from its IN on deck `c` like playEvent. The deck goes on with what it shows until the clip's first pictures are in
    /// memory; a file that does not open in 3 s changes nothing. LIVE, another clip or Delay meanwhile: it does not come any more.
    /// nil = on its way, else why not (also in the message line).
    @discardableResult
    func playFile(_ clip: ReplayDeckClip, path: String, on c: Int) -> String? {
        guard c == 0 || c == 1 else { return nil }
        if isDelay(c) { let t = L("이 채널은 딜레이 중이라 클립을 재생할 수 없습니다"); engine?.lastMessage = t; return t }
        startPlayer()
        let x = ReplayClipFile(path: path, clip: clip)
        lock.lock(); ch[c].coming?.stop(); ch[c].coming = x; lock.unlock()
        x.open { [weak self, weak x] ok in DispatchQueue.main.async { if let self, let x { self.fileOpened(x, on: c, ok) } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak x] in if let self, let x { self.fileOpened(x, on: c, nil) } }
        return nil
    }
    /// `ok` nil: it has not answered.
    private func fileOpened(_ x: ReplayClipFile, on c: Int, _ ok: Bool?) {
        lock.lock()
        let wanted = ch[c].coming === x
        if wanted { ch[c].coming = nil }
        lock.unlock()
        guard wanted else { return }
        guard ok == true else {
            x.stop()
            engine?.lastMessage = ok == nil ? Lf("클립 파일이 응답하지 않아 덱을 바꾸지 않았습니다: %@", x.clip.title)
                : Lf("클립 파일을 열 수 없어 덱을 바꾸지 않았습니다: %@", x.clip.title)
            return
        }
        modify([c]) { s, _ in
            s.noFile()
            s.file = x
            s.live = false
            s.pos = 0
            s.stopFrame = nil
            s.playing = true
            s.reverse = false
            s.shown = -1; s.shownSmooth = false
            s.eventNumber = nil
        }
    }
    /// Decks a clip file plays on.
    private var decksWithFile: Set<Int> { lock.lock(); defer { lock.unlock() }; return Set((0..<2).filter { ch[$0].file != nil }) }
    /// The decks this clip is on or on its way to.
    func decks(playing clip: UUID) -> [Int] { lock.lock(); defer { lock.unlock() }; return (0..<2).filter { ch[$0].file?.clip.id == clip || ch[$0].coming?.clip.id == clip } }

    /// Play at the end of a clip file: from its IN again.
    private static func fromTheStart(_ s: inout ChannelState) {
        if let x = s.file, !s.playing, !s.reverse, s.pos >= Double(x.count - 1) { s.pos = 0; s.shown = -1 }
    }
    /// From a clip file to LIVE while Replay has no pictures (nothing recorded): a deck that goes out keeps the last one and says why.
    private func fileLeft(_ files: Set<Int>) {
        lock.lock(); let empty = store == nil; lock.unlock()
        guard empty else { return }
        for c in files {
            if delayOnAir(c) { engine?.lastMessage = L("리플레이 녹화가 꺼져 있어 라이브 화면이 없습니다. 덱은 클립의 마지막 화면을 유지합니다"); continue }
            let ins = (engine?.inputs ?? []).compactMap { $0 as? ReplayInput }.filter { $0.channel == c }
            decks[c].queue.async { [self] in deckSlots[c].clear(); ins.forEach { $0.dropPictures() } }
        }
    }

    @discardableResult
    func playLastEvent() -> String? {
        guard let e = events.last else { return "No replay clip" }
        return playEvent(e)
    }

    /// The clip's footage was deleted meanwhile: it would show a picture of another moment. nil = there is some.
    private func clipGone(_ e: ReplayEvent) -> String? {
        ReplayDeck.isGone(out: e.outFrame, first: recordedRange().0) ? Lf("클립 %@의 녹화분은 이미 지워져 재생할 수 없습니다", "\(e.number)") : nil
    }
    private var gapsNow: [(from: Int64, to: Int64)] { lock.lock(); defer { lock.unlock() }; return recordingGaps }

    private static let noClipDeck = "두 채널 모두 딜레이입니다 — 하나를 리플레이로 바꾸세요"
    /// The channel the last clip TAKE put on air: the one whose end goes back to the previous input.
    private var takeChannel = 0

    /// Plays the last event on the clip channel and puts that on air; returns to the previous input at the end.
    func replayToProgram() -> String? {
        guard let e = engine else { return nil }
        guard let ev = events.last else { return L("이벤트가 없습니다 (Mark In/Out 먼저)") }
        guard let c = clipChannel else { return L(Self.noClipDeck) }
        guard let a = e.inputs.first(where: { ($0 as? ReplayInput)?.channel == c }) else {
            return c == 0 ? L("Replay A 입력이 없습니다 — 입력 추가 › Instant Replay") : L("Replay B 입력이 없습니다 — 입력 추가 › Instant Replay")
        }
        if let why = clipGone(ev) { return why }        // before anything goes on air
        takeChannel = c
        if e.programID != a.id {
            back.take(deck: a.id, from: e.programID)
            backWatch = e.programIDSubject.sink { [weak self] id in self?.back.programIs(id) }
        }
        // 2.9.6 (#132): with a Mix / Wipe / Stinger the event waits, cued and paused on its first frame, until it
        // goes out (the transition starts / the stinger's cut point), so viewers see it from the start.
        let cue = e.programID != a.id && settings.inTransition != .cut
        playEvent(ev, channels: [c], paused: cue)
        if e.programID != a.id {
            let gen = cue ? channelGen(c) : nil
            e.takeDirect(a.id, settings.inTransition.direct, durationMs: settings.inDurationMs,
                         onAir: gen.map { g in { [weak self] in self?.startCued(channel: c, gen: g) } })
        }
        return nil
    }

    private func channelGen(_ c: Int) -> Int { lock.lock(); defer { lock.unlock() }; return ch[c].gen }

    /// Any thread (the render thread at a stinger's cut point): start the cued event, unless the operator
    /// touched the channel since it was cued.
    private func startCued(channel c: Int, gen: Int) {
        lock.lock()
        let ok = ch[c].gen == gen && !ch[c].live && !ch[c].playing
        if ok { ch[c].playing = true; ch[c].gen += 1 }
        lock.unlock()
        if ok { DispatchQueue.main.async { [weak self] in self?.publishUI() } }
    }

    private func eventFinished(channels: [Int]) {
        guard channels.contains(takeChannel) else { return }
        let to = back.target
        back = ReplayReturn(); backWatch = nil      // the clip is over: a later take of this channel by hand must not go back to that old camera
        // (`transitioning`: the operator is on the way to another camera already)
        guard settings.autoReturn, let to, let e = engine, !e.transitioning,
              let a = e.inputs.first(where: { ($0 as? ReplayInput)?.channel == takeChannel }), e.programID == a.id else { return }
        if e.input(withID: to) != nil { e.takeDirect(to, settings.outTransition.direct, durationMs: settings.outDurationMs) }
    }

    // MARK: Timecode

    func timecode(_ frame: Int64) -> String {
        lock.lock(); let st = store; lock.unlock()
        let first = st.map { firstFrame($0) } ?? 0
        return elapsedTimecode(frames: max(0, frame - max(0, first)))
    }

    func recordTimecode() -> String {
        lock.lock(); let st = store, h = head; lock.unlock()
        guard let st = st, h >= 0 else { return "00:00:00:00" }
        let first = firstFrame(st)
        return elapsedTimecode(frames: first >= 0 ? max(0, h - first) : 0)
    }

    func selectedTimecode() -> String {
        let c = selected.min() ?? 0
        if let x = channelsUI[c].clip { return x.timecode(channelsUI[c].position) }
        return timecode(channelsUI[c].position)
    }

    /// Recording time (system clock) of the selected deck's position.
    func selectedClock() -> String {
        let c = selected.min() ?? 0
        if let x = channelsUI[c].clip { return x.dayTime(channelsUI[c].position) }
        return recordedClockTimecode(channelsUI[c].position)
    }

    func systemTimecode(_ date: Date = Date()) -> String {
        ReplayClock.day(date, fps: fps)
    }

    /// Wall-clock time (HH:MM:SS:FF) at which a replay frame was recorded.
    func recordedClockTimecode(_ frame: Int64) -> String {
        guard let d = wallTime(frame) else { return "--:--:--:--" }
        return systemTimecode(d)
    }

    func recordingStartText() -> String {
        guard let date = recordingStartedAt else { return "--:--:--" }
        return date.appTime
    }

    func timelineBounds() -> ClosedRange<Double> {
        lock.lock(); let st = store, h = head; lock.unlock()
        guard let st = st, h >= 0 else { return 0...1 }
        let first = firstFrame(st)
        let lo = Double(max(0, first))
        return lo...max(lo + 1, Double(h))
    }

    func seekTimeline(_ frame: Double, channel: Int) {
        modify([channel]) { s, h in      // not a Simple Delay channel (modify skips it)
            if let x = s.file { s.pos = min(Double(x.count - 1), max(0, frame.isFinite ? frame.rounded(.down) : 0)); s.playing = false; return }
            s.live = frame >= Double(h - 1)
            s.pos = max(0, min(Double(h), frame.rounded(.down)))
            s.playing = false
            s.shown = -1
            s.eventNumber = nil
            s.stopFrame = nil           // moved by hand: the clip played before has no say in where it stops
        }
    }

    func pendingDuration() -> String? {
        guard let i = pendingIn else { return nil }
        let out = markPoint(pendingChannel)
        return elapsedTimecode(frames: abs(out - i))
    }

    func elapsedTimecode(frames: Int64) -> String {
        ReplayClock.elapsed(frames, fps: fps)
    }

    func duration(_ e: ReplayEvent) -> String { String(format: "%.1fs", Double(e.outFrame - e.inFrame) / fps) }

    // MARK: API (vMix-compatible names)

    func api(_ fn: String, _ value: String, _ q: [String: String]) -> String? {
        let v = apiDouble(value)
        func cam(_ prefix: String) -> Int? {
            guard fn.hasPrefix(prefix), let n = apiInt(fn.dropFirst(prefix.count)), n >= 1 else { return nil }
            return n - 1
        }
        for (name, on) in [("replayacamera", [0]), ("replaybcamera", [1]), ("replaycamera", nil)] as [(String, Set<Int>?)] {
            guard let n = cam(name) else { continue }
            guard n < Self.cams else { return "Camera 1-\(Self.cams)" }       // CAM 5 used to give CAM 4
            let kept = setCamera(n, channels: on)
            return kept.isEmpty ? nil : "Camera \(n + 1) has nothing recorded at this time: channel \(kept.map { $0 == 0 ? "A" : "B" }.joined(separator: ", ")) unchanged"
        }
        // a value that is no number: say so (these answered OK and did nothing)
        if v == nil, !value.trimmingCharacters(in: .whitespaces).isEmpty,
           ["replayjumpframes", "replayjumpseconds", "replaymarkinout", "replaymarkinoutlive"].contains(fn) {
            return "Value=number"
        }
        switch fn {
        case "replaystartrecording": return startRecording()
        case "replaystoprecording", "replaystartstoprecording":
            if !recording {
                if fn != "replaystoprecording" { return startRecording() }
                lateStart.cancel()
                return nil
            }
            if let c = lockedDelay { return "Channel \(c == 0 ? "A" : "B") is locked" }
            stopRecording()
        case "replaymarkin", "replaymarkinlive": markIn()
        case "replaymarkout": return markOut()
        case "replaymarkinout", "replaymarkinoutlive": return markInOut(seconds: v ?? 5)
        case "replayplay": play()
        case "replaypause": pause()
        case "replayplaypause": playPause()
        case "replaylive": goLive()
        case "replayrecorded": modify { s, h in self.enterReplay(&s, h) }
        case "replayplaylastevent": return playLastEvent()
        case "replayplaylasteventtooutput", "replayplaytooutput": return replayToProgram()
        case "replayplayevent", "replayplayselectedeventtooutput":
            if value.isEmpty { return playLastEvent() }
            guard let n = apiInt(value), let e = events.first(where: { $0.number == n }) else { return "No replay clip" }
            return playEvent(e)
        case "replaydeletelastevent": deleteLastEvent()
        // after 3.0.2: Value2 = clip number (empty = the last clip)
        case "replaytrimin", "replaytrimout", "replayseteventname":
            let which = q["value2"] ?? q["selection"] ?? ""
            guard let ev = which.isEmpty ? events.last : events.first(where: { $0.number == apiInt(which) }) else { return "No replay clip" }
            if fn == "replayseteventname" { renameEvent(ev.id, value); break }
            guard let s = v, s.isFinite, abs(s) < 1e6 else { return "Value=seconds" }
            let d = Int64((s * fps).rounded())
            if let why = setEventPoints(ev.id, in: ev.inFrame + (fn == "replaytrimin" ? d : 0), out: ev.outFrame + (fn == "replaytrimout" ? d : 0)) { return why }
        case "replaycamerasound":         // Value=CAM 1–4, Value2=Own|None|Master|A–G, or an input (number, name, ID)
            guard let k = apiInt(value), (1...Self.cams).contains(k) else { return "Value=1-\(Self.cams)" }
            guard settings.slots[k - 1] != nil else { return "CAM \(k) has no source" }
            let w = (q["value2"] ?? q["selection"] ?? "").trimmingCharacters(in: .whitespaces)
            switch w.lowercased() {
            case "", "own": setSound(k - 1, .own)
            case "none": setSound(k - 1, .none)
            case "master": setSound(k - 1, .bus(0))
            default:
                if let b = AudioBus.index(w), b > 0 { setSound(k - 1, .bus(b)) }
                else if let e = engine, let i = APIProcessor.resolveInput(w, e), !(i is ReplayInput) { setSound(k - 1, .input(i.id)) }
                else { return "Value2=Own|None|Master|A-G|input" }
            }
        case "replayexportlastevent", "replayexportevent":
            // HongMix: Value=horizontal|vertical|square (default: last used); ReplayExportEvent uses Value2/Selection=event number
            var o = ReplayExportOptions.saved
            switch value.lowercased() {
            case "vertical", "9:16": o.aspect = 1
            case "square", "1:1": o.aspect = 2
            case "horizontal", "16:9": o.aspect = 0
            default: break
            }
            let e: ReplayEvent?
            let which = q["value2"] ?? q["selection"] ?? ""
            if fn == "replayexportevent", !which.isEmpty {
                let n = apiInt(which)
                e = events.first { $0.number == n }
            } else {
                e = events.last
            }
            guard let ev = e else { return "No replay clip" }
            export([ev], options: o)
        case "replaytovideocue":   // HongMix: Value = clip number (empty = the last clip) → Video Cue › "Replays"
            guard let ev = value.isEmpty ? events.last : events.first(where: { $0.number == apiInt(value) }) else { return "No replay clip" }
            guard exports[ev.id] == nil else { return "Replay clip is already being exported" }
            sendToVideoCue([ev])
        case "replaysetspeed":
            guard let v = v else { return "Value=speed" }
            setSpeed(v > 4 ? v / 100 : v)
        case "replaychangespeed":
            guard let v = v else { return "Value=speed" }
            changeSpeed(by: v)
        case "replayjumpframes": jump(frames: Int(v ?? 0))
        case "replayjumpseconds": jump(seconds: v ?? 0)
        case "replayfastforward": setReverse(false); setSpeed(2); play()
        case "replayfastbackward": setReverse(true); setSpeed(2); play()
        case "replayforward": setReverse(false)
        case "replayreverse": setReverse(true)
        // 3.0.2 Simple Delay: Channel=A|B (default: the selected channel)
        case "replaydelaymode", "replaydelayset", "replaydelaylive", "replaydelayhold", "replaydelaynudge", "replaydelaylock":
            // a word it doesn't know changes nothing: "yes" used to switch the Delay off, and live went out
            // LIVE takes no value: one that is given (a shortcut or MIDI has no Channel field) can only mean the channel
            let named = (q["channel"] ?? "").isEmpty && fn == "replaydelaylive" ? value : q["channel"] ?? ""
            let chs = named.trimmingCharacters(in: .whitespaces).uppercased()
            guard ["", "A", "B", "1", "2"].contains(chs) else { return "Channel=A|B" }
            let c = chs == "B" || chs == "2" ? 1 : (chs == "A" || chs == "1" ? 0 : (selected.min() ?? 0))
            func result(_ r: DelayResult) -> String? {
                switch r {
                case .applied: return nil
                case .locked: return "Channel \(c == 0 ? "A" : "B") is locked"
                case .refused: return "Channel \(c == 0 ? "A" : "B") is not in Delay mode"
                case .asked:
                    if case .tooBig(_, let need, let usable, let mx)? = delayPending[c] {
                        if mx < ReplayEngine.delayMinSeconds {
                            return "No room for a delay in the Replay buffer now: free up space on the Replay disk or change Replay settings › Storage (can keep \(OutputConfig.bytesText(usable)))"
                        }
                        return "Does not fit in the Replay buffer: needs \(OutputConfig.bytesText(need)), can keep \(OutputConfig.bytesText(usable)), maximum \(Int(mx)) s"
                    }
                    return "Not changed: channel \(c == 0 ? "A" : "B") is on an output and this would go LIVE. Use ReplayDelayLive"
                }
            }
            let lv = value.trimmingCharacters(in: .whitespaces).lowercased()
            /// nil: not a word for on or off.
            func onOff(_ now: Bool) -> Bool? {
                switch lv {
                case "", "toggle": return !now
                case "on", "1", "true": return true
                case "off", "0", "false": return false
                default: return nil
                }
            }
            switch fn {
            case "replaydelaymode":       // Value=On|Off|Toggle (Simple Delay ↔ Replay)
                guard let on = lv == "delay" ? true : lv == "replay" ? false : onOff(isDelay(c)) else { return "Value=On|Off|Toggle" }
                lock.lock(); let locked = ch[c].delay && ch[c].locked; lock.unlock()
                if locked { return "Channel \(c == 0 ? "A" : "B") is locked" }
                setDelayMode(c, on, confirmed: true)
                if on && !recording { engine?.lastMessage = L("딜레이를 켰습니다. 리플레이 녹화를 시작하면 나갑니다.") }     // done, so no error answer
            case "replaydelayset":        // Value=seconds (never more than the buffer keeps; applies on air without asking)
                guard let v = v, v.isFinite, v >= 0 else { return "Value=seconds" }
                return result(v == 0 ? delayLive(c, confirmed: true) : applyDelay(c, seconds: v, confirmed: true))
            case "replaydelaylive": return result(delayLive(c, confirmed: true))
            case "replaydelayhold":       // Value=On|Off (empty = toggle)
                if lv.isEmpty || lv == "toggle" { return result(delayHold(c, nil)) }
                guard let on = onOff(false) else { return "Value=On|Off|Toggle" }
                return result(delayHold(c, on))
            case "replaydelaynudge":      // Value=±seconds (default +10)
                guard lv.isEmpty || v?.isFinite == true else { return "Value=seconds" }
                return result(delayNudge(c, seconds: v ?? 10))
            case "replaydelaylock":       // Value=On|Off|Toggle
                guard let on = onOff(channelsUI[c].locked) else { return "Value=On|Off|Toggle" }
                setDelayLocked(c, on)
            default: break
            }
        case "replaydelayboth":           // Value=seconds: the same delay on every Simple Delay channel
            guard let v = v, v.isFinite, v > 0 else { return "Value=seconds" }
            let r = applyDelayBoth(seconds: v, confirmed: true)
            if !r.contains(.applied) { return "No Delay channel took it (mode, lock or buffer)" }
        case "replaydelaysoundonly":      // Value=On|Off|Toggle: the option in Replay settings › Delay
            guard let e = engine else { return "Not ready" }
            switch value.trimmingCharacters(in: .whitespaces).lowercased() {
            case "", "toggle": e.delayOnMixes.toggle()
            case "on", "1", "true": e.delayOnMixes = true
            case "off", "0", "false": e.delayOnMixes = false
            default: return "Value=On|Off|Toggle"
            }
        case "replayselectchannela": selected = [0]
        case "replayselectchannelb": selected = [1]
        case "replayselectchannelab": selected = [0, 1]
        default: return "Not supported in HongMix: \(fn)"
        }
        return nil
    }
}

// MARK: - 3.0.8 Mac link: what a sub Mac's window and the combined picture need

/// One look at both decks and the recording.
struct ReplayPictureMarks {
    struct Deck {
        var camera = 0, live = true, delay = false, playing = false, reverse = false, held = false
        var speed = 1.0
        var frame: Int64 = -1           // the picture it shows
        var pos = 0.0, moves = 0.0      // its place, and frames a tick it moves on now (LIVE, a running Delay: 1)
        var clip: String?               // a clip file of the other Mac (its name): no recorded frame, a mark means now
    }
    var decks = [Deck(), Deck()]
    var recording = false
    var first: Int64 = -1, head: Int64 = -1
    var number = 0
    var cams = [UUID?](repeating: nil, count: ReplaySettings.maxCameras)
    var code = false
}

extension ReplayEngine {
    /// Any thread. `drawn`: a MultiView cell shows them (a live deck keeps getting pictures).
    func pictureMarks(drawn: Bool = false) -> ReplayPictureMarks {
        var m = ReplayPictureMarks()
        lock.lock(); defer { lock.unlock() }
        if drawn { picturesAskedAt = CACurrentMediaTime() }
        m.recording = outs.contains { $0 != nil }
        m.first = store.map { firstFrame($0) } ?? -1
        m.head = head
        m.number = aiEpoch
        m.cams = slotIDs
        m.code = sendsCode
        for c in 0..<2 {
            let s = ch[c]
            let live = s.live || s.delay && s.target <= 0 && !s.held
            m.decks[c] = .init(camera: s.camera, live: live, delay: s.delay, playing: s.playing, reverse: s.reverse, held: s.held, speed: s.speed,
                               frame: head < 0 ? -1 : live ? head : s.shown >= 0 ? s.shown : Int64(s.pos), pos: live ? Double(max(0, head)) : s.pos,
                               moves: live ? (m.recording ? 1 : 0) : s.delay ? (s.held || s.building || !m.recording ? 0 : 1) : s.playing ? (s.reverse ? -s.speed : s.speed) : 0)
            if let x = s.file { m.decks[c].clip = x.clip.title; m.decks[c].frame = -1; m.decks[c].pos = Double(max(0, head)); m.decks[c].moves = m.recording ? 1 : 0 }
        }
        return m
    }

    /// The combined picture carries its frame numbers (ReplayFrameCode): only while a sub Mac gets it.
    func setPictureCode(_ on: Bool) { lock.lock(); sendsCode = on; lock.unlock() }

    /// A sub Mac's window shows this Replay: its sound meters and live decks run as for the own window.
    func setMacWatches(_ on: Bool) {
        lock.lock(); let was = macWatches; macWatches = on; lock.unlock()
        if on, !was { startPlayer(); refreshStatus() }
    }

    /// The recording's clock marks after frame `f`.
    func clockMarks(after f: Int64) -> [ReplayClock.Mark] {
        lock.lock(); defer { lock.unlock() }
        guard let k = clockAnchors.lastIndex(where: { $0.tick <= f }) else { return clockAnchors.map { .init(frame: $0.tick, time: $0.time) } }
        return clockAnchors[(k + 1)...].map { .init(frame: $0.tick, time: $0.time) }
    }

    /// CAM 1–4 have recorded pictures.
    func footage() -> [Bool] {
        lock.lock(); defer { lock.unlock() }
        return (0..<Self.cams).map { k in store.map { mc_replay_store_last($0, Int32(k)) >= 0 } ?? false }
    }
}

// MARK: - Clip export (Replay › ⬇ — highlight clips for social media / the edit)

struct ReplayExportOptions: Codable, Equatable {
    /// 0 = 16:9 (programme size) · 1 = 9:16 (1080×1920) · 2 = 1:1 (1080×1080)
    var aspect = 0
    /// horizontal crop centre for 9:16 / 1:1 (0 = left edge, 0.5 = centre, 1 = right edge)
    var cropX = 0.5
    /// false = the clip's angle · true = one file per recorded angle
    var allAngles = false
    /// 0 = normal · 1 = 50 % slow · 2 = AI slow (25 %, uses the clip's AI frames when ready)
    var speed = 0
    /// seconds added before IN and after OUT
    var pad = 1
    /// "h264" · "hevc" · "prores"
    var codec = "h264"
    var folder = (NSHomeDirectory() as NSString).appendingPathComponent("Movies/HongMix Highlights")

    private static let key = "replayExportOptions"
    static var saved: ReplayExportOptions {
        get {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let o = try? JSONDecoder().decode(ReplayExportOptions.self, from: d) else { return ReplayExportOptions() }
            return o
        }
        set { if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: key) } }
    }

    func outputSize(programWidth w: Int, programHeight h: Int) -> (Int, Int) {
        switch aspect {
        case 1: return (1080, 1920)
        case 2: let s = min(1080, w, h); return (s - s % 2, s - s % 2)
        default: return (w, h)
        }
    }
}

extension ReplayEngine {
    private static let exportCI: CIContext = {
        let opts: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false]
        if let dev = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: dev, options: opts) }
        return CIContext(options: opts)
    }()

    /// Exports clips in the background (never touches the live programme or the player).
    /// `done` (main thread): the files written.
    func export(_ evs: [ReplayEvent], options o: ReplayExportOptions, done: (([String]) -> Void)? = nil) {
        lock.lock()
        let st = store, kind = ReplaySettings.codecKind(recCodec), fmt = format, rate = fps
        let recorded = (0..<Self.cams).map { recCameras[$0] != nil }
        let epoch = aiEpoch
        lock.unlock()
        let follow = settings.audioFollowsCamera
        guard let st else { exportMessage = L("녹화된 리플레이가 없습니다"); return }
        for e in evs { exports[e.id] = 0 }
        exportQueue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.createDirectory(atPath: o.folder, withIntermediateDirectories: true)
            var written: [String] = []
            var failed = 0
            self.lastExportError = ""
            for e in evs {
                let cams = o.allAngles ? (0..<Self.cams).filter { recorded[$0] || $0 == e.camera } : [e.camera]
                for (ci, cam) in cams.enumerated() {
                    let r = self.exportOne(e, cam: cam, options: o, store: st, kind: kind, fmt: fmt, fps: rate, follow: follow, epoch: epoch) { p in
                        let total = (Double(ci) + p) / Double(max(1, cams.count))
                        DispatchQueue.main.async { if self.exports[e.id] != nil { self.exports[e.id] = total } }
                    }
                    if let r { written.append(r) } else if !o.allAngles || cam == e.camera { failed += 1 }
                }
                DispatchQueue.main.async { self.exports[e.id] = nil }
            }
            DispatchQueue.main.async {
                if written.isEmpty {
                    self.exportMessage = L("내보내기 실패 — 이 구간에 녹화된 프레임이 없습니다")
                        + (self.lastExportError.isEmpty ? "" : " (\(self.lastExportError))")
                } else {
                    self.exportMessage = Lf("클립 %@개 저장: %@", "\(written.count)", (o.folder as NSString).abbreviatingWithTildeInPath)
                        + (failed > 0 ? Lf(" · 실패 %@", "\(failed)") : "")
                }
                done?(written)
            }
        }
    }

    /// One file. Returns its path, or nil when nothing could be written.
    private func exportOne(_ e: ReplayEvent, cam: Int, options o: ReplayExportOptions, store st: OpaquePointer,
                           kind: Int, fmt: VideoFormat, fps: Double, follow: Bool, epoch: Int, progress: @escaping (Double) -> Void) -> String? {
        let padFrames = Int64((Double(o.pad) * fps).rounded())
        let first = max(mc_replay_store_first(st, Int32(cam)), e.inFrame - padFrames)
        let last = min(mc_replay_store_last(st, Int32(cam)), e.outFrame + padFrames)
        guard last > first else { lastExportError = "range \(first)…\(last)"; return nil }
        let (ow, oh) = o.outputSize(programWidth: fmt.width, programHeight: fmt.height)

        // file name: "Clip 0007 CAM2 9x16 2026-11-09 13.55.12.mp4"
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let tag = ["16x9", "9x16", "1x1"][max(0, min(2, o.aspect))]
        let slow = ["", " 50%", " AI-slow"][max(0, min(2, o.speed))]
        let ext = o.codec == "prores" ? "mov" : "mp4"
        let name = String(format: "Clip %04d CAM%d %@%@ %@.%@", e.number, cam + 1, tag, slow, df.string(from: Date()), ext)
        let url = URL(fileURLWithPath: o.folder).appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)

        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: o.codec == "prores" ? .mov : .mp4) }
        catch { lastExportError = "file: \(error.localizedDescription)"; return nil }
        var vset: [String: Any] = [AVVideoWidthKey: ow, AVVideoHeightKey: oh]
        switch o.codec {
        case "prores": vset[AVVideoCodecKey] = AVVideoCodecType.proRes422
        case "hevc":
            vset[AVVideoCodecKey] = AVVideoCodecType.hevc
            vset[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: ow * oh * 6]
        default:
            vset[AVVideoCodecKey] = AVVideoCodecType.h264
            vset[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: ow * oh * 10,
                                                     AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        }
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: vset)
        vin.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vin, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: ow, kCVPixelBufferHeightKey as String: oh,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        guard writer.canAdd(vin) else { lastExportError = "video settings \(ow)x\(oh) \(o.codec)"; return nil }
        writer.add(vin)
        // audio only at normal speed (the player doesn't time-stretch either)
        let withAudio = o.speed == 0
        var ain: AVAssetWriterInput?
        if withAudio {
            let aset: [String: Any] = o.codec == "prores"
                ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioMixer.rate, AVNumberOfChannelsKey: 2,
                   AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                   AVLinearPCMIsNonInterleaved: false]
                : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioMixer.rate, AVNumberOfChannelsKey: 2,
                   AVEncoderBitRateKey: 192_000]
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: aset)
            a.expectsMediaDataInRealTime = false
            if writer.canAdd(a) { writer.add(a); ain = a }
        }
        guard writer.startWriting() else { lastExportError = writer.error?.localizedDescription ?? "writer"; return nil }
        writer.startSession(atSourceTime: .zero)

        // same hardware decode path as the replay player (NV12 IOSurface frames Core Image reads directly)
        guard let dec = mc_replay_dec_open_hw(Int32(kind)) else {
            writer.cancelWriting(); lastExportError = "decoder"; return nil
        }
        defer { mc_replay_dec_close(dec) }
        var aiDec: OpaquePointer?
        defer { if let aiDec { mc_replay_dec_close(aiDec) } }
        lock.lock()
        let aiClip = o.speed == 2 ? aiIndex.first { $0.id == e.id && $0.camera == cam } : nil
        lock.unlock()

        func decode(_ f: Int64) -> CVPixelBuffer? {
            var data: UnsafeMutablePointer<UInt8>?
            var got: Int64 = 0
            let n = mc_replay_store_read(st, Int32(cam), f, &data, &got)
            guard n > 0, let d = data else { return nil }
            defer { free(d) }
            return Self.decodeHW(dec, d, n, fmt.width, fmt.height)
        }
        func decodeAI(_ clip: AIClipRef, _ f: Int64, _ k: Int) -> CVPixelBuffer? {
            let idx = (f - clip.inFrame) * 4 + Int64(k)
            var data: UnsafeMutablePointer<UInt8>?
            var got: Int64 = 0
            let n = mc_replay_store_read(clip.store, 0, idx, &data, &got)
            guard n > 0, let d = data, got == idx else { if let d = data { free(d) }; return nil }
            defer { free(d) }
            if aiDec == nil { aiDec = mc_replay_dec_open_hw(2) }
            return aiDec.flatMap { Self.decodeHW($0, d, n, fmt.width, fmt.height) }
        }
        // crop + scale with Core Image
        let srcRect: CGRect = {
            let W = CGFloat(fmt.width), H = CGFloat(fmt.height)
            switch o.aspect {
            case 1: return ReplayDeck.crop(width: W, height: H, aspect: 9.0 / 16, at: CGFloat(o.cropX))
            case 2: return ReplayDeck.crop(width: W, height: H, aspect: 1, at: CGFloat(o.cropX))
            default: return CGRect(x: 0, y: 0, width: W, height: H)
            }
        }()
        let sx = CGFloat(ow) / srcRect.width, sy = CGFloat(oh) / srcRect.height
        func convert(_ pb: CVPixelBuffer) -> CVPixelBuffer? {
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
            guard let out else { return nil }
            let img = CIImage(cvPixelBuffer: pb).cropped(to: srcRect)
                .transformed(by: CGAffineTransform(translationX: -srcRect.minX, y: -srcRect.minY))
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            Self.exportCI.render(img, to: out, bounds: CGRect(x: 0, y: 0, width: ow, height: oh), colorSpace: nil)
            return out
        }
        let timescale = CMTimeScale(fmt.fpsNum)
        let frameDur = CMTimeValue(fmt.fpsDen)
        let total = Double(last - first + 1)

        // first decodable frame: video and audio both start there (keeps them in sync)
        var startF = first
        while startF < last, decode(startF) == nil { startF += 1 }

        // audio for the whole range (small: ~400 KB per second)
        var audioQueue: [CMSampleBuffer] = []
        if ain != nil {
            var audioSamples: Int64 = 0
            for f in startF...last {
                var data: UnsafeMutablePointer<UInt8>?
                var got: Int64 = 0
                var n = follow ? mc_replay_store_read(st, Self.camAudioStream(cam), f, &data, &got) : -1
                if n <= 0 || got != f {
                    if let d = data { free(d); data = nil }
                    n = mc_replay_store_read(st, Self.audioStream, f, &data, &got)
                }
                let frames = Int(fmt.frameDuration * Double(AudioMixer.rate) + 0.5)
                let floats: [Float]
                if n > 0, got == f, let d = data {
                    floats = Array(UnsafeBufferPointer(start: UnsafeRawPointer(d).assumingMemoryBound(to: Float.self), count: Int(n) / 4))
                } else {
                    floats = [Float](repeating: 0, count: frames * 2)
                }
                if let d = data { free(d) }
                if let sb = Self.audioSample(floats, at: audioSamples) { audioQueue.append(sb) }
                audioSamples += Int64(floats.count / 2)
            }
        }

        // The writer pulls from both tracks when it is ready (Apple's pattern — tracks can't deadlock each other).
        let group = DispatchGroup()
        let vq = DispatchQueue(label: "replay.export.video"), aq = DispatchQueue(label: "replay.export.audio")
        var nextF = startF
        var pending: [CVPixelBuffer] = []
        var lastGood: CVPixelBuffer?
        var outIndex: Int64 = 0
        var wroteAny = false
        var aborted = false, deleted = false
        var videoDone = false
        /// video queue: output frames for the next source frame (1, 2 for 50 %, 4 for AI slow)
        func produce() -> Bool {
            while pending.isEmpty {
                lock.lock(); let stale = aiEpoch != epoch; lock.unlock()
                if stale { aborted = true; return false }    // replay store is closing (cleared / new setup)
                guard nextF <= last else { return false }
                let f = nextF
                nextF += 1
                if let src = decode(f), let c = convert(src) { lastGood = c; wroteAny = true }
                else if f < mc_replay_store_first(st, Int32(cam)) {      // the full buffer deleted it meanwhile: no file with a still in it
                    deleted = true; aborted = true; return false
                }
                guard let cur = lastGood else { continue }
                switch o.speed {
                case 1: pending = [cur, cur]
                case 2:
                    pending = [cur]
                    for k in 1...3 {
                        // AI in-betweens inside the clip; outside (padding) or not rendered yet → hold the frame
                        let mid = aiClip.flatMap { c in (f >= c.inFrame && f < c.outFrame) ? decodeAI(c, f, k).flatMap(convert) : nil }
                        pending.append(mid ?? cur)
                    }
                default: pending = [cur]
                }
                if (f - first) % 10 == 0 { progress(Double(f - first) / total) }
            }
            return true
        }
        group.enter()
        vin.requestMediaDataWhenReady(on: vq) {
            guard !videoDone else { return }
            while vin.isReadyForMoreMediaData {
                if pending.isEmpty && !produce() {
                    videoDone = true; vin.markAsFinished(); group.leave(); return
                }
                let pb = pending.removeFirst()
                if !adaptor.append(pb, withPresentationTime: CMTime(value: outIndex * frameDur, timescale: timescale)) {
                    aborted = true; videoDone = true; vin.markAsFinished(); group.leave(); return
                }
                outIndex += 1
            }
        }
        if let ain {
            var audioDone = false
            group.enter()
            ain.requestMediaDataWhenReady(on: aq) {
                guard !audioDone else { return }
                while ain.isReadyForMoreMediaData {
                    if audioQueue.isEmpty || !ain.append(audioQueue.removeFirst()) {
                        audioDone = true; ain.markAsFinished(); group.leave(); return
                    }
                }
            }
        }
        // generous limit (≈ 30 s per output second); a stalled writer must never hang the export queue
        let limit = DispatchTime.now() + .seconds(max(60, Int(total / max(1, fps) * 30)))
        let finished = group.wait(timeout: limit) == .success
        let stuck = !finished
        if stuck || aborted { wroteAny = false }
        let done = DispatchSemaphore(value: 0)
        if wroteAny {
            writer.finishWriting { done.signal() }
            done.wait()
        } else {
            writer.cancelWriting()
        }
        progress(1)
        guard wroteAny, writer.status == .completed else {
            let werr = (writer.error as NSError?).map { "\($0.domain) \($0.code) \($0.localizedDescription) \(($0.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0)" }
            lastExportError = deleted ? L("내보내는 동안 이 구간의 녹화분이 지워졌습니다")
                : (werr ?? (stuck ? "writer timeout" : "decode \(kind)")) + " frames \(outIndex)"
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url.path
    }

    /// 3.0.8 Mac link: IN to OUT as a movie named `name` in `folder`, the recorded pictures copied as they are; footage that can't be
    /// copied goes through the export above. Waits while Program is busy. `done` (main thread): the file, or nil and why.
    func exportCopy(_ id: UUID, folder: String, name: String, done: @escaping (_ path: String?, _ why: String) -> Void) {
        guard let e = events.first(where: { $0.id == id }) else { return done(nil, "gone") }
        lock.lock()
        let st = store, kind = ReplaySettings.codecKind(recCodec), fmt = format, epoch = aiEpoch
        lock.unlock()
        let follow = settings.audioFollowsCamera
        guard let st else { return done(nil, "gone") }
        exportQueue.async { [weak self] in
            guard let self else { return }
            func over() -> Bool { self.lock.lock(); defer { self.lock.unlock() }; return self.aiEpoch != epoch }
            func answer(_ p: String?, _ why: String = "") { DispatchQueue.main.async { done(p, why) } }
            guard !over() else { return answer(nil, "gone") }
            do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) } catch { return answer(nil, "folder") }
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
            let movie = ReplayCopyMovie(url: url, kind: .init(kind), width: fmt.width, height: fmt.height, fpsNum: fmt.fpsNum, fpsDen: fmt.fpsDen)
            let first = max(mc_replay_store_first(st, Int32(e.camera)), e.inFrame), last = min(mc_replay_store_last(st, Int32(e.camera)), e.outFrame)
            guard first >= 0, last > first else { return answer(nil, "gone") }
            let old = getiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD)
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
            defer { setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, old < 0 ? IOPOL_DEFAULT : old) }
            func read(_ stream: Int32, _ f: Int64) -> (UnsafeMutablePointer<UInt8>, Int)? {
                var data: UnsafeMutablePointer<UInt8>?, got: Int64 = 0
                let n = mc_replay_store_read(st, stream, f, &data, &got)
                guard n > 0, let d = data else { return nil }
                if got != f { free(d); return nil }
                return (d, Int(n))
            }
            var start: Int64 = -1, heard: Int64 = 0, samples: Int64 = 0, ok = true
            for f in first...last {
                if (f - first) % 15 == 0 {
                    for _ in 0..<25 where !over() && self.engine?.programStressed(within: 2) == true { usleep(200_000) }
                    if over() { movie.cancel(); return answer(nil, "gone") }
                }
                guard let (d, n) = read(Int32(e.camera), f) else { continue }       // a missing picture: the one before stays
                defer { free(d) }
                if start < 0 { start = f }
                // the sound of every frame up to this one, also of the missing pictures
                var floats: [Float] = []
                for g in max(start, heard)...f {
                    if let (a, m) = (follow ? read(Self.camAudioStream(e.camera), g) : nil) ?? read(Self.audioStream, g) {
                        floats += UnsafeBufferPointer(start: UnsafeRawPointer(a).assumingMemoryBound(to: Float.self), count: m / 4)
                        free(a)
                    } else { floats += [Float](repeating: 0, count: Int((fmt.frameDuration * Double(AudioMixer.rate)).rounded()) * 2) }
                }
                heard = f + 1
                let sb = Self.audioSample(floats, at: samples)
                samples += Int64(floats.count / 2)
                ok = movie.add(UnsafeBufferPointer(start: d, count: n), index: f - start, sound: sb)
                if !ok { break }
            }
            if ok, start >= 0, movie.finish(length: last - start + 1) { return answer(url.path) }
            movie.cancel()
            if over() || start < 0 { return answer(nil, "gone") }
            AppLog.info("Replay clip \(e.number): not copied (\(movie.problem)), exported instead")
            var o = ReplayExportOptions()
            o.pad = 0; o.codec = kind == 1 || kind == 3 ? "prores" : "hevc"; o.folder = folder
            self.lastExportError = ""
            guard let p = self.exportOne(e, cam: e.camera, options: o, store: st, kind: kind, fmt: fmt, fps: Double(fmt.fpsNum) / Double(fmt.fpsDen), follow: follow, epoch: epoch, progress: { _ in })
            else { return answer(nil, self.lastExportError.isEmpty ? "make" : self.lastExportError) }
            answer(p)
        }
    }

    /// Interleaved stereo Float32 → CMSampleBuffer at sample position `pos` (48 kHz).
    private static func audioSample(_ floats: [Float], at pos: Int64) -> CMSampleBuffer? {
        let frames = floats.count / 2
        guard frames > 0 else { return nil }
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(AudioMixer.rate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                               mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var fmtDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                             magicCookie: nil, extensions: nil, formatDescriptionOut: &fmtDesc) == noErr,
              let fd = fmtDesc else { return nil }
        let bytes = frames * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let bb = block else { return nil }
        let ok = floats.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: bytes) }
        guard ok == noErr else { return nil }
        var sb: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb, formatDescription: fd,
                                                                   sampleCount: frames,
                                                                   presentationTimeStamp: CMTime(value: pos, timescale: CMTimeScale(AudioMixer.rate)),
                                                                   packetDescriptions: nil, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }
}
