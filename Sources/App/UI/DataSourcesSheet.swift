import SwiftUI
import UniformTypeIdentifiers

/// vMix-style Data Sources manager: Google Sheets / CSV / Excel / JSON / XML / RSS / text → title fields
/// (text, image, colour, visibility, whole tables), row selection, auto next.
struct DataSourcesSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var manager: DataSourceManager
    @ViewState private var selected: UUID? = nil
    @ViewState private var newName = ""
    @ViewState private var newURL = ""

    init(manager: DataSourceManager, select: UUID? = nil) {
        self.manager = manager
        if let select { _selected = ViewState(wrappedValue: select) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("데이터 소스")).font(.headline)
                Spacer()
                Text(L("Google Sheets는 공유 → '링크가 있는 모든 사용자'로 설정한 뒤 주소를 붙여 넣으세요."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding()
            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    List(selection: $selected) {
                        ForEach(manager.sources) { s in
                            SourceRow(source: s).tag(s.id)
                        }
                    }
                    GroupBox(L("새 데이터 소스")) {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField(L("이름 (예: Chips)"), text: $newName).textFieldStyle(.roundedBorder)
                            TextField(L("Google Sheets 링크 / URL (CSV · JSON · XML · RSS) / 파일 경로"), text: $newURL).textFieldStyle(.roundedBorder)
                            HStack {
                                Button(L("파일 선택…")) {
                                    let p = NSOpenPanel()
                                    p.allowedContentTypes = DataSourceFiles.types
                                    if p.runModal() == .OK, let u = p.url { addFile(u) }
                                }
                                Spacer()
                                Button(L("추가")) {
                                    let c = DataSourceConfig(name: newName.isEmpty ? "Data \(manager.sources.count + 1)" : newName,
                                                             url: newURL)
                                    manager.add(c)
                                    selected = c.id
                                    newName = ""
                                    newURL = ""
                                }
                                .disabled(newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                                .keyboardShortcut(.defaultAction)
                            }
                        }
                        .padding(4)
                    }
                }
                .padding(8)
                .frame(minWidth: 280, idealWidth: 300, maxWidth: 340)

                Group {
                    if let id = selected, let s = manager.sources.first(where: { $0.id == id }) {
                        SourceDetail(source: s, manager: manager)
                    } else {
                        Text(L("왼쪽에서 데이터 소스를 선택하거나 추가하세요.")).foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: 620)
            }
            HStack {
                Text(L("API: DataSourceSelectRow Value=이름,,행 · DataSourceNextRow / PreviousRow Value=이름 (vMix 호환)"))
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(L("닫기")) { dismiss() }
            }
            .padding()
        }
        .frame(minWidth: 980, minHeight: 640)
        .onAppear { if let f = manager.pathFinderFor { selected = f } else if selected == nil { selected = manager.sources.first?.id } }
        .onChange(of: manager.pathFinderFor) { f in if let f { selected = f } }
        // 3.0.1: drop CSV / TSV / Excel / JSON / XML / RSS files anywhere on the window
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    guard let u, DataSourceFiles.accepts(u) else { return }
                    DispatchQueue.main.async { addFile(u) }
                }
            }
            return true
        }
    }

    /// A chosen or dropped file becomes a source right away, its format set from the file.
    private func addFile(_ u: URL) {
        var c = DataSourceConfig(name: newName.isEmpty ? u.deletingPathExtension().lastPathComponent : newName, url: u.path)
        c.format = DataSourceFiles.format(u)
        manager.add(c)
        selected = c.id
        if c.format == .json || c.format == .xml { manager.pathFinderFor = c.id }   // 3.0.1: show the tree right away
        newName = ""
        newURL = ""
    }
}

/// Files a data source can read (3.0.1: the picker and drag and drop take every supported format).
enum DataSourceFiles {
    static let extensions = ["csv", "tsv", "tab", "txt", "xlsx", "xlsm", "json", "geojson", "xml", "rss", "atom"]
    static var types: [UTType] {
        [.commaSeparatedText, .tabSeparatedText, .plainText, .json, .xml]
            + extensions.compactMap { UTType(filenameExtension: $0) }
    }
    static func accepts(_ u: URL) -> Bool { extensions.contains(u.pathExtension.lowercased()) }
    static func format(_ u: URL) -> DataFormat {
        switch u.pathExtension.lowercased() {
        case "xlsx", "xlsm": return .excel
        case "json", "geojson": return .json
        case "xml", "rss", "atom": return .xml
        case "txt": return .text
        default: return .csv
        }
    }
}

struct GoogleTab: Identifiable, Equatable { let name: String; let gid: String; var id: String { gid } }

private struct SourceRow: View {
    @ObservedObject var source: DataSource
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source.config.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(source.status).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

private struct SourceDetail: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var source: DataSource
    @ObservedObject var manager: DataSourceManager
    @ViewState private var bindInput: UUID? = nil
    @ViewState private var bindField = ""
    @ViewState private var bindColumn = 0
    @ViewState private var bindTarget: DataTarget = .text
    @ViewState private var bindRowMode: DataRowMode = .selected
    @ViewState private var bindOffset = 0
    @ViewState private var bindFormat = ""
    @ViewState private var bindFixed = 1
    @ViewState private var bindSeparator = "  •  "

    private var titles: [TitleInput] { engine.inputs.compactMap { $0 as? TitleInput } }
    /// 3.0.1: tabs of a shared Google Sheet (loaded when the source is shown)
    @ViewState private var googleTabs: [GoogleTab] = []
    private var isGoogle: Bool {
        URLComponents(string: source.config.url).flatMap { DataSource.googleSheet($0) }.map { !$0.1 } ?? false
    }
    private var currentGID: String? { URLComponents(string: source.config.url).flatMap { DataSource.googleGID($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(L("이름"), text: $source.config.name).textFieldStyle(.roundedBorder).frame(width: 160)
                TextField("URL", text: $source.config.url).textFieldStyle(.roundedBorder)
                Button(L("지금 새로고침")) { source.fetch { manager.apply() } }.fixedSize()
                Button(role: .destructive) { manager.remove(source) } label: { Text(L("삭제")) }.fixedSize()
            }
            HStack(spacing: 16) {
                NumberField(L("갱신 간격"), value: Binding(get: { Int(source.config.pollSeconds) },
                                                       set: { source.config.pollSeconds = Double($0) }), in: 1...3600, unit: L("초"))
                    .fixedSize()
                Toggle(L("첫 행은 제목"), isOn: $source.config.hasHeader).fixedSize()
                    .help(L("CSV · Excel · 텍스트 · JSON 표: 첫 행을 열 이름으로 씁니다"))
                    .onChange(of: source.config.hasHeader) { _ in source.fetch { manager.select(source, row: source.config.row) } }
                Toggle(L("행 ↔ 열"), isOn: $source.config.transpose).fixedSize()
                    .help(L("'이름 | 값' 줄로 된 시트: 첫 열이 열 이름이 됩니다"))
                    .onChange(of: source.config.transpose) { _ in source.fetch { manager.select(source, row: source.config.row) } }
                Spacer()
                Text(source.status).font(.caption).foregroundColor(.secondary)
                    .lineLimit(2).multilineTextAlignment(.trailing)
            }
            HStack(spacing: 12) {
                Picker(L("형식"), selection: $source.config.format) {
                    ForEach(DataFormat.allCases) { Text(DataSourceDetailText.format($0)).tag($0) }
                }
                .frame(width: 220)
                .onChange(of: source.config.format) { _ in source.fetch { manager.apply() } }
                if isGoogle {
                    Picker(L("탭"), selection: Binding(get: { currentGID ?? "" }, set: { g in
                        source.config.url = DataSource.withGID(source.config.url, g.isEmpty ? nil : g)
                        source.fetch { manager.apply() }
                    })) {
                        Text(L("첫 탭")).tag("")
                        ForEach(googleTabs) { t in Text(t.name).tag(t.gid) }
                        if let g = currentGID, !googleTabs.contains(where: { $0.gid == g }) { Text("gid \(g)").tag(g) }
                    }
                    .frame(width: 220)
                    .help(L("Google Sheets 탭 (공개된 시트의 탭 목록)"))
                    .onAppear { loadTabs() }
                    .onChange(of: source.id) { _ in loadTabs() }
                }
                TextField(L("시트 / 경로"), text: $source.config.path, prompt: Text(DataSourceDetailText.pathPrompt(source.config.format)))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .help(L("Excel: 시트 이름 또는 번호 · JSON: 배열까지의 키 (예: data.items) · XML: 반복되는 요소 이름 (예: item). 비우면 자동"))
                    .onSubmit { source.fetch { manager.apply() } }
                if [.json, .xml, .excel, .auto].contains(source.config.format) {
                    Button { manager.pathFinderFor = source.id } label: { Label(L("경로 찾기…"), systemImage: "magnifyingglass") }
                        .fixedSize()
                        .help(L("JSON · XML 트리나 Excel 시트 목록에서 눌러 고르고, 표 미리보기로 확인합니다"))
                }
                Spacer(minLength: 0)
            }
            // row control
            HStack(spacing: 8) {
                Button { manager.step(source, by: -1) } label: { Label(L("이전 행"), systemImage: "chevron.up") }
                Button { manager.step(source, by: 1) } label: { Label(L("다음 행"), systemImage: "chevron.down") }
                Text(Lf("선택 행: %@ / %@", "\(source.rows.isEmpty ? 0 : source.config.row + 1)", "\(source.rows.count)")).monospacedDigit()
                    .minimumScaleFactor(0.8)
                Spacer()
                Toggle(L("자동 다음 행"), isOn: $source.config.autoNext).fixedSize()
                Toggle(L("반복"), isOn: $source.config.loop).fixedSize()
                    .help(L("마지막 행 다음에 첫 행으로 (끄면 마지막 행에서 멈춤)"))
                NumberField(L("간격"), value: Binding(get: { Int(source.config.autoNextSeconds) },
                                                  set: { source.config.autoNextSeconds = Double($0) }), in: 1...600, unit: L("초"))
                    .fixedSize()
            }
            .lineLimit(1)
            // table
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        Text("#").bold().frame(width: 36, alignment: .leading).padding(4)
                        ForEach(Array(source.headers.enumerated()), id: \.offset) { c in
                            Text(c.element).bold().lineLimit(1).frame(width: 140, alignment: .leading).padding(4)
                        }
                    }
                    .background(Theme.panelDark)
                    ForEach(Array(source.rows.prefix(300).enumerated()), id: \.offset) { r in
                        GridRow {
                            Text("\(r.offset + 1)").monospacedDigit().frame(width: 36, alignment: .leading).padding(4)
                            ForEach(0..<max(source.headers.count, r.element.count), id: \.self) { c in
                                Text(c < r.element.count ? r.element[c] : "").lineLimit(1)
                                    .frame(width: 140, alignment: .leading).padding(4)
                            }
                        }
                        .background(r.offset == source.config.row ? Theme.live.opacity(0.55) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { manager.select(source, row: r.offset) }
                    }
                }
                .font(.system(size: 12))
            }
            .frame(minHeight: 200)
            .background(Color.black.opacity(0.25))

            // bindings
            GroupBox(L("자막 연결 (열 → 타이틀 필드)")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(manager.bindings.filter { $0.sourceID == source.id }) { b in
                        HStack {
                            let t = engine.input(withID: b.inputID)
                            Text("\(t.map { "\(engine.number(of: $0)). \($0.name)" } ?? L("(삭제된 입력)")) · \(b.fieldID)")
                                .lineLimit(1).truncationMode(.middle)
                            Text(DataSourceDetailText.target(b.target)).foregroundColor(.secondary)
                            Image(systemName: "arrow.left")
                            if b.target != .table {
                                let col = b.resolvedColumn(headers: source.headers)
                                Text(source.headers.indices.contains(col) ? source.headers[col] : Lf("열 %@", "\(col + 1)"))
                                    .bold()
                            } else {
                                Text(L("전체 표")).bold()
                            }
                            Text(DataSourceDetailText.row(b)).foregroundColor(.secondary)
                            if !b.format.isEmpty { Text("“\(b.format)”").foregroundColor(.secondary).lineLimit(1) }
                            Spacer()
                            Button(role: .destructive) { manager.bindings.removeAll { $0.id == b.id } } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        Picker(L("타이틀"), selection: $bindInput) {
                            Text(L("선택")).tag(UUID?.none)
                            ForEach(titles) { t in Text("\(engine.number(of: t)). \(t.name)").tag(UUID?.some(t.id)) }
                        }
                        .frame(minWidth: 150, idealWidth: 200, maxWidth: 200)
                        Picker(L("연결"), selection: $bindTarget) {
                            ForEach(DataTarget.allCases) { Text(DataSourceDetailText.target($0)).tag($0) }
                        }
                        .frame(minWidth: 110, idealWidth: 140, maxWidth: 150)
                        Picker(L("필드"), selection: $bindField) {
                            Text(L("선택")).tag("")
                            if let t = titles.first(where: { $0.id == bindInput }) {
                                ForEach(t.document.fields.filter { DataSourceDetailText.fits($0, bindTarget) }) { f in Text(f.id).tag(f.id) }
                            }
                        }
                        .frame(minWidth: 120, idealWidth: 180, maxWidth: 180)
                    }
                    HStack {
                        if bindTarget != .table {
                            Picker(L("열"), selection: $bindColumn) {
                                ForEach(Array(source.headers.enumerated()), id: \.offset) { c in Text(c.element).tag(c.offset) }
                            }
                            .frame(minWidth: 120, idealWidth: 180, maxWidth: 180)
                        }
                        if bindTarget != .allRows {
                        Picker(L("행"), selection: $bindRowMode) {
                            Text(bindTarget == .table ? L("선택 행 강조") : L("선택 행")).tag(DataRowMode.selected)
                            Text(bindTarget == .table ? L("강조 없음") : L("고정 행")).tag(DataRowMode.fixed)
                        }
                        .frame(minWidth: 120, idealWidth: 160, maxWidth: 170)
                        }
                        if bindTarget != .table && bindTarget != .allRows {
                            if bindRowMode == .selected {
                                Stepper(value: $bindOffset, in: -50...50) {
                                    Text(bindOffset == 0 ? L("그대로") : Lf("%@행", bindOffset > 0 ? "+\(bindOffset)" : "\(bindOffset)"))
                                        .monospacedDigit().frame(minWidth: 44, alignment: .leading)
                                }
                                .help(L("선택 행에서 몇 행 아래/위를 읽을지 (다음 순서 · 순위표를 필드 여러 개로 만들 때)"))
                                .fixedSize()
                            } else {
                                NumberField(L("행 번호"), value: $bindFixed, in: 1...100_000, width: 60).fixedSize()
                            }
                        }
                        if bindTarget == .allRows {
                            TextField(L("구분 기호"), text: $bindSeparator).textFieldStyle(.roundedBorder).frame(width: 60)
                                .help(L("행과 행 사이"))
                        }
                        if bindTarget == .text || bindTarget == .allRows {
                            TextField(L("형식"), text: $bindFormat, prompt: Text(L("예: 이름: {0}")))
                                .textFieldStyle(.roundedBorder).frame(minWidth: 110, maxWidth: 180)
                                .help(L("{0} = 이 열의 값, {열 이름} = 같은 행의 다른 열. 비우면 값 그대로"))
                        }
                        Spacer()
                        Button(L("연결")) {
                            guard let i = bindInput, !bindField.isEmpty else { return }
                            var b = DataBinding(inputID: i, fieldID: bindField, sourceID: source.id,
                                                column: bindTarget == .table ? 0 : bindColumn, target: bindTarget,
                                                rowMode: bindRowMode, rowOffset: bindOffset, fixedRow: bindFixed - 1)
                            // follows the column by name when the sheet's columns move (only when real names)
                            if bindTarget != .table, source.config.hasHeader,
                               source.headers.indices.contains(bindColumn) { b.columnName = source.headers[bindColumn] }
                            if bindTarget == .text || bindTarget == .allRows { b.format = bindFormat.trimmingCharacters(in: .whitespaces) }
                            if bindTarget == .allRows { b.separator = bindSeparator }
                            manager.bindings.append(b)
                            manager.apply()
                        }
                        .disabled(bindInput == nil || bindField.isEmpty)
                        .fixedSize()
                    }
                    .onChange(of: bindTarget) { _ in bindField = "" }
                    if titles.isEmpty {
                        Text(L("먼저 Add Input → Title로 타이틀 입력을 추가하세요.")).font(.caption).foregroundColor(.secondary)
                    } else {
                        Text(L("텍스트 · 이미지(경로/URL, 파일 이름은 소스 파일 옆에서 찾음) · 색 (#RRGGBB) · 보이기 (비어 있음/0/nee/false = 숨김) · 표 (소스 전체를 표 필드에) · 모든 행 (열의 모든 행을 이어서, 티커용)"))
                            .font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(4)
            }
        }
        .padding(12)
        .sheet(isPresented: Binding(get: { manager.pathFinderFor == source.id }, set: { if !$0 { manager.pathFinderFor = nil } })) {
            DataPathFinderView(source: source, onUse: { path in
                source.config.path = path
                manager.pathFinderFor = nil
                source.fetch { manager.select(source, row: 0) }
            }, onCancel: { manager.pathFinderFor = nil })
        }
    }
}

/// Labels for the Data Sources window.
enum DataSourceDetailText {
    static func format(_ f: DataFormat) -> String {
        switch f {
        case .auto: return L("자동")
        case .csv: return "CSV / TSV"
        case .excel: return "Excel (.xlsx)"
        case .json: return "JSON"
        case .xml: return "XML / RSS"
        case .text: return L("텍스트 (한 줄 = 한 행)")
        }
    }

    static func pathPrompt(_ f: DataFormat) -> String {
        switch f {
        case .excel: return L("시트 (비우면 첫 시트)")
        case .json: return L("예: data.items")
        case .xml: return L("예: item")
        default: return L("자동")
        }
    }

    static func target(_ t: DataTarget) -> String {
        switch t {
        case .text: return L("텍스트")
        case .image: return L("이미지")
        case .color: return L("색")
        case .visible: return L("보이기")
        case .table: return L("표")
        case .allRows: return L("모든 행 (티커)")
        }
    }

    static func row(_ b: DataBinding) -> String {
        if b.target == .allRows { return L("모든 행") }
        if b.target == .table { return b.rowMode == .selected ? L("선택 행 강조") : "" }
        if b.rowMode == .fixed { return Lf("%@행 고정", "\(b.fixedRow + 1)") }
        return b.rowOffset == 0 ? L("선택 행") : Lf("선택 행 %@", b.rowOffset > 0 ? "+\(b.rowOffset)" : "\(b.rowOffset)")
    }

    /// Fields a target can drive: text → text fields, image → image fields, table → table fields,
    /// colour / visibility → any field.
    static func fits(_ f: TitleField, _ t: DataTarget) -> Bool {
        switch t {
        case .text, .allRows: return f.kind == .text
        case .image: return f.kind == .image
        case .table: return f.kind == .table
        case .color, .visible: return true
        }
    }
}

extension SourceDetail {
    fileprivate func loadTabs() {
        let url = source.config.url
        DataSource.googleTabs(url) { tabs in
            guard url == source.config.url || DataSource.withGID(url, nil) == DataSource.withGID(source.config.url, nil) else { return }
            googleTabs = tabs.map { GoogleTab(name: $0.name, gid: $0.gid) }
        }
    }
}
