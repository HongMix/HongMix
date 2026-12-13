import CoreImage
import QuartzCore
import CoreVideo
import Foundation
import simd
import Vision

/// 2.9.4: camera colour match. Measures patches of a reference camera and of target cameras (a colour chart, the
/// same scene, or faces), fits each target's white balance, gain, lift, gamma and saturation (through a copy of the
/// renderer's colour stage) so it matches the reference, and reports the colour difference (ΔE, CIE76 in Lab).
enum ColorMatch {
    enum Area: String, CaseIterable, Identifiable {
        case chart, scene, face
        var id: String { rawValue }
        var label: String {
            switch self {
            case .chart: return L("컬러 차트로 (가장 정확)")
            case .scene: return L("같은 장면으로 (차트 없이)")
            case .face: return L("얼굴 피부톤 위주")
            }
        }
    }

    /// Patch averages (0…1, as encoded) and the measured area (normalised, origin bottom-left; nil = whole picture).
    /// 2.9.5: patches are averaged over about a second of frames, leaving clipped and crushed pixels out; a patch
    /// that is mostly clipped is nil (left out of the fit on both sides). `stats` feeds the pre-checks.
    struct Measurement {
        var patches: [SIMD3<Float>?]
        var area: CGRect?
        var stats = ColorCheck.Stats()
        var angled = false
    }

    /// Where to measure, found on one frame (Vision) before the frames are averaged.
    struct Located { var rect: CGRect?; var angled = false; var pixelWidth = 0, pixelHeight = 0 }

    enum Failure: Error { case noPicture, noChart, noFace, tooDark }

    private static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    static let gridW = 192, gridH = 108

    /// The picture scaled to 192×108 RGBA float, as encoded (no colour management).
    static func grid(_ pb: CVPixelBuffer) -> [Float]? {
        let img = CIImage(cvPixelBuffer: pb)
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return nil }
        let s = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: CGFloat(gridW) / e.width, y: CGFloat(gridH) / e.height)))
        var px = [Float](repeating: 0, count: gridW * gridH * 4)
        ctx.render(s, toBitmap: &px, rowBytes: gridW * 16, bounds: CGRect(x: 0, y: 0, width: gridW, height: gridH),
                   format: .RGBAf, colorSpace: nil)
        return px
    }

    /// Average of a normalised rect over several grids, without clipped / crushed pixels; nil when fewer than a
    /// third of its pixels are usable.
    private static func average(_ grids: [[Float]], _ r: CGRect) -> SIMD3<Float>? {
        let x0 = max(0, Int((r.minX * CGFloat(gridW)).rounded(.down))), x1 = min(gridW, Int((r.maxX * CGFloat(gridW)).rounded(.up)))
        let y0 = max(0, Int(((1 - r.maxY) * CGFloat(gridH)).rounded(.down))), y1 = min(gridH, Int(((1 - r.minY) * CGFloat(gridH)).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        var sum = SIMD3<Float>(0, 0, 0), n: Float = 0, all: Float = 0
        for px in grids where px.count >= gridW * gridH * 4 {
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = (y * gridW + x) * 4
                    all += 1
                    let c = SIMD3(px[i], px[i + 1], px[i + 2])
                    if c.max() >= ColorCheck.clipLevel || ColorCheck.luma(c.x, c.y, c.z) <= ColorCheck.crushLevel { continue }
                    sum += c; n += 1
                }
            }
        }
        return n > 0 && n >= all / 3 ? sum / n : nil
    }

    /// Average of a normalised rect (origin bottom-left) of the grid.
    private static func average(_ px: [Float], _ r: CGRect) -> SIMD3<Float>? {
        let x0 = max(0, Int((r.minX * CGFloat(gridW)).rounded(.down))), x1 = min(gridW, Int((r.maxX * CGFloat(gridW)).rounded(.up)))
        // the bitmap's first row is the top of the picture
        let y0 = max(0, Int(((1 - r.maxY) * CGFloat(gridH)).rounded(.down))), y1 = min(gridH, Int(((1 - r.minY) * CGFloat(gridH)).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        var sum = SIMD3<Float>(0, 0, 0), n: Float = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = (y * gridW + x) * 4
                sum += SIMD3(px[i], px[i + 1], px[i + 2]); n += 1
            }
        }
        return n > 0 ? sum / n : nil
    }

    /// The largest chart-like rectangle (normalised, origin bottom-left).
    static func findChart(_ pb: CVPixelBuffer) -> CGRect? { findChartObservation(pb)?.boundingBox }

    static func findChartObservation(_ pb: CVPixelBuffer) -> VNRectangleObservation? {
        let req = VNDetectRectanglesRequest()
        req.minimumAspectRatio = 0.4
        req.maximumAspectRatio = 1.0
        req.minimumSize = 0.12
        req.minimumConfidence = 0.6
        req.maximumObservations = 4
        req.quadratureTolerance = 20
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        return (req.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
    }

    /// Finds the chart or face on one frame. A chart smaller than about 3 % of the picture counts as not found; one
    /// seen at an angle (edges far from parallel) is marked.
    static func locate(_ pb: CVPixelBuffer, area: Area) -> Result<Located, Failure> {
        var l = Located(pixelWidth: CVPixelBufferGetWidth(pb), pixelHeight: CVPixelBufferGetHeight(pb))
        switch area {
        case .scene: break
        case .chart:
            guard let o = findChartObservation(pb), o.boundingBox.width * o.boundingBox.height >= 0.03 else { return .failure(.noChart) }
            l.rect = o.boundingBox
            let W = CGFloat(l.pixelWidth), H = CGFloat(l.pixelHeight)
            func v(_ a: CGPoint, _ b: CGPoint) -> CGVector { CGVector(dx: (b.x - a.x) * W, dy: (b.y - a.y) * H) }
            func len(_ d: CGVector) -> CGFloat { (d.dx * d.dx + d.dy * d.dy).squareRoot() }
            let top = v(o.topLeft, o.topRight), bottom = v(o.bottomLeft, o.bottomRight)
            let left = v(o.bottomLeft, o.topLeft), right = v(o.bottomRight, o.topRight)
            let ratioTB = min(len(top), len(bottom)) / max(1, max(len(top), len(bottom)))
            let ratioLR = min(len(left), len(right)) / max(1, max(len(left), len(right)))
            let tilt = abs(atan2(top.dy, top.dx)) * 180 / .pi
            l.angled = ratioTB < 0.85 || ratioLR < 0.85 || (tilt > 12 && tilt < 168)
        case .face:
            guard let f = findFace(pb) else { return .failure(.noFace) }
            l.rect = f
        }
        return .success(l)
    }

    /// Patches from about a second of frames (`grids`, made by `grid`) at the place `locate` found.
    static func measure(grids: [[Float]], at l: Located, area: Area) -> Result<Measurement, Failure> {
        guard !grids.isEmpty else { return .failure(.noPicture) }
        var rects: [CGRect] = []
        switch area {
        case .scene:
            for j in 0..<4 { for i in 0..<4 {
                rects.append(CGRect(x: 0.05 + 0.225 * CGFloat(i), y: 0.05 + 0.225 * CGFloat(j), width: 0.225, height: 0.225))
            } }
        case .chart:
            guard let c = l.rect else { return .failure(.noChart) }
            let wide = c.width * CGFloat(l.pixelWidth) >= c.height * CGFloat(l.pixelHeight)
            let cols = wide ? 6 : 4, rows = wide ? 4 : 6
            let cw = c.width / CGFloat(cols), ch = c.height / CGFloat(rows)
            for j in 0..<rows { for i in 0..<cols {
                rects.append(CGRect(x: c.minX + cw * (CGFloat(i) + 0.3), y: c.minY + ch * (CGFloat(j) + 0.3), width: cw * 0.4, height: ch * 0.4))
            } }
        case .face:
            guard let f = l.rect else { return .failure(.noFace) }
            for j in 0..<2 { for i in 0..<2 {
                rects.append(CGRect(x: f.minX + f.width * (0.25 + 0.25 * CGFloat(i)), y: f.minY + f.height * (0.3 + 0.2 * CGFloat(j)),
                                    width: f.width * 0.25, height: f.height * 0.2))
            } }
        }
        let patches = rects.map { average(grids, $0) }
        let usable = patches.compactMap { $0 }
        guard !usable.isEmpty else { return .failure(.tooDark) }
        let mean = usable.reduce(SIMD3<Float>(0, 0, 0), +) / Float(usable.count)
        guard min(mean.x, mean.y, mean.z) > 0.02 else { return .failure(.tooDark) }
        return .success(Measurement(patches: patches, area: l.rect, stats: ColorCheck.stats(grids: grids, width: gridW, height: gridH),
                                    angled: l.angled))
    }

    static func findFace(_ pb: CVPixelBuffer) -> CGRect? {
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        return (req.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox
    }

    static func measure(_ pb: CVPixelBuffer, area: Area) -> Result<Measurement, Failure> {
        guard let px = grid(pb) else { return .failure(.noPicture) }
        var rects: [CGRect] = []
        var shown: CGRect?
        switch area {
        case .scene:      // 4×4 patches over the middle 90 %
            for j in 0..<4 { for i in 0..<4 {
                rects.append(CGRect(x: 0.05 + 0.225 * CGFloat(i), y: 0.05 + 0.225 * CGFloat(j), width: 0.225, height: 0.225))
            } }
        case .chart:      // a 6×4 checker inside the rectangle, the middle of each cell
            guard let c = findChart(pb) else { return .failure(.noChart) }
            shown = c
            // orientation in pixels (normalised width / height are not to the same scale on a 16:9 picture)
            let wide = c.width * CGFloat(CVPixelBufferGetWidth(pb)) >= c.height * CGFloat(CVPixelBufferGetHeight(pb))
            let cols = wide ? 6 : 4, rows = wide ? 4 : 6
            let cw = c.width / CGFloat(cols), ch = c.height / CGFloat(rows)
            for j in 0..<rows { for i in 0..<cols {
                rects.append(CGRect(x: c.minX + cw * (CGFloat(i) + 0.3), y: c.minY + ch * (CGFloat(j) + 0.3), width: cw * 0.4, height: ch * 0.4))
            } }
        case .face:       // 2×2 patches in the middle of the biggest face (cheeks, nose, forehead)
            guard let f = findFace(pb) else { return .failure(.noFace) }
            shown = f
            for j in 0..<2 { for i in 0..<2 {
                rects.append(CGRect(x: f.minX + f.width * (0.25 + 0.25 * CGFloat(i)), y: f.minY + f.height * (0.3 + 0.2 * CGFloat(j)),
                                    width: f.width * 0.25, height: f.height * 0.2))
            } }
        }
        let patches = rects.compactMap { average(px, $0) }
        guard patches.count == rects.count else { return .failure(.noPicture) }
        let mean = patches.reduce(SIMD3<Float>(0, 0, 0), +) / Float(patches.count)
        guard min(mean.x, mean.y, mean.z) > 0.02 else { return .failure(.tooDark) }
        return .success(Measurement(patches: patches, area: shown, stats: ColorCheck.stats(grids: [px], width: gridW, height: gridH)))
    }
    // MARK: the grade (the values the window changes) and a copy of the renderer's colour stage

    /// White balance, gain, lift, gamma and saturation: the input values colour match sets.
    struct Grade: Equatable {
        var temperature: Float = 0, tint: Float = 0
        var gain = SIMD3<Float>(1, 1, 1), lift = SIMD3<Float>(0, 0, 0), gamma = SIMD3<Float>(1, 1, 1)
        var saturation: Float = 1

        init() {}
        init(_ a: VideoAdjust) {
            temperature = a.temperature; tint = a.tint
            gain = SIMD3(a.gainR, a.gainG, a.gainB); lift = SIMD3(a.liftR, a.liftG, a.liftB)
            gamma = SIMD3(a.gammaR, a.gammaG, a.gammaB); saturation = a.saturation
        }
        func write(_ a: inout VideoAdjust) {
            a.temperature = temperature; a.tint = tint
            a.gainR = gain.x; a.gainG = gain.y; a.gainB = gain.z
            a.liftR = lift.x; a.liftG = lift.y; a.liftB = lift.z
            a.gammaR = gamma.x; a.gammaG = gamma.y; a.gammaB = gamma.z
            a.saturation = saturation
        }
        func applied(to a: VideoAdjust) -> VideoAdjust { var b = a; write(&b); return b }
        func lerp(_ to: Grade, _ k: Float) -> Grade {
            var g = Grade()
            g.temperature = temperature + (to.temperature - temperature) * k
            g.tint = tint + (to.tint - tint) * k
            g.gain = gain + (to.gain - gain) * k
            g.lift = lift + (to.lift - lift) * k
            g.gamma = gamma + (to.gamma - gamma) * k
            g.saturation = saturation + (to.saturation - saturation) * k
            return g
        }

        // 12 parameters, scaled to a similar size for the solver
        fileprivate var params: [Float] {
            [temperature / 100, tint / 100, gain.x, gain.y, gain.z, lift.x * 4, lift.y * 4, lift.z * 4,
             gamma.x, gamma.y, gamma.z, saturation]
        }
        fileprivate init(params p: [Float]) {
            temperature = p[0] * 100; tint = p[1] * 100
            gain = SIMD3(p[2], p[3], p[4]); lift = SIMD3(p[5], p[6], p[7]) / 4
            gamma = SIMD3(p[8], p[9], p[10]); saturation = p[11]
        }
        // 2.9.5: temperature ±40, lift ±0.05 (0.25 turned blacks grey), gamma 0.8–1.25 in every mode
        fileprivate static let lower: [Float] = [-0.4, -1, 0.5, 0.5, 0.5, -0.2, -0.2, -0.2, 0.8, 0.8, 0.8, 0.5]
        fileprivate static let upper: [Float] = [0.4, 1, 2, 2, 2, 0.2, 0.2, 0.2, 1.25, 1.25, 1.25, 1.5]
    }

    /// The renderer's per-input colour stage (Mixer.metal colorCorrect), on one encoded colour.
    static func correct(_ v: SIMD3<Float>, _ L: VideoAdjust) -> SIMD3<Float> {
        var c = v
        let lift = SIMD3<Float>(L.liftR, L.liftG, L.liftB)
        let gain = SIMD3<Float>(L.gainR, L.gainG, L.gainB)
        let gamma = simd_max(SIMD3<Float>(L.gammaR, L.gammaG, L.gammaB), SIMD3<Float>(repeating: 0.01))
        if L.temperature != 0 || L.tint != 0 {
            let t = L.temperature * 0.01, m = L.tint * 0.01
            c *= SIMD3(1 + 0.25 * t + 0.1 * m, 1 - 0.2 * m, 1 - 0.25 * t + 0.1 * m)
        }
        if L.exposure != 0 { c *= exp2f(L.exposure) }
        c = gain * (c + lift * (SIMD3<Float>(repeating: 1) - c))
        c = simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        c = SIMD3(powf(c.x, 1 / gamma.x), powf(c.y, 1 / gamma.y), powf(c.z, 1 / gamma.z))
        let w = SIMD3<Float>(0.2126, 0.7152, 0.0722)
        if L.highlights != 0 || L.shadows != 0 || L.blacks != 0 {
            let y = simd_dot(c, w)
            func ss(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
            let d = 0.3 * L.highlights * 0.01 * ss(0.5, 1, y) + 0.3 * L.shadows * 0.01 * (1 - ss(0, 0.5, y))
                + 0.15 * L.blacks * 0.01 * (1 - ss(0, 0.2, y))
            let ny = min(1, max(0, y + d))
            c = y > 0.0001 ? c * (ny / y) : SIMD3(repeating: ny)
        }
        if L.contrast != 0 {
            c = simd_clamp((c - 0.5) * (1 + L.contrast * 0.01) + 0.5, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }
        let luma = simd_dot(c, w)
        c = SIMD3(repeating: luma) + (c - SIMD3(repeating: luma)) * L.saturation
        if L.hue != 0 {
            let a = L.hue * 0.01745329252, cs = cosf(a), sn = sinf(a)
            let y = simd_dot(c, SIMD3(0.299, 0.587, 0.114))
            let i = simd_dot(c, SIMD3(0.596, -0.274, -0.322)), q = simd_dot(c, SIMD3(0.211, -0.523, 0.312))
            let i2 = i * cs - q * sn, q2 = i * sn + q * cs
            c = SIMD3(y + 0.956 * i2 + 0.621 * q2, y - 0.272 * i2 - 0.647 * q2, y - 1.106 * i2 + 1.703 * q2)
        }
        return simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }

    private static func luma(_ v: SIMD3<Float>) -> Float { 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z }

    /// Fits the target's grade (white balance, gain, lift, gamma, saturation) so that its picture through the colour
    /// stage matches the reference's (Levenberg–Marquardt, held near the current values). Faces fit white balance,
    /// gain and saturation only (too few patches for lift / gamma).
    static func solve(reference: [SIMD3<Float>], referenceAdjust: VideoAdjust, target: [SIMD3<Float>], targetAdjust: VideoAdjust,
                      area: Area, matchBrightness: Bool) -> Grade? {
        fit(reference: reference, referenceAdjust: referenceAdjust, target: target, targetAdjust: targetAdjust,
            area: area, matchBrightness: matchBrightness, safe: false)?.grade
    }

    /// `safe`: white balance and gain only (lift, gamma, saturation stay), at reduced strength. `atLimit`: a fitted
    /// value ended at one of its bounds (the fit wanted more than it may do: uncertain).
    static func fit(reference: [SIMD3<Float>], referenceAdjust: VideoAdjust, target: [SIMD3<Float>], targetAdjust: VideoAdjust,
                    area: Area, matchBrightness: Bool, safe: Bool) -> (grade: Grade, atLimit: Bool)? {
        guard reference.count == target.count, !target.isEmpty else { return nil }
        var goal = reference.map { correct($0, referenceAdjust) }
        if !matchBrightness {
            let now = luma(target.map { correct($0, targetAdjust) }.reduce(.zero, +)), want = luma(goal.reduce(.zero, +))
            if want > 0.0001 { goal = goal.map { simd_min($0 * (now / want), SIMD3(repeating: 1)) } }
        }
        let prior = Grade(targetAdjust).params
        let free: [Int] = safe ? [0, 1, 2, 3, 4] : (area == .face ? [0, 1, 2, 3, 4, 11] : Array(0..<12))
        let ridge: Float = 0.03     // pull toward the current values (keeps redundant controls apart, avoids wild values)
        func residual(_ p: [Float]) -> [Float] {
            let a = Grade(params: p).applied(to: targetAdjust)
            var r: [Float] = []
            r.reserveCapacity(target.count * 3 + free.count)
            for (t, g) in zip(target, goal) { let d = correct(t, a) - g; r += [d.x, d.y, d.z] }
            for k in free { r.append(ridge * (p[k] - prior[k])) }
            return r
        }
        func cost(_ r: [Float]) -> Float { r.reduce(0) { $0 + $1 * $1 } }
        // bounds per parameter, widened to include the current value (a deliberate look outside them is kept);
        // parameters not fitted stay exactly as they are
        let lo = (0..<12).map { min(Grade.lower[$0], prior[$0]) }, hi = (0..<12).map { max(Grade.upper[$0], prior[$0]) }
        var p = prior
        var r = residual(p), c = cost(r)
        var mu: Float = 0.01
        let n = free.count
        for _ in 0..<40 {
            // numeric Jacobian over the free parameters
            var J = [[Float]](repeating: [Float](repeating: 0, count: n), count: r.count)
            for (j, k) in free.enumerated() {
                var q = p; let h: Float = 1e-3
                q[k] += h
                let rq = residual(q)
                for i in 0..<r.count { J[i][j] = (rq[i] - r[i]) / h }
            }
            var A = [[Float]](repeating: [Float](repeating: 0, count: n), count: n), b = [Float](repeating: 0, count: n)
            for i in 0..<r.count { for a in 0..<n {
                b[a] -= J[i][a] * r[i]
                for bb in 0..<n { A[a][bb] += J[i][a] * J[i][bb] }
            } }
            var improved = false
            for _ in 0..<6 {
                var M = A
                for a in 0..<n { M[a][a] += mu * max(A[a][a], 1e-6) }
                guard let d = gauss(M, b) else { mu *= 10; continue }
                var q = p
                for (j, k) in free.enumerated() { q[k] = min(hi[k], max(lo[k], p[k] + d[j])) }
                let rq = residual(q), cq = cost(rq)
                if cq.isFinite, cq < c { p = q; r = rq; let gainC = c - cq; c = cq; mu = max(1e-6, mu / 3); improved = gainC > 1e-9; break }
                mu *= 10
            }
            if !improved { break }
        }
        guard p.allSatisfy(\.isFinite) else { return nil }
        // at a bound and the fit would still go past it (one step beyond lowers the cost): it wanted more than it may
        // do. 2.9.5: also when the bound is the current value itself (a prior outside the normal range)
        let atLimit = free.contains { k in
            for (edge, dir) in [(lo[k], Float(-1)), (hi[k], Float(1))] where abs(p[k] - edge) < 1e-3 {
                var q = p; q[k] = edge + dir * 0.01
                let cq = cost(residual(q))
                if cq.isFinite, cq < c - 1e-7 { return true }
            }
            return false
        }
        if safe {   // reduced strength: 60 % of the way from the current values
            for k in free { p[k] = prior[k] + (p[k] - prior[k]) * 0.6 }
        }
        return (Grade(params: p), atLimit)
    }

    /// Small dense solve (Gaussian elimination with partial pivoting).
    private static func gauss(_ m: [[Float]], _ v: [Float]) -> [Float]? {
        var a = m, b = v
        let n = b.count
        for i in 0..<n {
            guard let piv = (i..<n).max(by: { abs(a[$0][i]) < abs(a[$1][i]) }), abs(a[piv][i]) > 1e-12 else { return nil }
            a.swapAt(i, piv); b.swapAt(i, piv)
            for r in (i + 1)..<n {
                let f = a[r][i] / a[i][i]
                if f == 0 { continue }
                for c in i..<n { a[r][c] -= f * a[i][c] }
                b[r] -= f * b[i]
            }
        }
        var x = [Float](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var s = b[i]
            for c in (i + 1)..<n { s -= a[i][c] * x[c] }
            x[i] = s / a[i][i]
        }
        return x
    }

    // MARK: colour difference

    private static func lab(_ v: SIMD3<Float>) -> SIMD3<Float> { ColorCheck.lab(v) }

    /// ΔE (CIE76) average and largest over the patches, both pictures through their colour stage.
    static func deltaE(reference: [SIMD3<Float>], referenceAdjust: VideoAdjust, target: [SIMD3<Float>], adjust: VideoAdjust) -> (avg: Float, max: Float) {
        guard reference.count == target.count, !target.isEmpty else { return (0, 0) }
        var sum: Float = 0, mx: Float = 0
        for (r, t) in zip(reference, target) {
            let d = lab(correct(r, referenceAdjust)) - lab(correct(t, adjust))
            let e = (d * d).sum().squareRoot()
            sum += e; mx = max(mx, e)
        }
        return (sum / Float(target.count), mx)
    }

    enum Verdict { case good, slight, check }
    static func verdict(avg: Float, max: Float) -> Verdict { avg < 2 && max < 5 ? .good : (avg < 5 ? .slight : .check) }

    /// A 33-point .cube of the input's whole colour stage after the match (white balance, exposure, gain, lift, gamma,
    /// highlights / shadows, contrast, saturation, hue), on the encoded picture.
    static func cube(_ a: VideoAdjust, title: String) -> String {
        let n = 33
        var s = "TITLE \"\(title.replacingOccurrences(of: "\"", with: ""))\"\nLUT_3D_SIZE \(n)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        s.reserveCapacity(n * n * n * 28)
        for b in 0..<n { for gi in 0..<n { for r in 0..<n {
            let o = correct(SIMD3<Float>(Float(r), Float(gi), Float(b)) / Float(n - 1), a)
            s += String(format: "%.6f %.6f %.6f\n", o.x, o.y, o.z)
        } } }
        return s
    }

    /// RGBA float data for CIColorCube (33³) of the colour stage — the window's live pictures.
    static func cubeData(_ a: VideoAdjust) -> Data {
        let n = 33
        var f = [Float](repeating: 1, count: n * n * n * 4)
        var i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = correct(SIMD3<Float>(Float(r), Float(g), Float(b)) / Float(n - 1), a)
            f[i] = o.x; f[i + 1] = o.y; f[i + 2] = o.z; i += 4
        } } }
        return f.withUnsafeBytes { Data($0) }
    }
}

/// Applies a grade to an input. On air (Program / overlay): the change waits for Preview first ("preview first") or
/// slides on air over one second; elsewhere (an AUX output, a recording) it fades over a second.
@MainActor
enum ColorMatchApply {
    private static var timers: [UUID: Timer] = [:]
    private static var targets: [UUID: ColorMatch.Grade] = [:]

    /// Where the input's grade is going (a fade in progress) or what is on air.
    static func target(of input: InputSource) -> ColorMatch.Grade { targets[input.id] ?? ColorMatch.Grade(input.heldAdjust ?? input.adjust) }

    /// - previewFirst: an on-air input keeps its look on air; Preview and the window show the new one until
    ///   `sendToAir` (or the Preview bar's apply key / the next take).
    static func apply(_ g: ColorMatch.Grade, to input: InputSource, previewFirst: Bool) {
        timers[input.id]?.invalidate(); timers[input.id] = nil; targets[input.id] = nil
        let from = ColorMatch.Grade(input.adjust)
        InputSource.forceHold.insert(input.id)
        set(input, g)
        InputSource.forceHold.remove(input.id)
        if input.hasHeld {
            if !previewFirst { input.animateHeld(seconds: 1) }
            return
        }
        guard from != g else { return }
        // not on Program / overlays: fade anyway (an AUX output or a recording may carry it)
        set(input, from)
        targets[input.id] = g
        let start = CACurrentMediaTime(), id = input.id
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { t in
            MainActor.assumeIsolated {
                var k = Float(min(1, (CACurrentMediaTime() - start) / 1.0))
                let taken = InputSource.holdOnAir?(input) == true   // taken to air meanwhile: finish there, no half look held
                if taken { k = 1 }
                set(input, from.lerp(g, k))
                if taken, input.hasHeld { input.animateHeld(seconds: 0.3) }
                if k >= 1 { t.invalidate(); timers[id] = nil; targets[id] = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)      // keeps running while a slider / the T-bar is dragged
        timers[id] = t
    }

    /// Window closed with "preview first" changes still waiting while changes go live directly: drop them (the on-air
    /// look stays) so later edits on that camera are not left waiting.
    static func dropWaiting(_ input: InputSource) {
        guard let held = input.heldAdjust else { return }
        input.adjust = held
        input.applyHeld()
    }

    /// Changes waiting for Preview go on air over one second.
    static func sendToAir(_ input: InputSource) { if input.hasHeld { input.animateHeld(seconds: 1) } }

    private static func set(_ input: InputSource, _ g: ColorMatch.Grade) {
        var a = input.adjust
        g.write(&a)
        input.adjust = a
    }
}
