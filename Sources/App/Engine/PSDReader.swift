import Foundation
import CoreGraphics
import Compression
import CoreImage

// Photoshop (.psd / .psb) reader for title import. Own code, no third-party parser.
// Reads the layer records (bounds, opacity, hidden, names, groups), each layer's pixels (raw / RLE / ZIP, 8-bit RGB)
// and, for type layers, the text with its font, size, colour and alignment, so they become editable text fields.
// Layer effects (shadow, stroke …) are not in the layer pixels: they are reported so the importer can warn.

struct PSDTextInfo: Equatable {
    var text: String
    var fontName: String = ""          // PostScript name as Photoshop stores it
    var fontSize: Double = 0           // document pixels (transform scale applied)
    var color: (r: Double, g: Double, b: Double) = (1, 1, 1)
    var align = "left"                 // left | right | center
    var fauxBold = false
    static func == (a: PSDTextInfo, b: PSDTextInfo) -> Bool {
        a.text == b.text && a.fontName == b.fontName && a.fontSize == b.fontSize && a.align == b.align
            && a.color.r == b.color.r && a.color.g == b.color.g && a.color.b == b.color.b
    }
}

struct PSDLayer {
    var name: String
    var rect: CGRect                   // document pixels, top-left origin
    var opacity: Double                // 0…1 (layer opacity × fill opacity)
    var hidden: Bool
    var blendMode: String              // "norm", "mul ", …
    var groupPath: [String]            // enclosing groups, outermost first
    var groupHidden: Bool              // an enclosing group is hidden
    var image: CGImage?                // nil for empty / group layers
    var text: PSDTextInfo?
    var hasEffects: Bool
    var hasMask: Bool
    var clipped: Bool                  // clipping mask onto the layer below
    var isSmartObject: Bool
    var isAdjustment: Bool = false     // 3.0.1: adjustment / fill layer (no pixels of its own: not imported, reported)
    var effects: PSDEffects? = nil     // 3.0.1: layer style (image layers: already drawn into `image`; text: for the field)
    var effectsBaked = false           // 3.0.1: the image already shows the layer style
}

/// 3.0.1: the layer-style effects HongMix reproduces (drop shadow, stroke, colour and gradient overlay).
struct PSDEffects {
    struct Shadow { var r = 0.0, g = 0.0, b = 0.0, opacity = 0.75, angle = 120.0, distance = 5.0, blur = 5.0, spread = 0.0 }
    struct Stroke { var r = 0.0, g = 0.0, b = 0.0, opacity = 1.0, size = 3.0, position = "OutF" }
    struct Overlay { var r = 0.0, g = 0.0, b = 0.0, opacity = 1.0 }
    struct Gradient { var stops: [(Double, Double, Double, Double)] = []; var angle = 90.0; var opacity = 1.0; var reverse = false }
    var shadow: Shadow?
    var stroke: Stroke?
    var color: Overlay?
    var gradient: Gradient?
    var others: [String] = []          // effects present but not reproduced (glow, bevel, satin, pattern …)
    var isEmpty: Bool { shadow == nil && stroke == nil && color == nil && gradient == nil }
}

struct PSDDocument {
    var width: Int
    var height: Int
    var layers: [PSDLayer]             // bottom → top (title field order)
    var warnings: [String]
}

enum PSDError: Error, CustomStringConvertible {
    case notPSD, unsupported(String), truncated
    var description: String {
        switch self {
        case .notPSD: return "not a Photoshop file"
        case .unsupported(let s): return "unsupported: \(s)"
        case .truncated: return "file is cut short"
        }
    }
}

/// Big-endian reader over Data with bounds checks (malformed files throw instead of crashing).
struct PSDStream {
    let d: Data
    var p: Int
    init(_ d: Data, at p: Int = 0) { self.d = d; self.p = d.startIndex + p }
    var remaining: Int { d.endIndex - p }
    mutating func bytes(_ n: Int) throws -> Data {
        guard n >= 0, n <= remaining else { throw PSDError.truncated }
        defer { p += n }
        return d.subdata(in: p..<(p + n))
    }
    mutating func skip(_ n: Int) throws { guard n >= 0, n <= remaining else { throw PSDError.truncated }; p += n }
    mutating func u8() throws -> UInt8 { guard remaining >= 1 else { throw PSDError.truncated }; defer { p += 1 }; return d[p] }
    mutating func u16() throws -> UInt16 { UInt16(try u8()) << 8 | UInt16(try u8()) }
    mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }
    mutating func u32() throws -> UInt32 { UInt32(try u16()) << 16 | UInt32(try u16()) }
    mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
    mutating func u64() throws -> UInt64 { UInt64(try u32()) << 32 | UInt64(try u32()) }
    /// A section / channel length (u64 in PSB): never more than the bytes left, so `p + len` can't overflow.
    mutating func length(_ psb: Bool) throws -> Int {
        let v = psb ? try u64() : UInt64(try u32())
        guard v <= UInt64(max(0, remaining)) else { throw PSDError.truncated }
        return Int(v)
    }
    mutating func f64() throws -> Double { Double(bitPattern: try u64()) }
    mutating func ascii(_ n: Int) throws -> String { String(decoding: try bytes(n), as: UTF8.self) }
    mutating func unicode() throws -> String {
        let n = Int(try u32())
        guard n <= remaining / 2 else { throw PSDError.truncated }
        var u: [UInt16] = []; u.reserveCapacity(n)
        for _ in 0..<n { u.append(try u16()) }
        while u.last == 0 { u.removeLast() }
        return String(decoding: u, as: UTF16.self)
    }
}

enum PSDReader {
    static func read(url: URL) throws -> PSDDocument { try read(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    static func read(data: Data) throws -> PSDDocument {
        var s = PSDStream(data)
        guard data.count >= 26, try s.ascii(4) == "8BPS" else { throw PSDError.notPSD }
        let version = try s.u16()
        guard version == 1 || version == 2 else { throw PSDError.unsupported("version \(version)") }
        let psb = version == 2
        try s.skip(6)
        _ = try s.u16()                                       // channels of the merged image
        let height = Int(try s.u32()), width = Int(try s.u32())
        let depth = try s.u16(), mode = try s.u16()
        guard depth == 8 else { throw PSDError.unsupported("\(depth)-bit") }
        guard mode == 3 || mode == 1 else { throw PSDError.unsupported("colour mode \(mode)") }   // RGB / grayscale
        try s.skip(Int(try s.u32()))                          // colour mode data
        try s.skip(Int(try s.u32()))                          // image resources
        let lmLen = try s.length(psb)
        let lmEnd = s.p + lmLen
        var warnings: [String] = []
        var layers: [PSDLayer] = []
        if lmLen > 0 {
            let liLen = try s.length(psb)
            if liLen > 0 {
                layers = try readLayers(&s, psb: psb, gray: mode == 1, warnings: &warnings)
            }
        }
        _ = lmEnd
        return PSDDocument(width: width, height: height, layers: layers, warnings: warnings)
    }

    private struct Record {
        var top = 0, left = 0, bottom = 0, right = 0
        var channels: [(id: Int16, len: Int)] = []
        var blend = "norm"
        var opacity: UInt8 = 255
        var fill: UInt8 = 255
        var clipping = false
        var hidden = false
        var name = ""
        var section = 0                                       // 0 layer, 1/2 group start (open/closed), 3 group end
        var text: PSDTextInfo?
        var effects = false
        var mask = false
        var smart = false
        var adjustment = false
        var fx: PSDEffects?
        // 3.0.1: the layer mask (channel -2): its rectangle, the value outside it, disabled flag
        var maskTop = 0, maskLeft = 0, maskBottom = 0, maskRight = 0
        var maskDefault: UInt8 = 255
        var maskDisabled = false
    }

    private static func readLayers(_ s: inout PSDStream, psb: Bool, gray: Bool, warnings: inout [String]) throws -> [PSDLayer] {
        var count = Int(try s.i16())
        count = abs(count)
        guard count <= 8000 else { throw PSDError.unsupported("\(count) layers") }
        var recs: [Record] = []
        for _ in 0..<count {
            var r = Record()
            r.top = Int(try s.i32()); r.left = Int(try s.i32()); r.bottom = Int(try s.i32()); r.right = Int(try s.i32())
            let nch = Int(try s.u16())
            guard nch <= 56 else { throw PSDError.unsupported("\(nch) channels") }
            for _ in 0..<nch {
                let id = try s.i16()
                let len = try s.length(psb)
                r.channels.append((id, len))
            }
            _ = try s.ascii(4)                                // 8BIM
            r.blend = try s.ascii(4)
            r.opacity = try s.u8()
            r.clipping = try s.u8() != 0
            let flags = try s.u8()
            r.hidden = flags & 0x02 != 0
            _ = try s.u8()
            let extra = Int(try s.u32())
            guard extra <= s.remaining else { throw PSDError.truncated }
            let extraEnd = s.p + extra
            let maskLen = Int(try s.u32())
            r.mask = maskLen > 0
            let maskStart = s.p
            if maskLen >= 18 {
                r.maskTop = Int(try s.i32()); r.maskLeft = Int(try s.i32()); r.maskBottom = Int(try s.i32()); r.maskRight = Int(try s.i32())
                r.maskDefault = try s.u8()
                r.maskDisabled = (try s.u8()) & 0x02 != 0
            }
            s.p = maskStart
            try s.skip(maskLen)
            try s.skip(Int(try s.u32()))                      // blending ranges
            let nameLen = Int(try s.u8())
            r.name = String(decoding: try s.bytes(nameLen), as: UTF8.self)
            let padded = ((nameLen + 1 + 3) / 4) * 4
            try s.skip(padded - nameLen - 1)
            // additional layer information
            while s.p + 12 <= extraEnd {
                let sig = try s.ascii(4)
                guard sig == "8BIM" || sig == "8B64" else { break }
                let key = try s.ascii(4)
                let longKeys: Set<String> = ["LMsk", "Lr16", "Lr32", "Layr", "Mt16", "Mt32", "Mtrn", "Alph", "FMsk", "lnk2", "FEid", "FXid", "PxSD"]
                let len = try s.length(psb && longKeys.contains(key))
                let start = s.p
                guard len >= 0, start + len <= extraEnd else { break }
                switch key {
                case "luni":
                    var b = PSDStream(s.d, at: start - s.d.startIndex)
                    if let u = try? b.unicode(), !u.isEmpty { r.name = u }
                case "lsct", "lsdk":
                    var b = PSDStream(s.d, at: start - s.d.startIndex)
                    r.section = Int((try? b.u32()) ?? 0)
                case "iOpa" where len >= 1:
                    r.fill = s.d[start]
                case "TySh":
                    r.text = try? parseTypeTool(s.d.subdata(in: start..<(start + len)))
                case "lfx2", "lmfx":
                    r.effects = true
                    var b = PSDStream(s.d, at: start - s.d.startIndex)
                    if (try? b.u32()) != nil, (try? b.u32()) != nil, let d = try? readDescriptor(&b) { r.fx = parseEffects(d) }
                case "lrFX":
                    r.effects = true
                case "SoLd", "PlLd", "SoLE":
                    r.smart = true
                case "levl", "curv", "brit", "blnc", "hue2", "hue ", "vibA", "expA", "mixr", "clrL", "nvrt", "post", "thrs",
                     "grdm", "selc", "CgEd", "phfl", "blwh", "SoCo", "GdFl", "PtFl":
                    r.adjustment = true
                default: break
                }
                s.p = start + len
            }
            s.p = extraEnd
            recs.append(r)
        }
        // channel image data, record by record
        var images: [CGImage?] = []
        for r in recs {
            var w = r.right - r.left, h = r.bottom - r.top
            // 3.0.1: a layer bigger than PSD allows (30000 px a side) or than 16k × 16k is not decoded (no huge allocation)
            if w > 30000 || h > 30000 || w * h > 16384 * 16384 {
                warnings.append("layer '\(r.name)' \(w)×\(h) too large: skipped")
                w = 0; h = 0
            }
            var planes: [Int16: [UInt8]] = [:]
            var mw = r.maskRight - r.maskLeft, mh = r.maskBottom - r.maskTop
            if mw < 0 || mh < 0 || mw > 30000 || mh > 30000 || mw * mh > 16384 * 16384 { mw = 0; mh = 0 }   // same limit as the layer
            for ch in r.channels {
                let start = s.p
                guard ch.len >= 2, start + ch.len <= s.d.endIndex else { throw PSDError.truncated }
                if w > 0, h > 0, ch.id >= -1 {
                    let comp = try s.u16()
                    if let px = try? decodeChannel(&s, comp: comp, w: w, h: h, end: start + ch.len, psb: psb) {
                        planes[ch.id] = px
                    }
                } else if ch.id == -2, mw > 0, mh > 0, mw * mh <= 400_000_000 {
                    let comp = try s.u16()
                    if let px = try? decodeChannel(&s, comp: comp, w: mw, h: mh, end: start + ch.len, psb: psb) {
                        planes[-2] = px
                    }
                }
                s.p = start + ch.len
            }
            // 3.0.1: apply the layer mask to the layer's alpha (Photoshop shows the layer through it)
            if w > 0, h > 0, r.mask, !r.maskDisabled, (planes[-2] != nil || r.maskDefault == 0) {
                var a = planes[-1] ?? [UInt8](repeating: 255, count: w * h)
                let m = planes[-2]
                for y in 0..<h {
                    let my = r.top + y - r.maskTop
                    for x in 0..<w {
                        let mx = r.left + x - r.maskLeft
                        let mv = (m != nil && mx >= 0 && my >= 0 && mx < mw && my < mh) ? m![my * mw + mx] : r.maskDefault
                        if mv != 255 { a[y * w + x] = UInt8((Int(a[y * w + x]) * Int(mv) + 127) / 255) }
                    }
                }
                planes[-1] = a
            }
            images.append(w > 0 && h > 0 ? makeImage(planes, w: w, h: h, gray: gray) : nil)
        }
        // groups: records run bottom → top; a group's END marker (section 3) comes first, its header (1/2) last
        var out: [PSDLayer] = []
        var stack: [(name: String, hidden: Bool)] = []
        // walk top → bottom so a header opens a group before its children
        var temp: [PSDLayer] = []
        for i in stride(from: recs.count - 1, through: 0, by: -1) {
            let r = recs[i]
            switch r.section {
            case 1, 2:
                stack.append((r.name, r.hidden))
                continue
            case 3:
                if !stack.isEmpty { stack.removeLast() }
                continue
            default: break
            }
            let opacity = Double(r.opacity) / 255 * Double(r.fill) / 255
            var rect = CGRect(x: r.left, y: r.top, width: r.right - r.left, height: r.bottom - r.top)
            if rect.isEmpty { rect = .zero }
            temp.append(PSDLayer(name: r.name, rect: rect, opacity: opacity, hidden: r.hidden,
                                 blendMode: r.blend, groupPath: stack.map(\.name), groupHidden: stack.contains { $0.hidden },
                                 image: images[i], text: r.text, hasEffects: r.effects, hasMask: r.mask,
                                 clipped: r.clipping, isSmartObject: r.smart, isAdjustment: r.adjustment, effects: r.fx))
        }
        out = temp.reversed()
        // 3.0.1: clipping masks — a clipped layer only shows where its base (the nearest unclipped layer below) has pixels
        var base: Int? = nil
        for i in out.indices {
            if !out[i].clipped { base = (out[i].image != nil && out[i].text == nil) ? i : nil; continue }
            guard let b = base, let img = out[i].image, let bimg = out[b].image, out[i].text == nil else { continue }
            out[i].image = clip(img, at: out[i].rect, to: bimg, at: out[b].rect)
            if out[i].image == nil { out[i].rect = .zero }
        }
        // 3.0.1: draw the layer style into image layers (text layers keep theirs as field settings)
        for i in out.indices where out[i].text == nil {
            guard let fx = out[i].effects, !fx.isEmpty, let img = out[i].image,
                  let baked = applyEffects(fx, to: img) else { continue }
            out[i].image = baked.image
            out[i].rect = out[i].rect.insetBy(dx: -baked.pad, dy: -baked.pad)
            out[i].effectsBaked = true
        }
        return out
    }

    private static func decodeChannel(_ s: inout PSDStream, comp: UInt16, w: Int, h: Int, end: Int, psb: Bool) throws -> [UInt8] {
        switch comp {
        case 0:
            return [UInt8](try s.bytes(w * h))
        case 1:
            var counts: [Int] = []
            counts.reserveCapacity(h)
            for _ in 0..<h { counts.append(psb ? Int(try s.u32()) : Int(try s.u16())) }
            var out = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h {
                let row = try s.bytes(counts[y])
                try packBits(row, into: &out, offset: y * w, count: w)
            }
            return out
        case 2, 3:
            let z = try s.bytes(end - s.p)
            guard var px = inflate(z, expected: w * h) else { throw PSDError.unsupported("zip") }
            if comp == 3 {
                for y in 0..<h {
                    var prev: UInt8 = px[y * w]
                    for x in 1..<max(1, w) { prev = prev &+ px[y * w + x]; px[y * w + x] = prev }
                }
            }
            return px
        default:
            throw PSDError.unsupported("compression \(comp)")
        }
    }

    static func packBits(_ src: Data, into out: inout [UInt8], offset: Int, count: Int) throws {
        var i = src.startIndex, o = offset
        let end = offset + count
        while i < src.endIndex, o < end {
            let n = Int(Int8(bitPattern: src[i])); i += 1
            if n >= 0 {
                let len = n + 1
                guard i + len <= src.endIndex else { throw PSDError.truncated }
                for k in 0..<len where o < end { out[o] = src[i + k]; o += 1 }
                i += len
            } else if n != -128 {
                guard i < src.endIndex else { throw PSDError.truncated }
                let v = src[i]; i += 1
                for _ in 0..<(1 - n) where o < end { out[o] = v; o += 1 }
            }
        }
    }

    /// zlib stream (2-byte header) → raw DEFLATE via the Compression framework.
    static func inflate(_ z: Data, expected: Int) -> [UInt8]? {
        guard z.count > 2 else { return nil }
        let body = z.subdata(in: (z.startIndex + 2)..<z.endIndex)
        var out = [UInt8](repeating: 0, count: expected)
        let n = body.withUnsafeBytes { src in
            compression_decode_buffer(&out, expected, src.bindMemory(to: UInt8.self).baseAddress!, body.count, nil, COMPRESSION_ZLIB)
        }
        return n == expected ? out : nil
    }

    // MARK: - Layer style (3.0.1)

    static func parseEffects(_ d: [String: DescValue]) -> PSDEffects? {
        if case .bool(false)? = d["masterFXSwitch"] { return nil }
        func obj(_ k: String) -> [String: DescValue]? {
            if case .object(let o)? = d[k] { if case .bool(false)? = o["enab"] { return nil }; return o }
            if case .list(let l)? = d[k + "Multi"] ?? d[multiKey(k)] {
                for v in l { if case .object(let o) = v, case .bool(true)? = o["enab"] { return o } }
            }
            return nil
        }
        func num(_ o: [String: DescValue], _ k: String, _ def: Double) -> Double {
            // 3.0.1: values from the file are untrusted (NaN / inf / huge would trap in Int() further down)
            switch o[k] { case .number(let v)? where v.isFinite: return v; case .int(let v)?: return Double(v); default: return def }
        }
        func color(_ o: [String: DescValue]) -> (Double, Double, Double) {
            guard case .object(let c)? = o["Clr "] else { return (0, 0, 0) }
            if c["redFloat"] != nil { return (num(c, "redFloat", 0), num(c, "greenFloat", 0), num(c, "blueFloat", 0)) }
            return (num(c, "Rd  ", 0) / 255, num(c, "Grn ", 0) / 255, num(c, "Bl  ", 0) / 255)
        }
        var fx = PSDEffects()
        if let o = obj("DrSh") {
            let c = color(o)
            fx.shadow = .init(r: c.0, g: c.1, b: c.2, opacity: min(1, max(0, num(o, "Opct", 75) / 100)), angle: num(o, "lagl", 120),
                              distance: min(500, max(0, num(o, "Dstn", 5))), blur: min(250, max(0, num(o, "blur", 5))),
                              spread: min(100, max(0, num(o, "Ckmt", 0))))
        }
        if let o = obj("FrFX") {
            var paint = "SClr"; if case .text(let t)? = o["PntT"] { paint = t }
            if paint == "SClr" {
                let c = color(o); var pos = "OutF"; if case .text(let t)? = o["Styl"] { pos = t }
                fx.stroke = .init(r: c.0, g: c.1, b: c.2, opacity: min(1, max(0, num(o, "Opct", 100) / 100)),
                                   size: min(50, max(0, num(o, "Sz  ", 3))), position: pos)   // 50 px: keeps the ring drawing short
            } else { fx.others.append("stroke (gradient/pattern)") }
        }
        if let o = obj("SoFi") { let c = color(o); fx.color = .init(r: c.0, g: c.1, b: c.2, opacity: num(o, "Opct", 100) / 100) }
        if let o = obj("GrFl"), case .object(let g)? = o["Grad"], case .list(let cl)? = g["Clrs"] {
            var stops: [(Double, Double, Double, Double)] = []
            for v in cl { if case .object(let st) = v { let c = color(st); stops.append((num(st, "Lctn", 0) / 4096, c.0, c.1, c.2)) } }
            var type = "Lnr "; if case .text(let t)? = o["Type"] { type = t }
            if stops.count >= 2, type == "Lnr " {
                var rev = false; if case .bool(let b)? = o["Rvrs"] { rev = b }
                fx.gradient = .init(stops: stops.sorted { $0.0 < $1.0 }, angle: num(o, "Angl", 90), opacity: num(o, "Opct", 100) / 100, reverse: rev)
            } else { fx.others.append("gradient overlay (\(type.trimmingCharacters(in: .whitespaces)))") }
        }
        for (k, n) in [("IrSh", "inner shadow"), ("OrGl", "outer glow"), ("IrGl", "inner glow"), ("ebbl", "bevel"), ("ChFX", "satin"), ("patternFill", "pattern overlay")]
            where obj(k) != nil { fx.others.append(n) }
        return fx.isEmpty && fx.others.isEmpty ? nil : fx
    }
    private static func multiKey(_ k: String) -> String {
        ["DrSh": "dropShadowMulti", "FrFX": "frameFXMulti", "SoFi": "solidFillMulti", "GrFl": "gradientFillMulti"][k] ?? k
    }

    private static let effectsCI = CIContext(options: [.useSoftwareRenderer: false])

    /// Draws drop shadow, colour / gradient overlay and stroke around a layer image; returns it with the margin added on each side.
    static func applyEffects(_ fx: PSDEffects, to img: CGImage) -> (image: CGImage, pad: CGFloat)? {
        let w = img.width, h = img.height
        let strokeOut: Double = fx.stroke.map { $0.position == "InsF" ? 0 : ($0.position == "CtrF" ? $0.size / 2 : $0.size) } ?? 0
        let shadowReach: Double = fx.shadow.map { $0.distance + $0.blur * 1.5 + $0.spread / 100 * $0.blur } ?? 0
        let pad = CGFloat(ceil(max(strokeOut, shadowReach)) + 2)
        let W = w + Int(pad) * 2, H = h + Int(pad) * 2
        guard W * H <= 30_000_000 else { return nil }     // up to 5 RGBA buffers of this size live at once
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        func ctx() -> CGContext? {
            CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        let at = CGRect(x: pad, y: pad, width: CGFloat(w), height: CGFloat(h))
        // the shape, filled with one colour (from the layer's alpha)
        func tinted(_ r: Double, _ g: Double, _ b: Double, dilate: Double = 0, erodeInside: Double = 0) -> CGImage? {
            guard let c = ctx() else { return nil }
            if dilate > 0 {
                let steps = min(64, max(16, Int(dilate * 6)))
                for ring in stride(from: dilate, to: 0, by: -max(1, dilate / 4)) {
                    for k in 0..<steps {
                        let t = Double(k) / Double(steps) * 2 * .pi
                        c.draw(img, in: at.offsetBy(dx: CGFloat(cos(t) * ring), dy: CGFloat(sin(t) * ring)))
                    }
                }
            }
            c.draw(img, in: at)
            c.setBlendMode(.sourceIn)
            c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            return c.makeImage()
        }
        guard let out = ctx() else { return nil }
        // 1. drop shadow
        if let sh = fx.shadow, let shape = tinted(sh.r, sh.g, sh.b, dilate: sh.spread / 100 * sh.blur) {
            let a = sh.angle * .pi / 180
            let dx = -cos(a) * sh.distance, dy = -sin(a) * sh.distance      // CG y is up; light from `angle`
            var ci = CIImage(cgImage: shape)
            if sh.blur > 0.5 { ci = ci.clampedToExtent().applyingGaussianBlur(sigma: sh.blur / 2.5).cropped(to: CIImage(cgImage: shape).extent) }
            if let blurred = effectsCI.createCGImage(ci, from: CGRect(x: 0, y: 0, width: W, height: H)) {
                out.saveGState(); out.setAlpha(sh.opacity)
                out.draw(blurred, in: CGRect(x: CGFloat(dx), y: CGFloat(dy), width: CGFloat(W), height: CGFloat(H)))
                out.restoreGState()
            }
        }
        // 2. outside / centre stroke sits behind the fill edge
        if let st = fx.stroke, st.position != "InsF", let ring = tinted(st.r, st.g, st.b, dilate: st.position == "CtrF" ? st.size / 2 : st.size) {
            out.saveGState(); out.setAlpha(st.opacity); out.draw(ring, in: CGRect(x: 0, y: 0, width: W, height: H)); out.restoreGState()
        }
        // 3. the layer, then its overlays (gradient below colour), clipped to its own shape
        out.draw(img, in: at)
        func overlay(_ draw: (CGContext) -> Void, opacity: Double) {
            guard let c = ctx() else { return }
            c.clip(to: at)                      // destinationIn below only touches the image's own rectangle
            draw(c)
            c.setBlendMode(.destinationIn); c.draw(img, in: at)
            if let o = c.makeImage() { out.saveGState(); out.setAlpha(opacity); out.draw(o, in: CGRect(x: 0, y: 0, width: W, height: H)); out.restoreGState() }
        }
        if let g = fx.gradient {
            var stops = g.stops; if g.reverse { stops = stops.map { (1 - $0.0, $0.1, $0.2, $0.3) }.sorted { $0.0 < $1.0 } }
            let colors = stops.map { CGColor(srgbRed: $0.1, green: $0.2, blue: $0.3, alpha: 1) } as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: stops.map { CGFloat($0.0) }) {
                overlay({ c in
                    let a = g.angle * .pi / 180, cx = at.midX, cy = at.midY
                    let half = abs(cos(a)) * at.width / 2 + abs(sin(a)) * at.height / 2
                    c.drawLinearGradient(grad, start: CGPoint(x: cx - CGFloat(cos(a)) * half, y: cy - CGFloat(sin(a)) * half),
                                         end: CGPoint(x: cx + CGFloat(cos(a)) * half, y: cy + CGFloat(sin(a)) * half),
                                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }, opacity: g.opacity)
            }
        }
        if let co = fx.color {
            overlay({ c in c.setFillColor(CGColor(srgbRed: co.r, green: co.g, blue: co.b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H)) }, opacity: co.opacity)
        }
        // 4. inside stroke: the band just inside the edge
        if let st = fx.stroke, st.position == "InsF", let c = ctx() {
            c.clip(to: at)
            c.setFillColor(CGColor(srgbRed: st.r, green: st.g, blue: st.b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            // cut out the shape shrunk by `size` (= the shape minus everything within size of its outside)
            c.setBlendMode(.destinationOut)
            let steps = min(64, max(16, Int(st.size * 6)))
            if let inner = ctx() {
                inner.setFillColor(CGColor(gray: 0, alpha: 1)); inner.fill(CGRect(x: 0, y: 0, width: W, height: H))
                inner.setBlendMode(.destinationOut)
                for k in 0..<steps {
                    let t = Double(k) / Double(steps) * 2 * .pi
                    inner.draw(img, in: at.offsetBy(dx: CGFloat(cos(t) * st.size), dy: CGFloat(sin(t) * st.size)))
                }
                // `inner` is now: opaque where some shifted copy is missing → outside or near the edge; invert to get the core
                if let notCore = inner.makeImage(), let core = ctx() {
                    core.draw(img, in: at); core.setBlendMode(.destinationOut); core.draw(notCore, in: CGRect(x: 0, y: 0, width: W, height: H))
                    if let coreImg = core.makeImage() { c.draw(coreImg, in: CGRect(x: 0, y: 0, width: W, height: H)) }
                }
            }
            c.setBlendMode(.destinationIn); c.draw(img, in: at)
            if let band = c.makeImage() { out.saveGState(); out.setAlpha(st.opacity); out.draw(band, in: CGRect(x: 0, y: 0, width: W, height: H)); out.restoreGState() }
        }
        guard let result = out.makeImage() else { return nil }
        return (result, pad)
    }

    /// The layer image with its alpha multiplied by the base layer's alpha (both in document pixels). nil = nothing left.
    static func clip(_ img: CGImage, at r: CGRect, to base: CGImage, at br: CGRect) -> CGImage? {
        let w = img.width, h = img.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.setBlendMode(.destinationIn)
        // CG is bottom-left: the base's top-left (br.minX - r.minX, br.minY - r.minY) in layer pixels
        let bx = br.minX - r.minX, byTop = br.minY - r.minY
        c.draw(base, in: CGRect(x: bx, y: CGFloat(h) - byTop - br.height, width: br.width, height: br.height))
        // outside the base: nothing (destinationIn only touches where the base is drawn)
        c.setBlendMode(.clear)
        let inside = CGRect(x: bx, y: CGFloat(h) - byTop - br.height, width: br.width, height: br.height)
        for rest in [CGRect(x: -1, y: -1, width: CGFloat(w) + 2, height: max(0, inside.minY + 1)),
                     CGRect(x: -1, y: inside.maxY, width: CGFloat(w) + 2, height: max(0, CGFloat(h) - inside.maxY + 1)),
                     CGRect(x: -1, y: -1, width: max(0, inside.minX + 1), height: CGFloat(h) + 2),
                     CGRect(x: inside.maxX, y: -1, width: max(0, CGFloat(w) - inside.maxX + 1), height: CGFloat(h) + 2)] where !rest.isEmpty {
            c.fill(rest)
        }
        return c.makeImage()
    }

    private static func makeImage(_ planes: [Int16: [UInt8]], w: Int, h: Int, gray: Bool) -> CGImage? {
        let n = w * h
        let r = planes[0], g = gray ? planes[0] : planes[1], b = gray ? planes[0] : planes[2], a = planes[-1]
        guard let r, let g, let b, r.count == n, g.count == n, b.count == n else { return nil }
        var rgba = [UInt8](repeating: 255, count: n * 4)
        var any = false
        for i in 0..<n {
            let al = a.map { $0[i] } ?? 255
            if al != 0 { any = true }
            // premultiply for CoreGraphics
            rgba[i * 4] = UInt8((Int(r[i]) * Int(al) + 127) / 255)
            rgba[i * 4 + 1] = UInt8((Int(g[i]) * Int(al) + 127) / 255)
            rgba[i * 4 + 2] = UInt8((Int(b[i]) * Int(al) + 127) / 255)
            rgba[i * 4 + 3] = al
        }
        guard any, let prov = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: - Type tool ('TySh')

    static func parseTypeTool(_ d: Data) throws -> PSDTextInfo {
        var s = PSDStream(d)
        _ = try s.u16()                                         // version 1
        let xx = try s.f64(); _ = try s.f64(); _ = try s.f64(); let yy = try s.f64(); _ = try s.f64(); _ = try s.f64()
        _ = try s.u16()                                         // text version 50
        _ = try s.u32()                                         // descriptor version 16
        let desc = try readDescriptor(&s)
        guard case .text(let raw)? = desc["Txt "] else { throw PSDError.unsupported("type layer without text") }
        var info = PSDTextInfo(text: raw.replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .newlines))
        let scale = abs(yy) > 0.0001 ? abs(yy) : abs(xx)
        if case .data(let ed)? = desc["EngineData"] {
            let e = String(decoding: ed, as: UTF8.self)
            if let fs = firstNumber(after: "/FontSize ", in: e) { info.fontSize = fs * (scale > 0 ? scale : 1) }
            if let j = firstNumber(after: "/Justification ", in: e) { info.align = j == 1 ? "right" : j == 2 ? "center" : "left" }
            if let fb = firstWord(after: "/FauxBold ", in: e) { info.fauxBold = fb == "true" }
            if let range = e.range(of: "/FillColor"),
               let open = e.range(of: "/Values [", range: range.upperBound..<e.endIndex),
               let close = e.range(of: "]", range: open.upperBound..<e.endIndex) {
                let nums = e[open.upperBound..<close.lowerBound].split(separator: " ").compactMap { Double($0) }
                if nums.count >= 4 { info.color = (nums[1], nums[2], nums[3]) }
            }
            // font: StyleRun's first /Font index into /FontSet
            let fontIndex = Int(firstNumber(after: "/Font ", in: e) ?? 0)
            let names = fontNames(in: ed)
            info.fontName = names.indices.contains(fontIndex) ? names[fontIndex] : names.first ?? ""
        }
        return info
    }

    private static func firstNumber(after key: String, in s: String) -> Double? {
        guard let r = s.range(of: key) else { return nil }
        let tail = s[r.upperBound...].prefix(32)
        let num = tail.prefix { "0123456789.-".contains($0) }
        return Double(num)
    }

    private static func firstWord(after key: String, in s: String) -> String? {
        guard let r = s.range(of: key) else { return nil }
        return String(s[r.upperBound...].prefix { $0.isLetter })
    }

    /// `/FontSet [ << /Name (þÿ<UTF-16BE>) … >> … ]` — read on the raw bytes (the names are UTF-16BE).
    static func fontNames(in ed: Data) -> [String] {
        let b = [UInt8](ed)
        func find(_ pat: String, from: Int) -> Int? {
            let p = Array(pat.utf8)
            guard p.count <= b.count else { return nil }
            var i = from
            while i + p.count <= b.count {
                if b[i] == p[0], Array(b[i..<(i + p.count)]) == p { return i }
                i += 1
            }
            return nil
        }
        guard let set = find("/FontSet", from: 0) else { return [] }
        let stop = find("/SubstitutionFont", from: set) ?? b.count
        var names: [String] = []
        var i = set
        while let n = find("/Name (", from: i), n < stop, names.count < 64 {
            var j = n + 7
            var chars: [UInt8] = []
            while j < b.count {
                let c = b[j]
                if c == 0x5C, j + 1 < b.count { chars.append(b[j + 1]); j += 2; continue }
                if c == 0x29 { break }
                chars.append(c); j += 1
            }
            names.append(decodePDFString(chars))
            i = j + 1
        }
        return names
    }

    /// Engine data strings are UTF-16BE with a FE FF mark.
    private static func decodePDFString(_ b: [UInt8]) -> String {
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF {
            var u: [UInt16] = []
            var i = 2
            while i + 1 < b.count { u.append(UInt16(b[i]) << 8 | UInt16(b[i + 1])); i += 2 }
            return String(decoding: u, as: UTF16.self).trimmingCharacters(in: .controlCharacters)
        }
        return String(decoding: b, as: UTF8.self)
    }

    // MARK: - Action descriptors (subset)

    indirect enum DescValue {
        case text(String), number(Double), int(Int), bool(Bool), data(Data), object([String: DescValue]), list([DescValue]), other
    }

    static func readDescriptor(_ s: inout PSDStream) throws -> [String: DescValue] {
        _ = try s.unicode()                                     // class name
        _ = try key(&s)                                         // class id
        let n = Int(try s.u32())
        guard n < 10000 else { throw PSDError.unsupported("descriptor") }
        var out: [String: DescValue] = [:]
        for _ in 0..<n {
            let k = try key(&s)
            out[k] = try value(&s)
        }
        return out
    }

    private static func key(_ s: inout PSDStream) throws -> String {
        let n = Int(try s.u32())
        return try s.ascii(n == 0 ? 4 : n)
    }

    private static func value(_ s: inout PSDStream) throws -> DescValue {
        let type = try s.ascii(4)
        switch type {
        case "TEXT": return .text(try s.unicode())
        case "doub": return .number(try s.f64())
        case "UntF": _ = try s.ascii(4); return .number(try s.f64())
        case "long": return .int(Int(try s.i32()))
        case "comp": return .int(Int(Int64(bitPattern: try s.u64())))
        case "bool": return .bool(try s.u8() != 0)
        case "Objc", "GlbO": return .object(try readDescriptor(&s))
        case "VlLs":
            let n = Int(try s.u32())
            guard n < 100000 else { throw PSDError.unsupported("list") }
            var a: [DescValue] = []
            for _ in 0..<n { a.append(try value(&s)) }
            return .list(a)
        case "enum": _ = try key(&s); return .text(try key(&s))
        case "type", "GlbC": _ = try s.unicode(); _ = try key(&s); return .other
        case "tdta", "alis", "Pth ": return .data(try s.bytes(Int(try s.u32())))
        case "UnFl":
            _ = try s.ascii(4)
            let n = Int(try s.u32())
            try s.skip(n * 8)
            return .other
        case "obj ":
            let n = Int(try s.u32())
            for _ in 0..<n {
                let t = try s.ascii(4)
                switch t {
                case "prop": _ = try s.unicode(); _ = try key(&s); _ = try key(&s)
                case "Clss": _ = try s.unicode(); _ = try key(&s)
                case "Enmr": _ = try s.unicode(); _ = try key(&s); _ = try key(&s); _ = try key(&s)
                case "rele": _ = try s.unicode(); _ = try key(&s); _ = try s.u32()
                case "Idnt", "indx": _ = try s.u32()
                case "name": _ = try s.unicode(); _ = try key(&s); _ = try s.unicode()
                default: throw PSDError.unsupported("reference \(t)")
                }
            }
            return .other
        default:
            throw PSDError.unsupported("descriptor type \(type)")
        }
    }
}
