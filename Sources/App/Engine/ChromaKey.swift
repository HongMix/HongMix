import Foundation
import Metal
import CoreVideo
import CoreGraphics
import simd

// Advanced chroma key (Key tab › Mode › Advanced): a colour-difference matte with matte levels, shrink / grow,
// soft edge and despill, computed per input before the layers (like the Fill & Key pre-pass). The output is a
// premultiplied BGRA frame, so the rest of the pipeline treats the keyed input like any input with alpha.
// tests/keyer runs these kernels on synthetic pixels and on a real greenscreen frame.

/// Must match `ChromaKeyParams` in Mixer.metal.
struct ChromaKeyParams {
    var kr: Float = 0, kg: Float = 0.69, kb: Float = 0.25
    var strength: Float = 1
    var clipBlack: Float = 0
    var clipWhite: Float = 1
    var despill: Float = 0
    var radius: Int32 = 0
    var op: Int32 = 0
    var horizontal: Int32 = 0
}

/// What the render thread needs of an advanced key; equal settings on the same frame reuse the last result.
struct ChromaKeySettings: Equatable {
    var r: Float, g: Float, b: Float
    var strength: Float
    var clipBlack: Float
    var clipWhite: Float
    var despill: Float
    /// Pixels: > 0 shrinks the matte (cuts a fringe off), < 0 grows it.
    var choke: Int
    /// Pixels of soft edge.
    var feather: Int

    var params: ChromaKeyParams {
        ChromaKeyParams(kr: r, kg: g, kb: b, strength: strength, clipBlack: clipBlack,
                        clipWhite: max(clipBlack + 0.001, clipWhite), despill: despill)
    }
}

/// The kernels in one compute encoder: matte → edge refine → (shrink | grow) x, y → soften x, y → despilled colour × matte.
final class ChromaKeyPass {
    private let device: MTLDevice
    private let matte, edge, filter, compose: MTLComputePipelineState
    /// Matte textures per frame size: raw, refined, and two for the filter passes; reused.
    private var temps: [Int: [MTLTexture]] = [:]

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let m = library.makeFunction(name: "chromaMatteKernel"), let f = library.makeFunction(name: "matteFilterKernel"),
              let c = library.makeFunction(name: "chromaComposeKernel"), let e = library.makeFunction(name: "matteEdgeKernel"),
              let pm = try? device.makeComputePipelineState(function: m), let pf = try? device.makeComputePipelineState(function: f),
              let pc = try? device.makeComputePipelineState(function: c), let pe = try? device.makeComputePipelineState(function: e)
        else { return nil }
        self.device = device; matte = pm; edge = pe; filter = pf; compose = pc
    }

    /// `luma` (+ `chroma` for NV12) with its LayerParams (has / yuv / premul set) → `out` (BGRA, same size).
    func encode(_ enc: MTLComputeCommandEncoder, luma: MTLTexture, chroma: MTLTexture?, layer: LayerParams,
                out: MTLTexture, settings: ChromaKeySettings) {
        let w = out.width, h = out.height
        guard let t = tempTextures(w, h) else { return }
        let raw = t[0], refined = t[1]
        var lp = layer
        var kp = settings.params
        let grid = MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: 1), tg = MTLSize(width: 16, height: 16, depth: 1)
        enc.setComputePipelineState(matte)
        enc.setTexture(luma, index: 0); enc.setTexture(raw, index: 1); enc.setTexture(chroma ?? luma, index: 2)
        enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.setBytes(&kp, length: MemoryLayout<ChromaKeyParams>.stride, index: 1)
        enc.dispatchThreadgroups(grid, threadsPerThreadgroup: tg)
        enc.setComputePipelineState(edge)
        enc.setTexture(luma, index: 0); enc.setTexture(raw, index: 1); enc.setTexture(chroma ?? luma, index: 2); enc.setTexture(refined, index: 3)
        enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.dispatchThreadgroups(grid, threadsPerThreadgroup: tg)
        var cur = refined, other = t[2], spare = t[3]
        func pass(_ op: Int32, _ radius: Int) {
            for horizontal: Int32 in [1, 0] {
                var fp = kp; fp.op = op; fp.radius = Int32(min(radius, 32)); fp.horizontal = horizontal
                enc.setComputePipelineState(filter)
                enc.setTexture(cur, index: 0); enc.setTexture(other, index: 1)
                enc.setBytes(&fp, length: MemoryLayout<ChromaKeyParams>.stride, index: 0)
                enc.dispatchThreadgroups(grid, threadsPerThreadgroup: tg)
                cur = other
                swap(&other, &spare)     // `refined` is never overwritten: the colour step needs it
            }
        }
        if settings.choke != 0 { pass(settings.choke > 0 ? 0 : 1, abs(settings.choke)) }
        if settings.feather > 0 { pass(2, settings.feather) }
        enc.setComputePipelineState(compose)
        enc.setTexture(luma, index: 0); enc.setTexture(out, index: 1); enc.setTexture(chroma ?? luma, index: 2); enc.setTexture(cur, index: 3)
        enc.setTexture(raw, index: 4); enc.setTexture(refined, index: 5)
        enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.setBytes(&kp, length: MemoryLayout<ChromaKeyParams>.stride, index: 1)
        enc.dispatchThreadgroups(grid, threadsPerThreadgroup: tg)
    }

    private func tempTextures(_ w: Int, _ h: Int) -> [MTLTexture]? {
        let key = w << 16 | h
        if let t = temps[key] { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        let t = (0..<4).compactMap { _ in device.makeTexture(descriptor: d) }
        guard t.count == 4 else { return nil }
        if temps.count > 4 { temps.removeAll() }
        temps[key] = t
        return t
    }
}

/// Picking the key colour from a frame: Auto (the screen) and the eyedropper (one point).
enum ChromaKeyPick {
    /// RGB 0…1 of one pixel of a BGRA, NV12 (video / full range) or UYVY / YUY2 (capture cards) frame, BT.709.
    /// Caller locks the buffer. shortcut: 10-bit formats return nil (no pick), add them when a source delivers them.
    static func rgb(_ pb: CVPixelBuffer, _ x: Int, _ y: Int) -> SIMD3<Float>? {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        let f = CVPixelBufferGetPixelFormatType(pb)
        var Y: Float, u: Float, v: Float, full = false
        if f == kCVPixelFormatType_32BGRA {
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pb) + x * 4).assumingMemoryBound(to: UInt8.self)
            return SIMD3(Float(p[2]), Float(p[1]), Float(p[0])) / 255
        } else if f == kCVPixelFormatType_422YpCbCr8 || f == kCVPixelFormatType_422YpCbCr8_yuvs {
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pb) + (x / 2) * 4).assumingMemoryBound(to: UInt8.self)
            if f == kCVPixelFormatType_422YpCbCr8 { u = Float(p[0]); Y = Float(p[x % 2 == 0 ? 1 : 3]); v = Float(p[2]) }   // U Y0 V Y1
            else { Y = Float(p[x % 2 == 0 ? 0 : 2]); u = Float(p[1]); v = Float(p[3]) }                                    // Y0 U Y1 V
            Y /= 255; u /= 255; v /= 255
        } else {
            guard CVPixelBufferGetPlaneCount(pb) == 2, f != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                  let yb = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let cb = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else { return nil }
            full = f == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            Y = Float(yb.advanced(by: y * CVPixelBufferGetBytesPerRowOfPlane(pb, 0) + x).assumingMemoryBound(to: UInt8.self).pointee) / 255
            let c = cb.advanced(by: (y / 2) * CVPixelBufferGetBytesPerRowOfPlane(pb, 1) + (x / 2) * 2).assumingMemoryBound(to: UInt8.self)
            u = Float(c[0]) / 255; v = Float(c[1]) / 255
        }
        if full { u -= 0.5; v -= 0.5 } else { Y = (Y - 16 / 255) * 255 / 219; u = (u - 128 / 255) * 255 / 224; v = (v - 128 / 255) * 255 / 224 }
        let rgb = SIMD3(Y + 1.5748 * v, Y - 0.1873 * u - 0.4681 * v, Y + 1.8556 * u)
        return simd_clamp(rgb, SIMD3(repeating: 0), SIMD3(repeating: 1))
    }

    static func hex(_ c: SIMD3<Float>) -> String {
        String(format: "#%02X%02X%02X", Int((c.x * 255).rounded()), Int((c.y * 255).rounded()), Int((c.z * 255).rounded()))
    }

    /// Mean colour of a (2r+1)² square around a source point (0…1).
    static func color(_ pb: CVPixelBuffer, at uv: CGPoint, radius: Int = 4) -> SIMD3<Float>? {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let cx = Int(uv.x * CGFloat(CVPixelBufferGetWidth(pb))), cy = Int(uv.y * CGFloat(CVPixelBufferGetHeight(pb)))
        var sum = SIMD3<Float>(repeating: 0), n: Float = 0
        for y in cy - radius...cy + radius { for x in cx - radius...cx + radius { if let c = rgb(pb, x, y) { sum += c; n += 1 } } }
        return n > 0 ? sum / n : nil
    }

    /// The screen colour: on a grid over the frame, the pixels that clearly lean to green (or blue); of those, the
    /// weakly coloured end (10–30 % by how strongly they lean). The matte counts everything at least as coloured as
    /// the key as fully screen, so an unevenly lit screen (paler near a lamp) still keys out everywhere.
    static func auto(_ pb: CVPixelBuffer, blue: Bool = false) -> SIMD3<Float>? {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        var hits: [SIMD3<Float>] = []
        for gy in 0..<36 { for gx in 0..<64 {
            guard let c = rgb(pb, (gx * 2 + 1) * w / 128, (gy * 2 + 1) * h / 72) else { continue }
            let p = blue ? c.z : c.y, o = blue ? max(c.x, c.y) : max(c.x, c.z)
            if p > 0.1, (p - o) / p > 0.08 { hits.append(c) }
        }}
        guard hits.count >= 20 else { return nil }      // too little screen in the picture
        func lean(_ c: SIMD3<Float>) -> Float { blue ? (c.z - max(c.x, c.y)) / c.z : (c.y - max(c.x, c.z)) / c.y }
        hits.sort { lean($0) < lean($1) }
        let mid = hits[hits.count / 10..<max(hits.count / 10 + 1, hits.count * 3 / 10)]
        return mid.reduce(SIMD3<Float>(repeating: 0), +) / Float(mid.count)
    }

    /// The source point (0…1) under a point of a monitor showing the input with its placement — the same maths
    /// as sampleLayer (zoom / pan / fit / mirror). nil = outside the picture.
    static func sourceUV(view uv: CGPoint, zoomX: Float, zoomY: Float, panX: Float, panY: Float, fitMode: Int, mirror: Bool,
                         srcW: CGFloat, srcH: CGFloat, viewW: CGFloat, viewH: CGFloat) -> CGPoint? {
        let zx = max(CGFloat(zoomX), 0.01), zy = max(CGFloat(zoomY), 0.01)
        let px = (uv.x - 0.5 - CGFloat(panX) * 0.5) / zx + 0.5
        let py = (uv.y - 0.5 + CGFloat(panY) * 0.5) / zy + 0.5
        let sa = srcW / max(srcH, 1), da = viewW / max(viewH, 1)
        var sx: CGFloat = 1, sy: CGFloat = 1                     // stretch (2)
        if fitMode == 0 { if sa > da { sy = da / sa } else { sx = sa / da } }
        if fitMode == 1 { if sa > da { sx = sa / da } else { sy = da / sa } }
        var s = CGPoint(x: (px - (1 - sx) / 2) / sx, y: (py - (1 - sy) / 2) / sy)
        guard s.x >= 0, s.y >= 0, s.x <= 1, s.y <= 1 else { return nil }
        if mirror { s.x = 1 - s.x }
        return s
    }
}

/// The Input Settings preview keys on its own (display thread): it shows the advanced key of the look being
/// edited, also for an input that isn't on air (the render loop only keys inputs it draws, with the on-air look).
final class ChromaKeyPreview {
    static let shared = ChromaKeyPreview()
    private let ctx = MetalContext.shared
    private lazy var pass = ChromaKeyPass(device: ctx.device, library: ctx.library)
    private let queue: MTLCommandQueue?
    private var cache: CVMetalTextureCache?
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private var last: (src: CVPixelBuffer, settings: ChromaKeySettings, out: CVPixelBuffer)?

    private init() {
        queue = ctx.device.makeCommandQueue()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, ctx.device, nil, &cache)
    }

    /// Keyed, premultiplied BGRA copy of `src`; nil when it can't (the preview then shows the plain frame).
    func key(_ src: CVPixelBuffer, premultiplied: Bool, settings: ChromaKeySettings) -> CVPixelBuffer? {
        if let l = last, l.src === src, l.settings == settings { return l.out }
        guard let pass, let cache, let queue, let tex = MetalContext.sourceTextures(for: src, cache: cache) else { return nil }
        let w = tex.width, h = tex.height
        if pool == nil || poolSize != (w, h) { pool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 3); poolSize = (w, h) }
        guard let pool, let out = PixelBufferFactory.makeBuffer(pool: pool), let outTex = ctx.writableTexture(for: out),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return nil }
        var lp = LayerParams()
        lp.has = 1; lp.yuv = tex.yuv; lp.premul = premultiplied ? 1 : 0
        lp.srcW = Float(w); lp.srcH = Float(h)
        pass.encode(enc, luma: tex.luma, chroma: tex.chroma, layer: lp, out: outTex, settings: settings)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        _ = tex.keep
        last = (src, settings, out)
        return out
    }
}
