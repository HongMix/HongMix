import SwiftUI
import AppKit

struct OutputsSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    var focusKind: OutputKind? = nil
    @ViewState private var selection: UUID? = nil

    init(focusKind: OutputKind? = nil, select: UUID? = nil) {
        self.focusKind = focusKind
        _selection = ViewState(wrappedValue: select)
    }

    /// Each bar gear opens only its own outputs: Record ⚙ → recordings, External ⚙ → NDI + OMT + DeckLink,
    /// Stream ⚙ → streams (incl. SRT return feeds). nil = every output (Tools › All Outputs).
    private var scope: [OutputKind] {
        switch focusKind {
        case .record?: return [.record]
        case .ndi?, .omt?, .decklink?: return OutputKind.external
        case .stream?: return [.stream]
        case nil: return OutputKind.allCases
        }
    }
    private var isExternal: Bool { focusKind?.isExternal == true }
    private var scopedOutputs: [OutputChannel] { engine.outputs.filter { scope.contains($0.config.kind) } }

    private var sheetTitle: String {
        switch focusKind {
        case .record?: return L("녹화 설정")
        case .ndi?, .omt?, .decklink?: return L("외부 출력 설정 (NDI · OMT · DeckLink)")
        case .stream?: return L("스트리밍 설정")
        case nil: return L("출력")
        }
    }

    private var addTitle: String {
        switch focusKind {
        case .record?: return L("녹화 추가")
        case .stream?: return L("스트림 추가")
        case .ndi?, .omt?, .decklink?: return L("외부 출력 추가")
        case nil: return L("출력 추가")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(sheetTitle).font(.headline)
                Spacer()
                Menu {
                    ForEach(scope, id: \.self) { k in
                        Button {
                            var c = OutputConfig.defaultConfig(kind: k)
                            let same = engine.outputs.filter { $0.config.kind == k }.count
                            if same > 0 { c.name += " \(same + 1)" }
                            engine.addOutput(c)
                            selection = c.id
                        } label: {
                            Label(k.label, systemImage: k.symbol)
                        }
                    }
                    if focusKind == nil || focusKind == .stream {
                        Divider()
                        Button {
                            selection = engine.addReturnFeed().id
                        } label: {
                            Label(L("리턴 피드 (SRT, 현장으로 되돌려 보내기)"), systemImage: "arrow.uturn.backward.circle")
                        }
                    }
                } label: {
                    Label(addTitle, systemImage: "plus")
                }
                .fixedSize()
            }
            .padding()

            // Output 2–4 routing only matters for NDI/OMT/DeckLink feeds (and the all-outputs view).
            if focusKind == nil || isExternal {
                BusSourcesBar()
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }

            HSplitView {
                VStack(spacing: 0) {
                    List(selection: $selection) {
                        ForEach(scopedOutputs) { o in
                            OutputRow(output: o).tag(o.id)
                        }
                    }
                    if focusKind == .record { Divider(); EncodeLoadSection().padding(10) }
                    if focusKind == nil || focusKind == .stream {
                        Divider()
                        UploadTotal(outputs: scopedOutputs)
                    }
                }
                .frame(minWidth: focusKind == .stream ? 280 : 300, idealWidth: focusKind == .stream ? 300 : 320, maxWidth: 380)

                Group {
                    if let id = selection, let o = engine.outputs.first(where: { $0.id == id }) {
                        OutputEditor(output: o)
                    } else {
                        Text(L("왼쪽에서 출력을 선택하거나 새로 추가하세요."))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: focusKind == .stream ? 740 : 560)
            }

            HStack {
                Text(Lf("프로그램 포맷: %@ — 출력 포맷을 따로 정하지 않은 출력은 이 포맷으로 나갑니다.", "\(engine.formatLabel)"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button(L("닫기")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(minWidth: 1030, idealWidth: 1060, minHeight: 700, idealHeight: 760)   // 2.9.6: wider list (U11)
        .encodeWarningHost()
        .onAppear {
            guard selection == nil else { return }
            if let k = focusKind {
                // Open the existing output of this kind, or create one (vMix-style "Record ⚙" etc.)
                if let o = scopedOutputs.first(where: { $0.config.kind == k }) ?? scopedOutputs.first {
                    selection = o.id
                } else {
                    let c = OutputConfig.defaultConfig(kind: k)
                    engine.addOutput(c)
                    selection = c.id
                }
            } else {
                selection = scopedOutputs.last?.id
            }
        }
    }
}

/// Output 2–4 source selection (SetOutput2/3/4).
struct BusSourcesBar: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var map = DisplayMap.shared

    var body: some View {
        // Fallback to horizontal scrolling instead of overflowing (and clipping) both sheet edges.
        ViewThatFits(in: .horizontal) {
            bar
            ScrollView(.horizontal, showsIndicators: false) { bar }
        }
    }

    private func pick(_ b: Int, _ src: BusSource) { DelaySourceConfirm.pick(bus: b, src, engine: engine) }

    private var bar: some View {
        HStack(spacing: 12) {
            Text(L("Output 1 = 프로그램")).font(.caption).foregroundColor(.secondary).fixedSize()
            ForEach(2...4, id: \.self) { b in
                HStack(spacing: 4) {
                    Text("Output \(b)").font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                    Menu {
                        Button(L("Output (프로그램)")) { pick(b, .program) }
                        Button(L("Clean (오버레이 제외)")) { pick(b, .clean) }
                        Section(L("Fill & Key (투명 배경, 오버레이만)")) {
                            Button(L("Overlay 알파 (Premultiplied)")) { pick(b, .overlaysAlpha) }
                            Button(L("Overlay 알파 (Straight)")) { pick(b, .overlaysAlphaStraight) }
                        }
                        Button(L("미리보기")) { pick(b, .preview) }
                        if engine.me2 != nil { Button("ME 2") { pick(b, .me(2)) } }
                        Section("MultiView") {
                            ForEach(Array(engine.multiViews.enumerated()), id: \.element.id) { (k, mv) in
                                Button(mv.name) { pick(b, engine.multiViewSource(k)) }
                            }
                        }
                        Section(L("입력")) {
                            ForEach(engine.inputs) { i in
                                Button("\(engine.number(of: i)). \(i.name)") { pick(b, .input(i.id)) }
                            }
                        }
                    } label: {
                        Text(BusSourcesBar.clipped(sourceName(engine.busSources[b - 2])))
                    }
                    .fixedSize()
                    .help(sourceName(engine.busSources[b - 2]))
                    // monitors that follow this output (an aux): they all change with it
                    let follow = map.assignments.values.filter { $0.source == .output(b) }.count
                    if follow > 0 {
                        Text(Lf("모니터 %@대", "\(follow)")).font(.caption).foregroundColor(.secondary).fixedSize()
                            .help(L("이 Output을 따라가는 모니터: Output의 소스를 바꾸면 모두 함께 바뀝니다"))
                    }
                }
            }
            Spacer()
        }
    }

    /// Menu labels are sized to their title; cap long names (e.g. "Input: <long name>") so three
    /// fixed-size menus can't push the bar wider than the sheet.
    static func clipped(_ s: String, max n: Int = 24) -> String {
        guard s.count > n else { return s }
        let head = (n - 1) / 2, tail = n - 1 - head
        return String(s.prefix(head)) + "…" + String(s.suffix(tail))
    }

    private func sourceName(_ s: BusSource) -> String {
        if case .input(let id) = s { return engine.input(withID: id).map { Lf("입력: %@", "\($0.name)") } ?? L("입력 (없음)") }
        if let n = engine.multiViewName(s) { return n }
        return s.label
    }
}

struct OutputRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel
    @AppStorage("outputsShowSource") private var showsSource = false   // 2.9.6 (#129, otiumvisuals): Settings › Appearance; off = the list as before

    /// "Program", "Output 2: Preview", "3. Camera 2", "MultiView": the picture this output sends.
    /// Looks inputs up in `inputsUntracked`, so the row does not redraw whenever any input changes.
    private var source: (text: String, isProgram: Bool) {
        func name(_ src: BusSource) -> String {
            if case .input(let id) = src {
                return engine.inputsUntracked.first { $0.id == id }.map { "\(engine.number(of: $0)). \($0.name)" } ?? L("입력 (없음)")
            }
            if src == .program { return "Program" }
            if let n = engine.multiViewName(src), !n.isEmpty { return n }
            return src.label
        }
        if let src = output.config.source { return (name(src), src == .program) }
        let b = output.config.bus
        guard b > 1, engine.busSources.indices.contains(b - 2) else { return ("Program", true) }
        let src = engine.busSources[b - 2]
        return ("Output \(b): " + name(src), src == .program)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: output.config.kind.symbol)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                // 2.9.6: name and "→ source" wrap instead of "Regr… → Preview" (U11)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(output.config.name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    // what it sends, so five NDI outputs read at a glance (Program in its tally colour)
                    if showsSource {
                        let s = source
                        Text("→ " + s.text).font(.system(size: 11, weight: .semibold))
                            .foregroundColor(s.isProgram ? Theme.program : .secondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                // 2.9.5 (#124): an error wraps (two lines) and the whole text, with FFmpeg's own words, is on hover
                Text(output.message.isEmpty ? output.config.kind.label
                     : String(output.message.split(separator: "\n", maxSplits: 1).first ?? ""))
                    .font(.system(size: 11))
                    // 2.9.6: `health` keeps a reconnecting stream in error colour between tries (was green-ish "연결 중…")
                    .foregroundColor(output.health == .failing ? .red : (output.health == .connecting || (output.running && output.lineSlow) ? .orange : .secondary))
                    .lineLimit(output.health == .failing ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(output.message)
                if !output.statsText.isEmpty {
                    Text(output.statsText)
                        .font(.system(size: 10).monospacedDigit())
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .foregroundColor(.secondary)
                }
                ForEach(output.finishing.filter(\.told)) { f in
                    Text(f.text).font(.system(size: 11).monospacedDigit()).foregroundColor(.orange)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button {
                if output.running { ShowLock.run(L("출력 멈추기")) { if output.running { engine.stopOutput(output) } } } else { engine.clickStart(output) }
            } label: {
                Text(output.running ? L("중지") : L("시작"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 52, height: 24)
                    .background(output.running ? Theme.live : BC.ok)   // start = broadcast green, stop = live red (same in every skin)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .hmBevel(cornerRadius: 5)
                    .overlay {
                        if output.config.kind == .stream && output.running && output.state != Int32(MC_STATE_RUNNING) {
                            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                                let lit = Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                                RoundedRectangle(cornerRadius: 5).fill(lit ? Color.orange : Color.orange.opacity(0.35))
                                    .overlay(Text(L("중지")).font(.system(size: 12, weight: .semibold)).foregroundColor(.white))
                            }
                        }
                    }
            }
            .buttonStyle(.plain)
            .encodeWarning(at: .output(output.id), radius: 5)
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button(L("삭제"), role: .destructive) { engine.removeOutput(output) }.disabled(output.running)      // stop it first
        }
    }
}

struct OutputEditor: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel

    /// OMT's estimated network speed for the size and rate this output sends (the project's own table:
    /// github.com/openmediatransport, Video; half the frame rate = half the speed).
    private var omtRate: (format: String, mbps: Int) {
        let c = output.config, p = engine.format
        let h = c.customFormat ? c.fmtHeight : p.height
        let fps = c.customFormat && c.fmtNum > 0 ? Double(c.fmtNum) / Double(max(1, c.fmtDen)) : p.fps
        let row: [Double] = h <= 720 ? [136, 68, 45] : (h <= 1080 ? [260, 200, 86] : [600, 300, 200])
        let at60 = row[c.omtQuality >= 100 ? 0 : (c.omtQuality >= 50 ? 1 : 2)]
        return ("\(h)p\(Int(fps.rounded()))", Int((at60 * fps / 60).rounded()))
    }
    @ViewState private var deckLinkNames: [String]? = nil   // 2.9.5: nil until read (off main)
    @ViewState private var deckLinkAt = -1      // the saved device's place in it (-1 = not connected)

    /// Video Source as one choice: an Output bus ("bus:n") or a source picked directly ("src:…").
    /// The output shows Program (Output 1, possibly with some overlays left off).
    var showsProgram: Bool {
        if let s = output.config.source { return s.isProgram }
        return output.config.bus == 1
    }

    /// Fill & Key sets the whole Output bus to the overlays' alpha: every other output on that bus changes with it.
    private func pickKeyMode(_ mode: String) {
        func set(bus: Int) {
            var c = output.config
            c.deckLinkAlphaMode = mode; c.deckLinkKey = mode != "none"; c.bus = bus
            output.config = c
        }
        guard mode != output.config.deckLinkAlphaMode else { return }
        guard mode != "none" else { return set(bus: output.config.bus) }
        let bus = output.config.bus == 1 ? 2 : output.config.bus, new: BusSource = mode == "straight" ? .overlaysAlphaStraight : .overlaysAlpha
        let own = output.running && output.config.source == nil && output.config.bus == 1       // it leaves Program itself
        DelaySourceConfirm.ask("Output \(bus)", leaves: (engine.busGoesOut(bus) && engine.leavesDelay(.output(bus), new)) || (own && engine.leavesDelay(.program, new)),
                               to: new, engine: engine, kept: { output.objectWillChange.send() }) {
            set(bus: bus)
            engine.setBusSource(bus, new)
        }
    }

    var sourceChoice: Binding<String> {
        Binding(get: {
            switch output.config.source {
            case .preview?: return "src:preview"
            case .me(let n)?: return "src:me\(n)"
            case .clean?: return "src:clean"
            case .multiview?: return "src:mv"
            case .multiviewID(let id)?: return "src:mv:" + id.uuidString
            case .input(let id)?: return "src:in:" + id.uuidString
            default: return "bus:\(output.config.bus)"
            }
        }, set: { v in
            func pick(_ s: BusSource?, bus: Int? = nil) { output.pick(s, bus: bus ?? output.config.bus, engine: engine) }
            if v.hasPrefix("bus:"), let b = Int(v.dropFirst(4)) { pick(nil, bus: b) }
            else if v == "src:preview" { pick(.preview) }
            else if v.hasPrefix("src:me"), let n = Int(v.dropFirst(6)) { pick(.me(n)) }
            else if v == "src:clean" { pick(.clean) }
            else if v == "src:mv" { pick(.multiview) }
            else if v.hasPrefix("src:mv:"), let id = UUID(uuidString: String(v.dropFirst(7))) { pick(.multiviewID(id)) }
            else if v.hasPrefix("src:in:"), let id = UUID(uuidString: String(v.dropFirst(7))) { pick(.input(id)) }
        })
    }

    @ViewBuilder var sourceItems: some View {
            Section("Output 1–4") {
                ForEach(1...4, id: \.self) { b in
                    Text(b == 1 ? L("Output 1 (프로그램)") : "Output \(b) — \(engine.busSources[b - 2].label)").tag("bus:\(b)")
                }
            }
            Section(L("직접 선택")) {
                Text("Preview").tag("src:preview")
                Text(L("Clean (오버레이 없음)")).tag("src:clean")
                if engine.me2 != nil || output.config.source == .me(2) { Text("ME 2").tag("src:me2") }
                ForEach(Array(engine.multiViews.enumerated()), id: \.element.id) { k, mv in
                    Text(mv.name.isEmpty ? "MultiView \(k + 1)" : mv.name).tag(k == 0 ? "src:mv" : "src:mv:" + mv.id.uuidString)
                }
                ForEach(engine.inputs, id: \.id) { i in
                    Text("\(engine.number(of: i)). \(i.name)").tag("src:in:" + i.id.uuidString)
                }
            }
    }

    @ViewState var routingMore = false

    var body: some View {
        Group {
        if output.config.kind == .stream && !OutputEditor.snapshotLower { streamLayout } else {
        Form {
            if !OutputEditor.snapshotLower {
            TextField(L("이름"), text: $output.config.name)
                .disabled(output.running)
            Section(L("라우팅")) {
                Picker(L("비디오 소스"), selection: sourceChoice) { sourceItems }
                if showsProgram {
                    // a clean feed per output: leave single overlay channels off (lit = shown)
                    LabeledContent(L("오버레이")) {
                        OverlayToggles(hidden: Binding(get: { output.config.source?.hiddenOverlays ?? 0 },
                                                       set: { output.config.source = $0 == 0 ? nil : .programWithout($0) }))
                    }
                }
                Picker(L("오디오 버스"), selection: $output.config.audioBus) {
                    ForEach(AudioBus.all, id: \.self) { b in
                        Text(b == "M" ? "Master" : "Bus \(b)").tag(b)
                    }
                }
                if let note = engine.delayNote(output) {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if output.config.kind == .stream {
                    // the return to a remote studio: everything on Master except what that studio sends
                    Picker(L("믹스마이너스"), selection: $output.config.audioMinusInput) {
                        Text(L("끔")).tag(UUID?.none)
                        ForEach(engine.inputs, id: \.id) { i in
                            Text(String(format: L("Master, %@ 제외"), "\(engine.number(of: i)). \(i.name)")).tag(UUID?.some(i.id))
                        }
                    }
                }
                if !output.isReframed {
                    OrientationControls(orientation: $output.config.orientation)
                }
                if !output.config.orientation.isIdentity && !output.isReframed {
                    Text(output.config.kind == .decklink && output.config.orientation.swapsSize
                         ? L("SDI는 크기가 고정이라 세로 화면은 좌우 여백과 함께 들어갑니다. 다음 시작부터 적용됩니다.")
                         : L("90° / 270°는 세로 화면(예: 1080×1920)으로 내보냅니다. 다음 시작부터 적용됩니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(output.running)
            }
            switch output.config.kind {
            case .stream:
                if !OutputEditor.snapshotLower { Group { streamFields }.disabled(output.running) }
                ReframeSection(output: output)
                streamQualitySection
                ClosedCaptionSection(output: output, captions: engine.captions, feed: engine.closedCaptions)   // 3.0.2 (#143)
                Section { delayRows }.disabled(output.running)
                backupSection.disabled(output.running)
            case .record:
                Group { recordFields }.disabled(output.running)
                ReframeSection(output: output)
                Group { encoderFields }.disabled(output.running)
                ClosedCaptionSection(output: output, captions: engine.captions, feed: engine.closedCaptions)   // 3.0.2 (#143)
            case .ndi:
                Section("NDI") {
                    TextField(L("NDI 소스 이름"), text: $output.config.ndiName)
                    if mc_ndi_available() == 0 {
                        Text(L("NDI 런타임이 설치되어 있지 않습니다.")).foregroundColor(.orange)
                    }
                    Text(L("알파(Fill & Key)를 보내려면 위 비디오 소스를 'Output 2~4'로 하고, 그 Output을 'Overlay 알파'로 지정하세요. NDI는 보통 Straight를 씁니다."))
                        .font(.caption).foregroundColor(.secondary)
                }.disabled(output.running)
                OutputFormatSection(output: output).disabled(output.running)
            case .omt:
                Section("OMT") {
                    TextField(L("다른 PC에 보이는 이름"), text: $output.config.omtName)
                    if MacMediaNames.omt(output.config.omtName) != output.config.omtName {
                        Text(Lf("이름이 길어서 다른 PC에는 \"%@\"(으)로 보입니다.", MacMediaNames.omt(output.config.omtName)))
                            .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Picker(L("화질"), selection: $output.config.omtQuality) {
                        Text(L("높음")).tag(100)
                        Text(L("보통")).tag(50)
                        Text(L("낮음")).tag(1)
                    }
                    LabeledContent(Lf("비트레이트 (%@)", omtRate.format), value: Lf("약 %@ Mbps", "\(omtRate.mbps)"))
                    Text(L("유선 1기가 네트워크를 권합니다. 알파(Fill & Key)를 보내려면 위 비디오 소스의 Output을 'Overlay 알파'로 지정한 뒤 출력을 시작하세요."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    if mc_omt_send_available() == 0 { OMTInstallHint() }
                }.disabled(output.running)
                OutputFormatSection(output: output).disabled(output.running)
            case .decklink:
                Section("DeckLink") {
                    if deckLinkNames == nil {
                        ProgressView().controlSize(.small)
                    } else if deckLinkNames?.isEmpty == true {
                        Label(L("감지된 DeckLink 장치 없음"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                    } else {
                        Picker(L("출력 장치"), selection: Binding(get: { deckLinkAt }, set: { i in
                            guard i >= 0 else { return }
                            let dev = DeckLinkDevice.locate(index: i)
                            var c = output.config
                            (c.deckLinkIndex, c.deckLinkName, c.deckLinkID) = (i, dev?.name ?? "", dev?.id ?? 0)
                            output.config = c
                            deckLinkAt = i
                        })) {
                            if deckLinkAt < 0 { Text(output.config.deckLinkName).tag(-1) }
                            ForEach(Array((deckLinkNames ?? []).enumerated()), id: \.offset) { index, name in
                                Text("\(index + 1). \(name)").tag(index)
                            }
                        }
                    }
                    if deckLinkNames != nil, deckLinkAt < 0, !output.config.deckLinkName.isEmpty {
                        Text(DeckLinkDevice.missing(output.config.deckLinkName))
                            .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(L("기본은 프로그램 포맷과 같은 해상도/프레임레이트입니다. 아래 출력 포맷에서 따로 정할 수 있습니다 (8-bit YUV, 48kHz 2ch)."))
                        // 2.9.5: the driver is asked once when the section shows, off the main thread (was every redraw)
                        .task(id: output.id) {
                            let c = output.config, name = c.deckLinkName, id = c.deckLinkID, index = c.deckLinkIndex
                            let (names, at) = await Task.detached(priority: .utility) {
                                (Self.deckLinkDevices(), DeckLinkDevice.locate(name: name, id: id, index: index)?.index ?? -1)
                            }.value
                            (deckLinkNames, deckLinkAt) = (names, at)
                            if at >= 0, at != output.config.deckLinkIndex, !output.running { output.config.deckLinkIndex = at }     // the formats below are this device's
                        }
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker(L("출력 방식"), selection: Binding(get: { output.config.deckLinkAlphaMode }, set: { pickKeyMode($0) })) {
                        Text(L("일반 영상 (알파 없음)")).tag("none")
                        Text("Fill & Key — Straight").tag("straight")
                        Text("Fill & Key — Premultiplied").tag("premultiplied")
                    }
                    if output.config.deckLinkAlphaMode != "none" {
                        LabeledContent(L("포트 매핑"), value: "SDI 1/A = Fill · SDI 2/B = Key")
                        Label(output.running ? L("FILL+KEY LIVE") : L("Fill & Key 준비됨"),
                              systemImage: output.running ? "dot.radiowaves.left.and.right" : "link.circle")
                            .foregroundColor(output.running ? .green : .secondary)
                        Text(L("선택한 Output 버스를 알파 출력으로 자동 설정합니다. 외부 키를 지원하는 카드만 가능하며, Duo 2·Quad 2는 Desktop Video Setup에서 SDI 1·2를 묶어야 합니다."))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }.disabled(output.running)
                OutputFormatSection(output: output).disabled(output.running)
            }
            if output.config.kind == .record, !output.lastFile.isEmpty {
                Button(L("Finder에서 보기")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: output.lastFile)])
                }
            }
            HStack {
                Spacer()
                Button(role: .destructive) {
                    engine.removeOutput(output)
                } label: {
                    Text(L("이 출력 삭제"))
                }
            }
            .disabled(output.running)
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
        }
        }
        .overlay(alignment: .top) {
            if output.running {
                Text(L("실행 중에는 설정을 바꿀 수 없습니다"))
                    .font(.caption)
                    .padding(6)
                    .background(Color.orange.opacity(0.3))
                    .clipShape(Capsule())
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder private var streamFields: some View {
        Section(L("대상")) {
            LabeledContent(L("프로토콜")) {
                HStack(spacing: 8) {
                    Picker("", selection: $output.config.proto) {
                        Text(StreamProtocol.rtmp.label).tag(StreamProtocol.rtmp)
                        Text(StreamProtocol.srt.label).tag(StreamProtocol.srt)
                        if output.config.proto == .custom { Text(StreamProtocol.custom.label).tag(StreamProtocol.custom) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Menu(L("⋯ 고급")) {
                        Button(StreamProtocol.custom.label) { output.config.proto = .custom }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            switch output.config.proto {
            case .rtmp:
                PlatformPicker(output: output)
                HStack(alignment: .top, spacing: 14) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            Text(L("서버 URL")).gridColumnAlignment(.trailing)
                            TextField("", text: $output.config.rtmpServer, prompt: Text("rtmp://… / rtmps://…")).labelsHidden()
                        }
                        GridRow {
                            Text(L("스트림 키"))
                            SecureField("", text: $output.config.streamKey).labelsHidden()
                        }
                        GridRow {
                            Text(L("사용자 이름 (선택)"))
                            TextField("", text: $output.config.rtmpUsername).labelsHidden()
                        }
                        GridRow {
                            Color.clear.frame(width: 1, height: 1)
                            Toggle(L("TLS 인증서 확인 (RTMPS/HTTPS)"), isOn: $output.config.verifyTLS)
                                .help(L("끄면 서버 인증서를 확인하지 않습니다. 자체 서명 서버처럼 마지막 수단일 때만 끄세요."))
                        }
                        GridRow {
                            Text(L("비밀번호 (선택)"))
                            SecureField("", text: $output.config.rtmpPassword).labelsHidden()
                        }
                        if let p = output.config.platform, output.config.rtmpServer.trimmingCharacters(in: .whitespaces).isEmpty {
                            GridRow {
                                Color.clear.frame(width: 1, height: 1)
                                Label(p.server.isEmpty ? Lf("%@ 서버 주소는 계정·방송마다 다릅니다 — 대시보드에서 서버 URL을 복사해 넣으세요.", p.name)
                                                       : L("서버 URL을 입력하세요."),
                                      systemImage: "info.circle")
                                    .font(.caption).foregroundColor(.orange)
                            }
                        }
                    }
                    if let p = output.config.platform {
                        PlatformInfoCard(platform: p)
                    }
                }
                .padding(.vertical, 2)
            case .srt:
                Picker(L("모드"), selection: $output.config.srtMode) {
                    Text(L("콜러 (상대에게 접속)")).tag("caller")
                    Text(L("리스너 (접속 대기)")).tag("listener")
                }
                if output.config.srtMode == "caller" {
                    TextField(L("호스트"), text: $output.config.srtHost)
                }
                NumberField(L("포트"), value: $output.config.srtPort, in: 1...65535)
                NumberField(L("지연 (latency)"), value: $output.config.srtLatencyMs, in: 20...8000, unit: "ms")
                SecureField(L("암호 (선택, 10자 이상)"), text: $output.config.srtPassphrase)
                if output.config.srtPassphraseBad { Text(L("SRT 암호는 10–79자여야 합니다")).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
                TextField(L("Stream ID (선택)"), text: $output.config.srtStreamID)
            case .custom:
                TextField("URL", text: $output.config.customURL)
                Text(L("예: srt://host:port?mode=caller, rtmp://…, udp://239.0.0.1:5000?pkt_size=1316"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Text(maskedURL)
                .font(.caption.monospaced())
                .foregroundColor(.secondary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder var backupSection: some View {
        Section(L("이중 경로 (백업 송출)")) {
            HStack {
                Button(L("보조 경로 추가")) { engine.addBackupPath(of: output) }
                    .fixedSize()
                Text(L("같은 설정의 출력을 하나 더 만듭니다 — 다른 서버/회선(예: SRT 두 번째 주소, YouTube 백업 URL)을 넣으면 Stream 버튼 한 번으로 두 경로가 동시에 나갑니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    var maskedURL: String {
        let url = output.config.streamURL()
        var masked = url
        if !output.config.streamKey.isEmpty {
            masked = masked.replacingOccurrences(of: output.config.streamKey, with: "••••")
        }
        if !output.config.srtPassphrase.isEmpty {
            masked = masked.replacingOccurrences(of: output.config.srtPassphrase, with: "••••")
        }
        return masked
    }

    @ViewBuilder private var recordFields: some View {
        Section(L("녹화")) {
            HStack {
                TextField(L("폴더"), text: $output.config.recordFolder)
                Button(L("선택…")) {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true
                    p.canChooseFiles = false
                    p.canCreateDirectories = true
                    if p.runModal() == .OK, let u = p.url { output.config.recordFolder = u.path }
                }
            }
            DiskTestRow(folder: output.config.recordFolder)
            Picker(L("컨테이너"), selection: output.config.videoCodec == "prores" ? .constant("mov") : $output.config.recordContainer) {   // ProRes is always MOV
                Text("MOV").tag("mov")
                Text("MP4").tag("mp4")
                Text(L("MPEG-TS (중단에 강함)")).tag("ts")
            }
            .disabled(output.config.videoCodec == "prores")
            // own size / frame rate (e.g. a 4K project recorded as 1080p)
            Picker(L("녹화 해상도"), selection: $output.config.outHeight) {
                Text(Lf("프로젝트와 같게 (%@p)", "\(engine.format.height)")).tag(0)
                ForEach([2160, 1440, 1080, 720, 540].filter { $0 < engine.format.height }, id: \.self) { h in
                    Text("\(h)p").tag(h)
                }
            }
            if engine.format.fps >= 47.9 {
                Picker(L("녹화 프레임레이트"), selection: $output.config.fpsDivisor) {
                    Text(Lf("프로젝트와 같게 (%@)", CanvasFormat.rateLabel(engine.format.fps))).tag(1)
                    Text(Lf("절반 (%@)", CanvasFormat.rateLabel(engine.format.fps / 2))).tag(2)
                }
            }
            NumberField(L("새 파일 분할"), value: $output.config.splitMinutes, in: 0...240,
                        unit: output.config.splitMinutes == 0 ? L("분 · 0 = 끔") : L("분마다"), step: 5)
        }
        RecordingSafetySection(output: output, safety: engine.recordingSafety)
        Section(L("멀티트랙 오디오")) {
            HStack(spacing: 6) {
                Group {
                    Text(L("트랙 1:")).foregroundColor(.secondary)
                    Text(output.config.audioBus == "M" ? "Master" : "Bus \(output.config.audioBus)").fontWeight(.semibold)
                    Text(L("· 추가 트랙:")).foregroundColor(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                ForEach(AudioBus.all, id: \.self) { b in
                    Toggle(b, isOn: Binding(get: { output.config.extraAudioBuses.uppercased().contains(b) },
                                            set: { on in
                                                var s = output.config.extraAudioBuses.uppercased().filter { String($0) != b }
                                                if on { s += b }
                                                output.config.extraAudioBuses = AudioBus.all.filter { s.contains($0) }.joined()
                                            }))
                    .toggleStyle(.button)
                }
            }
            if !output.config.extraBusIndices.isEmpty {
                Text(Lf("파일에 오디오 트랙 %@개가 들어갑니다: 1 = %@, %@", "\(output.config.extraBusIndices.count + 1)",
                        output.config.audioBus == "M" ? "Master" : output.config.audioBus,
                        output.config.extraBusIndices.enumerated().map { "\($0.offset + 2) = \(AudioBus.all[$0.element] == "M" ? "Master" : AudioBus.all[$0.element])" }.joined(separator: ", ")))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text(L("버스(마이크만, 음악만 …)를 각각 별도 트랙으로 녹화해 편집에서 다시 믹스할 수 있습니다. MOV/MP4/TS 모두 지원."))
                    .font(.caption).foregroundColor(.secondary)
            }
            if output.config.audioBus == "M", !output.config.extraBusIndices.isEmpty, engine.showsDelay(output) {
                Text(L("이 녹화는 리플레이 지연 화면입니다. 버스는 실시간이라, 추가 트랙에도 트랙 1과 같은 소리가 들어갑니다."))
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var encoderFields: some View {
        Section(L("인코딩")) {
            Picker(L("비디오 코덱"), selection: $output.config.videoCodec) {
                Text("H.264").tag("h264")
                Text("HEVC (H.265)").tag("hevc")
                if output.config.kind == .record { Text("ProRes 422").tag("prores") }
            }
            if output.config.videoCodec != "prores" {
                NumberField(L("비디오 비트레이트"), value: $output.config.videoKbps, in: 500...100000, unit: "kbps")
                if output.config.kind == .stream {
                    Picker(L("비트레이트 방식"), selection: $output.config.cbr) {
                        Text("VBR").tag(false)
                        Text(L("CBR (고정)")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(output.config.cbr
                         ? L("설정한 비트레이트를 지킵니다. 인터넷이 느려져도 낮추지 않습니다.")
                         : L("설정한 비트레이트에 맞춰 보냅니다. 인터넷이 느려지면 화질을 낮출 수 있습니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
                DecimalField(L("키프레임 간격"), value: $output.config.keyintSeconds, in: 1...10, unit: L("초"), step: 1)
            }
            Picker(L("오디오 비트레이트 (AAC)"), selection: $output.config.audioKbps) {
                ForEach([96, 128, 160, 192, 256, 320], id: \.self) { Text("\($0) kbps").tag($0) }
            }
            Toggle(L("하드웨어 인코더 (VideoToolbox) 우선"), isOn: $output.config.hardwareEncoder)
            if output.config.kind == .record { delayRows }
        }
    }

    /// Test hook (SnapshotView "stream-…-lower"): leave out the sections above 화면 so the rest fits a window.
    static var snapshotLower = false

    @ViewBuilder var delayRows: some View {
        Picker(L("방송 딜레이"), selection: $output.config.delaySeconds) {
            Text(L("끔 (실시간)")).tag(0)
            ForEach(OutputEditor.delayChoices(including: output.config.delaySeconds), id: \.self) { s in
                Text(OutputEditor.delayLabel(s)).tag(s)
            }
        }
        if output.config.delaySeconds > 0 {
            Picker(L("딜레이 보관 위치"), selection: $output.config.delayStorage) {
                Text(L("자동 (1분 이하 메모리, 그 이상 디스크)")).tag("auto")
                Text(L("메모리")).tag("memory")
                Text(L("디스크 (SSD)")).tag("disk")
            }
            if output.config.delayUsesDisk {
                HStack {
                    Text(output.config.delayFolder.isEmpty ? L("기본 위치 (캐시 폴더)") : output.config.delayFolder)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(L("폴더 선택…")) {
                        let p = NSOpenPanel()
                        p.canChooseDirectories = true
                        p.canChooseFiles = false
                        p.canCreateDirectories = true
                        if p.runModal() == .OK, let u = p.url { output.config.delayFolder = u.path }
                    }
                    if !output.config.delayFolder.isEmpty {
                        Button(L("기본값")) { output.config.delayFolder = "" }
                    }
                }
            }
            Text(output.config.delaySummary(format: engine.format))
                .font(.caption).monospacedDigit()
                .foregroundColor(output.config.delaySummary(format: engine.format).hasSuffix(L("공간 부족!")) ? .orange : .secondary)
            Text(L("인코딩된 영상을 그만큼 늦게 내보냅니다 (화질 손실 없음). 디스크 방식은 1분 단위 조각 파일에 쌓고 내보낸 조각은 바로 지웁니다. 방송 중 디스크가 차면 이후 구간은 메모리로 이어 가고, 위쪽 DUMP 버튼으로 딜레이 구간을 버리고 즉시 실시간으로 넘어갈 수 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    static let delayPresets = [5, 10, 15, 30, 60, 120, 300, 600, 900, 1200, 1800, 2700, 3600, 5400, 7200, 10800, 14400, 21600]

    /// Presets plus the current value (e.g. set through the API) so the picker never shows blank.
    static func delayChoices(including v: Int) -> [Int] {
        v > 0 && !delayPresets.contains(v) ? (delayPresets + [v]).sorted() : delayPresets
    }

    static func delayLabel(_ s: Int) -> String {
        if s < 60 { return Lf("%@초", "\(s)") }
        if s >= 3600 && s % 3600 == 0 { return Lf("%@시간", "\(s / 3600)") }
        return Lf("%@분", "\(s / 60)")
    }

    nonisolated private static func deckLinkDevices() -> [String] {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = mc_decklink_list(&buf, Int32(buf.count))
        guard n > 0 else { return [] }
        return String(cString: buf).split(whereSeparator: \.isNewline).map(String.init)
    }
}

struct SettingsView: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage("ndiExtraIPs") private var ndiExtraIPs = ""
    @AppStorage(NDITransport.key) private var ndiConnection = "auto"
    @ViewState private var formatMessage = ""

    var body: some View {
        TabView {
            Form {
                CanvasPicker(formatMessage: $formatMessage)
                if !formatMessage.isEmpty {
                    Text(formatMessage).foregroundColor(.orange)
                }
                Text(L("입력은 해상도/비율과 관계없이 프로그램 포맷에 맞춰 레터박스로 스케일됩니다."))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)
            .tabItem { Label(L("비디오"), systemImage: "film") }

            Form {
                TextField(L("NDI 추가 검색 IP (쉼표로 구분)"), text: $ndiExtraIPs)
                    .onSubmit { mc_ndi_set_extra_ips(ndiExtraIPs) }
                Text(L("다른 서브넷/원격지의 NDI 장비 IP를 입력하면 mDNS 없이도 소스를 찾습니다."))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Picker(L("NDI 연결 방식"), selection: $ndiConnection) {
                    Text(L("자동 선택")).tag("auto")
                    Text(L("TCP만")).tag("tcp")
                }
                Text(L("수신 장비가 HongMix를 찾는데 화면이 검으면 ‘TCP만’을 고르세요. HongMix를 다음에 켤 때부터 적용됩니다."))
                    .font(.caption)
                    .foregroundColor(.secondary)
                LabeledContent(L("NDI 런타임"), value: String(cString: mc_ndi_version()))
                LabeledContent(L("웹 브라우저 엔진"), value: mc_web_available() == 0 ? L("Safari/WebKit (내장 엔진 없음)")
                               : ChromiumLoad.afterRestart ? L("Chromium (다시 시작하면 사용)") : String(cString: mc_web_version()))
                LabeledContent("DeckLink", value: mc_decklink_available() != 0 ? L("사용 가능") : L("없음"))
                LabeledContent(L("웹 리모트 / API"), value: engine.apiStatus)
                Text(L("원격 제어·웹 링크·포트는 설정 › 웹 서버에 있습니다.")).font(.caption).foregroundColor(.secondary)
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)
            .tabItem { Label(L("네트워크"), systemImage: "network") }

            WebServerSettings()
                .tabItem { Label(L("웹 서버"), systemImage: "globe") }

            BlackmagicSettings()
                .tabItem { Label(L("블랙매직"), systemImage: "server.rack") }

            GeneralSettings()
                .tabItem { Label(L("일반"), systemImage: "gearshape") }

            AppearanceSettings()
                .tabItem { Label(L("화면 모양"), systemImage: "paintbrush") }

            StorageSettings()
                .tabItem { Label(L("저장 공간"), systemImage: "internaldrive") }

            EngineOptionsSettings()
                .tabItem { Label(L("엔진"), systemImage: "cpu") }

            ME2Settings()
                .tabItem { Label("ME 2", systemImage: "rectangle.on.rectangle") }

            AboutView()
                .tabItem { Label(L("정보"), systemImage: "info.circle") }

            ShortcutsEditor()
                .tabItem { Label(L("단축키"), systemImage: "keyboard") }

            MIDISettingsView(midi: engine.midi)
                .tabItem { Label("MIDI", systemImage: "pianokeys") }
        }
        .frame(width: 860, height: 520)
    }
}

/// Settings › Network › Remote control: off by default — ports 8088/8099 open only when turned on.
struct RemoteControlSection: View {
    @ViewState private var tcpRuleTick = 0
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(APIAccess.modeKey) private var apiMode = "lan"
    @AppStorage(APIAccess.passwordKey) private var apiPassword = ""
    @AppStorage(APIAccess.allowKey) private var apiAllowed = ""
    @AppStorage(APIAccess.webPagesKey) private var webPages = false
    @AppStorage(APIAccess.typedCommandsKey) private var typedCommands = false
    @ViewState private var apiEnabled = APIAccess.enabled

    var body: some View {
        Section(L("원격 제어 (웹 리모트 · API 8088 · Companion 8099)")) {
            Toggle(L("원격 제어 켜기"), isOn: Binding(get: { apiEnabled }, set: { on in
                apiEnabled = on
                UserDefaults.standard.set(on, forKey: APIAccess.enabledKey)
                if on && apiMode == "off" { apiMode = "lan" }
                engine.applyRemoteControl()
            }))
            Text(L("Companion·Stream Deck·웹 리모트·휴대폰으로 조작할 때만 켜세요. 끄면 8088·8099 포트를 아예 열지 않아 같은 네트워크의 다른 기기가 HongMix를 조작할 수 없습니다."))
                .font(.caption).foregroundColor(.secondary)
            if apiEnabled {
                Picker(L("허용"), selection: $apiMode) {
                    Text(L("같은 네트워크의 장비 (Companion·Stream Deck·휴대폰)")).tag("lan")
                    Text(L("링크만 (사회자·Video Cue·오디오 믹서 링크, 탤리)")).tag("links")
                    Text(L("이 맥에서만")).tag("local")
                }
                .onChange(of: apiMode) { _, _ in engine.applyRemoteControl() }
                if apiMode == "links" {
                    Text(L("링크만: 다른 기기는 키가 있는 링크와 탤리만 열 수 있습니다. Companion·Stream Deck·웹 리모트를 다른 기기에서 쓰려면 '같은 네트워크의 장비'를 고르세요."))
                        .font(.caption).foregroundColor(.secondary)
                }
                if apiMode == "local" {
                    Text(L("이 맥에서만: 휴대폰·아이패드·다른 컴퓨터에서는 웹 리모트가 열리지 않습니다. 휴대폰으로 쓰려면 '같은 네트워크의 장비'를 고르세요."))
                        .font(.caption).foregroundColor(.orange)
                } else {
                    TextField(L("허용할 IP만 (쉼표로 구분, 비우면 모두)"), text: $apiAllowed)
                        .onChange(of: apiAllowed) { _, _ in engine.applyRemoteControl() }
                }
                SecureField(L("웹/HTTP 비밀번호 (비우면 없음)"), text: $apiPassword)
                Toggle(L("비밀번호가 있으면 TCP 8099도 이 맥과 허용한 IP에서만"), isOn: Binding(
                    get: { APIAccess.tcpNeedsList },
                    set: { UserDefaults.standard.set($0, forKey: APIAccess.tcpNeedsListKey); tcpRuleTick += 1 }))
                    .id(tcpRuleTick)
                Text(APIAccess.tcpNeedsList ? L("다른 웹사이트가 브라우저를 통해 명령을 보내는 것은 항상 차단됩니다. 비밀번호를 정하면 웹 리모트·HTTP API 접속 때 묻습니다(사용자 이름은 아무거나). 카메라 탤리(/tally)는 보기만 할 수 있어 비밀번호 없이 열립니다. TCP 8099(TCP API)는 비밀번호를 물을 수 없어서, 비밀번호를 정하면 이 맥과 허용한 IP에서만 열립니다. 바꾼 설정은 바로 적용됩니다.") : L("다른 웹사이트가 브라우저를 통해 명령을 보내는 것은 항상 차단됩니다. 비밀번호를 정하면 웹 리모트·HTTP API 접속 때 묻습니다(사용자 이름은 아무거나). 카메라 탤리(/tally)는 보기만 할 수 있어 비밀번호 없이 열립니다. TCP 8099(TCP API)는 IP 제한만 적용됩니다. 바꾼 설정은 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                TCPWarning(apiMode: apiMode, apiPassword: apiPassword, apiAllowed: apiAllowed, tick: $tcpRuleTick)
                TCPSignInControls(apiPassword: apiPassword)
                Toggle(L("웹페이지 연결 허용 (이 맥의 브라우저, 비밀번호 필요)"), isOn: $webPages)
                if webPages {
                    HStack {
                        if apiPassword.isEmpty {
                            Button(L("키 생성")) {
                                // 32 characters from 62: plenty against guessing, and it survives copy/paste
                                let c = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
                                apiPassword = String((0..<32).map { _ in c.randomElement()! })
                            }
                        } else {
                            Button(L("키 복사")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(apiPassword, forType: .string)
                            }
                        }
                    }
                    Text(apiPassword.isEmpty
                         ? L("먼저 비밀번호를 정하거나 키를 생성하세요. 비밀번호가 없으면 웹페이지는 연결할 수 없습니다.")
                         : L("이 맥의 브라우저에서 연 웹페이지(예: 웨비나 플랫폼)가 이 비밀번호를 X-HongMix-Key 헤더로 보내면 HongMix를 조작할 수 있습니다. 다른 기기의 브라우저는 안 됩니다. 비밀번호가 5번 틀리면 1분 동안 막습니다."))
                        .font(.caption).foregroundColor(apiPassword.isEmpty ? .orange : .secondary)
                }
                Toggle(L("브라우저 주소창·즐겨찾기로 보낸 명령 허용"), isOn: $typedCommands)
                Text(L("끄면 브라우저에서는 웹 리모트로만 명령을 보낼 수 있습니다. Companion·Stream Deck·스크립트는 그대로 됩니다. 명령 주소를 즐겨찾기로 쓸 때만 켜세요."))
                    .font(.caption).foregroundColor(.secondary)
                LabeledContent(L("상태"), value: engine.apiStatus)
            }
        }
    }
}

/// 2.9.4: password set, TCP 8099 open to the whole network: say so and offer the fixes. "Allow the devices
/// connected now" keeps a Companion that is already working (its address goes on a TCP-only list).
private struct TCPWarning: View {
    @Environment(SwitcherEngine.self) var engine
    let apiMode: String
    let apiPassword: String
    let apiAllowed: String
    @Binding var tick: Int
    @AppStorage(APIAccess.tcpWarnKeptKey) private var kept = false

    var body: some View {
        let _ = tick
        if APIAccess.tcpOpenWithPassword {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("⚠︎ TCP 8099는 비밀번호 없이 열려 있습니다"))
                    .font(.callout.weight(.semibold)).foregroundColor(.orange)
                Text(L("TCP 8099로 붙는 도구는 비밀번호를 보낼 수 없어, 같은 네트워크의 어떤 기기든 8099로 HongMix를 조작할 수 있습니다. Companion은 HongMix 모듈(HTTP, 비밀번호 지원)을 쓰세요."))
                    .font(.caption).foregroundColor(.secondary)
                Ticker(every: 2) { _ in
                    let peers = engine.tcpAPI.remotePeers
                    VStack(alignment: .leading, spacing: 6) {
                        Text(peers.isEmpty ? L("지금 연결된 다른 기기: 없음")
                                           : Lf("지금 연결된 다른 기기: %@", SnapshotPrivacy.text(peers.joined(separator: ", "))))
                            .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        HStack {
                            Button(L("지금 연결된 기기만 허용 (추천)")) {
                                // added to the list (a device allowed earlier stays allowed)
                                let all = Array(Set(APIAccess.tcpAllowed + peers)).sorted()
                                UserDefaults.standard.set(all.joined(separator: ", "), forKey: APIAccess.tcpAllowKey)
                                UserDefaults.standard.set(true, forKey: APIAccess.tcpNeedsListKey)
                                tick += 1
                            }
                            .disabled(peers.isEmpty)
                            Button(L("이 맥에서만")) {
                                UserDefaults.standard.set("", forKey: APIAccess.tcpAllowKey)
                                UserDefaults.standard.set(true, forKey: APIAccess.tcpNeedsListKey)
                                tick += 1
                            }
                            Button(kept ? L("경고 다시 보기") : L("그대로 두기")) { kept.toggle() }
                        }
                    }
                }
                Text(L("이미 연결된 기기는 끊지 않습니다. 새로 연결할 때부터 적용됩니다."))
                    .font(.caption2).foregroundColor(.secondary)
            }
            .padding(.vertical, 2)
        } else if APIAccess.tcpNeedsList {
            VStack(alignment: .leading, spacing: 6) {
                if !APIAccess.tcpAllowed.isEmpty {
                    Text(Lf("TCP 8099만 허용한 기기: %@", SnapshotPrivacy.text(APIAccess.tcpAllowed.joined(separator: ", "))))
                        .font(.caption).foregroundColor(.secondary)
                }
                // after 3.0.2: the rule is on by itself once a password is set: a tool that is connected now would not
                // get in again, so it is offered here before that happens in a show
                if APIAccess.enabled && apiMode == "lan" && !apiPassword.isEmpty {
                    Ticker(every: 2) { _ in
                        let ok = Set(APIAccess.allowed + APIAccess.tcpAllowed)
                        let left = engine.tcpAPI.remotePeers.filter { !ok.contains($0) }
                        if !left.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Lf("⚠︎ TCP 8099로 연결된 %@은(는) 허용 목록에 없어, 끊기면 다시 연결되지 않습니다.",
                                        SnapshotPrivacy.text(left.joined(separator: ", "))))
                                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                                Button(L("이 기기 허용")) {
                                    let all = Array(Set(APIAccess.tcpAllowed + left)).sorted()
                                    UserDefaults.standard.set(all.joined(separator: ", "), forKey: APIAccess.tcpAllowKey)
                                    tick += 1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// after 3.0.2: under every "turn remote control on" button next to a link: what other devices will be able to open.
struct LinkButtonNote: View {
    var body: some View {
        Text(APIAccess.linkButtonOpensLinksOnly
             ? L("켜면 다른 기기는 링크와 탤리만 열 수 있습니다. Companion·웹 리모트도 쓰려면 설정 › 웹 서버에서 바꾸세요.")
             : L("켜면 전에 정한 범위대로 열립니다 (설정 › 웹 서버)."))
            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Overlay channels 1–8 as small keys: lit = on this output, dark = left off (a clean feed per output).
struct OverlayToggles: View {
    @Binding var hidden: UInt8

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<8, id: \.self) { i in
                let off = hidden & UInt8(1 << i) != 0
                Button { hidden ^= UInt8(1 << i) } label: {
                    Text("\(i + 1)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                        .frame(width: 22, height: 20)
                        .foregroundColor(off ? .secondary : .white)
                        .background(off ? Color.black.opacity(0.25) : Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(off ? RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5), lineWidth: 1) : nil)
                }
                .buttonStyle(.plain)
                .help(off ? Lf("오버레이 %@: 이 출력에서 꺼짐 (누르면 켜기)", "\(i + 1)") : Lf("오버레이 %@: 이 출력에 보임 (누르면 끄기)", "\(i + 1)"))
            }
        }
    }
}

/// Rotation (0 / 90 / 180 / 270°) and mirroring of an output's picture.
struct OrientationControls: View {
    @Binding var orientation: OutputOrientation
    var compact = false

    var body: some View {
        if compact {
            Menu {
                Picker(L("회전"), selection: $orientation.rotation) {
                    ForEach(OutputOrientation.rotations, id: \.self) { Text("\($0)°").tag($0) }
                }
                Toggle(L("좌우 반전"), isOn: $orientation.flipH)
                Toggle(L("상하 반전"), isOn: $orientation.flipV)
            } label: {
                Image(systemName: orientation.isIdentity ? "rotate.right" : "rotate.right.fill")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(Lf("회전 · 반전: %@", orientation.label))
        } else {
            Picker(L("회전"), selection: $orientation.rotation) {
                ForEach(OutputOrientation.rotations, id: \.self) { Text("\($0)°").tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Toggle(L("좌우 반전"), isOn: $orientation.flipH)
                Toggle(L("상하 반전"), isOn: $orientation.flipV)
            }
        }
    }
}

/// Settings › Video: canvas (resolution) and frame rate, as two choices; "Custom…" for any size.
struct CanvasPicker: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var formatMessage: String
    /// Screenshots (UISnapshots "videosettings"): the frame-rate choices as a list instead of a menu.
    var expandedRates = false
    @ViewState private var custom = false
    @ViewState private var cw = 1920
    @ViewState private var ch = 1080

    private func apply(_ w: Int, _ h: Int, _ num: Int, _ den: Int) {
        let f = VideoFormat.make(width: w, height: h, fpsNum: num, fpsDen: den)
        // the decks that go to the main Mac start again with another format
        MacMedia.shared.sub.careful({ formatMessage = engine.setFormat(f) ? "" : L("출력을 모두 중지한 뒤 포맷을 바꿀 수 있습니다.") })
    }

    var body: some View {
        let f = engine.format
        let listed = CanvasFormat.size(width: f.width, height: f.height)
        Picker(L("캔버스 크기"), selection: Binding<String>(
            get: { custom || listed == nil ? "custom" : "\(f.width)x\(f.height)" },
            set: { v in
                if v == "custom" { custom = true; cw = f.width; ch = f.height; return }
                custom = false
                let p = v.split(separator: "x").compactMap { Int($0) }
                if p.count == 2 { apply(p[0], p[1], f.fpsNum, f.fpsDen) }
            })) {
            ForEach(Array(CanvasFormat.sizes.enumerated()), id: \.offset) { k, group in
                if k > 0 { Divider() }
                ForEach(group, id: \.self) { s in
                    Text("\(s.name) (\(s.width)×\(s.height))" + (s.height > s.width ? " · " + L("실험적") : "")).tag("\(s.width)x\(s.height)")
                }
            }
            Divider()
            Text(L("사용자 지정…")).tag("custom")
        }
        if custom || listed == nil {
            HStack {
                TextField(L("너비"), value: $cw, format: .number.grouping(.never)).frame(width: 80)
                Text("×")
                TextField(L("높이"), value: $ch, format: .number.grouping(.never)).frame(width: 80)
                Button(L("적용")) { apply(cw, ch, f.fpsNum, f.fpsDen); cw = engine.format.width; ch = engine.format.height }
                Spacer()
            }
            Text(L("짝수 픽셀, 한 변 160~7680, 전체 픽셀은 UHD(3840×2160) 이하로 줄여 맞춥니다. 16:9가 아니면 화면의 모니터에는 위아래나 좌우에 검은 여백이 보입니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        if f.height > f.width {
            Text(L("세로 캔버스는 실험적입니다: 입력 위치 편집 상자가 실제 화면과 어긋날 수 있습니다."))
                .font(.caption).foregroundColor(.orange)
        }
        if expandedRates { ratePicker(f).pickerStyle(.radioGroup) } else { ratePicker(f) }
        // 2.8.9: progressive / interlaced (DeckLink and NDI only)
        let allowed = CanvasFormat.interlaceAllowed(width: f.width, height: f.height, num: f.fpsNum, den: f.fpsDen)
        Picker(L("주사 방식"), selection: Binding<String>(
            get: { engine.scanInterlaced ? "i" : "p" },
            set: { v in
                formatMessage = engine.setInterlaced(v == "i") ? "" : L("출력을 모두 중지한 뒤 포맷을 바꿀 수 있습니다.")
            })) {
            Text(L("프로그레시브 (p)")).tag("p")
            Text(L("인터레이스 (i)")).tag("i")
        }
        .disabled(!allowed)
        Text(allowed
             ? Lf("지금 포맷: %@. 인터레이스는 DeckLink·NDI 출력에만 적용됩니다(필드 레이트 = 위 프레임레이트, 필드 두 개를 한 프레임으로). 녹화·스트림·MultiView는 같은 레이트의 프로그레시브로 나갑니다.", engine.formatLabel)
             : L("인터레이스는 1080 (50·59.94·60), NTSC 720×480 (59.94, NDI만), PAL 720×576 (50)에서만 고를 수 있습니다."))
            .font(.caption).foregroundColor(.secondary)
    }

    private func ratePicker(_ f: VideoFormat) -> some View {
            Picker(L("프레임레이트"), selection: Binding<String>(
                get: { "\(f.fpsNum)/\(f.fpsDen)" },
                set: { v in
                    let p = v.split(separator: "/").compactMap { Int($0) }
                    if p.count == 2 { apply(f.width, f.height, p[0], p[1]) }
                })) {
                ForEach(CanvasFormat.rates, id: \.self) { r in Text(Self.rateMenuName(r)).tag("\(r.num)/\(r.den)") }
            }
    }

    /// Frame-rate menu entries with a short note (badges and headers keep the bare number).
    static func rateMenuName(_ r: CanvasFormat.Rate) -> String {
        let n = CanvasFormat.rateLabel(num: r.num, den: r.den)
        let note: String
        switch n {
        case "23.976": note = L("24p NTSC · 영화")
        case "24": note = L("24p 정수")
        case "25", "50": note = "PAL"
        case "29.97", "59.94": note = "NTSC"
        case "30", "60": note = L("정수")
        default: return n
        }
        return "\(n) (\(note))"
    }
}

/// REC ⚙ › Test disk: can this disk take what is recorded to it (external HDD vs SSD)? DiskSpeed measures,
/// RecordDisk adds up what the record outputs on that volume need.
struct DiskTestRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var replay = ReplayEngine.shared
    let folder: String
    @ViewState private var running = false
    @ViewState private var result: (folder: String, r: DiskSpeed.Result, needed: Double)?
    @ViewState private var failedFolder: String?
    @ViewState private var stopFlag = DiskTestStop()

    /// Program/backup recording, MultiCorder ISO and Replay recording all write to disk: the test would steal
    /// their bandwidth, so it neither starts nor keeps running while one of them is on.
    private var busy: Bool {
        engine.multiCorderOn || replay.recording || engine.outputs.contains { $0.running && $0.config.kind == .record }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button(running ? L("디스크 테스트 중…") : L("디스크 속도 테스트")) { test() }
                    .disabled(running || busy)
                if busy { Text(L("녹화 중에는 테스트하지 않습니다")).font(.caption).foregroundColor(.secondary) }
            }
            if failedFolder == folder { Text(L("테스트할 수 없음: 폴더가 없거나, 쓸 수 없거나, 여유 공간이 부족합니다")).foregroundColor(.orange) }
            if let r = result, r.folder == folder { report(r.r, needed: r.needed) }   // a result is for its own folder only
        }
        .onChange(of: busy) { _, b in if b { stopFlag.set() } }
        .onDisappear { stopFlag.set() }
    }

    private func test() {
        running = true
        result = nil
        failedFolder = nil
        let flag = DiskTestStop()
        stopFlag = flag
        let f = folder
        let configs = engine.outputs.map(\.config)
        let iso = engine.multiCorderSettings
        let isoRate = iso.bytesPerSecond(files: engine.inputs.filter(\.multiCorder).count, format: engine.format)
        let format = engine.format
        let instant = replay.diskNeed        // Replay with cameras writes at the same time, the most of all
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DiskSpeed.measure(folder: f, stop: { flag.isSet })
            // volume lookups (slow on a network disk) stay off the main thread and out of the view body
            let needed = r == nil ? 0 : RecordDisk.neededBytesPerSecond(onVolumeOf: f, configs: configs, format: format,
                                                                             extra: [(iso.folder, isoRate), instant])
            DispatchQueue.main.async {
                running = false
                if let r { result = (f, r, needed) } else if !flag.isSet { failedFolder = f }
            }
        }
    }

    @ViewBuilder private func report(_ r: DiskSpeed.Result, needed: Double) -> some View {
        let mb = { (b: Double) in String(format: "%.0f MB/s", b / 1e6) }
        let fat32 = r.fileSystem == "msdos"
        let v = fat32 ? .unsafe : DiskSpeed.verdict(worst: r.worst, needed: needed, rotational: r.rotational)
        let link = r.interconnect.map { $0 == "Apple Fabric" ? L("내장") : Lf("%@ 연결", $0) }   // Apple Fabric = the Mac's own SSD
        let kind = [r.medium, link, r.fileSystem].compactMap { $0 }.joined(separator: " · ")
        Text("\(r.volumeName) — \(kind)").font(.caption)
        Text(Lf("측정: %@ (가장 느린 순간 %@) · 이 디스크의 녹화 필요량 약 %@", mb(r.average), mb(r.worst), mb(needed))).font(.caption)
        switch v {
        case .safe: Text(Lf("✓ 안전 (가장 느린 순간에도 %@배 여유)", String(format: "%.0f", needed > 0 ? r.worst / needed : 0))).foregroundColor(.green)
        case .tight: Text(L("⚠︎ 빠듯함: 속도가 떨어지는 순간 프레임이 빠질 수 있습니다. SSD를 권장합니다.")).foregroundColor(.orange)
        case .unsafe: Text(L("✗ 이 녹화에는 너무 느립니다. 다른 디스크(SSD)를 고르거나 비트레이트를 낮추세요.")).foregroundColor(.red)
        }
        if fat32 { Text(L("FAT32: 파일이 4GB에서 끊겨 녹화가 멈춥니다. APFS 또는 exFAT으로 포맷하세요.")).font(.caption).foregroundColor(.red) }
        if r.fileSystem == "exfat" { Text(L("exFAT는 저널이 없어 녹화 중 분리나 정전 시 디스크가 손상될 수 있습니다. Mac 전용이면 APFS가 더 안전합니다.")).font(.caption).foregroundColor(.secondary) }
        if r.medium == nil { Text(L("디스크 종류를 알 수 없음 (네트워크 디스크는 속도가 네트워크에 따라 달라집니다)")).font(.caption).foregroundColor(.secondary) }
        Text(r.rotational ? L("짧은 테스트입니다: HDD는 찰수록 느려집니다 (그래서 3배 여유를 요구합니다). 필요량에는 이 디스크로 가는 녹화·백업, 체크된 MultiCorder 입력, 카메라를 고른 리플레이가 모두 들어갑니다.")
                          : L("짧은 테스트입니다: 일부 SSD는 수십 GB를 쓴 뒤 느려집니다. 필요량에는 이 디스크로 가는 녹화·백업, 체크된 MultiCorder 입력, 카메라를 고른 리플레이가 모두 들어갑니다.")).font(.caption2).foregroundColor(.secondary)
    }
}

/// Set from the main thread (a recording started, the sheet closed), read by the disk test between chunks.
final class DiskTestStop: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
