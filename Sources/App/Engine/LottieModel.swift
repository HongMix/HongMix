import Foundation
import CoreGraphics
import ImageIO

// Lottie (Bodymovin JSON, exported from After Effects) — model and keyframe maths.
// Own code (no third-party renderer): parsed once into immutable values, then drawn frame by frame by
// LottieRenderer with CoreGraphics on the title render thread. Features outside the supported subset are
// listed in `warnings` so the import report can say what will look different.

// MARK: - Keyframed values

struct LottieKeyframe {
    var t: Double
    var s: [Double]
    var e: [Double]?                     // old exports carry the end value on the keyframe
    var ox: [Double], oy: [Double], ix: [Double], iy: [Double]
    var hold: Bool
    var to: [Double]?, ti: [Double]?     // spatial tangents (position)
}

struct LottieValue {
    var fixed: [Double]
    var keys: [LottieKeyframe]

    static let zero = LottieValue(fixed: [0], keys: [])
    static func const(_ v: [Double]) -> LottieValue { LottieValue(fixed: v, keys: []) }

    init(fixed: [Double], keys: [LottieKeyframe]) { self.fixed = fixed; self.keys = keys }

    /// `{"a":0,"k":…}` / `{"a":1,"k":[keyframes]}` / bare number or array.
    init(_ any: Any?, default d: [Double]) {
        fixed = d; keys = []
        guard let any else { return }
        if let n = any as? Double { fixed = [n]; return }
        if let a = any as? [Double] { fixed = a; return }
        guard let o = any as? [String: Any] else { return }
        let k = o["k"]
        if let n = k as? Double { fixed = [n]; return }
        if let a = k as? [Double] { fixed = a; return }
        guard let list = k as? [[String: Any]], !list.isEmpty else { return }
        keys = list.compactMap { kf in
            guard let t = Lottie.num(kf["t"]) else { return nil }
            let s = Lottie.nums(kf["s"]) ?? []
            func ease(_ key: String) -> ([Double], [Double]) {
                let o = kf[key] as? [String: Any]
                return (Lottie.nums(o?["x"]) ?? [Lottie.num(o?["x"]) ?? (key == "o" ? 0 : 1)],
                        Lottie.nums(o?["y"]) ?? [Lottie.num(o?["y"]) ?? (key == "o" ? 0 : 1)])
            }
            let (ox, oy) = ease("o"), (ix, iy) = ease("i")
            return LottieKeyframe(t: t, s: s, e: Lottie.nums(kf["e"]), ox: ox, oy: oy, ix: ix, iy: iy,
                                  hold: (Lottie.num(kf["h"]) ?? 0) == 1, to: Lottie.nums(kf["to"]), ti: Lottie.nums(kf["ti"]))
        }.sorted { $0.t < $1.t }
        // older exports (Bodymovin 4): the last keyframe has only a time; its value is the previous one's end
        for i in keys.indices where keys[i].s.isEmpty {
            keys[i].s = i > 0 ? (keys[i - 1].e ?? keys[i - 1].s) : d
        }
        keys.removeAll { $0.s.isEmpty }
        if fixed.isEmpty { fixed = d }
        if keys.count == 1 { fixed = keys[0].s; keys = [] }
        else if let first = keys.first { fixed = first.s }
    }

    /// Never shorter than the value's own size, so a renderer reading [0] / [1] can't run off the end.
    func value(_ f: Double) -> [Double] {
        let v = rawValue(f)
        let n = max(fixed.count, keys.first?.s.count ?? 0, 1)
        if v.count >= n { return v }
        return v + Array(repeating: v.last ?? 0, count: n - v.count)
    }

    private func rawValue(_ f: Double) -> [Double] {
        guard let first = keys.first else { return fixed }
        if f <= first.t { return first.s }
        for i in 0..<(keys.count - 1) {
            let a = keys[i], b = keys[i + 1]
            guard f < b.t else { continue }
            let end = a.e ?? b.s
            if a.hold || end.isEmpty { return a.s }
            let x = (f - a.t) / max(1e-9, b.t - a.t)
            var out = [Double](repeating: 0, count: min(a.s.count, end.count))
            for d in 0..<out.count {
                let p = Lottie.ease(x, ox: a.ox[safeAt: d], oy: a.oy[safeAt: d], ix: a.ix[safeAt: d], iy: a.iy[safeAt: d])
                out[d] = a.s[d] + (end[d] - a.s[d]) * p
            }
            // spatial bezier for 2D/3D positions
            if let to = a.to, let ti = a.ti, out.count >= 2, to.count >= 2, ti.count >= 2,
               to.contains(where: { $0 != 0 }) || ti.contains(where: { $0 != 0 }) {
                let p = Lottie.ease(x, ox: a.ox[safeAt: 0], oy: a.oy[safeAt: 0], ix: a.ix[safeAt: 0], iy: a.iy[safeAt: 0])
                for d in 0..<2 {
                    let p0 = a.s[d], p1 = a.s[d] + to[d], p2 = end[d] + ti[d], p3 = end[d]
                    let u = 1 - p
                    out[d] = u * u * u * p0 + 3 * u * u * p * p1 + 3 * u * p * p * p2 + p * p * p * p3
                }
            }
            return out
        }
        let last = keys[keys.count - 1]
        return last.e ?? last.s
    }

    func scalar(_ f: Double) -> Double { value(f).first ?? 0 }
}

private extension Array where Element == Double {
    subscript(safeAt i: Int) -> Double? { i < count ? self[i] : last }
}

// MARK: - Bezier paths

struct LottiePathData {
    var v: [CGPoint], i: [CGPoint], o: [CGPoint], closed: Bool

    init?(_ any: Any?) {
        guard let d = any as? [String: Any], let vv = d["v"] as? [[Double]] else { return nil }
        func pts(_ k: String) -> [CGPoint] { ((d[k] as? [[Double]]) ?? []).map { CGPoint(x: $0[safe0: 0], y: $0[safe0: 1]) } }
        v = vv.map { CGPoint(x: $0[safe0: 0], y: $0[safe0: 1]) }
        i = pts("i"); o = pts("o")
        if i.count != v.count { i = Array(repeating: .zero, count: v.count) }
        if o.count != v.count { o = Array(repeating: .zero, count: v.count) }
        closed = (d["c"] as? Bool) ?? false
    }

    init(v: [CGPoint], i: [CGPoint], o: [CGPoint], closed: Bool) { self.v = v; self.i = i; self.o = o; self.closed = closed }

    func lerp(_ b: LottiePathData, _ p: Double) -> LottiePathData {
        guard b.v.count == v.count else { return p < 1 ? self : b }
        func m(_ x: [CGPoint], _ y: [CGPoint]) -> [CGPoint] {
            zip(x, y).map { CGPoint(x: $0.x + ($1.x - $0.x) * p, y: $0.y + ($1.y - $0.y) * p) }
        }
        return LottiePathData(v: m(v, b.v), i: m(i, b.i), o: m(o, b.o), closed: closed)
    }

    func add(to path: CGMutablePath, _ t: CGAffineTransform = .identity) {
        guard let first = v.first else { return }
        path.move(to: first, transform: t)
        let n = v.count
        for k in 1..<max(1, n) where n > 1 {
            path.addCurve(to: v[k], control1: v[k - 1] + o[k - 1], control2: v[k] + i[k], transform: t)
        }
        if closed, n > 1 {
            path.addCurve(to: v[0], control1: v[n - 1] + o[n - 1], control2: v[0] + i[0], transform: t)
            path.closeSubpath()
        }
    }
}

private extension Array where Element == Double {
    subscript(safe0 i: Int) -> Double { i < count ? self[i] : 0 }
}

private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }

struct LottiePathValue {
    var fixed: LottiePathData?
    var keys: [(t: Double, s: LottiePathData, e: LottiePathData?, ox: Double, oy: Double, ix: Double, iy: Double, hold: Bool)]

    init(_ any: Any?) {
        fixed = nil; keys = []
        guard let o = any as? [String: Any] else { return }
        let k = o["k"]
        if let d = LottiePathData(k) { fixed = d; return }
        guard let list = k as? [[String: Any]] else { return }
        for kf in list {
            guard let t = Lottie.num(kf["t"]) else { continue }
            let s = LottiePathData((kf["s"] as? [Any])?.first)
            let e = LottiePathData((kf["e"] as? [Any])?.first)
            let oo = kf["o"] as? [String: Any], ii = kf["i"] as? [String: Any]
            guard let s else { continue }
            keys.append((t, s, e, Lottie.num(oo?["x"]) ?? Lottie.nums(oo?["x"])?.first ?? 0,
                         Lottie.num(oo?["y"]) ?? Lottie.nums(oo?["y"])?.first ?? 0,
                         Lottie.num(ii?["x"]) ?? Lottie.nums(ii?["x"])?.first ?? 1,
                         Lottie.num(ii?["y"]) ?? Lottie.nums(ii?["y"])?.first ?? 1,
                         (Lottie.num(kf["h"]) ?? 0) == 1))
        }
        keys.sort { $0.t < $1.t }
        fixed = keys.first?.s
    }

    func value(_ f: Double) -> LottiePathData? {
        guard let first = keys.first else { return fixed }
        if f <= first.t { return first.s }
        for n in 0..<(keys.count - 1) {
            let a = keys[n], b = keys[n + 1]
            guard f < b.t else { continue }
            if a.hold { return a.s }
            let x = (f - a.t) / max(1e-9, b.t - a.t)
            return a.s.lerp(a.e ?? b.s, Lottie.ease(x, ox: a.ox, oy: a.oy, ix: a.ix, iy: a.iy))
        }
        return keys[keys.count - 1].e ?? keys[keys.count - 1].s
    }
}

// MARK: - Layers and shapes

struct LottieTransform {
    var anchor = LottieValue.const([0, 0])
    var position = LottieValue.const([0, 0])
    var posX: LottieValue?, posY: LottieValue?      // separated dimensions
    var scale = LottieValue.const([100, 100])
    var rotation = LottieValue.zero
    var opacity = LottieValue.const([100])
    var skew = LottieValue.zero, skewAxis = LottieValue.zero

    init() {}
    init(_ any: Any?) {
        guard let d = any as? [String: Any] else { return }
        anchor = LottieValue(d["a"], default: [0, 0])
        if let p = d["p"] as? [String: Any], (p["s"] as? Bool) == true || p["x"] != nil && p["k"] == nil {
            posX = LottieValue(p["x"], default: [0]); posY = LottieValue(p["y"], default: [0])
        } else {
            position = LottieValue(d["p"], default: [0, 0])
        }
        scale = LottieValue(d["s"], default: [100, 100])
        rotation = LottieValue(d["r"] ?? d["rz"], default: [0])
        opacity = LottieValue(d["o"], default: [100])
        skew = LottieValue(d["sk"], default: [0]); skewAxis = LottieValue(d["sa"], default: [0])
    }

    func matrix(_ f: Double) -> CGAffineTransform {
        let a = anchor.value(f)
        let p: [Double] = posX.map { [$0.scalar(f), posY?.scalar(f) ?? 0] } ?? position.value(f)
        let s = scale.value(f)
        let r = rotation.scalar(f)
        var m = CGAffineTransform(translationX: -CGFloat(a[safe0: 0]), y: -CGFloat(a[safe0: 1]))
        m = m.concatenating(CGAffineTransform(scaleX: CGFloat(s[safe0: 0] / 100), y: CGFloat((s.count > 1 ? s[1] : s[safe0: 0]) / 100)))
        let sk = skew.scalar(f)
        if sk != 0 {
            let ax = skewAxis.scalar(f) * .pi / 180
            let t = CGFloat(tan(-sk * .pi / 180))
            m = m.concatenating(CGAffineTransform(rotationAngle: CGFloat(ax)))
                 .concatenating(CGAffineTransform(a: 1, b: 0, c: t, d: 1, tx: 0, ty: 0))
                 .concatenating(CGAffineTransform(rotationAngle: CGFloat(-ax)))
        }
        if r != 0 { m = m.concatenating(CGAffineTransform(rotationAngle: CGFloat(r * .pi / 180))) }
        return m.concatenating(CGAffineTransform(translationX: CGFloat(p[safe0: 0]), y: CGFloat(p[safe0: 1])))
    }
}

indirect enum LottieShape {
    case group(items: [LottieShape], transform: LottieTransform, hidden: Bool)
    case rect(p: LottieValue, s: LottieValue, r: LottieValue, reversed: Bool)
    case ellipse(p: LottieValue, s: LottieValue, reversed: Bool)
    case star(type: Int, p: LottieValue, pt: LottieValue, r: LottieValue, ir: LottieValue, or: LottieValue, reversed: Bool)
    case path(LottiePathValue, reversed: Bool)
    case fill(color: LottieValue, opacity: LottieValue, evenOdd: Bool)
    case stroke(color: LottieValue, opacity: LottieValue, width: LottieValue, cap: Int, join: Int, miter: Double, dashes: [(String, LottieValue)])
    case gradient(stroke: Bool, type: Int, stops: Int, colors: LottieValue, start: LottieValue, end: LottieValue,
                  opacity: LottieValue, width: LottieValue?, evenOdd: Bool)
    case trim(start: LottieValue, end: LottieValue, offset: LottieValue, individually: Bool)
    case transform(LottieTransform)
    case unsupported(String)
}

struct LottieMask {
    var mode: String                     // a add, s subtract, i intersect, n none
    var path: LottiePathValue
    var opacity: LottieValue
    var inverted: Bool
}

struct LottieTextDoc {
    var t: Double
    var text: String
    var font: String
    var size: Double
    var justify: Int                     // 0 left, 1 right, 2 center
    var fill: [Double]?
    var stroke: [Double]?
    var strokeWidth: Double
    var strokeOver: Bool
    var lineHeight: Double
    var tracking: Double
    var boxPos: [Double]?
    var boxSize: [Double]?
}

final class LottieLayer {
    let type: Int                        // 0 precomp 1 solid 2 image 3 null 4 shape 5 text
    let name: String
    let index: Int?
    let parent: Int?
    let inPoint: Double, outPoint: Double, start: Double, stretch: Double
    let transform: LottieTransform
    let hidden: Bool
    let matteMode: Int                   // tt: 0 none, 1 alpha, 2 alpha inverted, 3 luma, 4 luma inverted
    let isMatte: Bool                    // td
    let matteParent: Int?                // tp (newer exports)
    let blend: Int
    let masks: [LottieMask]
    let shapes: [LottieShape]
    let refId: String?
    let width: Double, height: Double
    let timeRemap: LottieValue?
    let solidColor: String
    let texts: [LottieTextDoc]

    init(_ d: [String: Any], warn: (String) -> Void) {
        type = Int(Lottie.num(d["ty"]) ?? -1)
        name = (d["nm"] as? String) ?? ""
        index = Lottie.num(d["ind"]).map(Int.init)
        parent = Lottie.num(d["parent"]).map(Int.init)
        inPoint = Lottie.num(d["ip"]) ?? 0
        outPoint = Lottie.num(d["op"]) ?? 1e9
        start = Lottie.num(d["st"]) ?? 0
        stretch = Lottie.num(d["sr"]) ?? 1
        transform = LottieTransform(d["ks"])
        hidden = (d["hd"] as? Bool) ?? false
        matteMode = Int(Lottie.num(d["tt"]) ?? 0)
        isMatte = (Lottie.num(d["td"]) ?? 0) != 0
        matteParent = Lottie.num(d["tp"]).map(Int.init)
        blend = Int(Lottie.num(d["bm"]) ?? 0)
        refId = d["refId"] as? String
        width = Lottie.num(d["w"]) ?? 0
        height = Lottie.num(d["h"]) ?? 0
        timeRemap = d["tm"] != nil ? LottieValue(d["tm"], default: [0]) : nil
        solidColor = (d["sc"] as? String) ?? "#000000"
        if type == 1 { solidW = Lottie.num(d["sw"]) ?? 0; solidH = Lottie.num(d["sh"]) ?? 0 } else { solidW = 0; solidH = 0 }
        masks = ((d["masksProperties"] as? [[String: Any]]) ?? []).map {
            if Lottie.num(($0["f"] as? [String: Any])?["k"]).map({ $0 != 0 }) == true { warn("mask feather") }
            return LottieMask(mode: ($0["mode"] as? String) ?? "a", path: LottiePathValue($0["pt"]),
                              opacity: LottieValue($0["o"], default: [100]), inverted: ($0["inv"] as? Bool) ?? false)
        }
        shapes = ((d["shapes"] as? [[String: Any]]) ?? []).map { Lottie.shape($0, warn: warn) }
        var docs: [LottieTextDoc] = []
        if let t = d["t"] as? [String: Any] {
            if let anim = t["a"] as? [Any], !anim.isEmpty { warn("text animators") }
            if let dd = t["d"] as? [String: Any], let ks = dd["k"] as? [[String: Any]] {
                for k in ks {
                    guard let s = k["s"] as? [String: Any] else { continue }
                    docs.append(LottieTextDoc(
                        t: Lottie.num(k["t"]) ?? 0,
                        text: ((s["t"] as? String) ?? "").replacingOccurrences(of: "\u{3}", with: "\r"),
                        font: (s["f"] as? String) ?? "",
                        size: Lottie.num(s["s"]) ?? 36,
                        justify: Int(Lottie.num(s["j"]) ?? 0),
                        fill: Lottie.nums(s["fc"]), stroke: Lottie.nums(s["sc"]),
                        strokeWidth: Lottie.num(s["sw"]) ?? 0, strokeOver: (s["of"] as? Bool) ?? false,
                        lineHeight: Lottie.num(s["lh"]) ?? (Lottie.num(s["s"]) ?? 36) * 1.2,
                        tracking: Lottie.num(s["tr"]) ?? 0,
                        boxPos: Lottie.nums(s["ps"]), boxSize: Lottie.nums(s["sz"])))
                }
            }
        }
        texts = docs.sorted { $0.t < $1.t }
        if (Lottie.num(d["ddd"]) ?? 0) == 1 { warn("3D layers") }
        if let ef = d["ef"] as? [Any], !ef.isEmpty { warn("effects") }
        if let sy = d["sy"] as? [Any], !sy.isEmpty { warn("layer styles") }
        if blend != 0 && Lottie.blendMode(blend) == nil { warn("blend mode \(blend)") }
    }
    let solidW: Double, solidH: Double

    /// Text shown at frame `f` (local layer time).
    func textDoc(_ f: Double) -> LottieTextDoc? {
        var cur = texts.first
        for d in texts where d.t <= f { cur = d }
        return cur
    }
}

final class LottieComposition {
    let width: Double, height: Double
    let frameRate: Double
    let inPoint: Double, outPoint: Double
    let layers: [LottieLayer]                       // top → bottom (JSON order)
    let precomps: [String: [LottieLayer]]
    let precompSize: [String: CGSize]
    let images: [String: CGImage]
    let fonts: [String: (family: String, style: String)]
    let markers: [(name: String, frame: Double, duration: Double)]
    let warnings: [String]
    let name: String

    var duration: Double { (outPoint - inPoint) / max(1, frameRate) }

    /// Text layers anywhere in the animation (precomps included), by layer name, first text as default.
    var textLayers: [(name: String, text: String)] {
        var out: [(String, String)] = []
        var seen = Set<String>(), visited = Set<String>()
        func walk(_ ls: [LottieLayer], _ depth: Int) {
            guard depth < 32 else { return }                 // a precomp that refers to itself must not recurse forever
            for l in ls {
                if l.type == 5, !seen.contains(l.name) { seen.insert(l.name); out.append((l.name, l.texts.first?.text.replacingOccurrences(of: "\r", with: "\n") ?? "")) }
                if l.type == 0, let r = l.refId, let sub = precomps[r], visited.insert(r).inserted { walk(sub, depth + 1) }
            }
        }
        walk(layers, 0)
        return out
    }

    /// Fill colours that can be overridden ("BAR_COLOR"-style): shape groups/fills by name are not stable,
    /// so only solid layers and text fill colours are exposed for now.
    init(data: Data, baseURL: URL?) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let w = Lottie.num(root["w"]), let h = Lottie.num(root["h"]), let layerList = root["layers"] as? [[String: Any]]
        else { throw LottieError.notLottie }
        var warns = Set<String>()
        let warn: (String) -> Void = { warns.insert($0) }
        width = w; height = h
        frameRate = max(1, Lottie.num(root["fr"]) ?? 30)
        inPoint = Lottie.num(root["ip"]) ?? 0
        outPoint = Lottie.num(root["op"]) ?? (inPoint + frameRate * 3)
        name = (root["nm"] as? String) ?? ""
        layers = layerList.map { LottieLayer($0, warn: warn) }
        var pre: [String: [LottieLayer]] = [:], preSize: [String: CGSize] = [:], imgs: [String: CGImage] = [:]
        for a in (root["assets"] as? [[String: Any]]) ?? [] {
            guard let id = a["id"] as? String else { continue }
            if let ls = a["layers"] as? [[String: Any]] {
                pre[id] = ls.map { LottieLayer($0, warn: warn) }
                preSize[id] = CGSize(width: Lottie.num(a["w"]) ?? w, height: Lottie.num(a["h"]) ?? h)
            } else if let p = a["p"] as? String {
                if let img = Lottie.loadImage(p, dir: (a["u"] as? String) ?? "", base: baseURL) { imgs[id] = img }
                else { warn("missing image \(p.hasPrefix("data:") ? id : p)") }
            }
        }
        precomps = pre; precompSize = preSize; images = imgs
        var f: [String: (String, String)] = [:]
        for item in ((root["fonts"] as? [String: Any])?["list"] as? [[String: Any]]) ?? [] {
            if let n = item["fName"] as? String { f[n] = ((item["fFamily"] as? String) ?? n, (item["fStyle"] as? String) ?? "") }
        }
        fonts = f
        markers = ((root["markers"] as? [[String: Any]]) ?? []).map {
            ((($0["cm"] as? String) ?? ""), Lottie.num($0["tm"]) ?? 0, Lottie.num($0["dr"]) ?? 0)
        }
        if root["chars"] != nil { warns.insert("glyph text (drawn with installed fonts)") }
        if String(data: data, encoding: .utf8)?.contains("\"x\":\"") == true { warns.insert("expressions") }
        warnings = warns.sorted()
    }
}

enum LottieError: Error { case notLottie }

// MARK: - Helpers

enum Lottie {
    static func num(_ a: Any?) -> Double? {
        // 3.0.1: finite and within ±1e9, so every Int(...) of a value is safe (a crafted 1e300 can't trap)
        func ok(_ v: Double) -> Double? { v.isFinite ? min(max(v, -1e9), 1e9) : nil }
        if let d = a as? Double { return ok(d) }
        if let i = a as? Int { return ok(Double(i)) }
        if let n = a as? NSNumber { return ok(n.doubleValue) }
        if let arr = a as? [Any], arr.count == 1 { return num(arr[0]) }
        return nil
    }

    static func nums(_ a: Any?) -> [Double]? {
        guard let arr = a as? [Any] else { return nil }
        let v = arr.compactMap { num($0) }
        return v.count == arr.count ? v : nil
    }

    /// Cubic-bezier easing: control points (0,0) (ox,oy) (ix,iy) (1,1); `x` is linear progress 0…1.
    static func ease(_ x: Double, ox: Double?, oy: Double?, ix: Double?, iy: Double?) -> Double {
        let x1 = ox ?? 0, y1 = oy ?? 0, x2 = ix ?? 1, y2 = iy ?? 1
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        if x1 == y1 && x2 == y2 { return x }
        func bx(_ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t }
        func dx(_ t: Double) -> Double { let u = 1 - t; return 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2) }
        var t = x
        for _ in 0..<8 {
            let e = bx(t) - x
            if abs(e) < 1e-6 { return by(t) }
            let d = dx(t)
            if abs(d) < 1e-6 { break }
            t -= e / d
        }
        var lo = 0.0, hi = 1.0
        t = x
        for _ in 0..<30 {
            let v = bx(t)
            if abs(v - x) < 1e-6 { break }
            if v < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return by(t)
    }

    static func shape(_ d: [String: Any], warn: (String) -> Void) -> LottieShape {
        let ty = (d["ty"] as? String) ?? ""
        let rev = Lottie.num(d["d"]) == 3
        switch ty {
        case "gr":
            let items = ((d["it"] as? [[String: Any]]) ?? []).map { shape($0, warn: warn) }
            var tr = LottieTransform()
            if let t = (d["it"] as? [[String: Any]])?.first(where: { ($0["ty"] as? String) == "tr" }) { tr = LottieTransform(t) }
            return .group(items: items, transform: tr, hidden: (d["hd"] as? Bool) ?? false)
        case "rc": return .rect(p: LottieValue(d["p"], default: [0, 0]), s: LottieValue(d["s"], default: [100, 100]),
                                r: LottieValue(d["r"], default: [0]), reversed: rev)
        case "el": return .ellipse(p: LottieValue(d["p"], default: [0, 0]), s: LottieValue(d["s"], default: [100, 100]), reversed: rev)
        case "sr": return .star(type: Int(num(d["sy"]) ?? 1), p: LottieValue(d["p"], default: [0, 0]), pt: LottieValue(d["pt"], default: [5]),
                                r: LottieValue(d["r"], default: [0]), ir: LottieValue(d["ir"], default: [0]),
                                or: LottieValue(d["or"], default: [50]), reversed: rev)
        case "sh": return .path(LottiePathValue(d["ks"]), reversed: rev)
        case "fl": return .fill(color: LottieValue(d["c"], default: [1, 1, 1]), opacity: LottieValue(d["o"], default: [100]),
                                evenOdd: num(d["r"]) == 2)
        case "st":
            let dashes = ((d["d"] as? [[String: Any]]) ?? []).map { (($0["n"] as? String) ?? "d", LottieValue($0["v"], default: [0])) }
            return .stroke(color: LottieValue(d["c"], default: [1, 1, 1]), opacity: LottieValue(d["o"], default: [100]),
                           width: LottieValue(d["w"], default: [1]), cap: Int(num(d["lc"]) ?? 2), join: Int(num(d["lj"]) ?? 2),
                           miter: num(d["ml"]) ?? 4, dashes: dashes)
        case "gf", "gs":
            let g = d["g"] as? [String: Any]
            return .gradient(stroke: ty == "gs", type: Int(num(d["t"]) ?? 1), stops: Int(num(g?["p"]) ?? 2),
                             colors: LottieValue(g?["k"], default: [0, 0, 0, 0, 1, 1, 1, 1]),
                             start: LottieValue(d["s"], default: [0, 0]), end: LottieValue(d["e"], default: [100, 0]),
                             opacity: LottieValue(d["o"], default: [100]),
                             width: ty == "gs" ? LottieValue(d["w"], default: [1]) : nil, evenOdd: num(d["r"]) == 2)
        case "tm": return .trim(start: LottieValue(d["s"], default: [0]), end: LottieValue(d["e"], default: [100]),
                                offset: LottieValue(d["o"], default: [0]), individually: num(d["m"]) == 2)
        case "tr": return .transform(LottieTransform(d))
        default:
            let names = ["rp": "repeater", "rd": "round corners", "mm": "merge paths", "tw": "twist", "pb": "pucker/bloat", "zz": "zig zag", "op": "offset path"]
            warn(names[ty] ?? "shape \(ty)")
            return .unsupported(ty)
        }
    }

    static func loadImage(_ p: String, dir: String, base: URL?) -> CGImage? {
        var data: Data?
        if p.hasPrefix("data:"), let comma = p.firstIndex(of: ",") {
            data = Data(base64Encoded: String(p[p.index(after: comma)...]))
        } else if let base {
            data = try? Data(contentsOf: base.appendingPathComponent(dir).appendingPathComponent(p))
        }
        guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func blendMode(_ bm: Int) -> CGBlendMode? {
        switch bm {
        case 0: return .normal
        case 1: return .multiply
        case 2: return .screen
        case 3: return .overlay
        case 4: return .darken
        case 5: return .lighten
        case 6: return .colorDodge
        case 7: return .colorBurn
        case 8: return .hardLight
        case 9: return .softLight
        case 10: return .difference
        case 11: return .exclusion
        case 12: return .hue
        case 13: return .saturation
        case 14: return .color
        case 15: return .luminosity
        case 16: return .plusLighter
        default: return nil
        }
    }
}
