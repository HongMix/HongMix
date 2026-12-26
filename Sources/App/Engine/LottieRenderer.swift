import Foundation
import CoreGraphics
import CoreText
import AppKit

// Draws one frame of a LottieComposition into a CoreGraphics context (title render thread; no main thread,
// no shared mutable state). Text layers are drawn with CoreText so their text can be replaced live
// (`texts`: layer name → text) — that is how After Effects lower thirds get data-bound names.

struct LottieDrawOptions {
    var texts: [String: String] = [:]          // text layer name → replacement text
    var textColors: [String: CGColor] = [:]    // text layer name → fill colour
    /// 3.0.1: per-frame limits (set by `draw`): precomps being drawn (no self-reference loops), layers left to draw.
    fileprivate var budget = LottieDrawBudget()
}

/// One frame's drawing limits: a crafted file can't loop through precomps or fan out into millions of draws.
final class LottieDrawBudget {
    var layersLeft = 5000
    var active: Set<String> = []
}

enum LottieRenderer {
    /// Draws frame `frame` (composition frames) fitted (aspect-fit) into `rect`, in a top-left-origin context.
    static func draw(_ comp: LottieComposition, frame: Double, in cg: CGContext, rect: CGRect, options: LottieDrawOptions = .init()) {
        guard comp.width > 0, comp.height > 0 else { return }
        let s = min(rect.width / comp.width, rect.height / comp.height)
        cg.saveGState()
        cg.translateBy(x: rect.midX - comp.width * s / 2, y: rect.midY - comp.height * s / 2)
        cg.scaleBy(x: s, y: s)
        cg.clip(to: CGRect(x: 0, y: 0, width: comp.width, height: comp.height))
        var o = options
        o.budget = LottieDrawBudget()
        drawLayers(comp.layers, comp: comp, frame: frame, in: cg, options: o, scale: s, depth: 0)
        cg.restoreGState()
    }

    private static func drawLayers(_ layers: [LottieLayer], comp: LottieComposition, frame: Double, in cg: CGContext,
                                   options: LottieDrawOptions, scale: CGFloat, depth: Int) {
        guard depth < 12 else { return }
        var byIndex: [Int: LottieLayer] = [:]
        for l in layers { if let i = l.index { byIndex[i] = l } }
        // bottom → top
        var i = layers.count - 1
        while i >= 0 {
            let l = layers[i]
            defer { i -= 1 }
            if l.isMatte || l.hidden { continue }
            options.budget.layersLeft -= 1
            guard options.budget.layersLeft >= 0 else { return }
            guard frame >= l.inPoint, frame < l.outPoint else { continue }
            let local = (frame - l.start) / max(0.0001, l.stretch)
            var matte: LottieLayer?
            if l.matteMode != 0 {
                if let tp = l.matteParent { matte = byIndex[tp] } else if i > 0 { matte = layers[i - 1] }
            }
            if let matte, l.matteMode != 0 {
                drawMatted(l, matte: matte, mode: l.matteMode, byIndex: byIndex, comp: comp, frame: frame, in: cg,
                           options: options, scale: scale, depth: depth)
            } else {
                drawLayer(l, local: local, byIndex: byIndex, comp: comp, frame: frame, in: cg, options: options, scale: scale, depth: depth)
            }
        }
    }

    private static func worldMatrix(_ l: LottieLayer, frame: Double, byIndex: [Int: LottieLayer]) -> CGAffineTransform {
        var m = l.transform.matrix((frame - l.start) / max(0.0001, l.stretch))
        var p = l.parent
        var guardCount = 0
        while let pi = p, let pl = byIndex[pi], guardCount < 32 {
            m = m.concatenating(pl.transform.matrix((frame - pl.start) / max(0.0001, pl.stretch)))
            p = pl.parent
            guardCount += 1
        }
        return m
    }

    private static func drawLayer(_ l: LottieLayer, local: Double, byIndex: [Int: LottieLayer], comp: LottieComposition, frame: Double,
                                  in cg: CGContext, options: LottieDrawOptions, scale: CGFloat, depth: Int) {
        if l.type == 3 { return }                                   // null
        let opacity = l.transform.opacity.scalar(local) / 100
        guard opacity > 0.001 else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.concatenate(worldMatrix(l, frame: frame, byIndex: byIndex))
        if let bm = Lottie.blendMode(l.blend), bm != .normal { cg.setBlendMode(bm) }
        if !applyMasks(l, local: local, in: cg) { return }
        let group = opacity < 0.999 && (l.type == 0 || l.type == 4 || l.type == 5)
        if group { cg.setAlpha(CGFloat(opacity)); cg.beginTransparencyLayer(auxiliaryInfo: nil) } else { cg.setAlpha(CGFloat(opacity)) }
        switch l.type {
        case 0:
            if let ref = l.refId, let sub = comp.precomps[ref], !options.budget.active.contains(ref) {
                options.budget.active.insert(ref)
                defer { options.budget.active.remove(ref) }
                var t = local
                if let tm = l.timeRemap { t = tm.scalar(local) * comp.frameRate }
                let size = comp.precompSize[ref] ?? CGSize(width: comp.width, height: comp.height)
                cg.clip(to: CGRect(x: 0, y: 0, width: l.width > 0 ? l.width : size.width, height: l.height > 0 ? l.height : size.height))
                drawLayers(sub, comp: comp, frame: t, in: cg, options: options, scale: scale, depth: depth + 1)
            }
        case 1:
            cg.setFillColor(color(hex: l.solidColor))
            TitleInk.paint { cg.fill(CGRect(x: 0, y: 0, width: l.solidW, height: l.solidH)) }
        case 2:
            if let ref = l.refId, let img = comp.images[ref] {
                let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
                cg.saveGState()
                cg.translateBy(x: 0, y: r.height)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(img, in: r)
                cg.restoreGState()
            }
        case 4:
            drawShapes(l.shapes, frame: local, in: cg)
        case 5:
            drawText(l, frame: local, comp: comp, in: cg, options: options)
        default: break
        }
        if group { cg.endTransparencyLayer() }
    }

    /// Layer masks: add / subtract / intersect paths (feather is reported, not drawn). false = fully masked out.
    private static func applyMasks(_ l: LottieLayer, local: Double, in cg: CGContext) -> Bool {
        let active = l.masks.filter { $0.mode != "n" }
        guard !active.isEmpty else { return true }
        let big = CGRect(x: -1e5, y: -1e5, width: 2e5, height: 2e5)
        var path = CGMutablePath()
        var started = false
        for m in active {
            guard let pd = m.path.value(local) else { continue }
            let p = CGMutablePath()
            pd.add(to: p)
            var shape: CGPath = p
            if m.inverted { let inv = CGMutablePath(); inv.addRect(big); inv.addPath(p); shape = inv.copy(using: nil)!.normalized(using: .evenOdd) }
            switch m.mode {
            case "s":
                if !started { path.addRect(big); started = true }
                path = (path.subtracting(shape)).mutableCopy()!
            case "i":
                path = started ? path.intersection(shape).mutableCopy()! : shape.mutableCopy()!
                started = true
            default:
                path = started ? path.union(shape).mutableCopy()! : shape.mutableCopy()!
                started = true
            }
        }
        if path.isEmpty { return false }
        cg.addPath(path)
        cg.clip()
        return true
    }

    // MARK: track mattes

    private static func drawMatted(_ l: LottieLayer, matte: LottieLayer, mode: Int, byIndex: [Int: LottieLayer], comp: LottieComposition,
                                   frame: Double, in cg: CGContext, options: LottieDrawOptions, scale: CGFloat, depth: Int) {
        // render the matte into an offscreen buffer the size of the device clip, then clip to it
        let ctm = cg.ctm
        let box = cg.boundingBoxOfClipPath.applying(ctm).integral
        guard box.width >= 1, box.height >= 1, box.width * box.height < 9_000_000 else {
            drawLayer(l, local: (frame - l.start) / max(0.0001, l.stretch), byIndex: byIndex, comp: comp, frame: frame, in: cg,
                      options: options, scale: scale, depth: depth)
            return
        }
        let w = Int(box.width), h = Int(box.height)
        guard let mctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        // same user space as `cg`, offset to the buffer
        mctx.translateBy(x: -box.minX, y: -box.minY)
        mctx.concatenate(ctm)
        let ml = (frame - matte.start) / max(0.0001, matte.stretch)
        if frame >= matte.inPoint, frame < matte.outPoint {
            drawLayer(matte, local: ml, byIndex: byIndex, comp: comp, frame: frame, in: mctx, options: options, scale: scale, depth: depth)
        }
        guard let mdata = mctx.data else { return }
        let px = mdata.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var gray = [UInt8](repeating: 0, count: w * h)
        let luma = mode == 3 || mode == 4, invert = mode == 2 || mode == 4
        // bitmap memory row 0 is the top row, as in an image
        for y in 0..<h {
            let src = y * w * 4
            for x in 0..<w {
                let o = src + x * 4
                var v: Int
                if luma {
                    let a = Int(px[o + 3])
                    v = a == 0 ? 0 : (Int(px[o]) * 54 + Int(px[o + 1]) * 183 + Int(px[o + 2]) * 19) >> 8
                } else { v = Int(px[o + 3]) }
                if invert { v = 255 - v }
                gray[y * w + x] = UInt8(v)
            }
        }
        _ = px
        guard let prov = CGDataProvider(data: Data(gray) as CFData),
              let mask = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                 provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        cg.saveGState()
        // clip in device space
        let inv = ctm.inverted()
        cg.concatenate(inv)
        cg.clip(to: box, mask: mask)
        cg.concatenate(ctm)
        drawLayer(l, local: (frame - l.start) / max(0.0001, l.stretch), byIndex: byIndex, comp: comp, frame: frame, in: cg,
                  options: options, scale: scale, depth: depth)
        cg.restoreGState()
    }

    // MARK: shapes

    private enum Op {
        case fill(CGPath, CGColor, Bool)
        case stroke(CGPath, CGColor, CGFloat, CGLineCap, CGLineJoin, CGFloat, [CGFloat], CGFloat)
        case gradient(CGPath, CGGradient, Int, CGPoint, CGPoint, Bool, CGFloat?, CGFloat)
        case group([Op], CGFloat)
    }

    private static func drawShapes(_ items: [LottieShape], frame: Double, in cg: CGContext) {
        let (ops, _) = build(items, frame: frame, transform: .identity)
        run(ops, in: cg)
    }

    /// Returns the draw ops of a group (list order = top first) and the paths it contributes to styles above it.
    private static func build(_ items: [LottieShape], frame f: Double, transform: CGAffineTransform) -> ([Op], [CGPath]) {
        var paths: [CGPath] = []                       // in the coordinates of the enclosing group's parent
        var ops: [Op] = []
        for item in items {
            switch item {
            case .group(let sub, let tr, let hidden):
                if hidden { continue }
                let m = tr.matrix(f).concatenating(transform)
                let (subOps, subPaths) = build(sub, frame: f, transform: m)
                let o = tr.opacity.scalar(f) / 100
                if o > 0.001 { ops.append(.group(subOps, CGFloat(o))) }
                paths.append(contentsOf: subPaths)
            case .rect(let p, let s, let r, _):
                let c = p.value(f), sz = s.value(f)
                let rr = CGRect(x: c[safe: 0] - sz[safe: 0] / 2, y: c[safe: 1] - (sz.count > 1 ? sz[safe: 1] : sz[safe: 0]) / 2, width: sz[safe: 0], height: sz.count > 1 ? sz[safe: 1] : sz[safe: 0])
                let rad = min(r.scalar(f), min(rr.width, rr.height) / 2)
                var t = transform
                paths.append(rad > 0 ? CGPath(roundedRect: rr, cornerWidth: rad, cornerHeight: rad, transform: &t) : CGPath(rect: rr, transform: &t))
            case .ellipse(let p, let s, _):
                let c = p.value(f), sz = s.value(f)
                var t = transform
                paths.append(CGPath(ellipseIn: CGRect(x: c[safe: 0] - sz[safe: 0] / 2, y: c[safe: 1] - (sz.count > 1 ? sz[safe: 1] : sz[safe: 0]) / 2,
                                                      width: sz[safe: 0], height: sz.count > 1 ? sz[safe: 1] : sz[safe: 0]), transform: &t))
            case .star(let type, let p, let pt, let r, let ir, let or, _):
                let c = p.value(f), n = min(1000, max(3, Int(pt.scalar(f).rounded()))), rot = (r.scalar(f) - 90) * .pi / 180
                let path = CGMutablePath()
                let count = type == 1 ? n * 2 : n
                for k in 0..<count {
                    let rad = type == 1 ? (k % 2 == 0 ? or.scalar(f) : ir.scalar(f)) : or.scalar(f)
                    let a = rot + Double(k) * 2 * .pi / Double(count)
                    let pnt = CGPoint(x: c[safe: 0] + rad * cos(a), y: c[safe: 1] + rad * sin(a))
                    if k == 0 { path.move(to: pnt, transform: transform) } else { path.addLine(to: pnt, transform: transform) }
                }
                path.closeSubpath()
                paths.append(path)
            case .path(let pv, _):
                if let d = pv.value(f) { let p = CGMutablePath(); d.add(to: p, transform); paths.append(p) }
            case .fill(let c, let o, let eo):
                let all = merged(paths)
                ops.append(.fill(all, color(c.value(f), alpha: o.scalar(f) / 100), eo))
            case .stroke(let c, let o, let w, let cap, let join, let ml, let dashes):
                var dash: [CGFloat] = [], phase: CGFloat = 0
                for (n, v) in dashes { if n == "o" { phase = CGFloat(v.scalar(f)) } else { dash.append(CGFloat(v.scalar(f))) } }
                let sc = sqrt(abs(transform.a * transform.d - transform.b * transform.c))
                ops.append(.stroke(merged(paths), color(c.value(f), alpha: o.scalar(f) / 100), CGFloat(w.scalar(f)) * (sc > 0 ? sc : 1),
                                   cap == 1 ? .butt : cap == 3 ? .square : .round, join == 1 ? .miter : join == 3 ? .bevel : .round,
                                   CGFloat(ml), dash.map { $0 * (sc > 0 ? sc : 1) }, phase))
            case .gradient(let stroke, let type, let stops, let colors, let s, let e, let o, let w, let eo):
                guard let g = gradient(colors.value(f), stops: stops) else { continue }
                let sp = s.value(f), ep = e.value(f)
                ops.append(.gradient(merged(paths), g, type, CGPoint(x: sp[safe: 0], y: sp[safe: 1]).applying(transform),
                                     CGPoint(x: ep[safe: 0], y: ep[safe: 1]).applying(transform), eo,
                                     stroke ? CGFloat(w?.scalar(f) ?? 1) : nil, CGFloat(o.scalar(f) / 100)))
            case .trim(let s, let e, let o, _):
                let st = s.scalar(f) / 100, en = e.scalar(f) / 100, off = o.scalar(f) / 360
                paths = paths.map { trim($0, start: st, end: en, offset: off) }
            case .transform, .unsupported:
                break
            }
        }
        return (ops, paths)
    }

    private static func merged(_ paths: [CGPath]) -> CGPath {
        if paths.count == 1 { return paths[0] }
        let m = CGMutablePath()
        for p in paths { m.addPath(p) }
        return m
    }

    /// Draws ops bottom → top (reverse of list order).
    private static func run(_ ops: [Op], in cg: CGContext) {
        for op in ops.reversed() {
            switch op {
            case .fill(let p, let c, let eo):
                cg.addPath(p); cg.setFillColor(c); TitleInk.paint { cg.fillPath(using: eo ? .evenOdd : .winding) }
            case .stroke(let p, let c, let w, let cap, let join, let ml, let dash, let phase):
                guard w > 0 else { continue }
                cg.saveGState()
                cg.addPath(p); cg.setStrokeColor(c); cg.setLineWidth(w); cg.setLineCap(cap); cg.setLineJoin(join); cg.setMiterLimit(ml)
                if !dash.isEmpty { cg.setLineDash(phase: phase, lengths: dash) }
                TitleInk.paint { cg.strokePath() }
                cg.restoreGState()
            case .gradient(let p, let g, let type, let a, let b, let eo, let strokeW, let alpha):
                cg.saveGState()
                cg.setAlpha(alpha)
                cg.addPath(p)
                if let strokeW { cg.setLineWidth(strokeW); cg.replacePathWithStrokedPath(); cg.clip() } else { cg.clip(using: eo ? .evenOdd : .winding) }
                if type == 2 {
                    TitleInk.paint {
                        cg.drawRadialGradient(g, startCenter: a, startRadius: 0, endCenter: a, endRadius: hypot(b.x - a.x, b.y - a.y),
                                              options: [.drawsAfterEndLocation])
                    }
                } else {
                    cg.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                cg.restoreGState()
            case .group(let sub, let alpha):
                if alpha < 0.999 {
                    cg.saveGState(); cg.setAlpha(alpha); cg.beginTransparencyLayer(auxiliaryInfo: nil)
                    run(sub, in: cg)
                    cg.endTransparencyLayer(); cg.restoreGState()
                } else { run(sub, in: cg) }
            }
        }
    }

    private static func gradient(_ k: [Double], stops n: Int) -> CGGradient? {
        guard n >= 1, k.count >= n * 4 else { return nil }
        var comps: [CGFloat] = [], locs: [CGFloat] = []
        let alphaPairs = (k.count - n * 4) / 2
        for i in 0..<n {
            let pos = k[i * 4]
            var a = 1.0
            if alphaPairs > 0 {
                // nearest alpha stop (linear between the two around pos)
                var prev = (k[n * 4], k[n * 4 + 1])
                a = prev.1
                for j in 0..<alphaPairs {
                    let p = (k[n * 4 + j * 2], k[n * 4 + j * 2 + 1])
                    if p.0 >= pos {
                        a = p.0 == prev.0 ? p.1 : prev.1 + (p.1 - prev.1) * (pos - prev.0) / (p.0 - prev.0)
                        break
                    }
                    prev = p; a = p.1
                }
            }
            comps += [CGFloat(k[i * 4 + 1]), CGFloat(k[i * 4 + 2]), CGFloat(k[i * 4 + 3]), CGFloat(a)]
            locs.append(CGFloat(pos))
        }
        return CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: comps, locations: locs, count: n)
    }

    /// Trim paths: keep the [start, end] fraction of the path length (offset in turns).
    static func trim(_ path: CGPath, start: Double, end: Double, offset: Double) -> CGPath {
        var s = start + offset, e = end + offset
        if abs(e - s) >= 0.9999 { return path }
        if s > e { swap(&s, &e) }
        if e - s <= 0.0001 { return CGMutablePath() }
        // flatten into polylines
        var polys: [[CGPoint]] = []
        var cur: [CGPoint] = []
        var last = CGPoint.zero, startPt = CGPoint.zero
        path.applyWithBlock { el in
            let e = el.pointee
            switch e.type {
            case .moveToPoint:
                if cur.count > 1 { polys.append(cur) }
                cur = [e.points[0]]; last = e.points[0]; startPt = last
            case .addLineToPoint:
                cur.append(e.points[0]); last = e.points[0]
            case .addQuadCurveToPoint:
                let c = e.points[0], p = e.points[1]
                for k in 1...12 { let t = CGFloat(k) / 12; let u = 1 - t
                    cur.append(CGPoint(x: u * u * last.x + 2 * u * t * c.x + t * t * p.x, y: u * u * last.y + 2 * u * t * c.y + t * t * p.y)) }
                last = p
            case .addCurveToPoint:
                let c1 = e.points[0], c2 = e.points[1], p = e.points[2]
                for k in 1...16 { let t = CGFloat(k) / 16; let u = 1 - t
                    cur.append(CGPoint(x: u*u*u*last.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*p.x,
                                       y: u*u*u*last.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*p.y)) }
                last = p
            case .closeSubpath:
                cur.append(startPt); last = startPt
            @unknown default: break
            }
        }
        if cur.count > 1 { polys.append(cur) }
        var lengths: [CGFloat] = []
        var total: CGFloat = 0
        for poly in polys { for k in 1..<poly.count { let d = hypot(poly[k].x - poly[k-1].x, poly[k].y - poly[k-1].y); lengths.append(d); total += d } }
        guard total > 0 else { return path }
        func segment(_ a: CGFloat, _ b: CGFloat, into out: CGMutablePath) {
            var acc: CGFloat = 0, li = 0, drawing = false
            for poly in polys {
                drawing = false
                for k in 1..<poly.count {
                    let d = lengths[li]; li += 1
                    let p0 = poly[k - 1], p1 = poly[k]
                    let s0 = acc, s1 = acc + d
                    acc = s1
                    if s1 < a || s0 > b || d == 0 { drawing = false; continue }
                    let t0 = max(0, (a - s0) / d), t1 = min(1, (b - s0) / d)
                    let q0 = CGPoint(x: p0.x + (p1.x - p0.x) * t0, y: p0.y + (p1.y - p0.y) * t0)
                    let q1 = CGPoint(x: p0.x + (p1.x - p0.x) * t1, y: p0.y + (p1.y - p0.y) * t1)
                    if !drawing { out.move(to: q0); drawing = true }
                    out.addLine(to: q1)
                }
            }
        }
        let out = CGMutablePath()
        let sN = s - floor(s), eN = sN + (e - s)
        if eN <= 1 { segment(CGFloat(sN) * total, CGFloat(eN) * total, into: out) }
        else { segment(CGFloat(sN) * total, total, into: out); segment(0, CGFloat(eN - 1) * total, into: out) }
        return out
    }

    // MARK: text

    private static func drawText(_ l: LottieLayer, frame: Double, comp: LottieComposition, in cg: CGContext, options: LottieDrawOptions) {
        guard var doc = l.textDoc(frame) else { return }
        if let t = options.texts[l.name] { doc.text = t.replacingOccurrences(of: "\n", with: "\r") }
        let font = makeFont(doc.font, size: doc.size, comp: comp)
        var fill: CGColor? = doc.fill.map { color($0, alpha: 1) }
        if let c = options.textColors[l.name] { fill = c }
        let lines = doc.text.components(separatedBy: "\r")
        var y: CGFloat = 0
        let boxed = doc.boxSize != nil && doc.boxPos != nil
        var box = CGRect.zero
        if boxed, let ps = doc.boxPos, let sz = doc.boxSize, sz.count >= 2, ps.count >= 2 {
            box = CGRect(x: ps[safe: 0], y: ps[safe: 1], width: sz[safe: 0], height: sz[safe: 1])
            y = box.minY + CGFloat(doc.size) * 0.8
        }
        // wrap inside paragraph boxes
        var shown: [String] = []
        if boxed {
            for line in lines { shown.append(contentsOf: wrap(line, font: font, tracking: doc.tracking, width: box.width)) }
        } else { shown = lines }
        for line in shown {
            var attrs: [NSAttributedString.Key: Any] = [.font: font]
            if doc.tracking != 0 { attrs[.kern] = CGFloat(doc.tracking * doc.size / 1000) }
            if let fill { attrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = fill }
            let ct = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attrs))
            let w = CTLineGetTypographicBounds(ct, nil, nil, nil)
            var x: CGFloat
            if boxed {
                x = doc.justify == 1 ? box.maxX - w : doc.justify == 2 ? box.midX - w / 2 : box.minX
            } else {
                x = doc.justify == 1 ? -w : doc.justify == 2 ? -w / 2 : 0
            }
            cg.saveGState()
            cg.translateBy(x: x, y: y)
            cg.scaleBy(x: 1, y: -1)                    // CoreText draws y-up
            cg.textPosition = .zero
            if let sc = doc.stroke, doc.strokeWidth > 0 {
                let strokeAttrs: [NSAttributedString.Key: Any] = [.font: font,
                    NSAttributedString.Key(kCTStrokeColorAttributeName as String): color(sc, alpha: 1),
                    NSAttributedString.Key(kCTStrokeWidthAttributeName as String): CGFloat(doc.strokeWidth / doc.size * 100 * 2)]
                let sl = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: strokeAttrs))
                if !doc.strokeOver { TitleInk.line(sl, cg); cg.textPosition = .zero }
                if fill != nil { TitleInk.line(ct, cg) }
                if doc.strokeOver { cg.textPosition = .zero; TitleInk.line(sl, cg) }
            } else if fill != nil {
                TitleInk.line(ct, cg)
            }
            cg.restoreGState()
            y += CGFloat(doc.lineHeight)
        }
    }

    private static func wrap(_ s: String, font: CTFont, tracking: Double, width: CGFloat) -> [String] {
        guard width > 0 else { return [s] }
        let words = s.split(separator: " ", omittingEmptySubsequences: false)
        var lines: [String] = [], cur = ""
        func w(_ t: String) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: font])), nil, nil, nil))
        }
        for word in words {
            let next = cur.isEmpty ? String(word) : cur + " " + word
            if w(next) > width, !cur.isEmpty { lines.append(cur); cur = String(word) } else { cur = next }
        }
        lines.append(cur)
        return lines
    }

    static func makeFont(_ name: String, size: Double, comp: LottieComposition) -> CTFont {
        let sz = CGFloat(max(1, size))
        let f = CTFontCreateWithName(name as CFString, sz, nil)
        if (CTFontCopyPostScriptName(f) as String) == name { return f }
        if let fam = comp.fonts[name] {
            let desc = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: fam.family,
                                                             kCTFontStyleNameAttribute: fam.style] as CFDictionary)
            let g = CTFontCreateWithFontDescriptor(desc, sz, nil)
            if (CTFontCopyFamilyName(g) as String) == fam.family { return g }
        }
        return CTFontCreateWithName("Helvetica Neue" as CFString, sz, nil)
    }

    /// Whether the font a text layer asks for is installed (for the import report).
    static func hasFont(_ name: String, comp: LottieComposition) -> Bool {
        let f = CTFontCreateWithName(name as CFString, 12, nil)
        if (CTFontCopyPostScriptName(f) as String) == name { return true }
        if let fam = comp.fonts[name] {
            let g = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: fam.family] as CFDictionary), 12, nil)
            return (CTFontCopyFamilyName(g) as String) == fam.family
        }
        return false
    }

    // MARK: colours

    static func color(_ v: [Double], alpha: Double) -> CGColor {
        // Lottie colours are 0…1 (old exports 0…255)
        var c = v
        if c.prefix(3).contains(where: { $0 > 1 }) { c = c.map { $0 / 255 } }
        let a = (c.count > 3 ? c[3] : 1) * alpha
        return CGColor(srgbRed: CGFloat(c[safe: 0]), green: CGFloat(c[safe: 1]), blue: CGFloat(c[safe: 2]), alpha: CGFloat(max(0, min(1, a))))
    }

    static func color(hex: String) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count >= 6, let v = UInt32(s.prefix(6), radix: 16) else { return CGColor(gray: 0, alpha: 1) }
        return CGColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

private extension Array where Element == Double {
    subscript(safe i: Int) -> Double { i < count ? self[i] : 0 }
}
