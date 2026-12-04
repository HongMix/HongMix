// Advanced chroma key: the real Metal kernels on synthetic pixels and (when present) a real greenscreen frame.
//   bash tests/keyer/run.sh [outdir] — writes matte / composite PNGs to outdir for a look.
import Foundation
import Metal
import CoreVideo
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import simd

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

let args = CommandLine.arguments
let shaderPath = args[1], outDir = args[2], realFrame = args.count > 3 ? args[3] : ""
guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
    print("keyer test: SKIP (no Metal device)"); exit(0)
}
// the app's shader + one test kernel that runs the classic key (sampleLayer) for comparison
let classicKernel = """
kernel void classicKeyTest(texture2d<float> tex [[texture(0)]], texture2d<float, access::write> outTex [[texture(1)]],
                           constant LayerParams &L [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    uint W = outTex.get_width(), H = outTex.get_height();
    if (gid.x >= W || gid.y >= H) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 c = sampleLayer(tex, tex, smp, (float2(gid) + 0.5) / float2(W, H), L, float(W), float(H));
    outTex.write(float4(c.rgb * c.a, c.a), gid);
}
"""
let source = try! String(contentsOfFile: shaderPath, encoding: .utf8) + classicKernel
let library = try! device.makeLibrary(source: source, options: nil)
guard let pass = ChromaKeyPass(device: device, library: library) else { print("FAIL: pipelines"); exit(1) }
let classic = try! device.makeComputePipelineState(function: library.makeFunction(name: "classicKeyTest")!)

func texture(_ w: Int, _ h: Int, shared: Bool) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .shared
    return device.makeTexture(descriptor: d)!
}

/// rgb (0…1, row-major) → premultiplied rgba out of the advanced key (or the classic one).
func key(_ px: [SIMD3<Float>], _ w: Int, _ h: Int, _ s: ChromaKeySettings, classicTol: Float? = nil) -> [SIMD4<Float>] {
    let src = texture(w, h, shared: true), out = texture(w, h, shared: true)
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    for (i, c) in px.enumerated() {
        bytes[i * 4] = UInt8((c.z * 255).rounded()); bytes[i * 4 + 1] = UInt8((c.y * 255).rounded()); bytes[i * 4 + 2] = UInt8((c.x * 255).rounded())
    }
    src.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
    var lp = LayerParams(); lp.has = 1; lp.srcW = Float(w); lp.srcH = Float(h)
    let cmd = queue.makeCommandBuffer()!, enc = cmd.makeComputeCommandEncoder()!
    if let tol = classicTol {
        lp.keyOn = 1; lp.keyR = s.r; lp.keyG = s.g; lp.keyB = s.b; lp.keyTol = tol; lp.keySoft = 0.08; lp.keySpill = 0.5
        enc.setComputePipelineState(classic); enc.setTexture(src, index: 0); enc.setTexture(out, index: 1)
        enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.dispatchThreadgroups(MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    } else {
        pass.encode(enc, luma: src, chroma: nil, layer: lp, out: out, settings: s)
    }
    enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
    out.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    var res = [SIMD4<Float>](); res.reserveCapacity(w * h)
    for i in 0..<w * h {
        let r = Float(bytes[i * 4 + 2]), g = Float(bytes[i * 4 + 1]), b = Float(bytes[i * 4]), a = Float(bytes[i * 4 + 3])
        res.append(SIMD4<Float>(r, g, b, a) / 255)
    }
    return res
}

func settings(_ k: SIMD3<Float>, choke: Int = 0, feather: Int = 0, despill: Float = 1) -> ChromaKeySettings {
    ChromaKeySettings(r: k.x, g: k.y, b: k.z, strength: 1, clipBlack: 0.15, clipWhite: 0.85, despill: despill, choke: choke, feather: feather)
}
func luma(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

// 1. pixels: an olive, unevenly lit screen (like a real studio) and the foregrounds that go wrong first
let screen = SIMD3<Float>(0.38, 0.47, 0.22)
let cases: [(String, SIMD3<Float>, ClosedRange<Float>)] = [
    ("screen", screen, 0...0.05),
    ("screen in a dark corner", screen * 0.6, 0...0.05),
    ("screen under a hot light", simd_min(screen * 1.4, SIMD3(repeating: 1)), 0...0.05),
    ("skin", SIMD3(0.54, 0.30, 0.17), 0.95...1),
    ("khaki shirt", SIMD3(0.63, 0.52, 0.38), 0.95...1),
    ("grey", SIMD3(0.5, 0.5, 0.5), 0.95...1),
    ("black", SIMD3(0.02, 0.03, 0.02), 0.95...1),
    ("white", SIMD3(1, 1, 1), 0.95...1),
    ("half screen, half grey (hair, motion blur)", (screen + SIMD3(0.5, 0.5, 0.5)) / 2, 0.2...0.8),
]
let out = key(cases.map(\.1), cases.count, 1, settings(screen))
for (k, c) in cases.enumerated() { check(c.2.contains(out[k].w), "\(c.0): alpha \(out[k].w), want \(c.2)") }

// despill: a grey edge lit green by the screen comes out neutral, as bright as it was
let vivid = SIMD3<Float>(0.1, 0.75, 0.2), spilled = SIMD3<Float>(0.5, 0.56, 0.5)
let ds = key([spilled], 1, 1, settings(vivid))[0]
let dsRGB = SIMD3(ds.x, ds.y, ds.z) / max(ds.w, 0.001)
check(ds.w > 0.95, "spilled grey stays solid (alpha \(ds.w))")
check(dsRGB.y <= max(dsRGB.x, dsRGB.z) + 0.01, "despill: green no longer above red / blue (\(dsRGB))")
check(abs(luma(dsRGB) - luma(spilled)) < 0.02, "despill keeps brightness (\(luma(dsRGB)) vs \(luma(spilled)))")
let noDespill = key([spilled], 1, 1, settings(vivid, despill: 0))[0]
check(abs(noDespill.y / noDespill.w - spilled.y) < 0.01, "despill 0 leaves the colour alone")

// shrink / grow / soften: a 24 px grey square on the screen
let W = 64
var sq = [SIMD3<Float>](repeating: screen, count: W * W)
for y in 20..<44 { for x in 20..<44 { sq[y * W + x] = SIMD3(0.5, 0.5, 0.5) } }
let a0 = key(sq, W, W, settings(screen)), aShrink = key(sq, W, W, settings(screen, choke: 2))
let aGrow = key(sq, W, W, settings(screen, choke: -2)), aSoft = key(sq, W, W, settings(screen, feather: 3))
check(a0[32 * W + 20].w > 0.95 && a0[32 * W + 19].w < 0.05, "hard edge without choke / feather")
check(aShrink[32 * W + 21].w < 0.05 && aShrink[32 * W + 22].w > 0.95, "choke 2 cuts 2 px off the edge")
check(aGrow[32 * W + 18].w > 0.95 && aGrow[32 * W + 17].w < 0.05, "choke -2 grows 2 px")
check(aSoft[32 * W + 20].w > 0.3 && aSoft[32 * W + 20].w < 0.8 && aSoft[32 * W + 32].w > 0.99, "feather softens only the edge")

// eyedropper maths: centre maps to centre; a 2× zoom shows the middle half; outside the picture = nil
let c = ChromaKeyPick.sourceUV(view: CGPoint(x: 0.5, y: 0.5), zoomX: 1, zoomY: 1, panX: 0, panY: 0, fitMode: 0, mirror: false, srcW: 1920, srcH: 1080, viewW: 1600, viewH: 900)
check(c.map { abs($0.x - 0.5) < 1e-6 && abs($0.y - 0.5) < 1e-6 } ?? false, "eyedropper: centre")
let z = ChromaKeyPick.sourceUV(view: CGPoint(x: 0, y: 0), zoomX: 2, zoomY: 2, panX: 0, panY: 0, fitMode: 0, mirror: false, srcW: 1920, srcH: 1080, viewW: 1600, viewH: 900)
check(z.map { abs($0.x - 0.25) < 1e-6 && abs($0.y - 0.25) < 1e-6 } ?? false, "eyedropper: zoom 2 corner")
let m = ChromaKeyPick.sourceUV(view: CGPoint(x: 0.1, y: 0.5), zoomX: 1, zoomY: 1, panX: 0, panY: 0, fitMode: 0, mirror: true, srcW: 1920, srcH: 1080, viewW: 1600, viewH: 900)
check(m.map { abs($0.x - 0.9) < 1e-6 } ?? false, "eyedropper: mirror")
check(ChromaKeyPick.sourceUV(view: CGPoint(x: 0.5, y: 0.02), zoomX: 1, zoomY: 1, panX: 0, panY: 0, fitMode: 0, mirror: false, srcW: 1080, srcH: 1920, viewW: 1600, viewH: 900) != nil
      && ChromaKeyPick.sourceUV(view: CGPoint(x: 0.05, y: 0.5), zoomX: 1, zoomY: 1, panX: 0, panY: 0, fitMode: 0, mirror: false, srcW: 1080, srcH: 1920, viewW: 1600, viewH: 900) == nil,
      "eyedropper: letterbox bars are outside the picture")

// colour picking: the same green read back from NV12, UYVY and BGRA frames; Auto finds the screen around a subject
func frame(_ fmt: OSType, _ w: Int, _ h: Int, _ px: (Int, Int) -> SIMD3<Float>) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, fmt, nil, &pb)
    let b = pb!
    CVPixelBufferLockBaseAddress(b, [])
    func yuv(_ c: SIMD3<Float>) -> (UInt8, UInt8, UInt8) {     // BT.709 video range
        let y = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        let u = (c.z - y) / 1.8556, v = (c.x - y) / 1.5748
        return (UInt8((16 + y * 219).rounded()), UInt8((128 + u * 224).rounded()), UInt8((128 + v * 224).rounded()))
    }
    for y in 0..<h { for x in 0..<w {
        let c = px(x, y)
        switch fmt {
        case kCVPixelFormatType_32BGRA:
            let p = CVPixelBufferGetBaseAddress(b)!.advanced(by: y * CVPixelBufferGetBytesPerRow(b) + x * 4).assumingMemoryBound(to: UInt8.self)
            p[0] = UInt8(c.z * 255); p[1] = UInt8(c.y * 255); p[2] = UInt8(c.x * 255); p[3] = 255
        case kCVPixelFormatType_422YpCbCr8:
            let p = CVPixelBufferGetBaseAddress(b)!.advanced(by: y * CVPixelBufferGetBytesPerRow(b) + (x / 2) * 4).assumingMemoryBound(to: UInt8.self)
            let (Y, U, V) = yuv(c); p[0] = U; p[2] = V; p[x % 2 == 0 ? 1 : 3] = Y
        default:
            let (Y, U, V) = yuv(c)
            CVPixelBufferGetBaseAddressOfPlane(b, 0)!.advanced(by: y * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + x).assumingMemoryBound(to: UInt8.self).pointee = Y
            let cp = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.advanced(by: (y / 2) * CVPixelBufferGetBytesPerRowOfPlane(b, 1) + (x / 2) * 2).assumingMemoryBound(to: UInt8.self)
            cp[0] = U; cp[1] = V
        }
    }}
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}
let green = SIMD3<Float>(0.2, 0.7, 0.25)
for (name, fmt) in [("BGRA", kCVPixelFormatType_32BGRA), ("NV12", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), ("UYVY", kCVPixelFormatType_422YpCbCr8)] {
    let pb = frame(fmt, 64, 36) { x, y in (x > 24 && x < 40) ? SIMD3(0.6, 0.45, 0.35) : green * (0.8 + 0.4 * Float(y) / 36) }
    let picked = ChromaKeyPick.color(pb, at: CGPoint(x: 0.1, y: 0.5), radius: 1)
    check(picked.map { simd_length($0 - green) < 0.04 } ?? false, "\(name): eyedropper reads the screen (\(String(describing: picked)))")
    let a = ChromaKeyPick.auto(pb)
    check(a.map { $0.y > $0.x + 0.3 && $0.y > $0.z + 0.3 } ?? false, "\(name): Auto finds the green screen (\(String(describing: a)))")
}
check(ChromaKeyPick.auto(frame(kCVPixelFormatType_32BGRA, 64, 36) { _, _ in SIMD3(0.5, 0.5, 0.5) }) == nil, "Auto: no screen in a grey frame")
check(ChromaKeyPick.hex(SIMD3(0, 0.69, 0.25)) == "#00B040", "hex")

// 2. a real frame: Auto picks the screen, advanced vs classic written out for a look, and timed at full size
func loadRGB(_ path: String) -> (px: [SIMD3<Float>], w: Int, h: Int, pb: CVPixelBuffer)? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = img.width, h = img.height
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    CVPixelBufferLockBaseAddress(pb!, .readOnly)
    var px: [SIMD3<Float>] = []; px.reserveCapacity(w * h)
    for y in 0..<h { for x in 0..<w { px.append(ChromaKeyPick.rgb(pb!, x, y)!) } }
    CVPixelBufferUnlockBaseAddress(pb!, .readOnly)
    return (px, w, h, pb!)
}

func writePNG(_ name: String, _ w: Int, _ h: Int, _ pixel: (Int) -> SIMD3<Float>) {
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    for i in 0..<w * h { let c = simd_clamp(pixel(i), SIMD3(repeating: 0), SIMD3(repeating: 1)) * 255
        bytes[i * 4] = UInt8(c.x); bytes[i * 4 + 1] = UInt8(c.y); bytes[i * 4 + 2] = UInt8(c.z) }
    let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
}

if !realFrame.isEmpty, let f = loadRGB(realFrame) {
    let k = ChromaKeyPick.auto(f.pb)
    check(k != nil, "Auto finds the screen in the real frame")
    if let k {
        print(String(format: "auto key colour: %.3f %.3f %.3f", k.x, k.y, k.z))
        let s = ChromaKeySettings(r: k.x, g: k.y, b: k.z, strength: 1, clipBlack: 0.25, clipWhite: 0.85, despill: 0.8, choke: 0, feather: 1)
        let adv = key(f.px, f.w, f.h, s), cl = key(f.px, f.w, f.h, s, classicTol: 0.12)
        let bg = SIMD3<Float>(0.18, 0.24, 0.55)            // a blue background shows a green fringe at once
        func over(_ o: [SIMD4<Float>]) -> (Int) -> SIMD3<Float> { { i in SIMD3(o[i].x, o[i].y, o[i].z) + bg * (1 - o[i].w) } }
        writePNG("advanced", f.w, f.h, over(adv))
        writePNG("advanced-matte", f.w, f.h) { SIMD3(repeating: adv[$0].w) }
        writePNG("classic", f.w, f.h, over(cl))
        writePNG("classic-matte", f.w, f.h) { SIMD3(repeating: cl[$0].w) }
        // points from the test clip: screen around the subject, face, shirt, hands
        if f.w == 1920 && f.h == 1080 {
            for (x, y) in [(300, 500), (1600, 500), (200, 1000), (1600, 1000)] { check(adv[y * f.w + x].w < 0.05, "real frame: screen at \(x),\(y) clear (\(adv[y * f.w + x].w))") }
            for (x, y) in [(1000, 600), (1020, 250), (1010, 80), (1050, 880)] { check(adv[y * f.w + x].w > 0.95, "real frame: subject at \(x),\(y) solid (\(adv[y * f.w + x].w))") }
        }
        // GPU time of the whole pre-pass at this size (choke 2 + feather 2: all five passes)
        let src = texture(f.w, f.h, shared: true), dst = texture(f.w, f.h, shared: true)
        var lp = LayerParams(); lp.has = 1; lp.srcW = Float(f.w); lp.srcH = Float(f.h)
        var s2 = s; s2.choke = 2; s2.feather = 2
        var total = 0.0
        for _ in 0..<30 {
            let cmd = queue.makeCommandBuffer()!, enc = cmd.makeComputeCommandEncoder()!
            pass.encode(enc, luma: src, chroma: nil, layer: lp, out: dst, settings: s2)
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
            total += cmd.gpuEndTime - cmd.gpuStartTime
        }
        print(String(format: "pre-pass %d×%d (choke 2, feather 2): %.2f ms GPU per frame", f.w, f.h, total / 30 * 1000))
    }
} else if !realFrame.isEmpty { print("real frame not readable: \(realFrame)") }

if failures == 0 { print("keyer test: PASS") } else { print("keyer test: \(failures) FAILED"); exit(1) }
