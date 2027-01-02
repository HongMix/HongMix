import SwiftUI
import AVFoundation
import AppKit

/// Tools › Clip Studio: the recording file in a player with a timeline of the whole show, markers by category
/// (keys 1–9; an In / Out category begins and ends with the same key), clips with I / O, a list to filter, name, play
/// through and export them. The window is never on air; clips for Program go to a Video Cue input.
/// Keys: Space play / pause, ← → 1 s (⇧ 10 s), , . one frame, 1–9 marker (a clip after I), I in point, Esc clear, L live.
struct ClipStudioWindow: View {
    @Environment(SwitcherEngine.self) private var engine
    @ObservedObject private var cs = ClipStudio.shared
    @ObservedObject private var link = MacLink.shared
    @ObservedObject private var far = ClipLink.mirror
    @AppStorage("clipStudioPre") private var pre = 5.0
    @AppStorage("clipStudioPost") private var post = 5.0
    @AppStorage("clipStudioVertical") private var vertical = false
    @AppStorage("clipStudioCropX") private var cropX = 0.5
    @ViewState private var inPoint: Double? = nil
    @ViewState private var zoom = 0            // 0 = whole file, 1 = 10 min, 2 = 1 min
    @ViewState private var filter: String? = nil        // a category's name
    @ViewState private var selected: Set<UUID> = []
    @ViewState private var editKeys: Bool                 // a click on a category key changes it
    @ViewState private var draft: ClipCategory? = nil       // the category in the popover
    @ViewState private var askReset = false
    @ViewState private var asked: [ClipMarker]? = nil    // a 9:16 export waiting for its answer
    @ViewState private var itemOpen = false
    @ViewState private var itemName = ""
    @AppStorage("clipStudioItemOnAir") private var itemOnAir = true
    @AppStorage("clipStudioItemAway") private var itemAway = true      // only asked for another Mac's recording
    @AppStorage(ClipStudio.receiveKey) private var receive = false

    private var hw: Bool { AppLook.hardware }
    /// The open recording is the main Mac's and this window operates that Mac: items go there over the Mac link.
    private var linked: Bool { link.isRemote(.clips) && cs.away }

    init(editKeys: Bool = false) { _editKeys = ViewState(wrappedValue: editKeys) }      // true: for the snapshot

    var body: some View {
        VStack(spacing: 0) {
        MacLinkBar(tool: .clips, title: "Clip Studio")
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                header
                if link.isRemote(.clips), far.missing { folderBar }
                ZStack {
                    Color.black
                    ClipPlayerView(player: cs.player)
                    if vertical { VerticalFrame(x: cropX, size: cs.videoSize) }
                    if cs.url == nil {
                        Text(L("녹화 중인 파일이나 이전 녹화를 여세요."))
                            .foregroundColor(.secondary).font(.system(size: 13))
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(hw ? 5 : 0)
                .background { if hw { ClipWell(radius: 9) } }      // hardware look: the monitor sits in a bezel
                transport
                ClipTimeline(duration: cs.duration, time: cs.time, markers: cs.markers, inPoint: inPoint, zoom: zoom,
                             color: { Self.color(cs.labelled($0).color) }) { cs.seek($0) }
                    .frame(height: 46)
                categoryKeys
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(minWidth: 560)
            Divider()
            list.frame(width: 380).background(hw ? Color.black.opacity(0.22) : .clear)
        }
        }
        .frame(minWidth: 960, minHeight: 620)
        .background(BrushedMetal(base: Theme.window))
        .background(ClipKeys(handle: key))
        .toolWindow("clipstudio")
        .onAppear { cs.attach(engine) }
        .onDisappear { cs.detach() }
    }

    static func color(_ hex: String?) -> Color {
        guard let hex, hex.count == 6, let v = Int(hex, radix: 16) else { return .gray }
        return Color(red: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                if !cs.live.isEmpty {
                    Section(L("지금 녹화 중")) {
                        ForEach(cs.live, id: \.url) { r in Button("● \(r.name) — \(r.url.lastPathComponent)") { open(r.url) } }
                    }
                }
                if link.isRemote(.clips), !far.state.recordings.isEmpty {
                    Section(Lf("%@에서 녹화 중", link.mainName)) {
                        ForEach(far.state.recordings, id: \.file) { r in
                            Button("● \(r.name) — \(r.file)") { if let u = far.found[r.file] { open(u) } }.disabled(far.found[r.file] == nil)
                        }
                        Button(L("폴더 선택…")) { pickFolder() }
                    }
                }
                Button(L("녹화 파일 열기…")) { cs.openFile() }
            } label: {
                Text(cs.url?.lastPathComponent ?? L("파일 선택"))
            }
            .cueKey()
            .frame(maxWidth: 360, alignment: .leading)
            if cs.growing {
                if cs.behindLive < 4 {
                    Text("LIVE").font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.live, in: Capsule())
                } else {
                    Text(Lf("라이브보다 %@ 늦음", ClipMath.clock(cs.behindLive))).font(.system(size: 11, weight: .semibold)).foregroundColor(.orange)
                    Button(L("라이브로 (L)")) { cs.toLive() }.cueKey(Theme.live)
                }
            } else if cs.url != nil {
                Text(L("녹화 끝남")).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            if !link.isRemote(.clips) { receiveKey }
            Group {
                let icon = Image(systemName: cs.listen ? "headphones" : "speaker.slash")
                if hw {
                    Button { cs.listen.toggle() } label: { icon }.cueKey(cs.listen ? Theme.quickPlay : nil)
                        .accessibilityAddTraits(cs.listen ? .isSelected : [])
                } else {
                    Toggle(isOn: $cs.listen) { icon }.toggleStyle(.button)
                }
            }
                .help(L("헤드폰 출력으로 듣기 (Program이나 시스템 출력으로는 나가지 않습니다)"))
        }
    }

    /// The main Mac records in a folder this Mac can't see.
    private var folderBar: some View {
        HStack(spacing: 8) {
            Label(L("메인 맥의 녹화 폴더가 이 맥에 연결되어 있지 않습니다. 메인 맥에서 그 폴더를 파일 공유로 여세요."), systemImage: "externaldrive.badge.questionmark")
                .font(.system(size: 11, weight: .semibold)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(L("연결…")) { connectShare() }.cueKey().help(L("Finder로 메인 맥의 공유 폴더에 연결합니다"))
            Button(L("폴더 선택…")) { pickFolder() }.cueKey()
        }
    }
    private func connectShare() {
        guard let m = link.client.main, let h = LinkAddress.parse(m.last.isEmpty ? m.typed : m.last)?.host,
              let u = URL(string: "smb://" + (h.contains(":") ? "[\(h)]" : h)) else { return pickFolder() }
        NSWorkspace.shared.open(u)
    }
    private func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.directoryURL = URL(fileURLWithPath: "/Volumes")
        p.message = L("메인 맥이 녹화하는 공유 폴더를 고르세요.")
        p.begin { r in if r == .OK, let u = p.url { MainActor.assumeIsolated { far.use(folder: u) } } }
    }

    /// On for the Mac that records: items clipped on another Mac go into Video Cue here.
    private var receiveKey: some View {
        Group {
            let label = Label(L("다른 맥에서 받기"), systemImage: "tray.and.arrow.down")
            if hw {
                Button { receive.toggle() } label: { label }.cueKey(receive ? Theme.quickPlay : nil)
                    .accessibilityAddTraits(receive ? .isSelected : [])
            } else {
                Toggle(isOn: $receive) { label }.toggleStyle(.button)
            }
        }
        .fixedSize()
        .help(L("다른 맥의 Clip Studio에서 보낸 항목을 이 맥의 Video Cue로 받습니다. 녹화하는 맥에서 켜세요."))
    }

    /// Another Mac sent items but receiving is off here.
    private var waitingBar: some View {
        HStack(spacing: 8) {
            Label(Lf("다른 맥의 항목이 기다리는 중: %@", cs.waitingItems.joined(separator: ", ")), systemImage: "tray.full")
                .font(.system(size: 11, weight: .semibold)).foregroundColor(.orange).lineLimit(2)
            Spacer(minLength: 0)
            Button(L("지금 받기")) { receive = true }.cueKey(Theme.quickPlay)
        }
    }

    // MARK: transport

    private var transport: some View {
        HStack(spacing: 6) {
            Group {
                Button { cs.step(-10) } label: { Image(systemName: "gobackward.10") }
                Button { cs.step(-1 / cs.fps) } label: { Image(systemName: "backward.frame") }
                Button { cs.playPause() } label: { Image(systemName: cs.playing ? "pause.fill" : "play.fill").frame(width: 22) }
                    .clipKey(cs.playing ? Theme.quickPlay : nil)
                Button { cs.step(1 / cs.fps) } label: { Image(systemName: "forward.frame") }
                Button { cs.step(10) } label: { Image(systemName: "goforward.10") }
            }
            .clipKey()
            Text("\(ClipMath.clock(cs.time)) / \(ClipMath.clock(cs.duration))")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(hw ? BC.amber : .primary)
                .padding(.horizontal, hw ? 9 : 0).frame(minHeight: 24)
                .background { if hw { ClipWell(radius: 4) } }      // counter display
                .padding(.leading, 6)
            Spacer()
            if hw {
                KeyPicker(selection: $zoom, items: [(0, L("전체")), (1, L("10분")), (2, L("1분"))])
            } else {
                Picker("", selection: $zoom) {
                    Text(L("전체")).tag(0); Text(L("10분")).tag(1); Text(L("1분")).tag(2)
                }
                .pickerStyle(.segmented).frame(width: 170).labelsHidden()
            }
        }
        .disabled(cs.url == nil)
    }

    // MARK: category keys

    private var categoryKeys: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if editKeys {
                    Text(L("바꿀 분류를 클릭하세요.")).font(.system(size: 11)).foregroundColor(.secondary)
                    Spacer()
                    Button(L("기본값으로")) { askReset = true }.cueKey()
                        .confirmationDialog(L("분류를 기본값으로 되돌릴까요?"), isPresented: $askReset) {
                            Button(L("기본값으로"), role: .destructive) { filter = nil; cs.resetCategories() }
                        } message: { Text(L("마커는 이름과 색 그대로 남습니다.")) }
                    Button(L("완료")) { editKeys = false }.cueKey(Theme.quickPlay)
                } else {
                    Group {
                        Button(inPoint == nil ? L("I · 클립 시작") : Lf("I · 시작 %@", ClipMath.clock(inPoint ?? 0))) { inPoint = cs.time }
                            .cueKey(inPoint == nil ? nil : Theme.quickPlay)
                        if inPoint != nil { Button(L("취소")) { inPoint = nil }.cueKey() }
                        Text(inPoint == nil ? L("숫자 키 = 지금 위치에 마커") : L("숫자 키 = 시작부터 지금까지 클립"))
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .disabled(cs.url == nil)
                    Spacer()
                    Button { editKeys = true } label: { Label(L("분류 편집"), systemImage: "pencil") }.cueKey()
                        .help(L("분류 추가, 이름과 색 바꾸기, 삭제"))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(Array(cs.categories.enumerated()), id: \.element.id) { i, c in categoryKey(i, c) }
                if editKeys && cs.categories.count < ClipCategories.max {
                    let isNew = draft.map { d in !cs.categories.contains { $0.id == d.id } } ?? false
                    Button { draft = newCategory() } label: {
                        Label(L("분류 추가"), systemImage: "plus")
                            .frame(maxWidth: .infinity).frame(height: hw ? 32 : 26)
                            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [4])) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(get: { isNew }, set: { if !$0 { draft = nil } })) { categoryEditor(new: true) }
                }
            }
        }
    }

    private func categoryKey(_ i: Int, _ c: ClipCategory) -> some View {
        let open = c.range && cs.markers.contains { $0.isOpen && $0.category == c.id }
        let tint = Self.color(c.color)
        return Button { if editKeys { draft = c } else { mark(c) } } label: {
            HStack(spacing: 6) {
                if i < 9 { Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .monospaced)) }
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(c.name).lineLimit(1)
                Spacer(minLength: 0)
                if editKeys { Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary) }
                else if open { Text(L("끝?")).font(.system(size: 10, weight: .heavy)) }
                else if c.range { Image(systemName: "arrow.left.and.right").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary) }
            }
            .padding(.horizontal, 8).frame(height: hw ? 32 : 26)
            .overlay(alignment: .bottom) {             // hardware look: the category's lamp along the key
                if hw { Capsule().fill(tint).frame(height: 2.5).padding(.horizontal, 7).padding(.bottom, 3) }
            }
            .replayKey(hw ? HWLook.key : Color.white.opacity(0.07), radius: 5)
            .overlay { if open { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(tint, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .disabled(cs.url == nil && !editKeys)
        .help(editKeys ? L("이 분류 바꾸기") : c.range ? L("한 번 = 시작, 다시 한 번 = 끝 (우클릭으로 바꾸기)") : L("지금 위치에 마커 (우클릭: 시작/끝 방식, 이름)"))
        .contextMenu {
            Toggle(L("시작과 끝 표시 (두 번 누르기)"), isOn: Binding(get: { c.range }, set: { v in var n = c; n.range = v; cs.saveCategory(n) }))
            Button(L("이름과 색 바꾸기…")) { draft = c }
            Button(L("삭제")) { remove(c) }.disabled(cs.categories.count < 2)
        }
        .popover(isPresented: Binding(get: { draft?.id == c.id }, set: { if !$0, draft?.id == c.id { draft = nil } })) { categoryEditor(new: false) }
    }

    /// Name, colour and begin / end of a new or existing category.
    func categoryEditor(new: Bool) -> some View {
        let d = Binding(get: { draft ?? newCategory() }, set: { draft = $0 })
        let c = d.wrappedValue
        return VStack(alignment: .leading, spacing: 10) {
            TextField(L("분류 이름"), text: d.name).textFieldStyle(.roundedBorder).onSubmit { save(c) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                ForEach(Array(ClipCategories.colors.enumerated()), id: \.element) { i, hex in
                    Button { draft?.color = hex } label: {
                        Circle().fill(Self.color(hex)).frame(width: 20, height: 20)
                            .padding(3).overlay { if c.color == hex { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(L("색")) \(i + 1)").accessibilityAddTraits(c.color == hex ? .isSelected : [])
                }
            }
            Toggle(L("시작과 끝 표시 (두 번 누르기)"), isOn: d.range)
            HStack {
                if !new {
                    Button(L("삭제"), role: .destructive) { remove(c) }.disabled(cs.categories.count < 2)
                        .help(L("이미 넣은 마커는 이름과 색 그대로 남습니다"))
                }
                Spacer()
                Button(L("취소")) { draft = nil }
                Button(new ? L("추가") : L("확인")) { save(c) }.disabled(c.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12).frame(width: 260)
    }

    private func newCategory() -> ClipCategory {
        let used = Set(cs.categories.map(\.color))
        return ClipCategory(id: Int.random(in: 1_000...999_999_999), name: "",
                            color: ClipCategories.colors.first { !used.contains($0) } ?? ClipCategories.colors[0])
    }

    private func save(_ c: ClipCategory) {
        var c = c
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.name.isEmpty else { return }
        filter = nil; draft = nil
        cs.saveCategory(c)
    }

    private func remove(_ c: ClipCategory) {
        filter = nil; draft = nil
        cs.deleteCategory(c.id)
    }

    private func mark(_ c: ClipCategory) {
        cs.addMarker(c, inPoint: inPoint)
        inPoint = nil
    }

    private func open(_ u: URL) { inPoint = nil; selected = []; cs.open(u) }

    // MARK: list

    private var shown: [ClipMarker] { cs.markers.filter { filter == nil || cs.labelled($0).label == filter } }

    /// What the list's actions work on: the ticked markers, else everything the filter shows.
    private var chosen: [ClipMarker] {
        let picked = shown.filter { selected.contains($0.id) }
        return picked.isEmpty ? shown : picked
    }
    private var chosenName: String {
        if shown.contains(where: { selected.contains($0.id) }) { return L("선택한 클립") }
        return filter ?? L("전체")
    }

    /// Play the chosen markers one after another here, or hand them to the director.
    private var playBar: some View {
        let n = chosen.filter { !$0.isOpen }.count
        return HStack(spacing: 8) {
            if cs.sequence.isEmpty {
                Button { cs.playSequence(chosen, pre: pre, post: post) } label: {
                    Label(Lf("이어서 재생 (%@)", "\(n)"), systemImage: "play.fill")
                }
                .cueKey()
                .help(L("보이는 마커(또는 선택한 마커)를 이 창에서 차례로 재생합니다"))
                .disabled(n == 0)
            } else {
                Button { cs.stopSequence() } label: {
                    Label("\(cs.sequenceIndex + 1) / \(cs.sequence.count)", systemImage: "stop.fill")
                }
                .cueKey(Theme.quickPlay)
                .help(L("이어서 재생 멈추기"))
            }
            Button {
                itemName = chosenName; itemOpen = true
            } label: {
                Label(cs.sending ? L("보내는 중…") : Lf("항목으로… (%@)", "\(n)"), systemImage: "play.rectangle.on.rectangle")
            }
            .cueKey()
            .help(L("이 클립들을 Video Cue 입력 'Clip Studio'의 항목으로 만들거나 기존 항목에 추가합니다. 메모도 함께 갑니다."))
            .disabled(n == 0 || cs.sending)
            .popover(isPresented: Binding(get: { itemOpen }, set: { itemOpen = $0 }), arrowEdge: .bottom) { itemPopover }
            Spacer(minLength: 0)
        }
    }

    /// A new item with a name, or one more clip for an item made earlier.
    var itemPopover: some View {
        let linked = linked, away = cs.away && itemAway && !linked
        let items = away || linked ? [] : cs.airItems()
        return VStack(alignment: .leading, spacing: 10) {
            if cs.away && !linked {
                Picker(L("보낼 곳"), selection: $itemAway) {
                    Text(L("녹화하는 맥")).tag(true)
                    Text(L("이 맥")).tag(false)
                }
                .pickerStyle(.radioGroup).font(.system(size: 11))
            }
            Text(L("새 항목")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
            HStack {
                TextField(L("이름"), text: $itemName).textFieldStyle(.roundedBorder).onSubmit { send(nil, itemName) }
                Button(L("만들기")) { send(nil, itemName) }.cueKey(Theme.quickPlay)
            }
            Picker(L("시작"), selection: $itemOnAir) {
                Text(L("Program에 올리면")).tag(true)
                Text(L("운영자가 GO")).tag(false)
            }
            .pickerStyle(.radioGroup).font(.system(size: 11))
            if away {
                Text(L("그 맥에 같은 이름의 항목이 있으면 거기에 추가됩니다. 그 맥의 Clip Studio에서 '다른 맥에서 받기'가 켜져 있어야 합니다."))
                    .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if linked {
                Text(link.trouble(.clips) ?? Lf("%@의 Video Cue로 보냅니다. 같은 이름의 항목이 있으면 거기에 추가됩니다.", link.mainName))
                    .font(.system(size: 10)).foregroundColor(link.live(.clips) ? .secondary : .orange).fixedSize(horizontal: false, vertical: true)
                if !far.state.items.isEmpty {
                    Divider()
                    Text(L("기존 항목에 추가")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(far.state.items.enumerated().reversed()), id: \.offset) { _, n in
                                Button { send(nil, n) } label: { Label(n, systemImage: "plus").lineLimit(1) }.cueKey()
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                }
            } else if link.isRemote(.clips) {
                Text(L("이 파일은 이 맥에 있어서 항목도 이 맥에 만들어집니다."))
                    .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !items.isEmpty {
                Divider()
                Text(L("기존 항목에 추가")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items.reversed()) { g in     // the newest first
                            Button { send(g.id, g.name) } label: { Label(g.name, systemImage: "plus").lineLimit(1) }.cueKey()
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
        }
        .padding(12).frame(width: 300)
    }

    private func send(_ group: UUID?, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        cs.sendToItem(chosen, name: n.isEmpty ? chosenName : n, group: group, startOnAir: itemOnAir,
                      away: linked || (cs.away && itemAway), pre: pre, post: post)
        itemOpen = false; selected = []
    }

    private var list: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    chip(nil, L("전체"), cs.markers.count)
                    // the list's order, then the names only the markers have (removed here, or another Mac's)
                    let ms = cs.markers.map(cs.labelled), order = cs.categories.map(\.name)
                    let groups = Dictionary(grouping: ms) { $0.label ?? "" }
                    let names = groups.keys.sorted { (order.firstIndex(of: $0) ?? order.count, $0) < (order.firstIndex(of: $1) ?? order.count, $1) }
                    ForEach(names, id: \.self) { n in chip(n, n, groups[n]?.count ?? 0, groups[n]?.first?.color) }
                }.padding(8)
            }
            if !receive && !cs.waitingItems.isEmpty { waitingBar.padding(.horizontal, 8).padding(.bottom, 8) }
            playBar.padding(.horizontal, 8).padding(.bottom, 8)
            Divider()
            if cs.markers.isEmpty {
                Text(L("아직 마커가 없습니다. 숫자 키 1–9나 Stream Deck(ClipMarker)으로 표시하세요."))
                    .font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center).padding(24)
                Spacer()
            } else {
                List {
                    ForEach(shown) { m in row(m) }
                }
                .listStyle(.plain)
                .scrollContentBackground(hw ? .hidden : .automatic)
            }
            Divider()
            exportBar.padding(10)
                .alert(L("방송 중에 9:16으로 내보낼까요?"), isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } })) {
                    Button(L("내보내기")) { if let a = asked { cs.export(a, pre: pre, post: post, vertical: true, cropX: cropX) } }
                    Button(L("취소"), role: .cancel) {}
                } message: { Text(askText) }
        }
    }

    private func chip(_ cat: String?, _ title: String, _ n: Int, _ color: String? = nil) -> some View {
        Button { filter = cat; selected = [] } label: {
            HStack(spacing: 4) {
                if color != nil { Circle().fill(Self.color(color)).frame(width: 7, height: 7) }
                Text("\(title) \(n)").font(.system(size: 11, weight: filter == cat ? .bold : .regular))
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .replayKey(hw ? (filter == cat ? Theme.quickPlay : HWLook.key) : Color.white.opacity(filter == cat ? 0.16 : 0.05), radius: hw ? 4 : 11)
        }
        .buttonStyle(.plain)
    }

    private func row(_ m: ClipMarker) -> some View {
        let idx = cs.markers.firstIndex { $0.id == m.id }, look = cs.labelled(m)
        return HStack(spacing: 6) {
            Toggle("", isOn: Binding(get: { selected.contains(m.id) },
                                     set: { if $0 { selected.insert(m.id) } else { selected.remove(m.id) } })).labelsHidden()
            Circle().fill(Self.color(look.color)).frame(width: 9, height: 9)
            Button {
                cs.seek(m.time)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.isRange ? "\(ClipMath.clock(m.time))–\(ClipMath.clock(m.end ?? m.time))" : ClipMath.clock(m.time) + (m.isOpen ? "–…" : ""))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(cs.playingMarker == m.id ? BC.amber : m.isOpen ? .orange : .primary)
                    Text(look.label ?? "").lineLimit(1).font(.system(size: 10)).foregroundColor(.secondary)
                }
                .frame(width: 110, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(L("여기로 이동"))
            if let idx {
                TextField(L("메모"), text: Binding(get: { cs.markers.indices.contains(idx) ? cs.markers[idx].note : "" },
                                                 set: { v in if let k = cs.markers.firstIndex(where: { $0.id == m.id }) { cs.markers[k].note = v } }))
                    .textFieldStyle(.roundedBorder).font(.system(size: 11))
            }
            if let s = cs.exportStatus[m.id] { Text(s).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1) }
            Button { export([m]) } label: { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless).help(L("이 클립 내보내기")).disabled(m.isOpen)
            Button { cs.markers.removeAll { $0.id == m.id }; selected.remove(m.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help(L("마커 삭제"))
        }
    }

    private var exportBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Stepper(Lf("앞 %@초", "\(Int(pre))"), value: $pre, in: 0...60)
                Stepper(Lf("뒤 %@초", "\(Int(post))"), value: $post, in: 0...60)
            }
            .font(.system(size: 11))
            HStack(spacing: 8) {
                if hw {
                    KeyPicker(selection: $vertical, items: [(false, L("녹화 그대로")), (true, "9:16")])
                } else {
                    Picker("", selection: $vertical) {
                        Text(L("녹화 그대로")).tag(false); Text("9:16").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                }
                if vertical {
                    ReplaySlider(value: $cropX, range: 0...1).help(L("9:16 틀의 가로 위치"))
                }
            }
            HStack(spacing: 8) {
                let picked = shown.filter { selected.contains($0.id) && !$0.isOpen }, all = shown.filter { !$0.isOpen }
                Button(picked.isEmpty ? Lf("보이는 것 모두 내보내기 (%@)", "\(all.count)") : Lf("선택한 것 내보내기 (%@)", "\(picked.count)")) {
                    export(picked.isEmpty ? all : picked)
                }
                .cueKey(Theme.quickPlay)
                .disabled(all.isEmpty)
                Menu(L("편집용 마커")) {
                    Button("Final Cut Pro (FCPXML)") { cs.exportEditMarkers(premiere: false) }
                    Button("Premiere Pro / DaVinci Resolve (XML)") { cs.exportEditMarkers(premiere: true) }
                }
                .cueKey()
                .disabled(cs.markers.isEmpty)
                .fixedSize()
                Spacer()
                Button { cs.revealExports() } label: { Image(systemName: "folder") }.cueKey().help(L("클립 폴더 보기"))
                    .disabled(cs.url == nil)
            }
            if cs.exportsPending {
                Button(L("내보내기 취소")) { cs.cancelExports() }.cueKey()
            }
            if !cs.message.isEmpty || cs.saveFailed {
                Text(cs.saveFailed ? L("마커 파일을 저장할 수 없습니다 (읽기 전용 위치?).") : cs.message)
                    .font(.system(size: 11)).foregroundColor(cs.saveFailed ? .orange : .secondary).lineLimit(2)
            }
            Text(L("내보낸 클립은 녹화 옆 Clips 폴더에 저장됩니다. '녹화 그대로'는 다시 인코딩하지 않아 빠르고 가볍습니다."))
                .font(.system(size: 10)).foregroundColor(.secondary)
        }
    }

    /// A 9:16 export encodes: while something is live it is asked about first.
    private func export(_ ms: [ClipMarker]) {
        if vertical && cs.onAir { asked = ms } else { cs.export(ms, pre: pre, post: post, vertical: vertical, cropX: cropX) }
    }

    private var askText: String {
        let t = L("9:16 내보내기는 이 맥의 인코더를 씁니다. 지금 스트림·녹화·리플레이가 돌고 있어 프레임이 빠질 수 있습니다.")
        return cs.exportLoad.map { t + "\n" + Lf("지금 인코더 예상 사용량: %@", EncodeLoadMeter.percent($0)) } ?? t
    }

    // MARK: keys

    private func key(_ e: NSEvent) -> Bool {
        guard cs.url != nil else { return false }
        if e.isARepeat, ClipMath.oncePerPress(keyCode: e.keyCode, e.charactersIgnoringModifiers) { return true }
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 49: cs.playPause()
        case 123: cs.step(shift ? -10 : -1)
        case 124: cs.step(shift ? 10 : 1)
        case 53: inPoint = nil
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "i": inPoint = cs.time
            case "l": cs.toLive()
            case ",": cs.step(-1 / cs.fps)
            case ".": cs.step(1 / cs.fps)
            case let c? where Int(c).map({ (1...9).contains($0) }) == true:
                if cs.categories.indices.contains(Int(c)! - 1) { mark(cs.categories[Int(c)! - 1]) }
            default: return false
            }
        }
        return true
    }
}

/// Hardware look: a recessed dark well (monitor bezel, counter display, timeline groove).
private struct ClipWell: View {
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.black.opacity(0.72))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.black.opacity(0.8), .white.opacity(0.14)], startPoint: .top, endPoint: .bottom)))
    }
}

private extension View {
    /// Transport key: raised in the hardware look, else the bordered system button as before.
    @ViewBuilder func clipKey(_ fill: Color? = nil) -> some View {
        if AppLook.hardware { cueKey(fill) } else { buttonStyle(.bordered) }
    }
}

/// The player's picture (an AVPlayerLayer, aspect-fit).
private struct ClipPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = AVPlayerLayer(player: player)
        l.videoGravity = .resizeAspect
        l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = l
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// The 9:16 frame on the picture: outside it dimmed.
private struct VerticalFrame: View {
    let x: Double
    let size: CGSize
    var body: some View {
        GeometryReader { g in
            let crop = ClipMath.verticalCrop(width: size.width, height: size.height, x: x)
            let s = g.size.width / max(1, size.width)
            let left = crop.origin * s, w = crop.width * s
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.55).frame(width: left)
                Color.black.opacity(0.55).frame(width: max(0, g.size.width - left - w)).offset(x: left + w)
                Rectangle().stroke(Color.white.opacity(0.9), lineWidth: 1.5).frame(width: w).offset(x: left)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The timeline: markers (ticks, clips as bars), the I point, the play head. Click / drag to move.
/// Zoomed (10 min / 1 min) it shows that much around the play head.
private struct ClipTimeline: View {
    let duration: Double
    let time: Double
    let markers: [ClipMarker]
    let inPoint: Double?
    let zoom: Int
    let color: (ClipMarker) -> Color
    let seek: (Double) -> Void

    private var window: ClosedRange<Double> {
        let span = [duration, 600, 60][min(2, max(0, zoom))]
        guard span < duration, duration > 0 else { return 0...max(duration, 1) }
        let lo = min(max(0, time - span / 2), duration - span)
        return lo...(lo + span)
    }

    var body: some View {
        GeometryReader { g in
            let w = window, W = g.size.width, H = g.size.height
            let x = { (t: Double) in (t - w.lowerBound) / max(0.001, w.upperBound - w.lowerBound) * W }
            ZStack(alignment: .topLeading) {
                if AppLook.hardware { ClipWell(radius: 4) } else { RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.06)) }
                if time > w.lowerBound {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(width: max(0, min(W, x(time))))
                }
                ForEach(markers) { m in
                    if m.isRange, let e = m.end, e > w.lowerBound, m.time < w.upperBound {
                        Rectangle().fill(color(m).opacity(0.45))
                            .frame(width: max(2, x(min(e, w.upperBound)) - max(0, x(m.time))), height: H * 0.45)
                            .offset(x: max(0, x(m.time)), y: H * 0.3)
                    } else if w.contains(m.time) {
                        Rectangle().fill(color(m)).frame(width: 2, height: H * 0.7).offset(x: x(m.time) - 1, y: H * 0.15)
                    }
                }
                if let i = inPoint, w.contains(i) {
                    Rectangle().fill(Color.white.opacity(0.18)).frame(width: max(1, abs(x(time) - x(i))), height: H)
                        .offset(x: min(x(i), x(time)))
                }
                if w.contains(time) {
                    Rectangle().fill(Color.white).frame(width: 2, height: H).offset(x: x(time) - 1)
                    if AppLook.hardware {       // silver cap on the play head, like the faders
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.68)], startPoint: .top, endPoint: .bottom))
                            .frame(width: 12, height: 9).offset(x: max(0, min(W - 12, x(time) - 6)))
                    }
                }
                HStack {
                    Text(ClipMath.clock(w.lowerBound)); Spacer(); Text(ClipMath.clock(w.upperBound))
                }
                .font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary)
                .padding(.horizontal, 4).offset(y: H - 12)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard duration > 0 else { return }
                seek(w.lowerBound + Double(min(max(0, v.location.x), W) / W) * (w.upperBound - w.lowerBound))
            })
        }
    }
}

/// Clip Studio's own plain keys while its window is key (not while typing in a field). They are listed in
/// ShortcutManager.windowKeys, so user shortcuts never fire here (a "1" can't cut input 1 to Program from this window).
private struct ClipKeys: NSViewRepresentable {
    let handle: (NSEvent) -> Bool
    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.handle = handle; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.handle = handle }

    final class KeyView: NSView {
        var handle: ((NSEvent) -> Bool)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow else { return ev }
                if w.firstResponder is NSText { return ev }
                if !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty { return ev }
                return self.handle?(ev) == true ? nil : ev
            }
        }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}
