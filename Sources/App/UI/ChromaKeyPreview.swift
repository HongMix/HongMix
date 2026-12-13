import Foundation
import Metal
import CoreVideo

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
    private var inFlight = false

    private init() {
        queue = ctx.device.makeCommandQueue()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, ctx.device, nil, &cache)
    }

    /// Keyed, premultiplied BGRA copy of `src`; nil when it can't (the preview then shows the plain frame).
    private let lock = NSLock()

    /// Main thread, when the preview closes: let go of the last frames and the pool (~100 MB at 4K).
    func reset() { lock.lock(); last = nil; pool = nil; poolSize = (0, 0); generation &+= 1; lock.unlock() }
    private var generation = 0

    /// 2.9.5: never waits for the GPU (this runs on the shared monitor display thread: a wait hitched PGM/PVW).
    /// A new key is started and the previous result is shown until it is done.
    func key(_ src: CVPixelBuffer, premultiplied: Bool, settings: ChromaKeySettings) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        if let l = last, l.src === src, l.settings == settings { return l.out }
        guard !inFlight else { return last?.out }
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
        inFlight = true
        let gen = generation, keep = tex.keep
        cmd.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            _ = keep
            self.lock.lock()
            self.inFlight = false
            if self.generation == gen { self.last = (src, settings, out) }
            self.lock.unlock()
        }
        cmd.commit()
        return last?.out
    }
}
