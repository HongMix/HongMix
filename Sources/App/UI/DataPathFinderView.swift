import SwiftUI

/// 3.0.1 "Find path…" for a data source (approved mockup data-path-finder.html): JSON / XML tree on the left
/// (arrays and repeating elements in green with their counts), a table preview of the clicked path on the right,
/// Excel: the sheet list with row counts. "Use this path" fills "Sheet / path" and reloads.
struct DataPathFinderView: View {
    @ObservedObject var source: DataSource
    let onUse: (String) -> Void
    let onCancel: () -> Void

    @ViewState private var raw: Data? = nil
    @ViewState private var loadError: String? = nil
    @ViewState private var tree: DataPathNode? = nil
    @ViewState private var sheets: [(name: String, rows: Int)] = []
    @ViewState private var pick: String = ""
    @ViewState private var selectedNode: String? = nil
    @ViewState private var preview: DataPathFinder.Preview? = nil
    @ViewState private var working = true
    @ViewState private var token = 0
    @ViewState private var collapsed: Set<String> = []

    private var format: DataFormat {
        source.config.format == .auto && raw != nil
            ? DataFormats.detect(raw!, name: source.config.url) : source.config.format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L("경로 찾기"), systemImage: "magnifyingglass").font(.headline)
                Text(source.config.name).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Text(DataSourceDetailText.format(format)).font(.caption).foregroundColor(.secondary)
            }
            if let loadError {
                Text(loadError).foregroundColor(.red).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if raw == nil {
                ProgressView(L("불러오는 중…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    left.frame(minWidth: 260, idealWidth: 320)
                    right.frame(minWidth: 320)
                }
            }
            Text(hint).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("취소")) { onCancel() }.keyboardShortcut(.cancelAction)
                Button(L("이 경로 쓰기")) { onUse(pick) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(raw == nil || preview?.error != nil || (preview?.count ?? 0) == 0)
            }
        }
        .padding(16)
        .frame(minWidth: 880, idealWidth: 940, minHeight: 500, idealHeight: 560)
        .onAppear(perform: load)
    }

    private var hint: String {
        format == .excel
            ? L("시트를 누르면 오른쪽에 표 미리보기가 나옵니다. '이 경로 쓰기'를 누르면 '시트 / 경로' 칸이 채워지고 바로 새로고침합니다.")
            : L("배열(초록)을 누르면 오른쪽에 표 미리보기가 나옵니다. '이 경로 쓰기'를 누르면 '시트 / 경로' 칸이 채워지고 바로 새로고침합니다. 배열이 아닌 것을 누르면 그 위의 배열이 골라집니다.")
    }

    // MARK: left: tree or sheets

    @ViewBuilder private var left: some View {
        if format == .excel {
            List(selection: Binding(get: { selectedNode }, set: { v in
                selectedNode = v
                if let v { choose(v) }
            })) {
                ForEach(Array(sheets.enumerated()), id: \.offset) { k, s in
                    HStack {
                        Image(systemName: "tablecells").foregroundColor(.green)
                        Text(s.name).lineLimit(1)
                        Spacer()
                        if s.rows >= 0 { Text(Lf("%@행", "\(s.rows)")).font(.caption).monospacedDigit().foregroundColor(.secondary) }
                    }
                    .listRowBackground(s.name == pick ? Color.green.opacity(0.18) : Color.clear)
                    .tag(Optional(s.name))
                }
            }
        } else if let tree {
            // flat, indented rows: opened down to the arrays like the mockup (OutlineGroup starts closed)
            List(selection: Binding(get: { selectedNode }, set: { v in
                selectedNode = v
                if let v, let n = find(v, in: tree) { choose(n.pick) }
            })) {
                ForEach(visible(tree), id: \.node.id) { item in
                    HStack(spacing: 4) {
                        Color.clear.frame(width: CGFloat(item.depth) * 14, height: 1)
                        if item.node.children != nil {
                            Image(systemName: collapsed.contains(item.node.id) ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .bold)).foregroundColor(.secondary).frame(width: 12)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if collapsed.contains(item.node.id) { collapsed.remove(item.node.id) } else { collapsed.insert(item.node.id) }
                                }
                        } else {
                            Color.clear.frame(width: 12, height: 1)
                        }
                        row(item.node)
                    }
                    .listRowBackground(!pick.isEmpty && item.node.isTable && item.node.pick == pick
                                       ? Color.green.opacity(0.18) : Color.clear)
                    .tag(Optional(item.node.id))
                }
            }
        } else {
            Text(L("이 형식은 트리가 없습니다 (CSV · 텍스트는 경로가 필요 없음)"))
                .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ n: DataPathNode) -> some View {
        HStack(spacing: 6) {
            Text(n.name).font(.system(size: 12, weight: n.isTable ? .semibold : .regular, design: .monospaced))
                .foregroundColor(n.isTable ? .green : .primary).lineLimit(1)
            Spacer(minLength: 6)
            switch n.kind {
            case .object: Text(L("객체")).font(.caption).foregroundColor(.secondary)
            case .array(let c): Text(Lf("배열 %@개", "\(c)")).font(.caption).foregroundColor(.green)
            case .repeating(let c): Text(Lf("반복 %@개", "\(c)")).font(.caption).foregroundColor(.green)
            case .value(let v): Text(v).font(.system(size: 11, design: .monospaced)).foregroundColor(.orange).lineLimit(1)
            }
        }
    }

    /// Rows shown: every node whose parents are open. Starts open; fields of an array's items deeper than
    /// three levels start closed.
    private func visible(_ root: DataPathNode) -> [(node: DataPathNode, depth: Int)] {
        var out: [(node: DataPathNode, depth: Int)] = []
        func walk(_ n: DataPathNode, _ d: Int) {
            out.append((n, d))
            guard out.count < 2000, !collapsed.contains(n.id) else { return }
            for c in n.children ?? [] { walk(c, d + 1) }
        }
        walk(root, 0)
        return out
    }

    private func find(_ id: String, in n: DataPathNode) -> DataPathNode? {
        if n.id == id { return n }
        for c in n.children ?? [] { if let f = find(id, in: c) { return f } }
        return nil
    }

    // MARK: right: preview

    private var right: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(pick.isEmpty ? L("(자동)") : pick).font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "arrow.right").foregroundColor(.secondary)
                if working { ProgressView().controlSize(.small) }
                else if let p = preview {
                    if let e = p.error { Text(e).foregroundColor(.red).lineLimit(2) }
                    else { Text(Lf("%@행 × %@열", "\(p.count)", "\(p.headers.count)")).foregroundColor(.green).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            if let p = preview, p.error == nil, !p.headers.isEmpty {
                ScrollView([.horizontal, .vertical]) {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            ForEach(Array(p.headers.prefix(12).enumerated()), id: \.offset) { _, h in
                                Text(h).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                        Divider()
                        ForEach(Array(p.rows.enumerated()), id: \.offset) { _, r in
                            GridRow {
                                ForEach(0..<min(12, p.headers.count), id: \.self) { k in
                                    Text(k < r.count ? r[k].replacingOccurrences(of: "\r\n", with: " ↵ ").replacingOccurrences(of: "\n", with: " ↵ ") : "").font(.system(size: 11)).lineLimit(1).frame(maxWidth: 160, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .background(Color.black.opacity(0.25)).clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Spacer()
            }
        }
        .padding(.leading, 8)
    }

    // MARK: loading

    private func load() {
        pick = source.config.path
        DataPathFinder.load(source.config.url) { d, err in
            guard let d else { loadError = err ?? L("불러오기 실패"); working = false; return }
            raw = d
            let f = format, name = source.config.url, hasHeader = source.config.hasHeader
            DispatchQueue.global(qos: .utility).async {
                var t: DataPathNode? = nil
                var sh: [(String, Int)] = []
                switch f {
                case .json: t = DataPathFinder.jsonTree(d)
                case .xml: t = DataPathFinder.xmlTree(d)
                case .excel:
                    // row counts parse every sheet: only for workbooks of reasonable size (a show may be running)
                    let names = DataPathFinder.excelSheets(d)
                    let count = d.count <= 10_000_000 && names.count <= 20
                    sh = names.map { n in
                        (n, count ? DataPathFinder.preview(d, format: .excel, name: name, path: n, hasHeader: hasHeader).count : -1)
                    }
                default: break
                }
                var closed: Set<String> = []
                func close(_ n: DataPathNode, _ d: Int, _ inArray: Int) {
                    let isArr = n.isTable
                    if n.children != nil, (isArr && inArray >= 1) || d >= 4 { closed.insert(n.id) }
                    for c in n.children ?? [] { close(c, d + 1, inArray + (isArr ? 1 : 0)) }
                }
                if let t { close(t, 0, 0) }
                DispatchQueue.main.async {
                    collapsed = closed
                    tree = t
                    sheets = sh.map { (name: $0.0, rows: $0.1) }
                    if f == .excel, pick.isEmpty, let first = sh.first { pick = first.0 }
                    selectedNode = f == .excel ? (pick.isEmpty ? nil : pick) : nil
                    choose(pick)
                }
            }
        }
    }

    private func choose(_ path: String) {
        pick = path
        guard let d = raw else { return }
        token += 1
        let my = token
        working = true
        let f = format, name = source.config.url, hasHeader = source.config.hasHeader
        DispatchQueue.global(qos: .utility).async {
            let p = DataPathFinder.preview(d, format: f, name: name, path: path, hasHeader: hasHeader)
            DispatchQueue.main.async {
                guard my == token else { return }
                preview = p
                working = false
            }
        }
    }
}
