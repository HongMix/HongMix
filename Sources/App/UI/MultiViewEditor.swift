import SwiftUI
import AppKit

extension SwitcherEngine {
    /// Output source for MultiView k (the first stays `.multiview`, so old sessions and the API keep working).
    func multiViewSource(_ k: Int) -> BusSource { k == 0 ? .multiview : .multiviewID(multiViews[k].id) }
    var multiViewSources: [BusSource] { multiViews.indices.map(multiViewSource) }

    /// Display name of a MultiView source (nil for other sources).
    func multiViewName(_ src: BusSource) -> String? {
        switch src {
        case .multiview: return multiViews.first?.name
        case .multiviewID(let id): return (multiViews.first { $0.id == id } ?? multiViews.first)?.name
        default: return nil
        }
    }
}

/// Window "MultiView": make several MultiViews, pick a layout and what each cell shows,
/// and send one straight to a monitor.
struct MultiViewEditor: View {
    @ObservedObject private var displayOutput = FullscreenOutput.shared   // display output state (not via engine refresh)
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var map = DisplayMap.shared
    @ViewState private var selected: UUID? = nil

    init(select: UUID? = nil) { _selected = ViewState(wrappedValue: select) }

    private var index: Int {
        if let s = selected, let k = engine.multiViews.firstIndex(where: { $0.id == s }) { return k }
        return 0
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 210)
            Divider()
            editor(index).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 600)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : .clear))   // hardware look, as the other tool windows
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding<UUID?>(get: { engine.multiViews[index].id }, set: { selected = $0 })) {
                ForEach(Array(engine.multiViews.enumerated()), id: \.element.id) { k, mv in
                    HStack(spacing: 8) {
                        LayoutThumb(layout: mv.layout).frame(width: 32, height: 18)
                        Text(mv.name).lineLimit(1)
                    }
                    .tag(mv.id)
                    .contextMenu {
                        Button(L("복제")) { duplicate(k) }
                        Button(L("삭제"), role: .destructive) { delete(k) }.disabled(!canDelete(k))
                    }
                }
            }
            .scrollContentBackground(AppLook.hardware ? .hidden : .automatic)
            Divider()
            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }
                    .help(L("새 MultiView"))
                Button { duplicate(index) } label: { Image(systemName: "plus.square.on.square") }
                    .help(L("복제"))
                Button { delete(index) } label: { Image(systemName: "minus") }
                    .disabled(!canDelete(index))
                    .help(index == 0 ? L("첫 번째 MultiView는 삭제할 수 없습니다")
                          : (canDelete(index) ? L("삭제") : L("출력에서 사용 중 — 먼저 출력의 소스를 바꾸세요")))
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .background(AppLook.hardware ? Color.black.opacity(0.22) : Color.clear)   // a darker well for the list
    }

    private func add() {
        let mv = MultiViewConfig(name: "MultiView \(engine.multiViews.count + 1)")
        engine.multiViews.append(mv)
        selected = mv.id
    }

    private func duplicate(_ k: Int) {
        var mv = engine.multiViews[k]
        mv.id = UUID()
        mv.name += " " + L("복사본")
        engine.multiViews.insert(mv, at: k + 1)
        selected = mv.id
    }

    /// The first one is the plain `.multiview` source; one that an output shows can't go (it would switch
    /// that output to another MultiView without warning).
    private func canDelete(_ k: Int) -> Bool {
        guard k > 0, engine.multiViews.indices.contains(k) else { return false }
        let src = engine.multiViewSource(k)
        let fs = FullscreenOutput.shared
        return !engine.busSources.contains(src)
            && !(fs.isShowing && fs.source == src)
            && !map.assignments.values.contains { $0.on && $0.source == src }
            && !OutputWindows.shared.items.contains { $0.on && $0.source == src }
    }

    private func delete(_ k: Int) {
        guard canDelete(k) else { return }
        engine.multiViews.remove(at: k)
        selected = engine.multiViews[min(k, engine.multiViews.count - 1)].id
    }

    // MARK: Editor

    private func binding(_ k: Int) -> Binding<MultiViewConfig> {
        Binding(get: { engine.multiViews.indices.contains(k) ? engine.multiViews[k] : .standard() },
                set: { if engine.multiViews.indices.contains(k) { engine.multiViews[k] = $0 } })
    }

    @ViewBuilder private func labelOptions(_ mv: Binding<MultiViewConfig>) -> some View {
        Picker("", selection: mv.labelsBelow) {
            Text(L("화면 안")).tag(false)
            Text(L("화면 아래")).tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help(L("화면 아래: 이름이 화면 밖 띠에 표시되고, 화면은 조금 작아져 사이에 여백이 생깁니다"))
        Picker("", selection: mv.centerLabels) {
            Text(L("왼쪽 아래")).tag(false)
            Text(L("가운데 아래")).tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .disabled(mv.wrappedValue.labelsBelow)
        .help(L("화면 안 이름표의 자리: 왼쪽 아래(기본) 또는 가운데 아래"))
        Picker("", selection: mv.simpleLabels) {
            Text(L("입력 이름 포함")).tag(false)
            Text("PREVIEW · PROGRAM").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help(L("자동 이름: 'PREVIEW 카메라 이름' · 'OUTPUT' 또는 간단히 'PREVIEW' · 'PROGRAM'. 칸마다 직접 쓴 이름이 우선합니다"))
    }

    @ViewBuilder private func editor(_ k: Int) -> some View {
        let mv = binding(k)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField(L("이름"), text: mv.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Toggle(L("이름 표시"), isOn: mv.showLabels)
                Toggle(L("탤리 테두리 (빨강 = 방송 · 초록 = 미리보기)"), isOn: mv.showTally)
                Spacer()
            }
            // name options on their own row (where the names go, which automatic names); 2.8.10: two lines when
            // the window is too narrow (English labels pushed the whole editor past the right edge)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { labelOptions(mv) }
                VStack(alignment: .leading, spacing: 6) { labelOptions(mv) }
            }
            .disabled(!mv.wrappedValue.showLabels)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("기본 레이아웃")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                // 2.9.6: wraps to a second row when the ME 2 layout makes it wider than the window
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 84), spacing: 8)], alignment: .leading, spacing: 6) {
                    ForEach(MultiViewLayoutKind.available(me2: engine.me2 != nil, current: mv.wrappedValue.layout)) { l in
                        Button { mv.wrappedValue.setLayout(l) } label: {
                            VStack(spacing: 4) {
                                LayoutThumb(layout: l, highlight: mv.wrappedValue.layout == l)
                                    .frame(width: 72, height: 40.5)
                                Text(l.title).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
                                    .frame(width: 84, height: 24, alignment: .top)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(l.title)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("칸마다 보여줄 화면 (칸을 클릭해서 선택)")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    Button(L("기본값으로")) {
                        var v = mv.wrappedValue
                        v.resetCells()     // 2.8.7: scopes and edge meters go too
                        mv.wrappedValue = v
                    }
                    .cueKey()
                    .fixedSize()            // 2.8.10: never clipped (the English title is long)
                    .help(L("Preview · Output을 큰 칸에, 나머지 칸은 입력 순서대로"))
                }
                CellCanvas(config: mv)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
            }

            HStack(spacing: 10) {
                Text(L("화면에 보내기")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                let src = engine.multiViewSource(k)
                // like Display ⚙ › Monitor outputs: not the switcher's screen, not the one the display output uses
                let fs = FullscreenOutput.shared
                let screens = NSScreen.screens.enumerated().filter {
                    $0.element != FullscreenOutput.switcherWindow?.screen && !(fs.isShowing && $0.element == fs.currentScreen)
                }
                if screens.isEmpty {
                    Text(L("스위처 외에 연결된 모니터가 없습니다")).font(.caption).foregroundColor(.secondary)
                }
                ForEach(screens, id: \.offset) { (n, s) in
                    let on = map.assignment(for: s).map { $0.on && $0.source == src } ?? false
                    Button {
                        let now = map.assignment(for: s)
                        if on {
                            ShowLock.run(L("디스플레이 출력 끄기")) { if map.assignment(for: s)?.source == src { map.set(source: nil, for: s) } }
                        } else {
                            DelaySourceConfirm.pick(map.displayName(s), running: now?.on ?? false, from: now?.source ?? .program, to: src, engine: engine) {
                                map.set(source: src, for: s)
                            }
                        }
                    } label: {
                        Label("\(n + 1): \(DisplayMap.shared.displayName(s))", systemImage: on ? "checkmark.rectangle.fill" : "rectangle")
                    }
                    .cueKey(on ? Theme.accent : nil)
                    .help(on ? L("이 모니터에서 끄기") : L("이 MultiView를 이 모니터에 전체화면으로"))
                }
                Spacer()
            }
            if engine.multiViewDivider > 1 {
                Label(Lf("렌더 부하 때문에 MultiView가 %@ fps로 돌고 있습니다 — 라이브 출력은 전체 프레임 유지",
                         CanvasFormat.rateLabel(engine.format.fps / Double(engine.multiViewDivider))),
                      systemImage: "speedometer")
                    .font(.caption).foregroundColor(.orange)
            }
            Text(L("출력 2–4(외부 출력 · NDI · 녹화)와 디스플레이 출력 ⚙에서도 이 MultiView를 고를 수 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(16)
    }
}

/// Small schematic of a layout (large cells tinted).
struct LayoutThumb: View {
    let layout: MultiViewLayoutKind
    var highlight = false

    var body: some View {
        GeometryReader { g in
            let rects = layout.rects(width: g.size.width, height: g.size.height)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.black.opacity(0.6))
                ForEach(rects.indices, id: \.self) { i in
                    let r = rects[i]
                    Rectangle()
                        .fill(i < layout.bigCount ? Color.accentColor.opacity(0.55) : Color.white.opacity(0.18))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.8), lineWidth: 1))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(highlight ? Color.white : Color.white.opacity(0.15),
                                                          lineWidth: highlight ? 2 : 1))
    }
}

/// The layout at full size; each cell is a menu to choose what it shows.
private struct CellCanvas: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var config: MultiViewConfig
    @ViewState private var editing: Int? = nil
    var menuOnly: Int? = nil        // test hook: draw only this cell's popover content (offscreen snapshot)

    var body: some View {
        if let m = menuOnly { cellMenu(m) } else { canvas }
    }

    private var canvas: some View {
        GeometryReader { g in
            let rects = config.layout.rects(width: g.size.width, height: g.size.height)
            let names = cellNames()
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.black)
                ForEach(rects.indices, id: \.self) { i in
                    let r = rects[i]
                    cell(i, title: names[i])
                        .frame(width: r.width - 4, height: r.height - 4)
                        .offset(x: r.minX + 2, y: r.minY + 2)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    /// Label per cell, resolving "Auto" cells to the input they will show.
    private func cellNames() -> [String] {
        let targets = config.cellTargets(inputIDs: engine.inputs.map(\.id))
        return targets.indices.map { k in
            if let sp = config.special(k) { return config.customLabel(k) ?? specialName(sp) }
            let isAuto = config.slot(k) == .auto
            switch targets[k] {
            case .preview: return config.customLabel(k) ?? "PREVIEW"
            case .program: return config.customLabel(k) ?? (config.simpleLabels ? "PROGRAM" : "OUTPUT")
            case .talent: return config.customLabel(k) ?? "TALENT"
            case .me2: return config.customLabel(k) ?? "ME 2 PGM"
            case .me2Preview: return config.customLabel(k) ?? "ME 2 PVW"
            case .empty, .auto: return isAuto ? L("자동 (입력 없음)") : L("비어 있음")
            case .input(let id):
                guard let i = engine.input(withID: id) else { return L("입력 (없음)") }
                if let own = config.customLabel(k) { return own }
                return (isAuto ? L("자동") + " · " : "") + "\(engine.number(of: i)). \(i.name)"
            }
        }
    }

    private func specialName(_ sp: MultiViewSpecial) -> String {
        if sp.kind == .replay { return MultiViewSpecial.replayName(sp.target) }
        guard sp.kind == .scope else { return L("오디오 미터") }
        return scopeTitle(sp.scope) + " · " + targetTitle(sp.target)
    }
    private func scopeTitle(_ s: MultiViewSpecial.Scope) -> String {
        switch s {
        case .waveform: L("웨이브폼")
        case .parade: L("RGB 퍼레이드")
        case .vector: L("벡터스코프")
        case .histogram: L("히스토그램")
        }
    }
    private func targetTitle(_ t: String) -> String {
        switch t {
        case "program": return "Program"
        case "preview": return "Preview"
        default:
            guard let i = UUID(uuidString: t).flatMap({ engine.input(withID: $0) }) else { return L("입력 (없음)") }
            return "\(engine.number(of: i)). \(i.name)"
        }
    }

    private func color(_ s: MultiViewSlot) -> Color {
        switch s {
        case .preview: return Theme.preview.opacity(0.55)
        case .program: return Theme.program.opacity(0.55)
        case .empty: return Color.white.opacity(0.04)
        case .auto: return Color.white.opacity(0.10)
        case .input: return Color.white.opacity(0.20)
        case .talent: return Color.purple.opacity(0.45)
        case .me2: return Theme.program.opacity(0.35)
        case .me2Preview: return Theme.preview.opacity(0.35)
        }
    }

    private func set(_ i: Int, _ s: MultiViewSlot, special: MultiViewSpecial? = nil) {
        var v = config
        var slots = v.resolvedSlots
        slots[i] = special == nil ? s : .empty     // a scope / meter cell is empty to an older HongMix
        v.slots = slots
        v.setSpecial(special, at: i)
        if special != nil { v.meterCells.removeAll { $0 == i } }
        config = v
    }

    private func cell(_ i: Int, title: String) -> some View {
        let s = config.slot(i)
        let sp = config.special(i)
        return ZStack {
            if sp != nil { Color.teal.opacity(0.4) } else { color(s) }
            VStack(spacing: 2) {
                Text("\(i + 1)").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.5))
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                    .lineLimit(3).truncationMode(.middle)   // 2.9.6: the end of a long file name stays (U12)
                    .multilineTextAlignment(.center).padding(.horizontal, 4)
                    .help(title)
                    .strikethrough(!config.labelShown(i), color: .white.opacity(0.6))
                    .opacity(config.labelShown(i) ? 1 : 0.5)
            }
        }
        .overlay(Rectangle().stroke(editing == i ? Color.white : Color.white.opacity(0.25), lineWidth: editing == i ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if config.showLabels && !config.labelShown(i) {
                Image(systemName: "tag.slash").font(.system(size: 9)).foregroundColor(.white.opacity(0.7)).padding(4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = i }
        .contextMenu {
            Button(config.labelShown(i) || !config.showLabels ? L("이름표 숨기기") : L("이름표 보이기")) {
                var v = config; v.toggleLabel(i); config = v
            }
            .disabled(!config.showLabels)
        }
        .popover(isPresented: Binding(get: { editing == i }, set: { if !$0 && editing == i { editing = nil } }),
                 arrowEdge: .bottom) {
            cellMenu(i)
        }
        .help(L("이 칸에 보여줄 화면 선택"))
    }

    /// What a cell's popover shows (also rendered offscreen by the "cellpopup" snapshot)
    @ViewBuilder func cellMenu(_ i: Int) -> some View {
        let s = config.slot(i)
        let sp = config.special(i)
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("이름표")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                TextField(L("이름표"), text: labelBinding(i), prompt: Text(L("자동 — 입력하면 바뀝니다")))
                    .textFieldStyle(.roundedBorder)
                    .help(L("이 칸에 표시할 이름 (비우면 자동)"))
                Divider().padding(.vertical, 3)
                Text(L("보여줄 화면")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                choice(L("자동 (입력 순서대로)"), i, .auto)
                choice("Preview", i, .preview)
                choice("Program", i, .program)
                choice("Talent Display", i, .talent)
                if engine.me2 != nil || config.slot(i) == .me2 { choice("ME 2 Program", i, .me2) }
                if engine.me2 != nil || config.slot(i) == .me2Preview { choice("ME 2 Preview", i, .me2Preview) }
                Divider().padding(.vertical, 3)
                Text(L("스코프 · 오디오")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                ForEach(MultiViewSpecial.Scope.allCases, id: \.self) { sc in
                    specialChoice(scopeTitle(sc), i, MultiViewSpecial(kind: .scope, scope: sc,
                                                                      target: sp?.kind == .scope ? sp!.target : "program"))
                }
                if let cur = config.special(i), cur.kind == .scope {
                    Picker(L("볼 화면"), selection: Binding(get: { cur.target }, set: { t in
                        var v = config; var n = cur; n.target = t; v.setSpecial(n, at: i); config = v
                    })) {
                        Text("Program").tag("program")
                        Text("Preview").tag("preview")
                        ForEach(engine.inputs) { inp in Text("\(engine.number(of: inp)). \(inp.name)").tag(inp.id.uuidString) }
                    }
                    .padding(.leading, 22)
                    .help(L("스코프가 볼 화면"))
                }
                specialChoice(L("오디오 미터 (Master·버스·입력)"), i, MultiViewSpecial(kind: .audio))
                Divider().padding(.vertical, 3)
                Text(L("리플레이")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                ForEach(MultiViewSpecial.replayTargets, id: \.self) { t in specialChoice(MultiViewSpecial.replayName(t), i, MultiViewSpecial(kind: .replay, target: t)) }
                if sp == nil, s != .empty, s != .talent {
                    Toggle(L("칸 오른쪽에 오디오 미터"), isOn: Binding(get: { config.meterShown(i) }, set: { _ in
                        var v = config; v.toggleMeter(i); config = v
                    }))
                    .toggleStyle(.checkbox).padding(.vertical, 3).padding(.horizontal, 4)
                    .help(L("이 칸 소리의 레벨을 오른쪽 가장자리에 표시 (Program·Preview 칸은 Master·Preview 입력)"))
                }
                Divider().padding(.vertical, 3)
                ForEach(engine.inputs) { inp in
                    choice("\(engine.number(of: inp)). \(inp.name)", i, .input(inp.id))
                }
                Divider().padding(.vertical, 3)
                choice(L("비우기"), i, .empty)
            }
            .padding(8)
        }
        .frame(width: 260)
        .frame(maxHeight: 420)
    }

    private func labelBinding(_ i: Int) -> Binding<String> {
        Binding(get: { config.labels.indices.contains(i) ? config.labels[i] : "" },
                set: { config.setLabel($0, at: i) })
    }

    private func specialChoice(_ title: String, _ i: Int, _ sp: MultiViewSpecial) -> some View {
        let cur = config.special(i)
        let on = cur?.kind == sp.kind && (sp.kind == .audio || (sp.kind == .replay ? cur?.target == sp.target : cur?.scope == sp.scope))
        return Button {
            set(i, .empty, special: sp)
            if sp.kind != .scope { editing = nil }   // a scope keeps the popover open to pick what it looks at
        } label: {
            HStack {
                Image(systemName: "checkmark").opacity(on ? 1 : 0)
                Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3).padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }

    private func choice(_ title: String, _ i: Int, _ s: MultiViewSlot) -> some View {
        Button {
            set(i, s)
            editing = nil
        } label: {
            HStack {
                Image(systemName: "checkmark").opacity(config.slot(i) == s && config.special(i) == nil ? 1 : 0)
                Text(title).lineLimit(1)
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3).padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }
}

/// Test hook (SnapshotView "cellpopup"): a MultiView cell's popover, drawn offscreen (no window, no focus taken)
struct MultiViewCellMenuSnapshot: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var config = MultiViewConfig(name: "MultiView 1")
    let cell: Int
    var body: some View { CellCanvas(config: $config, menuOnly: cell) }
}
