import SwiftUI
import AppKit

/// Tally colours of the ME 2 window (fixed, broadcast style, whatever the skin): red = on air on ME 1,
/// orange = ME 2 Program, green = ME 2 Preview.
enum ME2Colors {
    static let me1 = Theme.live
    static let program = Color(red: 0.92, green: 0.20, blue: 0.20)
    static let me2Air = Theme.brand
    static let preview = Color(red: 0.19, green: 0.78, blue: 0.33)
}

/// Window "ME 2" (Tools › ME 2, ⌥⌘2), the approved v2 layout: ME 2 Program large (red), ME 2 Preview (green) and a
/// small ME 1 Program on the right, input cells below (click = ME 2 Preview, double-click = straight to ME 2
/// Program), then ME 2 CUT · AUTO · Overlay 1–4 · FTB. While ME 2 is off it shows the 3 setup steps instead.
struct ME2Window: View {
    @Environment(SwitcherEngine.self) var engine
    /// Width the monitors really use: the rows above and below share their edges.
    @ViewState private var blockWidth: CGFloat? = nil

    var body: some View {
        Group {
            if let p = engine.me2 {
                VStack(spacing: 8) {
                    ME2Header(panel: p).frame(maxWidth: blockWidth)
                    ME2Monitors(panel: p)
                    ME2InputCells(panel: p).frame(maxWidth: blockWidth)
                    ME2Keys(panel: p).frame(maxWidth: blockWidth)
                }
                .padding(10)
                .onPreferenceChange(ME2BlockWidth.self) { w in if abs(w - (blockWidth ?? 0)) > 0.5 { blockWidth = w } }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("ME 2가 꺼져 있습니다.")).font(.title3.bold())
                        Text(L("ME 2는 자체 Program·Preview·오버레이·FTB를 가진 두 번째 스위처입니다 (예: 홀 화면과 방송을 따로). 꺼 두면 렌더·CPU·GPU 부하가 0이고, 켜기 전까지 ME 2 명령은 무시됩니다."))
                            .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        ME2SetupSteps()
                    }
                    .padding(20)
                    .frame(maxWidth: 820, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        .background(Color(white: 0.08))
    }
}

/// Name, Follow ME 1 / Own, audio bus, and ME 2 off (asks first when something uses ME 2).
private struct ME2Header: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel
    @ViewState private var name = ""

    var body: some View {
        HStack(spacing: 10) {
            TextField("ME 2", text: $name)
                .textFieldStyle(.roundedBorder).frame(width: 120)
                .onAppear { name = panel.name }
                .onChange(of: panel.name) { _, n in name = n }
                .onSubmit { engine.setME2Name(name); name = engine.me2?.name ?? name }
                .onDisappear { engine.setME2Name(name) }
            ME2FollowToggle(follow: panel.follow)
            Picker(L("소리"), selection: Binding(get: { panel.audioBus ?? 0 }, set: { engine.setME2AudioBus($0 == 0 ? nil : $0) })) {
                Text(L("없음")).tag(0)
                ForEach(1..<AudioMixer.busCount, id: \.self) { b in Text("Bus \(AudioBus.all[b])").tag(b) }
            }
            .fixedSize()
            .help(L("ME 2의 오디오(비디오 따라감)를 보낼 버스 — Master는 ME 1 소리"))
            Spacer(minLength: 8)
            ME2StatusBadge(on: true, title: L("ME 2 켜짐"))
            ME2OffButton()
        }
    }
}

/// "Turn ME 2 off": straight off when nothing uses ME 2; otherwise a confirmation (a sheet, never a modal loop)
/// that names what goes black.
struct ME2OffButton: View {
    static let askNotification = Notification.Name("HongMix.me2AskOff")
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var used: [String] = []
    @ViewState private var asking = false

    var body: some View {
        Button(L("ME 2 끄기")) {
            if FeatureCenter.refuseOff("me2") { return }      // 3.0.1: same lock as Turn On Features
            used = engine.me2Usage()
            if used.isEmpty { engine.setME2Enabled(false) } else { asking = true }
        }
        .help(L("ME 2를 끕니다. ME 2를 쓰는 출력·녹화·송출이 있으면 먼저 묻습니다."))
        .onReceive(NotificationCenter.default.publisher(for: Self.askNotification)) { _ in   // test hook (screenshots)
            used = engine.me2Usage()
            if !used.isEmpty { asking = true }
        }
        .confirmationDialog(L("ME 2를 끌까요?"), isPresented: $asking) {
            Button(L("ME 2 끄기"), role: .destructive) { engine.setME2Enabled(false) }
            Button(L("취소"), role: .cancel) {}
        } message: {
            Text(Lf("%@에 ME 2가 나가고 있습니다. 끄면 검은 화면이 됩니다.", used.joined(separator: ", ")))
        }
    }
}

struct ME2BlockWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// ME 2 Program large (red), ME 2 Preview (green) and ME 1 Program (small, for reference) on the right.
private struct ME2Monitors: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 6
            // the big view and the right column share the height; every view keeps 16:9
            let side = min((geo.size.height - gap) / 2 * 16 / 9, geo.size.width / 3)
            let bigW = min(geo.size.width - side - gap, geo.size.height * 16 / 9)
            HStack(alignment: .top, spacing: gap) {
                ME2Monitor(title: L("ME 2 PROGRAM"), color: ME2Colors.program,
                           caption: engine.input(withID: panel.programID)?.name) { ME2ProgramView() }
                    .frame(width: bigW)
                VStack(spacing: gap) {
                    let pvw = engine.input(withID: panel.previewID)
                    ME2Monitor(title: L("ME 2 PREVIEW"), color: ME2Colors.preview, caption: pvw?.name) {
                        if let pvw {
                            MonitorView(fps: 30, onActiveChange: { [weak pvw] in pvw?.setInputTileVisible($0) },
                                        placement: { [weak pvw] in pvw?.videoAdjust }) { [weak pvw] in pvw?.monitorFrame() }
                                .id(pvw.id)     // a new input = a new view, so its tile demand is raised and lowered in pairs
                        } else { Color.black }
                    }
                    ME2Monitor(title: L("ME 1 PROGRAM"), color: ME2Colors.me1,
                               caption: engine.input(withID: engine.programID)?.name) {
                        let e = engine
                        MonitorView(fps: 15) { [weak e] in e?.programSlot.latest() }
                    }
                }
                .frame(width: side)
            }
            .frame(width: geo.size.width, alignment: .center)   // centred: no dead strip on the right
            .preference(key: ME2BlockWidth.self, value: bigW + gap + side)
        }
        .frame(minHeight: 260, maxHeight: .infinity)
        .layoutPriority(1)
    }
}

private struct ME2Monitor<Content: View>: View {
    let title: String
    let color: Color
    let caption: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 10, weight: .heavy))
                    if let caption { Text(caption).font(.system(size: 10)).lineLimit(1) }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(color.opacity(0.85))
            }
            .overlay(Rectangle().stroke(color, lineWidth: 2))
    }
}

/// The input cells: click = ME 2 Preview, double-click = ME 2 Program, right-click / drop an input = what the cell
/// shows. Tally: red = on air on ME 1, orange = ME 2 Program, green = ME 2 Preview.
private struct ME2InputCells: View {
    static let sizeKey = "me2ViewCells"
    static let cellsKey = "me2ViewInputs"
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel
    @AppStorage(sizeKey) private var cells = 4
    @AppStorage(cellsKey) private var stored = ""
    private let columns = 4

    private var count: Int { [4, 8, 12, 16].contains(cells) ? cells : 4 }

    /// Chosen inputs per cell; an empty cell shows the next input in order that is not chosen elsewhere.
    private func ids() -> [UUID?] {
        let chosen = stored.split(separator: ",", omittingEmptySubsequences: false).map { UUID(uuidString: String($0)) }
        var out = (0..<count).map { chosen.indices.contains($0) ? chosen[$0].flatMap { id in engine.input(withID: id) != nil ? id : nil } : nil }
        var rest = engine.inputs.filter { !$0.kind.isAudioOnly }.map(\.id).filter { !out.contains($0) }.makeIterator()
        for k in out.indices where out[k] == nil { out[k] = rest.next() }
        return out
    }

    private func choose(_ k: Int, _ id: UUID?) {
        var chosen = stored.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        while chosen.count < 16 { chosen.append("") }
        chosen[k] = id?.uuidString ?? ""
        stored = chosen.joined(separator: ",")
    }

    var body: some View {
        let list = ids()
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(L("입력 — 클릭: ME 2 Preview · 두 번 클릭: ME 2 Program")).font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                ME2TallyLegend()
                Picker("", selection: $cells) {
                    Text("4").tag(4); Text("8").tag(8); Text("12").tag(12); Text("16").tag(16)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(L("칸 수"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
                ForEach(0..<count, id: \.self) { k in
                    ME2Cell(input: engine.input(withID: list[k]), panel: panel) { choose(k, $0) }
                }
            }
        }
    }
}

private struct ME2TallyLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            lamp(ME2Colors.me1, L("빨강 = ME 1 PGM"))
            lamp(ME2Colors.me2Air, L("주황 = ME 2 PGM"))
            lamp(ME2Colors.preview, L("초록 = ME 2 PVW"))
        }
        .fixedSize()
    }
    private func lamp(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text(t).font(.system(size: 10)).foregroundColor(.secondary)
        }
    }
}

private struct ME2Cell: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource?
    let panel: MEPanel
    let choose: (UUID?) -> Void

    /// ME 2 first (this is ME 2's window): 2 = ME 2 Program (or an ME 2 / Master overlay), 3 = ME 2 Preview,
    /// then 1 = on air on ME 1 only, 0 = none.
    private var tally: Int {
        guard let input else { return 0 }
        switch engine.me2Tally(of: input.id) {
        case 1: return 2
        case 2: return 3
        default: return isOnME1(input.id) ? 1 : 0
        }
    }
    private func isOnME1(_ id: UUID) -> Bool {
        id == engine.programID || (0..<SwitcherEngine.overlayCount).contains { engine.overlayOn[$0] && engine.overlayIDs[$0] == id }
    }
    private var color: Color? {
        switch tally {
        case 1: return ME2Colors.me1
        case 2: return ME2Colors.me2Air
        case 3: return ME2Colors.preview
        default: return nil
        }
    }

    var body: some View {
        let c = color
        VStack(spacing: 0) {
            ZStack {
                if let input {
                    MonitorView(fps: 15, onActiveChange: { [weak input] in input?.setInputTileVisible($0) },
                                placement: { [weak input] in input?.videoAdjust }) { [weak input] in input?.monitorFrame() }
                        .id(input.id)
                        .allowsHitTesting(false)   // the click goes to the cell, not the monitor's AppKit view
                } else { Color.black }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            HStack(spacing: 4) {
                if let c { Circle().fill(c).frame(width: 7, height: 7) }
                Text(input.map { "\(engine.number(of: $0)). \($0.name)" } ?? L("비어 있음"))
                    .font(.system(size: 10, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let d = input?.destination, d != .normal {
                    Text(d.label).font(.system(size: 8, weight: .bold)).padding(.horizontal, 3)
                        .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 2))
                        .help(L("이 입력의 ME 대상"))
                }
            }
            .padding(.horizontal, 4).frame(height: 16)
            .background(Color.black.opacity(0.6))
        }
        .contentShape(Rectangle())
        // click = ME 2 Preview, double-click = straight to ME 2 Program (the first click already previewed it)
        .onTapGesture {
            guard let input else { return }
            if NSApp.safeClickCount >= 2 { engine.me2CutDirect(input.id) } else { engine.me2SetPreview(input.id) }
        }
        .overlay(Rectangle().stroke(c ?? Color.white.opacity(0.2), lineWidth: c == nil ? 1 : 3))
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap({ UUID(uuidString: $0) }), engine.input(withID: id) != nil else { return false }
            choose(id)
            return true
        }
        .contextMenu {
            Menu(L("이 칸에 보여줄 입력")) {
                ForEach(engine.inputs) { i in Button("\(engine.number(of: i)). \(i.name)") { choose(i.id) } }
                Divider()
                Button(L("자동 (입력 순서대로)")) { choose(nil) }
            }
            if let input {
                Divider()
                ForEach(1...MEPanel.overlayCount, id: \.self) { ch in
                    Button(Lf("ME 2 오버레이 %@", "\(ch)")) { engine.me2OverlayIn(ch, input.id) }
                }
                ForEach(1...MasterState.overlayCount, id: \.self) { ch in
                    Button(Lf("Master Overlay %@", "\(ch)")) { engine.masterOverlayIn(ch, input.id) }
                }
                Divider()
                ME2DestinationMenu(input: input)
            }
        }
    }
}

/// ME 2 CUT · AUTO · Overlay 1–4 · FTB (as in the mockup), then STINGER, CUT/AUTO both and the Master keys.
private struct ME2Keys: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                FlatButton(title: L("ME 2 CUT"), height: 36, fontSize: 13, weight: .bold, style: .primary) { engine.me2Cut() }
                    .help(L("ME 2 컷: Preview ↔ Program"))
                FlatButton(title: L("ME 2 AUTO") + "  \(panel.transition.type.label) \(TransitionLength.seconds(panel.transition.durationMs))",
                           active: panel.transitioning, activeColor: Theme.brand, height: 36, fontSize: 12, weight: .bold, style: .outline) {
                    engine.me2Auto()
                }
                .contextMenu { ME2TransitionMenu(slot: panel.transition) }
                .help(L("ME 2 AUTO — 우클릭: 효과와 길이"))
                HStack(spacing: 4) {
                    ForEach(1...MEPanel.overlayCount, id: \.self) { ch in
                        ME2OverlayKey(channel: ch, label: "OV\(ch)", inputID: panel.overlayIDs[ch - 1], on: panel.overlayOn[ch - 1],
                                      fallbackID: panel.previewID, height: 36) {
                            // an empty key takes ME 2's Preview (like putting the Preview input on an overlay)
                            engine.me2ToggleOverlay(ch, engine.input(withID: panel.overlayIDs[ch - 1]) == nil ? panel.previewID : nil)
                        } assign: { id in engine.me2OverlayIn(ch, id) }
                    }
                }
                FlatButton(title: L("ME 2 FTB"), active: panel.ftbOn, height: 36, fontSize: 12, weight: .bold) { engine.me2ToggleFTB() }
                    .help(L("ME 2만 Fade To Black"))
            }
            HStack(spacing: 6) {
                FlatButton(title: "STINGER", height: 26, fontSize: 11, weight: .bold) { engine.me2Stinger() }
                    .contextMenu { ME2StingerMenu(own: panel.stinger) }
                    .help(engine.input(withID: engine.me2StingerConfig.inputID).map {
                        Lf("ME 2 Stinger: %@ · 우클릭: 클립과 컷 지점", $0.name) } ?? L("ME 2 Stinger · 우클릭: 클립 지정"))
                    .frame(width: 100)
                FlatButton(title: L("CUT 둘 다"), height: 26) { engine.cutBoth() }
                    .help(L("ME 1의 Preview를 두 ME에 동시에 컷 (전용 입력은 제외)"))
                FlatButton(title: L("AUTO 둘 다"), height: 26) { engine.autoBoth() }
                    .help(L("ME 1의 Preview를 두 ME에 동시에 AUTO"))
                Text("Master").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).fixedSize()
                MasterKeys(height: 26).frame(width: 190)
            }
        }
    }
}

/// Layout of Settings › ME 2: one 2-column grid. Text on the left (after a fixed badge column, so every title starts
/// at the same x), controls in a fixed column on the right; pickers share one width and one right edge.
enum ME2Grid {
    static let controlWidth: CGFloat = 320
    static let pickerWidth: CGFloat = 220
    static let badgeWidth: CGFloat = 22
    static let gap: CGFloat = 10
    /// x where the text column starts (inside a card).
    static var textInset: CGFloat { badgeWidth + gap }
}

/// Step number: orange while ME 2 is off, green with a check while it is on.
struct ME2StepBadge: View {
    let n: Int
    let done: Bool
    var body: some View {
        ZStack {
            Circle().fill(done ? ME2Colors.preview : Color.orange)
            if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundColor(.black) }
            else { Text("\(n)").font(.system(size: 12, weight: .heavy)).foregroundColor(.black) }
        }
        .frame(width: ME2Grid.badgeWidth, height: ME2Grid.badgeWidth)
    }
}

/// One grid row: [badge column] title + hint | control column.
struct ME2GridRow<C: View>: View {
    var step: Int? = nil
    var done = false
    let title: String
    var hint: String? = nil
    var bold = false
    @ViewBuilder let control: () -> C

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            HStack(alignment: .top, spacing: ME2Grid.gap) {
                if let step { ME2StepBadge(n: step, done: done) } else { Color.clear.frame(width: ME2Grid.badgeWidth, height: 1) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: bold || step != nil ? .bold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                    if let hint {
                        Text(hint).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control().frame(width: ME2Grid.controlWidth, alignment: .leading)
        }
        .padding(.vertical, 11)
    }
}

/// A rounded card of grid rows with full-width dividers between them.
struct ME2Card<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

private struct ME2SectionTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13, weight: .bold)).padding(.leading, 2) }
}

/// A pop-up of the control column: always ME2Grid.pickerWidth wide, on the column's right edge
/// (a SwiftUI Picker keeps its own width, so pickers would not line up).
struct ME2Menu<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var body: some View {
        Button {
            // an AppKit pop-up at the pointer: the button keeps our fixed width and look (a SwiftUI Menu would not)
            let menu = NSMenu()
            for (value, title) in options {
                let item = ME2MenuItem(title: title) { selection = value }
                item.state = value == selection ? .on : .off
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            HStack(spacing: 6) {
                Text(options.first(where: { $0.0 == selection })?.1 ?? "—").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            }
            .padding(.horizontal, 9)
            .frame(width: ME2Grid.pickerWidth, height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

final class ME2MenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}

private extension View {
    func me2Field() -> some View { frame(width: ME2Grid.pickerWidth).frame(maxWidth: .infinity, alignment: .trailing) }
}

/// Settings › ME 2 and the ME 2 window while off: the "ME 2 사용" switch with its status, the 3 steps, and
/// "ME 2 창 열기". While ME 2 is on the sound bus still changes at once; the rest applies the next time it is turned on.
struct ME2SetupSteps: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @ViewState private var setup = ME2Setup.load()
    @ViewState private var notice = ""
    @ViewState private var used: [String] = []
    @ViewState private var asking = false

    private var screens: [(key: String, name: String)] {
        NSScreen.screens.map { (MonitorIdentity.of($0).key, DisplayMap.shared.displayName($0)) }
    }

    private func save(_ change: (inout ME2Setup) -> Void) {
        change(&setup)
        setup.save()
    }

    private func turnOn() {
        let from = engine.me2TakesFromDelay(setup)
        DelaySourceConfirm.ask(from.joined(separator: ", "), leaves: !from.isEmpty, to: .me(2), engine: engine, kept: { used = from }) { turnOnNow() }
    }

    private func turnOnNow() {
        let done = engine.turnOnME2(setup)
        notice = done.isEmpty ? L("ME 2를 켰습니다") : Lf("ME 2를 켰습니다: %@", done.joined(separator: " · "))
        if setup.multiview == "window" { openWindow(id: "me2") }
    }

    /// Where ME 2 goes, for the status badge: "출력 3 · NDI · Bus A · ME 2 창".
    private var destinations: String {
        var parts = setup.outputs.map { Lf("출력 %@", "\($0)") }
        if setup.ndi { parts.append("NDI") }
        if setup.omt { parts.append("OMT") }
        if let m = setup.monitorKey, let n = screens.first(where: { $0.key == m })?.name { parts.append(n) }
        let bus = engine.me2?.audioBus ?? (setup.audioBus == 0 ? nil : setup.audioBus)
        if let bus, AudioBus.all.indices.contains(bus) { parts.append("Bus \(AudioBus.all[bus])") }
        if setup.multiview == "window" { parts.append(L("ME 2 창")) }
        else if let n = screens.first(where: { $0.key == setup.multiview })?.name { parts.append(n) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let on = engine.me2 != nil
        VStack(alignment: .leading, spacing: 14) {
            ME2Card {
                ME2GridRow(title: L("ME 2 사용"), hint: L("켜면 아래 3단계대로 ME 2를 내보냅니다. 꺼 두면 ME 2 부하는 0입니다."), bold: true) {
                    VStack(alignment: .trailing, spacing: 8) {
                        Toggle("", isOn: Binding(get: { engine.me2 != nil }, set: { v in
                            if v { turnOn() } else {
                                if FeatureCenter.refuseOff("me2") { return }      // 3.0.1: same lock
                                used = engine.me2Usage()
                                if used.isEmpty { engine.setME2Enabled(false) } else { asking = true }
                            }
                        }))
                        .toggleStyle(.switch).controlSize(.large).labelsHidden()
                        .help(L("ME 2를 끕니다. ME 2를 쓰는 출력·녹화·송출이 있으면 먼저 묻습니다."))
                        .confirmationDialog(L("ME 2를 끌까요?"), isPresented: $asking) {
                            Button(L("ME 2 끄기"), role: .destructive) { engine.setME2Enabled(false) }
                            Button(L("취소"), role: .cancel) {}
                        } message: {
                            Text(Lf("%@에 ME 2가 나가고 있습니다. 끄면 검은 화면이 됩니다.", used.joined(separator: ", ")))
                        }
                        ME2StatusBadge(on: on, detail: destinations)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            ME2Card {
                ME2GridRow(step: 1, done: on, title: L("ME 2를 어디로 보낼까요?"), hint: L("출력 2–4 · NDI · OMT · 모니터 중 체크 (예: 출력 3 = 홀 스크린)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                            GridRow { output(2); output(3) }
                            GridRow {
                                output(4)
                                Toggle("NDI", isOn: Binding(get: { setup.ndi }, set: { v in save { $0.ndi = v } }))
                                    .help(Lf("NDI 송출 \"%@\"을 만들어 켭니다", ME2Setup.ndiName))
                            }
                            GridRow {
                                Toggle("OMT", isOn: Binding(get: { setup.omt }, set: { v in save { $0.omt = v } }))
                                    .help(Lf("OMT 송출 \"%@\"을 만들어 켭니다", ME2Setup.ndiName))
                            }
                        }
                        .toggleStyle(.checkbox)
                        HStack(spacing: 8) {
                            Text(L("모니터"))
                            Spacer(minLength: 4)
                            ME2Menu(selection: Binding(get: { setup.monitorKey ?? "" }, set: { v in save { $0.monitorKey = v.isEmpty ? nil : v } }),
                                    options: [("", L("없음"))] + screens.map { ($0.key, $0.name) })
                        }
                    }
                }
                Divider()
                ME2GridRow(step: 2, done: on, title: L("ME 2 소리"), hint: L("없음 / 버스 A–G (Master는 계속 ME 1)")) {
                    ME2Menu(selection: Binding(get: { engine.me2?.audioBus ?? setup.audioBus }, set: { v in
                        save { $0.audioBus = v }
                        if engine.me2 != nil { engine.setME2AudioBus(v == 0 ? nil : v) }
                    }), options: [(0, L("없음"))] + (1..<AudioMixer.busCount).map { ($0, "Bus \(AudioBus.all[$0])") })
                }
                Divider()
                ME2GridRow(step: 3, done: on, title: L("ME 2 멀티뷰"), hint: L("자동: ME 2 PGM 크게 + PVW + ME 1 + 입력. ME 2 창이나 모니터 하나에 띄우기")) {
                    ME2Menu(selection: Binding(get: { setup.multiview }, set: { v in save { $0.multiview = v } }),
                            options: [("window", L("ME 2 창"))] + screens.map { ($0.key, $0.name) } + [("off", L("띄우지 않음"))])
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Button(L("ME 2 창 열기")) { openWindow(id: "me2") }
                        .disabled(!on)
                    Text(L("끌 때: ME 2가 출력·녹화·송출에 쓰이면 무엇이 검게 되는지 보여 주고 확인합니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !notice.isEmpty {
                        Text(notice).font(.caption).foregroundColor(.green).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, ME2Grid.textInset)
                .padding(.vertical, 11)
            }
        }
    }

    private func output(_ n: Int) -> some View {
        Toggle(Lf("출력 %@", "\(n)"), isOn: Binding(get: { setup.outputs.contains(n) }, set: { on in
            save { s in if on { s.outputs = (s.outputs + [n]).sorted() } else { s.outputs.removeAll { $0 == n } } }
        }))
    }
}

/// Green "● 켜짐 — 출력 3 · Bus A · ME 2 창" or grey "꺼짐 — 부하 0".
struct ME2StatusBadge: View {
    let on: Bool
    var detail = ""
    var title: String? = nil
    var body: some View {
        let state: String = on ? (detail.isEmpty ? "● " + L("켜짐") : "● " + L("켜짐") + " — " + detail) : L("꺼짐 — 부하 0")
        let text: String = title.map { "● " + $0 } ?? state
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(on ? ME2Colors.preview : .secondary)
            .lineLimit(2).multilineTextAlignment(.trailing).fixedSize(horizontal: title != nil, vertical: true)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill((on ? ME2Colors.preview : Color.gray).opacity(0.16)))
    }
}

/// Settings › ME 2: switch + 3 steps, then tally and the main-window row, then the finer ME 2 settings. One grid.
struct ME2Settings: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var name = ""
    @ViewState private var tally = ME2Tally.mode
    @AppStorage(ME2Strip.key) private var strip = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ME2SectionTitle(text: L("ME 2 — 3단계면 끝"))
                ME2SetupSteps()
                ME2SectionTitle(text: L("탤리 · 메인 창")).padding(.top, 12)
                ME2Card {
                    ME2GridRow(title: L("ME 2에만 나가는 입력의 탤리"),
                               hint: L("노랑은 X-Touch, 입력 모니터, MultiView 테두리에 보입니다. NDI, MIDI LED, 웹 탤리, API는 빨강으로 표시합니다.")) {
                        ME2Menu(selection: Binding(get: { tally }, set: { ME2Tally.set($0); tally = $0 }),
                                options: [(ME2Tally.red, L("빨강 (ME 1과 같이)")), (ME2Tally.yellow, L("노랑")), (ME2Tally.off, L("없음"))])
                    }
                    Divider()
                    ME2GridRow(title: L("메인 창 아래에 ME 2 줄 보이기"),
                               hint: L("꺼 두면 메인 창은 그대로입니다. ME 2는 ME 2 창에서 조작합니다.")) {
                        Toggle("", isOn: $strip).toggleStyle(.switch).labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                if let p = engine.me2 {
                    ME2SectionTitle(text: L("ME 2 세부")).padding(.top, 12)
                    ME2Card {
                        ME2GridRow(title: L("이름")) {
                            TextField("", text: $name)
                                .textFieldStyle(.roundedBorder)
                                .onAppear { name = p.name }
                                .onChange(of: p.name) { _, n in name = n }
                                .onSubmit { engine.setME2Name(name) }
                                .onDisappear { engine.setME2Name(name) }
                                .me2Field()
                        }
                        Divider()
                        ME2GridRow(title: L("ME 1 따라가기 (Follow)")) {
                            Toggle("", isOn: Binding(get: { p.follow }, set: { $0 ? engine.me2Follow() : engine.me2Own() }))
                                .toggleStyle(.switch).labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        Divider()
                        ME2GridRow(title: L("트랜지션")) {
                            ME2Menu(selection: Binding(get: { p.transition.type }, set: { engine.setME2Transition(TransitionSlot(type: $0, durationMs: p.transition.durationMs)) }),
                                    options: TransitionType.allCases.filter { $0 != .dip }.map { ($0, $0.label) })
                        }
                        Divider()
                        ME2GridRow(title: Lf("길이: %@", TransitionLength.seconds(p.transition.durationMs))) {
                            Stepper("", value: Binding(get: { p.transition.durationMs }, set: { engine.setME2Transition(TransitionSlot(type: p.transition.type, durationMs: $0)) }),
                                    in: 100...10000, step: 100)
                                .labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        Divider()
                        ME2GridRow(title: L("ME 2 Stinger 입력"),
                                   hint: L("Master Overlay 1·2는 두 ME 모두 위에, Master FTB는 모든 것을 검게 합니다. ME 2가 켜져 있을 때만 동작합니다.")) {
                            VStack(alignment: .trailing, spacing: 6) {
                                ME2Menu(selection: Binding(get: { p.stinger.inputID },
                                                           set: { engine.setME2Stinger(StingerConfig(inputID: $0, cutPointMs: p.stinger.cutPointMs)) }),
                                        options: [(UUID?.none, L("ME 1과 같게 (Stinger 1)"))]
                                            + engine.inputs.filter { $0.kind == .media }.map { (UUID?.some($0.id), "\(engine.number(of: $0)). \($0.name)") })
                                if p.stinger.inputID != nil {
                                    NumberField("Cut Point", value: Binding(get: { p.stinger.cutPointMs },
                                                                            set: { engine.setME2Stinger(StingerConfig(inputID: p.stinger.inputID, cutPointMs: $0)) }),
                                                in: 0...10000, unit: "ms", step: 50)
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

/// Follow ME 1 (ME 2 copies ME 1) or Own (ME 2 on its own). One control, two lamps.
struct ME2FollowToggle: View {
    @Environment(SwitcherEngine.self) var engine
    let follow: Bool
    var height: CGFloat = 24

    var body: some View {
        HStack(spacing: 3) {
            FlatButton(title: L("ME 1 따라가기"), active: follow, activeColor: Theme.brand, height: height, fontSize: 11) { engine.me2Follow() }
                .help(L("ME 2가 ME 1을 따라 전환합니다 (ME 1의 Program을 AUTO로 가져옴)"))
            FlatButton(title: L("따로"), active: !follow, activeColor: Theme.accent, height: height, fontSize: 11) { engine.me2Own() }
                .help(L("ME 2를 따로 운용합니다 (ME 1을 따라가지 않음)"))
        }
        .frame(width: 190)
    }
}


/// ME 2's mixed Program. ME 2 is drawn for this view only while it is on screen.
struct ME2ProgramView: View {
    @Environment(SwitcherEngine.self) var engine
    var fps = 30

    var body: some View {
        let e = engine
        MonitorView(fps: fps, onActiveChange: { [weak e] in e?.setME2Monitored($0) }) { [weak e] in e?.me2Slot.latest() }
            .background(Color.black)
    }
}


/// Right-click menu of ME 2's AUTO: effect and length.
private struct ME2TransitionMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let slot: TransitionSlot

    var body: some View {
        ForEach(TransitionType.allCases) { t in
            Button((t == slot.type ? "✓ " : "") + t.label) { engine.setME2Transition(TransitionSlot(type: t, durationMs: slot.durationMs)) }
        }
        Divider()
        ForEach([250, 500, 1000, 1500, 2000, 3000], id: \.self) { ms in
            Button((ms == slot.durationMs ? "✓ " : "") + TransitionLength.seconds(ms)) {
                engine.setME2Transition(TransitionSlot(type: slot.type, durationMs: ms))
            }
        }
    }
}

/// Right-click on ME 2's STINGER: the clip (or ME 1's Stinger 1) and the cut point.
private struct ME2StingerMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let own: StingerConfig

    var body: some View {
        Button((own.inputID == nil ? "✓ " : "") + L("ME 1과 같게 (Stinger 1)")) { engine.setME2Stinger(StingerConfig()) }
        Divider()
        ForEach(engine.inputs.filter { $0.kind == .media }) { i in
            Button((own.inputID == i.id ? "✓ " : "") + "\(engine.number(of: i)). \(i.name)") {
                engine.setME2Stinger(StingerConfig(inputID: i.id, cutPointMs: own.cutPointMs))
            }
        }
        if own.inputID != nil {
            Divider()
            ForEach([250, 500, 750, 1000, 1500, 2000], id: \.self) { ms in
                Button((own.cutPointMs == ms ? "✓ " : "") + Lf("컷 지점 %@ ms", "\(ms)")) {
                    engine.setME2Stinger(StingerConfig(inputID: own.inputID, cutPointMs: ms))
                }
            }
        }
    }
}

/// A numbered overlay key: click = on/off with its input, right-click = pick the input (puts it on).
struct ME2OverlayKey: View {
    @Environment(SwitcherEngine.self) var engine
    let channel: Int
    var label: String? = nil
    let inputID: UUID?
    let on: Bool
    /// Input a click puts on while the key has none (ME 2 Preview); nil = right-click only.
    var fallbackID: UUID? = nil
    var height: CGFloat = 26
    let toggle: () -> Void
    let assign: (UUID) -> Void

    var body: some View {
        let input = engine.input(withID: inputID)
        let color = Theme.overlayChannel(channel)
        Button(action: toggle) {
            Text(label ?? "\(channel)")
                .font(.system(size: 11, weight: .heavy).monospacedDigit())
                .foregroundColor(.white.opacity(input == nil && fallbackID == nil ? 0.45 : 1))
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background(on ? color : color.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(color.opacity(input == nil ? 0.35 : 0.9), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(engine.inputs) { i in
                Button("\(engine.number(of: i)). \(i.name)") { assign(i.id) }
            }
        }
        .help(helpText(input))
    }

    private func helpText(_ input: InputSource?) -> String {
        let title = label ?? "Overlay \(channel)"
        if let input { return title + " · " + input.name }
        if let pvw = engine.input(withID: fallbackID) {
            return title + " · " + Lf("클릭: %@ (Preview) 올리기 · 우클릭: 입력 고르기", pvw.name)
        }
        return title + " · " + L("우클릭으로 입력 지정")
    }
}

/// Master Overlay 1–2 (on both MEs) and Master FTB (everything).
struct MasterKeys: View {
    @Environment(SwitcherEngine.self) var engine
    var height: CGFloat = 24

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...MasterState.overlayCount, id: \.self) { ch in
                ME2OverlayKey(channel: 4 + ch, label: "M\(ch)", inputID: engine.master.overlayIDs[ch - 1],
                              on: engine.master.overlayOn[ch - 1], height: height) {
                    engine.toggleMasterOverlay(ch, nil)
                } assign: { id in engine.masterOverlayIn(ch, id) }
            }
            FlatButton(title: "M-FTB", active: engine.master.ftbOn, height: height, fontSize: 11, weight: .bold) { engine.toggleMasterFTB() }
                .help(L("Master FTB — 모든 ME와 Master Overlay를 검게"))
        }
        .help(L("Master Overlay: 두 ME 모두 위에 보임 · 우클릭으로 입력 지정"))
    }
}


/// Destination of an input: where it may go when ME 2 exists.
struct ME2DestinationMenu: View {
    @ObservedObject var input: InputSource

    var body: some View {
        Menu(L("ME 대상")) {
            ForEach(InputDestination.allCases, id: \.self) { d in
                Button((input.destination == d ? "✓ " : "") + d.title) { input.destination = d }
            }
        }
    }
}

extension InputDestination {
    /// Long name for menus and settings.
    var title: String {
        switch self {
        case .normal: return L("보통 (전환한 ME로, 따라가는 ME 2도)")
        case .both: return L("항상 두 ME 모두 (인트로 영상)")
        case .me1Only: return L("ME 1 전용 (홀 화면만)")
        case .me2Only: return L("ME 2 전용 (방송만, 예: 광고)")
        }
    }
}


/// Main window: a compact ME 2 row (only while ME 2 is on) — Program thumbnail, Follow/Own, CUT/AUTO both,
/// ME 2 CUT/AUTO, Master Overlays + Master FTB, and the key that opens the ME 2 window.
struct ME2Strip: View {
    /// 2.9.6: the row is an option (Settings › ME 2), off by default: the main window stays as it was.
    static let key = "me2Strip"
    @AppStorage(key) private var shown = false
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    /// Live ME 2 picture in the row: off by default, since it keeps ME 2 rendering while the main window is open.
    @AppStorage("me2StripThumbnail") private var thumbnail = false

    var body: some View {
        if shown, let p = engine.me2 {
            HStack(spacing: 8) {
                Text(p.name).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.program).lineLimit(1)
                    .frame(maxWidth: 80, alignment: .leading)
                Group {
                    if thumbnail { ME2ProgramView(fps: 15) } else { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundColor(.secondary) }
                }
                .frame(width: 48, height: 27)
                .overlay(Rectangle().stroke(Theme.program.opacity(0.7), lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { thumbnail.toggle() }
                .help(L("클릭: ME 2 미리 화면 켜기/끄기 (켜 두면 ME 2를 계속 그립니다)"))
                Text(engine.input(withID: p.programID)?.name ?? "—").font(.system(size: 10)).foregroundColor(.secondary)
                    .lineLimit(1).frame(maxWidth: 120, alignment: .leading)
                ME2FollowToggle(follow: p.follow, height: 24)
                Group {
                    FlatButton(title: L("ME 2 CUT"), height: 24) { engine.me2Cut() }
                    FlatButton(title: L("ME 2 AUTO"), active: p.transitioning, activeColor: Theme.brand, height: 24) { engine.me2Auto() }
                    FlatButton(title: L("CUT 둘 다"), height: 24) { engine.cutBoth() }
                        .help(L("ME 1의 Preview를 두 ME에 동시에 컷 (전용 입력은 제외)"))
                    FlatButton(title: L("AUTO 둘 다"), height: 24) { engine.autoBoth() }
                        .help(L("ME 1의 Preview를 두 ME에 동시에 AUTO"))
                }
                .frame(width: 84)
                MasterKeys(height: 24).frame(width: 170)
                Spacer(minLength: 0)
                Button { openWindow(id: "me2") } label: { Label(L("ME 2 창"), systemImage: "rectangle.2.swap") }
                    .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
        }
    }
}


/// Right-click on an input tile's overlay number: put this input on ME 2's overlays or a Master Overlay.
struct ME2TileOverlayMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource

    var body: some View {
        if let p = engine.me2 {
            Divider()
            ForEach(1...MEPanel.overlayCount, id: \.self) { ch in
                let on = p.overlayOn[ch - 1] && p.overlayIDs[ch - 1] == input.id
                Button((on ? "✓ " : "") + Lf("ME 2 오버레이 %@", "\(ch)")) { engine.me2ToggleOverlay(ch, input.id) }
            }
            Divider()
            ForEach(1...MasterState.overlayCount, id: \.self) { ch in
                let on = engine.master.overlayOn[ch - 1] && engine.master.overlayIDs[ch - 1] == input.id
                Button((on ? "✓ " : "") + Lf("Master Overlay %@", "\(ch)") + L(" (두 ME 모두)")) { engine.toggleMasterOverlay(ch, input.id) }
            }
        }
    }
}
