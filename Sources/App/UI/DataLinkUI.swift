import SwiftUI

/// 3.0.0 data binding UI: the 🔗 link popover of a title field, the data bar of the title editor (source, row n/M,
/// ◀ ▶ ⟳, freeze, keep last), the first-open guide, and the strip on the Title Desk cards.
/// Engine side: DataSources.swift (links, freeze, freshness) · pure logic and its tests: DataSourceFormats.swift.

private let hmOrange = Color(red: 0.91, green: 0.53, blue: 0.16)        // HongMix orange #E8862A

// MARK: freshness light

/// Green = fresh, amber = stale (with its age), red = the last refresh failed.
struct DataFreshnessBadge: View {
    let freshness: DataFreshness?
    var showFresh = true

    var body: some View {
        switch freshness {
        case .none:
            EmptyView()
        case .some(.fresh):
            if showFresh {
                label(Color(red: 0.20, green: 0.72, blue: 0.30), L("최신"), icon: "checkmark.circle.fill")
                    .help(L("데이터가 최근에 갱신되었습니다"))
            }
        case .some(.stale(let age)):
            label(Color(red: 0.95, green: 0.68, blue: 0.10), Lf("지연 %@", DataFreshness.ageText(age)), icon: "exclamationmark.triangle.fill")
                .help(L("데이터가 한동안 갱신되지 않았습니다. 마지막 값이 그대로 표시됩니다"))
        case .some(.failed(let age)):
            label(Color(red: 0.90, green: 0.25, blue: 0.22), Lf("오류 %@", DataFreshness.ageText(age)), icon: "exclamationmark.triangle.fill")
                .help(L("마지막 새로고침이 실패했습니다. 주소·네트워크·공유 설정을 확인하세요"))
        }
    }

    private func label(_ c: Color, _ text: String, icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.system(size: 10, weight: .semibold).monospacedDigit()).lineLimit(1)
        }
        .foregroundColor(c)
        .fixedSize()
    }
}

// MARK: the link popover of one field

/// Popover of a title field's 🔗: data source → column (or a template with several columns), the live value of the
/// current row, number format, unlink. Every change shows in the preview at once.
struct DataLinkPopover: View {
    @ObservedObject var manager: DataSourceManager
    @ObservedObject var title: TitleInput
    let fieldID: String
    var done: () -> Void = {}

    private var field: TitleField? { title.document.fields.first { $0.id == fieldID } }
    private var link: DataBinding? { field.flatMap { manager.link(input: title.id, field: fieldID, kind: $0.kind) } }
    private var source: DataSource? { link.flatMap { b in manager.sources.first { $0.id == b.sourceID } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "link").foregroundColor(hmOrange)
                Text(TitleFieldName.display(fieldID)).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(fieldID).font(.system(size: 10).monospaced()).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            if manager.sources.isEmpty {
                Text(L("데이터 소스가 없습니다. Tools › Data Sources에서 Excel · CSV · JSON · Google Sheets를 먼저 추가하세요."))
                    .font(.system(size: 11)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker(L("데이터 소스"), selection: Binding<UUID?>(get: { link?.sourceID }, set: pick)) {
                    Text(L("직접 입력 (연결 안 함)")).tag(UUID?.none)
                    ForEach(manager.sources) { Text($0.config.name).tag(UUID?.some($0.id)) }
                }
                if let b = link, let src = source, let f = field {
                    LinkDetail(manager: manager, source: src, binding: b, kind: f.kind, title: title, fieldID: fieldID, done: done)
                } else {
                    Text(L("소스를 고르면 그 소스의 열을 이 칸에 연결합니다. 고르지 않으면 직접 입력한 글자가 그대로 쓰입니다."))
                        .font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private func pick(_ id: UUID?) {
        guard let f = field else { return }
        guard let id, let src = manager.sources.first(where: { $0.id == id }) else {
            manager.unlink(input: title.id, field: fieldID)
            return
        }
        let col = link.map { src.headers.indices.contains($0.column) ? $0.column : 0 } ?? 0
        manager.setLink(input: title.id, field: fieldID, kind: f.kind, source: src, column: col,
                        template: link?.format ?? "", numberFormat: link?.numberFormat ?? false)
    }
}

private struct LinkDetail: View {
    @ObservedObject var manager: DataSourceManager
    @ObservedObject var source: DataSource
    let binding: DataBinding
    let kind: TitleFieldKind
    @ObservedObject var title: TitleInput
    let fieldID: String
    let done: () -> Void

    private var column: Int { binding.resolvedColumn(headers: source.headers) }

    private func update(column c: Int? = nil, template: String? = nil, numbers: Bool? = nil) {
        manager.setLink(input: title.id, field: fieldID, kind: kind, source: source, column: c ?? column,
                        template: template ?? binding.format, numberFormat: numbers ?? binding.numberFormat)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if kind != .table {
                Picker(kind == .shape ? L("색 열") : (kind == .image ? L("그림 열") : L("열")),
                       selection: Binding(get: { source.headers.indices.contains(column) ? column : 0 }, set: { update(column: $0) })) {
                    ForEach(Array(source.headers.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }
            }
            if kind == .text {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L("글 틀 (여러 열 섞기)")).font(.system(size: 11)).foregroundColor(.secondary)
                        Spacer(minLength: 0)
                        Menu(L("열 넣기")) {
                            ForEach(Array(source.headers.enumerated()), id: \.offset) { c in
                                Button(c.element) { update(template: binding.format + "{{\(c.element)}}") }
                            }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(L("누르면 {{열 이름}}이 글 틀 끝에 들어갑니다"))
                    }
                    TextField("", text: Binding(get: { binding.format }, set: { update(template: $0) }),
                              prompt: Text("{{country}} · {{chips}}"))
                        .labelsHidden().textFieldStyle(.roundedBorder).font(.system(size: 12).monospaced())
                        .help(L("비우면 위에서 고른 열 그대로. {{열 이름}}으로 여러 열과 글자를 섞을 수 있습니다"))
                    Toggle(L("숫자에 천 단위 쉼표 (1,234)"), isOn: Binding(get: { binding.numberFormat }, set: { update(numbers: $0) }))
                        .toggleStyle(.checkbox).font(.system(size: 11))
                }
            }
            // live value of the current row
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(Lf("현재 값 · 행 %@/%@", "\(source.rows.isEmpty ? 0 : source.config.row + 1)", "\(source.rows.count)"))
                        .font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary).monospacedDigit()
                    Spacer(minLength: 0)
                    DataFreshnessBadge(freshness: source.freshness())
                }
                Text(live.isEmpty ? "—" : live)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(hmOrange.opacity(0.5), lineWidth: 1))
            }
            HStack(spacing: 8) {
                Button { manager.step(source, by: -1) } label: { Image(systemName: "chevron.left") }
                    .help(L("이전 행")).disabled(source.rows.isEmpty)
                Button { manager.step(source, by: 1) } label: { Image(systemName: "chevron.right") }
                    .help(L("다음 행")).disabled(source.rows.isEmpty)
                Button { manager.refresh(source) } label: { Image(systemName: "arrow.clockwise") }
                    .help(L("지금 새로고침"))
                Spacer(minLength: 0)
                Button(role: .destructive) { manager.unlink(input: title.id, field: fieldID); done() } label: {
                    Label(L("연결 해제"), systemImage: "link.badge.minus").lineLimit(1)
                }
                .help(L("직접 입력으로 되돌립니다. 지금 보이는 글자는 그대로 남습니다"))
            }
            .controlSize(.small)
        }
    }

    private var live: String { manager.liveValue(binding) ?? "" }
}

/// 🔗 of a field row: orange when the field reads a data source; opens the link popover.
struct DataLinkButton: View {
    @ObservedObject var manager: DataSourceManager
    @ObservedObject var title: TitleInput
    let field: TitleField
    @Binding var linkField: String?
    @Binding var fromCanvas: Bool

    var body: some View {
        let linked = manager.link(input: title.id, field: field.id, kind: field.kind) != nil
        Button { fromCanvas = false; linkField = field.id } label: {
            Image(systemName: linked ? "link.circle.fill" : "link")
                .foregroundColor(linked ? hmOrange : .secondary)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(linked ? L("데이터에 연결됨 — 눌러서 열·글 틀 바꾸기 / 연결 해제") : L("데이터 소스의 열에 연결"))
        .popover(isPresented: Binding(get: { !fromCanvas && linkField == field.id },
                                      set: { if !$0 { linkField = nil } }), arrowEdge: .leading) {
            DataLinkPopover(manager: manager, title: title, fieldID: field.id) { linkField = nil }
        }
    }
}

// MARK: the data bar of the title editor

/// Under the editor's preview: the sources this title reads, row n/M with ◀ ▶ and ⟳, freeze while on air, keep last
/// value on error. Without any link: the first-open guide (dismissible) or a one-line hint.
struct DataLinkBar: View {
    @ObservedObject var manager: DataSourceManager
    @ObservedObject var title: TitleInput
    @AppStorage("dataGuideDismissed") private var guideDismissed = false

    var body: some View {
        let srcs = manager.sources(of: title.id)
        VStack(alignment: .leading, spacing: 4) {
            if srcs.isEmpty {
                if guideDismissed {
                    HStack(spacing: 6) {
                        Image(systemName: "link").foregroundColor(hmOrange)
                        Text(L("각 필드 오른쪽의 🔗 버튼이나 미리보기의 글상자를 누르면 데이터 소스의 열을 연결할 수 있습니다."))
                            .font(.system(size: 11)).foregroundColor(.secondary).lineLimit(2)
                        Spacer(minLength: 0)
                        Button(L("안내 다시 보기")) { guideDismissed = false }.buttonStyle(.link).font(.system(size: 11))
                    }
                } else {
                    DataGuideCard { guideDismissed = true }
                }
            } else {
                ForEach(srcs.prefix(3)) { s in DataLinkBarRow(manager: manager, source: s, title: title) }
                if srcs.count > 3 {
                    Text(Lf("그 외 소스 %@개", "\(srcs.count - 3)")).font(.system(size: 10)).foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(hmOrange.opacity(srcs.isEmpty ? 0.35 : 0.18), lineWidth: 1))
    }
}

struct DataLinkBarRow: View {
    @ObservedObject var manager: DataSourceManager
    @ObservedObject var source: DataSource
    @ObservedObject var title: TitleInput

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            mainRow
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let r = manager.pendingRow(source, title: title.id) {
                    HStack(spacing: 8) {
                        Image(systemName: "hourglass").font(.system(size: 10)).foregroundColor(hmOrange)
                        Text(Lf("다음: 행 %@ · 송출 끝나면 적용", "\(r + 1)"))
                            .font(.system(size: 11, weight: .semibold)).foregroundColor(hmOrange).lineLimit(1).fixedSize()
                        Button(L("지금 적용")) { confirmApply(r) }
                            .lineLimit(1).fixedSize()
                            .help(L("방송 중인 타이틀에 지금 새 행을 적용합니다 (확인 후)"))
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
    }

    private var mainRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundColor(hmOrange).font(.system(size: 12, weight: .bold))
            Text(source.config.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
            Text(Lf("행 %@/%@", "\(source.rows.isEmpty ? 0 : source.config.row + 1)", "\(source.rows.count)"))
                .font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).fixedSize()
            Button { manager.step(source, by: -1) } label: { Image(systemName: "chevron.left") }
                .help(L("이전 행")).disabled(source.rows.isEmpty)
            Button { manager.step(source, by: 1) } label: { Image(systemName: "chevron.right") }
                .help(L("다음 행")).disabled(source.rows.isEmpty)
            Button { manager.refresh(source) } label: { Image(systemName: "arrow.clockwise") }
                .help(L("지금 새로고침"))
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                HStack(spacing: 8) {
                    DataFreshnessBadge(freshness: source.freshness())
                    if source.config.freezeOnAir, manager.engine?.isOnAir(title.id) == true {
                        Label(L("방송 중 · 고정"), systemImage: "lock.fill")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(.red).lineLimit(1).fixedSize()
                            .help(L("방송 중이라 새 데이터는 내려갈 때까지 기다립니다"))
                    }
                }
            }
            Spacer(minLength: 0)
            Toggle(L("방송 중 고정"), isOn: $source.config.freezeOnAir).toggleStyle(.checkbox).lineLimit(1).fixedSize()
                .help(L("켜면 이 타이틀이 방송 중일 때 글자를 바꾸지 않고, 내려간 뒤에 새 행을 적용합니다"))
                .onChange(of: source.config.freezeOnAir) { _ in manager.apply() }
            Toggle(L("오류 시 마지막 값 유지"), isOn: $source.config.keepLast).toggleStyle(.checkbox).lineLimit(1).fixedSize()
                .help(L("새로고침이 실패해도 마지막 값을 보여줍니다. 끄면 연결된 글자가 비워집니다"))
                .onChange(of: source.config.keepLast) { _ in manager.apply() }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }
}

extension DataLinkBarRow {
    fileprivate func confirmApply(_ row: Int) {
        let a = NSAlert()
        a.messageText = L("방송 중인 타이틀을 지금 바꿀까요?")
        a.informativeText = Lf("'%@'이(가) 방송 중입니다. 새 행(%@)이 바로 화면에 나갑니다.", title.name, "\(row + 1)")
        a.addButton(withTitle: L("지금 적용"))
        a.addButton(withTitle: L("취소"))
        a.buttons[0].keyEquivalent = ""
        a.buttons[1].keyEquivalent = "\r"          // Return = Cancel (on air)
        let m = manager, id = title.id, src = source      // 3.0.1: non-modal while on air
        NonModalAlert.show(a, id: "dataApply", replace: true, focus: true) { r in
            // Companion / a refresh may have moved the row meanwhile: apply only the row the question named
            if r == .alertFirstButtonReturn, m.pendingRow(src, title: id) == row { m.applyPending(title: id) }
        }
    }
}

/// First open: three steps, dismissible (a link in the bar brings it back).
struct DataGuideCard: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("엑셀·구글 시트로 자막 채우기 — 3단계")).font(.system(size: 12, weight: .bold)).foregroundColor(hmOrange)
                Spacer(minLength: 0)
                Button(L("알겠어요")) { dismiss() }.controlSize(.small)
                    .help(L("이 안내를 닫습니다. 나중에 '안내 다시 보기'로 다시 볼 수 있습니다"))
            }
            HStack(alignment: .top, spacing: 12) {
                step(1, L("소스 추가"), L("Tools › Data Sources에서 Excel · CSV · JSON · Google Sheets를 추가합니다."))
                step(2, L("필드에 연결"), L("필드 오른쪽 🔗 버튼, 또는 미리보기의 글상자를 눌러 열을 고릅니다."))
                step(3, L("행 넘기기"), L("이 줄의 ◀ ▶로 행을 바꾸면 자막이 바로 바뀝니다."))
            }
        }
    }

    private func step(_ n: Int, _ head: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(n)").font(.system(size: 11, weight: .heavy)).foregroundColor(.black)
                .frame(width: 18, height: 18).background(Circle().fill(hmOrange))
            VStack(alignment: .leading, spacing: 2) {
                Text(head).font(.system(size: 11, weight: .semibold))
                Text(body).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: Title Desk

/// What a Title Desk card shows about its data: source, row n/M, lock, freshness.
struct TitleDeskDataInfo {
    let source: DataSource
    let row: Int              // 0-based
    let count: Int
    let perCard: Bool         // the card has its own row (a data card), else the source's selected row
    let frozen: Bool          // the source freezes while on air and the title is on air now
    let freshness: DataFreshness
    var pending: Int? = nil   // 0-based row waiting for the title to go off air
}

extension TitleDeskEngine {
    /// nil = the card's title has no data link.
    func dataInfo(_ card: TitleDeskCard, group g: Int, _ e: SwitcherEngine) -> TitleDeskDataInfo? {
        guard let src = source(group: g, e) ?? e.dataSources.sources(of: card.title).first else { return nil }
        return TitleDeskDataInfo(source: src, row: card.row ?? src.config.row, count: src.rows.count, perCard: card.row != nil,
                                 frozen: src.config.freezeOnAir && e.isOnAir(card.title), freshness: src.freshness(),
                                 pending: e.dataSources.pendingRow(src, title: card.title))
    }

    /// ◀ ▶ on a card: a data card moves its own row, any other card moves the source's selected row.
    func stepCardRow(_ card: TitleDeskCard, group g: Int, by d: Int, _ e: SwitcherEngine) {
        guard let src = source(group: g, e) ?? e.dataSources.sources(of: card.title).first, !src.rows.isEmpty else { return }
        if let r = card.row, let at = find(card.id) {
            doc.groups[at.group].cards[at.card].row = max(0, min(src.rows.count - 1, r + d))
            doc.groups[at.group].cards[at.card].typed = []
        } else {
            e.dataSources.step(src, by: d)
        }
    }
}

/// One line on a card: 🔗 source · row n/M · 🔒 frozen · ⚠ stale age, and ◀ ▶.
struct TitleDeskDataStrip: View {
    let info: TitleDeskDataInfo
    let step: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "link").font(.system(size: 8, weight: .bold)).foregroundColor(hmOrange)
                Text("\(info.source.config.name) · \(info.count == 0 ? 0 : info.row + 1)/\(info.count)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit()).lineLimit(1).truncationMode(.tail)
                    .foregroundColor(.white.opacity(0.9))
                if info.frozen {
                    Image(systemName: "lock.fill").font(.system(size: 8)).foregroundColor(.white)
                        .help(L("방송 중 · 데이터 고정: 내려간 뒤에 새 행이 적용됩니다"))
                }
                DataFreshnessBadge(freshness: info.freshness, showFresh: false)
                Spacer(minLength: 0)
                Button { step(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).frame(width: 14, height: 14) }
                    .help(L("이전 행")).disabled(info.count == 0)
                Button { step(1) } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 14, height: 14) }
                    .help(L("다음 행")).disabled(info.count == 0)
            }
            if let r = info.pending {
                Text(Lf("다음: 행 %@", "\(r + 1)")).font(.system(size: 9, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    .padding(.horizontal, 4).background(RoundedRectangle(cornerRadius: 3).fill(hmOrange.opacity(0.85)))
                    .help(L("다음: 행 %@ · 송출 끝나면 적용").replacingOccurrences(of: "%@", with: "\(r + 1)"))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.62)))    // legible on red, green and grey cards
    }
}

/// Header of the Title Desk: the stale light of all sources and "refresh all".
struct TitleDeskDataHeader: View {
    let manager: DataSourceManager

    var body: some View {
        let fr = manager.overallFreshness()
        if fr != nil {
            HStack(spacing: 6) {
                if let fr {
                    if fr.isFresh {
                        DataFreshnessBadge(freshness: fr)
                    } else {
                        DataFreshnessBadge(freshness: fr)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                    }
                }
                Button { manager.refreshAll() } label: {
                    Label(L("데이터 새로고침"), systemImage: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        .frame(minHeight: 24)
                }
                .help(L("모든 데이터 소스를 지금 다시 읽습니다"))
            }
        }
    }
}

// MARK: screenshot / test support (UISnapshots "datalinksetup")

enum DataLinkSnapshots {
    static func title(_ e: SwitcherEngine) -> TitleInput? {
        e.inputs.compactMap { $0 as? TitleInput }.first { t in t.document.fields.filter { $0.kind == .text && $0.mode == .plain }.count >= 2 }
            ?? e.inputs.compactMap { $0 as? TitleInput }.first
    }

    /// A "Players" CSV source (the docs example) and links on the first title: field 1 ← name, field 2 ← "{{country}} · {{chips}}"
    /// with thousands separators, field 3 ← seat. Later fields stay direct input.
    static func setup(_ e: SwitcherEngine) -> String? {
        guard let t = title(e) else { return "No title input" }
        if e.dataSources.source(named: "Players") == nil {
            let csv = "name,country,chips,seat\nAnna de Vries,NL,1234567,1\nBram Jansen,BE,987000,2\nCarlos Ruiz,ES,45500,3\nDana Kim,KR,2210000,4\n"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("hongmix-players-snapshot.csv")
            do { try csv.write(to: url, atomically: true, encoding: .utf8) } catch { return error.localizedDescription }
            var c = DataSourceConfig(name: "Players", url: url.path)
            c.row = 1
            e.dataSources.add(c)
        }
        guard let src = e.dataSources.source(named: "Players") else { return "No data source" }
        let texts = t.document.fields.filter { $0.kind == .text && $0.mode == .plain }
        func has(_ id: String) -> Bool { texts.contains { $0.id == id } }
        func link(_ id: String, _ col: Int, _ template: String = "", numbers: Bool = false) {
            e.dataSources.setLink(input: t.id, field: id, kind: .text, source: src, column: col, template: template, numberFormat: numbers)
        }
        if has("Name.Text") || has("Chips.Text") {
            // the Player Card (chips) template: name, "NL · #2" (a template), chips with 1,234; the CHIPS label stays direct input
            if has("Name.Text") { link("Name.Text", 0) }
            if has("Country.Text") { link("Country.Text", 1, "{{country}} · #{{seat}}") }
            if has("Chips.Text") { link("Chips.Text", 2, numbers: true) }
        } else {
            for (i, f) in texts.prefix(2).enumerated() {
                if i == 0 { link(f.id, 0) } else { link(f.id, 1, "{{country}} · {{chips}}", numbers: true) }
            }
        }
        return nil
    }
}
