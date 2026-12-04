import Foundation

/// Project canvas (resolution) and frame rate as two choices (Settings › Video). Pure, so tests/canvas runs it.
/// A combination that matches a classic preset keeps that preset's id ("1080p25"), so projects and older builds
/// see the same id; other combinations get "WxH@num/den" (an older build opens those at its default format).
enum CanvasFormat {
    struct Size: Hashable { let name: String; let width: Int; let height: Int }
    struct Rate: Hashable { let name: String; let num: Int; let den: Int }

    /// Groups as in the menu (a divider between groups).
    static let sizes: [[Size]] = [
        [Size(name: "360p", width: 640, height: 360), Size(name: "480p", width: 854, height: 480),
         Size(name: "720p", width: 1280, height: 720), Size(name: "1080p", width: 1920, height: 1080),
         Size(name: "UHD", width: 3840, height: 2160)],
        [Size(name: "VGA 4:3", width: 640, height: 480), Size(name: "NTSC 3:2", width: 720, height: 480),
         Size(name: "PAL 5:4", width: 720, height: 576), Size(name: "PAL Anamorphic", width: 1024, height: 576)],
        [Size(name: "Vertical 9:16", width: 1080, height: 1920)],
    ]

    static let rates: [Rate] = [
        Rate(name: "23.976", num: 24000, den: 1001), Rate(name: "24", num: 24, den: 1), Rate(name: "25", num: 25, den: 1),
        Rate(name: "29.97", num: 30000, den: 1001), Rate(name: "30", num: 30, den: 1), Rate(name: "50", num: 50, den: 1),
        Rate(name: "59.94", num: 60000, den: 1001), Rate(name: "60", num: 60, den: 1),
    ]

    /// Encoders need even sizes; HongMix keeps the canvas between 160 and 7680 pixels per side.
    static func clamp(_ v: Int) -> Int { min(7680, max(160, v)) & ~1 }

    /// At most as many pixels as UHD (3840×2160): 7680×7680 would need GBs of frame buffers and crash.
    static let maxPixels = 3840 * 2160
    /// Frame rates HongMix runs (also checked for "WxH@num/den" ids read from a project).
    static let fpsRange = 1.0...120.0

    /// The canvas actually used: each side clamped, then scaled down (same shape, even sizes) to `maxPixels`.
    static func fit(_ width: Int, _ height: Int) -> (w: Int, h: Int) {
        var w = clamp(width), h = clamp(height)
        if w * h > maxPixels {
            let k = (Double(maxPixels) / Double(w * h)).squareRoot()
            w = clamp(Int(Double(w) * k)); h = clamp(Int(Double(h) * k))
            while w * h > maxPixels { if w >= h { w -= 2 } else { h -= 2 } }
        }
        return (w, h)
    }

    static func size(width: Int, height: Int) -> Size? { sizes.joined().first { $0.width == width && $0.height == height } }
    static func rate(num: Int, den: Int) -> Rate? { rates.first { $0.num == num && $0.den == den } }

    /// "1920x1080@25/1" → (1920, 1080, 25, 1).
    static func parse(_ id: String) -> (w: Int, h: Int, num: Int, den: Int)? {
        let parts = id.split(separator: "@")
        guard parts.count == 2 else { return nil }
        let wh = parts[0].split(separator: "x").compactMap { Int($0) }
        let fr = parts[1].split(separator: "/").compactMap { Int($0) }
        guard wh.count == 2, fr.count == 2, wh[0] > 0, wh[1] > 0, fr[0] > 0, fr[1] > 0,
              fpsRange.contains(Double(fr[0]) / Double(fr[1])) else { return nil }
        let s = fit(wh[0], wh[1])
        return (s.w, s.h, fr[0], fr[1])
    }

    static func id(width: Int, height: Int, num: Int, den: Int) -> String { "\(width)x\(height)@\(num)/\(den)" }

    /// "1080p 25", "Vertical 9:16 50", "1600×900 29.97".
    static func name(width: Int, height: Int, num: Int, den: Int) -> String {
        let s = size(width: width, height: height)?.name ?? "\(width)×\(height)"
        let r = rate(num: num, den: den)?.name ?? String(format: "%.3g", Double(num) / Double(den))
        return "\(s) \(r)"
    }
}
