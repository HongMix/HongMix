import SwiftUI
import AppKit

/// Title Desk (2.9.6): every title input of the show on one screen. Opens on the GALLERY: each title input is a
/// section of thumbnails (its pages, drawn with their own text; red = on Program, green = NEXT). Click a card → the
/// DESK view: PREVIEW (the card over the live Program) | PROGRAM, its fields, its data. TAKE puts it on the
/// section's overlay. Text typed here stays in the card until TAKE (TitleDeskEngine). Based on PR #126 by otiumvisuals.
struct TitleDeskWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var desk = TitleDeskEngine.shared
    @StateObject private var thumbs = TitleDeskThumbs()
    @ViewState private var detail = false
    @ViewState private var search = ""
    @ViewState private var filter = 0                     // 0 all · 1 on air · 2 empty data
    @AppStorage("titleDeskThumbWidth") private var thumbWidth = 180.0
    /// 2.9.6 (승훈): off = a click on a card never puts it on air (it selects it / opens it in the desk). On: the
    /// toolbar shows a lock, opened locked each time; unlocked, a click takes the card.
    @AppStorage("titleDeskClickTake") private var clickTakeOption = false
    @ViewState private var unlocked = false
    private var clickTakes: Bool { clickTakeOption && unlocked }
    @Environment(\.undoManager) private var undoManager
    @ViewState private var canUndo = false
    @ViewState private var undoMark = TitleDeskUndoMark()
    @AppStorage("titleDeskFKeys") private var fKeys = true
    @AppStorage(TitleDeskEngine.allOutMineKey) private var allOutMine = false
    @ViewState private var preview: CGImage?
    @ViewState private var previewContent: CGRect?       // the visible part of the staged title (0…1 of its frame)
    @ViewState private var arPeople: [CGRect] = []       // AR: what the finder sees in the camera
    @ViewState private var arOther: [CGRect] = []
    @ViewState private var arBusy = false
    @ViewState private var arCamera: UUID?
    @ViewState private var linking: UUID?                // the section whose data link sheet is open
    @ViewState private var fromLibrary = false
    @ViewState private var bulk = false                  // 3.0.1 Bulk from Script
    @ViewState private var batchEdit = false
    @ViewState private var dropTarget = false
    @ViewState private var dropPending: TitleImportPending?
    @ViewState private var dropError: String?
    /// Redraws on-air marks: the engine's overlays aren't observable, so on every key in / out / cut (switchEvents)
    /// and once a second for the slow things (countdown, data rows, text changed elsewhere).
    @ViewState private var tick = 0
    @ViewState private var visible = true                // window on screen: the timers below do nothing while hidden
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let arTimer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private let images = TitleImageCache()

    var body: some View {
        let _ = tick
        VStack(spacing: 0) {
            header
            Divider()
            if detail { deskView } else {
                gallery
                    .overlay {
                        if dropTarget {
                            RoundedRectangle(cornerRadius: 8).stroke(BC.amber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .background(BC.amber.opacity(0.08))
                                .overlay(Text(L("놓으면 새 타이틀로 만들기 — vMix GT · PSD · AI · Lottie · MOV · .htitle"))
                                    .font(.callout.bold()).foregroundColor(BC.amber))
                                .allowsHitTesting(false)
                        }
                    }
                    .onDrop(of: TitleImportFlow.dropTypes, isTargeted: $dropTarget) { providers in
                        TitleImportFlow.urls(from: providers) { urls in if !urls.isEmpty { importDropped(urls) } }
                        return true
                    }
            }
            Divider()
            takeBar
        }
        .frame(minWidth: 1100, minHeight: 680)
        .background(TitleDeskKeys(engine: engine, fKeys: fKeys))
        .background(WindowVisibility { visible = $0 })
        .onReceive(timer) { _ in guard visible else { return }; desk.sync(engine); tick &+= 1 }
        .onReceive(engine.switchEvents.receive(on: DispatchQueue.main)) { if visible { tick &+= 1 } }
        .onReceive(arTimer) { _ in if visible, detail, nextARGroup { findAR() } }
        .onChange(of: visible) { if visible { desk.sync(engine); tick &+= 1 } }
        .onChange(of: desk.next) { desk.arPick = nil; arPeople = []; arOther = []; drawPreview() }
        .onChange(of: desk.doc) { drawPreview() }
        .onChange(of: engine.inputs.map(\.id)) { desk.sync(engine) }
        .onAppear { desk.sync(engine); drawPreview(); refreshUndo() }
        .onChange(of: clickTakeOption) { if !clickTakeOption { unlocked = false } }
        .onReceive(desk.$doc) { _ in refreshUndo() }   // another project: the history is gone
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidCloseUndoGroup)) { refreshUndo($0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) { refreshUndo($0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) { refreshUndo($0) }
        .sheet(isPresented: Binding(get: { linking != nil }, set: { if !$0 { linking = nil } })) {
            if let id = linking, let k = desk.doc.groups.firstIndex(where: { $0.id == id }) {
                TitleDeskDataSheet(group: groupBinding(id), groupIndex: k) { linking = nil }
            }
        }
        .sheet(isPresented: $batchEdit) { TitleDeskBatchEditSheet { batchEdit = false } }
        .sheet(isPresented: $bulk) {
            TitleDeskBulkSheet(undoable: { name, change in undoable(name, change) }) { bulk = false }
        }
        .sheet(item: $dropPending) { p in
            TitleImportReportSheet(pending: p, confirm: { picked in
                if var d = picked.document {
                    if d.name.isEmpty { d.name = p.name }
                    undoable(L("파일에서 새 타이틀")) { desk.addTitle(d, name: d.name.isEmpty ? L("타이틀") : d.name, engine) }
                }
                dropPending = nil
            }, cancel: { dropPending = nil })
        }
        .alert(L("파일을 가져오지 못했습니다"), isPresented: Binding(get: { dropError != nil }, set: { if !$0 { dropError = nil } })) {
            Button(L("확인"), role: .cancel) {}
        } message: { Text(dropError ?? "") }
        .sheet(isPresented: $fromLibrary) {
            TitleDeskLibrarySheet { design, name in
                desk.addTitle(design, name: name, engine)
                fromLibrary = false
            } cancel: { fromLibrary = false }
        }
    }

    // MARK: header: view switch, what is on air on the desk's overlays

    private var header: some View {
        HStack(spacing: 10) {
            Text("H TITLE DESK").font(.system(size: 13, weight: .heavy))
            Picker("", selection: $detail) {
                Label(L("갤러리"), systemImage: "square.grid.2x2").tag(false)
                Label(L("데스크"), systemImage: "rectangle.split.2x1").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(L("갤러리: 모든 타이틀을 썸네일로 · 데스크: PREVIEW·PROGRAM과 글자 편집"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(Set(desk.doc.groups.map(\.overlay))).sorted(), id: \.self) { o in onAirPill(o) }
                }
            }
            Spacer(minLength: 0)
            TitleDeskDataHeader(manager: engine.dataSources)
            Button { undoManager?.undo(); refreshUndo() } label: {
                Label(L("되돌리기"), systemImage: "arrow.uturn.backward").font(.system(size: 11, weight: .semibold))
                    .frame(minHeight: 24)
            }
            .disabled(!canUndo)
            .help(L("되돌리기 (⌘Z): 카드 삭제·추가·편집, 가져오기"))
            if clickTakeOption { lockKey }
            Menu {
                Button(L("라이브러리에서 새 타이틀…")) { fromLibrary = true }
                Button(L("원고로 한꺼번에 만들기…")) { bulk = true }
                Button(L("파일에서 새 타이틀…")) { let u = TitleImportFlow.pick(multiple: false); if !u.isEmpty { importDropped(u) } }
                Button(L("일괄 편집 (글꼴·색)…")) { batchEdit = true }.disabled(desk.doc.groups.isEmpty)
                Divider()
                Toggle(L("F1 TAKE · F2 OUT · F3 NEXT"), isOn: $fKeys)
                Toggle(L("카드 클릭으로 바로 송출"), isOn: $clickTakeOption)
                Divider()
                Button(L("모두 내리기 (⇧Esc)")) { desk.allOut(engine) }
                Toggle(L("모두 내리기: 데스크에서 올린 타이틀만"), isOn: $allOutMine)
                Divider()
                Button(L("내보내기…")) { exportDesk() }
                Button(L("가져오기…")) { importDesk() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
            .help(L("H 타이틀 데스크 메뉴: 새 타이틀 · 단축키 · 모두 내리기 · 내보내기/가져오기"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// The click lock (only with the "Click card to take" option): locked = a click selects, unlocked = a click takes.
    private var lockKey: some View {
        Button { unlocked.toggle() } label: {
            Label(unlocked ? L("클릭 = TAKE") : L("클릭 = 선택"), systemImage: unlocked ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 11, weight: .heavy)).foregroundColor(unlocked ? .white : .secondary)
                .padding(.horizontal, 8).frame(minHeight: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(unlocked ? Theme.program : Color.gray.opacity(0.25)))
        }
        .buttonStyle(.plain)
        .help(unlocked ? L("잠금 풀림: 카드를 클릭하면 바로 방송에 나갑니다. 누르면 잠급니다")
                       : L("잠김: 카드 클릭은 선택만 합니다 (안전). 누르면 잠금이 풀려 클릭 = TAKE"))
    }

    /// The on/off key of an on/off card (scoreboard, logo): the deliberate control that puts it on air or off.
    private func onOffKey(_ c: TitleDeskCard, onAir: Bool) -> some View {
        Button { desk.toggle(c.id, engine) } label: {
            Text(onAir ? L("켜짐") : L("꺼짐")).font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                .frame(width: 44, height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(onAir ? Theme.program : Color.gray.opacity(0.35)))
        }
        .buttonStyle(.plain)
        .help(L("켜기/끄기: 누르면 바로 방송에 올리거나 내립니다"))
    }

    /// A click on a card: select it (NEXT) and open it in the desk; only unlocked (option) does it go on air.
    private func clicked(_ c: TitleDeskCard, group gi: Int, openDesk: Bool) {
        desk.next = c.id
        if clickTakes {
            if desk.doc.groups.indices.contains(gi), desk.doc.groups[gi].toggle { desk.toggle(c.id, engine) } else { desk.take(c.id, engine) }
        } else if openDesk {
            detail = true
        }
    }

    // MARK: undo (the window's UndoManager: ⌘Z, Edit › Undo, the 되돌리기 key)

    /// Run `change` on the desk as one undo step.
    private func undoable(_ name: String, _ change: () -> Void) {
        let before = desk.doc
        change()
        desk.registerUndo(before: before, name: name, undo: undoManager) { [engine] in TitleDeskEngine.shared.sync(engine) }
        refreshUndo()
    }

    private func refreshUndo(_ note: Notification? = nil) {
        if let n = note, let um = n.object as? UndoManager, um !== undoManager { return }
        let v = undoManager?.canUndo ?? false
        if v != canUndo { canUndo = v }
    }

    private func deleteCard(_ id: UUID) {
        undoable(L("카드 삭제")) {
            for g in desk.doc.groups.indices { desk.doc.groups[g].cards.removeAll { $0.id == id } }
        }
    }

    private func onAirPill(_ o: Int) -> some View {
        let ch = desk.channel(o, engine)
        let name = ch.on ? (engine.input(withID: ch.input)?.name ?? "") : L("비어 있음")
        let hold = desk.holdUntil[o].map { " · \(max(0, Int($0.until.timeIntervalSinceNow.rounded(.up)))) s" } ?? ""
        return Text("OV \(o)  \(name)\(ch.on ? hold : "")")
            .font(.system(size: 11, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(ch.on ? Theme.program : Color.gray.opacity(0.3)))
            .foregroundColor(.white)
    }

    // MARK: GALLERY: a section per title input, its pages as thumbnails

    /// 3.0.1: a design file dropped on the desk → import report → a new title input with its own section.
    private func importDropped(_ urls: [URL]) {
        TitleImportFlow.read(Array(urls.prefix(1)), ids: [], newTitle: true) { r in
            switch r {
            case .success(let p): dropPending = p
            case .failure(let e): dropError = e.localizedDescription
            }
        }
    }

    private var gallery: some View {
        let numbers = TitleDeskPlan.numbers(desk.doc)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField(L("검색 — 이름·번호·글자"), text: $search).textFieldStyle(.roundedBorder).frame(width: 260)
                Picker("", selection: $filter) {
                    Text(L("전체")).tag(0)
                    Text(L("송출 중")).tag(1)
                    Text(L("데이터 빈 칸")).tag(2)
                    Text(L("다음")).tag(3)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { bulk = true } label: { Label(L("원고로 한꺼번에…"), systemImage: "text.badge.plus") }
                    .help(L("명단을 붙여 넣으면 줄마다 카드가 한꺼번에 생깁니다 (예: 홍길동, 기자)"))
                Button { batchEdit = true } label: { Label(L("일괄 편집…"), systemImage: "paintbrush") }
                    .disabled(desk.doc.groups.isEmpty)
                    .help(L("여러 타이틀의 글꼴·글자 색·띠 색을 한 번에 바꿉니다"))
                Spacer()
                Image(systemName: "photo").font(.system(size: 9)).foregroundColor(.secondary)
                Slider(value: $thumbWidth, in: 120...320).frame(width: 130).help(L("썸네일 크기"))
                Image(systemName: "photo").font(.system(size: 14)).foregroundColor(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            if desk.doc.groups.isEmpty {
                VStack(spacing: 10) {
                    Text(L("타이틀 입력이 없습니다")).font(.headline)
                    Text(L("입력 추가 › 타이틀, 또는 라이브러리에서 새 타이틀을 만드세요. 타이틀 입력마다 여기 한 칸이 생깁니다."))
                        .font(.system(size: 12)).foregroundColor(.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 520)
                    HStack {
                        Button(L("라이브러리에서 새 타이틀…")) { fromLibrary = true }
                        Button(L("원고로 한꺼번에 만들기…")) { bulk = true }
                    }
                    Text(L("디자인 파일(vMix GT · PSD · AI · Lottie · MOV · .htitle)을 이 창에 끌어다 놓아도 됩니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(desk.doc.groups.enumerated()), id: \.element.id) { gi, g in
                            // 3.0.1: opening another project shrinks groups while SwiftUI may still render an old
                            // row with its old index (crash: index out of range) — draw only rows still in place.
                            let live = gi < desk.doc.groups.count && desk.doc.groups[gi].id == g.id
                            let cards = live ? g.cards.filter { matches($0, group: gi, number: numbers[$0.id] ?? 0) } : []
                            if live && (!cards.isEmpty || (search.isEmpty && filter == 0)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    sectionHeader(g, index: gi)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbWidth, maximum: thumbWidth), spacing: 10, alignment: .topLeading)],
                                              alignment: .leading, spacing: 10) {
                                        ForEach(cards) { c in thumbCard(c, group: gi, number: numbers[c.id] ?? 0) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func matches(_ c: TitleDeskCard, group g: Int, number: Int) -> Bool {
        switch filter {
        case 1: if !desk.isOnAir(c, group: g, engine) { return false }
        case 2: if desk.emptyFields(c, group: g, engine).isEmpty { return false }
        case 3: if desk.next != c.id { return false }
        default: break
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if String(number) == q { return true }
        if c.name.localizedCaseInsensitiveContains(q) { return true }
        return desk.effective(c, group: g, engine).values.values.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    /// "5 · Lower third" + what the section does + its overlay + its menu.
    private func sectionHeader(_ g: TitleDeskGroup, index gi: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(engine.number(ofID: g.title))").font(.system(size: 12, weight: .heavy, design: .monospaced)).foregroundColor(.orange)
            Text(g.titleName).font(.system(size: 13, weight: .bold)).lineLimit(1)
            if let d = g.data { badge("⛁ \(d.source)", .orange) }
            if g.toggle { badge(L("켜기/끄기"), .orange) }
            if g.ar != nil, TitleDeskEngine.ar != nil { badge(L("AR 실험"), .yellow) }
            Text("\(g.cards.count)").font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
            Spacer()
            overlayPicker(gi)
            groupMenu(gi)
        }
    }

    private func badge(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 9, weight: .heavy)).foregroundColor(c).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(c.opacity(0.8)))
    }

    private func overlayPicker(_ gi: Int) -> some View {
        Picker("", selection: groupBinding(grp(gi).id).overlay) {
            ForEach(1...SwitcherEngine.overlayCount, id: \.self) { Text("OV \($0)").tag($0) }
        }
        .labelsHidden().fixedSize()
        .help(L("이 타이틀이 나가는 오버레이. 같은 오버레이를 쓰는 타이틀끼리는 새 TAKE가 이전 타이틀을 바꿉니다"))
    }

    private func groupMenu(_ gi: Int) -> some View {
        Menu {
            Button(L("페이지 추가 (지금 글자로)")) { undoable(L("페이지 추가")) { desk.addCard(group: gi, engine) } }
            Button(grp(gi).data == nil ? L("데이터 연결…") : L("데이터 연결 바꾸기…")) { linking = grp(gi).id }
            Toggle(L("켜기/끄기 버튼 (점수판·로고)"), isOn: groupBinding(grp(gi).id).toggle)
            if TitleDeskEngine.ar != nil {
                Toggle(L("AR 따라가기 (실험)"), isOn: Binding(get: { grp(gi).ar != nil }, set: { on in
                    guard desk.doc.groups.indices.contains(gi) else { return }
                    desk.doc.groups[gi].ar = on ? TitleDeskAR() : nil
                    for c in desk.doc.groups[gi].cards.indices { desk.doc.groups[gi].cards[c].outOnCut = on }
                }))
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize()
        .help(L("이 타이틀 메뉴: 페이지 추가 · 데이터 연결 · 켜기/끄기 버튼"))
    }

    private func thumbCard(_ c: TitleDeskCard, group gi: Int, number: Int) -> some View {
        let eff = desk.effective(c, group: gi, engine)
        let onAir = desk.isOnAir(c, effective: eff, group: gi, engine)
        let isNext = desk.next == c.id
        let empty = !desk.emptyFields(c, group: gi, engine).isEmpty
        let tally: Color = onAir ? Theme.program : isNext ? Theme.preview : Color.white.opacity(0.08)
        let doc = composed(eff, title: c.title)
        return VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.20), Color(white: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let img = thumbs.images[c.id] { Image(decorative: img, scale: 1).resizable() }
                    else if doc == nil { Text(L("타이틀 입력 없음")).font(.system(size: 10)).foregroundColor(.red) }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                if onAir || isNext {
                    Text(onAir ? "PGM" : "PVW").font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundColor(onAir ? .white : .black)
                        .padding(.horizontal, 4).background(onAir ? Theme.program : Theme.preview).padding(4)
                }
                if empty {
                    Text(L("! 빈 칸")).font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                        .padding(.horizontal, 4).background(Color.orange).padding(4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            HStack(spacing: 5) {
                Text("\(number)").font(.system(size: 11, weight: .heavy, design: .monospaced)).foregroundColor(onAir || isNext ? .white : .orange)
                Text(c.name.isEmpty ? L("(이름 없음)") : c.name).font(.system(size: 11)).lineLimit(1)
                if c.row != nil { Text(String(format: L("행 %d"), (c.row ?? 0) + 1)).font(.system(size: 9)).foregroundColor(.secondary) }
                if grp(gi).toggle { Spacer(minLength: 2); onOffKey(c, onAir: onAir) }
            }
            .padding(.horizontal, 3)
            if let info = desk.dataInfo(c, group: gi, engine) {
                TitleDeskDataStrip(info: info) { d in desk.stepCardRow(c, group: gi, by: d, engine); tick &+= 1 }
                    .padding(.horizontal, 3)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 6).fill(tally))
        .contentShape(Rectangle())
        .onTapGesture { clicked(c, group: gi, openDesk: true) }
        .contextMenu { cardMenu(c, group: gi) }
        .onAppear { if let doc { thumbs.request(c.id, doc) } }
        .onChange(of: doc) { if let doc { thumbs.request(c.id, doc) } }
        .help((c.name.isEmpty ? "" : c.name + "\n")
              + (clickTakes ? L("잠금 풀림: 클릭하면 바로 방송") : L("클릭: 선택하고 데스크에서 열기 (NEXT) · 방송은 TAKE (F1·Space)")))
    }

    /// The card's title with the card's text written in (nil: the title input is gone).
    private func composed(_ card: TitleDeskCard, title: UUID) -> TitleDocument? {
        guard let t = engine.input(withID: title) as? TitleInput else { return nil }
        var doc = t.document
        for i in doc.fields.indices { if let v = card.values[doc.fields[i].id] { doc.fields[i].text = v } }
        return doc
    }

    @ViewBuilder private func cardMenu(_ c: TitleDeskCard, group gi: Int) -> some View {
        Button(L("복제")) { undoable(L("복제")) { desk.addCard(group: gi, from: c.id, engine) } }
        if c.row != nil {
            Button(L("데이터 없이 (지금 글자로 고정)")) {
                undoable(L("데이터 없이")) {
                    if desk.doc.groups.indices.contains(gi), let i = desk.doc.groups[gi].cards.firstIndex(where: { $0.id == c.id }) {
                        var f = desk.effective(c, group: gi, engine); f.row = nil; f.typed = []
                        desk.doc.groups[gi].cards[i] = f
                    }
                }
            }
        }
        Button(L("삭제 (⌘Z로 되돌리기)"), role: .destructive) { deleteCard(c.id) }
    }

    // MARK: DESK: list | PREVIEW · PROGRAM, fields, data

    private var deskView: some View {
        HStack(spacing: 0) {
            cardList.frame(width: 330)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    monitors
                    editor
                    dataRows
                }
                .padding(10)
            }
            .frame(minWidth: 620)
        }
    }

    private var cardList: some View {
        let numbers = TitleDeskPlan.numbers(desk.doc)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: .sectionHeaders) {
                    ForEach(Array(desk.doc.groups.enumerated()), id: \.element.id) { gi, g in
                        if gi < desk.doc.groups.count && desk.doc.groups[gi].id == g.id {   // see gallery (3.0.1)
                        Section {
                            ForEach(g.cards) { c in cardRow(c, group: gi, number: numbers[c.id] ?? 0).id(c.id) }
                        } header: {
                            sectionHeader(g, index: gi).padding(.vertical, 4).background(Color(nsColor: .windowBackgroundColor))
                        }
                        }
                    }
                }
                .padding(8)
            }
            .onAppear { if let n = desk.next { proxy.scrollTo(n, anchor: .center) } }
            .onChange(of: desk.next) { if let n = desk.next { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(n) } } }
        }
    }

    private func cardRow(_ c: TitleDeskCard, group gi: Int, number: Int) -> some View {
        let eff = desk.effective(c, group: gi, engine)
        let onAir = desk.isOnAir(c, effective: eff, group: gi, engine)
        let isNext = desk.next == c.id
        let empty = !desk.emptyFields(c, group: gi, engine).isEmpty
        let changed = desk.isChanged(c, effective: eff, onAir: onAir, engine)
        return HStack(spacing: 6) {
            Rectangle().fill(onAir ? Theme.program : .clear).frame(width: 4)
            Text("\(number)").font(.system(size: 11, weight: .heavy, design: .monospaced)).foregroundColor(.orange).frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name.isEmpty ? L("(이름 없음)") : c.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(subtitle(eff.values, title: c.title)).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                if let info = desk.dataInfo(c, group: gi, engine) {
                    TitleDeskDataStrip(info: info) { d in desk.stepCardRow(c, group: gi, by: d, engine); tick &+= 1 }
                }
            }
            Spacer(minLength: 0)
            if onAir, let h = desk.holdUntil[grp(gi).overlay], h.card == c.id {
                Text("\(max(0, Int(h.until.timeIntervalSinceNow.rounded(.up)))) s")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(Theme.program)
            }
            if changed {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                    .help(L("방송 중인 글자와 다릅니다. UPDATE(⌘↩) 또는 TAKE로 새 글자가 나갑니다"))
            }
            if empty { Text("!").font(.system(size: 10, weight: .heavy)).foregroundColor(.orange).help(L("데이터에 빈 칸이 있습니다")) }
            if grp(gi).toggle {
                onOffKey(c, onAir: onAir)
            } else if onAir {
                Text("ON AIR").font(.system(size: 9, weight: .heavy)).foregroundColor(.white).padding(.horizontal, 4).background(Theme.program)
            } else if isNext {
                Text("NEXT").font(.system(size: 9, weight: .heavy)).foregroundColor(.black).padding(.horizontal, 4).background(Theme.preview)
            }
        }
        .padding(.vertical, 4).padding(.trailing, 6)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(onAir ? 0.12 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(isNext ? Theme.preview : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { clicked(c, group: gi, openDesk: false) }
        .contextMenu { cardMenu(c, group: gi) }
    }

    /// The card's first text in the title's own field order (the name, not "Description").
    private func subtitle(_ values: [String: String], title: UUID) -> String {
        let order = (engine.input(withID: title) as? TitleInput)?.document.fields.map(\.id) ?? values.keys.sorted()
        return order.lazy.compactMap { values[$0] }.first { !$0.isEmpty } ?? ""
    }

    // MARK: PREVIEW (next card's text over the live Program) | PROGRAM

    private var monitors: some View {
        HStack(spacing: 10) {
            if let at = nextCard, nextARGroup, let cam = desk.arCamera(group: at.group, engine), let host = TitleDeskEngine.ar {
                monitor(String(format: L("PREVIEW · AR · %@ (따라갈 대상을 클릭)"), cam.name), color: Theme.preview) {
                    arPreview(group: at.group, cam, host)
                }
            } else {
                monitor(L("PREVIEW (다음)") + (nextNumber.map { " · \($0)" } ?? ""), color: Theme.preview) {
                    ZStack {
                        MonitorView(fps: 25, source: { [weak engine] in engine?.programSlot.latest() })
                        stagedTitle(shift: .zero)
                    }
                }
            }
            monitor("PROGRAM", color: Theme.program) {
                MonitorView(fps: 25, source: { [weak engine] in engine?.programSlot.latest() })
            }
        }
    }

    private var nextNumber: Int? { desk.next.flatMap { TitleDeskPlan.numbers(desk.doc)[$0] } }
    private var nextARGroup: Bool {
        guard TitleDeskEngine.ar != nil, let at = nextCard else { return false }
        return desk.doc.groups[at.group].ar != nil
    }

    /// The NEXT card's title, drawn with its own text where the input's zoom / pan put it, moved by `shift`.
    @ViewBuilder private func stagedTitle(shift: CGVector) -> some View {
        if let p = preview, let t = nextTitle {
            let a = t.airAdjust
            GeometryReader { geo in
                Image(decorative: p, scale: 1).resizable()
                    .scaleEffect(x: CGFloat(a.zoom * a.zoomX), y: CGFloat(a.zoom * a.zoomY))
                    .offset(x: (CGFloat(a.panX) / 2 + shift.dx) * geo.size.width, y: (-CGFloat(a.panY) / 2 + shift.dy) * geo.size.height)
            }
            .allowsHitTesting(false)
        }
    }

    /// AR (experimental): the camera with what HongMix recognises; the target (clicked, else the biggest person)
    /// in green with the title already where it will follow.
    private func arPreview(group gi: Int, _ cam: InputSource, _ host: TitleDeskARHost) -> some View {
        let target = TitleDeskPlan.arTarget(picked: desk.arPick, people: arPeople, other: arOther, again: host.again)
        let ar = grp(gi).ar ?? TitleDeskAR()
        var shift = CGVector.zero
        if let target, let c = previewContent, let t = nextTitle {
            let a = t.airAdjust
            shift = host.previewShift(content: c, zoomX: CGFloat(a.zoom * a.zoomX), zoomY: CGFloat(a.zoom * a.zoomY),
                                      panX: CGFloat(a.panX), panY: CGFloat(a.panY), box: target, anchor: ar.anchor, gap: ar.gap)
        }
        return ZStack {
            MonitorView(fps: 25, source: { [weak cam] in cam?.video.latest() })
            GeometryReader { geo in
                ForEach(Array((arPeople + arOther).enumerated()), id: \.offset) { _, b in
                    let on = b == target
                    Rectangle()
                        .stroke(on ? Theme.preview : Color.yellow, style: StrokeStyle(lineWidth: on ? 3 : 1.5, dash: on ? [] : [5, 3]))
                        .frame(width: b.width * geo.size.width, height: b.height * geo.size.height)
                        .position(x: b.midX * geo.size.width, y: b.midY * geo.size.height)
                }
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in
                        let p = CGPoint(x: v.location.x / geo.size.width, y: v.location.y / geo.size.height)
                        desk.arPick = host.pick(at: p, in: arPeople + arOther)
                    })
            }
            if target != nil { stagedTitle(shift: shift) }
            if arPeople.isEmpty && arOther.isEmpty {
                Text(L("찾는 중… (아무도 없으면 TAKE하지 않습니다)")).font(.system(size: 11, weight: .semibold))
                    .padding(6).background(Color.black.opacity(0.6)).allowsHitTesting(false)
            }
        }
    }

    /// AR: twice a second, recognise people / subjects in the NEXT section's camera (off the main thread).
    private func findAR() {
        guard !arBusy, let host = TitleDeskEngine.ar, let at = nextCard, let cam = desk.arCamera(group: at.group, engine) else { return }
        if cam.id != arCamera { arCamera = cam.id; arPeople = []; arOther = []; desk.arPick = nil }
        guard cam.video.age < 0.5, let pb = cam.video.latest() else { arPeople = []; arOther = []; return }
        arBusy = true
        // 3.0.0: utility, like ARFinder's own queue — a userInitiated caller of `ARFinder.queue.sync` raised the
        // Vision search above the finder's QoS, competing with render / NDI while the desk is open on air.
        DispatchQueue.global(qos: .utility).async {
            let f = host.find(pb)
            DispatchQueue.main.async {
                if arCamera == cam.id { arPeople = f.people; arOther = f.other }
                arBusy = false
            }
        }
    }

    private func monitor(_ label: String, color: Color, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10, weight: .heavy)).foregroundColor(color).lineLimit(1).truncationMode(.middle)
            content().aspectRatio(16 / 9, contentMode: .fit).clipped()
                .overlay(Rectangle().stroke(color, lineWidth: 2))
        }
    }

    private var nextCard: (group: Int, card: Int)? { desk.next.flatMap { desk.find($0) } }
    private var nextTitle: TitleInput? {
        nextCard.flatMap { engine.input(withID: desk.doc.groups[$0.group].title) as? TitleInput }
    }

    /// The NEXT card drawn off-screen with its own text (the title input itself is not touched). Once per change.
    private func drawPreview() {
        guard let at = nextCard, let t = nextTitle else { preview = nil; return }
        var doc = t.document
        let values = desk.effective(desk.doc.groups[at.group].cards[at.card], group: at.group, engine).values
        for i in doc.fields.indices { if let v = values[doc.fields[i].id] { doc.fields[i].text = v } }
        let images = images, want = desk.next
        DispatchQueue.global(qos: .userInitiated).async {
            let w = 960, h = 540
            guard let cg = TitleDeskThumbs.context(w, h) else { return }
            TitleRenderer.draw(doc, in: cg, width: CGFloat(w), height: CGFloat(h), anim: 1,
                               countdown: TitleInput.formatCountdown(doc.countdownSeconds), tickerTime: 0, images: images)
            let img = cg.makeImage()
            let content = Self.visible(cg, w, h)
            DispatchQueue.main.async { if TitleDeskEngine.shared.next == want { preview = img; previewContent = content } }   // a newer card won
        }
    }

    /// The non-transparent part of a drawn title (0…1, top left), every 4th pixel.
    private static func visible(_ cg: CGContext, _ w: Int, _ h: Int) -> CGRect? {
        guard let base = cg.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = cg.bytesPerRow
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 4) where base[y * row + x * 4 + 3] > 8 {   // BGRA: alpha last
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        guard x1 >= 0 else { return nil }
        return CGRect(x: CGFloat(x0) / CGFloat(w), y: CGFloat(y0) / CGFloat(h),
                      width: CGFloat(x1 - x0 + 4) / CGFloat(w), height: CGFloat(y1 - y0 + 4) / CGFloat(h))
    }

    // MARK: edit the NEXT card

    @ViewBuilder private var editor: some View {
        if let at = nextCard {
            let card = cardBinding(desk.doc.groups[at.group].cards[at.card].id)
            let g = desk.doc.groups[at.group]
            let linked = Set((g.data?.columns ?? []).map(\.field))
            let shown = desk.effective(card.wrappedValue, group: at.group, engine).values
            let empty = Set(desk.emptyFields(card.wrappedValue, group: at.group, engine))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("필드 편집")).font(.system(size: 10, weight: .heavy)).foregroundColor(.secondary)
                    Text("NEXT \(nextNumber.map(String.init) ?? "")").font(.system(size: 10, weight: .heavy)).foregroundColor(Theme.preview)
                    Text("\(engine.number(ofID: g.title)) · \(g.titleName)").font(.system(size: 10)).foregroundColor(.secondary)
                    TextField(L("카드 이름"), text: card.name).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    Spacer()
                    if desk.isOnAir(card.wrappedValue, group: at.group, engine) {
                        Text(L("방송 중: 바꾼 글자는 UPDATE나 다음 TAKE에 나갑니다")).font(.system(size: 10)).foregroundColor(Theme.program)
                    }
                }
                HStack(spacing: 10) {
                    Picker(L("방송 시간"), selection: card.holdSeconds) {
                        Text(L("OUT까지")).tag(0.0)
                        ForEach([5.0, 8, 10, 15, 30], id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
                    .fixedSize().help(L("이 시간이 지나면 타이틀이 저절로 내려갑니다"))
                    Toggle(L("다음 컷에 내리기"), isOn: card.outOnCut).fixedSize()
                        .help(L("Program이 바뀌면 이 타이틀을 자동으로 내립니다 (AR: 따라가는 카메라에서 벗어날 때)"))
                    Spacer()
                }
                .font(.system(size: 11))
                if g.ar != nil, TitleDeskEngine.ar != nil { arOptions(at.group) }
                if let t = nextTitle {
                    ForEach(t.document.fields.filter { $0.kind == .text && $0.mode == .plain }) { f in
                        let fromData = card.wrappedValue.row != nil && linked.contains(f.id)
                        HStack {
                            Text(TitleFieldName.display(f.id)).font(.system(size: 11))
                                .foregroundColor(.secondary).frame(width: 110, alignment: .trailing)
                            TextField(empty.contains(f.id) ? L("데이터에 비어 있음") : "",
                                      text: Binding(get: { shown[f.id] ?? f.text },
                                                    set: { v in
                                                        card.wrappedValue.values[f.id] = v
                                                        if fromData { card.wrappedValue.typed.insert(f.id) }
                                                    }))
                                .textFieldStyle(.roundedBorder)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(empty.contains(f.id) ? Color.orange : .clear))
                            if fromData {
                                if card.wrappedValue.typed.contains(f.id) {
                                    Button { card.wrappedValue.typed.remove(f.id) } label: { Image(systemName: "arrow.uturn.backward") }
                                        .buttonStyle(.borderless).help(L("직접 쓴 글자를 지우고 데이터를 다시 씁니다"))
                                } else {
                                    Image(systemName: "cylinder.split.1x2").foregroundColor(.secondary).help(L("데이터에서 옵니다"))
                                }
                            }
                        }
                    }
                } else {
                    Text(L("이 카드의 타이틀 입력이 없습니다")).foregroundColor(.red)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
        } else {
            Text(L("카드를 클릭하면 여기서 글자를 고칩니다. 바꾼 글자는 TAKE를 눌러야 방송에 나갑니다."))
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    private func arOptions(_ gi: Int) -> some View {
        HStack(spacing: 10) {
            Text(L("AR 실험")).font(.system(size: 10, weight: .heavy)).foregroundColor(.yellow)
            Picker("", selection: Binding(get: { grp(gi).ar?.camera }, set: { if desk.doc.groups.indices.contains(gi) { desk.doc.groups[gi].ar?.camera = $0 } })) {
                Text(L("Program 카메라")).tag(UUID?.none)
                ForEach(engine.inputs.filter { !($0 is TitleInput) }, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden().frame(minWidth: 150, maxWidth: 200)
            Picker("", selection: Binding(get: { grp(gi).ar?.anchor ?? "above" }, set: { if desk.doc.groups.indices.contains(gi) { desk.doc.groups[gi].ar?.anchor = $0 } })) {
                Text(L("위")).tag("above")
                Text(L("아래")).tag("below")
                Text(L("왼쪽")).tag("left")
                Text(L("오른쪽")).tag("right")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
        }
        .font(.system(size: 11))
    }

    /// The NEXT data card's source: its rows, the current one green, the one on air red; click = show that row.
    @ViewBuilder private var dataRows: some View {
        if let at = nextCard, let r = desk.doc.groups[at.group].cards[at.card].row {
            let g = desk.doc.groups[at.group]
            let src = desk.source(group: at.group, engine)
            let onAirRow = desk.taken[g.overlay].flatMap { desk.find($0.card) }.flatMap { desk.doc.groups[$0.group].cards[$0.card].row }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(L("데이터 소스")).font(.system(size: 10, weight: .heavy)).foregroundColor(.secondary)
                    Text("⛁ \(g.data?.source ?? "")").font(.system(size: 11))
                    Button { desk.stepRow(-1, engine) } label: { Text("◀").frame(minWidth: 24, minHeight: 22) }.help(L("이전 행 (←)"))
                    Text(String(format: L("행 %d / %d"), r + 1, src?.rows.count ?? 0)).font(.system(size: 11, design: .monospaced))
                    Button { desk.stepRow(1, engine) } label: { Text("▶").frame(minWidth: 24, minHeight: 22) }.help(L("다음 행 (→)"))
                    Spacer()
                    Text(src.map { $0.status } ?? L("데이터 원본이 없습니다")).font(.system(size: 10))
                        .foregroundColor(src == nil ? .red : .secondary).lineLimit(1)
                }
                if let src {
                    let cols = Array(src.headers.prefix(5))
                    let lo = max(0, min(r - 3, src.rows.count - 8)), hi = min(src.rows.count, lo + 8)
                    ForEach(lo..<max(lo, hi), id: \.self) { i in
                        HStack(spacing: 8) {
                            Text("\(i + 1)").font(.system(size: 10, design: .monospaced)).frame(width: 30, alignment: .leading)
                            ForEach(cols.indices, id: \.self) { k in
                                let v = src.rows[i].indices.contains(k) ? src.rows[i][k] : ""
                                Text(v.isEmpty ? "—" : v).font(.system(size: 11)).lineLimit(1)
                                    .foregroundColor(v.isEmpty ? .orange : .primary).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 2).padding(.horizontal, 4)
                        .background(i == r ? Theme.preview.opacity(0.18) : .clear)
                        .overlay(Rectangle().fill(i == onAirRow ? Theme.program : i == r ? Theme.preview : .clear).frame(width: 3), alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { desk.setRow(i, engine) }
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
        }
    }

    // MARK: TAKE bar

    /// The NEXT card is on air and its text was edited: the edit waits for TAKE (or UPDATE), never goes live by itself.
    private var editPending: Bool {
        guard let at = nextCard else { return false }
        let c = desk.doc.groups[at.group].cards[at.card], eff = desk.effective(c, group: at.group, engine)
        return desk.isChanged(c, effective: eff, onAir: desk.isOnAir(c, effective: eff, group: at.group, engine), engine)
    }

    private var takeBar: some View {
        let pending = editPending
        return HStack(spacing: 10) {
            key("◀ PREV", sub: "↑", help: L("이전 카드 (↑)")) { desk.select(next: false) }
            VStack(alignment: .leading, spacing: 2) {
                Text(L("번호 + ↩")).font(.system(size: 9, weight: .semibold)).foregroundColor(.secondary)
                Text(desk.typedNumber.isEmpty ? (nextNumber.map(String.init) ?? "–") : desk.typedNumber + "_")
                    .font(.system(size: 24, weight: .bold, design: .monospaced)).foregroundColor(.orange)
            }
            .frame(width: 96, height: 56, alignment: .leading).padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35)))
            .help(L("숫자를 누르고 ↩: 그 번호의 카드를 NEXT로"))
            Button { desk.take(nil, engine) } label: {
                VStack(spacing: 2) {
                    Text(pending ? L("변경 적용 (TAKE)") : "TAKE").font(.system(size: pending ? 22 : 28, weight: .heavy)).lineLimit(1)
                    Text(fKeys ? "F1 · Space" : "Space").font(.system(size: 10, design: .monospaced)).opacity(0.8)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .replayKey(desk.next == nil ? ReplayKey.neutral : Theme.program, radius: 8)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange, lineWidth: pending ? 3 : 0))
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity).layoutPriority(1)
            .disabled(desk.next == nil)
            .help(pending ? L("방송 중인 카드의 글자를 바꿨습니다. TAKE로 다시 내보내면 적용됩니다 (UPDATE ⌘↩: 내리지 않고 글자만)")
                          : L("다음 카드를 방송에"))
            key("NEXT ▶", sub: fKeys ? "F3 · ↓" : "↓", help: L("다음 카드 (↓)")) { desk.select(next: true) }
            key("OUT", sub: fKeys ? "F2 · Esc" : "Esc", help: L("이 타이틀의 오버레이를 내립니다 · 두 번 = 바로 컷 · 모두 내리기 ⇧Esc")) { desk.out(nil, engine) }
            key("UPDATE", sub: "⌘↩", help: L("방송 중인 카드의 바꾼 글자만 바로 바꿉니다 (내리고 올리지 않음)")) { desk.update(engine) }
        }
        .padding(10)
    }

    private func key(_ title: String, sub: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.system(size: 14, weight: .bold))
                Text(sub).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
            }
            .foregroundColor(.white)
            .frame(width: 120, height: 56).replayKey(ReplayKey.neutral, radius: 6)
        }
        .buttonStyle(.plain).help(help)
    }

    /// Bindings by id, not by index: a section or card removed meanwhile (an input deleted, a sync) must not crash.
    /// The group at a row's index, or a blank one when that row is stale (3.0.1: a project with fewer
    /// titles was opened while SwiftUI still drew the old rows — reading groups[gi] crashed).
    private func grp(_ gi: Int) -> TitleDeskGroup {
        desk.doc.groups.indices.contains(gi) ? desk.doc.groups[gi] : TitleDeskGroup(title: UUID())
    }

    private func groupBinding(_ id: UUID) -> Binding<TitleDeskGroup> {
        Binding(get: { desk.doc.groups.first { $0.id == id } ?? TitleDeskGroup(title: UUID()) },
                set: { v in if let k = desk.doc.groups.firstIndex(where: { $0.id == id }) { desk.doc.groups[k] = v } })
    }

    private func cardBinding(_ id: UUID) -> Binding<TitleDeskCard> {
        Binding(get: { desk.find(id).map { desk.doc.groups[$0.group].cards[$0.card] } ?? TitleDeskCard(name: "", title: UUID()) },
                set: { v in
                    guard let at = desk.find(id) else { return }
                    let before = desk.doc
                    desk.doc.groups[at.group].cards[at.card] = v
                    // one undo step per card while typing (a new step after a 2 s pause or on another card)
                    if undoMark.begins(id) {
                        desk.registerUndo(before: before, name: L("카드 편집"), undo: undoManager) { [engine] in TitleDeskEngine.shared.sync(engine) }
                        refreshUndo()
                    }
                })
    }

    // MARK: export / import (.hmrundown)

    private func exportDesk() {
        guard let d = desk.saved(inputs: engine.inputs), let data = try? JSONEncoder().encode(d) else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = "Titles.hmrundown"
        p.allowedContentTypes = [.json]
        p.allowsOtherFileTypes = true
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { engine.lastMessage = error.localizedDescription }
    }

    private func importDesk() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json, .data]
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let data = try? Data(contentsOf: url), let d = try? JSONDecoder().decode(TitleDeskDoc.self, from: data) else {
            engine.lastMessage = L("H 타이틀 데스크: 파일을 읽지 못했습니다")
            return
        }
        undoable(L("가져오기")) {
            desk.load(d, inputs: engine.inputs)
            desk.sync(engine, force: true)   // sections found again by title name
        }
    }
}

/// Typing in a card: one undo step per card, a new one after a 2 s pause (not one per keystroke).
final class TitleDeskUndoMark {
    private var last: UUID?
    private var at = Date.distantPast
    func begins(_ id: UUID) -> Bool {
        defer { last = id; at = Date() }
        return last != id || Date().timeIntervalSince(at) > 2
    }
}

extension TitleDeskEngine {
    /// Undo back to `before` (and redo forward again): the whole desk document, one step. `resync` matches the
    /// restored desk to the inputs as they are now (a title input deleted meanwhile).
    func registerUndo(before: TitleDeskDoc, name: String, undo um: UndoManager?, resync: @escaping () -> Void) {
        guard let um, before != doc else { return }
        deskUndo = um
        um.registerUndo(withTarget: self) { d in
            let now = d.doc
            d.doc = before
            resync()
            d.registerUndo(before: now, name: name, undo: um, resync: resync)
        }
        um.setActionName(name)
    }
}

/// Gallery thumbnails: drawn once per change of the card's text or its title's design (a background queue, one at
/// a time), kept until the next change. Never per frame.
final class TitleDeskThumbs: ObservableObject {
    @Published private(set) var images: [UUID: CGImage] = [:]
    private var made: [UUID: TitleDocument] = [:]
    private let queue = DispatchQueue(label: "hongmix.titledesk.thumbs", qos: .utility)
    private let cache = TitleImageCache()   // used on `queue` only

    func request(_ id: UUID, _ doc: TitleDocument) {
        guard made[id] != doc else { return }
        made[id] = doc
        let cache = cache
        queue.async { [weak self] in
            let w = 384, h = 216
            guard let cg = Self.context(w, h) else { return }
            TitleRenderer.draw(doc, in: cg, width: CGFloat(w), height: CGFloat(h), anim: 1,
                               countdown: TitleInput.formatCountdown(doc.countdownSeconds), tickerTime: 0, images: cache)
            let img = cg.makeImage()
            DispatchQueue.main.async {
                guard let self, self.made[id] == doc else { return }   // a newer text is on its way
                self.images[id] = img
            }
        }
    }

    static func context(_ w: Int, _ h: Int) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
    }
}

/// Keys while the Title Desk is the front window (never while typing in a field: there the keys belong to the text,
/// Esc leaves the field). F1 TAKE · F2 OUT · F3 NEXT (option, on) · Space TAKE · Esc OUT (⇧Esc all out, twice = cut) ·
/// ↑/↓ previous / next card · ←/→ data row · digits + ↩ = card by number · ⌘↩ UPDATE.
private struct TitleDeskKeys: NSViewRepresentable {
    let engine: SwitcherEngine
    let fKeys: Bool

    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.engine = engine; v.fKeys = fKeys; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.engine = engine; v.fKeys = fKeys }

    final class KeyView: NSView {
        weak var engine: SwitcherEngine?
        var fKeys = true
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard let win = window else { return }
            // the window opens with no field focused, so Space is TAKE and not a space in a field
            DispatchQueue.main.async { [weak win] in win?.makeFirstResponder(nil) }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow, let e = self.engine else { return ev }
                if w.firstResponder is NSText {
                    if ev.keyCode == 53 { w.makeFirstResponder(nil); return nil }
                    return ev
                }
                let d = TitleDeskEngine.shared
                let mods = ev.modifierFlags.intersection([.command, .control, .option])
                if mods == .command, ev.keyCode == 36 || ev.keyCode == 76 { d.update(e); return nil }
                if !mods.isEmpty { return ev }
                if self.fKeys {
                    switch ev.keyCode {
                    case 122: d.take(nil, e); return nil     // F1
                    case 120: d.out(nil, e); return nil      // F2
                    case 99: d.select(next: true); return nil  // F3
                    default: break
                    }
                }
                if let ch = ev.charactersIgnoringModifiers, ch.count == 1, let n = ch.first, n.isASCII, n.isNumber {
                    if d.typedNumber.count < 4 { d.typedNumber.append(n) }
                    return nil
                }
                switch ev.keyCode {
                case 36, 76:   // Return: the typed number becomes NEXT
                    guard !d.typedNumber.isEmpty else { return ev }
                    if let id = Int(d.typedNumber).flatMap({ TitleDeskPlan.card(number: $0, in: d.doc) }) { d.next = id }
                    else { e.lastMessage = Lf("H 타이틀 데스크: %@번 카드가 없습니다", d.typedNumber) }
                    d.typedNumber = ""
                case 51: if d.typedNumber.isEmpty { return ev }; d.typedNumber.removeLast()
                case 49: d.take(nil, e)
                case 53:
                    if !d.typedNumber.isEmpty { d.typedNumber = "" }
                    else if ev.modifierFlags.contains(.shift) { d.allOut(e) } else { d.out(nil, e) }
                case 123: d.stepRow(-1, e)
                case 124: d.stepRow(1, e)
                case 126: d.select(next: false)
                case 125: d.select(next: true)
                default: return ev
                }
                return nil
            }
        }

        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}

/// Pick a design from HongMix's title library (built-in designs + ★ templates): a new title input, and so a new
/// section on the desk.
private struct TitleDeskLibrarySheet: View {
    let add: (TitleDocument, String) -> Void
    let cancel: () -> Void
    @ViewState private var pick: TitleDocument?
    @ViewState private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("라이브러리에서 새 타이틀")).font(.headline)
            TitleGallery(selection: $pick) { name = $0.displayName }
                .frame(minHeight: 380)
            HStack {
                Text(L("이름")).foregroundColor(.secondary)
                TextField(L("이름"), text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Spacer()
                Button(L("취소"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("추가")) { if let p = pick { add(p, name) } }
                    .keyboardShortcut(.defaultAction).disabled(pick == nil)
            }
            Text(L("새 타이틀 입력이 만들어지고 데스크에 그 칸이 생깁니다. 방송에는 TAKE로만 나갑니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(16)
        .frame(width: 760, height: 560)
    }
}

/// Link a title input's section to a Data Source: which column fills which field, and a card for every row.
private struct TitleDeskDataSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var group: TitleDeskGroup
    let groupIndex: Int
    let done: () -> Void

    var body: some View {
        let sources = engine.dataSources.sources
        let src = group.data.flatMap { d in engine.dataSources.source(named: d.source) }
        let title = engine.input(withID: group.title) as? TitleInput
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: L("%@: 데이터 연결"), group.titleName)).font(.headline)
            if sources.isEmpty {
                Text(L("데이터 원본이 없습니다. 먼저 Window › Data Sources에서 엑셀·CSV·Google Sheets를 추가하세요."))
                    .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Picker(L("데이터 원본"), selection: Binding(get: { group.data?.source ?? "" }, set: { n in
                    group.data = n.isEmpty ? nil : TitleDeskData(source: n, columns: group.data?.columns ?? [])
                })) {
                    Text(L("없음")).tag("")
                    ForEach(sources) { Text($0.config.name).tag($0.config.name) }
                }
                if let src, let title {
                    Text(L("어느 열이 어느 칸에 들어갈까요?")).font(.system(size: 11)).foregroundColor(.secondary)
                    ForEach(title.document.fields.filter { $0.kind == .text && $0.mode == .plain }) { f in
                        Picker(TitleFieldName.display(f.id), selection: Binding(
                            get: { group.data?.columns.first { $0.field == f.id }?.column ?? "" },
                            set: { col in
                                guard var d = group.data else { return }
                                d.columns.removeAll { $0.field == f.id }
                                if !col.isEmpty { d.columns.append(TitleDeskColumn(field: f.id, column: col)) }
                                group.data = d
                            })) {
                            Text(L("직접 입력")).tag("")
                            ForEach(src.headers, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    HStack {
                        Text(String(format: L("%d행 · %@"), src.rows.count, src.status)).font(.system(size: 11)).foregroundColor(.secondary)
                        Spacer()
                        Button(String(format: L("모든 행으로 카드 만들기 (%d)"), src.rows.count)) {
                            TitleDeskEngine.shared.addCardsFromData(group: groupIndex, engine)
                        }
                        .disabled(src.rows.isEmpty || (group.data?.columns.isEmpty ?? true))
                    }
                } else if group.data != nil {
                    Text(L("데이터를 읽는 중이거나 원본을 찾을 수 없습니다")).foregroundColor(.orange)
                }
            }
            HStack { Spacer(); Button(L("완료"), action: done).keyboardShortcut(.defaultAction) }
        }
        .padding(18)
        .frame(width: 460)
    }
}

/// 2.9.6: a title field's name in the Title Desk. The id stays the template's (vMix-compatible "Headline.Text");
/// in Korean the usual ones read in Korean, in English the template's own name.
enum TitleFieldName {
    private static let korean: [String: String] = [
        "Headline": "제목", "Description": "설명", "Label": "라벨", "Time": "시간", "Period": "피리어드",
        "Translation": "번역", "Ticker": "티커", "ScoreA": "점수 A", "ScoreB": "점수 B", "Clock": "시계",
        "Caption": "자막", "TeamA": "팀 A", "TeamB": "팀 B", "PlayerA": "선수 A", "PlayerB": "선수 B",
        "Name": "이름", "Country": "국가", "Level": "레벨", "Now": "지금", "Next1": "다음 1", "Next2": "다음 2",
        "NextLabel": "다음 라벨", "Blinds": "블라인드", "Chips": "칩", "ChipsLabel": "칩 라벨", "Pot": "팟"]
    static func display(_ id: String) -> String {
        let base = id.hasSuffix(".Text") ? String(id.dropLast(5)) : id
        guard AppLanguage.current == .ko else { return base }
        return korean[base] ?? base
    }
}
