import Foundation
import simd

var fails = 0
func check(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); fails += 1 } }

let W = 64, H = 36
/// A test picture: a horizontal ramp from `lo` to `hi` times `tint`, plus a grey card in the middle.
func pic(lo: Float = 0.03, hi: Float = 0.97, tint: SIMD3<Float> = .one, grey: Float = 0.5, split: SIMD3<Float>? = nil, flip: Bool = false) -> [Float] {
    var p = [Float](repeating: 1, count: W * H * 4)
    for y in 0..<H { for x in 0..<W {
        let xx = flip ? W - 1 - x : x
        var v = lo + (hi - lo) * Float(xx) / Float(W - 1) * (0.6 + 0.4 * Float(y) / Float(H - 1))
        if x > W / 3 && x < 2 * W / 3 && y > H / 3 && y < 2 * H / 3 { v = grey }
        var c = SIMD3<Float>(repeating: v) * tint
        if let split, x >= W / 2 { c = SIMD3(repeating: v) * split }
        c = simd_clamp(c, .zero, .one)
        let i = (y * W + x) * 4
        p[i] = c.x; p[i + 1] = c.y; p[i + 2] = c.z
    } }
    return p
}
func stats(_ g: [[Float]]) -> ColorCheck.Stats { ColorCheck.stats(grids: g, width: W, height: H) }
let normal = stats([pic(), pic(), pic(), pic()])

let same = ColorCheck.check(reference: normal, target: normal, sceneMode: true)
check(same.warnings.isEmpty && !same.safe && !same.noFit, "same picture: no warnings \(same.warnings)")

let clipped = stats([pic(hi: 1.6)])
check(ColorCheck.check(reference: normal, target: clipped, sceneMode: false).warnings.contains(.clipped(reference: false)), "clipping")
let crushed = stats([pic(lo: -0.6)])
check(ColorCheck.check(reference: crushed, target: normal, sceneMode: false).warnings.contains(.crushed(reference: true)), "crushed")

let dark = stats([pic(hi: 0.45, grey: 0.22)])
let e = ColorCheck.check(reference: normal, target: dark, sceneMode: false)
check(e.colorOnly && e.warnings.contains { if case .exposureGap = $0 { return true }; return false }, "exposure gap")

let logPic = stats([pic(lo: 0.12, hi: 0.6, grey: 0.38)])
let l = ColorCheck.check(reference: normal, target: logPic, sceneMode: false)
check(l.noFit && l.warnings.contains(.log(reference: false)), "log footage")

let legal = stats([pic(lo: 0.0627, hi: 0.92)])
check(ColorCheck.check(reference: legal, target: normal, sceneMode: false).warnings.contains(.range), "legal vs full")

let warm = stats([pic(tint: SIMD3(1.0, 0.9, 0.7))])
let w = ColorCheck.check(reference: normal, target: warm, sceneMode: false)
check(w.warnings.contains { if case .cast(false, let c) = $0 { return c.contains(.warm) }; return false }, "warm cast \(w.warnings)")
let green = stats([pic(tint: SIMD3(0.85, 1.0, 0.85))])
check(ColorCheck.check(reference: normal, target: green, sceneMode: false).warnings.contains { if case .cast(false, let c) = $0 { return c.contains(.green) }; return false }, "green cast")
let mixed = stats([pic(tint: SIMD3(1.0, 0.88, 0.7), split: SIMD3(0.75, 0.88, 1.0))])
let m = ColorCheck.check(reference: normal, target: mixed, sceneMode: false)
check(m.safe && m.warnings.contains(.mixedLight(reference: false)), "mixed light")

let flick = stats([pic(), pic(hi: 0.8, grey: 0.4), pic(), pic(hi: 0.8, grey: 0.4)])
check(ColorCheck.check(reference: normal, target: flick, sceneMode: false).warnings.contains(.flicker(reference: false)), "flicker")
check(ColorCheck.check(reference: normal, target: stats([pic(), pic()]), sceneMode: false).warnings.isEmpty, "two frames: no flicker call")

let other = stats([pic(flip: true)])
let f = ColorCheck.check(reference: normal, target: other, sceneMode: true)
check(f.safe && f.warnings.contains(.framing), "different framing")
check(!ColorCheck.check(reference: normal, target: other, sceneMode: false).warnings.contains(.framing), "framing only in scene mode")

print(fails == 0 ? "colormatch: all passed" : "colormatch: \(fails) failed")
exit(fails == 0 ? 0 : 1)
