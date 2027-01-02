import Foundation

/// Auto recovery (2.8.4), the parts without AppKit: what HongMix had live, its heartbeat, and the rule Backstage
/// uses to decide that HongMix is frozen. Kept pure so tests/recovery checks them without the app.

/// What was live, written by HongMix while it runs (Recovery.swift) and read after Backstage restarted it.
struct LiveState: Codable, Equatable {
    init() {}
    /// 2.9.3: a missing key (file from an older version) is the default, not a failed decode
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pid = try c.decodeIfPresent(Int32.self, forKey: .pid) ?? 0
        clean = try c.decodeIfPresent(Bool.self, forKey: .clean) ?? false
        outputs = try c.decodeIfPresent([UUID].self, forKey: .outputs) ?? []
        multiCorder = try c.decodeIfPresent(Bool.self, forKey: .multiCorder) ?? false
        multiCorderOnly = try c.decodeIfPresent([UUID].self, forKey: .multiCorderOnly)
        paused = try c.decodeIfPresent([UUID].self, forKey: .paused) ?? []
        replay = try c.decodeIfPresent(Bool.self, forKey: .replay) ?? false
        overlays = try c.decodeIfPresent([Int: UUID].self, forKey: .overlays) ?? [:]
        media = try c.decodeIfPresent([UUID: Media].self, forKey: .media) ?? [:]
        ftb = try c.decodeIfPresent(Bool.self, forKey: .ftb) ?? false
        me2Overlays = try c.decodeIfPresent([Int: UUID].self, forKey: .me2Overlays) ?? [:]
        me2FTB = try c.decodeIfPresent(Bool.self, forKey: .me2FTB) ?? false
        masterOverlays = try c.decodeIfPresent([Int: UUID].self, forKey: .masterOverlays) ?? [:]
        masterFTB = try c.decodeIfPresent(Bool.self, forKey: .masterFTB) ?? false
        program = try c.decodeIfPresent(UUID.self, forKey: .program)
        me2Program = try c.decodeIfPresent(UUID.self, forKey: .me2Program)
        below = try c.decodeIfPresent(UUID.self, forKey: .below)
    }

    struct Media: Codable, Equatable {
        var playing: Bool
        var position: Double
    }
    var pid: Int32 = 0
    /// true once HongMix quit normally (menu, Dock, logout): nothing to bring back.
    var clean = false
    /// OutputChannel ids that were running (streams, recordings, NDI, DeckLink …).
    var outputs: [UUID] = []
    var multiCorder = false
    /// 3.0.7: an input's recording was ended on its own: only these still recorded (nil = every ticked input).
    var multiCorderOnly: [UUID]?
    /// 3.0.7: recordings that were paused: output ids and MultiCorder's input ids. They come back paused.
    var paused: [UUID] = []
    /// 2.9.3: instant replay was recording (decodes as false from files of older versions)
    var replay = false
    /// overlay channel (1-based) → input on air
    var overlays: [Int: UUID] = [:]
    /// media inputs: playing and where
    var media: [UUID: Media] = [:]
    /// 2.9.6: fade to black of ME 1, and ME 2's overlays / FTB and the Master Overlays / FTB (ME 2 itself comes back
    /// with the project). A show that was black must not come back with live picture.
    var ftb = false
    var me2Overlays: [Int: UUID] = [:]
    var me2FTB = false
    var masterOverlays: [Int: UUID] = [:]
    var masterFTB = false
    /// Program of ME 1 and ME 2 (nil: empty, or a file of 3.0.4 and before: the project's own stays)
    var program: UUID?
    var me2Program: UUID?
    /// 3.0.9: what stays in the picture below a title on Program (a lower third that was cut in).
    var below: UUID?

    /// Something worth restoring.
    var hasLive: Bool {
        !outputs.isEmpty || multiCorder || replay || !overlays.isEmpty
            || ftb || !me2Overlays.isEmpty || me2FTB || !masterOverlays.isEmpty || masterFTB
    }

    /// Same live set, ignoring playheads (they move every second).
    func sameLive(as o: LiveState) -> Bool {
        outputs == o.outputs && multiCorder == o.multiCorder && multiCorderOnly == o.multiCorderOnly && paused == o.paused && replay == o.replay && overlays == o.overlays && clean == o.clean
            && ftb == o.ftb && me2Overlays == o.me2Overlays && me2FTB == o.me2FTB
            && masterOverlays == o.masterOverlays && masterFTB == o.masterFTB && program == o.program && me2Program == o.me2Program
            && media.mapValues(\.playing) == o.media.mapValues(\.playing)
    }
}

/// Written once a second by a background thread of HongMix (not the main thread, so it keeps coming while the
/// main thread hangs): when the main thread last ran and how many frames the render loop has made.
struct Heartbeat: Codable, Equatable {
    var pid: Int32
    /// seconds since 1970: written now
    var wrote: Double
    /// seconds since 1970: the main thread's last beat
    var main: Double
    /// render loop frame counter
    var render: Int64
}

/// Backstage's frozen check. HongMix counts as frozen only when the picture has stopped too: a main thread that
/// is stuck while the render loop keeps making frames still puts the show on air, and restarting would cut it.
struct HangJudge {
    enum Verdict: Equatable { case ok, uiOnly, frozen }

    var limit: TimeInterval
    private var pid: Int32 = 0
    private var lastRender: Int64 = -1
    private var renderMovedAt: TimeInterval = 0
    private var lastCheck: TimeInterval = 0

    init(limit: TimeInterval) { self.limit = limit }

    /// `now`: seconds since 1970. Call about twice a second.
    /// `watched`: the HongMix Backstage watches — a heartbeat left by an earlier (dead) one is never judged, and
    /// nothing is judged before the first heartbeat of this one.
    mutating func check(now: TimeInterval, beat: Heartbeat?, alive: Bool, watched: Int32) -> Verdict {
        defer { lastCheck = now }
        guard let b = beat, alive, b.pid == watched else { reset(); return .ok }
        // Backstage itself didn't run for a while (Mac asleep, suspended): every clock looks stale — start over
        if lastCheck > 0 && now - lastCheck > 3 { reset() }
        if b.pid != pid { reset(); pid = b.pid }
        if b.render != lastRender || renderMovedAt == 0 {
            lastRender = b.render
            renderMovedAt = now
        }
        // even the background thread stopped: the whole process — or only a starved thread on a busy Mac, so
        // this needs much longer than the limit
        let writerStale = now - b.wrote > limit * 3
        let mainStale = now - b.main > limit
        let renderStale = now - renderMovedAt > limit
        if writerStale && renderStale { return .frozen }
        if mainStale && renderStale { return .frozen }
        if mainStale { return .uiOnly }
        return .ok
    }

    private mutating func reset() {
        pid = 0
        lastRender = -1
        renderMovedAt = 0
    }
}

/// Settings › General › Crash safety net (shared with Backstage, which reads HongMix's defaults).
enum RecoverySettings {
    static let resumeKey = "recoveryResume"
    static let hangKey = "recoveryHang"
    static let hangSecondsKey = "recoveryHangSeconds"
    static let choices = [10, 20, 30]
    /// Backstage passes this when it starts HongMix again after a crash or freeze.
    static let relaunchedFlag = "--recovered"

    static var resume: Bool { UserDefaults.standard.object(forKey: resumeKey) as? Bool ?? false }
    static var hang: Bool { UserDefaults.standard.object(forKey: hangKey) as? Bool ?? false }
    static var hangSeconds: Int {
        let v = UserDefaults.standard.integer(forKey: hangSecondsKey)
        return choices.contains(v) ? v : 10
    }
}
