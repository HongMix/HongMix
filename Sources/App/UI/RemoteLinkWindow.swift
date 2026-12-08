import SwiftUI

/// Window "Remote Studio" (Hongmix2Hongmix): links to other studios over SRT. A link makes one SRT input
/// (what they send) and one SRT output (what we send: Program, Master minus their input). Picture, audio
/// and bitrate are the output's own settings ("Picture and audio…").
struct RemoteLinkWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var store = RemoteLinkStore.shared
    @ViewState private var selected: UUID? = nil
    @ViewState private var error: String? = nil
    @ViewState private var editingOutput = false

    private var index: Int? { store.links.firstIndex { $0.id == selected } }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.links) { l in Text(l.name).tag(l.id) }
                }
                HStack {
                    Button { var l = RemoteLink(); l.name = L("원격 스튜디오"); store.links.append(l); selected = l.id } label: { Image(systemName: "plus") }
                    Button {
                        if let k = index { engine.deleteRemote(store.links[k]); store.links.remove(at: k); selected = nil }
                    } label: { Image(systemName: "minus") }.disabled(index == nil)
                    Spacer()
                }.buttonStyle(.borderless).padding(6)
            }
            .frame(minWidth: 180, idealWidth: 200)
            if let k = index { editor(k) } else {
                Text(L("왼쪽에서 + 를 눌러 원격 스튜디오를 추가하세요")).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 520)
    }

    @ViewBuilder private func editor(_ k: Int) -> some View {
        let link = $store.links[k]
        let l = store.links[k]
        Form {
            TextField(L("이름"), text: link.name)
            Section(L("연결")) {
                Picker(L("방식"), selection: link.mode) {
                    Text(L("브리지 경유 (양쪽 모두 콜러)")).tag(RemoteLinkMode.bridge)
                    Text(L("직접: 이 스튜디오가 대기 (포트 개방)")).tag(RemoteLinkMode.listen)
                    Text(L("직접: 상대 스튜디오에 접속")).tag(RemoteLinkMode.call)
                }
                if l.mode != .listen { TextField(L("주소 (호스트)"), text: link.host) }
                TextField(L("포트"), value: link.port, format: .number.grouping(.never))
                TextField(L("지연 (ms)"), value: link.latencyMs, format: .number.grouping(.never))
                SecureField(L("SRT 암호 (선택, 10–79자)"), text: link.passphrase)
                if l.mode == .bridge {
                    Picker(L("브리지"), selection: link.bridge) {
                        Text("MediaMTX").tag(RemoteBridgeKind.mediamtx)
                        Text(L("기타 (스트림 ID 직접 입력)")).tag(RemoteBridgeKind.custom)
                    }
                    if l.bridge == .mediamtx {
                        TextField(L("내 이름"), text: link.ourName)
                        TextField(L("상대 이름"), text: link.theirName)
                    } else {
                        TextField(L("보내기 스트림 ID"), text: link.customSendID)
                        TextField(L("받기 스트림 ID"), text: link.customReceiveID)
                    }
                }
                Text(hint(l)).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("상태")) {
                if let o = engine.remoteOutput(l) {
                    OutputRow(output: o)
                    Button(L("영상·오디오 설정…")) { editingOutput = true }
                        .sheet(isPresented: $editingOutput) {
                            VStack(spacing: 0) {
                                OutputEditor(output: o)
                                HStack { Spacer(); Button(L("닫기")) { store.saveOutput(o.config, for: l.id); editingOutput = false }.keyboardShortcut(.defaultAction) }.padding(10)
                            }.frame(width: 560, height: 620)
                        }
                }
                if let i = engine.remoteInput(l) {
                    LabeledContent(L("받기"), value: i.status.isEmpty ? i.name : i.status)
                }
                if let e = error ?? l.problem.map(L) { Text(e).foregroundColor(.orange) }
                HStack {
                    Button(L("연결하기")) {
                        var c = store.links[k]
                        error = engine.connectRemote(&c)
                        store.links[k] = c
                    }.disabled(l.problem != nil)
                    Button(L("연결 끊기")) { engine.disconnectRemote(l); error = nil }
                        .disabled(engine.remoteInput(l) == nil && engine.remoteOutput(l)?.running != true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 500)
    }

    /// What the other studio fills in, and which ports must be open.
    private func hint(_ l: RemoteLink) -> String {
        switch l.mode {
        case .bridge:
            return l.bridge == .mediamtx
                ? String(format: L("상대 스튜디오: 같은 브리지·포트, 내 이름 = %@, 상대 이름 = %@."), l.theirName, l.ourName)
                : L("상대 스튜디오: 같은 브리지, 스트림 ID는 반대로.")
        case .listen:
            return String(format: L("UDP 포트 %@ 와 %@ 를 이 맥으로 포워딩하세요. 상대 스튜디오: '직접: 상대 스튜디오에 접속', 이 스튜디오의 주소, 포트 %@."),
                          "\(l.port)", "\(l.port + 1)", "\(l.port)")
        case .call:
            return String(format: L("상대 스튜디오: '직접: 이 스튜디오가 대기', 포트 %@ (UDP %@ 와 %@ 개방)."),
                          "\(l.port)", "\(l.port)", "\(l.port + 1)")
        }
    }
}
