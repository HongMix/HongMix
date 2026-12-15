import Foundation
import CoreGraphics
import Compression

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
                case "lfx2", "lrFX", "lmfx":
                    r.effects = true
                case "SoLd", "PlLd", "SoLE":
                    r.smart = true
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
            for ch in r.channels {
                let start = s.p
                guard ch.len >= 2, start + ch.len <= s.d.endIndex else { throw PSDError.truncated }
                if w > 0, h > 0, ch.id >= -1 {
                    let comp = try s.u16()
                    if let px = try? decodeChannel(&s, comp: comp, w: w, h: h, end: start + ch.len, psb: psb) {
                        planes[ch.id] = px
                    }
                }
                s.p = start + ch.len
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
                                 clipped: r.clipping, isSmartObject: r.smart))
        }
        out = temp.reversed()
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
        case "enum": _ = try key(&s); _ = try key(&s); return .other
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
