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

    private init() {
        queue = ctx.device.makeCommandQueue()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, ctx.device, nil, &cache)
    }

    /// Keyed, premultiplied BGRA copy of `src`; nil when it can't (the preview then shows the plain frame).
    private let lock = NSLock()

    /// Main thread, when the preview closes: let go of the last frames and the pool (~100 MB at 4K).
    func reset() { lock.lock(); last = nil; pool = nil; poolSize = (0, 0); lock.unlock() }

    func key(_ src: CVPixelBuffer, premultiplied: Bool, settings: ChromaKeySettings) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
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
