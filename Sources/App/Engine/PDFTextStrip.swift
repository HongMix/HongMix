import Foundation
import CoreGraphics

/// 3.0.1: AI/PDF import — the art without its text, so the text the import turned into editable fields is not
/// drawn twice. Copies one page into a new, self-contained one-page PDF: the page's resources (fonts, images,
/// forms …) as they are, and its content with the text-showing operators (Tj TJ ' ") taken out. Colours, clips
/// and everything else stay, so the rest of the art draws exactly as before. Import time only; any doubt → nil
/// (the caller keeps the original file).
enum PDFTextStrip {
    /// Layers (optional content groups) on this page: resource name → (layer name, shown in the original view).
    static func layers(_ page: CGPDFPage) -> [(resource: String, name: String, visible: Bool)] {
        guard let pageDict = page.dictionary else { return [] }
        var off = Set<String>()
        if let cat = page.document?.catalog {
            var ocp: CGPDFDictionaryRef?, d: CGPDFDictionaryRef?, arr: CGPDFArrayRef?
            if CGPDFDictionaryGetDictionary(cat, "OCProperties", &ocp), let ocp, CGPDFDictionaryGetDictionary(ocp, "D", &d), let d,
               CGPDFDictionaryGetArray(d, "OFF", &arr), let arr {
                for i in 0..<CGPDFArrayGetCount(arr) {
                    var g: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(arr, i, &g), let g { off.insert(ocgName(g)) }
                }
            }
        }
        var res: CGPDFDictionaryRef?, props: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &res), let res,
              CGPDFDictionaryGetDictionary(res, "Properties", &props), let props else { return [] }
        var out: [(String, String, Bool)] = []
        withUnsafeMutablePointer(to: &out) { ptr in
            CGPDFDictionaryApplyBlock(props, { k, v, info in
                var g: CGPDFDictionaryRef?
                guard CGPDFObjectGetValue(v, .dictionary, &g), let g else { return true }
                var type: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(g, "Type", &type), let type, String(cString: type) == "OCG" else { return true }
                info?.assumingMemoryBound(to: [(String, String, Bool)].self).pointee.append((String(cString: k), PDFTextStrip.ocgName(g), true))
                return true
            }, ptr)
        }
        return out.map { ($0.0, $0.1, !off.contains($0.1)) }.sorted { $0.0 < $1.0 }
    }

    static func ocgName(_ g: CGPDFDictionaryRef) -> String {
        var s: CGPDFStringRef?
        guard CGPDFDictionaryGetString(g, "Name", &s), let s, let str = CGPDFStringCopyTextString(s) else { return "" }
        return str as String
    }

    /// `hiddenLayers`: resource names of layers to leave out; nil = the layers hidden in the original view.
    static func strippedPage(_ page: CGPDFPage, hiddenLayers: Set<String>? = nil, stripText: Bool = true) -> Data? {
        guard let pageDict = page.dictionary else { return nil }
        let hiddenLayers = hiddenLayers ?? Set(layers(page).filter { !$0.visible }.map(\.resource))
        var w = Writer(stripText: stripText, hiddenLayers: hiddenLayers)
        // page content: one stream or an array of streams, joined
        var content = Data()
        var obj: CGPDFObjectRef?
        if CGPDFDictionaryGetObject(pageDict, "Contents", &obj), let obj {
            var s: CGPDFStreamRef?, a: CGPDFArrayRef?
            if CGPDFObjectGetValue(obj, .stream, &s), let s {
                guard let d = Writer.decoded(s) else { return nil }
                content.append(d)
            } else if CGPDFObjectGetValue(obj, .array, &a), let a {
                for i in 0..<CGPDFArrayGetCount(a) {
                    var si: CGPDFStreamRef?
                    guard CGPDFArrayGetStream(a, i, &si), let si, let d = Writer.decoded(si) else { return nil }
                    content.append(d); content.append(0x0A)
                }
            }
        }
        let filtered = ContentFilter.filter(content, stripText: stripText, hidden: hiddenLayers)
        var resources = "<< >>"
        var r: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(pageDict, "Resources", &r), let r { resources = w.dict(r, depth: 0) ?? "<< >>" }
        var group = ""
        var g: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(pageDict, "Group", &g), let g, let s = w.dict(g, depth: 0) { group = " /Group \(s)" }
        guard !w.failed else { return nil }
        func boxString(_ b: CGRect) -> String { "[\(num(b.minX)) \(num(b.minY)) \(num(b.maxX)) \(num(b.maxY))]" }
        let media = page.getBoxRect(.mediaBox), crop = page.getBoxRect(.cropBox)
        let contentNo = w.add(stream: "<< /Length \(filtered.count) >>", data: filtered)
        w.drain()
        guard !w.failed else { return nil }
        // fixed objects 1–3, then the rest
        var out = Data("%PDF-1.7\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
        var offsets: [Int: Int] = [:]
        func emit(_ n: Int, _ body: Data) {
            offsets[n] = out.count
            out.append(Data("\(n) 0 obj\n".utf8)); out.append(body); out.append(Data("\nendobj\n".utf8))
        }
        emit(1, Data("<< /Type /Catalog /Pages 2 0 R >>".utf8))
        emit(2, Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8))
        emit(3, Data(("<< /Type /Page /Parent 2 0 R /MediaBox \(boxString(media)) /CropBox \(boxString(crop))"
                      + " /Rotate \(page.rotationAngle) /Resources \(resources)\(group) /Contents \(contentNo) 0 R >>").utf8))
        for (n, body) in w.objects.sorted(by: { $0.key < $1.key }) { emit(n, body) }
        let size = w.next
        let xref = out.count
        var x = "xref\n0 \(size)\n0000000000 65535 f \n"
        for n in 1..<size { x += String(format: "%010d 00000 n \n", offsets[n] ?? 0) }
        x += "trailer\n<< /Size \(size) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out.append(Data(x.utf8))
        // must read back as a PDF page
        guard let prov = CGDataProvider(data: out as CFData), let doc = CGPDFDocument(prov), doc.numberOfPages == 1,
              doc.page(at: 1) != nil else { return nil }
        return out
    }

    static func num(_ v: CGFloat) -> String {
        if v == v.rounded() { return String(Int(v)) }
        return String(format: "%.4f", Double(v))
    }

    // MARK: - object writer

    struct Writer {
        let stripText: Bool
        let hiddenLayers: Set<String>
        var next = 4                                  // 1–3 = catalog, pages, page
        var objects: [Int: Data] = [:]
        var streamNumbers: [UnsafeRawPointer: Int] = [:]
        var queue: [(Int, CGPDFStreamRef)] = []
        var openDicts: Set<UnsafeRawPointer> = []
        var failed = false
        var bytes = 0

        init(stripText: Bool, hiddenLayers: Set<String>) { self.stripText = stripText; self.hiddenLayers = hiddenLayers }

        static func decoded(_ s: CGPDFStreamRef) -> Data? {
            var fmt = CGPDFDataFormat.raw
            guard let d = CGPDFStreamCopyData(s, &fmt) as Data?, fmt == .raw else { return nil }
            return d
        }

        mutating func add(stream dict: String, data: Data) -> Int {
            let n = next; next += 1
            var body = Data((dict + "\nstream\n").utf8); body.append(data); body.append(Data("\nendstream".utf8))
            objects[n] = body
            return n
        }

        var dictVisits = 0

        mutating func drain() {
            while !queue.isEmpty && !failed {
                let (n, s) = queue.removeFirst()
                guard let sd = CGPDFStreamGetDictionary(s) else { failed = true; return }
                var fmt = CGPDFDataFormat.raw
                guard var data = CGPDFStreamCopyData(s, &fmt) as Data? else { failed = true; return }
                bytes += data.count
                if bytes > 400_000_000 { failed = true; return }       // absurdly large: keep the original instead
                var subtype: UnsafePointer<CChar>?
                if fmt == .raw, CGPDFDictionaryGetName(sd, "Subtype", &subtype), let subtype, String(cString: subtype) == "Form" {
                    data = ContentFilter.filter(data, stripText: stripText, hidden: hiddenLayers)
                }
                let filter: String
                switch fmt {
                case .raw: filter = ""
                case .jpegEncoded: filter = " /Filter /DCTDecode"
                case .JPEG2000: filter = " /Filter /JPXDecode"
                @unknown default: failed = true; return
                }
                guard let d = dict(sd, depth: 1, skip: ["Length", "Filter", "DecodeParms", "DL"]) else { failed = true; return }
                let head = String(d.dropLast(2)) + "/Length \(data.count)\(filter) >>"
                var body = Data((head + "\nstream\n").utf8); body.append(data); body.append(Data("\nendstream".utf8))
                objects[n] = body
            }
        }

        mutating func object(_ o: CGPDFObjectRef, depth: Int) -> String? {
            guard depth < 64 else { return "null" }
            switch CGPDFObjectGetType(o) {
            case .null: return "null"
            case .boolean:
                var b: CGPDFBoolean = 0; CGPDFObjectGetValue(o, .boolean, &b); return b != 0 ? "true" : "false"
            case .integer:
                var i: CGPDFInteger = 0; CGPDFObjectGetValue(o, .integer, &i); return String(i)
            case .real:
                var r: CGPDFReal = 0; CGPDFObjectGetValue(o, .real, &r); return PDFTextStrip.num(r)
            case .name:
                var p: UnsafePointer<CChar>?; CGPDFObjectGetValue(o, .name, &p)
                return p.map { PDFTextStrip.name(String(cString: $0)) } ?? "null"
            case .string:
                var s: CGPDFStringRef?; CGPDFObjectGetValue(o, .string, &s)
                guard let s, let p = CGPDFStringGetBytePtr(s) else { return "()" }
                let n = CGPDFStringGetLength(s)
                return "<" + (0..<n).map { String(format: "%02X", p[$0]) }.joined() + ">"
            case .array:
                var a: CGPDFArrayRef?; CGPDFObjectGetValue(o, .array, &a)
                guard let a else { return "[]" }
                var parts: [String] = []
                for i in 0..<CGPDFArrayGetCount(a) {
                    var e: CGPDFObjectRef?
                    guard CGPDFArrayGetObject(a, i, &e), let e, let s = object(e, depth: depth + 1) else { return nil }
                    parts.append(s)
                }
                return "[" + parts.joined(separator: " ") + "]"
            case .dictionary:
                var d: CGPDFDictionaryRef?; CGPDFObjectGetValue(o, .dictionary, &d)
                guard let d else { return "<< >>" }
                return dict(d, depth: depth + 1)
            case .stream:
                var s: CGPDFStreamRef?; CGPDFObjectGetValue(o, .stream, &s)
                guard let s else { return "null" }
                let key = unsafeBitCast(s, to: UnsafeRawPointer.self)
                if let n = streamNumbers[key] { return "\(n) 0 R" }
                let n = next; next += 1
                streamNumbers[key] = n
                queue.append((n, s))
                return "\(n) 0 R"
            @unknown default: return "null"
            }
        }

        mutating func dict(_ d: CGPDFDictionaryRef, depth: Int, skip: Set<String> = []) -> String? {
            let key = unsafeBitCast(d, to: UnsafeRawPointer.self)
            // 3.0.1: shared dictionaries are written out every time they are met: cap the total, so a crafted
            // file (A → 10 × B → 10 × C …) can't expand exponentially. Over the cap the original page is kept.
            dictVisits += 1
            if dictVisits > 200_000 { failed = true; return nil }
            if openDicts.contains(key) { return "null" }                 // a loop back (e.g. /Parent): cut it
            openDicts.insert(key); defer { openDicts.remove(key) }
            var entries: [(String, CGPDFObjectRef)] = []
            withUnsafeMutablePointer(to: &entries) { ptr in
                CGPDFDictionaryApplyBlock(d, { k, v, info in
                    info?.assumingMemoryBound(to: [(String, CGPDFObjectRef)].self).pointee.append((String(cString: k), v))
                    return true
                }, ptr)
            }
            var s = "<<"
            for (k, v) in entries.sorted(by: { $0.0 < $1.0 }) where !skip.contains(k) && k != "Parent" && k != "P" {
                guard let vs = object(v, depth: depth) else { return nil }
                s += " " + PDFTextStrip.name(k) + " " + vs
            }
            return s + " >>"
        }
    }

    /// PDF name with the characters a name can't hold written as #xx.
    static func name(_ s: String) -> String {
        var out = "/"
        for b in s.utf8 {
            let c = Character(UnicodeScalar(b))
            if b > 0x20 && b < 0x7F && !"()<>[]{}/%#".contains(c) { out.append(c) } else { out += String(format: "#%02X", b) }
        }
        return out
    }

    // MARK: - content stream filter

    enum ContentFilter {
        static let textShow: Set<String> = ["Tj", "TJ", "'", "\""]

        /// Copies the content, leaving out text-showing operators with their operands (when `stripText`) and
        /// everything inside optional-content sections whose layer is in `hidden` (/OC /name BDC … EMC).
        static func filter(_ d: Data, stripText: Bool, hidden: Set<String>) -> Data {
            let b = [UInt8](d)
            var out = Data(); out.reserveCapacity(b.count)
            var i = 0, segStart = 0
            var lastName = ""                      // the last name operand (for /OC /name BDC)
            var mcDepth = 0                        // marked-content nesting
            var hiddenFrom: Int? = nil             // depth at which a hidden layer started
            func isWS(_ c: UInt8) -> Bool { c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0x00 }
            func isDelim(_ c: UInt8) -> Bool { "()<>[]{}/%".utf8.contains(c) }
            func copy(_ from: Int, _ to: Int) { if hiddenFrom == nil, to > from { out.append(contentsOf: b[from..<to]) } }
            while i < b.count {
                let c = b[i]
                if isWS(c) { i += 1; continue }
                if c == 0x25 {                                    // % comment
                    while i < b.count && b[i] != 0x0A && b[i] != 0x0D { i += 1 }
                    continue
                }
                if c == 0x28 {                                    // ( string )
                    var depth = 0
                    while i < b.count {
                        if b[i] == 0x5C { i += 2; continue }
                        if b[i] == 0x28 { depth += 1 } else if b[i] == 0x29 { depth -= 1; if depth == 0 { i += 1; break } }
                        i += 1
                    }
                    continue
                }
                if c == 0x3C {                                    // <hex> or <<
                    if i + 1 < b.count && b[i + 1] == 0x3C { i += 2; continue }
                    while i < b.count && b[i] != 0x3E { i += 1 }
                    i += 1; continue
                }
                if c == 0x3E { i += 1; if i < b.count && b[i] == 0x3E { i += 1 }; continue }
                if c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D { i += 1; continue }
                if c == 0x2F {                                    // /name
                    let s = i + 1; i += 1
                    while i < b.count && !isWS(b[i]) && !isDelim(b[i]) { i += 1 }
                    lastName = String(decoding: b[s..<i], as: UTF8.self)
                    continue
                }
                // regular token: number or operator
                let s = i
                while i < b.count && !isWS(b[i]) && !isDelim(b[i]) { i += 1 }
                if i == s { i += 1; continue }
                let tok = String(decoding: b[s..<i], as: UTF8.self)
                if let f = tok.utf8.first, (f >= 0x30 && f <= 0x39) || f == 0x2D || f == 0x2B || f == 0x2E { continue }
                if tok == "true" || tok == "false" || tok == "null" { continue }
                // an operator ends the segment [segStart, i)
                if tok == "BI" {                                  // inline image: copy through EI untouched
                    var j = i
                    while j + 1 < b.count && !(b[j] == 0x49 && b[j + 1] == 0x44 && (j == 0 || isWS(b[j - 1]))) { j += 1 }
                    j += 3
                    while j + 1 < b.count && !(isWS(b[j - 1]) && b[j] == 0x45 && b[j + 1] == 0x49
                                               && (j + 2 >= b.count || isWS(b[j + 2]) || isDelim(b[j + 2]))) { j += 1 }
                    i = min(b.count, j + 2)
                    copy(segStart, i); segStart = i
                    continue
                }
                switch tok {
                case "BDC", "BMC":
                    mcDepth += 1
                    let startsHidden = tok == "BDC" && hiddenFrom == nil && !hidden.isEmpty && hidden.contains(lastName)
                    if startsHidden { hiddenFrom = mcDepth } else { copy(segStart, i) }   // a hidden section goes whole
                case "EMC":
                    if let h = hiddenFrom, h == mcDepth { hiddenFrom = nil } else { copy(segStart, i) }
                    mcDepth = max(0, mcDepth - 1)
                default:
                    if stripText && textShow.contains(tok) { /* dropped with its operands */ }
                    else { copy(segStart, i) }
                }
                segStart = i
            }
            copy(segStart, b.count)
            return out
        }
    }
}
