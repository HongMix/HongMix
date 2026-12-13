import Foundation
import simd

/// 2.9.5: what a broadcast engineer checks before matching two cameras: clipping, crushed blacks, an exposure gap,
/// log footage, legal/full range, a colour cast or mixed light, flicker and whether the two pictures show the same
/// scene. Pure (no app types): tests/colormatch. Runs on the colour match queue, never the render thread.
enum ColorCheck {
    /// Grids are RGBA float (0…1, as encoded), `width`×`height`, first row = top of the picture.
    struct Stats: Equatable {
        var clipHigh: Float = 0          // share of pixels with a channel at the top
        var crushed: Float = 0           // share of pixels with luma at the bottom
        var median: Float = 0, p1: Float = 0, p2: Float = 0, p98: Float = 0, p99: Float = 0   // luma
        var flicker: Float = 0           // (largest − smallest) / mean of the frames' mean luma
        var frames = 0
        var cast: SIMD2<Float>?          // Lab a*, b* of the near-neutral pixels (nil: too few)
        var castLeft: SIMD2<Float>?, castRight: SIMD2<Float>?
        var thumb: [Float] = []          // 16×9 luma
        var hist: [Float] = []           // 16 luma bins, sum 1
    }

    static let clipLevel: Float = 0.985, crushLevel: Float = 0.015

    @inline(__always) static func luma(_ r: Float, _ g: Float, _ b: Float) -> Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    static func lin(_ c: Float) -> Float { let x = min(1, max(0, c)); return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }

    static func lab(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let r = lin(v.x), g = lin(v.y), b = lin(v.z)
        let X = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let Y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let Z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrtf(t) : 7.787 * t + 16 / 116 }
        return SIMD3(116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z)))
    }

    static func stats(grids: [[Float]], width w: Int, height h: Int) -> Stats {
        var s = Stats()
        let n = w * h
        let frames = grids.filter { $0.count >= n * 4 }
        guard !frames.isEmpty, n > 0 else { return s }
        s.frames = frames.count
        var lumas: [Float] = []
        lumas.reserveCapacity(n * frames.count)
        var clip = 0, crush = 0
        var means: [Float] = []
        var neutral = [SIMD3<Float>](repeating: .zero, count: 3), neutralN = [Int](repeating: 0, count: 3)   // all, left, right
        var thumb = [Float](repeating: 0, count: 16 * 9), thumbN = [Float](repeating: 0, count: 16 * 9)
        var hist = [Float](repeating: 0, count: 16)
        for px in frames {
            var sum: Float = 0
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let r = px[i], g = px[i + 1], b = px[i + 2]
                    let l = luma(r, g, b)
                    lumas.append(l); sum += l
                    if max(r, g, b) >= clipLevel { clip += 1 }
                    if l <= crushLevel { crush += 1 }
                    let ti = min(8, y * 9 / h) * 16 + min(15, x * 16 / w)
                    thumb[ti] += l; thumbN[ti] += 1
                    hist[min(15, max(0, Int(l * 16)))] += 1
                    // near-neutral, well exposed: what the light colour shows in
                    if l > 0.2, l < 0.9, max(r, g, b) - min(r, g, b) < 0.15 {
                        let c = SIMD3(r, g, b)
                        neutral[0] += c; neutralN[0] += 1
                        let side = x < w / 2 ? 1 : 2
                        neutral[side] += c; neutralN[side] += 1
                    }
                }
            }
            means.append(sum / Float(n))
        }
        let total = Float(lumas.count)
        s.clipHigh = Float(clip) / total
        s.crushed = Float(crush) / total
        lumas.sort()
        func pct(_ p: Float) -> Float { lumas[min(lumas.count - 1, max(0, Int(p * Float(lumas.count - 1))))] }
        s.median = pct(0.5); s.p1 = pct(0.01); s.p2 = pct(0.02); s.p98 = pct(0.98); s.p99 = pct(0.99)
        if let mx = means.max(), let mn = means.min() {
            let avg = means.reduce(0, +) / Float(means.count)
            s.flicker = avg > 0.02 ? (mx - mn) / avg : 0
        }
        func ab(_ k: Int, minShare: Float) -> SIMD2<Float>? {
            guard Float(neutralN[k]) >= total * minShare, neutralN[k] > 0 else { return nil }
            let l = lab(neutral[k] / Float(neutralN[k]))
            return SIMD2(l.y, l.z)
        }
        s.cast = ab(0, minShare: 0.05)
        s.castLeft = ab(1, minShare: 0.025); s.castRight = ab(2, minShare: 0.025)
        s.thumb = zip(thumb, thumbN).map { $1 > 0 ? $0 / $1 : 0 }
        s.hist = hist.map { $0 / total }
        return s
    }

    enum Cast: String, Equatable { case warm, cool, green, magenta }

    enum Warning: Equatable {
        case clipped(reference: Bool)
        case crushed(reference: Bool)
        case exposureGap(stops: Float)
        case log(reference: Bool)
        case range
        case cast(reference: Bool, [Cast])
        case mixedLight(reference: Bool)
        case flicker(reference: Bool)
        case framing
    }

    struct Verdict: Equatable {
        var warnings: [Warning] = []
        var safe = false          // white balance and gain only, reduced
        var noFit = false         // log footage: don't fit at all
        var colorOnly = false     // exposure gap: match colour, not brightness
    }

    static func casts(_ ab: SIMD2<Float>?) -> [Cast] {
        guard let ab else { return [] }
        var c: [Cast] = []
        if ab.y > 8 { c.append(.warm) } else if ab.y < -8 { c.append(.cool) }
        if ab.x < -6 { c.append(.green) } else if ab.x > 6 { c.append(.magenta) }
        return c
    }

    static func isLog(_ s: Stats) -> Bool { s.frames > 0 && s.p98 - s.p2 < 0.5 && s.p2 > 0.07 && s.p98 < 0.85 }
    static func looksLegal(_ s: Stats) -> Bool { s.p1 >= 0.05 && s.p1 <= 0.085 && s.p99 <= 0.94 }
    static func looksFull(_ s: Stats) -> Bool { s.p1 < 0.03 }

    static func stops(_ ref: Stats, _ tgt: Stats) -> Float {
        let a = max(1e-4, lin(ref.median)), b = max(1e-4, lin(tgt.median))
        return log2f(b / a)
    }

    /// Same framing and content: luma histogram overlap and the 16×9 picture's correlation.
    static func sameScene(_ a: Stats, _ b: Stats) -> Bool {
        guard a.hist.count == b.hist.count, a.thumb.count == b.thumb.count, !a.thumb.isEmpty else { return true }
        let overlap = zip(a.hist, b.hist).reduce(Float(0)) { $0 + min($1.0, $1.1) }
        let ma = a.thumb.reduce(0, +) / Float(a.thumb.count), mb = b.thumb.reduce(0, +) / Float(b.thumb.count)
        var num: Float = 0, da: Float = 0, db: Float = 0
        for (x, y) in zip(a.thumb, b.thumb) { num += (x - ma) * (y - mb); da += (x - ma) * (x - ma); db += (y - mb) * (y - mb) }
        let corr: Float = da > 1e-6 && db > 1e-6 ? num / (da * db).squareRoot() : 1
        return overlap >= 0.55 && corr >= 0.5
    }

    static func check(reference r: Stats, target t: Stats, sceneMode: Bool) -> Verdict {
        var v = Verdict()
        for (s, isRef) in [(r, true), (t, false)] {
            if isLog(s) { v.warnings.append(.log(reference: isRef)); v.noFit = true }
        }
        for (s, isRef) in [(r, true), (t, false)] {
            if s.clipHigh > 0.02 { v.warnings.append(.clipped(reference: isRef)) }
            if s.crushed > 0.02 { v.warnings.append(.crushed(reference: isRef)) }
        }
        let st = stops(r, t)
        if abs(st) > 1 { v.warnings.append(.exposureGap(stops: st)); v.colorOnly = true }
        if (looksLegal(r) && looksFull(t)) || (looksFull(r) && looksLegal(t)) { v.warnings.append(.range) }
        for (s, isRef) in [(r, true), (t, false)] {
            if let a = s.castLeft, let b = s.castRight, simd_length(a - b) > 10 {
                v.warnings.append(.mixedLight(reference: isRef)); v.safe = true
            } else {
                let c = casts(s.cast)
                if !c.isEmpty { v.warnings.append(.cast(reference: isRef, c)) }
            }
        }
        for (s, isRef) in [(r, true), (t, false)] where s.frames >= 4 && s.flicker > 0.05 {
            v.warnings.append(.flicker(reference: isRef))
        }
        if sceneMode && !sameScene(r, t) { v.warnings.append(.framing); v.safe = true }
        return v
    }
}
