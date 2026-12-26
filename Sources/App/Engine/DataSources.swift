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
    /// 3.0.0: when the last good read happened, and whether the newest refresh failed (stale / error light).
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var failed = false
    fileprivate var lastFetch: Date = .distantPast
    fileprivate var lastAutoNext = Date()
    fileprivate var fetching = false
    /// completions of fetches asked for while one was running (3.0.1: they run after the final read)
    fileprivate var waiting: [() -> Void] = []

    init(_ c: DataSourceConfig) {
        id = c.id
        config = c
    }

    /// Google Sheets "…/spreadsheets/d/<id>/edit#gid=<gid>" → CSV export URL.
    /// 3.0.1: the tab (gid) only when the address names one — "…/edit?usp=sharing" has none, and asking for
    /// gid=0 failed with HTTP 400 on sheets whose first tab isn't 0; without a gid Google sends the first tab.
    /// Published links (…/d/e/<id>/pub, pubhtml) stay published links, as CSV.
    static func resolvedURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("/") || t.hasPrefix("~") { return URL(fileURLWithPath: (t as NSString).expandingTildeInPath) }
        guard var comps = URLComponents(string: t) else { return nil }
        guard let (sheetID, published) = googleSheet(comps) else { return comps.url }
        let gid = googleGID(comps)
        if published {
            if comps.path.hasSuffix("/pubhtml") { comps.path = String(comps.path.dropLast(4)) }   // pubhtml → pub
            var q = (comps.queryItems ?? []).filter { $0.name != "output" && $0.name != "single" && $0.name != "gid" }
            q.append(URLQueryItem(name: "output", value: "csv"))
            if let gid { q.append(URLQueryItem(name: "gid", value: gid)); q.append(URLQueryItem(name: "single", value: "true")) }
            comps.queryItems = q
        } else {
            comps.path = "/spreadsheets/d/\(sheetID)/export"
            var q = [URLQueryItem(name: "format", value: "csv")]
            if let gid { q.append(URLQueryItem(name: "gid", value: gid)) }
            comps.queryItems = q
        }
        comps.fragment = nil
        return comps.url
    }

    /// The sheet id of a Google Sheets address, and whether it is a "Publish to web" link (/d/e/…).
    static func googleSheet(_ comps: URLComponents) -> (String, Bool)? {
        guard comps.host?.contains("docs.google.com") == true, let r = comps.path.range(of: "/spreadsheets/d/") else { return nil }
        let parts = comps.path[r.upperBound...].split(separator: "/").map(String.init)
        if parts.first == "e", parts.count > 1 { return (parts[1], true) }
        guard let id = parts.first, !id.isEmpty else { return nil }
        return (id, false)
    }

    /// The tab of a Google Sheets address: ?gid=…, or #gid=… (also "#gid=…&range=…"); nil = none named.
    static func googleGID(_ comps: URLComponents) -> String? {
        if let g = comps.queryItems?.first(where: { $0.name == "gid" })?.value, g.allSatisfy(\.isNumber), !g.isEmpty { return g }
        for part in (comps.fragment ?? "").split(separator: "&") where part.hasPrefix("gid=") {
            let g = String(part.dropFirst(4))
            if !g.isEmpty, g.allSatisfy(\.isNumber) { return g }
        }
        return nil
    }

    /// `url` with its Google Sheets tab set to `gid` (nil = the first tab).
    static func withGID(_ url: String, _ gid: String?) -> String {
        guard var comps = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)), googleSheet(comps) != nil else { return url }
        var q = (comps.queryItems ?? []).filter { $0.name != "gid" }
        if let gid { q.append(URLQueryItem(name: "gid", value: gid)) }
        comps.queryItems = q.isEmpty ? nil : q
        let frag = (comps.fragment ?? "").split(separator: "&").filter { !$0.hasPrefix("gid=") }
        comps.fragment = gid.map { (["gid=\($0)"] + frag.map(String.init)).joined(separator: "&") }
            ?? (frag.isEmpty ? nil : frag.joined(separator: "&"))
        return comps.string ?? url
    }

    /// Tabs of a shared Google Sheet (name, gid), read from its public "htmlview" page. Empty when the sheet
    /// isn't shared or Google changes the page; the gid in the address still works then.
    static func googleTabs(_ url: String, done: @escaping ([(name: String, gid: String)]) -> Void) {
        guard let comps = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let (id, published) = googleSheet(comps), !published,
              let page = URL(string: "https://docs.google.com/spreadsheets/d/\(id)/htmlview") else { done([]); return }
        var req = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("HongMix", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { d, resp, _ in
            let html = d.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let tabs = (resp as? HTTPURLResponse)?.statusCode == 200 ? parseGoogleTabs(html) : []
            DispatchQueue.main.async { done(tabs) }
        }.resume()
    }

    static func parseGoogleTabs(_ html: String) -> [(name: String, gid: String)] {
        guard let re = try? NSRegularExpression(pattern: #"items\.push\(\{name: "((?:[^"\\]|\\.)*)",.*?gid: "(\d+)""#) else { return [] }
        var out: [(String, String)] = [], seen = Set<String>()
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let n = Range(m.range(at: 1), in: html), let g = Range(m.range(at: 2), in: html) else { continue }
            let gid = String(html[g])
            if seen.insert(gid).inserted { out.append((unescapeJS(String(html[n])), gid)) }
        }
        return out
    }

    /// "\x26" / "\u00e9" / "\/" escapes of a JavaScript string literal.
    static func unescapeJS(_ s: String) -> String {
        var out = "", it = Array(s.unicodeScalars), i = 0
        while i < it.count {
            let c = it[i]
            if c == "\\", i + 1 < it.count {
                let n = it[i + 1]
                func hex(_ len: Int) -> Unicode.Scalar? {
                    guard i + 2 + len <= it.count else { return nil }
                    return UInt32(String(String.UnicodeScalarView(it[(i + 2)..<(i + 2 + len)])), radix: 16).flatMap(Unicode.Scalar.init)
                }
                if n == "x", let u = hex(2) { out.unicodeScalars.append(u); i += 4; continue }
                if n == "u", let u = hex(4) { out.unicodeScalars.append(u); i += 6; continue }
                out.unicodeScalars.append(n == "n" ? "\n" : n == "t" ? "\t" : n); i += 2; continue
            }
            out.unicodeScalars.append(c); i += 1
        }
        return out
    }

    /// Why a web read failed, in words the operator can act on (3.0.1: every failure used to say "check sharing").
    static func httpMessage(_ code: Int, url: URL, body: Data?) -> String {
        let google = url.host?.contains("docs.google.com") == true
        switch code {
        case 400 where google: return Lf("HTTP %@ — 시트 탭(gid)을 찾을 수 없습니다. 탭을 다시 고르거나 주소에서 gid를 지우세요", "\(code)")
        case 401, 403: return google ? Lf("HTTP %@ — 시트가 공개되지 않았습니다. 공유 → '링크가 있는 모든 사용자'로 바꾸세요", "\(code)")
                                     : Lf("HTTP %@ — 접근이 거부되었습니다", "\(code)")
        case 404: return Lf("HTTP %@ — 주소를 찾을 수 없습니다", "\(code)")
        case 500...599: return Lf("HTTP %@ — 서버 오류입니다. 잠시 뒤 다시 시도합니다", "\(code)")
        default: return Lf("HTTP %@", "\(code)")
        }
    }

    /// Google answers a private sheet with its sign-in page (HTTP 200, HTML) instead of CSV.
    static func isGoogleSignInPage(_ d: Data, url: URL) -> Bool {
        guard url.host?.contains("google.com") == true else { return false }
        let head = String(decoding: d.prefix(600), as: UTF8.self).lowercased()
        return head.contains("<!doctype html") || head.contains("<html")
    }

    /// The settings that change what a read returns (row, auto next, poll… don't).
    static func sameRead(_ a: DataSourceConfig, _ b: DataSourceConfig) -> Bool {
        a.url == b.url && a.format == b.format && a.path == b.path && a.hasHeader == b.hasHeader && a.transpose == b.transpose
    }

    func fetch(completion: @escaping () -> Void) {
        if fetching { waiting.append(completion); return }
        guard let url = DataSource.resolvedURL(config.url) else {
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
                    let extra = self.waiting
                    self.waiting = []
                    let completion: () -> Void = { completion(); extra.forEach { $0() } }
                    // 3.0.1: the address, sheet/path, header or rows↔columns changed while this read ran
                    // (that fetch waited above): this result is stale, read again with the new settings.
                    if !DataSource.sameRead(cfg, self.config) { self.fetch(completion: completion); return }
                    guard let table else {
                        self.status = Lf("불러오기 실패: %@", "\(message ?? "")")
                        if !self.failed {
                            self.failed = true
                            completion()          // "keep last value" off: the bound text goes blank now
                        }
                        return
                    }
                    self.failed = false
                    self.lastSuccess = Date()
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
                if let d = try? Data(contentsOf: url) { finish(d, nil) }
                else { finish(nil, FileManager.default.fileExists(atPath: url.path) ? L("파일을 읽을 수 없음 (권한 확인)") : Lf("파일 없음: %@", url.lastPathComponent)) }
            }
        } else {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            req.setValue("HongMix", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: req) { d, resp, e in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let final = resp?.url ?? url
                if let d = d, code < 400 {
                    if DataSource.isGoogleSignInPage(d, url: final) {
                        finish(nil, L("시트가 공개되지 않았습니다. 공유 → '링크가 있는 모든 사용자'로 바꾸세요"))
                    } else {
                        finish(d, nil)
                    }
                } else {
                    finish(nil, e?.localizedDescription ?? DataSource.httpMessage(code, url: url, body: d))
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
        case .notText: return L("텍스트 파일이 아닙니다")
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

    /// Fresh / stale / failed now (see DataFreshness).
    func freshness(now: Date = Date()) -> DataFreshness {
        DataFreshness.of(age: lastSuccess.map { now.timeIntervalSince($0) }, poll: config.pollSeconds, failed: failed)
    }

    func value(column: Int) -> String? {
        guard rows.indices.contains(config.row), rows[config.row].indices.contains(column) else { return nil }
        return rows[config.row][column]
    }
}

final class DataSourceManager: ObservableObject {
    @Published var sources: [DataSource] = []
    @Published var bindings: [DataBinding] = []
    /// 3.0.1: the source whose "Find path…" window is open (set after adding a JSON / XML file)
    @Published var pathFinderFor: UUID? = nil
    weak var engine: SwitcherEngine?
    private var timer: Timer?
    /// Titles whose new data waits for them to leave the air (a source with "freeze while on air").
    private var heldTitles: Set<UUID> = []
    /// Sources with a title held back, and the row each source last wrote into its titles (for "pending row").
    private var heldSources: Set<UUID> = []
    private var appliedRow: [UUID: Int] = [:]
    /// Titles on air whose row is gone from the data: they keep their text until they are off.
    private var keptTitles: Set<UUID> = []
    /// Titles off air that read the same source as a kept one: when one comes on air, the kept text is judged again.
    private var besideKept: Set<UUID> = []
    /// Titles the Title Desk wrote a card into (TAKE, UPDATE): no link tells whose name they show, their text does.
    private var deskTitles: Set<UUID> = []
    private var shown = DataShownRows()

    func start(engine: SwitcherEngine) {
        self.engine = engine
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)          // goes on while a menu is open or a fader is held
        timer = t
    }

    private func tick() {
        let now = Date()
        releaseHeld()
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
    func apply(force: Set<UUID> = [], coming: UUID? = nil) {
        guard let engine = engine else { return }
        var docs: [UUID: (TitleInput, TitleDocument)] = [:]
        heldTitles = []
        heldSources = []
        keptTitles = []
        besideKept = []
        // what is on air: looked up once, and only when a link needs it
        lazy var seen = engine.allSeen()
        lazy var air = airing(seen, engine).union([coming].compactMap { $0 })
        for b in bindings {
            guard let src = sources.first(where: { $0.id == b.sourceID }), src.loaded,
                  let t = engine.input(withID: b.inputID) as? TitleInput else { continue }
            if src.config.freezeOnAir {
                let live = seen.contains(t.id)      // (an overlay on its way out still shows the old row)
                if live, !force.contains(t.id) {
                    heldTitles.insert(t.id); heldSources.insert(src.id)
                    if appliedRow[src.id] == nil { appliedRow[src.id] = src.config.row }    // a project opened while on air: what it shows is the saved row
                    continue
                }
            }
            var doc = docs[t.id]?.1 ?? t.document
            guard let idx = doc.fields.firstIndex(where: { $0.id == b.fieldID }) else { continue }
            if !(src.failed && !src.config.keepLast),
               shown.keeps(b, among: bindings, headers: src.headers, count: src.rows.count, selected: src.config.row,
                           airs: { air.contains($0) }, onDesk: { deskShows(t, src, air, engine) }) {
                keptTitles.insert(t.id)
                besideKept.formUnion(bindings.filter { $0.sourceID == b.sourceID && $0.ofOneRow && $0.inputID != t.id && !air.contains($0.inputID) }.map(\.inputID))
                besideKept.formUnion(deskTitles.filter { $0 != t.id && !air.contains($0) })
                continue
            }
            if b.target == .table {
                // whole source: header row (when the table shows one) + every row; the selected row is highlighted
                let header = doc.fields[idx].tableHeader ? [src.headers] : []
                doc.fields[idx].text = DataFormats.csv(header + src.rows)
                doc.fields[idx].tableHighlight = b.rowMode == .selected ? src.config.row + b.rowOffset : -1
            } else {
                // refresh failed and "keep last value" is off: blank text / picture instead of a stale one
                if src.failed, !src.config.keepLast {
                    switch b.target {
                    case .text, .allRows: doc.fields[idx].text = ""
                    case .image: doc.fields[idx].imagePath = ""
                    default: break
                    }
                    docs[t.id] = (t, doc)
                    continue
                }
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
        for (t, doc) in docs.values where t.document != doc { t.writeLive(doc) }
        for src in sources where src.loaded && !heldSources.contains(src.id) { appliedRow[src.id] = src.config.row }
    }

    /// On air, still leaving the picture, or itself the source of an output or a display. Not one that is only in Preview,
    /// whoever shows Preview: the next CUT would put the old name on air.
    private func airing(_ seen: Set<UUID>, _ e: SwitcherEngine) -> Set<UUID> { seen.union(e.allTakenDirectly()) }

    /// A Title Desk card on air (or coming in) says the same name as the vanished row in `t`.
    private func deskShows(_ t: TitleInput, _ s: DataSource, _ air: Set<UUID>, _ e: SwitcherEngine) -> Bool {
        let on = deskTitles.filter { $0 != t.id && air.contains($0) }
        guard !on.isEmpty else { return false }
        let gone = bindings.filter { $0.inputID == t.id && $0.sourceID == s.id && $0.ofOneRow && !s.rows.indices.contains($0.rowIndex(selected: s.config.row)) }
        guard let who = DataShownRows.who(gone, headers: s.headers, text: { f in t.document.fields.first { $0.id == f }?.text ?? "" }) else { return false }
        return on.contains { id in (e.input(withID: id) as? TitleInput)?.document.fields.contains { $0.visible && DataShownRows.name($0.text) == who } == true }
    }

    /// The Title Desk wrote a card into this title and it is on air, or comes in now.
    func deskWrote(_ title: UUID) {
        deskTitles.insert(title)
        if keptTitles.contains(where: { $0 != title }) { apply(coming: title) }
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

    // MARK: 3.0.0 field links (title editor, Title Desk, API)

    /// The title field property a link of this kind drives.
    static func target(for kind: TitleFieldKind) -> DataTarget {
        switch kind {
        case .text: return .text
        case .image: return .image
        case .shape: return .color
        case .table: return .table
        case .video, .lottie: return .image      // a column can swap the movie / animation file
        }
    }

    /// The link of a field (the one the 🔗 button edits: the field kind's own property).
    func link(input: UUID, field: String, kind: TitleFieldKind) -> DataBinding? {
        let t = DataSourceManager.target(for: kind)
        return bindings.first { $0.inputID == input && $0.fieldID == field && $0.target == t }
            ?? bindings.first { $0.inputID == input && $0.fieldID == field && $0.target == .allRows && kind == .text }
    }

    /// Links (or re-links) a field to a column / template of a source; the title updates at once.
    @discardableResult
    func setLink(input: UUID, field: String, kind: TitleFieldKind, source: DataSource, column: Int,
                 template: String = "", numberFormat: Bool = false) -> DataBinding {
        let target = DataSourceManager.target(for: kind)
        var b = link(input: input, field: field, kind: kind)
            ?? DataBinding(inputID: input, fieldID: field, sourceID: source.id, column: column, target: target)
        let moved = b.sourceID != source.id
        b.sourceID = source.id
        b.column = target == .table ? 0 : column
        b.columnName = target != .table && source.config.hasHeader && source.headers.indices.contains(column) ? source.headers[column] : ""
        if moved { b.rowMode = .selected; b.rowOffset = 0 }
        b.format = target == .text ? template.trimmingCharacters(in: .whitespaces) : ""
        b.numberFormat = target == .text && numberFormat
        if let i = bindings.firstIndex(where: { $0.id == b.id }) { bindings[i] = b } else { bindings.append(b) }
        apply()
        return b
    }

    /// Back to direct input: every link of the field goes; the text stays as it was last shown.
    func unlink(input: UUID, field: String) {
        guard bindings.contains(where: { $0.inputID == input && $0.fieldID == field }) else { return }
        bindings.removeAll { $0.inputID == input && $0.fieldID == field }
    }

    /// Sources a title reads from (a title usually has one), in the order of its first link.
    func sources(of input: UUID) -> [DataSource] {
        var seen = Set<UUID>()
        return bindings.filter { $0.inputID == input }.compactMap { b in
            guard seen.insert(b.sourceID).inserted else { return nil }
            return sources.first { $0.id == b.sourceID }
        }
    }

    /// What a link shows now (the live value of the selected row), nil while the source has no rows.
    func liveValue(_ b: DataBinding) -> String? {
        guard let s = sources.first(where: { $0.id == b.sourceID }) else { return nil }
        return b.value(rows: s.rows, headers: s.headers, selected: s.config.row)
    }

    /// The row waiting for a frozen, on-air title to go off air (nil = nothing waits). `title`: only that title's view.
    func pendingRow(_ s: DataSource, title: UUID? = nil) -> Int? {
        guard s.config.freezeOnAir, heldSources.contains(s.id), let shown = appliedRow[s.id], shown != s.config.row else { return nil }
        if let title, !heldTitles.contains(title) { return nil }
        return s.config.row
    }

    /// "Apply now": the title takes the waiting data although it is on air (the operator confirmed).
    func applyPending(title: UUID) {
        let gone = bindings.contains { b in
            guard b.inputID == title, b.rowMode == .selected, b.rowOffset == 0, b.target != .allRows, b.target != .table,
                  let s = sources.first(where: { $0.id == b.sourceID }) else { return false }
            return !s.rows.indices.contains(s.config.row)
        }
        if gone { engine?.lastMessage = L("데이터에 이 행이 없어 글자를 바꾸지 않았습니다"); return }
        apply(force: [title])
    }

    /// What was held for a title goes in as soon as it left the picture, not at the next second (media tick).
    func releaseHeld() {
        guard !heldTitles.isEmpty || !keptTitles.isEmpty, let e = engine else { return }
        let seen = e.allSeen()
        if !heldTitles.isSubset(of: seen) { apply(); return }
        guard !keptTitles.isEmpty else { return }
        let air = airing(seen, e)
        if !keptTitles.isSubset(of: air) || !besideKept.isDisjoint(with: air) { apply() }
    }
    /// This title is about to come in (again): with the row chosen meanwhile, not the one before.
    func takeHeld(_ title: UUID) {
        if heldTitles.contains(title) || keptTitles.contains(title) { apply(force: [title]) }
        // it may show the person a title on air has kept: that one goes empty before this one is seen
        if besideKept.contains(title) { apply(force: [title], coming: title) }
    }

    func refresh(_ s: DataSource) { s.fetch { [weak self] in self?.apply() } }
    func refreshAll() { for s in sources { refresh(s) } }

    /// Rows ◀ ▶ for a title: every source it reads moves (API TitleNextRow / TitlePrevRow / TitleSetRow).
    func stepTitle(_ input: UUID, by d: Int) {
        for s in sources(of: input) { step(s, by: d, wrap: s.config.loop) }
    }
    func selectTitleRow(_ input: UUID, row: Int) {
        for s in sources(of: input) { select(s, row: row) }
    }

    /// The worst freshness over all sources (nil = no sources): the header light of the Title Desk.
    func overallFreshness(now: Date = Date()) -> DataFreshness? {
        let all = sources.map { $0.freshness(now: now) }
        return all.first { if case .failed = $0 { return true } else { return false } }
            ?? all.first { !$0.isFresh } ?? (all.isEmpty ? nil : .fresh)
    }

    func load(_ cfgs: [DataSourceConfig], _ binds: [DataBinding]) {
        sources = cfgs.map { DataSource($0) }
        bindings = binds
        deskTitles = []
        shown = DataShownRows(binds) { id in cfgs.first { $0.id == id }?.row }
        for s in sources { s.fetch { [weak self] in self?.apply() } }
    }
}
