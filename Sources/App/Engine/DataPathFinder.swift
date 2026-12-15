import Foundation

/// 3.0.1 "Find path…" helper for a data source: a tree of the JSON / XML document (arrays and repeating
/// elements with their counts), Excel sheet names, and a table preview of the path the operator clicks.
/// Pure functions — the window calls them off the main thread.
struct DataPathNode: Identifiable, Hashable {
    enum Kind: Hashable { case object, array(Int), value(String), repeating(Int) }
    let id: String          // unique key in the tree
    let name: String
    let kind: Kind
    /// The path written to the source's "Sheet / path" field when this node is picked
    /// (for a value or object: the nearest array above it; "" = none).
    let pick: String
    var children: [DataPathNode]?

    var isTable: Bool { if case .array = kind { return true }; if case .repeating = kind { return true }; return false }
}

enum DataPathFinder {
    static let maxDepth = 8
    static let maxKeys = 200

    // MARK: JSON

    static func jsonTree(_ data: Data) -> DataPathNode? {
        guard let root = JSONValue.parse(DataFormats.text(data)) else { return nil }
        return jsonNode(root, name: L("(최상위)"), path: "", arrayPath: "", depth: 0, key: "r")
    }

    /// `key`: the node's position in the tree ("r/2/0") — unique even when names repeat or contain dots.
    private static func jsonNode(_ v: JSONValue, name: String, path: String, arrayPath: String, depth: Int, key: String) -> DataPathNode {
        func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : a + "." + b }
        switch v {
        case .object(let kv):
            let kids = depth >= maxDepth ? [] : kv.prefix(maxKeys).enumerated().map { n, e in
                jsonNode(e.1, name: e.0, path: join(path, e.0), arrayPath: arrayPath, depth: depth + 1, key: key + "/\(n)")
            }
            return DataPathNode(id: key, name: name, kind: .object, pick: arrayPath, children: kids.isEmpty ? nil : kids)
        case .array(let a):
            // the first item's fields show what one row holds; arrays inside it are reached by index ("games.0.players")
            var kids: [DataPathNode]? = nil
            if depth < maxDepth, let first = a.first, case .object(let kv) = first {
                let base = join(path, "0")
                kids = kv.prefix(maxKeys).enumerated().map { n, e in
                    jsonNode(e.1, name: e.0, path: join(base, e.0), arrayPath: path, depth: depth + 1, key: key + "/\(n)")
                }
            }
            return DataPathNode(id: key, name: name, kind: .array(a.count), pick: path, children: kids?.isEmpty == true ? nil : kids)
        default:
            return DataPathNode(id: key, name: name, kind: .value(short(v)), pick: arrayPath, children: nil)
        }
    }

    private static func short(_ v: JSONValue) -> String {
        let t: String
        switch v {
        case .string(let s): t = "\"" + s + "\""
        case .null: t = "null"
        default: t = v.cellText
        }
        return t.count > 40 ? String(t.prefix(40)) + "…" : t
    }

    // MARK: XML

    /// Distinct child elements per level, with how often each repeats; picking one uses its path
    /// ("channel/item" — the reader takes the last name).
    static func xmlTree(_ data: Data) -> DataPathNode? {
        guard let root = XMLNode.parse(data) else { return nil }
        return xmlNode([root], repeats: 1, name: root.name, path: root.name, depth: 0, key: "r")
    }

    private static func xmlNode(_ same: [XMLNode], repeats: Int, name: String, path: String, depth: Int, key: String) -> DataPathNode {
        let first = same[0]
        var order: [String] = []
        var groups: [String: [XMLNode]] = [:]
        var most: [String: Int] = [:]        // how often a child repeats inside ONE parent (item × 20, title × 1)
        for n in same.prefix(50) {           // children of a few instances: enough to find every field
            var here: [String: Int] = [:]
            for c in n.children {
                if groups[c.name] == nil { order.append(c.name) }
                groups[c.name, default: []].append(c)
                here[c.name, default: 0] += 1
            }
            for (k, v) in here { most[k] = max(most[k] ?? 0, v) }
        }
        let kids: [DataPathNode] = depth >= maxDepth ? [] : order.prefix(maxKeys).enumerated().map { k, n in
            xmlNode(groups[n]!, repeats: most[n] ?? 1, name: n, path: path + "/" + n, depth: depth + 1, key: key + "/\(k)")
        }
        let count = repeats
        let kind: DataPathNode.Kind
        if count > 1 { kind = .repeating(count) }
        else if first.children.isEmpty {
            let t = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
            kind = .value(t.count > 40 ? String(t.prefix(40)) + "…" : t)
        } else { kind = .object }
        let pick = count > 1 ? path.split(separator: "/").dropFirst().joined(separator: "/") : ""
        return DataPathNode(id: key, name: name, kind: kind, pick: pick, children: kids.isEmpty ? nil : kids)
    }

    // MARK: Excel

    /// Sheet names in workbook order.
    static func excelSheets(_ data: Data) -> [String] {
        guard let zip = Zip(data), let wb = zip.file("xl/workbook.xml").flatMap({ XMLNode.parse($0) }) else { return [] }
        return wb.all("sheet").compactMap { $0.attrs["name"] }
    }

    // MARK: Preview

    struct Preview: Equatable { var headers: [String]; var rows: [[String]]; var count: Int; var error: String? }

    static func preview(_ data: Data, format: DataFormat, name: String, path: String, hasHeader: Bool) -> Preview {
        do {
            let t = try DataFormats.parse(data, format: format, name: name, path: path, hasHeader: hasHeader)
            let width = max(t.headers?.count ?? 0, t.rows.map(\.count).max() ?? 0)
            let headers = t.headers ?? (0..<width).map { Lf("열 %@", "\($0 + 1)") }
            return Preview(headers: headers, rows: Array(t.rows.prefix(3)), count: t.rows.count, error: nil)
        } catch let e as DataFormatError {
            return Preview(headers: [], rows: [], count: 0, error: DataSource.describe(e))
        } catch {
            return Preview(headers: [], rows: [], count: 0, error: error.localizedDescription)
        }
    }

    /// The source's raw bytes (file or address, Google Sheets resolved), for the finder.
    static func load(_ address: String, done: @escaping (Data?, String?) -> Void) {
        guard let url = DataSource.resolvedURL(address) else { done(nil, L("주소를 해석할 수 없음")); return }
        if url.isFileURL {
            DispatchQueue.global(qos: .utility).async {
                let d = try? Data(contentsOf: url)
                DispatchQueue.main.async { done(d, d == nil ? Lf("파일 없음: %@", url.lastPathComponent) : nil) }
            }
            return
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("HongMix", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { d, resp, e in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if let d, code < 400 { done(d, nil) }
                else { done(nil, e?.localizedDescription ?? DataSource.httpMessage(code, url: url, body: d)) }
            }
        }.resume()
    }
}
