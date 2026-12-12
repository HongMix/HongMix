// Standalone check of the project canvas / frame-rate choices (bash tests/canvas/run.sh).
import Foundation
var failures = 0
func check(_ ok: Bool, _ m: String) { if !ok { failures += 1; print("FAIL: \(m)") } }

check(CanvasFormat.parse("1080x1920@25/1")! == (1080, 1920, 25, 1), "parse a vertical canvas")
check(CanvasFormat.parse("1921x1081@25/1")! == (1920, 1080, 25, 1), "odd sizes become even")
check(CanvasFormat.parse("99999x10@25/1")! == (7680, 160, 25, 1), "sizes clamped to 160…7680")
if let big = CanvasFormat.parse("7680x7680@25/1") {
    check(big.w * big.h <= CanvasFormat.maxPixels && big.w == big.h && big.w % 2 == 0, "huge canvas capped to UHD pixels, same shape")
} else { check(false, "huge canvas parses") }
check(CanvasFormat.fit(3840, 2160) == (3840, 2160) && CanvasFormat.fit(2160, 3840) == (2160, 3840), "UHD fits as is")
check(CanvasFormat.parse("1920x1080@1000/1") == nil && CanvasFormat.parse("1920x1080@1/2") == nil, "frame rate outside 1…120")
check(CanvasFormat.parse("1080p25") == nil && CanvasFormat.parse("1920x1080@0/1") == nil, "not a canvas id")
check(CanvasFormat.id(width: 1080, height: 1920, num: 50, den: 1) == "1080x1920@50/1", "id")
check(CanvasFormat.name(width: 1080, height: 1920, num: 30000, den: 1001) == "Vertical 9:16 29.97", "name of a listed size and rate")
check(CanvasFormat.name(width: 1600, height: 900, num: 25, den: 1) == "1600×900 25", "name of a custom size")
check(CanvasFormat.name(width: 1920, height: 1080, num: 24000, den: 1001) == "1080p23.976", "1080p23.976")
check(CanvasFormat.name(width: 1920, height: 1080, num: 60000, den: 1001, interlaced: true) == "1080i59.94", "1080i59.94")
check(CanvasFormat.name(width: 720, height: 576, num: 50, den: 1, interlaced: true) == "576i50", "576i50")
check(CanvasFormat.name(width: 1280, height: 720, num: 50, den: 1) == "720p50", "720p50")
for (f, t) in [(23.976, "23.976"), (24000.0 / 1001, "23.976"), (24, "24"), (25, "25"), (29.97, "29.97"), (30, "30"),
               (50, "50"), (59.94, "59.94"), (60, "60"), (47.5, "47.5")] { check(CanvasFormat.rateLabel(f) == t, "rate label \(f)") }
check(CanvasFormat.interlaceAllowed(width: 1920, height: 1080, num: 50, den: 1), "1080i50 allowed")
check(!CanvasFormat.interlaceAllowed(width: 1920, height: 1080, num: 25, den: 1), "no 1080i at 25 fields")
check(!CanvasFormat.interlaceAllowed(width: 1280, height: 720, num: 50, den: 1), "no 720i")
check(CanvasFormat.weaveRowParity(field: 0, upperFirst: true) == 0 && CanvasFormat.weaveRowParity(field: 1, upperFirst: true) == 1, "HD: upper first")
check(CanvasFormat.weaveRowParity(field: 0, upperFirst: false) == 1 && !CanvasFormat.upperFieldFirst(height: 480), "NTSC: lower first")
do {   // weave two 4-row frames: field 0 (earlier) = rows of frame A, field 1 = rows of frame B
    var a = [UInt8](repeating: 1, count: 16), b = [UInt8](repeating: 2, count: 16), d = [UInt8](repeating: 0, count: 16)
    d.withUnsafeMutableBufferPointer { dp in
        a.withUnsafeBufferPointer { CanvasFormat.weave(into: dp.baseAddress!, dstStride: 4, from: $0.baseAddress!, srcStride: 4, rowBytes: 4, height: 4, rowParity: 0) }
        b.withUnsafeBufferPointer { CanvasFormat.weave(into: dp.baseAddress!, dstStride: 4, from: $0.baseAddress!, srcStride: 4, rowBytes: 4, height: 4, rowParity: 1) }
    }
    check(d == [1,1,1,1, 2,2,2,2, 1,1,1,1, 2,2,2,2], "weave interleaves rows")
    _ = a; _ = b
}
check(CanvasFormat.sizes.joined().allSatisfy { $0.width % 2 == 0 && $0.height % 2 == 0 }, "every listed size is even")
check(CanvasFormat.size(width: 1024, height: 576)?.name == "PAL Anamorphic", "PAL anamorphic listed")
check(CanvasFormat.rates.count == 8 && CanvasFormat.rate(num: 60000, den: 1001)?.name == "59.94", "frame rates")

if failures > 0 { print("canvas: \(failures) failed"); exit(1) }
print("canvas: all checks passed")

// 2.8.9 per-output frame-rate conversion
check(CanvasFormat.conversion(programNum: 60000, programDen: 1001, num: 30000, den: 1001) == .clean, "59.94 → 29.97 clean")
check(CanvasFormat.conversion(programNum: 50, programDen: 1, num: 25, den: 1) == .clean, "50 → 25 clean")
check(CanvasFormat.conversion(programNum: 50, programDen: 1, num: 50, den: 1) == .same, "50 → 50 same")
check(CanvasFormat.conversion(programNum: 60, programDen: 1, num: 30000, den: 1001) == .mixedFamily, "60 → 29.97 drop-frame mix")
check(CanvasFormat.conversion(programNum: 60000, programDen: 1001, num: 50, den: 1) == .mixedFamily, "59.94 → 50 mix")
check(CanvasFormat.conversion(programNum: 60, programDen: 1, num: 50, den: 1) == .judder, "60 → 50 judder")
do {
    func count(_ pn: Int, _ pd: Int, _ n: Int, _ d: Int, ticks: Int64) -> (Int, Bool) {
        let c = CanvasFormat.cadence(programNum: pn, programDen: pd, num: n, den: d)
        var sent = 0, ordered = true, last: Int64 = -1
        for t in Int64(1_000_000)..<(1_000_000 + ticks) where CanvasFormat.emits(tick: t, a: c.a, b: c.b) {
            let k = CanvasFormat.outputIndex(tick: t, a: c.a, b: c.b)
            if last >= 0 && k != last + 1 { ordered = false }
            last = k; sent += 1
        }
        return (sent, ordered)
    }
    let h = count(50, 1, 25, 1, ticks: 5000); check(h.0 == 2500 && h.1, "50 → 25 sends every other tick")
    let s = count(60000, 1001, 60000, 1001, ticks: 777); check(s.0 == 777 && s.1, "same rate sends every tick")
    let j = count(60, 1, 50, 1, ticks: 6000); check(j.0 == 5000 && j.1, "60 → 50 sends 5 of 6")
    let n = count(60000, 1001, 50, 1, ticks: 60000); check(abs(n.0 - 50050) <= 1 && n.1, "59.94 → 50 rate")
}
