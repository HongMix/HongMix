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
              max(wh[0], wh[1]) <= 100_000, max(fr[0], fr[1]) <= 1_000_000_000,
              fpsRange.contains(Double(fr[0]) / Double(fr[1])) else { return nil }
        let s = fit(wh[0], wh[1])
        return (s.w, s.h, fr[0], fr[1])
    }

    static func id(width: Int, height: Int, num: Int, den: Int) -> String { "\(width)x\(height)@\(num)/\(den)" }

    /// "1080p25", "1080i59.94" (scan letter with the line count), "Vertical 9:16 50", "1600×900 29.97".
    static func name(width: Int, height: Int, num: Int, den: Int, interlaced: Bool = false) -> String {
        let r = rateLabel(num: num, den: den)
        let s = size(width: width, height: height)?.name
        if let s, s.hasSuffix("p"), Int(s.dropLast()) != nil { return s.dropLast() + (interlaced ? "i" : "p") + r }
        if interlaced { return "\(height)i\(r)" }
        return "\(s ?? "\(width)×\(height)") \(r)"
    }

    /// The pre-2.8.9 spelling ("1080p 50", "2160p 29.97", "1600×900 25"), kept byte-for-byte for the control API,
    /// Companion and web-remote `format` field: external clients parse it. Scan is reported separately (`scan`).
    /// The old built-in presets won over the size table, so UHD at 25/29.97/30/50 was "2160p …".
    static func legacyName(width: Int, height: Int, num: Int, den: Int) -> String {
        if width == 3840, height == 2160, [(25, 1), (30000, 1001), (30, 1), (50, 1)].contains(where: { $0 == (num, den) }),
           let r = rate(num: num, den: den) {
            return "2160p \(r.name)"
        }
        let s = size(width: width, height: height)?.name ?? "\(width)×\(height)"
        let r = rate(num: num, den: den)?.name ?? String(format: "%.3g", Double(num) / Double(max(1, den)))
        return "\(s) \(r)"
    }

    /// 2.8.9: the one way HongMix writes a frame rate: 23.976, 24, 25, 29.97, 30, 50, 59.94, 60 (never 23.98).
    static func rateLabel(_ fps: Double) -> String {
        let known: [(Double, String)] = [(24000.0 / 1001, "23.976"), (24, "24"), (25, "25"), (30000.0 / 1001, "29.97"),
                                         (30, "30"), (48, "48"), (50, "50"), (60000.0 / 1001, "59.94"), (60, "60"),
                                         (100, "100"), (120000.0 / 1001, "119.88"), (120, "120"), (12.5, "12.5"), (15, "15")]
        if let k = known.first(where: { abs($0.0 - fps) < 0.0005 * $0.0 }) { return k.1 }
        var s = String(format: "%.3f", fps)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
    static func rateLabel(num: Int, den: Int) -> String { rateLabel(Double(num) / Double(max(1, den))) }

    /// 2.8.9 interlaced output: the canvas rate is the field rate (1080i50 = 50 fields, 25 frames). Only the
    /// broadcast formats: 1080i50/59.94/60, 480i59.94 (NTSC 720×480), 576i50 (PAL 720×576).
    static func interlaceAllowed(width: Int, height: Int, num: Int, den: Int) -> Bool {
        switch (width, height) {
        case (1920, 1080): return (num == 50 && den == 1) || (num == 60000 && den == 1001) || (num == 60 && den == 1)
        case (720, 480): return num == 60000 && den == 1001
        case (720, 576): return num == 50 && den == 1
        default: return false
        }
    }
    /// Field order: NTSC SD (480i) is lower field first, everything else upper field first (SMPTE / DeckLink).
    static func upperFieldFirst(height: Int) -> Bool { height != 480 }
    /// The rows (0 = even = upper) a field takes: `field` 0 is the earlier of the two in time.
    static func weaveRowParity(field: Int, upperFirst: Bool) -> Int { (field == 0) == upperFirst ? 0 : 1 }
    /// Copies the rows of one field (`rowParity` 0 = even rows) of `src` into `dst` (both `height` rows).
    static func weave(into dst: UnsafeMutablePointer<UInt8>, dstStride: Int, from src: UnsafePointer<UInt8>, srcStride: Int,
                      rowBytes: Int, height: Int, rowParity: Int) {
        var y = rowParity
        while y < height {
            (dst + y * dstStride).update(from: src + y * srcStride, count: rowBytes)
            y += 2
        }
    }

    // MARK: per-output format (2.8.9)
    enum Conversion { case same, clean, mixedFamily, judder }
    /// How an output at num/den is made from the program at pNum/pDen (output ≤ program; frames are dropped).
    static func conversion(programNum pNum: Int, programDen pDen: Int, num: Int, den: Int) -> Conversion {
        let a = Int64(num) * Int64(pDen), b = Int64(den) * Int64(pNum)
        if a == b { return .same }
        if (pDen == 1001) != (den == 1001) { return .mixedFamily }
        return a > 0 && b % a == 0 ? .clean : .judder
    }
    /// Output frames per program tick as a fraction a/b (a ≤ b). Tick `t` sends a frame when the output clock
    /// crosses a frame boundary during it; `outputIndex` numbers that frame (its parity = field when interlaced).
    static func cadence(programNum pNum: Int, programDen pDen: Int, num: Int, den: Int) -> (a: Int64, b: Int64) {
        (Int64(num) * Int64(pDen), Int64(den) * Int64(pNum))
    }
    static func emits(tick t: Int64, a: Int64, b: Int64) -> Bool { ((t + 1) * a) / b > (t * a) / b }
    static func outputIndex(tick t: Int64, a: Int64, b: Int64) -> Int64 { ((t + 1) * a) / b - 1 }
}

