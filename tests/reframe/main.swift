// Standalone check of reframed outputs (bash tests/reframe/run.sh): sizes, crop placement, that the top of the
// program stays on top, that colours pass unchanged, and the blur / black / MetalFX paths.
import Foundation
import CoreVideo

var failures = 0
func check(_ ok: Bool, _ m: String) { if !ok { failures += 1; print("FAIL: \(m)") } }

// 1920×1080 program: left third red, middle green, right blue; the top 40 rows white; one mid-grey row at y=540.
func program(_ w: Int = 1920, _ h: Int = 1080) -> CVPixelBuffer {
    let pool = OutputReframer.makePool(width: w, height: h)!
    var pb: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
    let b = pb!
    CVPixelBufferLockBaseAddress(b, []); let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let st = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<h { for x in 0..<w {
        let p = base + y * st + x * 4
        var (r, g, bl): (UInt8, UInt8, UInt8) = x < w / 3 ? (255, 0, 0) : (x < 2 * w / 3 ? (0, 255, 0) : (0, 0, 255))
        if y < 40 { (r, g, bl) = (255, 255, 255) }
        if y >= 530 && y < 550 { (r, g, bl) = (128, 128, 128) }
        p[0] = bl; p[1] = g; p[2] = r; p[3] = 255
    } }
    CVPixelBufferUnlockBaseAddress(b, []); return b
}
func pixel(_ pb: CVPixelBuffer, _ x: Int, _ y: Int) -> (Int, Int, Int) {
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let st = CVPixelBufferGetBytesPerRow(pb)
    let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self) + y * st + x * 4
    return (Int(p[2]), Int(p[1]), Int(p[0]))
}
func near(_ a: (Int, Int, Int), _ b: (Int, Int, Int), _ tol: Int = 12) -> Bool {
    abs(a.0 - b.0) <= tol && abs(a.1 - b.1) <= tol && abs(a.2 - b.2) <= tol
}

// sizes
check(ReframeGeometry.size(aspect: .vertical, program: (1920, 1080), height: 0) == (720, 1280), "auto vertical from 1080p = 720×1280")
check(ReframeGeometry.size(aspect: .vertical, program: (3840, 2160), height: 0) == (1080, 1920), "auto vertical from 4K = 1080×1920")
check(ReframeGeometry.size(aspect: .vertical, program: (1920, 1080), height: 1920) == (1080, 1920), "vertical 1920")
check(ReframeGeometry.size(aspect: .square, program: (1920, 1080), height: 0) == (1080, 1080), "square 1080")
check(ReframeGeometry.size(aspect: .original, program: (1920, 1080), height: 720) == (1920, 1080), "original keeps program size")
// crop rectangle
let mid = ReframeGeometry.cropRect(source: (1920, 1080), out: (720, 1280), x: 0.5)
check(abs(mid.width - 607.5) < 0.01 && abs(mid.minX - 656.25) < 0.01 && mid.minY == 0, "centre crop \(mid)")
check(ReframeGeometry.cropRect(source: (1920, 1080), out: (720, 1280), x: 0).minX == 0, "left edge")
check(abs(ReframeGeometry.cropRect(source: (1920, 1080), out: (720, 1280), x: 1).maxX - 1920) < 0.01, "right edge")
check(abs(ReframeGeometry.upscale(source: (1920, 1080), out: (720, 1280)) - 720 / 607.5) < 0.001, "upscale factor")
check(ReframeGeometry.position("left") == 0 && ReframeGeometry.position("center") == 0.5 && ReframeGeometry.position("Right") == 1
      && ReframeGeometry.position("0.25") == 0.25 && ReframeGeometry.position("75") == 0.75 && ReframeGeometry.position("x") == nil, "positions")

let src = program()
func cropTest(upscale: Bool, out: (Int, Int)) {
    let tag = upscale ? "MetalFX \(out)" : "crop \(out)"
    for (x, want) in [(0.0, (255, 0, 0)), (0.5, (0, 255, 0)), (1.0, (0, 0, 255))] {
        let r = OutputReframer(width: out.0, height: out.1, aspect: .vertical, fill: .crop, x: x, upscale: upscale)
        guard let f = r.apply(src) else { check(false, "\(tag) x=\(x) produced no frame"); continue }
        check(CVPixelBufferGetWidth(f) == out.0 && CVPixelBufferGetHeight(f) == out.1, "\(tag) size")
        check(near(pixel(f, out.0 / 2, out.1 * 3 / 4), want), "\(tag) x=\(x): \(pixel(f, out.0 / 2, out.1 * 3 / 4)) want \(want)")
        check(near(pixel(f, out.0 / 2, 4), (255, 255, 255)), "\(tag) x=\(x): top stays on top \(pixel(f, out.0 / 2, 4))")
        check(near(pixel(f, out.0 / 2, out.1 / 2), (128, 128, 128), 6), "\(tag) x=\(x): grey unchanged \(pixel(f, out.0 / 2, out.1 / 2))")
        if upscale { check(!r.upscalerFailed, "\(tag): MetalFX path used") }
    }
}
cropTest(upscale: false, out: (720, 1280))
cropTest(upscale: false, out: (1080, 1920))
if SpatialUpscaler(width: 1080, height: 1920) != nil {
    cropTest(upscale: true, out: (1080, 1920))
} else { print("skip  MetalFX (not supported on this Mac)") }

// glide: a new target is reached gradually
let g = OutputReframer(width: 720, height: 1280, aspect: .vertical, fill: .crop, x: 0, upscale: false)
g.target = 1
_ = g.apply(src)
check(!near(pixel(g.apply(src)!, 360, 960), (0, 0, 255)), "glide: not yet right after two frames")
for _ in 0..<40 { _ = g.apply(src) }
check(near(pixel(g.apply(src)!, 360, 960), (0, 0, 255)), "glide: arrives right")

// black bars / blur: whole program fitted in the middle
let bk = OutputReframer(width: 720, height: 1280, aspect: .vertical, fill: .black, x: 0.5, upscale: false).apply(src)!
check(near(pixel(bk, 360, 100), (0, 0, 0)), "black: bar on top \(pixel(bk, 360, 100))")
check(near(pixel(bk, 60, 700), (255, 0, 0)) && near(pixel(bk, 660, 700), (0, 0, 255)), "black: whole width in the middle")
let bl = OutputReframer(width: 720, height: 1280, aspect: .vertical, fill: .blur, x: 0.5, upscale: false).apply(src)!
let top = pixel(bl, 360, 100)
check(!near(top, (0, 0, 0), 4), "blur: background is not black \(top)")
check(near(pixel(bl, 60, 700), (255, 0, 0)) && near(pixel(bl, 660, 700), (0, 0, 255)), "blur: whole width in the middle")
let sq = OutputReframer(width: 1080, height: 1080, aspect: .square, fill: .crop, x: 0.5, upscale: false).apply(src)!
check(near(pixel(sq, 540, 800), (0, 255, 0)), "square crop centre")

// cost per frame (informational)
let t0 = Date(); let perf = OutputReframer(width: 720, height: 1280, aspect: .vertical, fill: .crop, x: 0.5, upscale: false)
for _ in 0..<120 { _ = perf.apply(src) }
let tb = Date(); let pb = OutputReframer(width: 720, height: 1280, aspect: .vertical, fill: .blur, x: 0.5, upscale: false)
for _ in 0..<120 { _ = pb.apply(src) }
let tm = Date(); let pm = OutputReframer(width: 1080, height: 1920, aspect: .vertical, fill: .crop, x: 0.5, upscale: true)
for _ in 0..<120 { _ = pm.apply(src) }
let te = Date()
print(String(format: "per frame: crop %.2f ms · blur %.2f ms · MetalFX 1080×1920 %.2f ms",
             tb.timeIntervalSince(t0) * 1000 / 120, tm.timeIntervalSince(tb) * 1000 / 120, te.timeIntervalSince(tm) * 1000 / 120))

if failures > 0 { print("\(failures) failure(s)"); exit(1) }
print("ok — reframe")
