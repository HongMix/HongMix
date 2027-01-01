import CoreGraphics
import Foundation

// 3.0.8 Mac link, Replay: the plain parts (tests/replaylink). A sub Mac's Replay window operates the main Mac's Replay.

/// What the main Mac wants confirmed before it does a command; the sub Mac asks the same question and sends the command again.
enum ReplayAsk: String, Codable, Sendable {
    case lock           // Show Lock is on there
    case delayAir       // a Delay goes out: its picture would stop
    case loss           // footage and clips are deleted
    case load           // more than that Mac can encode
}

struct ReplayAnswer: Codable, Equatable, Sendable {
    var ask: ReplayAsk?
    var load: Double?
    var clips: Int?
    var locked: [Bool]?         // "the same delay for both": channels left alone
}

/// A command. The decks are the sub Mac's own selection: the main Mac's operator keeps theirs.
struct ReplayCmd: Codable, Equatable, Sendable {
    var deck: Int?
    var decks: [Int]?
    var camera: Int?
    var clip: UUID?
    var clips: [UUID]?
    var input: UUID?
    var frame: Int64?
    var frame2: Int64?
    var shown: [Int64]?         // IN / OUT: the frames deck A and B show in the combined picture …
    var number: Int?            // … of this recording (ReplayFrameCode.number)
    var pressed: Double?        // IN / OUT: when the key went down, in the main Mac's time (seconds since 1970)
    var count: Int?
    var value: Double?
    var on: Bool?
    var text: String?
    var json: Data?
    var yes: [ReplayAsk]?       // questions already answered

    static let mostBytes = 64_000, mostClips = 1000, frames: Range<Int64> = 0..<(1 << 40)

    /// nil = refused: too long, not understood, or a number no window can send.
    static func read(_ d: Data) -> ReplayCmd? {
        guard d.count <= mostBytes, let c = try? JSONDecoder().decode(ReplayCmd.self, from: d) else { return nil }
        let one: (Int?) -> Bool = { $0.map { (0..<2).contains($0) } ?? true }
        guard one(c.deck), c.decks.map({ (1...2).contains($0.count) && $0.allSatisfy { (0..<2).contains($0) } }) ?? true,
              c.camera.map({ (0..<4).contains($0) }) ?? true,
              c.frame.map(frames.contains) ?? true, c.frame2.map(frames.contains) ?? true,
              c.shown.map({ $0.count == 2 && $0.allSatisfy { $0 == -1 || frames.contains($0) } }) ?? true,
              c.number.map({ (0..<65536).contains($0) }) ?? true,
              c.pressed.map({ $0.isFinite && abs($0) < 1e11 }) ?? true,
              c.count.map({ (-10_000_000...10_000_000).contains($0) }) ?? true,
              c.value.map({ $0.isFinite && abs($0) <= 30 * 86400 }) ?? true,
              (c.clips?.count ?? 0) <= mostClips, (c.yes?.count ?? 0) <= 8,
              c.text.map({ $0.utf8.count <= 2000 && !$0.contains("\0") }) ?? true else { return nil }
        return c
    }

    /// A folder of the main Mac as typed: a full path without "..".
    static func isFolder(_ p: String) -> Bool {
        (p.hasPrefix("/") || p == "~" || p.hasPrefix("~/")) && p.utf8.count <= 1000 && !p.contains("\0") && !p.split(separator: "/").contains("..")
    }
}

/// Settings go over as the fields that were changed: the main Mac's operator may be changing another one.
enum ReplayPatch {
    static func diff(_ old: Data, _ new: Data) -> Data? {
        guard let a = object(old), let b = object(new) else { return nil }
        let c = b.filter { k, v in !(a[k].map { same($0, v) } ?? false) }
        return c.isEmpty ? nil : try? JSONSerialization.data(withJSONObject: c, options: .sortedKeys)
    }
    static func keys(_ d: Data) -> Set<String> { Set(object(d)?.keys.map { $0 } ?? []) }
    static func merge(_ old: Data, _ patch: Data, allowed: Set<String>) -> Data? {
        guard var a = object(old), let b = object(patch), !b.isEmpty, b.keys.allSatisfy({ allowed.contains($0) && a[$0] != nil }) else { return nil }
        for (k, v) in b { a[k] = v }
        return try? JSONSerialization.data(withJSONObject: a, options: .sortedKeys)
    }
    /// Everything in the patch arrived as it was sent (a value of the wrong type would have become the default).
    static func arrived(_ patch: Data, in new: Data) -> Bool {
        guard let b = object(patch), let a = object(new) else { return false }
        return b.allSatisfy { k, v in a[k].map { same($0, v) } ?? false }
    }
    private static func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
    private static func same(_ a: Any, _ b: Any) -> Bool { (a as? NSObject)?.isEqual(b) ?? false }
}

/// IN / OUT pressed on the sub Mac → the recorded frame the operator meant.
enum ReplayPress {
    static let most = 1.0       // seconds

    /// Seconds from the press to now, both in the main Mac's time. Unknown = 0: the time it arrived.
    static func late(pressed: Double?, now: Double) -> Double {
        guard let p = pressed, p.isFinite, now.isFinite else { return 0 }
        return min(most, max(0, now - p))
    }

    /// `speed`: how fast the deck's place moves now (0 = stands, 1 = LIVE or a running Delay, negative = backwards).
    static func frame(at place: Double, speed: Double, late: Double, fps: Double, first: Int64, head: Int64) -> Int64 {
        let f = place - speed * late * fps
        return max(max(0, first), min(max(0, head), Int64((f.isFinite ? f : 0).rounded(.down))))
    }

    /// The frame the sub Mac's picture showed counts as it is, when it is from this recording and still there.
    static func shown(_ f: Int64?, number: Int?, now: Int, first: Int64, head: Int64) -> Int64? {
        guard let f, let number, number == now & 0xffff, first >= 0, f >= first, f <= head else { return nil }
        return f
    }
}

/// A clip file of the other Mac on a deck, as the windows show it. The deck's position then counts its pictures, 0 = IN.
struct ReplayDeckClip: Codable, Equatable, Sendable {
    var id = UUID()
    var name = "", mac = ""
    var number = 0, camera = 0
    var inText = ""                     // time of day of IN, HH:MM:SS:FF
    var count: Int64 = 1
    var rate = 59.94
    var lost = false                    // its file does not answer: the last picture stands
    var whole: Bool { count >= 1 && count < 1 << 32 && rate.isFinite && rate >= 1 && rate <= 1000 }
    var last: Int64 { max(0, count - 1) }
    var title: String { name.isEmpty ? Lf("클립 %@", "\(number)") : name }

    func timecode(_ f: Int64) -> String { ReplayClock.elapsed(max(0, f), fps: rate) }
    func dayTime(_ f: Int64) -> String {
        let p = inText.split(separator: ":").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0..<1000).contains($0) }) else { return "--:--:--:--" }
        let t = Double(p[0] * 3600 + p[1] * 60 + p[2]) + (Double(p[3]) + Double(f)) / rate + 1e-6, s = Int(t), r = max(1, Int(rate.rounded()))
        return String(format: "%02d:%02d:%02d:%02d", s / 3600 % 24, s / 60 % 60, s % 60, min(r - 1, Int((t - Double(s)) * Double(r))))
    }
}

/// Frame ↔ timecode and time of day.
struct ReplayClock: Codable, Equatable, Sendable {
    struct Mark: Codable, Equatable, Sendable { var frame: Int64; var time: Double }
    var fps = 59.94
    var first: Int64 = -1, head: Int64 = -1
    var zone = 0                        // seconds from GMT of the Mac that records
    var marks: [Mark] = []              // rising frames
    var exact: [Mark] = []              // IN and OUT of the clips as the main Mac shows them, by frame

    static func elapsed(_ frames: Int64, fps: Double) -> String {
        let rate = max(1, Int(fps.rounded()))
        let seconds = Int(Double(frames) / fps)
        let base = Int64((Double(seconds) * fps).rounded(.down))
        let ff = max(0, min(rate - 1, Int(frames - base)))
        return String(format: "%02d:%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60, ff)
    }
    static func day(_ date: Date, fps: Double, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let rate = max(1, Int(fps.rounded()))
        let frame = min(rate - 1, Int((Double(c.nanosecond ?? 0) / 1_000_000_000.0) * Double(rate)))
        return String(format: "%02d:%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0, frame)
    }

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: zone) ?? .current
        return c
    }
    func timecode(_ f: Int64) -> String { Self.elapsed(max(0, f - max(0, first)), fps: fps) }
    func time(_ f: Int64) -> Double? {
        if let k = Self.last(exact, f), exact[k].frame == f { return exact[k].time }
        guard !marks.isEmpty else { return nil }
        let k = Self.last(marks, f) ?? 0
        return marks[k].time + Double(f - marks[k].frame) / fps
    }
    private static func last(_ a: [Mark], _ f: Int64) -> Int? {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m].frame <= f { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }
    func dayTime(_ f: Int64) -> String { time(f).map { Self.day(Date(timeIntervalSince1970: $0), fps: fps, calendar: calendar) } ?? "--:--:--:--" }

    /// What was typed for IN / OUT (ReplayEngine.trimFrame).
    func typed(_ text: String, now: Int64) -> Int64? {
        let rate = max(1, Int(fps.rounded())), cal = calendar
        switch ReplayTrim.parse(text, rate: rate) {
        case nil: return nil
        case .shift(let s)?: return now + Int64((s * fps).rounded())
        case .clock(let h, let m, let s, let f)?:
            guard first >= 0, let t = time(now) else { return nil }
            let at = Date(timeIntervalSince1970: t)
            guard let day = cal.date(bySettingHour: h, minute: m, second: s, of: at) else { return nil }
            let days = [-1, 0, 1].compactMap { cal.date(byAdding: .day, value: $0, to: day) }
            guard let near = days.min(by: { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) }) else { return nil }
            return ReplayTrim.frame(at: near.timeIntervalSince1970 + Double(f) / Double(rate), from: first, to: head) { time($0) }
        }
    }

    /// The recording takes a mark a second. Sent are only those the ones before do not already say, to one frame.
    static func add(_ m: Mark, to a: inout [Mark], fps: Double) {
        if let l = a.last {
            guard m.frame > l.frame else { return }
            if abs(l.time + Double(m.frame - l.frame) / fps - m.time) <= 1 / fps { return }
        }
        a.append(m)
        if a.count > 1000 { a = a.enumerated().filter { $0.offset % 2 == 0 || $0.offset > 500 }.map(\.element) }
    }
    /// Marks of footage that is gone (the one that covers `first` stays).
    static func trim(_ a: inout [Mark], first: Int64) {
        if first >= 0, let k = a.lastIndex(where: { $0.frame <= first }), k > 0 { a.removeFirst(k) }
    }
}

/// The frame numbers of the combined Replay picture, written into it as two rows of 80 black and white blocks. Each block is
/// 24 × 8 pixels of a 1080p picture, on the grid of 8 that video compression works with.
struct ReplayFrameCode: Equatable {
    var number: Int             // which recording (low 16 bits of ReplayEngine.recordingNumber)
    var head: Int64             // -1 = none
    var decks: [Int64]          // A, B

    static let columns = 80, rows = 2
    static func rect(width: CGFloat, height: CGFloat) -> CGRect { CGRect(x: 0, y: height * 1056 / 1080, width: width, height: height * 16 / 1080) }

    private static let mask: UInt64 = (1 << 40) - 1
    private static func crc(_ b: ArraySlice<Bool>) -> UInt64 {
        var c: UInt16 = 0xffff
        for x in b { let top = (c >> 15 == 1) != x; c <<= 1; if top { c ^= 0x1021 } }
        return UInt64(c)
    }
    private static func put(_ v: UInt64, _ n: Int, _ b: inout [Bool]) { for k in (0..<n).reversed() { b.append(v >> UInt64(k) & 1 == 1) } }

    var bits: [Bool] {
        var b: [Bool] = []
        b.reserveCapacity(160)
        Self.put(0xA5, 8, &b)
        Self.put(UInt64(number & 0xffff), 16, &b)
        for f in [head, decks[0], decks[1]] { Self.put(f < 0 ? Self.mask : min(UInt64(f), Self.mask - 1), 40, &b) }
        Self.put(Self.crc(b[...]), 16, &b)
        return b
    }
    init(number: Int, head: Int64, decks: [Int64]) { (self.number, self.head, self.decks) = (number & 0xffff, head, decks) }
    init?(bits b: [Bool]) {
        guard b.count == Self.columns * Self.rows else { return nil }
        func get(_ from: Int, _ n: Int) -> UInt64 { b[from..<from + n].reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
        guard get(0, 8) == 0xA5, get(144, 16) == Self.crc(b[0..<144]) else { return nil }
        let f = [24, 64, 104].map { get($0, 40) }.map { $0 == Self.mask ? Int64(-1) : Int64($0) }
        self.init(number: Int(get(8, 16)), head: f[0], decks: [f[1], f[2]])
    }

    /// Fills a BGRA picture of any size with the blocks.
    func paint(_ base: UnsafeMutableRawPointer, width: Int, height: Int, rowBytes: Int) {
        let b = bits
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt32.self), r = y * Self.rows / height
            for x in 0..<width { row[x] = b[r * Self.columns + x * Self.columns / width] ? 0xFFFF_FFFF : 0xFF00_0000 }
        }
    }

    /// Out of a whole picture: `luma(x, y)` 0–255. nil = none in it, or damaged.
    static func read(width: Int, height: Int, luma: (Int, Int) -> Int) -> ReplayFrameCode? {
        guard width >= 320, height >= 180 else { return nil }
        let r = rect(width: CGFloat(width), height: CGFloat(height))
        let bw = r.width / CGFloat(columns), bh = r.height / CGFloat(rows)
        var v: [Int] = []
        v.reserveCapacity(columns * rows)
        for row in 0..<rows { for c in 0..<columns {
            let x = Int(r.minX + (CGFloat(c) + 0.5) * bw), y = Int(r.minY + (CGFloat(row) + 0.5) * bh), d = max(1, Int(bw / 6))
            var sum = 0
            for dy in (bh >= 6 ? -1...1 : 0...0) { for dx in [-d, 0, d] { sum += luma(min(width - 1, max(0, x + dx)), min(height - 1, max(0, y + dy))) } }
            v.append(sum / (bh >= 6 ? 9 : 3))
        } }
        guard let lo = v.min(), let hi = v.max(), hi - lo >= 60 else { return nil }
        return ReplayFrameCode(bits: v.map { $0 * 2 > lo + hi })
    }
}

/// Tools › Mac Link › Replay: how this sub Mac works with the main Mac (kept on this Mac, not in a project). Which Mac records
/// is MacLinking.isRemote(.replay).
struct ReplayMacSetup: Codable, Equatable {
    enum Watch: String, Codable { case monitor, combined }
    enum Receive: String, Codable, CaseIterable { case card, omt, ndi }
    enum Back: String, Codable { case live, copy, folder }
    var watch = Watch.monitor
    var receive = [Receive](repeating: .card, count: 4)
    /// The main Mac's camera for CAM 1–4 (OMT or NDI), and which of them already became that CAM's source: after that the operator's own choice stays.
    var from = [UUID?](repeating: nil, count: 4), placed = [UUID?](repeating: nil, count: 4)
    var back = Back.live
    var folder = ""             // the shared folder

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watch = (try? c.decode(Watch.self, forKey: .watch)) ?? .monitor
        receive = (try? c.decode([Receive].self, forKey: .receive)) ?? receive
        if receive.count != 4 { receive = Array((receive + [.card, .card, .card, .card]).prefix(4)) }
        from = (try? c.decode([UUID?].self, forKey: .from)) ?? from
        placed = (try? c.decode([UUID?].self, forKey: .placed)) ?? placed
        if from.count != 4 || placed.count != 4 { from = [nil, nil, nil, nil]; placed = from }
        back = (try? c.decode(Back.self, forKey: .back)) ?? .live
        folder = (try? c.decode(String.self, forKey: .folder)) ?? ""
    }
    /// One camera is one CAM: chosen for another one it leaves the first. A capture card takes none.
    mutating func choose(_ slot: Int, _ r: Receive, _ camera: UUID?) {
        receive[slot] = r
        let camera = r == .card ? nil : camera
        if let camera { for k in 0..<4 where k != slot && from[k] == camera { from[k] = nil; placed[k] = nil } }
        if from[slot] != camera { from[slot] = camera; placed[slot] = nil }
    }
    /// OMT or NDI for this camera; nil = no CAM asks for it.
    func way(_ camera: UUID) -> Receive? { from.firstIndex(of: camera).map { receive[$0] } }
}
