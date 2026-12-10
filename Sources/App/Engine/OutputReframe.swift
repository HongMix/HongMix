import Foundation
import CoreVideo
import CoreImage
import Metal
import MetalFX

/// An output's own picture shape (Settings › Outputs › 화면): the program as it is, or a vertical 9:16 /
/// square 1:1 picture cut from it — so one show can go out landscape and vertical at the same time.
enum OutputAspect: String, Codable, CaseIterable {
    case original
    case vertical = "9:16"
    case square = "1:1"

    /// Width ÷ height of the output picture (nil = the program's own).
    var ratio: Double? {
        switch self {
        case .original: return nil
        case .vertical: return 9.0 / 16.0
        case .square: return 1
        }
    }
}

/// How a 9:16 / 1:1 output is filled: cut out of the program (crop), or the whole program fitted in with a
/// blurred copy of itself behind it (blur) or black bars (black).
enum OutputFill: String, Codable, CaseIterable {
    case crop, blur, black
}

/// Pure geometry of a reframed output (tested in tests/reframe).
enum ReframeGeometry {
    /// Encoder size for an aspect. `height` 0 = automatic: vertical 1280 (1080p or smaller programs: the crop is
    /// only 608 px wide, so 720×1280 stays sharp) or 1920 (larger programs); square 1080 (or the program height).
    static func size(aspect: OutputAspect, program: (Int, Int), height: Int) -> (Int, Int) {
        guard let r = aspect.ratio else { return program }
        let auto: Int
        switch aspect {
        case .vertical: auto = program.1 > 1080 ? 1920 : 1280
        default: auto = min(1080, program.1)
        }
        let h = max(160, min(3840, height > 0 ? height : auto)) & ~1
        let w = max(160, Int((Double(h) * r).rounded())) & ~1
        return (w, h)
    }

    /// The part of the program a crop output shows (pixels, top-left origin). `x` 0…1 = where its centre sits
    /// across the program (0.5 = middle); always inside the picture.
    static func cropRect(source: (Int, Int), out: (Int, Int), x: Double) -> CGRect {
        let sw = Double(source.0), sh = Double(source.1)
        let ratio = Double(out.0) / Double(out.1)
        var cw = sh * ratio, ch = sh
        if cw > sw { cw = sw; ch = sw / ratio }       // a wider output than the program: cut top and bottom
        let cx = min(max(x, 0), 1) * sw
        let left = min(max(cx - cw / 2, 0), sw - cw)
        let top = (sh - ch) / 2
        return CGRect(x: left, y: top, width: cw, height: ch)
    }

    /// How much a crop output enlarges the program (> 1 = upscaled, softer).
    static func upscale(source: (Int, Int), out: (Int, Int)) -> Double {
        let r = cropRect(source: source, out: out, x: 0.5)
        return Double(out.0) / r.width
    }

    /// A crop position from a word or number: left / center / right, or 0…1.
    static func position(_ s: String) -> Double? {
        switch s.lowercased() {
        case "left", "l": return 0
        case "center", "centre", "middle", "c": return 0.5
        case "right", "r": return 1
        default:
            guard let v = Double(s), v.isFinite else { return nil }
            return min(max(v > 1 ? v / 100 : v, 0), 1)     // 0…1, or 0…100 %
        }
    }
}

/// Turns program frames into a reframed (9:16 / 1:1) picture on the GPU, into pooled IOSurface buffers so the
/// encoder keeps its zero-copy path. Render thread only.
final class OutputReframer {
    let width: Int, height: Int
    let aspect: OutputAspect
    let fill: OutputFill
    /// Where the crop is heading (0…1); the shown position glides there in about a third of a second.
    var target: Double
    private var shown: Double
    private var pool: CVPixelBufferPool?
    private var upscaler: SpatialUpscaler?
    private(set) var upscalerFailed = false

    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    /// No colour management: the pixels go through as they are (the encoder reads BGRA as the program does).
    static let context: CIContext = {
        let opts: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                            .cacheIntermediates: false, .name: "HongMix reframe"]
        if let d = device { return CIContext(mtlDevice: d, options: opts) }
        return CIContext(options: opts)
    }()

    init(width: Int, height: Int, aspect: OutputAspect, fill: OutputFill, x: Double, upscale: Bool) {
        self.width = width; self.height = height
        self.aspect = aspect; self.fill = fill
        target = min(max(x, 0), 1); shown = target
        pool = OutputReframer.makePool(width: width, height: height)
        if upscale && fill == .crop { upscaler = SpatialUpscaler(width: width, height: height) }
    }

    /// Metal-compatible IOSurface BGRA buffers (the MetalFX path writes into them as textures).
    static func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        var p: CVPixelBufferPool?
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 6] as CFDictionary,
                                attrs as CFDictionary, &p)
        return p
    }

    /// The reframed frame, or nil when it failed (the caller skips the frame, never sends it unshaped).
    func apply(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var dst: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dst) == kCVReturnSuccess, let dst else { return nil }
        if abs(target - shown) > 0.0005 { shown += (target - shown) * 0.25 } else { shown = target }
        let sw = CVPixelBufferGetWidth(src), sh = CVPixelBufferGetHeight(src)
        let source = CIImage(cvPixelBuffer: src)
        let out = CGRect(x: 0, y: 0, width: width, height: height)
        switch fill {
        case .crop:
            let r = ReframeGeometry.cropRect(source: (sw, sh), out: (width, height), x: shown)
            // CIImage has its origin bottom-left: flip the top-left crop rectangle
            let ci = CGRect(x: r.minX, y: Double(sh) - r.maxY, width: r.width, height: r.height)
            let cut = source.cropped(to: ci).transformed(by: CGAffineTransform(translationX: -ci.minX, y: -ci.minY))
            if let up = upscaler, !upscalerFailed, Double(width) > r.width + 1 {
                if up.render(cut, inputSize: (Int(r.width.rounded()), Int(r.height.rounded())), into: dst) { return dst }
                upscalerFailed = true     // one failure: plain scaling from now on (logged by the caller)
            }
            let scaled = cut.transformed(by: CGAffineTransform(scaleX: Double(width) / r.width, y: Double(height) / r.height))
            OutputReframer.context.render(scaled.cropped(to: out), to: dst, bounds: out, colorSpace: nil)
        case .blur, .black:
            let fit = min(Double(width) / Double(sw), Double(height) / Double(sh))
            let fw = Double(sw) * fit, fh = Double(sh) * fit
            let front = source.transformed(by: CGAffineTransform(scaleX: fit, y: fit)
                .concatenating(CGAffineTransform(translationX: (Double(width) - fw) / 2, y: (Double(height) - fh) / 2)))
            let back: CIImage
            if fill == .black {
                back = CIImage(color: .black).cropped(to: out)
            } else {
                // blurred, darker copy filling the frame; blurred small (cheap) and scaled up
                let small = 0.25
                let cover = max(Double(width) / Double(sw), Double(height) / Double(sh)) * small
                let bw = Double(sw) * cover, bh = Double(sh) * cover
                let tiny = source.transformed(by: CGAffineTransform(scaleX: cover, y: cover)
                    .concatenating(CGAffineTransform(translationX: (Double(width) * small - bw) / 2,
                                                     y: (Double(height) * small - bh) / 2)))
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: 10)
                    .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12,
                                                                    kCIInputSaturationKey: 0.9])
                back = tiny.transformed(by: CGAffineTransform(scaleX: 1 / small, y: 1 / small)).cropped(to: out)
            }
            OutputReframer.context.render(front.composited(over: back).cropped(to: out), to: dst, bounds: out, colorSpace: nil)
        }
        return dst
    }
}

/// MetalFX spatial upscaling (experimental option): the crop is drawn at its own size, then enlarged by
/// MetalFX instead of plain bilinear scaling — sharper when a 1080p program goes out as 1080×1920.
final class SpatialUpscaler {
    private let width: Int, height: Int
    private let queue: MTLCommandQueue
    private var cache: CVMetalTextureCache?
    private var scaler: MTLFXSpatialScaler?
    private var input: MTLTexture?
    private var output: MTLTexture?
    private var inputSize = (0, 0)

    init?(width: Int, height: Int) {
        guard let d = OutputReframer.device, MTLFXSpatialScalerDescriptor.supportsDevice(d),
              let q = d.makeCommandQueue() else { return nil }
        self.width = width; self.height = height
        queue = q
        CVMetalTextureCacheCreate(nil, nil, d, nil, &cache)
    }

    /// Draws `image` (already at the origin, `inputSize` big) enlarged into `dst`. False = not possible.
    func render(_ image: CIImage, inputSize size: (Int, Int), into dst: CVPixelBuffer) -> Bool {
        guard let d = OutputReframer.device, let cache, size.0 > 0, size.1 > 0 else { return false }
        if scaler == nil || inputSize != size {
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = size.0; desc.inputHeight = size.1
            desc.outputWidth = width; desc.outputHeight = height
            desc.colorTextureFormat = .bgra8Unorm
            desc.outputTextureFormat = .bgra8Unorm
            desc.colorProcessingMode = .perceptual
            guard let s = desc.makeSpatialScaler(device: d) else { return false }
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.0, height: size.1, mipmapped: false)
            td.usage = [.shaderRead, .shaderWrite, .renderTarget]
            td.storageMode = .private
            let od = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            od.usage = s.outputTextureUsage.union([.shaderRead])
            od.storageMode = .private
            guard let i = d.makeTexture(descriptor: td), let o = d.makeTexture(descriptor: od) else { return false }
            scaler = s; input = i; output = o; inputSize = size
        }
        guard let scaler, let input, let output, let cb = queue.makeCommandBuffer() else { return false }
        var cvTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, dst, nil, .bgra8Unorm, width, height, 0, &cvTex) == kCVReturnSuccess,
              let cvTex, let target = CVMetalTextureGetTexture(cvTex) else { return false }
        // Core Image draws into a Metal texture bottom-up: flip so row 0 is the top, as in the pixel buffer
        let flipped = image.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -Double(size.1)))
        OutputReframer.context.render(flipped, to: input, commandBuffer: cb,
                                      bounds: CGRect(x: 0, y: 0, width: size.0, height: size.1), colorSpace: CGColorSpaceCreateDeviceRGB())
        scaler.colorTexture = input
        scaler.outputTexture = output
        scaler.inputContentWidth = size.0
        scaler.inputContentHeight = size.1
        scaler.encode(commandBuffer: cb)
        guard let blit = cb.makeBlitCommandEncoder() else { return false }
        blit.copy(from: output, to: target)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        CVMetalTextureCacheFlush(cache, 0)      // the per-frame texture wrappers go now, not piled up over a long stream
        return cb.status == .completed
    }
}
