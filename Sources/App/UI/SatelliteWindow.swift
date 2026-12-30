import SwiftUI
import AppKit

/// The main window of a satellite (SatelliteMode): the main Mac's Program and status on top, its tools, and what was
/// sent below. No inputs, CUT, outputs or settings of the show.
struct SatelliteWindow: View {
    @Environment(SwitcherEngine.self) private var engine
    @ObservedObject private var sat = SatelliteClient.shared
    @ObservedObject private var cs = ClipStudio.shared
    @ViewState private var askUnpair = false

    var body: some View {
        if let p = sat.paired {
            VStack(spacing: 0) {
                top(p)
                Divider()
                if tabbed { tabs }
                if tool == .clip {
                    ClipStudioWindow()
                    Divider()
                    sent
                } else if let t = tool, let u = sat.page(t) {
                    SatellitePage(url: u, look: sat.state.operate != true).id("\(u)\(sat.state.operate == true)")
                } else {
                    Text(tool == nil ? L("진행 맥이 이 위성에 아직 도구를 주지 않았습니다.") : L("진행 맥을 기다리는 중…"))
                        .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.window)
        } else {
            SatellitePairView()
        }
    }

    /// The chosen tool, or the first one when it was taken away.
    private var tool: SatTool? { sat.tools.contains(sat.tool) ? sat.tool : sat.tools.first }

    private var tabbed: Bool { sat.tools != [.clip] }
    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(sat.tools, id: \.self) { t in
                Button(t.title) { sat.tool = t }.cueKey(tool == t ? Theme.quickPlay : nil)
                    .accessibilityAddTraits(tool == t ? .isSelected : [])
            }
            Spacer()
            if let t = tool, t != .clip, t != .stats {
                if sat.state.operate == true { Label(L("조작 가능"), systemImage: "hand.tap.fill").foregroundColor(.green) }
                else { Label(sat.state.paused ? L("일시정지: 보기만") : L("보기만"), systemImage: "eye").foregroundColor(.orange) }
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 10).frame(height: 40)
    }

    private func top(_ p: SatelliteClient.Paired) -> some View {
        HStack(spacing: 14) {
            picture
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(sat.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Menu {
                        Button(L("진행 맥과 연결 끊기…")) { askUnpair = true }
                        Button(L("위성 끝내기 (HongMix 다시 시작)")) { SatelliteMode.restart(as: false) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(L("위성 메뉴"))
                        .confirmationDialog(Lf("%@과(와) 연결을 끊을까요?", p.host), isPresented: $askUnpair) {
                            Button(L("연결 끊기"), role: .destructive) { sat.unpair() }
                        } message: { Text(L("다시 연결하려면 새 코드가 필요합니다.")) }
                }
                Label(sat.connected ? Lf("%@에 연결됨", p.host) : Lf("%@을(를) 찾는 중… 방송은 계속됩니다", p.host),
                      systemImage: sat.connected ? "checkmark.circle.fill" : "wifi.exclamationmark")
                    .foregroundColor(sat.connected ? .green : .orange)
                if !sat.message.isEmpty { Text(sat.message).foregroundColor(.orange).lineLimit(2) }
                if sat.tools.contains(.clip) { folder }
            }
            .font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 6) {
                    if sat.connected && sat.state.live { badge("LIVE", Theme.live) }
                    if sat.connected, let r = sat.state.recording {
                        badge("REC " + ClipMath.clock(r), Theme.live)
                    } else {
                        badge(L("녹화 안 함"), .gray)
                    }
                }
                Button { engine.monitorOn.toggle() } label: {
                    Label(engine.monitorOn ? L("Program 듣는 중 (늦게 들림)") : L("Program 듣기"), systemImage: engine.monitorOn ? "headphones" : "speaker.slash")
                }
                .cueKey(engine.monitorOn ? Theme.quickPlay : nil)
                .disabled(sat.program == nil && !engine.monitorOn)
                .accessibilityAddTraits(engine.monitorOn ? .isSelected : [])
                .help(L("네트워크로 온 Program 소리를 헤드폰으로 듣습니다. 실제보다 늦으므로 믹싱에는 진행 자리의 소리를 직접 들으세요. 스피커가 있는 방에서는 끄세요."))
            }
        }
        .padding(10)
        .frame(height: tabbed ? 92 : 132)       // Clip Studio needs its height, also in the smallest window
    }

    private var picture: some View {
        ZStack {
            Color.black
            if let p = sat.program {
                MonitorView(fps: 30, placement: { [weak p] in p?.videoAdjust }) { [weak p] in p?.currentFrame() }
                    .opacity(sat.connected ? 1 : 0.35)
            } else {
                Text(sat.connected && sat.state.program == nil ? L("진행 맥에 NDI가 없습니다") : L("Program 기다리는 중…"))
                    .font(.system(size: 10)).foregroundColor(.secondary)
            }
        }
        .frame(width: tabbed ? 128 : 199, height: tabbed ? 72 : 112)
        .overlay(alignment: .topLeading) { badge("PROGRAM", Theme.live).padding(4) }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if let p = sat.program { InputMonitorWindow.show(p, engine: engine) } }
        .help(L("더블클릭: 크게 보기"))
    }

    private func badge(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 11, weight: .heavy, design: .monospaced)).foregroundColor(.white)
            .padding(.horizontal, 6).padding(.vertical, 2).background(c, in: RoundedRectangle(cornerRadius: 3))
    }

    /// Is the shared folder with the running recording here?
    @ViewBuilder private var folder: some View {
        if let r = sat.recording {
            HStack(spacing: 8) {
                Label(L("공유 폴더 연결됨"), systemImage: "folder.fill").foregroundColor(.green)
                if cs.url != r { Button(L("지금 녹화 열기")) { cs.open(r) }.cueKey(Theme.quickPlay) }
            }
        } else if !sat.state.files.isEmpty {
            HStack(spacing: 8) {
                Label(L("녹화 폴더를 찾을 수 없습니다"), systemImage: "folder.badge.questionmark").foregroundColor(.orange)
                Button(L("연결…")) { sat.connectShare() }.cueKey().disabled(!sat.connected)
                    .help(L("Finder에서 진행 맥의 공유 폴더에 연결합니다"))
                Button(L("폴더 선택…")) { sat.pickFolder() }.cueKey()
            }
        } else {
            Text(L("진행 맥이 녹화를 시작하면 여기에 열립니다.")).foregroundColor(.secondary)
        }
    }

    private var sent: some View {
        HStack(spacing: 14) {
            Text(L("보낸 항목")).foregroundColor(.secondary)
            if sat.items.isEmpty { Text(L("아직 없음")).foregroundColor(.secondary) }
            if sat.state.paused { Label(L("진행 맥이 이 위성을 일시정지했습니다"), systemImage: "pause.circle.fill").foregroundColor(.orange) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) { ForEach(sat.items) { i in item(i) } }
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 12).frame(height: 32)
    }

    private func item(_ i: SatelliteClient.Item) -> some View {
        let (text, icon, color): (String, String, Color) = switch i.state {
        case .exporting: (L("클립 만드는 중"), "film", .secondary)
        case .sending: (L("공유 폴더를 기다리는 중"), "clock", .orange)
        case .sent: (L("진행 맥을 기다리는 중"), "clock", .orange)
        case .received: (L("받음"), "checkmark.circle.fill", .green)
        case .refused: (L("진행 맥이 받을 수 없음"), "xmark.octagon.fill", .red)
        case .failed: (L("실패"), "xmark.octagon.fill", .red)
        }
        return Label("\(i.name) · \(text)", systemImage: icon).foregroundColor(color).lineLimit(1).fixedSize()
    }
}

/// Satellite without a main Mac: pick it, type its code.
struct SatellitePairView: View {
    @ObservedObject private var sat = SatelliteClient.shared
    @ViewState private var host: String? = nil          // Bonjour name, nil = the address
    @ViewState private var address = ""
    @ViewState private var name = SatelliteClient.shared.name
    @ViewState private var code = ""

    private var chosen: String? { host.flatMap { sat.hosts.contains($0) ? $0 : nil } ?? (address.isEmpty ? sat.hosts.first : nil) }
    private var ready: Bool {
        !sat.pairing && code.filter(\.isNumber).count == 6 && (chosen != nil || !address.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("이 맥은 위성입니다")).font(.system(size: 20, weight: .bold))
            Text(L("진행 맥에서 Tools › 위성을 열고 새 코드를 만드세요.")).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("진행 맥")).font(.headline)
                if sat.hosts.isEmpty { Text(L("네트워크에서 찾는 중…")).foregroundColor(.secondary) }
                ForEach(sat.hosts, id: \.self) { h in
                    Button { host = h; address = "" } label: {
                        Label(h, systemImage: chosen == h ? "largecircle.fill.circle" : "circle").contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(chosen == h ? .isSelected : [])
                }
                TextField(L("또는 주소 입력 (예: 192.168.1.20)"), text: $address).textFieldStyle(.roundedBorder)
                    .onChange(of: address) { _, v in if !v.isEmpty { host = nil } }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("이 자리의 이름")).font(.headline)
                TextField(L("이름"), text: $name).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("코드")).font(.headline)
                TextField("000 000", text: $code).textFieldStyle(.roundedBorder)
                    .font(.system(size: 22, weight: .bold, design: .monospaced)).onSubmit(pair)
            }
            if !sat.message.isEmpty { Text(sat.message).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(L("위성 끝내기 (HongMix 다시 시작)")) { SatelliteMode.restart(as: false) }.cueKey()
                Spacer()
                if sat.pairing { ProgressView().controlSize(.small) }
                Button(L("연결하기")) { pair() }.cueKey(Theme.quickPlay, prominent: true).disabled(!ready)
            }
        }
        .frame(width: 420).padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BrushedMetal(base: Theme.window))
    }

    private func pair() {
        guard ready else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { sat.name = n }
        if let c = chosen { sat.pair(c, bonjour: true, code: code) }
        else { sat.pair(address.trimmingCharacters(in: .whitespaces), bonjour: false, code: code) }
    }
}

/// Tools › Satellites, on the main Mac: turn it on, make a code, see who is connected, pause or remove.
struct SatellitesWindow: View {
    @ObservedObject private var host = SatelliteHost.shared
    @ViewState private var removing: Satellite? = nil
    @ViewState private var askSatellite = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle(L("위성 허용"), isOn: Binding(get: { host.enabled }, set: { host.setEnabled($0) })).toggleStyle(.switch)
                Spacer()
                if host.enabled { Text("\(host.online.count) / \(SatelliteLink.maxSatellites)").foregroundColor(.secondary).monospacedDigit() }
            }
            if host.enabled {
                pairing
                if !host.problem.isEmpty { Text(host.problem).foregroundColor(.orange) }
                ScrollView { VStack(spacing: 8) { ForEach(host.book.list) { row($0) } } }
                if host.book.list.isEmpty { Text(L("아직 위성이 없습니다.")).foregroundColor(.secondary) }
                Text(Lf("녹화 폴더를 macOS 파일 공유로 함께 쓰세요. 이 맥의 주소: %@. 방송 전용 네트워크에서만 쓰세요: 연결은 암호화되지 않습니다.", address))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("위성은 HongMix가 있는 다른 맥입니다. 클립을 만들어 이 맥의 Video Cue로 보내고, 허용하면 Talent Cue, 텔레프롬프터, Video Cue, 믹서를 보거나 조작합니다. 전환이나 출력은 건드릴 수 없습니다."))
                    .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L("이 맥을 위성으로 쓰기…")) { askSatellite = true }.cueKey()
                    .confirmationDialog(L("이 맥을 위성으로 쓸까요?"), isPresented: $askSatellite) {
                        Button(L("위성으로 다시 시작")) { SatelliteMode.restart(as: true) }
                    } message: { Text(L("HongMix가 다시 시작됩니다. 이 맥의 프로젝트는 그대로 남고, 위성을 끝내면 다시 열립니다.")) }
            }
        }
        .padding(18)
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity, alignment: .topLeading)
        .background(BrushedMetal(base: Theme.window))
        .toolWindow("satellites")
        .onAppear { address = HTTPAPIServer.localIPAddress() ?? "–" }
        .confirmationDialog(Lf("%@을(를) 삭제할까요?", removing?.name ?? ""), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(L("삭제"), role: .destructive) { if let r = removing { host.remove(r.id) } }
        } message: { Text(L("더는 아무것도 보낼 수 없습니다. 다시 연결하려면 새 코드가 필요합니다.")) }
    }
    @ViewState private var address = "–"

    private var pairing: some View {
        HStack(spacing: 12) {
            if let c = host.book.code {
                Text(c.shown).font(.system(size: 28, weight: .bold, design: .monospaced)).textSelection(.enabled)
                Text(L("위성에 이 코드를 입력하세요. 10분 동안, 한 번만 쓸 수 있습니다."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                let full = host.book.list.count >= SatelliteLink.maxSatellites
                Button(L("새 코드")) { host.newCode() }.cueKey(Theme.quickPlay).disabled(full)
                Text(full ? L("위성은 4대까지입니다.") : L("위성을 추가하려면 코드를 만드세요.")).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
    }

    private func row(_ s: Satellite) -> some View {
        let on = host.online.contains(s.id)
        return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
            Circle().fill(s.paused ? Color.orange : on ? .green : .gray).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(s.paused ? L("일시정지: 보낸 항목이 기다립니다") : on ? L("연결됨")
                     : host.gone[s.id].map { Lf("%@부터 연결 없음", $0.formatted(date: .omitted, time: .shortened)) } ?? L("연결 없음"))
                    .font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            Button(s.paused ? L("계속") : L("일시정지")) { host.setPaused(s.id, !s.paused) }.cueKey(s.paused ? Theme.quickPlay : nil)
            Button(L("삭제")) { removing = s }.cueKey()
        }
        HStack(spacing: 5) {
            ForEach(SatTool.allCases, id: \.self) { t in
                let has = s.can.contains(t)
                Button(t.title) { host.set(s.id, t, !has) }.cueKey(has ? Theme.quickPlay : nil)
                    .disabled(!has && s.can.count >= SatelliteLink.maxTools)
                    .accessibilityAddTraits(has ? .isSelected : [])
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .help(Lf("이 위성의 도구 (%@개까지)", "\(SatelliteLink.maxTools)"))
        Toggle(L("조작 허용"), isOn: Binding(get: { s.operate == true }, set: { host.setOperate(s.id, $0) })).toggleStyle(.switch).controlSize(.small)
            .help(L("끔: 보기만. 켬: Talent Cue, 텔레프롬프터, Video Cue(GO 포함), Audio Mixer를 이 위성에서 조작할 수 있습니다. 전환과 출력은 항상 이 맥에서만."))
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
    }
}
