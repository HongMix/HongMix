import Foundation

// 3.0.0 (experimental): reads vMix GT Title Designer files (.gtzip / .gtxml) into a plain intermediate form.
// Pure Foundation (+ the small `Zip` reader from DataSourceFormats.swift): no UI, no engine, no title model.
// GTImportMap.swift turns the result into a TitleDocument. Tested standalone by tests/gtimport.
//
// Written from scratch from the file format itself (a ZIP holding document.xml + resources.xml + images).
// No code from other GT tools is used. Only files the user owns are meant to be imported.

// MARK: - Errors, limits

enum GTImportError: Error, Equatable {
    case notAnArchive              // not a ZIP
    case noDocument                // no document.xml
    case badXML(String)            // the XML doesn't parse
    case unsafe(String)            // path escape, DOCTYPE/entities, too large
    case empty                     // nothing we can draw
}

enum GTLimits {
    static let maxDocumentBytes = 8 << 20          // document.xml
    static let maxResourcesBytes = 1 << 20         // resources.xml
    static let maxTotalBytes = 200 << 20           // everything we unpack
    static let maxImageSide = 16_384               // decoded image side we accept at all
    static let maxEntries = 2_000
    static let maxNodes = 200_000
    static let maxDepth = 64
}

// MARK: - XML tree

final class GTNode {
    let name: String
    var attrs: [String: String]
    var children: [GTNode] = []
    var text = ""
    init(_ name: String, _ attrs: [String: String]) { self.name = name; self.attrs = attrs }

    /// Attribute by exact name, then case-insensitively.
    func attr(_ key: String) -> String? {
        if let v = attrs[key] { return v }
        return attrs.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }
    func child(_ n: String) -> GTNode? { children.first { $0.name == n } }
    /// Property element of this node: `<Rectangle.Fill>` of a `<Rectangle>`.
    func property(_ p: String) -> GTNode? { child(name + "." + p) }
}

enum GTXML {
    /// Bytes → text. The files say `encoding="utf-16"` in the header but are UTF-8 on disk, so the header is not
    /// trusted: BOM first, then strict UTF-8, then UTF-16 (either order).
    static func decode(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(4))
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if b.starts(with: [0xFF, 0xFE]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) }
        if b.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        // UTF-16 without a BOM: the first character is ASCII ("<"), so one of the two bytes is 0 (a NUL byte would
        // also pass as UTF-8, so this is checked first)
        if b.count >= 2 && b[1] == 0 && b[0] != 0 { return String(data: data, encoding: .utf16LittleEndian) }
        if b.count >= 2 && b[0] == 0 && b[1] != 0 { return String(data: data, encoding: .utf16BigEndian) }
        return String(data: data, encoding: .utf8)
    }

    /// Parses XML text into a tree. External entities and DTDs are refused (no XXE, no entity bombs).
    static func parse(_ data: Data) throws -> GTNode {
        guard var text = decode(data) else { throw GTImportError.badXML("encoding") }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        if let r = text.range(of: #"^\s*<\?xml[^>]*\?>"#, options: .regularExpression) { text.removeSubrange(r) }
        let lower = text.lowercased()
        if lower.contains("<!doctype") || lower.contains("<!entity") { throw GTImportError.unsafe("DOCTYPE") }
        let reader = Reader()
        let p = XMLParser(data: Data(text.utf8))
        p.shouldResolveExternalEntities = false
        p.shouldProcessNamespaces = false
        p.delegate = reader
        guard p.parse(), let root = reader.root, reader.error == nil else {
            throw reader.error ?? GTImportError.badXML(p.parserError?.localizedDescription ?? "parse")
        }
        return root
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var root: GTNode?
        var stack: [GTNode] = []
        var count = 0
        var error: GTImportError?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            count += 1
            if count > GTLimits.maxNodes || stack.count >= GTLimits.maxDepth {
                error = .unsafe("size")
                parser.abortParsing()
                return
            }
            let n = GTNode(name, attributes)
            if let top = stack.last { top.children.append(n) } else if root == nil { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
    }
}

// MARK: - Colours and brushes

struct GTColor: Equatable {
    var r: Double, g: Double, b: Double, a: Double       // 0…1

    /// "#AARRGGBB" (GT order, alpha first), "#RRGGBB", "#ARGB", a few names.
    init?(_ s: String?) {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        switch t.lowercased() {
        case "transparent": self = GTColor(r: 0, g: 0, b: 0, a: 0); return
        case "white": self = GTColor(r: 1, g: 1, b: 1, a: 1); return
        case "black": self = GTColor(r: 0, g: 0, b: 0, a: 1); return
        default: break
        }
        guard t.hasPrefix("#") else { return nil }
        t.removeFirst()
        if t.count == 4 { t = t.map { "\($0)\($0)" }.joined() }          // #ARGB
        guard t.count == 6 || t.count == 8, let v = UInt32(t, radix: 16) else { return nil }
        let hasA = t.count == 8
        a = hasA ? Double((v >> 24) & 0xFF) / 255 : 1
        r = Double((v >> 16) & 0xFF) / 255
        g = Double((v >> 8) & 0xFF) / 255
        b = Double(v & 0xFF) / 255
    }
    init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }

    /// HongMix order: "#RRGGBB" or "#RRGGBBAA".
    var hex: String {
        func c(_ x: Double) -> Int { max(0, min(255, Int((x * 255).rounded()))) }
        let rgb = String(format: "#%02X%02X%02X", c(r), c(g), c(b))
        return a >= 0.998 ? rgb : rgb + String(format: "%02X", c(a))
    }
}

struct GTBrush: Equatable {
    enum Kind: Equatable { case solid, linear, radial, bitmap, other(String) }
    var kind: Kind = .solid
    var color: GTColor?
    var stops: [(pos: Double, color: GTColor)] = []
    var start: (x: Double, y: Double) = (0, 0)
    var end: (x: Double, y: Double) = (0, 1)

    static func == (a: GTBrush, b: GTBrush) -> Bool {
        a.kind == b.kind && a.color == b.color && a.stops.count == b.stops.count
            && zip(a.stops, b.stops).allSatisfy { $0.pos == $1.pos && $0.color == $1.color }
            && a.start == b.start && a.end == b.end
    }
}

// MARK: - Intermediate document

struct GTElement {
    enum Kind: Equatable { case text, rectangle, ellipse, image, ticker, other(String) }
    var kind: Kind
    var name = ""
    var x = 0.0, y = 0.0, w = 0.0, h = 0.0          // composition pixels, layers already added up
    var rotation = 0.0                              // radians (GT), clockwise
    var opacity = 1.0                               // layers multiplied in
    var visible = true
    // text
    var text = ""
    var fontFamily = ""
    var fontSize = 0.0                              // px
    var fontWeight = ""
    var italic = false
    var textAlign = "Left"
    var verticalAlign = "Top"
    var wrapText = true
    var lineSpacing = 0.0
    var uppercase = false
    var shrink = false
    var strokeThickness = 0.0
    // shapes
    var fill: GTBrush?
    var stroke: GTBrush?
    var radius: Double?
    var dashed = false
    var hasFillProperty = false
    // image
    var imageSources: [String] = []
    var sizeMode = ""
    // ticker
    var tickerSpeed = 0.0
    var tickerDirection = ""
    // flags and leftovers
    var shadow = false
    var anchor = ""
    var layerPath: [String] = []                    // names of the layers around it, outermost first
    var unsupported: [String] = []                  // features seen but not drawn (Mask, Crop, Reflection …)
}

struct GTAnimation: Equatable {
    var storyboard: String                          // TransitionIn, TransitionOut, Page1, Continuous …
    var kind: String                                // Fade, Fly, Expand …
    var object: String
    var delay = 0.0
    var duration = 1.0
    var direction = ""
    var interpolation = ""
}

struct GTDocument {
    var width = 1920.0, height = 1080.0
    var elements: [GTElement] = []                  // document order = back to front
    var animations: [GTAnimation] = []
    var layers = 0
    var layersScaled = 0                            // layers whose inner size differs from their box
    var layersRotated = 0                           // layers with a rotation of their own (not applied)
    var layerEffects: Set<String> = []              // effects set on layers (not applied)
    var unknownElements: [String: Int] = [:]        // element names we don't know
    var resources: [String: String] = [:]           // resource path (lower-cased) → zip entry name
    var resourceFrames: [String: Int] = [:]         // resource path → number of frames (>1: image sequence)
    var resourceSequences: [String: [String]] = [:] // 3.0.1: resource path → every frame's zip entry (sequences)
}

// MARK: - Parser

enum GTParser {
    /// "a,b,c" → numbers (invariant decimal point).
    static func numbers(_ s: String?) -> [Double] {
        guard let s else { return [] }
        // a bad or empty part counts as 0: left out, the parts after it would move up into its place
        return s.split(separator: ",", omittingEmptySubsequences: false).map { number(String($0)) ?? 0 }
    }
    static func bool(_ s: String?, _ d: Bool) -> Bool {
        guard let s = s?.lowercased() else { return d }
        return s == "true" ? true : s == "false" ? false : d
    }
    /// Also nil for "NaN" and "inf": Double() reads them.
    static func number(_ s: String?) -> Double? { s.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.isFinite ? $0 : nil } }

    static func brush(_ node: GTNode?) -> GTBrush? {
        guard let holder = node else { return nil }
        // <X.Fill><Brush …/></X.Fill>  (or the Brush itself)
        let b = holder.name == "Brush" ? holder : (holder.child("Brush") ?? holder.children.first)
        guard let b else { return nil }
        var out = GTBrush()
        out.color = GTColor(b.attr("Color"))
        switch (b.attr("Type") ?? "Solid").lowercased() {
        case "solid", "solidcolor", "": out.kind = .solid
        case "lineargradient": out.kind = .linear
        case "radialgradient": out.kind = .radial
        case "bitmap", "image": out.kind = .bitmap
        case let t: out.kind = .other(t)
        }
        if let s = b.child("Brush.Stops") ?? b.children.first(where: { $0.name.hasSuffix(".Stops") }) {
            for st in s.children where st.name == "GradientStop" {
                guard let c = GTColor(st.attr("Color")) else { continue }
                out.stops.append((number(st.attr("Position")) ?? 0, c))
            }
        }
        let sp = numbers(b.attr("StartPoint")), ep = numbers(b.attr("EndPoint"))
        if sp.count >= 2 { out.start = (sp[0], sp[1]) }
        if ep.count >= 2 { out.end = (ep[0], ep[1]) }
        return out
    }

    static func parse(documentXML: Data, resourcesXML: Data? = nil) throws -> GTDocument {
        let root = try GTXML.parse(documentXML)
        guard root.name == "Composition" else { throw GTImportError.badXML("no Composition") }
        var doc = GTDocument()
        let dims = numbers(root.attr("Width")) + numbers(root.attr("Height"))
        if dims.count >= 2, dims[0] >= 16, dims[1] >= 16, dims[0] <= 16_384, dims[1] <= 16_384 {
            doc.width = dims[0]; doc.height = dims[1]
        }
        if let rx = resourcesXML, let rr = try? GTXML.parse(rx) { readResources(rr, into: &doc) }
        walk(root, dx: 0, dy: 0, opacity: 1, visible: true, layers: [], doc: &doc)
        collectStoryboards(root, into: &doc)
        return doc
    }

    // resources.xml: <resource filename="folder\icon.png"><source guid="…">folder\icon.png</source></resource>
    static func readResources(_ root: GTNode, into doc: inout GTDocument) {
        for r in root.children where r.name == "resource" {
            let sources = r.children.filter { $0.name == "source" }
            guard let first = sources.first else { continue }
            let entry = (first.attr("guid") ?? first.text).trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.isEmpty { continue }
            let keys = [r.attr("filename"), first.text.trimmingCharacters(in: .whitespacesAndNewlines)].compactMap { $0 }
            let all = sources.map { ($0.attr("guid") ?? $0.text).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            for k in keys where !k.isEmpty {
                doc.resources[normKey(k)] = entry
                doc.resourceFrames[normKey(k)] = sources.count
                if all.count > 1 { doc.resourceSequences[normKey(k)] = all }
            }
        }
    }
    static func normKey(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "/").lowercased() }

    private static func kind(of name: String) -> GTElement.Kind? {
        switch name {
        case "TextBlock", "Text": return .text
        case "Rectangle": return .rectangle
        case "Ellipse": return .ellipse
        case "Image": return .image
        case "Ticker": return .ticker
        default: return nil
        }
    }

    /// The elements inside a composition node (or a Layer's `Layer.Composition > Composition`).
    private static func walk(_ comp: GTNode, dx: Double, dy: Double, opacity: Double, visible: Bool, layers: [String],
                             doc: inout GTDocument) {
        for n in comp.children {
            if n.name == "Storyboard" || n.name.hasPrefix("Composition.") || n.name == "Storyboards" { continue }
            if n.name == "Layer" {
                doc.layers += 1
                if rotation(n) ?? 0 != 0 { doc.layersRotated += 1 }
                for f in n.property("Effects")?.children ?? [] { doc.layerEffects.insert(f.name) }
                let loc = numbers(n.attr("Location")), dim = numbers(n.attr("Dimensions"))
                let lx = (loc.count >= 1 ? loc[0] : 0), ly = (loc.count >= 2 ? loc[1] : 0)
                let op = opacity * (number(n.attr("Opacity")) ?? 1)
                let vis = visible && bool(n.attr("Visible"), true)
                let inner = n.child("Layer.Composition")?.child("Composition") ?? n.child("Composition")
                if let inner {
                    let iw = number(inner.attr("Width")), ih = number(inner.attr("Height"))
                    if dim.count >= 2, let iw, let ih, abs(iw - dim[0]) > 1 || abs(ih - dim[1]) > 1 { doc.layersScaled += 1 }
                    walk(inner, dx: dx + lx, dy: dy + ly, opacity: op, visible: vis,
                         layers: layers + [n.attr("Name") ?? "Layer"], doc: &doc)
                }
                continue
            }
            guard let k = kind(of: n.name) else {
                if !n.name.contains(".") { doc.unknownElements[n.name, default: 0] += 1 }
                continue
            }
            var e = GTElement(kind: k)
            e.name = n.attr("Name") ?? ""
            let loc = numbers(n.attr("Location")), dim = numbers(n.attr("Dimensions"))
            e.x = dx + (loc.count >= 1 ? loc[0] : 0)
            e.y = dy + (loc.count >= 2 ? loc[1] : 0)
            e.w = dim.count >= 1 ? dim[0] : 0
            e.h = dim.count >= 2 ? dim[1] : 0
            e.opacity = max(0, min(1, opacity * (number(n.attr("Opacity")) ?? 1)))
            e.visible = visible && bool(n.attr("Visible"), true)
            e.layerPath = layers
            e.anchor = n.attr("Anchor") ?? ""
            e.fill = brush(n.property("Fill"))
            e.hasFillProperty = n.property("Fill") != nil
            e.stroke = brush(n.property("Stroke"))
            e.strokeThickness = number(n.attr("StrokeThickness")) ?? 0
            e.dashed = n.property("StrokeStyle") != nil || n.attr("DashStyle") != nil
            if let r = rotation(n) { e.rotation = r }
            e.radius = number(n.attr("Radius") ?? n.attr("CornerRadius"))
            for prop in ["Mask", "Crop", "Bounding"] where n.property(prop) != nil { e.unsupported.append(prop) }
            if let fx = n.property("Effects") {
                for f in fx.children {
                    if f.name == "Shadow" { e.shadow = true } else { e.unsupported.append(f.name) }
                }
            }
            switch k {
            case .text, .ticker:
                readText(n, into: &e)
            case .image:
                if let bm = n.property("Bitmap") {
                    for b in bm.children where b.name == "Bitmap" || b.name == "Source" {
                        if let s = b.attr("Source") ?? (b.text.isEmpty ? nil : b.text) { e.imageSources.append(s) }
                    }
                    if e.imageSources.isEmpty, let s = bm.attr("Source") { e.imageSources.append(s) }
                }
                e.sizeMode = n.attr("SizeMode") ?? ""
            default: break
            }
            doc.elements.append(e)
        }
    }

    /// The node's own rotation: an attribute, or its Transform property (which wins).
    private static func rotation(_ n: GTNode) -> Double? {
        var out = number(n.attr("Rotation") ?? n.attr("Rotate"))
        if let t = n.property("Transform") {
            let tn = t.attr("Rotate") != nil ? t : (t.children.first ?? t)
            if let r = number(tn.attr("Rotate") ?? tn.attr("Rotation")) { out = r }
        }
        return out
    }

    private static func readText(_ n: GTNode, into e: inout GTElement) {
        // a ticker keeps its text in its template: <Ticker.Template><TextBlock Text="…"/></Ticker.Template>
        var t = n
        if e.kind == .ticker {
            e.tickerSpeed = number(n.attr("Speed")) ?? 0
            e.tickerDirection = n.attr("Direction") ?? ""
            if let tpl = n.property("Template"), let tb = tpl.child("TextBlock") {
                t = tb
                e.fill = brush(tb.property("Fill")) ?? e.fill
            }
        }
        e.text = t.attr("Text") ?? ""
        e.fontFamily = t.attr("FontFamily") ?? ""
        e.fontSize = number(t.attr("FontSize")) ?? 0
        e.fontWeight = t.attr("FontWeight") ?? ""
        let style = (t.attr("FontStyle") ?? "").lowercased()
        e.italic = style.contains("italic") || style.contains("oblique")
        e.textAlign = t.attr("TextAlign") ?? "Left"
        e.verticalAlign = t.attr("VerticalAlign") ?? "Top"
        e.wrapText = (t.attr("TextWordWrapping") ?? "Wrap").lowercased() != "nowrap"
        e.lineSpacing = number(t.attr("LineSpacing")) ?? 0
        let effect = (t.attr("TextEffect") ?? "").lowercased()
        e.uppercase = effect.contains("uppercase")
        let auto = (t.attr("AutoSize") ?? "").lowercased()
        e.shrink = auto.contains("shrink")
        if t !== n {
            e.strokeThickness = number(t.attr("StrokeThickness")) ?? e.strokeThickness
            e.stroke = brush(t.property("Stroke")) ?? e.stroke
        }
    }

    // MARK: storyboards

    static func collectStoryboards(_ root: GTNode, into doc: inout GTDocument) {
        func visit(_ n: GTNode) {
            if n.name == "Storyboard" {
                let type = n.attr("Type") ?? "TransitionIn"
                let list = n.child("Storyboard.Animations")?.children ?? n.children.filter { !$0.name.hasPrefix("Storyboard.") }
                for a in list {
                    var g = GTAnimation(storyboard: type, kind: a.name, object: a.attr("Object") ?? "")
                    g.delay = number(a.attr("Delay")) ?? 0
                    g.duration = number(a.attr("Duration")) ?? 1
                    g.direction = a.attr("Direction") ?? ""
                    g.interpolation = a.attr("Interpolation") ?? ""
                    doc.animations.append(g)
                }
                return
            }
            for c in n.children { visit(c) }
        }
        visit(root)
    }
}

// MARK: - Archive

struct GTPackage {
    var document: GTDocument
    var images: [String: Data]          // zip entry name → bytes (only those the document refers to)
    var thumbnail: Data?                // the file's own thumbnail.png (for comparing with our rendering)
    var title: String                   // suggested name
}

enum GTArchive {
    /// Entry names that could escape a folder (we never unpack by name, but a file that tries is refused).
    static func isUnsafe(_ name: String) -> Bool {
        if name.hasPrefix("/") || name.hasPrefix("\\") || name.contains(":") { return true }
        let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: false)
        return parts.contains("..")
    }

    static func read(_ data: Data, title: String = "") throws -> GTPackage {
        guard let zip = Zip(data) else { throw GTImportError.notAnArchive }
        let names = zip.names
        if names.count > GTLimits.maxEntries { throw GTImportError.unsafe("entries") }
        if let bad = names.first(where: isUnsafe) { throw GTImportError.unsafe(bad) }
        guard let docData = zip.file("document.xml") else { throw GTImportError.noDocument }
        guard docData.count <= GTLimits.maxDocumentBytes else { throw GTImportError.unsafe("document.xml size") }
        var total = docData.count
        var resData: Data?
        if let r = zip.file("resources.xml") {
            guard r.count <= GTLimits.maxResourcesBytes else { throw GTImportError.unsafe("resources.xml size") }
            resData = r; total += r.count
        }
        let doc = try GTParser.parse(documentXML: docData, resourcesXML: resData)
        var images: [String: Data] = [:]
        for e in doc.elements where e.kind == .image {
            guard let src = e.imageSources.first, let entry = entryName(for: src, doc: doc, names: names),
                  images[entry] == nil, let d = zip.file(entry) else { continue }
            total += d.count
            if total > GTLimits.maxTotalBytes { throw GTImportError.unsafe("size") }
            images[entry] = d
        }
        // 3.0.1: every frame of image sequences (they become a looping video layer); stops quietly at the size limit
        seq: for e in doc.elements where e.kind == .image {
            for entry in sequenceEntries(e, doc: doc, names: names).dropFirst() where images[entry] == nil {
                guard let d = zip.file(entry), total + d.count <= GTLimits.maxTotalBytes else { break seq }
                total += d.count
                images[entry] = d
            }
        }
        var thumb: Data?
        if let t = zip.file("thumbnail.png"), t.count <= 4 << 20 { thumb = t }
        return GTPackage(document: doc, images: images, thumbnail: thumb, title: title)
    }

    /// 3.0.1: the zip entries of an image element's frames (2+ = an image sequence; at most 600).
    static func sequenceEntries(_ e: GTElement, doc: GTDocument, names: [String]) -> [String] {
        if e.imageSources.count > 1 {
            return Array(e.imageSources.compactMap { entryName(for: $0, doc: doc, names: names) }.prefix(600))
        }
        guard let src = e.imageSources.first, let all = doc.resourceSequences[GTParser.normKey(src)] else { return [] }
        return Array(all.filter { names.contains($0) }.prefix(600))
    }

    /// `Bitmap Source` path → zip entry (through resources.xml; a direct entry name works too).
    static func entryName(for source: String, doc: GTDocument, names: [String]) -> String? {
        let key = GTParser.normKey(source)
        if let e = doc.resources[key], names.contains(e) { return e }
        if let hit = names.first(where: { $0 == source }) { return hit }
        // last resort: the file name part
        let leaf = key.split(separator: "/").last.map(String.init) ?? key
        if let e = doc.resources.first(where: { $0.key.hasSuffix("/" + leaf) || $0.key == leaf })?.value, names.contains(e) { return e }
        return nil
    }

    /// A bare document.xml (.gtxml): no images.
    static func readXML(_ data: Data, title: String = "") throws -> GTPackage {
        guard data.count <= GTLimits.maxDocumentBytes else { throw GTImportError.unsafe("document.xml size") }
        return GTPackage(document: try GTParser.parse(documentXML: data), images: [:], thumbnail: nil, title: title)
    }
}
