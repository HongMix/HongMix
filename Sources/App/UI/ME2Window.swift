import SwiftUI
import AppKit

/// Window "ME 2": the second mix/effects bank for the operator's second screen. Preview | CUT · AUTO ·
/// overlays · FTB | Program, Follow ME 1 or own, its audio bus, and its own MultiView of 4, 9 or 16 inputs
/// (click = ME 2 Preview, double-click = straight to ME 2 Program). The MultiView layout belongs to this Mac.
struct ME2Window: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        Group {
            if let p = engine.me2 {
                VStack(spacing: 8) {
                    ME2Header(panel: p)
                    ME2Monitors(panel: p)
                        .frame(height: 300)
                    ME2MultiView(panel: p)
                }
                .padding(10)
            } else {
                VStack(spacing: 12) {
                    Text(L("ME 2가 꺼져 있습니다.")).font(.title3)
                    Text(L("ME 2는 자체 Program·오버레이·FTB를 가진 두 번째 스위처입니다 (예: 홀 화면과 방송을 따로)."))
                        .foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    Button(L("ME 2 켜기")) { engine.setME2Enabled(true) }
                        .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
    }
}

/// Name, Follow ME 1 / Own, audio bus, MultiView size, switch off.
private struct ME2Header: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel
    @AppStorage(ME2MultiView.sizeKey) private var cells = 9
    @ViewState private var name = ""

    var body: some View {
        HStack(spacing: 10) {
            TextField("ME 2", text: $name)
                .textFieldStyle(.roundedBorder).frame(width: 140)
                .onAppear { name = panel.name }
                .onChange(of: panel.name) { _, n in name = n }
                .onSubmit { engine.setME2Name(name); name = engine.me2?.name ?? name }
                .onDisappear { engine.setME2Name(name) }
            ME2FollowToggle(follow: panel.follow)
            Picker(L("오디오"), selection: Binding(get: { panel.audioBus ?? 0 }, set: { engine.setME2AudioBus($0 == 0 ? nil : $0) })) {
                Text(L("없음")).tag(0)
                ForEach(1..<AudioMixer.busCount, id: \.self) { b in Text("Bus \(AudioBus.all[b])").tag(b) }
            }
            .frame(width: 150)
            .help(L("ME 2의 오디오(비디오 따라감)를 보낼 버스 — Master는 ME 1 소리"))
            Picker("MultiView", selection: $cells) {
                Text("4").tag(4); Text("9").tag(9); Text("16").tag(16)
            }
            .pickerStyle(.segmented).frame(width: 150)
            Spacer()
            Button(L("ME 2 끄기")) { engine.setME2Enabled(false) }
                .help(L("ME 2를 끕니다. 그 출력은 검은 화면이 됩니다."))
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
            FlatButton(title: "Follow ME 1", active: follow, activeColor: Theme.brand, height: height, fontSize: 11) { engine.me2Follow() }
                .help(L("ME 2가 ME 1을 따라 전환합니다 (ME 1의 Program을 AUTO로 가져옴)"))
            FlatButton(title: "Own", active: !follow, activeColor: Theme.accent, height: height, fontSize: 11) { engine.me2Own() }
                .help(L("ME 2를 따로 운용합니다 (ME 1을 따라가지 않음)"))
        }
        .frame(width: 190)
    }
}

/// Preview | controls | Program.
private struct ME2Monitors: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            let pvw = engine.input(withID: panel.previewID)
            ME2Monitor(title: "ME 2 Preview", color: Theme.preview, caption: pvw?.name) {
                if let pvw {
                    MonitorView(fps: 30, onActiveChange: { [weak pvw] in pvw?.setInputTileVisible($0) },
                                placement: { [weak pvw] in pvw?.videoAdjust }) { [weak pvw] in pvw?.monitorFrame() }
                        .id(pvw.id)     // a new input = a new view, so its tile demand is raised and lowered in pairs
                } else { Color.black }
            }
            ME2Controls(panel: panel).frame(width: 190)
            ME2Monitor(title: "ME 2 Program", color: Theme.program, caption: engine.input(withID: panel.programID)?.name) {
                ME2ProgramView()
            }
        }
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

private struct ME2Monitor<Content: View>: View {
    let title: String
    let color: Color
    let caption: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(color)
                Spacer()
                Text(caption ?? "—").font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            }
            content()
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(Rectangle().stroke(color.opacity(0.8), lineWidth: 1.5))
        }
        .frame(maxWidth: .infinity)
    }
}

/// CUT, AUTO (right-click = effect and length), Overlay 1–4, FTB, and the both-ME keys.
private struct ME2Controls: View {
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel

    var body: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: 14)
            FlatButton(title: "CUT", height: 34, fontSize: 13, weight: .bold, style: .primary) { engine.me2Cut() }
                .help(L("ME 2 컷: Preview ↔ Program"))
            FlatButton(title: "AUTO  \(panel.transition.type.label) \(TransitionLength.seconds(panel.transition.durationMs))",
                       active: panel.transitioning, activeColor: Theme.brand, height: 34, fontSize: 12, weight: .bold, style: .outline) {
                engine.me2Auto()
            }
            .contextMenu { ME2TransitionMenu(slot: panel.transition) }
            .help(L("ME 2 AUTO — 우클릭: 효과와 길이"))
            HStack(spacing: 4) {
                ForEach(1...MEPanel.overlayCount, id: \.self) { ch in
                    ME2OverlayKey(channel: ch, inputID: panel.overlayIDs[ch - 1], on: panel.overlayOn[ch - 1], fallbackID: panel.previewID) {
                        // an empty key takes ME 2's Preview (like putting the Preview input on an overlay)
                        engine.me2ToggleOverlay(ch, engine.input(withID: panel.overlayIDs[ch - 1]) == nil ? panel.previewID : nil)
                    } assign: { id in engine.me2OverlayIn(ch, id) }
                }
            }
            HStack(spacing: 4) {
                FlatButton(title: "STINGER", height: 26, fontSize: 11, weight: .bold) { engine.me2Stinger() }
                    .contextMenu { ME2StingerMenu(own: panel.stinger) }
                    .help(engine.input(withID: engine.me2StingerConfig.inputID).map {
                        Lf("ME 2 Stinger: %@ · 우클릭: 클립과 컷 지점", $0.name) } ?? L("ME 2 Stinger · 우클릭: 클립 지정"))
                FlatButton(title: "FTB", active: panel.ftbOn, height: 26, fontSize: 12, weight: .bold) { engine.me2ToggleFTB() }
                    .help(L("ME 2만 Fade To Black"))
            }
            Divider()
            Text(L("두 ME 모두")).font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
            HStack(spacing: 4) {
                FlatButton(title: "CUT both", height: 26) { engine.cutBoth() }
                    .help(L("ME 1의 Preview를 두 ME에 동시에 컷 (전용 입력은 제외)"))
                FlatButton(title: "AUTO both", height: 26) { engine.autoBoth() }
                    .help(L("ME 1의 Preview를 두 ME에 동시에 AUTO"))
            }
            MasterKeys(height: 24)
        }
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

/// ME 2's own MultiView: N cells, each showing an input (right-click = choose). Click = ME 2 Preview,
/// double-click = straight to ME 2 Program. Red = on ME 2 Program/overlay, green = ME 2 Preview.
struct ME2MultiView: View {
    static let sizeKey = "me2ViewCells"
    static let cellsKey = "me2ViewInputs"
    @Environment(SwitcherEngine.self) var engine
    let panel: MEPanel
    @AppStorage(sizeKey) private var cells = 9
    @AppStorage(cellsKey) private var stored = ""

    private var count: Int { [4, 9, 16].contains(cells) ? cells : 9 }
    private var columns: Int { Int(Double(count).squareRoot()) }

    /// Chosen inputs per cell; an empty cell shows the next input in order that is not chosen elsewhere.
    private func ids() -> [UUID?] {
        let chosen = stored.split(separator: ",", omittingEmptySubsequences: false).map { UUID(uuidString: String($0)) }
        var out = (0..<count).map { chosen.indices.contains($0) ? chosen[$0].flatMap { id in engine.input(withID: id) != nil ? id : nil } : nil }
        var rest = engine.inputs.map(\.id).filter { !out.contains($0) }.makeIterator()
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
        let grid = Array(repeating: GridItem(.flexible(), spacing: 4), count: columns)
        GeometryReader { geo in
            let rows = CGFloat(count / columns)
            let h = min((geo.size.height - (rows - 1) * 4) / rows, (geo.size.width - CGFloat(columns - 1) * 4) / CGFloat(columns) * 9 / 16 + 16)
            LazyVGrid(columns: grid, spacing: 4) {
                ForEach(0..<count, id: \.self) { k in
                    ME2Cell(input: engine.input(withID: list[k]), panel: panel, height: max(40, h)) { choose(k, $0) }
                }
            }
        }
    }
}

private struct ME2Cell: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource?
    let panel: MEPanel
    let height: CGFloat
    let choose: (UUID?) -> Void

    var body: some View {
        let onPgm = input.map { id in panel.programID == id.id || zip(panel.overlayIDs, panel.overlayOn).contains { $0 == id.id && $1 } } ?? false
        let onPvw = input?.id == panel.previewID
        VStack(spacing: 0) {
            ZStack {
                if let input {
                    MonitorView(fps: 15, onActiveChange: { [weak input] in input?.setInputTileVisible($0) },
                                placement: { [weak input] in input?.videoAdjust }) { [weak input] in input?.monitorFrame() }
                        .id(input.id)   // see the Preview monitor
                        .allowsHitTesting(false)   // the click goes to the cell, not the monitor's AppKit view
                } else { Color.black }
            }
            HStack(spacing: 4) {
                Text(input.map { "\(engine.number(of: $0)). \($0.name)" } ?? L("비어 있음"))
                    .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let d = input?.destination, d != .normal {
                    Text(d.label).font(.system(size: 8, weight: .bold)).padding(.horizontal, 3)
                        .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 2))
                        .help(L("이 입력의 ME 대상"))
                }
            }
            .padding(.horizontal, 4).frame(height: 16)
            .background(onPgm ? Theme.program : (onPvw ? Theme.preview : Color.black.opacity(0.5)))
        }
        .frame(height: height)
        .contentShape(Rectangle())
        // click = ME 2 Preview, double-click = straight to ME 2 Program (the first click already previewed it)
        .onTapGesture {
            guard let input else { return }
            if NSApp.safeClickCount >= 2 { engine.me2CutDirect(input.id) } else { engine.me2SetPreview(input.id) }
        }
        .overlay(Rectangle().stroke(onPgm ? Theme.program : (onPvw ? Theme.preview : Color.white.opacity(0.2)), lineWidth: onPgm || onPvw ? 2 : 1))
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
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    /// Live ME 2 picture in the row: off by default, since it keeps ME 2 rendering while the main window is open.
    @AppStorage("me2StripThumbnail") private var thumbnail = false

    var body: some View {
        if let p = engine.me2 {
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
                    FlatButton(title: "ME 2 CUT", height: 24) { engine.me2Cut() }
                    FlatButton(title: "ME 2 AUTO", active: p.transitioning, activeColor: Theme.brand, height: 24) { engine.me2Auto() }
                    FlatButton(title: "CUT both", height: 24) { engine.cutBoth() }
                        .help(L("ME 1의 Preview를 두 ME에 동시에 컷 (전용 입력은 제외)"))
                    FlatButton(title: "AUTO both", height: 24) { engine.autoBoth() }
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

/// Settings › ME 2: switch the second ME on or off, and its name, audio bus and transition.
struct ME2Settings: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var name = ""
    @ViewState private var tally = ME2Tally.mode

    var body: some View {
        Form {
            Toggle(L("ME 2 켜기 (두 번째 스위처)"), isOn: Binding(get: { engine.me2 != nil }, set: { engine.setME2Enabled($0) }))
            Text(L("ME 2는 자체 Preview·Program·오버레이 4개·FTB를 가집니다. 출력·모니터·버스에서 'ME 2'를 소스로 고르세요. 꺼 두면 부하가 전혀 늘지 않습니다."))
                .font(.caption).foregroundColor(.secondary)
            Picker(L("ME 2에만 나가는 입력의 탈리"), selection: Binding(get: { tally }, set: { ME2Tally.set($0); tally = $0 })) {
                Text(L("빨강 (ME 1과 같이)")).tag(ME2Tally.red)
                Text(L("노랑")).tag(ME2Tally.yellow)
                Text(L("없음")).tag(ME2Tally.off)
            }
            Text(L("노랑은 X-Touch, 입력 모니터, MultiView 테두리에 보입니다. NDI, MIDI LED, 웹 탈리, API는 빨강으로 표시합니다."))
                .font(.caption).foregroundColor(.secondary)
            if let p = engine.me2 {
                TextField(L("이름"), text: $name)
                    .onAppear { name = p.name }
                    .onChange(of: p.name) { _, n in name = n }
                    .onSubmit { engine.setME2Name(name) }
                    .onDisappear { engine.setME2Name(name) }
                Toggle(L("ME 1 따라가기 (Follow)"), isOn: Binding(get: { p.follow }, set: { $0 ? engine.me2Follow() : engine.me2Own() }))
                Picker(L("오디오 버스"), selection: Binding(get: { p.audioBus ?? 0 }, set: { engine.setME2AudioBus($0 == 0 ? nil : $0) })) {
                    Text(L("없음")).tag(0)
                    ForEach(1..<AudioMixer.busCount, id: \.self) { b in Text("Bus \(AudioBus.all[b])").tag(b) }
                }
                Text(L("ME 2의 소리(비디오 따라감)가 이 버스로 갑니다. Master는 계속 ME 1의 소리입니다."))
                    .font(.caption).foregroundColor(.secondary)
                Picker(L("트랜지션"), selection: Binding(get: { p.transition.type }, set: { engine.setME2Transition(TransitionSlot(type: $0, durationMs: p.transition.durationMs)) })) {
                    ForEach(TransitionType.allCases) { Text($0.label).tag($0) }
                }
                Stepper(Lf("길이: %@", TransitionLength.seconds(p.transition.durationMs)),
                        value: Binding(get: { p.transition.durationMs }, set: { engine.setME2Transition(TransitionSlot(type: p.transition.type, durationMs: $0)) }),
                        in: 100...10000, step: 100)
            }
            if let p = engine.me2 {
                Section("Stinger") {
                    Picker(L("ME 2 Stinger 입력"), selection: Binding(get: { p.stinger.inputID },
                                                                    set: { engine.setME2Stinger(StingerConfig(inputID: $0, cutPointMs: p.stinger.cutPointMs)) })) {
                        Text(L("ME 1과 같게 (Stinger 1)")).tag(UUID?.none)
                        ForEach(engine.inputs.filter { $0.kind == .media }) { i in
                            Text("\(engine.number(of: i)). \(i.name)").tag(UUID?.some(i.id))
                        }
                    }
                    if p.stinger.inputID != nil {
                        NumberField("Cut Point", value: Binding(get: { p.stinger.cutPointMs },
                                                                set: { engine.setME2Stinger(StingerConfig(inputID: p.stinger.inputID, cutPointMs: $0)) }),
                                    in: 0...10000, unit: "ms", step: 50)
                    }
                    Text(L("ME 2의 STINGER 버튼(ME 2 창)이나 Stinger1 Mix=1로 실행합니다. 같은 클립을 두 ME에서 동시에 재생할 수는 없습니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Section("Master") {
                Text(L("Master Overlay 1·2는 두 ME 모두 위에, Master FTB는 모든 것을 검게 합니다. 메인 창 아래 ME 2 줄이나 ME 2 창에서 조작합니다 (우클릭 = 입력 지정)."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }
}

/// Right-click on an input tile's overlay number: put this input on ME 2's overlays or a Master Overlay.
struct ME2TileOverlayMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource

    var body: some View {
        if let p = engine.me2 {
            ForEach(1...MEPanel.overlayCount, id: \.self) { ch in
                let on = p.overlayOn[ch - 1] && p.overlayIDs[ch - 1] == input.id
                Button((on ? "✓ " : "") + Lf("ME 2 오버레이 %@", "\(ch)")) { engine.me2ToggleOverlay(ch, input.id) }
            }
            Divider()
        }
        ForEach(1...MasterState.overlayCount, id: \.self) { ch in
            let on = engine.master.overlayOn[ch - 1] && engine.master.overlayIDs[ch - 1] == input.id
            Button((on ? "✓ " : "") + Lf("Master Overlay %@", "\(ch)") + L(" (두 ME 모두)")) { engine.toggleMasterOverlay(ch, input.id) }
        }
    }
}
