import AVFoundation
import CoreGraphics

/// 2.9.4: Stinger settings — a filmstrip of the clip with how much of the picture each frame covers, the clip's
/// codec / alpha / length, and the moment it covers the most (the cut point). Runs off the main thread.
enum StingerAnalysis {
    struct Info: Equatable {
        var codec: String             // e.g. "ProRes 4444", "H.264"
        var alphaCodec: Bool          // the codec can carry alpha
        var duration: Double          // seconds
        var fps: Double
        var frames: Int { fps > 0 ? Int((duration * fps).rounded()) : 0 }
    }

    struct Result {
        var info: Info
        var frames: [(time: Double, image: CGImage, coverage: Double)]   // coverage 0…1 (alpha), in time order
        var hasAlpha: Bool                   // some sampled frame is transparent somewhere
        /// The frame with the most coverage; nil without alpha.
        var best: (time: Double, coverage: Double)? {
            guard hasAlpha, let b = frames.max(by: { $0.coverage < $1.coverage }) else { return nil }
            return (b.time, b.coverage)
        }
    }

    static func codecName(_ fourCC: FourCharCode) -> (String, Bool) {
        switch fourCC {
        case kCMVideoCodecType_AppleProRes4444: return ("ProRes 4444", true)
        case kCMVideoCodecType_AppleProRes4444XQ: return ("ProRes 4444 XQ", true)
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ,
             kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy: return ("ProRes 422", false)
        case kCMVideoCodecType_H264: return ("H.264", false)
        case kCMVideoCodecType_HEVC: return ("HEVC", false)
        case kCMVideoCodecType_HEVCWithAlpha: return ("HEVC + alpha", true)
        case kCMVideoCodecType_Animation: return ("Animation", true)
        default:
            let c = String([24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((fourCC >> $0) & 0xff))) })
            let s = c.trimmingCharacters(in: .whitespaces)
            return (s.isEmpty ? "?" : s, ["png ", "VP8A", "VP9A"].contains(c))
        }
    }

    static func info(path: String) async -> Info? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        guard let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        let fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
        var codec = ("?", false)
        if let f = try? await track.load(.formatDescriptions).first { codec = codecName(CMFormatDescriptionGetMediaSubType(f)) }
        return Info(codec: codec.0, alphaCodec: codec.1, duration: d.seconds, fps: fps)
    }

    /// Samples `count` frames evenly (the middle of each slice).
    static func analyze(path: String, count: Int = 12) async -> Result? {
        guard let info = await info(path: path) else { return nil }
        let asset = AVURLAsset(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        let dur = info.duration
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 192, height: 108)
        let tol = CMTime(seconds: 0.5 / Double(count), preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        var frames: [(Double, CGImage, Double)] = []
        var anyAlpha = false
        for k in 0..<count {
            let t = dur * (Double(k) + 0.5) / Double(count)
            guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }
            let (cov, alpha) = coverage(img)
            if alpha { anyAlpha = true }
            frames.append((t, img, cov))
        }
        guard !frames.isEmpty else { return nil }
        return Result(info: info, frames: frames.map { (time: $0.0, image: $0.1, coverage: $0.2) }, hasAlpha: anyAlpha)
    }

    /// Mean alpha of a small copy of the image, and whether it has any transparency at all.
    static func coverage(_ img: CGImage) -> (Double, Bool) {
        let w = 32, h = 18
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return (0, false) }
        var sum = 0, transparent = false
        for i in stride(from: 3, to: px.count, by: 4) {
            sum += Int(px[i])
            if px[i] < 250 { transparent = true }
        }
        return (Double(sum) / Double(w * h * 255), transparent)
    }

}
