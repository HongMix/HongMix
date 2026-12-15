import SwiftUI

/// 3.0.1 "Bulk from Script": paste a list (one card per line, columns split by tab, comma, " / " or "|"),
/// pick a design, and every line becomes a card at once. A one-time fill — unlike a data link, the cards do not
/// follow the source afterwards.
enum TitleDeskBulkParse {
    /// Lines → columns. The separator is the first of tab, " / ", "|", "," that the lines use.
    static func rows(_ text: String) -> [[String]] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }
        let seps = ["\t", " / ", "|", ","]
        let sep = seps.first { s in lines.filter { $0.contains(s) }.count * 2 >= lines.count } ?? "\t"
        return lines.prefix(500).map { l in l.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) } }
    }
}

struct TitleDeskBulkSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var desk = TitleDeskEngine.shared
    /// Runs the change as one undo step.
    let undoable: (String, () -> Void) -> Void
    let done: () -> Void

    @ViewState private var text = ""
    @ViewState private var target: UUID?           // a section (its title input); nil = a new design
    @ViewState private var design: TitleDocument?
    @ViewState private var map: [Int: String] = [:]  // column → field id ("" = not used)

    private var rows: [[String]] { TitleDeskBulkParse.rows(text) }
    private var columns: Int { rows.map(\.count).max() ?? 0 }

    /// Text fields of the chosen design, in order.
    private var fieldIDs: [String] {
        let doc: TitleDocument? = target.flatMap { id in (engine.input(withID: id) as? TitleInput)?.document } ?? design
        return doc?.fields.filter { $0.kind == .text && $0.mode == .plain && $0.visible }.map(\.id) ?? []
    }
    private func field(for col: Int) -> String {
        if let m = map[col] { return m }
        return col < fieldIDs.count ? fieldIDs[col] : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("원고로 한꺼번에 만들기")).font(.headline)
            Text(L("① 명단을 붙여 넣고 → ② 디자인을 고르면 → ③ 줄마다 카드가 한꺼번에 생깁니다."))
                .font(.callout).foregroundColor(.secondary)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("① 명단 (한 줄 = 카드 하나)")).font(.caption.bold())
                    TextEditor(text: $text)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 330, height: 220)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(L("예)\n홍길동, 기자\n김철수, 해설위원\n이영희, 앵커"))
                                    .font(.system(size: 13, design: .monospaced)).foregroundColor(.secondary)
                                    .padding(.top, 2).padding(.leading, 5).allowsHitTesting(false)
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.4)))
                    Text(L("칸은 쉼표 · 탭(엑셀에서 복사) · / · | 로 나눕니다")).font(.caption).foregroundColor(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("② 디자인")).font(.caption.bold())
                    Picker("", selection: $target) {
                        ForEach(desk.doc.groups) { g in Text(g.titleName.isEmpty ? L("타이틀") : g.titleName).tag(Optional(g.title)) }
                        Text(L("새 디자인 (라이브러리에서)…")).tag(UUID?.none)
                    }
                    .labelsHidden().frame(width: 300)
                    if target == nil {
                        TitleGallery(selection: $design)
                            .frame(width: 420, height: 230)
                    }
                    if columns > 0 && !fieldIDs.isEmpty {
                        Text(L("칸 → 필드")).font(.caption.bold()).padding(.top, 4)
                        ForEach(0..<min(columns, 8), id: \.self) { col in
                            HStack {
                                Text(Lf("%@번째 칸", "\(col + 1)")).frame(width: 80, alignment: .leading)
                                Text("“\(rows.first.map { col < $0.count ? $0[col] : "" } ?? "")”").foregroundColor(.secondary)
                                    .lineLimit(1).frame(width: 110, alignment: .leading)
                                Picker("", selection: Binding(get: { field(for: col) }, set: { map[col] = $0 })) {
                                    Text(L("쓰지 않음")).tag("")
                                    ForEach(fieldIDs, id: \.self) { Text($0).tag($0) }
                                }
                                .labelsHidden().frame(width: 160)
                            }
                            .font(.system(size: 12))
                        }
                    }
                }
            }
            Text(L("한 번 넣고 끝납니다. 계속 바뀌는 명단(엑셀·구글 시트)은 데이터 연결을 쓰세요 — 원본이 바뀌면 카드도 따라 바뀝니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("취소"), action: done).keyboardShortcut(.cancelAction)
                Button(Lf("③ 카드 %@장 만들기", "\(rows.count)")) { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(rows.isEmpty || fieldIDs.isEmpty || (target == nil && design == nil))
            }
        }
        .padding(16)
        .frame(width: 820)
        .onAppear { if target == nil { target = desk.doc.groups.first?.title } }
    }

    private func create() {
        let rs = rows
        let cols = (0..<columns).map { field(for: $0) }
        undoable(L("원고로 한꺼번에 만들기")) {
            var titleID = target
            if titleID == nil, let d = design {
                desk.addTitle(d, name: d.displayName, engine)
                titleID = desk.doc.groups.last?.title
                // the new section's first card is the design's sample text: replaced by the list
                if let gi = desk.doc.groups.firstIndex(where: { $0.title == titleID }) { desk.doc.groups[gi].cards = [] }
            }
            guard let tid = titleID, let gi = desk.doc.groups.firstIndex(where: { $0.title == tid }),
                  let t = engine.input(withID: tid) as? TitleInput else { return }
            let base = TitleDeskEngine.texts(t)
            var first: UUID?
            for r in rs {
                var values = base
                for (c, f) in cols.enumerated() where !f.isEmpty && c < r.count { values[f] = r[c] }
                var card = TitleDeskCard(name: r.first ?? "", title: tid, values: values)
                card.titleName = desk.doc.groups[gi].titleName
                desk.doc.groups[gi].cards.append(card)
                if first == nil { first = card.id }
            }
            if let first { desk.next = first }
        }
        done()
    }
}
