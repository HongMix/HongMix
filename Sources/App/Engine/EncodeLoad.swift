import Foundation

/// 3.0.2: how much of this Mac's video encoders a set of recordings, streams and Replay cameras needs. 1 = all of it.
/// From the Encoder Test (EncoderTest.swift) only: nil until it has been run. No app types here, scripts/encoder-test.sh runs it alone.
enum EncodeLoad {
    struct Job: Equatable { var codec: String, pixels: Int, fps: Double, intra = false }
    /// Up to `tight` nothing may be lost, whatever the order, codec, rate or heat; up to `limit` it works with little to spare.
    static let limit = 1.0, tight = 0.85
    /// Whether the app itself shares encoders out (mc_output_places_encoders); otherwise macOS does.
    static var placed = true
    static let hd = 1920.0 * 1080, uhd = 3840.0 * 2160

    /// Share of one engine. ProRes has engines of its own; nil without any (then the CPU does it).
    static func cost(_ j: Job, _ s: EncoderSpeeds, single: Bool = false) -> Double? {
        guard j.pixels > 0, j.fps > 0 else { return nil }
        if j.codec.hasPrefix("prores") {
            guard let a = s.kinds["prores"].map({ 1 / max(0.001, $0.engine) }) else { return nil }
            let b = s.kinds["prores@4k"].map { 1 / max(0.001, $0.engine) } ?? a * 4, p = Double(j.pixels)
            return (p <= hd ? a * p / hd : p >= uhd ? b * p / uhd : a + (b - a) * (p - hd) / (uhd - hd)) * j.fps
        }
        guard j.codec == "h264" || j.codec == "hevc" else { return nil }
        let name = j.intra && j.codec == "hevc" && s.kinds["i_hevc"] != nil ? "i_hevc" : j.codec, p = Double(j.pixels)
        func time(_ k: EncoderSpeeds.Kind?) -> Double? { k.map { 1 / max(0.001, single ? $0.single : $0.engine) } }
        guard let a = time(s.kinds[name]) else { return nil }
        // between and above the two sizes that were measured: by the number of pixels
        let b = time(s.kinds[j.codec + "@4k"]).map { name == "i_hevc" ? $0 * a / (time(s.kinds["hevc"]) ?? a) : $0 } ?? a * 4
        return (p <= hd ? a * p / hd : p >= uhd ? b * p / uhd : a + (b - a) * (p - hd) / (uhd - hd)) * j.fps
    }

    /// The same sharing out as mc_output.c does (way_pick): H.264 apart from H.264, then the engine with fewer pixels; Replay's
    /// cameras come last, because they make way for the others. The busiest engine decides. One that is alone has them all.
    /// `side`: pixels of an iPad used as a screen, which macOS encodes too (mc_output.c, way_side_place).
    static func estimate(_ jobs: [Job], on s: EncoderSpeeds?, side: Int = 0) -> Double? {
        guard let s, s.kinds["h264"] != nil else { return nil }
        // the ProRes engines: each new one to the emptiest. The fuller kind of engine decides.
        var pro = [Double](repeating: 0, count: max(1, s.engines))
        for c in jobs.filter({ $0.codec.hasPrefix("prores") }).compactMap({ cost($0, s) }).sorted(by: >) { pro[pro.indices.min { pro[$0] < pro[$1] }!] += c }
        return max(pro.max() ?? 0, video(jobs, s, side))
    }

    private static func video(_ jobs: [Job], _ s: EncoderSpeeds, _ side: Int) -> Double {
        var mine = jobs.filter { $0.codec == "h264" || $0.codec == "hevc" }
        if side > 0, !mine.isEmpty {
            // while its picture moves: 75 % of an M1 Max engine for 2928 x 2160
            let ipad = Job(codec: "hevc", pixels: side * 11 / 10, fps: 60)
            if s.engines == 2, placed {
                var load = [0, cost(ipad, s) ?? 0], all = [0, hd * 0.75]
                for j in mine.filter({ !$0.intra && $0.codec == "h264" }).sorted(by: { $0.pixels > $1.pixels }) + mine.filter({ !$0.intra && $0.codec != "h264" }).sorted(by: { $0.pixels > $1.pixels }) + mine.filter(\.intra) { let k = all[0] <= all[1] ? 0 : 1; load[k] += cost(j, s) ?? 0; all[k] += Double(j.pixels) }
                return max(load[0], load[1])
            }
            mine.append(ipad)
        }
        if mine.count == 1 { return cost(mine[0], s, single: true) ?? 0 }
        let n = max(1, s.engines)
        if n != 2 || !placed {
            // macOS goes by the number of pixels only, so the costliest ones can meet on one engine: the worst that can come of it
            let share = mine.reduce(0) { $0 + $1.pixels } / n
            var sum = 0.0, px = 0
            for (c, p) in mine.map({ (cost($0, s) ?? 0, $0.pixels) }).sorted(by: { $0.0 / Double($0.1) > $1.0 / Double($1.1) }) where px < share || px == 0 { sum += c; px += p }
            return sum
        }
        var load = [Double](repeating: 0, count: n), all = [Int](repeating: 0, count: n), own = ["h264": all, "hevc": all]
        for j in mine.filter({ !$0.intra }) + mine.filter(\.intra) {
            let same = own[j.codec]!
            let k = (0..<n).min { a, b in !j.intra && same[a] != same[b] ? same[a] < same[b] : all[a] < all[b] } ?? 0
            load[k] += cost(j, s) ?? 0
            all[k] += j.pixels
            if !j.intra { own[j.codec]![k] += j.pixels }
        }
        return load.max() ?? 0
    }

    /// The most of one kind that stays within the limit, or within `tight`: what the app recommends.
    static func most(_ codec: String, pixels: Double, fps: Double, on s: EncoderSpeeds, within: Double = limit, upTo: Int = 64) -> Int {
        var n = 0
        while n < upTo, let l = estimate(Array(repeating: Job(codec: codec, pixels: Int(pixels), fps: fps), count: n + 1), on: s), l > 0, l <= within { n += 1 }
        return n
    }
}
