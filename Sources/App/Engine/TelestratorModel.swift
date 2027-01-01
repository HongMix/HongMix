import Foundation

/// Telestrator: the pure parts (no UI, no media): fragments, drawings, what the presenter's page may send, and the clock.
/// Points are 0…1 of the picture, so tablet and Program always agree.
struct TeleStroke: Codable, Equatable {
    enum Tool: String, Codable { case pen, arrow, line, circle, spot }
    var tool: Tool
    var color: String           // yellow, red, blue, white
    var pts: [[Double]]

    static let colors = ["yellow", "red", "blue", "white"]
    static let maxPoints = 3000, maxStrokes = 80

    /// From a remote page: points on (or just beside) the picture, a known color, capped. nil = nothing left to draw.
    var clean: TeleStroke? {
        let p = pts.prefix(Self.maxPoints).filter { $0.count == 2 && $0[0].isFinite && $0[1].isFinite }
            .map { [min(1.2, max(-0.2, $0[0])), min(1.2, max(-0.2, $0[1]))] }
        guard !p.isEmpty else { return nil }
        return TeleStroke(tool: tool, color: Self.colors.contains(color) ? color : "yellow", pts: p)
    }
    static func clean(_ l: [TeleStroke]) -> [TeleStroke] { l.prefix(maxStrokes).compactMap(\.clean) }
}

/// A drawing kept with the frame it was made on.
struct TeleMark: Codable, Equatable { var t: Double; var strokes: [TeleStroke] }

/// One clip the presenter can call up. Its files are in <folder>/<id>/ (TeleFiles).
struct TeleFragment: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var source: String                  // the file it was made from
    var start = 0.0, end: Double?       // part of the source (nil = to its end)
    var duration = 0.0, fps = 0.0       // known once made
    var trimIn = 0.0, trimOut: Double?  // the presenter's own in / out
    var marks: [TeleMark] = []
    var ready = false, smooth = false   // smooth: in-between frames for slow motion are there
    var error: String?
    var last: Double { max(trimIn, min(trimOut ?? duration, duration)) }

    static let maxMarks = 40
    /// Which fragment gets AI frames now: only when nothing is being made and every fragment is ready or has failed
    /// (else the pass would be started and dropped over and over, opening an encoder each time).
    static func toSmooth(_ l: [TeleFragment], making: Bool, smoothing: Bool, skip: Set<UUID>) -> TeleFragment? {
        guard !making, !smoothing, l.allSatisfy({ $0.ready || $0.error != nil }) else { return nil }
        return l.first { $0.ready && !$0.smooth && !skip.contains($0.id) }
    }
    mutating func trim(_ a: Double, _ b: Double) {
        guard a.isFinite, b.isFinite, duration > 0 else { return }
        let i = max(0, min(a, duration)), o = max(0, min(b, duration))
        guard o - i >= 0.2 else { return }
        trimIn = i; trimOut = o
    }
}

/// What the presenter's page sends (one JSON object per WebSocket text frame).
struct TeleMessage: Codable {
    struct Pane: Codable, Equatable { var id: UUID; var t: Double }
    var op: String
    var panes: [Pane]?
    var playing: Bool?
    var rate: Double?
    var strokes: [TeleStroke]?
    var reveal: Bool?
    var from: Int?
    var pts: [[Double]]?
    var p: [Double]?
    var color: String?
    var seconds: Double?
    var name: String?
    var id: UUID?
    var ids: [UUID]?
    var a: Double?, b: Double?
    var marks: [TeleMark]?

    static let limit = 8_000_000        // bytes: a clip with all its drawings, not a file
    static func read(_ d: Data) -> TeleMessage? { d.count > limit ? nil : try? JSONDecoder().decode(TeleMessage.self, from: d) }
}

/// Where each picture is. Runs on program frames (never on a timer or on message arrival), so motion is even at any speed.
struct TeleTransport: Equatable {
    struct Pane: Equatable {
        var id: UUID
        var pos: Double                 // shown now
        var target: Double              // where a scrub goes
        var asked: Double               // the page's last number, to see whether it moved
    }
    struct Clip { var fps: Double; var end: Double }
    static let rates = 0.1...2.0

    private(set) var panes: [Pane] = []
    private(set) var playing = false
    private(set) var rate = 1.0

    /// Applies the page's state. The picture on air never jumps for the network delay: on a stop it stays on the frame it
    /// shows, and the page follows. Returns true when the page must take over our positions.
    mutating func apply(_ new: [TeleMessage.Pane], playing on: Bool, rate r: Double, clips: (UUID) -> Clip?) -> Bool {
        if r.isFinite { rate = min(Self.rates.upperBound, max(Self.rates.lowerBound, r)) }
        let stopping = playing && !on
        var held = false
        var out: [Pane] = []
        for (i, n) in new.prefix(2).enumerated() where n.t.isFinite {
            guard let c = clips(n.id) else { continue }
            let t = min(max(0, n.t), c.end)
            guard panes.indices.contains(i), panes[i].id == n.id else {
                out.append(Pane(id: n.id, pos: t, target: t, asked: n.t)); continue
            }
            var p = panes[i]
            if stopping, abs(t - p.pos) < 0.5 {
                p.pos = Self.snap(p.pos, c.fps); p.target = p.pos; held = true
            } else if !(playing && on), abs(n.t - p.asked) > 1e-6 {
                p.target = t
                if on || abs(t - p.pos) > 1 { p.pos = t }        // play from there, or a jump: no ride through the clip
            }
            p.asked = n.t
            out.append(p)
        }
        panes = out
        playing = on && !out.isEmpty
        return held
    }

    /// One program frame (or more, when frames were missed) further.
    mutating func advance(_ dt: Double, clips: (UUID) -> Clip?) {
        for i in panes.indices {
            guard let c = clips(panes[i].id) else { continue }
            if playing {
                panes[i].pos = min(c.end, panes[i].pos + dt * rate); panes[i].target = panes[i].pos
            } else {
                // finger positions come in unevenly: glide to them in a few frames
                let d = panes[i].target - panes[i].pos
                panes[i].pos = abs(d) < 0.6 / max(1, c.fps) ? panes[i].target : panes[i].pos + d * 0.5
            }
        }
        if playing, panes.allSatisfy({ p in clips(p.id).map { p.pos >= $0.end } ?? true }) { playing = false }
    }

    mutating func drop(_ id: UUID) { panes.removeAll { $0.id == id }; if panes.isEmpty { playing = false } }

    /// The start of the source frame shown at `t`: a drawing belongs to a real frame, not to an in-between one.
    static func snap(_ t: Double, _ fps: Double) -> Double { fps > 0 ? ((t + TeleMath.slack) * fps).rounded(.down) / fps : t }
}

enum TeleMath {
    /// A growing recording: its last fragment is still being written, so a clip waits until its end is this far behind.
    static let liveMargin = 2.5
    /// `paused`: seconds the recording has been paused. All of it is in the file by then and nothing follows.
    static func ready(end: Double, duration: Double, growing: Bool, paused: Double = 0) -> Bool { !growing || paused > 4 || end <= duration - liveMargin }

    /// Making a clip waits for the show: the encoders have more than they can do, or pictures were lost in the last seconds.
    static func waits(load: Double?, limit: Double, lost: Int64) -> Bool { lost > 0 || (load ?? 0) > limit }

    /// "1:02:03" / "2:03"
    static func clock(_ s: Double) -> String {
        let t = max(0, Int(s.rounded(.down))), h = t / 3600, m = t / 60 % 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// Frame times are rounded (files, JSON, the browser): this close before a frame is that frame. The page uses the same.
    static let slack = 0.0015

    /// The last frame that starts at or before `t` (`times` ascending), nil when there are none.
    static func index(_ times: [Double], at t: Double) -> Int? {
        guard !times.isEmpty else { return nil }
        var lo = 0, hi = times.count
        while lo < hi { let m = (lo + hi) / 2; if times[m] <= t + slack { lo = m + 1 } else { hi = m } }
        return max(0, lo - 1)
    }

    /// Frames per second from frame times: the usual step, as the standard rate it is meant to be.
    static func rate(_ times: [Double]) -> Double? {
        let d = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0.001 }.sorted()
        guard !d.isEmpty else { return nil }
        let mid = d[d.count / 4...d.count * 3 / 4], f = Double(mid.count) / mid.reduce(0, +)
        let near = [24000.0 / 1001, 24, 25, 30000.0 / 1001, 30, 50, 60000.0 / 1001, 60, 100, 120000.0 / 1001, 120].min { abs($0 - f) < abs($1 - f) }!
        return abs(near - f) < f * 0.01 ? near : f
    }

    /// The pointer's tail disappears after 0.38 s; the point under a finger that holds still stays.
    /// `last` is read before removeAll: reading the trail inside it is a crash.
    static func fade(_ trail: inout [(p: [Double], at: Double)], now: Double, held: Bool) {
        let last = held ? trail.last?.at : nil
        trail.removeAll { now - $0.at > 0.38 && $0.at != last }
    }

    /// "Save moment": the part of the recording, seconds from its start.
    static func moment(now: Double, back: Double, after: Double) -> ClosedRange<Double> {
        let b = min(120, max(3, back.isFinite ? back : 10))
        return max(0, now - b)...(max(0, now) + after)
    }

    /// "Save moment" limits: 3 s apart, one waiting behind the one being made, never into the recording's disk reserve.
    enum Refusal: Equatable { case soon, queue, disk, format }
    static let momentGap = 3.0
    static func refusal(since: Double, pending: Int, free: Int64?, reserve: Int64) -> Refusal? {
        if let free, free < reserve { return .disk }
        if since < momentGap { return .soon }
        return pending >= 2 ? .queue : nil
    }

    /// The rest after a frame of background encoding: at most twice real time, and never more than 2/3 of the machine.
    static func pause(spent: Double, fps: Double) -> Double { min(0.25, max(0.002, spent * 0.5, 1 / (2 * max(1, fps)) - spent)) }

    /// An HTTP Range header ("bytes=a-", "bytes=a-b", "bytes=-n"). No or unreadable header: the whole file; nil: outside it.
    static func range(_ header: String?, size: Int) -> (from: Int, count: Int, partial: Bool)? {
        let whole = (from: 0, count: size, partial: false)
        guard let h = header?.trimmingCharacters(in: .whitespaces), h.hasPrefix("bytes=") else { return whole }
        let p = h.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 2 else { return whole }
        if p[0].isEmpty { guard let n = Int(p[1]), n > 0, size > 0 else { return nil }; return (max(0, size - n), min(n, size), true) }
        guard let a = Int(p[0]), a >= 0 else { return whole }
        let b = p[1].isEmpty ? size - 1 : Int(p[1]).map { min($0, size - 1) } ?? -1
        return a < size && b >= a ? (a, b - a + 1, true) : nil
    }

    /// Size for the working copy: not larger than the program, same shape, even numbers.
    static func fit(_ w: Double, _ h: Double, in W: Double, _ H: Double) -> (Int, Int) {
        guard w > 0, h > 0 else { return (Int(W), Int(H)) }
        let s = min(1, W / w, H / h)
        return (max(2, Int((w * s / 2).rounded()) * 2), max(2, Int((h * s / 2).rounded()) * 2))
    }
}
