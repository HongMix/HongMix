import SwiftUI

/// Window "Remote Studio" (Hongmix2Hongmix). Laid out like a contribution codec: one status/connect bar,
/// SEND (what leaves this studio) and RECEIVE (what comes in) side by side with picture, meter, link health
/// and their own settings, and the connection itself in one strip below. A link = one SRT output outside
/// the broadcast + one SRT input in the project (RemoteLink.swift).
struct RemoteLinkWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var store = RemoteLinkStore.shared
    @ViewState private var selected: UUID? = nil
    @ViewState private var error: String? = nil

    private var index: Int? {
        store.links.firstIndex { $0.id == selected } ?? (store.links.isEmpty ? nil : 0)
    }

    /// A second stream switched on or off while connected: make or remove it now.
    private func reconnect(_ k: Int) {
        guard engine.remoteConnected(store.links[k]) else { return }
        var c = store.links[k]
        error = engine.connectRemote(&c)
        store.links[k] = c
    }

    var body: some View {
        VStack(spacing: 10) {
            if let k = index {
                let link = $store.links.row(k)      // by id: deleting a studio must not leave its fields past the end
                RemoteTopBar(link: link, selected: $selected, error: $error)
                HStack(alignment: .top, spacing: 10) {
                    RemoteSendPanel(link: link, reconnect: { reconnect(k) })
                    RemoteReceivePanel(link: link, reconnect: { reconnect(k) })
                }
                RemoteConnectionStrip(link: link)
                if let e = error { Text(e).font(.caption).foregroundColor(.orange).frame(maxWidth: .infinity, alignment: .leading) }
                Spacer(minLength: 0)
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 40)).foregroundColor(.secondary)
                    Text(L("원격 스튜디오와 SRT로 영상·오디오를 주고받습니다")).foregroundColor(.secondary)
                    Button(L("원격 스튜디오 추가")) {
                        var l = RemoteLink()
                        l.name = L("원격 스튜디오")
                        store.links.append(l)
                        selected = l.id
                    }.controlSize(.large)
                }
                Spacer()
            }
        }
        .padding(12)
        .frame(minWidth: 980, minHeight: 680)
        .background(Theme.window)
    }
}

// MARK: - Shared look

/// Connection state of a link, for the pill, the panel LEDs and the picture frame.
enum RemoteState {
    case offline, connecting, live, trouble
    var color: Color {
        switch self {
        case .offline: return .gray
        case .connecting: return .orange
        case .live: return Theme.program
        case .trouble: return .red
        }
    }
    var label: String {
        switch self {
        case .offline: return L("오프라인")
        case .connecting: return L("연결 중…")
        case .live: return "LIVE"
        case .trouble: return L("문제 있음")
        }
    }
}

extension SwitcherEngine {
    func remoteSendState(_ l: RemoteLink, _ k: Int) -> RemoteState {
        guard let o = remoteOutput(l, k), o.running else { return .offline }
        if o.health == .failing { return .trouble }
        guard o.state == Int32(MC_STATE_RUNNING) else { return .connecting }
        return (o.srtStats()?.health ?? 0) >= 2 ? .trouble : .live
    }
    func remoteReceiveState(_ l: RemoteLink, _ k: Int) -> RemoteState {
        guard let i = remoteInput(l, k) else { return .offline }
        if i.state == Int32(MC_STATE_ERROR) { return .trouble }
        guard i.state == Int32(MC_STATE_RUNNING) else { return .connecting }
        return ((i as? FFmpegInput)?.srtStats()?.health ?? 0) >= 2 ? .trouble : .live
    }
    /// Worst of the streams that are on (offline only when nothing is).
    static func combine(_ list: [RemoteState]) -> RemoteState {
        if list.allSatisfy({ $0 == .offline }) { return .offline }
        if list.contains(.trouble) { return .trouble }
        if list.allSatisfy({ $0 == .live }) { return .live }
        return .connecting
    }
    func remoteSendState(_ l: RemoteLink) -> RemoteState {
        Self.combine((0...1).filter(l.sends).map { remoteSendState(l, $0) })
    }
    func remoteReceiveState(_ l: RemoteLink) -> RemoteState {
        Self.combine((0...1).filter(l.receives).map { remoteReceiveState(l, $0) })
    }
    func remoteState(_ l: RemoteLink) -> RemoteState {
        Self.combine([remoteSendState(l), remoteReceiveState(l)])
    }
}

private struct RemotePanel<Content: View>: View {
    let title: String
    let state: RemoteState
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(state.color).frame(width: 9, height: 9)
                    .shadow(color: state == .offline ? .clear : state.color.opacity(0.8), radius: 4)
                Text(title).font(.system(size: 13, weight: .heavy)).tracking(1.2)
                Spacer()
                Text(state.label).font(.system(size: 11, weight: .bold)).foregroundColor(state.color)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
        .hmBevel(cornerRadius: 10)
    }
}

/// 16:9 picture with a stereo meter on its right edge and a badge in the corner.
private struct PictureWithMeter: View {
    let badge: String?
    let state: RemoteState
    let frame: () -> CVPixelBuffer?
    let level: () -> (Float, Float)
    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Color.black
                if state == .offline {
                    Image(systemName: "video.slash").font(.system(size: 28)).foregroundColor(.white.opacity(0.25))
                } else {
                    MonitorView(fps: 25, source: frame)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if let b = badge, !b.isEmpty {
                    Text(b).font(.system(size: 10, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.6))).padding(6)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(state == .live ? state.color : Color.white.opacity(0.12), lineWidth: state == .live ? 2 : 1))
            TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
                let (l, r) = level()
                HStack(spacing: 2) { VerticalMeter(level: l); VerticalMeter(level: r) }
                    .overlay(MeterSegments())
            }
            .frame(width: 14)
            .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Bitrate · RTT · loss · latency, refreshed every second. Latency turns orange under 4× RTT (SRT's rule).
private struct HealthTiles: View {
    let stats: () -> SRTStats?
    let kbps: () -> Double?
    var body: some View {
        Ticker(every: 1) { _ in
            let s = stats()
            let k = kbps() ?? s.map { $0.rateMbps * 1000 }
            let loss = s?.lossPercent ?? 0
            HStack(spacing: 6) {
                tile(L("비트레이트"), s == nil ? nil : k.map { String(format: "%.1f Mbit/s", $0 / 1000) }, .primary)
                tile("RTT", s.map { String(format: "%.0f ms", $0.rttMs) }, .primary)
                tile(L("손실"), s.map { String(format: "%.2f %%", $0.lossPercent) }, loss > 1 ? .red : loss > 0.5 ? .orange : .primary)
                tile(L("지연"), s.map { "\($0.latencyMs) ms" },
                     s.map { Double($0.latencyMs) < $0.rttMs * 4 ? Color.orange : Color.primary } ?? .primary)
            }
            .help(L("지연은 RTT의 4배 이상이어야 끊김이 없습니다 (주황 = 너무 낮음)"))
        }
    }
    private func tile(_ t: String, _ v: String?, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundColor(.secondary)
            Text(v ?? "—").font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundColor(v == nil ? .secondary : c)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelDark))
    }
}

// MARK: - Top bar

private struct RemoteTopBar: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var store = RemoteLinkStore.shared
    @Binding var link: RemoteLink
    @Binding var selected: UUID?
    @Binding var error: String?

    var body: some View {
        let on = engine.remoteConnected(link)
        HStack(spacing: 10) {
            ForEach(store.links) { l in chip(l) }
            Button {
                var l = RemoteLink()
                l.name = L("원격 스튜디오") + " \(store.links.count + 1)"
                store.links.append(l)
                selected = l.id
            } label: { Image(systemName: "plus") }
            .buttonStyle(.borderless).help(L("원격 스튜디오 추가"))
            Spacer()
            TextField(L("이름"), text: $link.name).textFieldStyle(.roundedBorder).frame(width: 180)
            Ticker(every: 1) { _ in
                let s = engine.remoteState(link)
                Text(s.label)
                    .font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(s.color.opacity(s == .offline ? 0.35 : 0.9)))
            }
            Button {
                if on {
                    let id = link.id
                    LossConfirm.ask(Lf("원격 스튜디오 '%@' 연결을 끊을까요?", link.name),
                                    L("보내던 화면과 소리가 멈추고 받는 입력이 지워집니다."), L("연결 끊기")) {
                        guard let l = store.links.first(where: { $0.id == id }) else { return }
                        engine.disconnectRemote(l)
                        error = nil
                    }
                } else {
                    var c = link
                    error = engine.connectRemote(&c)
                    link = c
                }
            } label: {
                Text(on ? L("연결 끊기") : L("연결하기"))
                    .font(.system(size: 13, weight: .heavy)).foregroundColor(.white)
                    .frame(width: 130, height: 32)
                    .background(RoundedRectangle(cornerRadius: 6).fill(on ? Theme.live : Theme.program))
                    .hmBevel(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .disabled(!on && link.problem != nil)
            .opacity(!on && link.problem != nil ? 0.45 : 1)
            .help(link.problem.map(L) ?? "")
        }
    }

    private func chip(_ l: RemoteLink) -> some View {
        let cur = l.id == link.id
        return Button {
            selected = l.id
            error = nil
        } label: {
            HStack(spacing: 6) {
                Circle().fill(engine.remoteState(l).color).frame(width: 7, height: 7)
                Text(l.name).font(.system(size: 12, weight: cur ? .bold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(cur ? Color.white.opacity(0.14) : Color.clear))
            .overlay(Capsule().stroke(Color.white.opacity(cur ? 0.25 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("삭제"), role: .destructive) {
                LossConfirm.ask(Lf("원격 스튜디오 '%@'을(를) 삭제할까요?", l.name),
                                engine.remoteConnected(l) ? L("연결이 끊기고 설정이 지워집니다. 되돌릴 수 없습니다.")
                                                          : L("설정이 지워지고 되돌릴 수 없습니다."), L("삭제")) {
                    guard let now = store.links.first(where: { $0.id == l.id }) else { return }
                    engine.deleteRemote(now)
                    store.links.removeAll { $0.id == l.id }
                    selected = store.links.first?.id
                }
            }
        }
    }
}

// MARK: - Send

/// "1  2" tabs above a column when it has a second stream, and the switch that adds or removes it.
private struct StreamTabs: View {
    @Binding var tab: Int
    @Binding var extra: Bool
    let names: [String]
    let apply: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            if extra {
                Picker("", selection: $tab) {
                    ForEach(0..<2, id: \.self) { k in Text("\(k + 1) · \(names[k])").tag(k) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            Spacer(minLength: 0)
            Toggle(L("두 번째 스트림"), isOn: Binding(get: { extra }, set: { extra = $0; if !$0 { tab = 0 }; apply() }))
                .toggleStyle(.switch).controlSize(.mini).font(.caption)
        }
    }
}

private struct RemoteSendPanel: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var link: RemoteLink
    let reconnect: () -> Void
    @ViewState private var tab = 0

    var body: some View {
        let k = link.extraSend ? tab : 0
        let o = engine.remoteOutput(link, k)
        Ticker(every: 1) { _ in
            RemotePanel(title: L("송신") + "  →", state: engine.remoteSendState(link)) {
                StreamTabs(tab: $tab, extra: $link.extraSend,
                           names: (0..<2).map { sourceName(engine.remoteOutput(link, $0)?.config) ?? (($0 == 0) ? "Program" : "MultiView") },
                           apply: reconnect)
                PictureWithMeter(badge: sourceName(o?.config).map { o?.config.outHeight ?? 0 > 0 ? "\($0) · \(o!.config.outHeight)p" : $0 },
                                 state: engine.remoteSendState(link, k),
                                 frame: { o?.previewFrame() },
                                 level: { [weak engine] in
                                     guard let e = engine, let c = o?.config else { return (0, 0) }
                                     if let m = c.audioMinusInput { return e.audioMixer.minusMeter(m) }
                                     return e.audioMixer.busMeter(AudioBus.index(c.audioBus) ?? 0)
                                 })
                HealthTiles(stats: { o?.srtStats() }, kbps: { o.map { $0.lastKbps } })
                if let o {
                    SendSettings(output: o, link: link, k: k)
                    if !o.message.isEmpty {
                        Text(o.message).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }
                } else {
                    Text(L("연결하면 프로그램을 Master(상대 소리 제외)와 함께 보냅니다"))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    private func sourceName(_ c: OutputConfig?) -> String? {
        guard let c else { return nil }
        switch c.source {
        case .clean?: return "Clean feed"
        case .multiview?: return engine.multiViews.first?.name.isEmpty == false ? engine.multiViews[0].name : "MultiView"
        case .multiviewID(let id)?: return engine.multiViews.first { $0.id == id }.map { $0.name.isEmpty ? "MultiView" : $0.name } ?? "MultiView"
        case .input(let id)?: return engine.inputs.first { $0.id == id }?.name ?? "Input"
        default: return c.bus == 1 ? "Program" : "Output \(c.bus)"
        }
    }
}

private struct SendSettings: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel
    let link: RemoteLink
    let k: Int

    private var picture: Binding<String> {
        Binding(get: {
            switch output.config.source {
            case .clean?: return "clean"
            case .multiview?: return "mv:0"
            case .multiviewID(let id)?: return "mv:" + id.uuidString
            case .input(let id)?: return "in:" + id.uuidString
            default: return "bus:\(output.config.bus)"
            }
        }, set: { v in
            func pick(_ s: BusSource?, bus: Int? = nil) { output.pick(s, bus: bus ?? output.config.bus, engine: engine) { save() } }
            if v == "clean" { pick(.clean, bus: 1) }
            else if v == "mv:0" { pick(.multiview) }
            else if v.hasPrefix("mv:"), let id = UUID(uuidString: String(v.dropFirst(3))) { pick(.multiviewID(id)) }
            else if v.hasPrefix("in:"), let id = UUID(uuidString: String(v.dropFirst(3))) { pick(.input(id)) }
            else if v.hasPrefix("bus:"), let b = Int(v.dropFirst(4)) { pick(nil, bus: b) }
        })
    }

    private var audio: Binding<String> {
        Binding(get: { output.config.audioMinusInput != nil ? "minus" : output.config.audioBus },
                set: { v in
                    if v == "minus" { output.config.audioMinusInput = link.inputID; output.config.audioMinusInput2 = link.inputID2 }
                    else { output.config.audioMinusInput = nil; output.config.audioMinusInput2 = nil; output.config.audioBus = v }
                    save()
                })
    }

    /// Bitrate, size and frame rate are encoder settings: the output restarts (about a second) to take them.
    private func encoder<T>(_ path: WritableKeyPath<OutputConfig, T>) -> Binding<T> {
        Binding(get: { output.config[keyPath: path] }, set: { v in
            output.config[keyPath: path] = v
            save()
            if output.running { engine.stopOutput(output); _ = engine.startOutput(output) }
        })
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                label(L("영상"))
                Picker("", selection: picture) {
                    Text(L("Output 1 (프로그램)")).tag("bus:1")
                    Text("Clean feed").tag("clean")
                    ForEach(2...4, id: \.self) { b in Text("Output \(b)").tag("bus:\(b)") }
                    Divider()
                    ForEach(Array(engine.multiViews.enumerated()), id: \.element.id) { n, mv in
                        Text(mv.name.isEmpty ? "MultiView \(n + 1)" : mv.name).tag(n == 0 ? "mv:0" : "mv:" + mv.id.uuidString)
                    }
                    Divider()
                    ForEach(engine.inputs.filter { $0.id != link.inputID && $0.id != link.inputID2 }, id: \.id) { i in
                        Text("\(engine.number(of: i)). \(i.name)").tag("in:" + i.id.uuidString)
                    }
                }.labelsHidden()
            }
            GridRow {
                label(L("오디오"))
                VStack(alignment: .leading, spacing: 3) {
                    Picker("", selection: audio) {
                        Text(L("Master, 상대 스튜디오 제외 (믹스마이너스)")).tag("minus")
                        ForEach(AudioBus.all, id: \.self) { b in Text(b == "M" ? "Master" : "Bus \(b)").tag(b) }
                    }.labelsHidden()
                    if output.config.audioMinusInput != nil {
                        // the mixer cannot take one voice back out of a processed bus
                        Text(L("Master로 보내는 버스에 상대 스튜디오 입력이 있으면 그 버스 전체가 빠집니다"))
                            .font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
            GridRow {
                label(L("비트레이트"))
                Picker("", selection: encoder(\.videoKbps)) {
                    ForEach([1000, 2000, 4000, 8000, 12000, 20000], id: \.self) { v in
                        Text(v == 20000 ? "20 Mbit/s" : "\(v / 1000)").tag(v)
                    }
                }.pickerStyle(.segmented).labelsHidden()
            }
            GridRow {
                label(L("해상도"))
                HStack(spacing: 8) {
                    Picker("", selection: encoder(\.outHeight)) {
                        Text("\(engine.format.height)p").tag(0)
                        ForEach([1080, 720, 540, 360].filter { $0 < engine.format.height }, id: \.self) { h in Text("\(h)p").tag(h) }
                    }.pickerStyle(.segmented).labelsHidden()
                    if engine.format.fps >= 47.9 {
                        Picker("", selection: encoder(\.fpsDivisor)) {
                            Text(String(format: "%.0f fps", engine.format.fps)).tag(1)
                            Text(String(format: "%.0f fps", engine.format.fps / 2)).tag(2)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 130)
                    }
                }
            }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).frame(width: 64, alignment: .leading)
    }
    private func save() { RemoteLinkStore.shared.saveOutput(output.config, for: link.id, k) }
}

// MARK: - Receive

private struct RemoteReceivePanel: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var link: RemoteLink
    let reconnect: () -> Void
    @ViewState private var tab = 0

    var body: some View {
        let k = link.extraReceive ? tab : 0
        let i = engine.remoteInput(link, k)
        Ticker(every: 1) { _ in
            let s = (i as? FFmpegInput)?.srtStats()
            RemotePanel(title: "←  " + L("수신"), state: engine.remoteReceiveState(link)) {
                StreamTabs(tab: $tab, extra: $link.extraReceive,
                           names: (0..<2).map { engine.remoteInput(link, $0).map { "\(engine.number(of: $0)). \($0.name)" } ?? L("입력") },
                           apply: reconnect)
                PictureWithMeter(badge: i.map { "\(engine.number(of: $0)). \($0.name)" }, state: engine.remoteReceiveState(link, k),
                                 frame: { i?.monitorFrame() },
                                 level: { [weak engine] in i.flatMap { inp in engine?.audioMixer.meter(for: inp.id) } ?? (0, 0) })
                HealthTiles(stats: { (i as? FFmpegInput)?.srtStats() }, kbps: { nil })
                VStack(alignment: .leading, spacing: 6) {
                    row(L("상대"), s.flatMap { $0.peer.isEmpty ? nil : $0.peer } ?? "—")
                    row(L("상태"), i.map { $0.status.isEmpty ? "—" : $0.status } ?? L("연결하면 입력이 추가됩니다"))
                    row(L("믹서"), i.map { String(format: L("입력 %@ — 오디오 믹서에서 조절"), "\(engine.number(of: $0))") } ?? "—")
                }
            }
        }
    }

    private func row(_ t: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(t).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).frame(width: 64, alignment: .leading)
            Text(v).font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Connection

private struct RemoteConnectionStrip: View {
    @Binding var link: RemoteLink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(L("연결")).font(.system(size: 13, weight: .heavy)).tracking(1.2)
                Picker("", selection: $link.mode) {
                    Text(L("브리지 경유")).tag(RemoteLinkMode.bridge)
                    Text(L("직접 · 이 스튜디오가 대기")).tag(RemoteLinkMode.listen)
                    Text(L("직접 · 상대에 접속")).tag(RemoteLinkMode.call)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 520)
                Spacer()
                Text(L("변경은 다음 연결부터 적용됩니다")).font(.caption2).foregroundColor(.secondary)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if link.mode != .listen { field(L("주소 (호스트)"), width: 220) { TextField("", text: $link.host) } }
                field(L("포트"), width: 70) { TextField("", value: $link.port, format: .number.grouping(.never)) }
                field(L("지연 (ms)"), width: 70) { TextField("", value: $link.latencyMs, format: .number.grouping(.never)) }
                field(L("SRT 암호 (선택)"), width: 160) { SecureField("", text: $link.passphrase) }
                if link.mode == .bridge {
                    field(L("브리지"), width: 120) {
                        Picker("", selection: $link.bridge) {
                            Text("MediaMTX").tag(RemoteBridgeKind.mediamtx)
                            Text(L("기타")).tag(RemoteBridgeKind.custom)
                        }.labelsHidden()
                    }
                    if link.bridge == .mediamtx {
                        field(L("내 이름"), width: 110) { TextField("", text: $link.ourName) }
                        field(L("상대 이름"), width: 110) { TextField("", text: $link.theirName) }
                    } else {
                        field(L("보내기 스트림 ID"), width: 130) { TextField("", text: $link.customSendID) }
                        field(L("받기 스트림 ID"), width: 130) { TextField("", text: $link.customReceiveID) }
                        if link.extraSend { field(L("보내기 스트림 ID") + " 2", width: 130) { TextField("", text: $link.customSendID2) } }
                        if link.extraReceive { field(L("받기 스트림 ID") + " 2", width: 130) { TextField("", text: $link.customReceiveID2) } }
                    }
                }
                Spacer(minLength: 0)
            }
            .textFieldStyle(.roundedBorder)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: link.problem == nil ? "info.circle" : "exclamationmark.triangle.fill")
                    .foregroundColor(link.problem == nil ? .secondary : .orange)
                Text(link.problem.map(L) ?? hint).font(.caption)
                    .foregroundColor(link.problem == nil ? .secondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
        .hmBevel(cornerRadius: 10)
    }

    private func field<C: View>(_ t: String, width: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundColor(.secondary)
            c().frame(width: width)
        }
    }

    /// What the other studio fills in, and which ports must be open.
    private var hint: String {
        let l = link
        let ports = "\(l.port)–\(l.port + (l.extraSend || l.extraReceive ? 3 : 1))"
        switch l.mode {
        case .bridge:
            return l.bridge == .mediamtx
                ? String(format: L("상대 스튜디오: 같은 브리지·포트, 내 이름 = %@, 상대 이름 = %@."), l.theirName, l.ourName)
                : L("상대 스튜디오: 같은 브리지, 스트림 ID는 반대로.")
        case .listen:
            return String(format: L("UDP 포트 %@ 를 이 맥으로 포워딩하세요. 상대 스튜디오: '직접 · 상대에 접속', 이 스튜디오의 주소, 포트 %@."),
                          ports, "\(l.port)")
        case .call:
            return String(format: L("상대 스튜디오: '직접 · 이 스튜디오가 대기', 포트 %@ (UDP %@ 개방)."),
                          "\(l.port)", ports)
        }
    }
}
