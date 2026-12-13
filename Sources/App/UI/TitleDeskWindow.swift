import SwiftUI
import AppKit

/// Title Desk: every kind of title on one screen as groups of cards (names, standings, programme…). Click a card to
/// set it as NEXT (PREVIEW shows it over the live Program), TAKE puts it on its group's overlay. Text typed here
/// stays in the card until TAKE (TitleDeskEngine).
struct TitleDeskWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var desk = TitleDeskEngine.shared
    @ViewState private var preview: CGImage?
    @ViewState private var previewContent: CGRect?       // the visible part of the staged title (0…1 of its frame)
    @ViewState private var arPeople: [CGRect] = []       // AR: what the finder sees in the camera
    @ViewState private var arOther: [CGRect] = []
    @ViewState private var arBusy = false
    @ViewState private var arCamera: UUID?
    @ViewState private var linking: UUID?   // the group whose data link sheet is open
    @ViewState private var fromLibrary: UUID?   // the group whose "new title from the library" sheet is open
    /// Redraws on-air marks: the engine's overlays aren't observable, so on every key in / out / cut (switchEvents)
    /// and once a second for the slow things (countdown, data rows, text changed elsewhere).
    @ViewState private var tick = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let arTimer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private let images = TitleImageCache()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                groups.frame(minWidth: 420)
                Divider()
                VStack(spacing: 10) {
                    monitors
                    editor
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(minWidth: 520)
            }
            Divider()
            takeBar
        }
        .frame(minWidth: 1100, minHeight: 700)
        .background(TitleDeskKeys(engine: engine))
        .onReceive(timer) { _ in tick &+= 1 }
        .onReceive(engine.switchEvents.receive(on: DispatchQueue.main)) { tick &+= 1 }
        .onReceive(arTimer) { _ in if nextCard.map({ desk.doc.groups[$0.group].cards[$0.card].ar != nil }) == true { findAR() } }
        .onChange(of: desk.next) { desk.arPick = nil; arPeople = []; arOther = []; drawPreview() }
        .onChange(of: desk.doc) { drawPreview() }
        .onAppear { drawPreview() }
        .sheet(isPresented: Binding(get: { linking != nil }, set: { if !$0 { linking = nil } })) {
            if let id = linking, let k = desk.doc.groups.firstIndex(where: { $0.id == id }) {
                TitleDeskDataSheet(group: $desk.doc.groups[k], groupIndex: k) { linking = nil }
            }
        }
        .sheet(isPresented: Binding(get: { fromLibrary != nil }, set: { if !$0 { fromLibrary = nil } })) {
            if let id = fromLibrary, let k = desk.doc.groups.firstIndex(where: { $0.id == id }) {
                TitleDeskLibrarySheet(groupName: desk.doc.groups[k].name) { design, name in
                    desk.addTitle(design, name: name, group: k, engine)
                    fromLibrary = nil
                } cancel: { fromLibrary = nil }
            }
        }
    }

    // MARK: header: what is on air on the desk's overlays

    private var header: some View {
        HStack(spacing: 10) {
            Text("TITLE DESK").font(.system(size: 13, weight: .heavy))
            Spacer()
            ForEach(Array(Set(desk.doc.groups.map(\.overlay))).sorted(), id: \.self) { o in
                let ch = desk.channel(o, engine)
                let name = ch.on ? (engine.input(withID: ch.input)?.name ?? "") : L("비어 있음")
                Text("OV \(o)  \(name)")
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(ch.on ? Theme.program : Color.gray.opacity(0.3)))
                    .foregroundColor(.white)
            }
            Menu {
                Button(L("내보내기…")) { exportDesk() }
                Button(L("가져오기…")) { importDesk() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // MARK: groups of cards

    private var groups: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach($desk.doc.groups) { $g in group($g) }
                    Button { desk.doc.groups.append(TitleDeskGroup(name: L("새 그룹"), overlay: desk.doc.groups.last?.overlay ?? 1)) } label: {
                        Label(L("그룹 추가"), systemImage: "plus").frame(width: 180, height: 44)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(10)
                // a scroll view centres content smaller than itself: pin the groups to the top left
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
        }
    }

    private func group(_ g: Binding<TitleDeskGroup>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("", text: g.name).textFieldStyle(.plain).font(.system(size: 12, weight: .bold))
                Picker("", selection: g.overlay) {
                    ForEach(1...SwitcherEngine.overlayCount, id: \.self) { Text("OV \($0)").tag($0) }
                }
                .labelsHidden().fixedSize()
                .help(L("이 그룹의 타이틀이 나가는 오버레이. 같은 오버레이의 그룹끼리는 새 TAKE가 이전 타이틀을 바꿉니다"))
                Menu {
                    Button(L("라이브러리에서 새 타이틀…")) { fromLibrary = g.wrappedValue.id }
                    Divider()
                    let titles = engine.inputs.compactMap { $0 as? TitleInput }
                    if titles.isEmpty { Text(L("타이틀 입력이 없습니다 (입력 추가 › 타이틀)")) }
                    ForEach(titles, id: \.id) { t in
                        Button(t.name) {
                            if let k = desk.doc.groups.firstIndex(where: { $0.id == g.wrappedValue.id }) { desk.addCard(group: k, title: t) }
                        }
                    }
                    Divider()
                    Button(g.wrappedValue.data == nil ? L("데이터 연결…") : L("데이터 연결 바꾸기…")) { linking = g.wrappedValue.id }
                    Toggle(L("켜기/끄기 버튼 (점수판·로고)"), isOn: g.toggle)
                    Divider()
                    Button(L("그룹 삭제"), role: .destructive) { desk.doc.groups.removeAll { $0.id == g.wrappedValue.id } }
                } label: { Image(systemName: "plus.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("카드 추가: 타이틀을 고르면 지금 글자로 카드가 만들어집니다"))
            }
            if let d = g.wrappedValue.data {
                Text("⛁ \(d.source)").font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }
            ForEach(g.wrappedValue.cards) { c in card(c, group: g.wrappedValue.id) }
            if g.wrappedValue.cards.isEmpty {
                Text(L("＋ 로 카드를 추가하세요")).font(.system(size: 11)).foregroundColor(.secondary).padding(.vertical, 6)
            }
        }
        .padding(8)
        .frame(width: 200, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
    }

    private func card(_ c: TitleDeskCard, group: UUID) -> some View {
        let gi = desk.doc.groups.firstIndex { $0.id == group } ?? 0
        let eff = desk.effective(c, group: gi, engine), shown = eff.values   // the data row, resolved once
        let onAir = desk.isOnAir(c, effective: eff, group: gi, engine)
        let missing = engine.input(withID: c.title) == nil
        let empty = !desk.emptyFields(c, group: gi, engine).isEmpty
        let isNext = desk.next == c.id
        // on air, but edited since: TAKE again puts the new text on air
        let changed = onAir && (engine.input(withID: c.title) as? TitleInput).map {
            !TitleDeskPlan.isOnAir(eff, channel: TitleDeskChannel(input: $0.id, on: true), current: TitleDeskEngine.texts($0))
        } ?? false
        return HStack(spacing: 6) {
            Rectangle().fill(onAir ? Theme.program : .clear).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name.isEmpty ? L("(이름 없음)") : c.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(missing ? L("타이틀 입력 없음") : subtitle(shown, title: c.title))
                    .font(.system(size: 10)).foregroundColor(missing ? .red : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if desk.doc.groups[gi].toggle {
                Button { desk.toggle(c.id, engine) } label: {
                    Text(onAir ? L("켜짐") : L("꺼짐")).font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                        .frame(width: 44, height: 22)
                        .background(RoundedRectangle(cornerRadius: 4).fill(onAir ? Theme.program : Color.gray.opacity(0.35)))
                }
                .buttonStyle(.plain).help(L("눌러서 켜고 끕니다"))
            }
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    if onAir, let h = desk.holdUntil[desk.doc.groups[gi].overlay], h.card == c.id {
                        Text("\(max(0, Int(h.until.timeIntervalSinceNow.rounded(.up)))) s")
                            .font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(Theme.program)
                    }
                    if changed {
                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                            .help(L("방송 중인 글자와 다릅니다. TAKE를 누르면 새 글자가 나갑니다"))
                    }
                    if c.ar != nil { Text("AR").font(.system(size: 9, weight: .heavy)).foregroundColor(.yellow) }
                    if isNext { Text("NEXT").font(.system(size: 9, weight: .heavy)).foregroundColor(Theme.preview) }
                }
                if let r = c.row {
                    Text(String(format: L("행 %d"), r + 1)).font(.system(size: 9, weight: .semibold))
                        .foregroundColor(empty ? .orange : .secondary)
                        .help(empty ? L("데이터에 빈 칸이 있습니다") : L("데이터 행"))
                }
            }
        }
        .padding(.vertical, 5).padding(.trailing, 6)
        .fixedSize(horizontal: false, vertical: true)   // the on-air bar would stretch the card to the whole column
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(onAir ? 0.12 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(isNext ? Theme.preview : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { desk.next = c.id; desk.take(c.id, engine) }
        .onTapGesture { desk.next = c.id }
        .contextMenu {
            Button(L("복제")) { duplicate(c, group: group) }
            if c.row != nil {
                Button(L("데이터 없이 (지금 글자로 고정)")) {
                    if let k = desk.doc.groups.firstIndex(where: { $0.id == group }), let i = desk.doc.groups[k].cards.firstIndex(where: { $0.id == c.id }) {
                        desk.doc.groups[k].cards[i] = { var f = desk.effective(c, group: k, engine); f.row = nil; f.typed = []; return f }()
                    }
                }
            }
            Button(L("삭제"), role: .destructive) {
                if let k = desk.doc.groups.firstIndex(where: { $0.id == group }) { desk.doc.groups[k].cards.removeAll { $0.id == c.id } }
            }
        }
    }

    /// The card's first text in the title's own field order (the name, not "Description").
    private func subtitle(_ values: [String: String], title: UUID) -> String {
        let order = (engine.input(withID: title) as? TitleInput)?.document.fields.map(\.id) ?? values.keys.sorted()
        return order.lazy.compactMap { values[$0] }.first { !$0.isEmpty } ?? ""
    }

    private func duplicate(_ c: TitleDeskCard, group: UUID) {
        guard let k = desk.doc.groups.firstIndex(where: { $0.id == group }),
              let i = desk.doc.groups[k].cards.firstIndex(where: { $0.id == c.id }) else { return }
        var copy = c
        copy.id = UUID()
        desk.doc.groups[k].cards.insert(copy, at: i + 1)
        desk.next = copy.id
    }

    // MARK: PREVIEW (next card's text over the live Program) | PROGRAM

    private var monitors: some View {
        HStack(spacing: 10) {
            if let card = nextCardValue, card.ar != nil, let cam = desk.arCamera(card, engine) {
                monitor(String(format: L("PREVIEW · AR · %@ (따라갈 대상을 클릭)"), cam.name), color: Theme.preview) { arPreview(card, cam) }
            } else {
                monitor(L("PREVIEW (다음)"), color: Theme.preview) {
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

    /// AR card: the camera with what HongMix recognises; the target (clicked, else the biggest person) in green
    /// with the title already where it will follow.
    private func arPreview(_ card: TitleDeskCard, _ cam: InputSource) -> some View {
        let target = TitleDeskPlan.arTarget(picked: desk.arPick, people: arPeople, other: arOther)
        let ar = card.ar ?? TitleDeskAR()
        var shift = CGVector.zero
        if let target, let c = previewContent, let t = nextTitle {
            let a = t.airAdjust
            let shown = ARPlace.shown(c, zoomX: CGFloat(a.zoom * a.zoomX), zoomY: CGFloat(a.zoom * a.zoomY),
                                      panX: CGFloat(a.panX), panY: CGFloat(a.panY))
            shift = ARPlace.shift(content: shown, box: target, anchor: ARAnchor(rawValue: ar.anchor) ?? .above, gap: CGFloat(ar.gap))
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
                        desk.arPick = ARPick.at(p, in: arPeople + arOther)
                    })
            }
            if target != nil { stagedTitle(shift: shift) }
            if arPeople.isEmpty && arOther.isEmpty {
                Text(L("찾는 중… (아무도 없으면 TAKE하지 않습니다)")).font(.system(size: 11, weight: .semibold))
                    .padding(6).background(Color.black.opacity(0.6)).allowsHitTesting(false)
            }
        }
    }

    /// AR: twice a second, recognise people / subjects in the NEXT card's camera (Vision off the main thread).
    private func findAR() {
        guard !arBusy, let card = nextCardValue, card.ar != nil, let cam = desk.arCamera(card, engine) else { return }
        // another camera (a cut with "Program camera") or no picture: the old boxes would point at nothing
        if cam.id != arCamera { arCamera = cam.id; arPeople = []; arOther = []; desk.arPick = nil }
        guard cam.video.age < 0.5, let pb = cam.video.latest() else { arPeople = []; arOther = []; return }
        arBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let f = ARFinder.find(pb)
            DispatchQueue.main.async {
                if arCamera == cam.id { arPeople = f.people; arOther = f.other }
                arBusy = false
            }
        }
    }

    private var nextCardValue: TitleDeskCard? { nextCard.map { desk.doc.groups[$0.group].cards[$0.card] } }

    private func monitor(_ label: String, color: Color, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10, weight: .heavy)).foregroundColor(color).lineLimit(1).truncationMode(.middle)
            content().aspectRatio(16 / 9, contentMode: .fit).clipped()
                .overlay(Rectangle().stroke(color, lineWidth: 2))
        }
    }

    private var nextCard: (group: Int, card: Int)? { desk.next.flatMap { desk.find($0) } }
    private var nextTitle: TitleInput? {
        nextCard.flatMap { engine.input(withID: desk.doc.groups[$0.group].cards[$0.card].title) as? TitleInput }
    }

    /// The NEXT card drawn off-screen with its own text (the title input itself is not touched).
    private func drawPreview() {
        guard let at = nextCard, let t = nextTitle else { preview = nil; return }
        var doc = t.document
        let values = desk.effective(desk.doc.groups[at.group].cards[at.card], group: at.group, engine).values
        for i in doc.fields.indices { if let v = values[doc.fields[i].id] { doc.fields[i].text = v } }
        let images = images, want = desk.next
        DispatchQueue.global(qos: .userInitiated).async {
            let w = 960, h = 540
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return }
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
            let card = $desk.doc.groups[at.group].cards[at.card]
            let g = desk.doc.groups[at.group]
            let linked = Set((g.data?.columns ?? []).map(\.field))
            let shown = desk.effective(card.wrappedValue, group: at.group, engine).values
            let empty = Set(desk.emptyFields(card.wrappedValue, group: at.group, engine))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("편집")).font(.system(size: 10, weight: .heavy)).foregroundColor(.secondary)
                    TextField(L("카드 이름"), text: card.name).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    Spacer()
                    if desk.isOnAir(card.wrappedValue, group: at.group, engine) {
                        Text(L("방송 중: 바꾼 글자는 다음 TAKE에 나갑니다")).font(.system(size: 10)).foregroundColor(Theme.program)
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
                    Toggle("AR", isOn: Binding(get: { card.wrappedValue.ar != nil }, set: { on in
                        card.wrappedValue.ar = on ? TitleDeskAR() : nil
                        if on { card.wrappedValue.outOnCut = true }
                    }))
                    .fixedSize().help(L("TAKE 하면 타이틀이 카메라 속 사람·말·차를 따라갑니다"))
                    Spacer()
                }
                .font(.system(size: 11))
                if card.wrappedValue.ar != nil {   // own line: next to the other options it got squeezed into letters
                    HStack(spacing: 10) {
                        Text("AR").font(.system(size: 10, weight: .heavy)).foregroundColor(.yellow)
                        Picker("", selection: Binding(get: { card.wrappedValue.ar?.camera }, set: { card.wrappedValue.ar?.camera = $0 })) {
                            Text(L("Program 카메라")).tag(UUID?.none)
                            ForEach(engine.inputs.filter { !($0 is TitleInput) && $0.id != card.wrappedValue.title }, id: \.id) {
                                Text($0.name).tag(Optional($0.id))
                            }
                        }
                        .labelsHidden().frame(minWidth: 150, maxWidth: 200)
                        Picker("", selection: Binding(get: { card.wrappedValue.ar?.anchor ?? "above" }, set: { card.wrappedValue.ar?.anchor = $0 })) {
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
                if let r = card.wrappedValue.row {
                    let src = desk.source(group: at.group, engine)
                    HStack(spacing: 6) {
                        Text("⛁ \(g.data?.source ?? "")").font(.system(size: 11)).foregroundColor(.secondary)
                        Button("◀") { desk.stepRow(-1, engine) }.help(L("이전 행 (←)"))
                        Text(String(format: L("행 %d / %d"), r + 1, src?.rows.count ?? 0)).font(.system(size: 11, design: .monospaced))
                        Button("▶") { desk.stepRow(1, engine) }.help(L("다음 행 (→)"))
                        Spacer()
                        Text(src.map { $0.status } ?? L("데이터 원본이 없습니다")).font(.system(size: 10))
                            .foregroundColor(src == nil ? .red : .secondary).lineLimit(1)
                    }
                }
                if let t = nextTitle {
                    ForEach(t.document.fields.filter { $0.kind == .text && $0.mode == .plain }) { f in
                        let fromData = card.wrappedValue.row != nil && linked.contains(f.id)
                        HStack {
                            Text(f.id.replacingOccurrences(of: ".Text", with: "")).font(.system(size: 11))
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
        } else {
            Text(L("카드를 클릭하면 여기서 글자를 고칩니다. 바꾼 글자는 TAKE를 눌러야 방송에 나갑니다."))
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    // MARK: TAKE bar

    private var takeBar: some View {
        HStack(spacing: 10) {
            key("◀ PREV", help: L("이전 카드 (↑)")) { desk.select(next: false) }
            Button { desk.take(nil, engine) } label: {
                Text("TAKE").font(.system(size: 28, weight: .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .replayKey(desk.next == nil ? ReplayKey.neutral : Theme.program, radius: 8)
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity).layoutPriority(1)
            .disabled(desk.next == nil)
            .help(L("다음 카드를 방송에 (스페이스)"))
            key("OUT", help: L("이 그룹의 오버레이를 내립니다 (Esc) · 모두 내리기 ⇧Esc")) { desk.out(nil, engine) }
            key("NEXT ▶", help: L("다음 카드 (↓)")) { desk.select(next: true) }
        }
        .padding(10)
    }

    private func key(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                .frame(width: 130, height: 56).replayKey(ReplayKey.neutral, radius: 6)
        }
        .buttonStyle(.plain).help(help)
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
            engine.lastMessage = L("Title Desk: 파일을 읽지 못했습니다")
            return
        }
        desk.load(d, inputs: engine.inputs)
    }
}

/// Space = TAKE, Esc = OUT (⇧Esc all out), ↑/↓ = previous / next card, ←/→ = previous / next data row. Not while typing in a field: there the
/// keys belong to the text (Esc leaves the field).
private struct TitleDeskKeys: NSViewRepresentable {
    let engine: SwitcherEngine

    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.engine = engine; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.engine = engine }

    final class KeyView: NSView {
        weak var engine: SwitcherEngine?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard let win = window else { return }
            // the window opens with no field focused, so Space is TAKE and not a space in a group name
            DispatchQueue.main.async { [weak win] in win?.makeFirstResponder(nil) }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow, let e = self.engine else { return ev }
                if w.firstResponder is NSText {
                    if ev.keyCode == 53 { w.makeFirstResponder(nil); return nil }
                    return ev
                }
                if !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty { return ev }
                let d = TitleDeskEngine.shared
                switch ev.keyCode {
                case 49: d.take(nil, e)
                case 53: if ev.modifierFlags.contains(.shift) { d.allOut(e) } else { d.out(nil, e) }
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

/// Link a group to a Data Source: which column fills which title field, and make a card for every row.
/// Pick a design from HongMix's title library (built-in designs + ★ templates): a new title input and a card for it.
private struct TitleDeskLibrarySheet: View {
    let groupName: String
    let add: (TitleDocument, String) -> Void
    let cancel: () -> Void
    @ViewState private var pick: TitleDocument?
    @ViewState private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Lf("새 타이틀 → %@", groupName)).font(.headline)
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
            Text(L("새 타이틀 입력이 만들어지고 이 그룹에 카드가 생깁니다. 방송에는 TAKE로만 나갑니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(16)
        .frame(width: 760, height: 560)
    }
}

private struct TitleDeskDataSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var group: TitleDeskGroup
    let groupIndex: Int
    let done: () -> Void
    @ViewState private var titleID: UUID?

    var body: some View {
        let sources = engine.dataSources.sources
        let titles = engine.inputs.compactMap { $0 as? TitleInput }
        let src = group.data.flatMap { d in engine.dataSources.source(named: d.source) }
        let title = titles.first { $0.id == (titleID ?? group.cards.first?.title) } ?? titles.first
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: L("%@: 데이터 연결"), group.name)).font(.headline)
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
                Picker(L("타이틀"), selection: Binding(get: { title?.id }, set: { titleID = $0 })) {
                    ForEach(titles, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                }
                if let src, let title {
                    Text(L("어느 열이 어느 칸에 들어갈까요?")).font(.system(size: 11)).foregroundColor(.secondary)
                    ForEach(title.document.fields.filter { $0.kind == .text && $0.mode == .plain }) { f in
                        Picker(f.id.replacingOccurrences(of: ".Text", with: ""), selection: Binding(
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
                            TitleDeskEngine.shared.addCardsFromData(group: groupIndex, title: title, engine)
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
