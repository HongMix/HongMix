import Foundation
import Metal
import CoreVideo
import QuartzCore
import IOSurface
import CoreGraphics
import CoreText

/// Must match `LayerParams` in Mixer.metal (6 Int32, 22 Float, keyOn Int32 + 6 Float, yuv Int32 — same order; showMatte last).
struct LayerParams {
    var has: Int32 = 0
    var premul: Int32 = 0
    var mirror: Int32 = 0
    var deinterlace: Int32 = 0
    var sharpen: Int32 = 0
    var hasCC: Int32 = 0
    var srcW: Float = 1
    var srcH: Float = 1
    var zoom: Float = 1
    var panX: Float = 0
    var panY: Float = 0
    var cropL: Float = 0
    var cropT: Float = 0
    var cropR: Float = 0
    var cropB: Float = 0
    var alpha: Float = 1
    var mixAlpha: Float = 1
    var gainR: Float = 1
    var gainG: Float = 1
    var gainB: Float = 1
    var gammaR: Float = 1
    var gammaG: Float = 1
    var gammaB: Float = 1
    var liftR: Float = 0
    var liftG: Float = 0
    var liftB: Float = 0
    var saturation: Float = 1
    var hue: Float = 0
    var keyOn: Int32 = 0
    var keyR: Float = 0
    var keyG: Float = 0.69
    var keyB: Float = 0.25
    var keyTol: Float = 0.12
    var keySoft: Float = 0.08
    var keySpill: Float = 0.5
    var yuv: Int32 = 0      // 0 BGRA, 1 NV12 709 video, 2 NV12 601 video, 3 709 full, 4 601 full
    var zoomX: Float = 1
    var zoomY: Float = 1
    var fitMode: Int32 = 0  // 0 fit, 1 fill, 2 stretch
    var exposure: Float = 0
    var contrast: Float = 0
    var highlights: Float = 0
    var shadows: Float = 0
    var blacks: Float = 0
    var temperature: Float = 0
    var tint: Float = 0
    var showMatte: Int32 = 0    // monitor only: the alpha as black / white
}
/// Must match `MixParams` in Mixer.metal.
struct MixParams {
    var t: Float = 0
    var transition: Int32 = 0
    var ftb: Float = 0
    var outW: Float = 0
    var outH: Float = 0
    var alphaOut: Int32 = 0
    var masterFtb: Float = 0
}

/// Must match `AlphaKeyParams` in Mixer.metal.
struct AlphaKeyParams {
    var mode: Int32 = 0
    var keyAlpha: Int32 = 0
    var invert: Int32 = 0
    var shaped: Int32 = 1
    var clipLow: Float = 0
    var clipHigh: Float = 1
}

/// Must match `TileParams` in Mixer.metal.
struct TileParams {
    var x: Float = 0
    var y: Float = 0
    var w: Float = 0
    var h: Float = 0
    var borderR: Float = 0
    var borderG: Float = 0
    var borderB: Float = 0
    var border: Float = 0
}

/// Must match `ComposeParams` in Mixer.metal.
struct ComposeParams {
    var w: Float = 0
    var h: Float = 0
    var border: Float = 0
    var borderR: Float = 1
    var borderG: Float = 1
    var borderB: Float = 1
    /// size of the drawn (bounding) area in pixels — larger than w × h when the layer is rotated
    var bw: Float = 0
    var bh: Float = 0
    var cosA: Float = 1
    var sinA: Float = 0
    var radius: Float = 0
}

/// One layer of an input composition (pixels, top-left origin).
struct ComposeLayer {
    /// Same source frame (identity — the buffer is retained, so it can't be recycled meanwhile) and same
    /// parameters: drawing it again would give the same pixels.
    func same(as o: ComposeLayer) -> Bool {
        guard buffer === o.buffer, rect == o.rect, border == o.border, rotation == o.rotation, radius == o.radius,
              borderColor == o.borderColor else { return false }
        return withUnsafeBytes(of: params) { a in withUnsafeBytes(of: o.params) { b in a.elementsEqual(b) } }
    }

    var buffer: CVPixelBuffer?
    var params: LayerParams
    var rect: CGRect
    var border: Float = 0
    var borderColor: (Float, Float, Float) = (1, 1, 1)
    /// radians, clockwise around the rect centre
    var rotation: Float = 0
    /// rounded corners, px
    var radius: Float = 0
}

/// One source for the program mixer (layer slots: 0 A, 1 B, 2-9 overlays, 10 stinger, 11-12 Master Overlays).
struct LayerInput {
    var buffer: CVPixelBuffer?
    var params: LayerParams
    static let empty = LayerInput(buffer: nil, params: LayerParams())
}

/// One rectangle of a bus / MultiView frame.
struct TileSpec {
    var buffer: CVPixelBuffer?
    var params: LayerParams
    var rect: CGRect                    // pixels, top-left origin
    var borderColor: (Float, Float, Float) = (0, 0, 0)
    var borderWidth: Float = 0
    var label: String? = nil
    /// Draw the label in a strip under `rect` (MultiView "labels below") instead of on the picture
    var labelBelow = false
    /// Label bar centred at the bottom of the picture (MultiView option) instead of on its bottom-left corner
    var labelCentered = false
    /// A Remote Guest whose sound stays open: "● LIVE" in red after the label (a flag, so a guest named
    /// "Bob · LIVE" can't fake it)
    var labelLive = false
}

/// Shared Metal objects (device, library, texture cache).
final class MetalContext {
    static let shared = MetalContext()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let textureCache: CVMetalTextureCache

    private init() {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue(),
              let lib = MetalContext.loadLibrary(dev) else {
            fatalError(L("Metal을 초기화할 수 없습니다"))
        }
        device = dev
        queue = q
        library = lib
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &cache)
        guard let c = cache else { fatalError(L("CVMetalTextureCache 생성 실패")) }
        textureCache = c
    }

    /// Xcode builds ship a precompiled default.metallib; command-line builds ship Mixer.metal and compile it at launch.
    private static func loadLibrary(_ dev: MTLDevice) -> MTLLibrary? {
        if let lib = dev.makeDefaultLibrary(), lib.functionNames.contains("mixKernel") { return lib }
        guard let url = Bundle.main.url(forResource: "Mixer", withExtension: "metal"),
              let src = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        do {
            return try dev.makeLibrary(source: src, options: nil)
        } catch {
            NSLog("Mixer.metal compile error: \(error)")
            return nil
        }
    }

    /// Read-only texture view of a BGRA pixel buffer. Keep the returned CVMetalTexture alive until the GPU is done.
    func texture(for pb: CVPixelBuffer) -> (MTLTexture, CVMetalTexture)? {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        var cvTex: CVMetalTexture?
        let r = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, textureCache, pb, nil,
                                                          .bgra8Unorm, w, h, 0, &cvTex)
        guard r == kCVReturnSuccess, let cv = cvTex, let tex = CVMetalTextureGetTexture(cv) else { return nil }
        return (tex, cv)
    }

    /// Textures for one source frame: BGRA → one texture; NV12 (decoder output) → luma + CbCr planes
    /// sampled and converted in the shader. `keep` must stay alive until the GPU is done.
    struct SourceTextures {
        let luma: MTLTexture
        let chroma: MTLTexture?
        let yuv: Int32
        let keep: [CVMetalTexture]
        var width: Int { luma.width }
        var height: Int { luma.height }
    }

    static func sourceTextures(for pb: CVPixelBuffer, cache: CVMetalTextureCache) -> SourceTextures? {
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        func tex(_ plane: Int, _ pf: MTLPixelFormat, _ pw: Int, _ ph: Int) -> (MTLTexture, CVMetalTexture)? {
            var cv: CVMetalTexture?
            let r = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, pf, pw, ph, plane, &cv)
            guard r == kCVReturnSuccess, let c = cv, let t = CVMetalTextureGetTexture(c) else { return nil }
            return (t, c)
        }
        switch fmt {
        case kCVPixelFormatType_32BGRA:
            guard let t = tex(0, .bgra8Unorm, w, h) else { return nil }
            return SourceTextures(luma: t.0, chroma: nil, yuv: 0, keep: [t.1])
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange:
            // 2.9.6: 4:2:2 bi-planar (NDI received as UYVY) is the same two planes with a full-height CbCr plane;
            // the shader samples both with normalized coordinates, so it needs nothing else
            guard let y = tex(0, .r8Unorm, w, h),
                  let c = tex(1, .rg8Unorm, CVPixelBufferGetWidthOfPlane(pb, 1), CVPixelBufferGetHeightOfPlane(pb, 1)) else {
                return nil
            }
            let full = fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || fmt == kCVPixelFormatType_422YpCbCr8BiPlanarFullRange
            var is601 = h < 720
            if let m = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, nil) as? String {
                is601 = m == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) ||
                    m == (kCVImageBufferYCbCrMatrix_SMPTE_240M_1995 as String)
            }
            let code: Int32 = full ? (is601 ? 4 : 3) : (is601 ? 2 : 1)
            return SourceTextures(luma: y.0, chroma: c.0, yuv: code, keep: [y.1, c.1])
        default:
            return nil
        }
    }

    /// Writable texture aliasing an IOSurface-backed pixel buffer.
    func writableTexture(for pb: CVPixelBuffer) -> MTLTexture? {
        guard let surfRef = CVPixelBufferGetIOSurface(pb) else { return nil }
        let surface = surfRef.takeUnretainedValue()
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                            width: CVPixelBufferGetWidth(pb),
                                                            height: CVPixelBufferGetHeight(pb),
                                                            mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        return device.makeTexture(descriptor: desc, iosurface: surface, plane: 0)
    }
}

/// 3.0.7: keeps a few buffers of the mixer's pool ready. When recordings start, more buffers are held at once (8 → 20-44 at 1080p
/// with Replay), and the render thread drew into ones made in that very moment. The GPU maps such memory on first use, and next to
/// encoders that are just starting this took up to 32 ms: Program lost up to 6 pictures. Here new buffers are made and drawn into once
/// on a queue of their own; the render thread then finds them in the pool.
private final class SpareBuffers {
    private let pool: CVPixelBufferPool, ctx = MetalContext.shared, gpu: MTLCommandQueue
    private let q = DispatchQueue(label: "HongMix.spares", qos: .userInitiated)
    private let lock = NSLock()
    private var ready: [IOSurfaceID: MTLTexture] = [:]      // lock; textures the render thread has not taken yet
    private var busy = false                                // lock
    private var known: [IOSurfaceID: (tex: MTLTexture, at: CFTimeInterval)] = [:]     // q
    private let count: Int
    private var frame = 0                                   // render thread

    init?(pool: CVPixelBufferPool, bytes: Int) {
        guard let g = ctx.device.makeCommandQueue() else { return nil }
        g.label = "HongMix.spares"; gpu = g; self.pool = pool
        // at most 1/64 of the Mac's memory: 6 buffers at 1080p, fewer for large formats on small Macs
        count = max(2, min(6, Int(ProcessInfo.processInfo.physicalMemory / 64) / max(1, bytes)))
        fill()
    }

    /// Render thread, for every buffer drawn into: the texture made here, if there is one.
    func texture(_ id: IOSurfaceID, _ surf: IOSurfaceRef) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        guard let t = ready.removeValue(forKey: id), t.iosurface === surf else { return nil }
        return t
    }

    /// Render thread, once per buffer: looks after the spares every few buffers, at once when one was `new`.
    func used(new: Bool) {
        frame &+= 1
        guard new || frame % 8 == 0 else { return }
        lock.lock(); let go = !busy; if go { busy = true }; lock.unlock()
        if go { q.async { [weak self] in self?.fill() } }
    }

    private func fill() {
        var fresh: [(CVPixelBuffer, MTLTexture)] = [], held: [CVPixelBuffer] = []
        let now = CACurrentMediaTime()
        for _ in 0..<count {
            guard let pb = PixelBufferFactory.makeBuffer(pool: pool), let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { break }
            held.append(pb)
            let id = IOSurfaceGetID(surf)
            if let k = known[id], k.tex.iosurface === surf { known[id]!.at = now; continue }
            guard let t = ctx.writableTexture(for: pb) else { continue }
            known[id] = (t, now); fresh.append((pb, t))
        }
        held.removeAll()       // the ones already prepared go back at once: the render thread may want one now
        if !fresh.isEmpty, let cmd = gpu.makeCommandBuffer() {
            for (_, t) in fresh {
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = t
                rp.colorAttachments[0].loadAction = .clear
                rp.colorAttachments[0].storeAction = .store
                cmd.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
            }
            cmd.commit(); cmd.waitUntilCompleted()
        }
        // a texture keeps its buffer's memory: only those of buffers still seen among the spares lately
        known = known.filter { now - $0.value.at < 1 }
        lock.lock()
        for (_, t) in fresh { if let s = t.iosurface { ready[IOSurfaceGetID(s)] = t } }
        ready = ready.filter { known[$0.key] != nil }
        busy = false
        lock.unlock()
        withExtendedLifetime(fresh) {}
    }
}

/// GPU compositor: program mix (A/B transition, 8 overlays, FTB, stinger) and tile renders for
/// auxiliary buses and MultiView.
final class MetalMixer {
    static let layerCount = 13

    let format: VideoFormat
    private let ctx = MetalContext.shared
    private let mixPipeline: MTLComputePipelineState
    private let tilePipeline: MTLComputePipelineState
    private var composePipeline: MTLRenderPipelineState?
    private let pool: CVPixelBufferPool
    private let spares: SpareBuffers?
    private let dummy: MTLTexture
    /// Own command queue: the mix never waits behind the UI monitors' draw calls.
    private let queue: MTLCommandQueue
    private let readCache: CVMetalTextureCache
    /// 2.9.5: every command buffer of this mixer waits (on the GPU) for the one before it. A pass reads an earlier
    /// pass's output through a different MTLTexture over the same IOSurface, which Metal's hazard tracking does
    /// not see; with deferred waits the CPU no longer orders them, so the GPU must.
    private let gpuOrder: MTLEvent
    private var gpuOrderValue: UInt64 = 0
    /// Writable textures for the pool's IOSurfaces (the pool recycles a handful of surfaces,
    /// so we build each MTLTexture once instead of every frame).
    /// Output texture per pool buffer, with the flush round it was last used in (render thread only).
    private var outTextures: [IOSurfaceID: (tex: MTLTexture, used: CFTimeInterval, bytes: Int)] = [:]
    /// A texture used lately belongs to a buffer that is alive anyway: dropping it saves nothing, and it would be made again for the
    /// next frame. Only older ones can hold memory on their own: gone after 2 s, earlier when they hold over 1/32 of the Mac's memory.
    private static let textureMemory = Int(ProcessInfo.processInfo.physicalMemory / 32)
    private static let textureAge = 2.0, textureBusy = 0.25
    /// Letting go of a texture costs a kernel call each: 65 at once held up Program for 12-20 ms while a blocked
    /// disk kept many buffers in use. They are let go here instead, never on the render thread.
    private static let textureRelease = DispatchQueue(label: "HongMix.textures", qos: .utility)
    private func letGo(_ old: [MTLTexture]) {
        guard !old.isEmpty else { return }
        Self.textureRelease.asyncAfter(deadline: .now() + 0.1) { withExtendedLifetime(old) {} }      // later, so that the last reference is this one
    }
    private func trimTextures(_ now: CFTimeInterval) {
        var old: [MTLTexture] = [], idle: [(id: IOSurfaceID, used: CFTimeInterval, bytes: Int)] = []
        for (k, e) in outTextures where now - e.used > Self.textureBusy { idle.append((k, e.used, e.bytes)) }
        var held = idle.reduce(0) { $0 + $1.bytes }
        guard held > Self.textureMemory || idle.contains(where: { now - $0.used > Self.textureAge }) else { return }
        for e in idle.sorted(by: { $0.used < $1.used }) {
            guard now - e.used > Self.textureAge || held > Self.textureMemory else { break }
            if let gone = outTextures.removeValue(forKey: e.id) { old.append(gone.tex) }
            held -= e.bytes
        }
        letGo(old)
    }

    init?(format: VideoFormat) {
        self.format = format
        guard let fn = ctx.library.makeFunction(name: "mixKernel"),
              let tfn = ctx.library.makeFunction(name: "tileKernel"),
              let pso = try? ctx.device.makeComputePipelineState(function: fn),
              let tpso = try? ctx.device.makeComputePipelineState(function: tfn),
              let pool = PixelBufferFactory.makePool(width: format.width, height: format.height, minimumCount: 12) else {
            return nil
        }
        guard let q = ctx.device.makeCommandQueue() else { return nil }
        q.label = "HongMix.mixer"
        queue = q
        guard let ev = ctx.device.makeEvent() else { return nil }
        gpuOrder = ev
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, ctx.device, nil, &cache)
        guard let rc = cache else { return nil }
        readCache = rc
        mixPipeline = pso
        tilePipeline = tpso
        self.pool = pool
        spares = SpareBuffers(pool: pool, bytes: format.width * format.height * 4)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2, height: 2, mipmapped: false)
        d.usage = [.shaderRead]
        guard let tex = ctx.device.makeTexture(descriptor: d) else { return nil }
        let zeros = [UInt8](repeating: 0, count: 16)
        zeros.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: 8)
        }
        dummy = tex
        let rd = MTLRenderPipelineDescriptor()
        rd.vertexFunction = ctx.library.makeFunction(name: "displayVertex")
        rd.fragmentFunction = ctx.library.makeFunction(name: "composeFragment")
        let ca = rd.colorAttachments[0]!
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add; ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one; ca.sourceAlphaBlendFactor = .one
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha; ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        composePipeline = try? ctx.device.makeRenderPipelineState(descriptor: rd)
    }

    /// Input with layers → one premultiplied BGRA frame (transparent where nothing is drawn).
    func compose(_ layers: [ComposeLayer]) -> CVPixelBuffer? { compose(batch: [layers]).first ?? nil }

    /// Several compositions in one command buffer — the render thread waits for the GPU once per frame
    /// instead of once per input with layers.
    func compose(batch: [[ComposeLayer]]) -> [CVPixelBuffer?] {
        guard !batch.isEmpty, let cmd = orderedCommand() else { return batch.map { _ in nil } }
        var keep: [CVMetalTexture] = []
        let outs = batch.map { encodeCompose($0, cmd, &keep) }
        submit(cmd, keep: keep)
        return outs
    }

    private func encodeCompose(_ layers: [ComposeLayer], _ cmd: MTLCommandBuffer, _ keep: inout [CVMetalTexture]) -> CVPixelBuffer? {
        guard let pso = composePipeline, let out = PixelBufferFactory.makeBuffer(pool: pool),
              let outTex = outputTexture(out) else { return nil }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = outTex
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        enc.setRenderPipelineState(pso)
        let W = Double(format.width), H = Double(format.height)
        for l in layers {
            guard let pb = l.buffer, let src = inputTexture(pb) else { continue }
            let rr = l.rect.integral
            guard rr.width >= 1, rr.height >= 1 else { continue }
            // rotated layer: draw its bounding box, the shader rotates back and cuts the corners
            let ca = cos(l.rotation), sa = sin(l.rotation)
            let bw = abs(rr.width * CGFloat(ca)) + abs(rr.height * CGFloat(sa))
            let bh = abs(rr.width * CGFloat(sa)) + abs(rr.height * CGFloat(ca))
            let r = l.rotation == 0 ? rr : CGRect(x: rr.midX - bw / 2, y: rr.midY - bh / 2, width: bw, height: bh)
            let x0 = max(0, r.minX.rounded(.down)), y0 = max(0, r.minY.rounded(.down))
            let x1 = min(W, r.maxX.rounded(.up)), y1 = min(H, r.maxY.rounded(.up))
            guard x1 > x0, y1 > y0 else { continue }
            keep.append(contentsOf: src.keep)
            var lp = l.params
            lp.has = 1; lp.yuv = src.yuv
            lp.srcW = Float(src.width); lp.srcH = Float(src.height)
            var cp = ComposeParams(w: Float(rr.width), h: Float(rr.height), border: l.border,
                                   borderR: l.borderColor.0, borderG: l.borderColor.1, borderB: l.borderColor.2,
                                   bw: Float(r.width), bh: Float(r.height), cosA: ca, sinA: sa, radius: l.radius)
            enc.setViewport(MTLViewport(originX: r.minX, originY: r.minY, width: r.width, height: r.height, znear: 0, zfar: 1))
            enc.setScissorRect(MTLScissorRect(x: Int(x0), y: Int(y0), width: Int(x1 - x0), height: Int(y1 - y0)))
            enc.setFragmentTexture(src.luma, index: 0)
            enc.setFragmentTexture(src.chroma ?? dummy, index: 1)
            enc.setFragmentBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
            enc.setFragmentBytes(&cp, length: MemoryLayout<ComposeParams>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
        return out
    }

    // MARK: 3D LUT pre-pass (inputs with a .cube LUT)

    private lazy var lutPipeline: MTLComputePipelineState? = {
        guard let fn = ctx.library.makeFunction(name: "lutKernel") else { return nil }
        return try? ctx.device.makeComputePipelineState(function: fn)
    }()
    private var lutPools: [Int: CVPixelBufferPool] = [:]

    /// Source frame through a LUT → premultiplied BGRA frame of the same size.
    func applyLUT(_ pb: CVPixelBuffer, lut: CubeLUT, strength: Float, premultiplied: Bool) -> CVPixelBuffer? {
        guard let pso = lutPipeline, let src = inputTexture(pb) else { return nil }
        let w = src.width, h = src.height
        let key = w << 16 | h
        if lutPools[key] == nil {
            if lutPools.count > 8 { lutPools.removeAll() }
            lutPools[key] = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 4)
        }
        guard let pool = lutPools[key], let out = PixelBufferFactory.makeBuffer(pool: pool),
              let outTex = outputTexture(out), let cmd = orderedCommand(),
              let enc = cmd.makeComputeCommandEncoder() else { return nil }
        var lp = LayerParams()
        lp.has = 1; lp.yuv = src.yuv
        lp.srcW = Float(w); lp.srcH = Float(h)
        var up = LutParams(strength: strength, size: Float(lut.size), premul: premultiplied ? 1 : 0,
                           dminR: lut.domainMin.x, dminG: lut.domainMin.y, dminB: lut.domainMin.z,
                           dmaxR: lut.domainMax.x, dmaxG: lut.domainMax.y, dmaxB: lut.domainMax.z)
        enc.setComputePipelineState(pso)
        enc.setTexture(src.luma, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setTexture(src.chroma ?? dummy, index: 2)
        enc.setTexture(lut.texture, index: 3)
        enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.setBytes(&up, length: MemoryLayout<LutParams>.stride, index: 1)
        let tg = threadgroup(pso)
        enc.dispatchThreadgroups(MTLSize(width: (w + tg.width - 1) / tg.width, height: (h + tg.height - 1) / tg.height, depth: 1),
                                 threadsPerThreadgroup: tg)
        enc.endEncoding()
        submit(cmd, keep: src.keep)
        return out
    }

    // MARK: Alpha / Fill & Key pre-pass

    private lazy var alphaKeyPipeline: MTLComputePipelineState? = {
        guard let fn = ctx.library.makeFunction(name: "alphaKeyKernel") else { return nil }
        return try? ctx.device.makeComputePipelineState(function: fn)
    }()

    /// Fill (+ optional key frame) → premultiplied BGRA frame the size of the fill.
    func applyAlphaKey(fill: CVPixelBuffer, fillPremultiplied: Bool, key: CVPixelBuffer?, keyPremultiplied: Bool,
                       params: AlphaKeyParams) -> CVPixelBuffer? {
        guard let pso = alphaKeyPipeline, let src = inputTexture(fill) else { return nil }
        let w = src.width, h = src.height
        let poolKey = w << 16 | h
        if lutPools[poolKey] == nil {
            if lutPools.count > 8 { lutPools.removeAll() }
            lutPools[poolKey] = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 4)
        }
        guard let pool = lutPools[poolKey], let out = PixelBufferFactory.makeBuffer(pool: pool),
              let outTex = outputTexture(out), let cmd = orderedCommand(),
              let enc = cmd.makeComputeCommandEncoder() else { return nil }
        var lf = LayerParams()
        lf.has = 1; lf.yuv = src.yuv; lf.premul = fillPremultiplied ? 1 : 0
        lf.srcW = Float(w); lf.srcH = Float(h)
        var lk = LayerParams()
        let k = key.flatMap { inputTexture($0) }
        if let k = k {
            lk.has = 1; lk.yuv = k.yuv; lk.premul = keyPremultiplied ? 1 : 0
            lk.srcW = Float(k.width); lk.srcH = Float(k.height)
        }
        var kp = params
        enc.setComputePipelineState(pso)
        enc.setTexture(src.luma, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setTexture(src.chroma ?? dummy, index: 2)
        enc.setTexture(k?.luma ?? dummy, index: 3)
        enc.setTexture(k?.chroma ?? dummy, index: 4)
        enc.setBytes(&lf, length: MemoryLayout<LayerParams>.stride, index: 0)
        enc.setBytes(&lk, length: MemoryLayout<LayerParams>.stride, index: 1)
        enc.setBytes(&kp, length: MemoryLayout<AlphaKeyParams>.stride, index: 2)
        let tg = threadgroup(pso)
        enc.dispatchThreadgroups(MTLSize(width: (w + tg.width - 1) / tg.width, height: (h + tg.height - 1) / tg.height, depth: 1),
                                 threadsPerThreadgroup: tg)
        enc.endEncoding()
        submit(cmd, keep: src.keep + (k?.keep ?? []))
        return out
    }

    // MARK: Advanced chroma key pre-pass

    private lazy var chromaKeyPass = ChromaKeyPass(device: ctx.device, library: ctx.library)

    /// Source → keyed, despilled, premultiplied BGRA frame the size of the source (ChromaKey.swift).
    /// Wait once for every advanced key committed this frame (`applyChromaKey(…, wait: false)`), and for every
    /// pass committed in deferred mode so far.
    func finishChromaKeys() {
        waitPending()
    }

    func applyChromaKey(_ srcBuf: CVPixelBuffer, premultiplied: Bool, settings: ChromaKeySettings, wait: Bool = true) -> CVPixelBuffer? {
        guard let pass = chromaKeyPass, let src = inputTexture(srcBuf) else { return nil }
        let w = src.width, h = src.height
        let poolKey = w << 16 | h
        if lutPools[poolKey] == nil {
            if lutPools.count > 8 { lutPools.removeAll() }
            lutPools[poolKey] = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 4)
        }
        guard let pool = lutPools[poolKey], let out = PixelBufferFactory.makeBuffer(pool: pool),
              let outTex = outputTexture(out), let cmd = orderedCommand(),
              let enc = cmd.makeComputeCommandEncoder() else { return nil }
        var lp = LayerParams()
        lp.has = 1; lp.yuv = src.yuv; lp.premul = premultiplied ? 1 : 0
        lp.srcW = Float(w); lp.srcH = Float(h)
        pass.encode(enc, luma: src.luma, chroma: src.chroma, layer: lp, out: outTex, settings: settings)
        enc.endEncoding()
        // the engine keys several inputs in a row: one wait at the end (finishChromaKeys) instead of one per input,
        // so the GPU runs them back to back (4 keyed 4K inputs: 27 ms render ticks with a wait per input)
        submit(cmd, keep: src.keep, wait: wait && !deferWaits)
        return out
    }

    // MARK: GPU waits (B-1)

    /// Deferred mode (render thread; off by default = every public call blocks until its GPU work is done, as
    /// before). Between `beginDeferredWaits()` and `endDeferredWaits()` passes are committed without a CPU wait,
    /// in order on this mixer's one queue (Metal's hazard tracking orders a pass that reads an earlier pass's
    /// output after it), and `endDeferredWaits()` waits once for all of them. Only for stretches whose results
    /// are read by later passes of this mixer alone — nothing on the CPU, another queue or another thread may
    /// see a frame returned in deferred mode before `endDeferredWaits()` (or `finishChromaKeys()`) returns.
    private(set) var deferWaits = false
    /// Committed command buffers nobody has waited for yet (render thread).
    private var pending: [MTLCommandBuffer] = []

    func beginDeferredWaits() { deferWaits = true }

    /// Ends deferred mode and waits once for everything committed since it began. Safe to call when not deferred.
    func endDeferredWaits() {
        deferWaits = false
        waitPending()
    }

    /// Waits for every committed, not yet waited-for command buffer. On one queue they finish in order, so the
    /// first wait takes the time and the rest return at once; each is still checked, never assumed.
    private func waitPending() {
        guard !pending.isEmpty else { return }
        for c in pending { waitNoted(c) }
        pending.removeAll(keepingCapacity: true)
    }

    /// Commits `cmd`. `wait` (default: not in deferred mode) blocks until it and everything before it is done;
    /// otherwise it joins `pending`. `keep` (the CVMetalTextures the GPU reads) stays alive until the GPU is done.
    /// A command buffer that starts only after every earlier one of this mixer has finished (see `gpuOrder`).
    private func orderedCommand() -> MTLCommandBuffer? {
        guard let c = queue.makeCommandBuffer() else { return nil }
        // 2.9.5: only with one GPU wait per tick. With the 2.9.4 waits (the default) the CPU waits after every
        // pass, which already orders them: no event, exactly the 2.9.4 command stream.
        if !SwitcherEngine.legacyGPUWaits, gpuOrderValue > 0 { c.encodeWaitForEvent(gpuOrder, value: gpuOrderValue) }
        return c
    }

    /// 3.0.6: waits over 6 ms of this tick, in seconds: until the GPU began, its work, until this thread went on (render thread).
    var slowWaits: [(queue: Double, gpu: Double, wake: Double)] = []

    private var gpuErrors = 0

    private func waitNoted(_ c: MTLCommandBuffer) {
        let from = CACurrentMediaTime()
        c.waitUntilCompleted()
        let to = CACurrentMediaTime()
        if c.status == .error {     // 3.0.8: macOS may cancel GPU work ("Impacting Interactivity"); never seen in HongMix so far, so at least say so
            gpuErrors += 1
            if gpuErrors <= 20 { AppLog.error("GPU work cancelled (\(gpuErrors)): \(c.error?.localizedDescription ?? "unknown")") }
        }
        if to - from > 0.006, slowWaits.count < 8 { slowWaits.append((c.gpuStartTime - from, c.gpuEndTime - c.gpuStartTime, to - c.gpuEndTime)) }
    }

    private func submit(_ cmd: MTLCommandBuffer, keep: [CVMetalTexture], wait: Bool? = nil) {
        if !SwitcherEngine.legacyGPUWaits {
            gpuOrderValue &+= 1
            cmd.encodeSignalEvent(gpuOrder, value: gpuOrderValue)
        }
        let mustWait = wait ?? !deferWaits
        if !mustWait, !keep.isEmpty { cmd.addCompletedHandler { _ in withExtendedLifetime(keep) {} } }  // before commit
        cmd.commit()
        if mustWait {
            waitNoted(cmd)
            withExtendedLifetime(keep) {}
            waitPending()          // earlier ones are done by now (same queue): only empties the list
        } else {
            pending.append(cmd)
        }
    }

    private func outputTexture(_ pb: CVPixelBuffer) -> MTLTexture? {
        guard let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { return nil }
        let id = IOSurfaceGetID(surf)
        let now = CACurrentMediaTime()
        if let e = outTextures[id], e.tex.iosurface === surf { outTextures[id]!.used = now; spares?.used(new: false); return e.tex }
        spares?.used(new: true)
        guard let t = spares?.texture(id, surf) ?? ctx.writableTexture(for: pb) else { return nil }
        if let same = outTextures.updateValue((t, now, IOSurfaceGetAllocSize(surf)), forKey: id) { letGo([same.tex]) }
        trimTextures(now)
        return t
    }

    private func inputTexture(_ pb: CVPixelBuffer) -> MetalContext.SourceTextures? {
        MetalContext.sourceTextures(for: pb, cache: readCache)
    }

    private func threadgroup(_ pso: MTLComputePipelineState) -> MTLSize {
        let tw = pso.threadExecutionWidth
        return MTLSize(width: tw, height: max(1, pso.maxTotalThreadsPerThreadgroup / tw), depth: 1)
    }

    /// One program-style mix (an ME): layers plus transition position, effect and fades.
    struct MixJob {
        var layers: [LayerInput]
        var t: Float = 0
        var transition: Int32 = 0
        var ftb: Float = 0
        var masterFtb: Float = 0
        var alphaOut: Int32 = 0
        var under: LayerInput? = nil        // below A: see MEState.under
    }

    /// Program mix. `layers` must have `layerCount` entries. Blocks until the GPU is done (unless deferred).
    /// The one-ME path (ME 2 off) builds no job array: the same command stream as before ME 2.
    func render(layers: [LayerInput], t: Float, transition: Int32, ftb: Float, masterFtb: Float = 0, alphaOut: Int32 = 0, under: LayerInput? = nil) -> CVPixelBuffer? {
        guard let cmd = orderedCommand() else { return nil }
        var keep: [CVMetalTexture] = []
        let out = encodeMix(MixJob(layers: layers, t: t, transition: transition, ftb: ftb, masterFtb: masterFtb, alphaOut: alphaOut, under: under),
                            cmd, &keep)
        submit(cmd, keep: keep)
        return out
    }

    /// Two mixes (Program and ME 2) in one command buffer: the render thread waits for the GPU once.
    func render(_ a: MixJob, _ b: MixJob) -> (CVPixelBuffer?, CVPixelBuffer?) {
        guard let cmd = orderedCommand() else { return (nil, nil) }
        var keep: [CVMetalTexture] = []
        let outA = encodeMix(a, cmd, &keep)
        let outB = encodeMix(b, cmd, &keep)
        submit(cmd, keep: keep)
        return (outA, outB)
    }

    private func encodeMix(_ job: MixJob, _ cmd: MTLCommandBuffer, _ keep: inout [CVMetalTexture]) -> CVPixelBuffer? {
        guard let out = PixelBufferFactory.makeBuffer(pool: pool), let outTex = outputTexture(out),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }
        let layers = job.layers
        var params = [LayerParams](repeating: LayerParams(), count: MetalMixer.layerCount)
        enc.setComputePipelineState(mixPipeline)
        for i in 0..<MetalMixer.layerCount {
            var lp = i < layers.count ? layers[i].params : LayerParams()
            if i < layers.count, let pb = layers[i].buffer, let src = inputTexture(pb) {
                keep.append(contentsOf: src.keep)
                enc.setTexture(src.luma, index: i)
                enc.setTexture(src.chroma ?? dummy, index: MetalMixer.layerCount + 1 + i)
                lp.has = 1
                lp.yuv = src.yuv
                lp.srcW = Float(src.width)
                lp.srcH = Float(src.height)
            } else {
                enc.setTexture(dummy, index: i)
                enc.setTexture(dummy, index: MetalMixer.layerCount + 1 + i)
                lp.has = 0
            }
            params[i] = lp
        }
        enc.setTexture(outTex, index: MetalMixer.layerCount)
        let n = MetalMixer.layerCount, below = job.under.flatMap { u in u.buffer.flatMap { inputTexture($0) } }
        if let below, var lp = job.under?.params {
            keep.append(contentsOf: below.keep)
            lp.has = 1; lp.yuv = below.yuv
            lp.srcW = Float(below.width); lp.srcH = Float(below.height)
            params.append(lp)
        } else {
            params.append(LayerParams())
            params[n].has = 0
        }
        enc.setTexture(below?.luma ?? dummy, index: 2 * n + 1)
        enc.setTexture(below?.chroma ?? dummy, index: 2 * n + 2)
        var mp = MixParams(t: job.t, transition: job.transition, ftb: job.ftb,
                           outW: Float(format.width), outH: Float(format.height), alphaOut: job.alphaOut, masterFtb: job.masterFtb)
        enc.setBytes(&mp, length: MemoryLayout<MixParams>.stride, index: 0)
        params.withUnsafeBytes { raw in
            enc.setBytes(raw.baseAddress!, length: raw.count, index: 1)
        }
        enc.dispatchThreads(MTLSize(width: format.width, height: format.height, depth: 1),
                            threadsPerThreadgroup: threadgroup(mixPipeline))
        enc.endEncoding()
        return out
    }

    /// Renders tiles into a new frame (black background), labels included.
    /// `view`: the MultiView they belong to.
    func renderTiles(_ tiles: [TileSpec], view: UUID? = nil) -> CVPixelBuffer? { renderTiles(batch: [tiles], view: view).first ?? nil }

    /// Several tile frames in one command buffer: the render thread waits for the GPU once per batch
    /// instead of once per frame (MultiCorder ISO recordings).
    func renderTiles(batch: [[TileSpec]], view: UUID? = nil) -> [CVPixelBuffer?] {
        guard !batch.isEmpty, let cmd = orderedCommand() else { return batch.map { _ in nil } }
        var keep: [CVMetalTexture] = []
        var cpuLabels: [(CVPixelBuffer, [TileSpec])] = []
        let outs = batch.map { tiles -> CVPixelBuffer? in
            guard let out = encodeTiles(tiles, cmd, &keep) else { return nil }
            // labelImage skips tiles without a label: no filtered copy of the list per frame
            if tiles.contains(where: { $0.label != nil }), !encodeLabels(tiles, view, into: out, cmd) {
                cpuLabels.append((out, tiles.filter { $0.label != nil }))
            }
            return out
        }
        // labels drawn on the CPU need the tiles finished first: always wait then, deferred mode or not
        submit(cmd, keep: keep, wait: cpuLabels.isEmpty ? !deferWaits : true)
        for (out, labeled) in cpuLabels { drawLabels(labeled, into: out) }
        return outs
    }

    private func encodeTiles(_ tiles: [TileSpec], _ cmd: MTLCommandBuffer, _ keep: inout [CVMetalTexture]) -> CVPixelBuffer? {
        guard let out = PixelBufferFactory.makeBuffer(pool: pool), let outTex = outputTexture(out),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }
        enc.setComputePipelineState(tilePipeline)
        // full-frame black first (encoded on its own: no combined copy of the tile list per frame)
        let black = TileSpec(buffer: nil, params: LayerParams(),
                             rect: CGRect(x: 0, y: 0, width: format.width, height: format.height))
        for k in -1..<tiles.count {
            let tile = k < 0 ? black : tiles[k]
            var lp = tile.params
            if let pb = tile.buffer, let src = inputTexture(pb) {
                keep.append(contentsOf: src.keep)
                enc.setTexture(src.luma, index: 0)
                enc.setTexture(src.chroma ?? dummy, index: 2)
                lp.has = 1
                lp.yuv = src.yuv
                lp.srcW = Float(src.width)
                lp.srcH = Float(src.height)
            } else {
                enc.setTexture(dummy, index: 0)
                enc.setTexture(dummy, index: 2)
                lp.has = 0
            }
            enc.setTexture(outTex, index: 1)
            let r = tile.rect.integral
            var tp = TileParams(x: Float(r.minX), y: Float(r.minY), w: Float(r.width), h: Float(r.height),
                                borderR: tile.borderColor.0, borderG: tile.borderColor.1, borderB: tile.borderColor.2,
                                border: tile.borderWidth)
            enc.setBytes(&tp, length: MemoryLayout<TileParams>.stride, index: 0)
            enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 1)
            enc.dispatchThreads(MTLSize(width: max(1, Int(r.width)), height: max(1, Int(r.height)), depth: 1),
                                threadsPerThreadgroup: threadgroup(tilePipeline))
        }
        enc.endEncoding()
        return out
    }

    // MARK: MultiView labels

    /// A label drawn once (bar + text, premultiplied BGRA) and its place in the frame (top-left origin).
    private struct LabelImage {
        let texture: MTLTexture
        let x: Int, y: Int
    }
    /// Labels rarely change: each is drawn on the CPU once and then blended in on the GPU, in the same
    /// command buffer as the tiles (before, every MultiView frame locked its IOSurface and redrew every label).
    /// What a label image depends on. A struct key (2.8.7): looking one up builds no string, so a MultiView's
    /// labels cost no allocation per frame.
    private struct LabelKey: Hashable {
        let text: String
        let x, y, w, h: CGFloat
        let below, centered, live: Bool
    }
    private var labelCache: [LabelKey: LabelImage] = [:]
    /// The label a cell showed last, per MultiView: two of them have cells at the same place.
    private struct LabelPlace: Hashable { let view: UUID?; let x, y, w, h: CGFloat; let below: Bool }
    private var lastLabels: [LabelPlace: LabelImage] = [:]
    private lazy var labelPipeline: MTLRenderPipelineState? = {
        let rd = MTLRenderPipelineDescriptor()
        rd.vertexFunction = ctx.library.makeFunction(name: "displayVertex")
        guard rd.vertexFunction != nil, let f = ctx.library.makeFunction(name: "labelFragment") else { return nil }
        rd.fragmentFunction = f
        let ca = rd.colorAttachments[0]!
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add; ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one; ca.sourceAlphaBlendFactor = .one
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha; ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? ctx.device.makeRenderPipelineState(descriptor: rd)
    }()

    /// Blends the tiles' labels over `out` (encoded after the tiles). False: no GPU path, draw on the CPU.
    private func encodeLabels(_ tiles: [TileSpec], _ view: UUID?, into out: CVPixelBuffer, _ cmd: MTLCommandBuffer) -> Bool {
        guard let pso = labelPipeline, let outTex = outputTexture(out) else { return false }
        let images = tiles.compactMap { labelImage($0, view) }
        guard !images.isEmpty else { return true }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = outTex
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return false }
        enc.setRenderPipelineState(pso)
        for im in images {
            let w = im.texture.width, h = im.texture.height
            enc.setViewport(MTLViewport(originX: Double(im.x), originY: Double(im.y), width: Double(w), height: Double(h),
                                        znear: 0, zfar: 1))
            enc.setScissorRect(MTLScissorRect(x: im.x, y: im.y, width: w, height: h))
            var origin = SIMD2<UInt32>(UInt32(im.x), UInt32(im.y))
            enc.setFragmentTexture(im.texture, index: 0)
            enc.setFragmentBytes(&origin, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
        return true
    }

    /// The label bar of `tile` in frame pixels (top-left origin): centred at the bottom of the picture, as wide as
    /// its text, or (labels below) a full-width strip right under the picture.
    private func labelBar(_ tile: TileSpec, line: CTLine, fontSize: CGFloat, barH: CGFloat) -> CGRect {
        let r = tile.rect
        if tile.labelBelow { return CGRect(x: r.minX, y: r.maxY, width: r.width, height: barH) }
        let w = min(r.width, CTLineGetBoundsWithOptions(line, []).width + fontSize)
        return CGRect(x: tile.labelCentered ? r.midX - w / 2 : r.minX, y: r.maxY - barH, width: w, height: barH)
    }

    /// Draws one label (bar + text, text clipped to the bar) into `cg`. `bar` is in `cg`'s own
    /// (bottom-left origin) coordinates. Shared by the GPU label cache and the CPU fallback.
    private func drawLabel(_ line: CTLine, below: Bool, bar: CGRect, fontSize: CGFloat, in cg: CGContext) {
        cg.setFillColor(CGColor(gray: below ? 0.12 : 0, alpha: below ? 1 : 0.65))
        cg.fill(bar)
        cg.saveGState()
        cg.clip(to: bar)          // long names stop at the cell edge
        let w = CTLineGetBoundsWithOptions(line, []).width
        cg.textPosition = CGPoint(x: max(bar.minX + fontSize * 0.5, bar.midX - w / 2), y: bar.minY + fontSize * 0.4)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    /// A label drawn once into its own small bitmap, placed on the frame's pixel grid so the bar's
    /// (fractional) edges and the text land exactly where the CPU path draws them.
    private func labelImage(_ tile: TileSpec, _ view: UUID?) -> LabelImage? {
        guard let text = tile.label else { return nil }
        let W = format.width, H = format.height
        let r = tile.rect
        let key = LabelKey(text: text, x: r.minX, y: r.minY, w: r.width, h: r.height,
                           below: tile.labelBelow, centered: tile.labelCentered, live: tile.labelLive)
        let place = LabelPlace(view: view, x: r.minX, y: r.minY, w: r.width, h: r.height, below: tile.labelBelow)
        if let im = labelCache[key] { rememberLabel(im, place); return im }
        let barH = MultiViewConfig.labelBarHeight(frameHeight: CGFloat(H))
        let fontSize = barH / 1.5
        let line = labelLine(text, fontSize: fontSize, maxWidth: r.width - fontSize, live: tile.labelLive)
        let bar = labelBar(tile, line: line, fontSize: fontSize, barH: barH)
        let x0 = max(0, Int(bar.minX.rounded(.down))), y0 = max(0, Int(bar.minY.rounded(.down)))
        let x1 = min(W, Int(bar.maxX.rounded(.up))), y1 = min(H, Int(bar.maxY.rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        let bw = x1 - x0, bh = y1 - y0
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        // frame rows are flipped in CG: frame y = bar.maxY sits at bitmap y = y1 - bar.maxY
        let local = CGRect(x: bar.minX - CGFloat(x0), y: CGFloat(y1) - bar.maxY, width: bar.width, height: bar.height)
        // a title is being painted at this moment (TitleInk): this frame keeps the label that was there, the next one tries again
        guard TitleInk.paintIfFree({ drawLabel(line, below: tile.labelBelow, bar: local, fontSize: fontSize, in: cg) }) else { return lastLabels[place] }
        guard let data = cg.data else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: bw, height: bh, mipmapped: false)
        d.usage = [.shaderRead]
        guard let tex = ctx.device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, bw, bh), mipmapLevel: 0, withBytes: data, bytesPerRow: bw * 4)
        if labelCache.count >= 256 { labelCache.removeAll() }
        let im = LabelImage(texture: tex, x: x0, y: y0)
        labelCache[key] = im
        rememberLabel(im, place)
        return im
    }

    private func rememberLabel(_ im: LabelImage, _ place: LabelPlace) {
        if lastLabels[place]?.texture === im.texture { return }
        if lastLabels.count >= 256 { lastLabels.removeAll() }     // cells of MultiViews that are gone
        lastLabels[place] = im
    }

    /// The label text; a name wider than `maxWidth` ends in "…" (it never runs past the cell).
    private func labelLine(_ text: String, fontSize: CGFloat, maxWidth: CGFloat, live: Bool = false) -> CTLine {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let m = NSMutableAttributedString(string: text, attributes: attrs)
        if live {
            var red = attrs
            red[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = CGColor(red: 1, green: 0.23, blue: 0.19, alpha: 1)
            m.append(NSAttributedString(string: "  ● LIVE", attributes: red))
        }
        let line = CTLineCreateWithAttributedString(m)
        guard maxWidth > fontSize, CTLineGetBoundsWithOptions(line, []).width > maxWidth else { return line }
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
        // LIVE: shorten the name in the middle, so "● LIVE" stays at the end
        return CTLineCreateTruncatedLine(line, Double(maxWidth), live ? .middle : .end, dots) ?? line
    }

    /// CPU fallback (only if the label shader is missing): draws the labels into the finished frame.
    private func drawLabels(_ tiles: [TileSpec], into pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: base, width: w, height: h, bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return }
        let barH = MultiViewConfig.labelBarHeight(frameHeight: CGFloat(h))
        let fontSize = barH / 1.5
        for tile in tiles {
            guard let text = tile.label else { continue }
            let line = labelLine(text, fontSize: fontSize, maxWidth: tile.rect.width - fontSize, live: tile.labelLive)
            let bar = labelBar(tile, line: line, fontSize: fontSize, barH: barH)
            // CG origin is bottom-left
            drawLabel(line, below: tile.labelBelow, bar: CGRect(x: bar.minX, y: CGFloat(h) - bar.maxY, width: bar.width, height: bar.height),
                      fontSize: fontSize, in: cg)
        }
    }

    func flushCache() {
        waitPending()          // nothing in flight may still use a texture the flush lets go
        CVMetalTextureCacheFlush(readCache, 0)
        // a texture keeps its buffer's memory alive: drop the ones the pool no longer uses (e.g. a MultiView switched off)
        trimTextures(CACurrentMediaTime())
    }
}
