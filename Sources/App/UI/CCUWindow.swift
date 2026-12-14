import SwiftUI
import AppKit

/// CCU (camera control): a wall of live camera pictures with what each camera reports (iris, gain, shutter, WB),
/// and the control panel for the selected camera (exposure, white balance, PTZ). Tiles are chosen per tile (its
/// name is a menu) or swapped by dragging one onto another, so two cameras sit side by side to match them.
struct CCUWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var ccu = CCUEngine.shared
    @ViewState private var mode = WallMode.grid
    @ViewState private var panelRight = true
    @ViewState private var tick = 0
    /// Panel tab: what the camera itself does, or HongMix's colour correction on the input.
    @ViewState private var correction = false
    /// The window can be seen (not minimized, hidden or fully covered): tiles draw and cameras are polled.
    @ViewState private var windowShown = true
    /// 2.9.6: the RCP view (one camera, Sony RCP layout) is the default; the wall is "전체".
    @ViewState private var rcp = true
    @AppStorage(InputTileRate.key) private var tileFPS = 6
    static let maxTileFPS = 15

    enum WallMode { case grid, solo, compare }

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// The camera being controlled: orange in the hardware look (red / green are tally), white otherwise.
    private var controlColor: Color { ccuAccent }

    var body: some View {
        let _ = tick
        Group {
            if rcp {
                CCURCPView(windowShown: windowShown, selectCamera: selectCamera,
                           showWall: { rcp = false; correction = false }, showCorrection: { rcp = false; correction = true })
            } else {
                wallView
            }
        }
        .frame(minWidth: 1000, minHeight: 640)
        .background(CCUKeys(window: self))
        .background(CCUOcclusion { shown in
            guard shown != windowShown else { return }
            windowShown = shown
            if shown { ccu.start(engine); tick &+= 1 } else { ccu.stop() }
        })
        .onAppear { ccu.start(engine) }
        .onDisappear { ccu.stop() }
        .onReceive(timer) { _ in if windowShown { tick &+= 1 } }      // hidden: no redraw of the wall and panel
        .onReceive(engine.switchEvents.receive(on: DispatchQueue.main)) { if windowShown { tick &+= 1 } }
        .onChange(of: ccu.tileCount) { ccu.refreshWall(engine) }
        .onChange(of: engine.inputs.map(\.id)) { ccu.refreshWall(engine) }
    }

    private var wallView: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if panelRight {
                HStack(spacing: 0) {
                    wall
                    Divider()
                    VStack(spacing: 10) {
                        cameraBar
                        panelTabs
                        if correction { correctionPanel } else { ScrollView { VStack(spacing: 10) { cameraSections } } }
                    }
                    .padding(10).frame(width: 390)
                }
            } else {
                VStack(spacing: 0) {
                    wall
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 10) { cameraBar; panelTabs }.frame(width: 360)
                        if correction { correctionPanel.frame(width: 480) } else {
                            ScrollView(.horizontal) { HStack(alignment: .top, spacing: 10) { cameraSections } }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10).frame(height: 330)
                }
            }
            Divider()
            statusBar
        }
        .background(Color(white: 0.06))
    }

    // MARK: header / status

    private var header: some View {
        HStack(spacing: 10) {
            Button { rcp = true } label: { Label("RCP", systemImage: "slider.vertical.3").font(.system(size: 12, weight: .bold)) }
                .help(L("RCP 보기: 카메라 한 대씩, 방송용 컨트롤 패널 배치"))
            Text("CAMERA CONTROL").font(.system(size: 13, weight: .heavy))
            Spacer()
            Text("MULTIVIEW").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
            // 2.9.6: the saved count (e.g. 4) with fewer cameras showed an empty picker (U8): show what is used
            let camCount = min(16, ccu.cameras(engine).count)
            Picker("", selection: Binding(get: { camCount == 0 ? 0 : min(ccu.tileCount, camCount) },
                                          set: { if $0 > 0 { ccu.tileCount = $0 } })) {
                if camCount == 0 { Text(L("없음")).tag(0) }
                ForEach(Array(1...max(1, camCount)), id: \.self) { n in
                    if camCount > 0 { Text(Lf("%@개 입력", String(n))).tag(n) }
                }
            }
            .labelsHidden().fixedSize()
            Picker("", selection: $mode) {
                Text(L("전체")).tag(WallMode.grid)
                Text(L("크게")).tag(WallMode.solo)
                Text(L("비교")).tag(WallMode.compare)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(L("크게: 선택한 카메라만 (스페이스) · 비교: 선택한 카메라와 이전 카메라를 나란히 (C)"))
            Picker("", selection: $panelRight) {
                Label(L("아래"), systemImage: "rectangle.bottomthird.inset.filled").tag(false)
                Label(L("오른쪽"), systemImage: "rectangle.righthalf.inset.filled").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help(L("전체 화면"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if let id = ccu.selected, let i = engine.input(withID: id) {
                Circle().fill(linkColor(i)).frame(width: 7, height: 7)
                Text("CAM \(number(id))  ·  \(i.name)  ·  \(protocolText(i))").lineLimit(1).truncationMode(.middle).help(i.name)
            }
            Spacer()
            Text(L("1–9 선택 · ←→ 이전/다음 · 스페이스 크게 · C 비교 · L 잠금 · 타일을 끌어 자리 바꾸기")).foregroundColor(.secondary)
            Text("\(Int(engine.format.fps.rounded()))p").foregroundColor(.secondary)
        }
        .font(.system(size: 10, weight: .semibold))
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    // MARK: wall

    private var shown: [(slot: Int, id: UUID)] {
        let all = ccu.wall.slots.enumerated().map { ($0.offset, $0.element) }
        switch mode {
        case .grid: return all
        case .solo: return ccu.selected.map { [(ccu.wall.slots.firstIndex(of: $0) ?? -1, $0)] } ?? []
        case .compare:
            let ids = [ccu.previous, ccu.selected].compactMap { $0 }
            return ids.map { id in (ccu.wall.slots.firstIndex(of: id) ?? -1, id) }
        }
    }

    /// Strict grid: equal 16:9 cells, `gap` everywhere, sized so columns × rows fit the area, centred. The last row
    /// keeps the grid's columns (empty cells stay empty), so nothing shifts. Laid out only when the size or the
    /// tiles change, never per frame.
    private static let gap: CGFloat = 6

    private var wall: some View {
        GeometryReader { g in
            let items = shown
            let (cols, w) = Self.fit(items.count, in: CGSize(width: g.size.width - 16, height: g.size.height - 16))
            let cellW = floor(w), cellH = floor(w * 9 / 16)
            let rows = max(1, (items.count + cols - 1) / max(1, cols))
            ZStack {
                if items.isEmpty {
                    VStack(spacing: 6) {
                        Text(L("카메라 입력이 없습니다. 카메라·NDI·DeckLink·스트림 입력이나 PTZ를 설정한 입력이 여기 나옵니다."))
                            .foregroundColor(.secondary)
                        Text(L("먼저 입력 추가 › 카메라 (또는 NDI·DeckLink)로 카메라를 넣으세요. 노출·화이트밸런스는 패널에서 카메라 종류를 고르면 조정됩니다."))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 16)
                } else {
                    VStack(spacing: Self.gap) {
                        ForEach(0..<rows, id: \.self) { r in
                            HStack(spacing: Self.gap) {
                                ForEach(0..<cols, id: \.self) { c in
                                    let k = r * cols + c
                                    if k < items.count {
                                        tile(items[k].slot, items[k].id, size: CGSize(width: cellW, height: cellH))
                                    } else {
                                        Color.clear.frame(width: cellW, height: cellH)
                                    }
                                }
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    /// Columns and tile width that make `n` 16:9 tiles as big as possible.
    static func fit(_ n: Int, in s: CGSize) -> (Int, CGFloat) {
        guard n > 0 else { return (1, 0) }
        var best: CGFloat = 0, cols = 1
        for c in 1...n {
            let rows = (n + c - 1) / c
            let w = min((s.width - gap * CGFloat(c - 1)) / CGFloat(c), (s.height - gap * CGFloat(rows - 1)) / CGFloat(rows) * 16 / 9)
            if w > best { best = w; cols = c }
        }
        return (cols, max(0, best))
    }

    private func tile(_ slot: Int, _ id: UUID, size: CGSize) -> some View {
        let i = engine.input(withID: id)
        let onPgm = engine.programID == id, onPvw = engine.previewID == id, sel = ccu.selected == id
        return ZStack {
            if let i, windowShown {
                // 2.9.6 load: the input grid's thumbnail proxy (no new render / readback), at the input tile rate
                // capped to 15 fps; the selected camera at 15. Only the tiles on the wall exist (solo / compare:
                // one or two); nothing draws while the window is minimized, hidden or covered.
                MonitorView(fps: sel ? Self.maxTileFPS : min(Self.maxTileFPS, tileFPS),
                            onActiveChange: { [weak i] in i?.setInputTileVisible($0) }) { [weak i] in i?.monitorFrame() }
                    .frame(width: size.width, height: size.height)   // aspect-fit inside the cell, black around
                    .clipped()
            } else {
                Color.black
            }
            Color.clear.contentShape(Rectangle())   // clicks and drags land here, not in the Metal view
                .onTapGesture(count: 2) { ccu.select(id); mode = mode == .solo ? .grid : .solo }
                .onTapGesture { ccu.select(id) }
                .draggable("ccu-slot:\(slot)")
                .dropDestination(for: String.self) { items, _ in
                    guard let s = items.first, s.hasPrefix("ccu-slot:"), let from = Int(s.dropFirst(9)), slot >= 0 else { return false }
                    ccu.wall.swap(from, slot)
                    return true
                }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(number(id)).font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.7)))
                    // one line, middle truncation, full name in the tooltip; the menu is a small chevron so a long
                    // NDI name can never widen the cell
                    Text(i?.name ?? "—").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.55)))
                        .help(i?.name ?? "")
                        .layoutPriority(-1)
                    Menu {
                        ForEach(ccu.cameras(engine), id: \.id) { c in
                            Button("\(number(c.id))  \(c.name)") { if slot >= 0 { ccu.wall.set(slot, to: c.id) } }
                        }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("이 칸에 보여줄 카메라 (다른 칸에 있으면 자리를 바꿉니다)"))
                    Spacer(minLength: 0)
                    if onPgm { tag("PGM", Theme.program) }
                    if onPvw { tag("PVW", Theme.preview) }
                    if sel { tag("CONTROL", controlColor, dark: !AppSkin.isMono) }
                }
                .padding(7)
                .frame(width: size.width, alignment: .leading)
                Spacer(minLength: 0)
                let text = i.map { ccu.controllable($0) || ccu.isSony($0) ? ccu.summary(id, engine) : L("카메라 제어 없음") } ?? ""
                if !text.isEmpty {
                    Text(text).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(.white)
                        .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.6))
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(true)
        }
        .frame(width: size.width, height: size.height)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        // the border sits inside the cell: it never covers a neighbour
        .overlay(RoundedRectangle(cornerRadius: 5)
            .strokeBorder(sel ? controlColor : onPgm ? Theme.program : onPvw ? Theme.preview : Color.white.opacity(0.12), lineWidth: sel || onPgm || onPvw ? 3 : 1))
    }

    private func tag(_ t: String, _ c: Color, dark: Bool = false) -> some View {
        Text(t).font(.system(size: 10, weight: .heavy)).foregroundColor(dark ? .black : .white)
            .padding(.horizontal, 6).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 3).fill(c))
    }

    // MARK: helpers

    /// "05": the camera's number among the cameras (keys 1–9 pick it).
    func number(_ id: UUID) -> String {
        String(format: "%02d", (ccu.cameras(engine).firstIndex { $0.id == id } ?? -1) + 1)
    }

    private func protocolText(_ i: InputSource) -> String {
        let b = ccu.brand(i)
        if b == .visca, let p = i.config.ptz, p.transport != .ndi { return "VISCA · \(p.transport.label) \(p.host)" }
        if b == .none, i.config.ptz?.transport == .ndi { return L("PTZ · NDI (노출·화이트밸런스 제어 없음)") }
        if b == .sony { return "Sony · " + (i.config.sonyCamera ?? L("카메라 선택 안 됨")) }
        return Self.brandName(b)
    }

    static func brandName(_ b: CameraBrand) -> String {
        switch b {
        case .visca: return L("PTZ (VISCA)")
        case .blackmagic: return "Blackmagic"
        case .panasonicPTZ: return "Panasonic AW (PTZ)"
        case .lumix: return "Panasonic LUMIX"
        case .canon: return "Canon"
        case .sony: return "Sony (Alpha / Cinema Line)"
        case .zcam: return "Z CAM"
        case .none: return L("카메라 제어 없음")
        }
    }

    private func linkColor(_ i: InputSource) -> Color {
        if ccu.brand(i) == .sony {
            switch SonyLink.shared.status[i.id] {
            case .connected?: return .green
            case .connecting?: return .yellow
            case .failed?: return .orange
            default: return .gray
            }
        }
        guard i.config.ptz != nil else { return .gray }
        let c = PTZManager.shared.controller(for: i)
        if c.cameraError != nil { return .orange }
        return c.isConnected ? .green : .gray
    }

    func selectCamera(_ n: Int) {
        let cams = ccu.cameras(engine)
        guard cams.indices.contains(n) else { return }
        let id = cams[n].id
        if !rcp, !ccu.wall.slots.contains(id), !ccu.wall.slots.isEmpty, mode == .grid {   // not on the wall: take the selected tile's place
            if let s = ccu.selected.flatMap({ ccu.wall.slots.firstIndex(of: $0) }) { ccu.wall.set(s, to: id) }
        }
        ccu.select(id)
    }

    func stepCamera(_ d: Int) {
        let cams = ccu.cameras(engine)
        guard !cams.isEmpty else { return }
        let i = ccu.selected.flatMap { s in cams.firstIndex { $0.id == s } } ?? 0
        selectCamera((i + d + cams.count) % cams.count)
    }

    func toggleSolo() { if !rcp { mode = mode == .solo ? .grid : .solo } }
    func toggleCompare() { if !rcp { mode = mode == .compare ? .grid : .compare } }
    func backToGrid() { if !rcp { mode = .grid } }
    func toggleLock() { ccu.locked.toggle() }

    // MARK: panel

    /// Camera Control | HongMix Correction: one clear switch above the controls.
    private var panelTabs: some View {
        HStack(spacing: 6) {
            tabKey(L("카메라 제어"), "camera.aperture", !correction) { correction = false }
            tabKey(L("HongMix 보정"), "slider.horizontal.3", correction) { correction = true }
        }
    }

    @ViewBuilder private func tabKey(_ title: String, _ symbol: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        let label = Label(title, systemImage: symbol).font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity, minHeight: 32)
        if AppLook.hardware {
            Button(action: action) { label }.buttonStyle(HWKeyStyle(fill: on ? Theme.quickPlay : ReplayKey.neutral))
        } else {
            Button(action: action) { label }.buttonStyle(.borderedProminent).tint(on ? .accentColor : Color.white.opacity(0.12))
        }
    }

    /// HongMix's own colour correction on the input (the same form as Input ⚙ › Colour): works on every camera.
    @ViewBuilder private var correctionPanel: some View {
        if let id = ccu.selected, let i = engine.input(withID: id) {
            ScrollView { CCUCorrection(input: i).id(id) }.frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var cameraSections: some View {
        if let id = ccu.selected, let i = engine.input(withID: id) {
            if ccu.brand(i) == .sony {
                CCUSonyPanel(input: i).id(id)
            } else if ccu.controllable(i) {
                exposure(id)
                whiteBalance(id)
            } else {
                section(L("카메라 제어")) {
                    Text(controlHint(i)).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ptz(i)
        }
    }

    private func controlHint(_ i: InputSource) -> String {
        let b = ccu.brand(i)
        if b == .visca { return L("PTZ (VISCA): 입력의 ⚙ › PTZ에서 카메라 IP와 VISCA (IP/TCP/UDP)를 설정하면 여기서 조정합니다.") }
        if b == .none { return L("카메라 종류를 고르면 그 프로토콜로 노출·화이트밸런스를 조정합니다.") }
        return Lf("%@ 제어는 다음 버전에서 연결됩니다. 카메라 종류는 지금 저장해 둡니다.", Self.brandName(b))
    }

    private var cameraBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            let cams = ccu.cameras(engine)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 9), alignment: .leading, spacing: 6) {
                ForEach(Array(cams.enumerated()), id: \.element.id) { n, c in
                    Button { selectCamera(n) } label: {
                        Text("\(n + 1)").font(.system(size: 13, weight: .bold))
                            .frame(width: 30, height: 28)
                            .background(RoundedRectangle(cornerRadius: 4).fill(ccu.selected == c.id ? controlColor : Color.white.opacity(0.1)))
                            .foregroundColor(ccu.selected == c.id && !AppSkin.isMono ? .black : .white)
                            .overlay(alignment: .top) {
                                let led = engine.programID == c.id ? Theme.program : engine.previewID == c.id ? Theme.preview : .clear
                                Capsule().fill(led).frame(width: 12, height: 3).padding(.top, 2)
                            }
                    }
                    .buttonStyle(.plain).help(c.name)
                }
            }
            if let id = ccu.selected, let i = engine.input(withID: id) {
                VStack(alignment: .leading, spacing: 2) {
                    // 2.9.6: long device names wrap (two lines) instead of being cut (U8)
                    Text("CAM \(number(id))  ·  \(i.name)").font(.system(size: 13, weight: .bold))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(i.name)
                    Text(protocolText(i)).font(.system(size: 10)).foregroundColor(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Picker("", selection: Binding(get: { ccu.brand(i) }, set: { ccu.setBrand($0, for: i) })) {
                        ForEach(CameraBrand.allCases) { b in Text(Self.brandName(b) + (b.works || b == .none ? "" : " ·")).tag(b) }
                    }
                    .labelsHidden().fixedSize()
                    .help(L("카메라 종류 (프로토콜). · 표시는 다음 버전에서 연결됩니다"))
                    Spacer()
                    Button(mode == .solo ? L("전체") : L("크게")) { toggleSolo() }
                }
                if engine.programID == id {   // shading the camera on air is the job; just make it obvious
                    Text(L("ON AIR — 바꾸는 값이 바로 방송에 보입니다")).font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 3).background(Theme.program)
                }
            }
        }
        .padding(10)
        .frame(minWidth: 340, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
    }

    private func section(_ title: String, reset: (() -> Void)? = nil, @ViewBuilder content: () -> some View) -> some View {
        ccuSection(title, reset: reset, content: content)
    }

    /// Mode keys: lit key = current mode (hardware look), the segmented control otherwise.
    @ViewBuilder private func modeRow<T: Hashable>(_ items: [(String, T)], _ current: T, _ pick: @escaping (T) -> Void) -> some View {
        if AppLook.hardware {
            HStack(spacing: 5) {
                ForEach(items, id: \.1) { t, v in
                    Button(t) { pick(v) }.buttonStyle(HWKeyStyle(fill: v == current ? Theme.quickPlay : ReplayKey.neutral))
                }
            }
        } else {
            Picker("", selection: Binding(get: { current }, set: pick)) {
                ForEach(items, id: \.1) { Text($0.0).tag($0.1) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
    }

    private func exposure(_ id: UUID) -> some View {
        let s = ccu.states[id] ?? CCUState()
        return section(L("노출"), reset: { ccu.setExposure(.auto, camera: id) }) {
            if let m = s.exposure {
                modeRow([(L("자동"), CCUExposureMode.auto), (L("수동"), .manual), (L("조리개 우선"), .irisPriority),
                         (L("셔터 우선"), .shutterPriority)] + (m == .bright ? [("Bright", .bright)] : []), m) { ccu.setExposure($0, camera: id) }
            }
            HStack(alignment: .top, spacing: 18) {
                if let v = s.values[.iris] {
                    VStack(spacing: 8) {
                        PTZHWLabel("Iris")
                        CCUIrisFader(value: v) { ccu.setCoalesced(.iris, $0, camera: id) }.frame(width: 76, height: 180)
                        readout(CCUScale.label(.iris, v))
                    }
                }
                if let v = s.values[.gain] { stepKnob("Gain", .gain, v, id) }
                if let v = s.values[.shutter] { stepKnob("Shutter", .shutter, v, id) }
                if s.values.isEmpty {
                    Text(L("카메라에서 값을 읽는 중…")).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Gain / shutter: a stepped knob (drag up / down, scroll) with − / + keys under the value.
    private func stepKnob(_ label: String, _ p: CCUParam, _ v: Int, _ id: UUID) -> some View {
        VStack(spacing: 8) {
            PTZHWLabel(label)
            CCUStepKnob(codes: CCUScale.codes(p), value: v) { ccu.setCoalesced(p, $0, camera: id) }
            readout(CCUScale.label(p, v, fifty: ccu.fifty(engine)))
            HStack(spacing: 5) {
                Button { ccu.step(p, up: false, camera: id) } label: { Image(systemName: "minus").frame(width: 14) }.cueKey()
                Button { ccu.step(p, up: true, camera: id) } label: { Image(systemName: "plus").frame(width: 14) }.cueKey()
            }
        }
    }

    private func readout(_ t: String) -> some View { ccuReadout(t) }

    private func whiteBalance(_ id: UUID) -> some View {
        let s = ccu.states[id] ?? CCUState()
        return section(L("화이트밸런스"), reset: { ccu.setWhiteBalance(.auto, camera: id) }) {
            if let m = s.whiteBalance {
                modeRow([(L("자동"), CCUWhiteBalance.auto), ("3200K", .indoor), ("5600K", .outdoor), (L("원푸시"), .onePush),
                         (L("수동"), .manual)], m) { ccu.setWhiteBalance($0, camera: id) }
            }
            HStack(alignment: .top, spacing: 26) {
                if let v = s.values[.redGain] {
                    colorKnob("Red", Color(red: 1, green: 0.41, blue: 0.39), v) { ccu.setCoalesced(.redGain, $0, camera: id) }
                }
                if let v = s.values[.blueGain] {
                    colorKnob("Blue", Color(red: 0.38, green: 0.67, blue: 1), v) { ccu.setCoalesced(.blueGain, $0, camera: id) }
                }
                VStack(spacing: 8) {
                    PTZHWLabel("AWB")
                    Button { ccu.onePushWB(camera: id) } label: { Text(L("원푸시")).frame(width: 64, height: 40) }
                        .cueKey(Theme.quickPlay)
                        .help(L("원푸시: 카메라가 지금 흰색을 맞춥니다 (흰 종이를 화면에 채우고 누르세요)"))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func colorKnob(_ label: String, _ color: Color, _ v: Int, _ set: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 8) {
            Text(label.uppercased()).font(.system(size: 12, weight: .bold)).tracking(1.2).foregroundColor(color)
            CCUStepKnob(codes: Array(0...0xFF), value: v, pixelsPerStep: 2, set: set)
                .overlay(Circle().stroke(color.opacity(0.8), lineWidth: 2).padding(-3))
                .onTapGesture(count: 2) { set(0x80) }
                .help(L("위·아래로 끌기 · 더블클릭: 0"))
            readout(CCUScale.label(.redGain, v))
        }
    }

    @ViewBuilder private func ptz(_ i: InputSource) -> some View {
        if i.config.ptz != nil {
            let c = PTZManager.shared.controller(for: i)
            section(L("팬 / 틸트 / 줌")) {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 8) {
                        PTZJoystick(ptz: c).frame(width: 170, height: 170)
                        PTZHWLabel(L("팬 / 틸트"))
                    }
                    VStack(spacing: 8) {
                        PTZZoomFader(ptz: c).frame(width: 56, height: 170)
                        PTZHWLabel(L("줌"))
                    }
                    .frame(maxWidth: .infinity)
                }
                PTZHWLabel(L("프리셋"))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(c.config.presets.prefix(8)) { p in
                        Button { c.recallPreset(p.number) } label: {
                            VStack(spacing: 1) {
                                Text("\(p.number)").font(.system(size: 15, weight: .bold))
                                if !p.name.isEmpty { Text(p.displayName).font(.system(size: 9)).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .cueKey(c.activePreset == p.number ? Theme.quickPlay : nil)
                    }
                    Button { c.home() } label: { Text(L("홈")).frame(maxWidth: .infinity, minHeight: 34) }.cueKey()
                    Button { _ = c.saveNewPreset(name: nil) } label: { Text(L("저장")).frame(maxWidth: .infinity, minHeight: 34) }
                        .cueKey()
                        .help(L("지금 위치를 새 프리셋으로 저장"))
                }
            }
        } else {
            section(L("팬 / 틸트 / 줌")) {
                Text(L("고정 카메라 (PTZ 없음)")).font(.system(size: 11)).foregroundColor(.secondary)
            }
            .opacity(0.4)
        }
    }
}

/// The camera being controlled: orange in the hardware look (red / green are tally), white otherwise.
private var ccuAccent: Color { AppSkin.isMono ? Color(red: 1.0, green: 0.55, blue: 0.12) : .white }

func ccuSection(_ title: String, reset: (() -> Void)? = nil, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 10) {
        HStack {
            Circle().fill(ccuAccent).frame(width: 5, height: 5)
            Text(title.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(1)
            Spacer()
            if let reset { Button(L("초기화"), action: reset).controlSize(.small) }
        }
        Divider()
        content()
    }
    .padding(10)
    .frame(width: 350, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
}

func ccuReadout(_ t: String) -> some View {
    Text(t).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(ccuAccent)
        .frame(minWidth: 62).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.06), lineWidth: 1))
}

/// HongMix Correction: the input's own colour correction (the same values as Input ⚙ › Colour) as CCU knobs.
/// Works on every camera; double-click a knob for its default; undo like the Properties sheet.
private struct CCUCorrection: View {
    @ObservedObject var input: InputSource
    private typealias K = WritableKeyPath<VideoAdjust, Float>
    private let red = Color(red: 1, green: 0.41, blue: 0.39), green = Color(red: 0.4, green: 0.85, blue: 0.45)
    private let blue = Color(red: 0.38, green: 0.67, blue: 1)

    var body: some View {
        VStack(spacing: 10) {
            ccuSection(L("빛"), reset: { reset([\.exposure, \.contrast, \.highlights, \.shadows, \.blacks]) }) {
                grid {
                    knob(L("노출 (EV)"), \.exposure, -3...3, "%+.2f")
                    knob(L("대비"), \.contrast, -100...100, "%+.0f")
                    knob(L("하이라이트"), \.highlights, -100...100, "%+.0f")
                    knob(L("섀도"), \.shadows, -100...100, "%+.0f")
                    knob(L("블랙"), \.blacks, -100...100, "%+.0f")
                }
            }
            ccuSection(L("색"), reset: { reset([\.temperature, \.tint, \.saturation, \.hue]) }) {
                grid {
                    knob(L("색온도"), \.temperature, -100...100, "%+.0f", color: Color(red: 1, green: 0.7, blue: 0.35))
                    knob(L("틴트"), \.tint, -100...100, "%+.0f", color: Color(red: 0.9, green: 0.5, blue: 0.9))
                    knob(L("채도"), \.saturation, 0...2, "%.2f")
                    knob("Hue", \.hue, -180...180, "%+.0f°")
                }
            }
            ccuSection("Lift / Gamma / Gain", reset: { PlacementHistory.push(input); input.adjust.resetColor() }) {
                grid {
                    knob("Gain R", \.gainR, 0...2, "%.2f", color: red)
                    knob("Gain G", \.gainG, 0...2, "%.2f", color: green)
                    knob("Gain B", \.gainB, 0...2, "%.2f", color: blue)
                    knob("Gamma R", \.gammaR, 0.2...3, "%.2f", color: red)
                    knob("Gamma G", \.gammaG, 0.2...3, "%.2f", color: green)
                    knob("Gamma B", \.gammaB, 0.2...3, "%.2f", color: blue)
                    knob("Lift R", \.liftR, -0.5...0.5, "%+.2f", color: red)
                    knob("Lift G", \.liftG, -0.5...0.5, "%+.2f", color: green)
                    knob("Lift B", \.liftB, -0.5...0.5, "%+.2f", color: blue)
                }
            }
            Text(L("LUT 및 키: 입력의 ⚙ › 색 / 키")).font(.system(size: 10)).foregroundColor(.secondary)
        }
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 6) { content() }
    }

    /// One correction value: label, the house slider (groove in the hardware look), value, back to default.
    private func knob(_ label: String, _ kp: K, _ range: ClosedRange<Float>, _ fmt: String, color: Color = Color(white: 0.72)) -> some View {
        let def = VideoAdjust()[keyPath: kp], v = input.adjust[keyPath: kp]
        return HStack(spacing: 8) {
            Text(label.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.7).frame(width: 84, alignment: .leading)
            ReplaySlider(value: Binding(get: { Double(input.adjust[keyPath: kp]) },
                                        set: { PlacementHistory.push(input, coalesce: true); input.adjust[keyPath: kp] = Float($0) }),
                         range: Double(range.lowerBound)...Double(range.upperBound))
            ccuReadout(String(format: fmt, v))
            Button { PlacementHistory.push(input); input.adjust[keyPath: kp] = def } label: {
                Image(systemName: "arrow.counterclockwise").font(.caption).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).opacity(v == def ? 0.3 : 1).help(L("초기값"))
        }
        .frame(height: 26)
    }

    private func reset(_ keys: [K]) {
        PlacementHistory.push(input)
        let d = VideoAdjust()
        for k in keys { input.adjust[keyPath: k] = d[keyPath: k] }
    }
}

/// Iris: the mixer's fader cap in a slot, f-stops beside it (up = more open).
private struct CCUIrisFader: View {
    let value: Int
    let set: (Int) -> Void
    private var codes: [Int] { CCUScale.codes(.iris) }

    var body: some View {
        GeometryReader { g in
            let cap: CGFloat = 22, travel = g.size.height - cap
            let n = CGFloat(max(1, codes.count - 1))
            let k = CGFloat(codes.firstIndex(of: value) ?? 0) / n
            ZStack(alignment: .topLeading) {
                ForEach(Array(codes.enumerated()), id: \.offset) { idx, c in
                    let y = cap / 2 + travel * (1 - CGFloat(idx) / n)
                    if idx % 2 == codes.count % 2 || idx == codes.count - 1 {
                        Text(CCUScale.label(.iris, c).replacingOccurrences(of: "F", with: ""))
                            .font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundColor(Color(white: 0.55))
                            .frame(width: 26, alignment: .trailing).position(x: 13, y: y)
                    }
                    Rectangle().fill(Color.white.opacity(0.22)).frame(width: 10, height: 1).position(x: 35, y: y)
                }
                Capsule().fill(Color.black.opacity(0.85)).frame(width: 6, height: travel)
                    .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                    .position(x: 56, y: g.size.height / 2)
                FaderCap().frame(width: 34, height: cap).position(x: 56, y: cap / 2 + travel * (1 - k))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let f = 1 - min(max((v.location.y - cap / 2) / travel, 0), 1)
                let c = codes[Int((f * n).rounded())]
                if c != value { set(c) }
            })
        }
    }
}

/// A stepped value on the PTZ window's knob: drag up / down (or scroll) moves through the camera's codes.
struct CCUStepKnob: View {
    let codes: [Int]
    let value: Int
    var pixelsPerStep: CGFloat = 12
    let set: (Int) -> Void
    @ViewState private var start: Int?

    var body: some View {
        let i = codes.firstIndex(of: value) ?? 0
        PTZKnobFace(turn: Double(i) / Double(max(1, codes.count - 1)) * 2 - 1)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { v in
                    let s = start ?? i
                    if start == nil { start = i }
                    let n = max(0, min(codes.count - 1, s - Int(v.translation.height / pixelsPerStep)))
                    if codes[n] != value { set(codes[n]) }
                }
                .onEnded { _ in start = nil })
    }
}

/// Keys: 1–9 camera, ←/→ previous / next, Space big, C compare, Esc back to the wall. Ignored while typing.
private struct CCUKeys: NSViewRepresentable {
    let window: CCUWindow

    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.owner = window; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.owner = window }

    final class KeyView: NSView {
        var owner: CCUWindow?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow, let o = self.owner else { return ev }
                if w.firstResponder is NSText { return ev }
                if !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty { return ev }
                if let ch = ev.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) { o.selectCamera(n - 1); return nil }
                switch ev.keyCode {
                case 123: o.stepCamera(-1)
                case 124: o.stepCamera(1)
                case 49: o.toggleSolo()
                case 8: o.toggleCompare()     // C
                case 53: o.backToGrid()
                case 37: o.toggleLock()       // L: PANEL ACTIVE / LOCKED
                default: return ev
                }
                return nil
            }
        }

        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}

/// Tells the CCU window whether it can be seen: NSWindow occlusion covers minimized, hidden (⌘H), another Space
/// and fully covered. Main thread.
private struct CCUOcclusion: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> WatchView { let v = WatchView(); v.changed = changed; return v }
    func updateNSView(_ v: WatchView, context: Context) { v.changed = changed }

    final class WatchView: NSView {
        var changed: ((Bool) -> Void)?
        private weak var watched: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = watched { NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: w) }
            watched = window
            guard let w = window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(occlusion), name: NSWindow.didChangeOcclusionStateNotification, object: w)
            occlusion()
        }

        @objc private func occlusion() {
            guard let w = watched else { return }
            let shown = w.occlusionState.contains(.visible) && !w.isMiniaturized
            DispatchQueue.main.async { [weak self] in self?.changed?(shown) }   // not during a SwiftUI update
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
