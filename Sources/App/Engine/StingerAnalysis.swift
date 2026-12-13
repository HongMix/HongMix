import AVFoundation
import CoreGraphics

/// 2.9.4: Stinger settings — a filmstrip of the clip and the moment it covers the most of the picture
/// (the cut point: the switch underneath is hidden best there). Runs off the main thread.
enum StingerAnalysis {
    struct Result {
        var duration: Double                 // seconds
        var frames: [(time: Double, image: CGImage, coverage: Double)]   // coverage 0…1 (alpha), in time order
        var hasAlpha: Bool                   // false = every sampled frame is opaque: no cut point to find
        /// Time (s) of the frame with the most coverage; nil without alpha.
        var bestCut: Double? {
            guard hasAlpha, let best = frames.max(by: { $0.coverage < $1.coverage }) else { return nil }
            return best.time
        }
    }

    /// Samples `count` frames evenly (the first a little after 0, the last a little before the end).
    static func analyze(path: String, count: Int = 24) async -> Result? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        guard let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 else { return nil }
        let dur = d.seconds
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 90)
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
        return Result(duration: dur, frames: frames.map { (time: $0.0, image: $0.1, coverage: $0.2) }, hasAlpha: anyAlpha)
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
