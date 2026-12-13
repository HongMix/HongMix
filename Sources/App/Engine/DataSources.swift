import Foundation
import Combine

/// vMix "Data Sources": a Google Sheet, CSV, Excel file, JSON / XML / RSS feed or text file feeds title fields
/// (names, scores, logos, whole tables…). Sources are polled; each binding maps a column of a row to a title
/// field's text, image, colour or visibility, or a whole source to a table field.
/// Models and file formats: DataSourceFormats.swift.

final class DataSource: ObservableObject, Identifiable {
    let id: UUID
    @Published var config: DataSourceConfig
    @Published private(set) var headers: [String] = []
    @Published private(set) var rows: [[String]] = []
    @Published private(set) var status = L("대기 중")
    @Published private(set) var loaded = false          // read at least once (bindings may write)
    fileprivate var lastFetch: Date = .distantPast
    fileprivate var lastAutoNext = Date()
    fileprivate var fetching = false

    init(_ c: DataSourceConfig) {
        id = c.id
        config = c
    }

    /// Google Sheets "…/spreadsheets/d/<id>/edit#gid=<gid>" → CSV export URL.
    static func resolvedURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("/") || t.hasPrefix("~") { return URL(fileURLWithPath: (t as NSString).expandingTildeInPath) }
        guard var comps = URLComponents(string: t) else { return nil }
        if comps.host?.contains("docs.google.com") == true, comps.path.contains("/spreadsheets/d/"),
           let r = comps.path.range(of: "/spreadsheets/d/") {
            let rest = comps.path[r.upperBound...]
            let sheetID = rest.split(separator: "/").first.map(String.init) ?? ""
            var gid = "0"
            if let f = comps.fragment, let g = f.components(separatedBy: "gid=").last, !g.isEmpty { gid = g }
            if let g = comps.queryItems?.first(where: { $0.name == "gid" })?.value { gid = g }
            comps.path = "/spreadsheets/d/\(sheetID)/export"
            comps.queryItems = [URLQueryItem(name: "format", value: "csv"), URLQueryItem(name: "gid", value: gid)]
            comps.fragment = nil
        }
        return comps.url
    }

    func fetch(completion: @escaping () -> Void) {
        guard !fetching, let url = DataSource.resolvedURL(config.url) else {
            if DataSource.resolvedURL(config.url) == nil { status = L("주소를 해석할 수 없음") }
            return
        }
        fetching = true
        lastFetch = Date()
        let cfg = config
        let finish: (Data?, String?) -> Void = { [weak self] data, err in
            // parsing (Excel unzip, big feeds) off the main thread
            DispatchQueue.global(qos: .utility).async {
                var table: DataTable?
                var message = err
                if let data {
                    do {
                        table = try DataFormats.parse(data, format: cfg.format, name: cfg.url, path: cfg.path, hasHeader: cfg.hasHeader)
                        if cfg.transpose, let t = table { table = DataFormats.transposed(t) }
                    }
                    catch let e as DataFormatError { message = DataSource.describe(e) }
                    catch { message = error.localizedDescription }
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.fetching = false
                    guard let table else {
                        self.status = Lf("불러오기 실패: %@", "\(message ?? "")")
                        return
                    }
                    let width = max(table.headers?.count ?? 0, table.rows.map { $0.count }.max() ?? 0)
                    let headers = table.headers ?? (0..<width).map { Lf("열 %@", "\($0 + 1)") }
                    if headers != self.headers { self.headers = headers }
                    if table.rows != self.rows { self.rows = table.rows }
                    self.loaded = true
                    let df = DateFormatter()
                    df.dateFormat = "HH:mm:ss"
                    self.status = Lf("%@행 · %@ 갱신", "\(table.rows.count)", "\(df.string(from: Date()))")
                    completion()
                }
            }
        }
        if url.isFileURL {
            DispatchQueue.global(qos: .utility).async {
                if let d = try? Data(contentsOf: url) { finish(d, nil) } else { finish(nil, L("파일 없음")) }
            }
        } else {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            req.setValue("HongMix", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: req) { d, resp, e in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if let d = d, code < 400 {
                    finish(d, nil)
                } else {
                    finish(nil, e?.localizedDescription ?? Lf("HTTP %@ — 시트를 '링크가 있는 모든 사용자'로 공유했는지 확인", "\(code)"))
                }
            }.resume()
        }
    }

    static func describe(_ e: DataFormatError) -> String {
        switch e {
        case .notExcel: return L("Excel 파일(.xlsx)이 아닙니다")
        case .noSheet(let s): return Lf("시트를 찾을 수 없음: %@", s)
        case .badJSON: return L("JSON을 읽을 수 없음")
        case .pathNotFound(let p): return Lf("경로를 찾을 수 없음: %@", p)
        case .badXML: return L("XML을 읽을 수 없음")
        case .noRows: return L("반복되는 항목을 찾을 수 없음 — 경로에 행 요소 이름을 넣으세요")
        }
    }

    /// Image cell → path or URL: a bare file name is looked up next to a local source file
    /// (or relative to a web source's address).
    func resolvePath(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.addedRemotely {
            // a sheet set up from another device can't make this Mac show its own files
            if t.hasPrefix("/") || t.hasPrefix("~") || t.lowercased().hasPrefix("file:") { return "" }
            if t.contains("://") { return t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") ? t : "" }
        }
        if t.isEmpty || t.hasPrefix("/") || t.hasPrefix("~") || t.contains("://") { return t }
        guard let base = DataSource.resolvedURL(config.url) else { return t }
        if base.isFileURL { return base.deletingLastPathComponent().appendingPathComponent(t).path }
        return URL(string: t, relativeTo: base)?.absoluteString ?? t
    }

    func value(column: Int) -> String? {
        guard rows.indices.contains(config.row), rows[config.row].indices.contains(column) else { return nil }
        return rows[config.row][column]
    }
}

final class DataSourceManager: ObservableObject {
    @Published var sources: [DataSource] = []
    @Published var bindings: [DataBinding] = []
    weak var engine: SwitcherEngine?
    private var timer: Timer?

    func start(engine: SwitcherEngine) {
        self.engine = engine
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = Date()
        for s in sources {
            if now.timeIntervalSince(s.lastFetch) >= max(1, s.config.pollSeconds) {
                s.fetch { [weak self] in self?.apply() }
            }
            if s.config.autoNext, now.timeIntervalSince(s.lastAutoNext) >= max(1, s.config.autoNextSeconds) {
                s.lastAutoNext = now
                step(s, by: 1, wrap: s.config.loop)
            }
        }
    }

    /// Pushes the bound cells into the title fields (one document write per title, only when something changed).
    func apply() {
        guard let engine = engine else { return }
        var docs: [UUID: (TitleInput, TitleDocument)] = [:]
        for b in bindings {
            guard let src = sources.first(where: { $0.id == b.sourceID }), src.loaded,
                  let t = engine.input(withID: b.inputID) as? TitleInput else { continue }
            var doc = docs[t.id]?.1 ?? t.document
            guard let idx = doc.fields.firstIndex(where: { $0.id == b.fieldID }) else { continue }
            if b.target == .table {
                // whole source: header row (when the table shows one) + every row; the selected row is highlighted
                let header = doc.fields[idx].tableHeader ? [src.headers] : []
                doc.fields[idx].text = DataFormats.csv(header + src.rows)
                doc.fields[idx].tableHighlight = b.rowMode == .selected ? src.config.row + b.rowOffset : -1
            } else {
                guard let v = b.value(rows: src.rows, headers: src.headers, selected: src.config.row) else { continue }
                switch b.target {
                case .text, .allRows: doc.fields[idx].text = v
                case .image: doc.fields[idx].imagePath = src.resolvePath(v)
                case .color:
                    let c = APIProcessor.colorValue(v)
                    if HexColor.parse(c) != nil { doc.fields[idx].color = c }
                case .visible: doc.fields[idx].visible = DataFormats.truthy(v)
                case .table: break
                }
            }
            docs[t.id] = (t, doc)
        }
        for (t, doc) in docs.values where t.document != doc { t.document = doc }
    }

    func add(_ c: DataSourceConfig) {
        let s = DataSource(c)
        sources.append(s)
        s.fetch { [weak self] in self?.apply() }
    }

    func remove(_ s: DataSource) {
        sources.removeAll { $0.id == s.id }
        bindings.removeAll { $0.sourceID == s.id }
    }

    func source(named n: String) -> DataSource? {
        sources.first { $0.config.name.caseInsensitiveCompare(n) == .orderedSame } ?? sources.first { $0.id.uuidString == n }
    }

    func select(_ s: DataSource, row: Int) {
        guard !s.rows.isEmpty else { s.config.row = max(0, row); return }
        s.config.row = max(0, min(s.rows.count - 1, row))
        apply()
    }

    func step(_ s: DataSource, by d: Int, wrap: Bool = false) {
        guard !s.rows.isEmpty else { return }
        select(s, row: DataSourceConfig.nextRow(s.config.row, by: d, count: s.rows.count, wrap: wrap))
    }

    var configs: [DataSourceConfig] { sources.map { $0.config } }

    func load(_ cfgs: [DataSourceConfig], _ binds: [DataBinding]) {
        sources = cfgs.map { DataSource($0) }
        bindings = binds
        for s in sources { s.fetch { [weak self] in self?.apply() } }
    }
}
