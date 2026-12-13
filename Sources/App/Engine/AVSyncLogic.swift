import Foundation

/// A/V sync measure (B1) — the arithmetic only, no UI and no engine (tested in tests/avsync).
///
/// Sign used everywhere: an offset is the correction to add to the input's audio delay.
/// + = the sound comes before the picture (delay it by that much), − = the sound comes after the picture.
enum AVSyncLogic {
    static let sampleRate = 48_000.0
    /// Face check: one envelope bin = 10 ms.
    static let binSamples = 480
    static let binMs = 10.0

    // MARK: Mode 1 — flash + beep

    /// Finds the white flash in a stream of per-frame mean luma values (0…1). Each value comes with the audio
    /// sample its output frame starts on. The onset is placed inside the first bright frame by how much of the
    /// flash's light that frame got (a camera that saw half the flash in frame k and half in k + 1 → mid frame k).
    struct FlashFinder {
        let frameSamples: Double
        private var history: [Double] = []
        private var pending: [(luma: Double, at: Int64)] = []
        private var base = 0.0
        private var lastEvent: Int64 = Int64.min / 2

        init(frameSamples: Double) { self.frameSamples = max(1, frameSamples) }

        /// Feeds one frame. Returns the flash onset (audio sample position, fractional) when one is complete.
        mutating func feed(luma: Double, at s: Int64) -> Double? {
            if !pending.isEmpty {
                pending.append((luma, s))
                guard pending.count >= 3 else { return nil }
                let ex = pending.map { max(0, $0.luma - base) }
                let total = ex.reduce(0, +)
                let first = pending[0]
                pending.removeAll()
                guard total > 0 else { return nil }
                let f = min(1, max(0, ex[0] / total))
                lastEvent = first.at
                return Double(first.at) + (1 - f) * frameSamples
            }
            if history.count >= 5 {
                let b = AVSyncLogic.median(history)
                let mad = AVSyncLogic.median(history.map { abs($0 - b) })
                if luma - b > max(0.15, 6 * mad), Double(s - lastEvent) > 0.35 * AVSyncLogic.sampleRate {
                    base = b
                    pending = [(luma, s)]
                    return nil
                }
            }
            history.append(luma)
            if history.count > 30 { history.removeFirst(history.count - 30) }
            return nil
        }
    }

    /// Finds beep onsets in a mono stream: 1 ms blocks against a slowly tracked noise floor, then the first
    /// sample in that block (or the one before) above 30 % of the beep's level.
    struct BeepFinder {
        private var noise: Double = 0.001
        private var prev = [Float](repeating: 0, count: 48)
        private var cur = [Float](repeating: 0, count: 48)
        private var fill = 0
        private var blockStart: Int64 = 0
        private var lastEvent: Int64 = Int64.min / 2
        private var position: Int64 = 0
        private var started = false

        init() {}

        /// Feeds `samples` starting at absolute sample `start`. Returns onsets found (absolute samples).
        mutating func feed(_ samples: UnsafeBufferPointer<Float>, start: Int64) -> [Double] {
            var out: [Double] = []
            if !started || start != position { fill = 0; blockStart = start; started = true }
            position = start
            for x in samples {
                if fill == 0 { blockStart = position }
                cur[fill] = x
                fill += 1
                position += 1
                if fill == 48 {
                    if let o = block() { out.append(o) }
                    swap(&prev, &cur)
                    fill = 0
                }
            }
            return out
        }

        private mutating func block() -> Double? {
            var e: Double = 0, pk: Float = 0
            for v in cur { e += Double(v * v); pk = max(pk, abs(v)) }
            let rms = (e / 48).squareRoot()
            let thr = max(noise * 5, 0.002)
            if rms > thr, Double(blockStart - lastEvent) > 0.35 * AVSyncLogic.sampleRate {
                lastEvent = blockStart
                let level = max(Float(thr), 0.3 * pk)
                for i in 0..<48 where abs(prev[i]) > level { return Double(blockStart - 48 + Int64(i)) }
                for i in 0..<48 where abs(cur[i]) > level { return Double(blockStart + Int64(i)) }
                return Double(blockStart)
            }
            // the floor follows quiet blocks only (a beep never lifts it)
            if rms < thr { noise = noise * 0.98 + max(rms, 0.00005) * 0.02 }
            return nil
        }
    }

    /// The test pattern's flash times repeat unevenly (1 s, 1 s, 0.5 s — TestSignal flash mode with a 2.5 s
    /// looping countdown), so only one shift lines every flash up with every beep: a sound up to ±`maxMs` late
    /// or early can't be paired with the wrong flash (a plain 1 s beat gives the wrong sign past ±500 ms).
    static let patternSeconds = 2.5

    struct Match: Equatable {
        var offsets: [Double] = []    // ms per matched event (+ = sound early)
        var ambiguous = false         // no single shift stands out (too few events, or out of range)
    }

    /// Tries every flash − beep distance within ±`maxMs` as the shift and keeps the one most events agree with
    /// (within `tolMs`); it must beat any other shift (more than 60 ms away) by at least two events.
    static func match(flashes: [Double], beeps: [Double], maxMs: Double = 1200, tolMs: Double = 25) -> Match {
        let maxS = maxMs * sampleRate / 1000, tol = tolMs * sampleRate / 1000
        var cands: [Double] = []
        for f in flashes { for b in beeps where abs(f - b) <= maxS { cands.append(f - b) } }
        guard !cands.isEmpty else { return Match(ambiguous: !flashes.isEmpty && !beeps.isEmpty) }
        func pairs(_ d: Double) -> [Double] {
            var used = Set<Int>(), out: [Double] = []
            for f in flashes {
                var best: (Int, Double)?
                for (k, b) in beeps.enumerated() where !used.contains(k) {
                    let e = abs(f - b - d)
                    if e <= tol, e < (best?.1 ?? .infinity) { best = (k, e) }
                }
                if let b = best { used.insert(b.0); out.append((f - beeps[b.0]) * 1000 / sampleRate) }
            }
            return out
        }
        let scored = cands.map { (d: $0, n: pairs($0).count) }
        guard let top = scored.max(by: { $0.n < $1.n }) else { return Match() }
        let rival = scored.filter { abs($0.d - top.d) > 60 * sampleRate / 1000 }.map(\.n).max() ?? 0
        let got = pairs(top.d)
        // a lone event pairs with anything: needs 3+ and a clear winner
        return Match(offsets: got, ambiguous: got.count < 3 || top.n < rival + 2)
    }

    struct Summary: Equatable {
        var offsetMs: Double
        var spreadMs: Double
        var found: Int
    }

    /// Median of the offsets that agree (within 50 ms of the median), their spread (largest distance from the
    /// median) and how many agree.
    static func summarize(_ offsets: [Double]) -> Summary? {
        guard !offsets.isEmpty else { return nil }
        let m = median(offsets)
        let ok = offsets.filter { abs($0 - m) <= 50 }
        guard !ok.isEmpty else { return nil }
        let m2 = median(ok)
        return Summary(offsetMs: m2, spreadMs: ok.map { abs($0 - m2) }.max() ?? 0, found: ok.count)
    }

    // MARK: Mode 2 — face check

    enum Confidence: String { case high, low, unknown }

    struct FaceResult: Equatable {
        var offsetMs: Double          // correction (+ = sound early)
        var peak: Double              // correlation at the best lag
        var ratio: Double             // best / second-best peak
        var confidence: Confidence
        var usableSeconds: Double     // one face on screen and that face talking
    }

    /// Linear interpolation of (bin position, value) samples onto `count` bins starting at `firstBin`.
    /// NaN where the nearest samples are more than `maxGap` bins apart or a sample is NaN.
    static func resample(_ pts: [(bin: Double, value: Double)], firstBin: Int, count: Int, maxGap: Double = 25) -> [Double] {
        var out = [Double](repeating: .nan, count: count)
        guard pts.count >= 2 else { return out }
        var j = 0
        for i in 0..<count {
            let t = Double(firstBin + i)
            while j + 1 < pts.count && pts[j + 1].bin < t { j += 1 }
            guard j + 1 < pts.count, pts[j].bin <= t else { continue }
            let a = pts[j], b = pts[j + 1]
            guard b.bin - a.bin <= maxGap, !a.value.isNaN, !b.value.isNaN else { continue }
            let f = b.bin > a.bin ? (t - a.bin) / (b.bin - a.bin) : 0
            out[i] = a.value + (b.value - a.value) * f
        }
        return out
    }

    /// Removes the slow part (moving average over `window` bins, NaN-aware): leaves the movement.
    static func detrend(_ x: [Double], window: Int = 100) -> [Double] {
        let n = x.count
        var pre = [Double](repeating: 0, count: n + 1), cnt = [Int](repeating: 0, count: n + 1)
        for i in 0..<n {
            pre[i + 1] = pre[i] + (x[i].isNaN ? 0 : x[i])
            cnt[i + 1] = cnt[i] + (x[i].isNaN ? 0 : 1)
        }
        var out = [Double](repeating: .nan, count: n)
        let h = window / 2
        for i in 0..<n where !x[i].isNaN {
            let a = max(0, i - h), b = min(n, i + h + 1)
            let c = cnt[b] - cnt[a]
            if c > 0 { out[i] = x[i] - (pre[b] - pre[a]) / Double(c) }
        }
        return out
    }

    /// Pearson correlation of mouth[i] with audio[i + lag] for every lag in −maxLag…maxLag (NaN = too few pairs).
    static func correlate(mouth: [Double], audio: [Double], maxLag: Int, minPairs: Int = 100) -> [Double] {
        let n = min(mouth.count, audio.count)
        var out = [Double](repeating: .nan, count: 2 * maxLag + 1)
        for lag in -maxLag...maxLag {
            var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0, k = 0.0
            let lo = max(0, -lag), hi = min(n, n - lag)
            if hi <= lo { continue }
            for i in lo..<hi {
                let a = mouth[i], b = audio[i + lag]
                if a.isNaN || b.isNaN { continue }
                sa += a; sb += b; saa += a * a; sbb += b * b; sab += a * b; k += 1
            }
            guard k >= Double(minPairs) else { continue }
            let va = saa - sa * sa / k, vb = sbb - sb * sb / k
            guard va > 1e-12, vb > 1e-12 else { continue }
            out[lag + maxLag] = (sab - sa * sb / k) / (va * vb).squareRoot()
        }
        return out
    }

    /// The best lag (parabola through the top three, in bins), its value and the best other local peak
    /// at least `apart` bins away.
    static func peak(_ c: [Double], apart: Int = 8) -> (lag: Double, value: Double, second: Double)? {
        guard let k = c.indices.filter({ !c[$0].isNaN }).max(by: { c[$0] < c[$1] }) else { return nil }
        let maxLag = (c.count - 1) / 2
        var lag = Double(k - maxLag)
        if k > 0, k + 1 < c.count, !c[k - 1].isNaN, !c[k + 1].isNaN {
            let d = c[k - 1] - 2 * c[k] + c[k + 1]
            if d < 0 { lag += max(-0.5, min(0.5, 0.5 * (c[k - 1] - c[k + 1]) / d)) }
        }
        var second = 0.0
        for i in c.indices where abs(i - k) > apart && !c[i].isNaN { second = max(second, c[i]) }
        return (lag, c[k], second)
    }

    /// Bins usable for the face check: mouth known (exactly one face) and, per 2 s window, that face talking —
    /// windows whose mouth movement (std) is in the lower half are dropped (a silent player on a table shot while
    /// a commentator talks). The audio is masked at the same bins.
    /// 2.9.3: a window whose picture is frozen (mouth exactly still) or whose sound is flat (silence: a paused
    /// input) is never "talking", even when every window is like that (the median rule keeps them all then).
    static func talkingMask(_ mouth: [Double], audio: [Double]? = nil, window: Int = 200) -> [Bool] {
        var keep = mouth.map { !$0.isNaN }
        func std(_ v: [Double]) -> Double {
            guard !v.isEmpty else { return 0 }
            let m = v.reduce(0, +) / Double(v.count)
            return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot()
        }
        var stds: [(range: Range<Int>, std: Double)] = []
        var i = 0
        while i < mouth.count {
            let r = i..<min(mouth.count, i + window)
            let v = r.compactMap { mouth[$0].isNaN ? nil : mouth[$0] }
            let still = v.count >= window / 4 && std(v) < 1e-4
            let silent = audio.map { a in std(r.compactMap { $0 < a.count && !a[$0].isNaN ? a[$0] : nil }) < 1e-3 } ?? false
            if v.count >= window / 4 && !still && !silent {
                stds.append((r, std(v)))
            } else {
                for j in r { keep[j] = false }
            }
            i += window
        }
        if stds.count >= 2 {
            let med = median(stds.map(\.std))
            for w in stds where w.std < med { for j in w.range { keep[j] = false } }
        }
        return keep
    }

    /// Mouth opening vs sound level (log RMS) on the 10 ms grid → offset and how sure.
    /// Only one-face, talking bins count (both signals masked there); each is high-passed by a ±0.25 s moving
    /// average, then correlated within ±`maxLagMs`. Confidence = best peak / best peak more than 80 ms away:
    /// ≥ 1.6 high, 1.2–1.6 low, else (or under `minUsable` s of usable time) unknown.
    static func faceSync(mouth: [Double], audio: [Double], maxLagMs: Double = 500, minUsable: Double = 8) -> FaceResult? {
        let n = min(mouth.count, audio.count)
        let keep = talkingMask(Array(mouth.prefix(n)), audio: Array(audio.prefix(n)))
        let m = (0..<n).map { keep[$0] ? mouth[$0] : .nan }
        let a = (0..<n).map { keep[$0] ? audio[$0] : .nan }
        let usable = Double(keep.filter { $0 }.count) / 100
        let maxLag = Int(maxLagMs / binMs)
        let c = correlate(mouth: detrend(m, window: 50), audio: detrend(a, window: 50), maxLag: maxLag)
        guard let p = peak(c) else {
            return FaceResult(offsetMs: 0, peak: 0, ratio: 0, confidence: .unknown, usableSeconds: usable)
        }
        let ratio = p.second > 0 ? p.value / p.second : (p.value > 0 ? 9.99 : 0)
        let conf: Confidence = usable < minUsable || p.value <= 0 || ratio < 1.2 ? .unknown : (ratio >= 1.6 ? .high : .low)
        // peak at +lag: the sound follows the mouth (late) → a negative correction
        return FaceResult(offsetMs: -p.lag * binMs, peak: p.value, ratio: ratio, confidence: conf, usableSeconds: usable)
    }

    /// Monitor: worth a yellow mark (more than one frame off, and sure of it).
    static func flag(_ r: FaceResult?, frameMs: Double) -> Bool {
        guard let r, r.confidence == .high else { return false }
        return abs(r.offsetMs) > frameMs
    }

    // MARK: Delay suggestion

    enum Suggestion: Equatable {
        case set(Int)                 // new delay value (ms)
        case inSync                   // nothing to change (within 1 ms)
        case liveTooLate              // a live input whose sound is late: delay can't move it earlier
        case outOfRange(Int)          // needed value is beyond the allowed range (clamped value given)
    }

    /// New delay for an input: `current` + `offset`, kept to the input's range (files −advance…+max, live 0…+max).
    static func suggest(current: Int, offsetMs: Double, isFile: Bool, maxDelay: Int, maxAdvance: Int) -> Suggestion {
        let off = Int(offsetMs.rounded())
        if off == 0 { return .inSync }
        let want = current + off
        if !isFile && want < 0 { return .liveTooLate }
        let lo = isFile ? -maxAdvance : 0
        if want < lo || want > maxDelay { return .outOfRange(min(maxDelay, max(lo, want))) }
        return .set(want)
    }

    // MARK: Helpers

    static func median(_ x: [Double]) -> Double {
        guard !x.isEmpty else { return 0 }
        let s = x.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
