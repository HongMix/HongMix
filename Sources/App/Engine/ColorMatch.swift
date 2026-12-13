import CoreImage
import QuartzCore
import CoreVideo
import Foundation
import Vision

/// 2.9.4: camera colour match. Measures the average colour of a reference camera and of target cameras (whole
/// picture, the centre for a grey card / chart, or the faces for skin tone) and gives each target the RGB gains
/// that bring it to the reference. Only gainR/G/B change; the rest of the input's colour stays as it is.
enum ColorMatch {
    enum Area: String, CaseIterable, Identifiable {
        case scene, center, face
        var id: String { rawValue }
        var label: String {
            switch self {
            case .scene: return L("같은 장면 (화면 전체)")
            case .center: return L("회색 카드·차트 (가운데)")
            case .face: return L("피부톤 (얼굴)")
            }
        }
    }

    struct Gains: Equatable {
        var r: Float, g: Float, b: Float
        static let one = Gains(r: 1, g: 1, b: 1)
    }

    private static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    /// Average R, G, B (0…1, as encoded) of the area; nil when it can't be measured (no picture, no face, too dark).
    static func measure(_ pb: CVPixelBuffer, area: Area) -> SIMD3<Float>? {
        let img = CIImage(cvPixelBuffer: pb)
        let e = img.extent
        var rect = e
        switch area {
        case .scene: rect = e.insetBy(dx: e.width * 0.05, dy: e.height * 0.05)
        case .center: rect = CGRect(x: e.midX - e.width * 0.15, y: e.midY - e.height * 0.15, width: e.width * 0.3, height: e.height * 0.3)
        case .face:
            let req = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
            guard let f = (req.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }
            let b = f.boundingBox     // normalised, origin bottom-left (as Core Image): the middle of the face, cheeks
            rect = CGRect(x: e.minX + (b.minX + b.width * 0.25) * e.width, y: e.minY + (b.minY + b.height * 0.25) * e.height,
                          width: b.width * 0.5 * e.width, height: b.height * 0.4 * e.height)
        }
        guard rect.width >= 4, rect.height >= 4,
              let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: img, kCIInputExtentKey: CIVector(cgRect: rect)]),
              let out = f.outputImage else { return nil }
        var px = [Float](repeating: 0, count: 4)
        ctx.render(out, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let v = SIMD3<Float>(px[0], px[1], px[2])
        guard v.x.isFinite, v.y.isFinite, v.z.isFinite, min(v.x, v.y, v.z) > 0.02 else { return nil }   // black / no light
        return v
    }

    /// Colour stages before / beside the gain that the match doesn't model (the result may differ).
    static func hasOtherCorrection(_ a: VideoAdjust) -> Bool {
        a.exposure != 0 || a.temperature != 0 || a.tint != 0 || a.liftR != 0 || a.liftG != 0 || a.liftB != 0
    }

    /// The target's new gains: its output (raw × gain) meets the reference's output, kept within 0.5…2 per channel.
    /// Overall brightness follows the reference too unless `keepBrightness`.
    static func gains(reference: SIMD3<Float>, referenceGains: Gains, target: SIMD3<Float>, keepBrightness: Bool,
                      targetGains: Gains) -> Gains {
        var r = referenceGains.r * reference.x / target.x
        var g = referenceGains.g * reference.y / target.y
        var b = referenceGains.b * reference.z / target.z
        if keepBrightness {
            // same luma as the target has now (Rec.709 weights)
            let now = 0.2126 * target.x * targetGains.r + 0.7152 * target.y * targetGains.g + 0.0722 * target.z * targetGains.b
            let new = 0.2126 * target.x * r + 0.7152 * target.y * g + 0.0722 * target.z * b
            if new > 0 { let k = now / new; r *= k; g *= k; b *= k }
        }
        func c(_ x: Float) -> Float { x.isFinite ? min(2, max(0.5, x)) : 1 }
        return Gains(r: c(r), g: c(g), b: c(b))
    }
}

/// Applies gains to an input; on air it moves there over a second so the change isn't a jump.
@MainActor
enum ColorMatchApply {
    private static var timers: [UUID: Timer] = [:]
    private static var targets: [UUID: ColorMatch.Gains] = [:]

    /// Where the input's gains are going (a fade in progress) or are.
    static func target(of input: InputSource) -> ColorMatch.Gains {
        targets[input.id] ?? ColorMatch.Gains(r: input.adjust.gainR, g: input.adjust.gainG, b: input.adjust.gainB)
    }

    static func apply(_ g: ColorMatch.Gains, to input: InputSource, fade: Bool) {
        timers[input.id]?.invalidate()
        timers[input.id] = nil
        targets[input.id] = nil
        guard fade else { set(input, g); return }
        targets[input.id] = g
        let from = ColorMatch.Gains(r: input.adjust.gainR, g: input.adjust.gainG, b: input.adjust.gainB)
        let start = CACurrentMediaTime(), dur = 1.0
        let id = input.id
        // common modes: keeps running while a slider / the T-bar is dragged or a menu is open
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { t in
            MainActor.assumeIsolated {
                let k = Float(min(1, (CACurrentMediaTime() - start) / dur))
                set(input, ColorMatch.Gains(r: from.r + (g.r - from.r) * k, g: from.g + (g.g - from.g) * k, b: from.b + (g.b - from.b) * k))
                if k >= 1 { t.invalidate(); timers[id] = nil; targets[id] = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timers[id] = t
    }

    private static func set(_ input: InputSource, _ g: ColorMatch.Gains) {
        var a = input.adjust
        a.gainR = g.r; a.gainG = g.g; a.gainB = g.b
        input.adjust = a
    }
}
