import Foundation

/// 3.0.2 Encoder Test, the measuring part: what this Mac's video encoders keep up with. Made-up pictures through the encoders
/// with the settings of the app (mc_enctest.c), nothing written. No app types here: scripts/encoder-test.sh runs it alone.
/// Nothing in here is a figure of one Mac: every number comes from the run.
struct EncoderSpeeds: Codable, Equatable {
    /// Pictures a second. `engine`: one engine, with every engine busy. `single`: one encoder that has the Mac to itself
    /// (a 4K H.264 one is then shared out over the engines).
    struct Kind: Codable, Equatable { var single: Double, engine: Double }
    var engines = 1
    var kinds: [String: Kind] = [:]            // "h264", "hevc", "i_hevc" (Replay), "prores_lt", "prores"; "@4k" behind it for 2160p
    /// Two engines only: does macOS put a new encoder on the engine with fewer pixels? nil = not to be told apart with these speeds.
    var byPixels: Bool?
    var battery = false, lowPower = false, hot = false
}

final class EncoderTest {
    struct Step { let name: String, done: Double }
    private var cancelled: UnsafeMutablePointer<Int32>
    private(set) var log: [String] = []
    var progress: ((Step) -> Void)?
    /// How it is measured. A higher number makes every kept result be taken again, quietly (FirstRunTest); the app's version does not.
    static let method = 1
    static let fps = (num: Int32(60000), den: Int32(1001)), rate = 60000.0 / 1001
    /// Kept up with: less than this many pictures behind at the end, and not losing ground.
    /// The encoder itself holds 2 to 3 pictures; one that falls behind by a single picture a second is past this within a run.
    static let mayBeBehind = 4

    init() { cancelled = .allocate(capacity: 1); cancelled.pointee = 0 }
    deinit { cancelled.deallocate() }
    /// From any thread. The run ends within about 0.1 s.
    func cancel() { cancelled.pointee = 1 }
    var isCancelled: Bool { cancelled.pointee != 0 }

    static func job(_ kind: String, _ name: UnsafePointer<CChar>) -> mc_enctest_job {
        let uhd = kind.hasSuffix("@4k"), replay = kind.hasPrefix("i_"), stream = kind.hasPrefix("s_")
        return mc_enctest_job(codec: name, width: uhd ? 3840 : 1920, height: uhd ? 2160 : 1080, fps_num: fps.num, fps_den: fps.den,
                              kbps: replay ? -65 : stream ? 6000 : uhd ? 60000 : 20000, limit_pct: stream ? 100 : uhd ? 0 : 150)
    }
    static func codec(_ kind: String) -> String {
        var c = Substring(kind)
        if c.hasSuffix("@4k") { c = c.dropLast(3) }
        if c.hasPrefix("i_") || c.hasPrefix("s_") { c = c.dropFirst(2) }
        return String(c)
    }

    /// nil = cancelled, or this Mac has no such encoder.
    func run(_ kinds: [String], seconds: Double, realtime: Int32) -> mc_enctest_result? {
        guard !isCancelled else { return nil }
        var r = mc_enctest_result()
        let names = kinds.map { strdup(Self.codec($0))! }
        defer { names.forEach { free($0) } }
        let jobs = zip(kinds, names).map { Self.job($0, $1) }
        mc_enctest_run(jobs, Int32(jobs.count), seconds, realtime, cancelled, &r)
        log.append("\(realtime == 0 ? "free" : realtime == 2 ? "overload" : "real") \(Self.short(kinds)): error \(r.error) total \(String(format: "%.1f", r.total)) least \(String(format: "%.1f", r.least)) behind \(r.behind) lost \(r.lost)")
        return r.error == 0 ? r : nil
    }
    static func short(_ k: [String]) -> String {
        var out: [(String, Int)] = []
        for x in k { if out.last?.0 == x { out[out.count - 1].1 += 1 } else { out.append((x, 1)) } }
        return out.map { "\($0.0):\($0.1)" }.joined(separator: ",")
    }
    /// Does it keep up at real speed?
    static let most = 64         // MAXJOBS in mc_enctest.c
    func holds(_ kinds: [String], seconds: Double = 3) -> Bool? {
        guard let r = run(kinds, seconds: seconds, realtime: 1) else { return nil }
        return r.lost == 0 && r.behind <= Self.mayBeBehind
    }

    /// A 4K HEVC encoder first, then as many HD H.264 ones as the other engine holds: only if each of them goes there does it keep up.
    private func sharing(_ s: EncoderSpeeds) -> Bool? {
        guard s.engines == 2, let uhd = s.kinds["hevc@4k"]?.engine, let hd = s.kinds["h264"]?.engine, uhd >= Self.rate else { return nil }
        let n = min(4, Int(hd / Self.rate))         // a fifth one would go to the 4K one's engine
        guard n >= 1, Self.rate / uhd + Self.rate / hd > 1.05 else { return nil }
        for _ in 0..<2 {
            guard let r = run(["hevc@4k"] + Array(repeating: "h264", count: n), seconds: 2, realtime: 3) else { return nil }
            if r.lost == 0 && r.behind <= Self.mayBeBehind { return true }
        }
        return false
    }

    /// About 40 seconds. nil = cancelled, or no hardware encoder for H.264.
    func measure() -> EncoderSpeeds? {
        defer { mc_enctest_free() }
        var s = EncoderSpeeds()
        func tell(_ n: String, _ d: Double) { progress?(Step(name: n, done: d)) }
        tell("H.264", 0)
        // one encoder, then many: how many engines share the work
        guard let one = run(["h264"], seconds: 0.8, realtime: 0), let many = run(Array(repeating: "h264", count: 8), seconds: 0.8, realtime: 0), one.total > 1 else { return nil }
        s.engines = max(1, Int((many.total / one.total).rounded()))
        let E = s.engines
        for (k, kind) in ["h264", "hevc", "h264@4k", "hevc@4k"].enumerated() {
            tell(Self.codec(kind) == "hevc" ? "HEVC" : "H.264", 0.05 + 0.2 * Double(k))
            let alone = kind == "h264" ? one : kind.hasSuffix("@4k") ? run([kind], seconds: 0.8, realtime: 0) : nil
            guard !isCancelled else { return nil }
            // more than they can do: what each engine goes on doing then
            let free = kind == "h264" ? many : run(Array(repeating: kind, count: kind.hasSuffix("@4k") ? 2 * E : 4 * E), seconds: 0.8, realtime: 0)
            guard let free else { if isCancelled { return nil }; continue }
            let per = min(max(1, Self.most / E), max(1, Int(free.total / Double(E) / Self.rate) + 1))
            guard let over = run(Array(repeating: kind, count: per * E), seconds: 1, realtime: 2) else { if isCancelled { return nil }; continue }
            var engine = over.total / Double(E)
            // the edge, at real speed: does the next whole encoder on every engine keep up or not? What really happens decides.
            let c = engine / Self.rate
            var n = over.lost == 0 && over.behind <= Self.mayBeBehind ? per : Int(c) + (c - c.rounded(.down) > 0.88 ? 1 : 0)
            while n >= 1 {
                guard let ok = holds(Array(repeating: kind, count: n * E)) else { return nil }
                if ok { engine = max(engine, Double(n) * Self.rate * 1.001); break }
                engine = min(engine, Double(n) * Self.rate * 0.97)
                n -= 1
            }
            s.kinds[kind] = .init(single: max(alone?.total ?? 0, engine), engine: engine)
        }
        tell("Replay", 0.85)
        // Replay's HEVC: every picture on its own. As much slower at real speed as the other HEVC.
        for kind in ["i_hevc", "prores", "prores@4k"] {
            guard let r = run(Array(repeating: kind, count: kind.hasSuffix("@4k") ? 2 * E : 4 * E), seconds: 0.5, realtime: 0) else { if isCancelled { return nil }; continue }
            s.kinds[kind] = .init(single: r.total / Double(E), engine: r.total / Double(E))
        }
        if let i = s.kinds["i_hevc"]?.engine, let over = run(Array(repeating: "i_hevc", count: min(Self.most, (Int(i / Self.rate) + 1) * E)), seconds: 1, realtime: 2) {
            s.kinds["i_hevc"] = .init(single: i, engine: min(i, over.total / Double(E)))
        }
        s.byPixels = sharing(s)
        guard !isCancelled, s.kinds["h264"] != nil else { return nil }
        tell("", 1)
        return s
    }
}
