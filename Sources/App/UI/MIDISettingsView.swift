import SwiftUI

/// Settings › MIDI: devices, mappings (control → function), Learn, built-in templates, LED tally.
struct MIDISettingsView: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var midi: MIDIControl
    @ViewState private var deviceID = ""
    @ViewState private var function = "PreviewInput"
    @ViewState private var input = "1"
    @ViewState private var value = ""

    /// Functions offered in the Learn row (anything else can be typed).
    private static let common = ["PreviewInput", "CutDirect", "Cut", "Fade", "QuickPlay", "FadeToBlack",
                                 "OverlayInput1", "OverlayInput2", "Transition1", "Transition2", "StartStopRecording",
                                 "StartStopStreaming", "Audio", "SetFader", "SetVolume", "SetMasterVolume",
                                 "ReplayPlay", "VideoCueGo", "VideoCueStop", "MultiLayoutNext", "MultiLayoutPrevious", "NextItem", "NextPicture", "PreviousPicture", "PTZPresetRecall"]

    /// 2.9.6: ME 2 keys (shown while ME 2 is on): "Function|1" = sent with Mix=1, "Function|" = ME 2's own function.
    /// MIDILayer = one "ME 1 / ME 2" key: on ME 2 the same switching keys work ME 2.
    private static let me2: [(tag: String, title: String)] = [
        ("MIDILayer|", "ME 1 / ME 2 layer"),
        ("PreviewInput|1", "ME 2 PreviewInput"), ("CutDirect|1", "ME 2 CutDirect"), ("Cut|1", "ME 2 Cut"), ("Fade|1", "ME 2 Auto (Fade)"),
        ("OverlayInput1|1", "ME 2 OverlayInput1"), ("OverlayInput2|1", "ME 2 OverlayInput2"),
        ("OverlayInput3|1", "ME 2 OverlayInput3"), ("OverlayInput4|1", "ME 2 OverlayInput4"),
        ("FadeToBlack|1", "ME 2 FadeToBlack"), ("Stinger1|1", "ME 2 Stinger1"),
        ("CutBoth|", "CutBoth"), ("AutoBoth|", "AutoBoth"), ("ME2Follow|", "ME2Follow"), ("ME2Own|", "ME2Own"),
        ("MasterOverlay1|", "MasterOverlay1"), ("MasterOverlay2|", "MasterOverlay2"), ("MasterFadeToBlack|", "MasterFadeToBlack"),
        ("ME2OnOff|", "ME2OnOff"),
    ]

    private var device: MIDIControl.Device? { midi.devices.first { $0.id == deviceID } ?? midi.devices.first }
    private var shown: [MIDIMapping] {
        guard let d = device else { return midi.mappings }
        return midi.mappings.filter { $0.deviceName.isEmpty || $0.deviceName.caseInsensitiveCompare(d.name) == .orderedSame }
    }

    var body: some View {
        Form {
            Section {
                Toggle(L("MIDI 사용"), isOn: $midi.enabled)
                Picker(L("장치"), selection: Binding(get: { device?.id ?? "" }, set: { deviceID = $0 })) {
                    if midi.devices.isEmpty { Text(L("연결된 MIDI 장치 없음")).tag("") }
                    ForEach(midi.devices) { d in
                        Text(d.online ? d.name : Lf("%@ (연결 안 됨)", d.name)).tag(d.id)
                    }
                }
                if let d = device {
                    HStack {
                        Menu(L("템플릿 적용")) {
                            ForEach(MIDIControl.templates) { t in
                                Button(t.id == d.suggestedTemplateID ? Lf("%@ (추천)", t.name) : t.name) {
                                    midi.applyTemplate(id: t.id, to: d)
                                }
                            }
                        }
                        .fixedSize()
                        Button(L("장치 다시 찾기")) { midi.rescanDevices() }
                        Spacer()
                        Toggle(L("LED 탤리"), isOn: $midi.ledFeedback)
                            .disabled(!d.hasOutput)
                            .help(d.hasOutput ? L("Program = 빨강, Preview = 초록") : L("이 장치는 LED를 받을 수 없습니다"))
                    }
                }
                if !midi.lastMessage.isEmpty {
                    LabeledContent(L("마지막 입력"), value: midi.lastMessage).font(.caption)
                }
            }

            MackieSection(mackie: midi.mackie)

            Section(L("MIDI 매핑")) {
                if shown.isEmpty {
                    Text(L("아직 연결이 없습니다. 아래에서 기능을 고르고 학습을 누른 뒤 컨트롤러를 움직이세요.")).font(.caption).foregroundColor(.secondary)
                }
                ForEach(shown) { m in
                    HStack {
                        Text(m.label.isEmpty ? m.actionDescription : m.label).lineLimit(1)
                        Spacer()
                        Text(m.controlDescription).font(.caption.monospaced()).foregroundColor(.secondary)
                        Button { midi.removeMapping(id: m.id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help(L("삭제"))
                    }
                }
            }

            Section(L("학습")) {
                Picker(L("기능"), selection: $function) {
                    ForEach(Self.common, id: \.self) { Text($0).tag($0) }
                    if engine.me2 != nil || function.contains("|") {
                        Section("ME 2") {
                            ForEach(Self.me2, id: \.tag) { Text($0.title).tag($0.tag) }
                        }
                    }
                }
                LabeledContent(L("입력")) {
                    TextField("", text: $input, prompt: Text(L("번호 또는 이름")))
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 180)
                }
                LabeledContent(L("값")) {
                    TextField("", text: $value, prompt: Text(L("비워 두면 컨트롤 값")))
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 180)
                }
                HStack {
                    if midi.learning {
                        Label(L("기다리는 중… 컨트롤을 움직이세요"), systemImage: "dot.radiowaves.left.and.right")
                            .foregroundColor(.orange)
                        Spacer()
                        Button(L("취소")) { midi.cancelLearn() }
                    } else {
                        Button(L("학습")) {
                            let parts = function.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                            midi.startLearn(MIDIActionDraft(function: parts[0], input: input.trimmingCharacters(in: .whitespaces),
                                                            value: value.trimmingCharacters(in: .whitespaces),
                                                            mix: parts.count > 1 ? parts[1] : ""))
                        }
                        .keyboardShortcut(.defaultAction)
                        Spacer()
                    }
                }
                Text(L("페이더·노브에 SetFader(T-바)나 볼륨 기능을 고르면 값이 컨트롤을 따라갑니다(값은 비워 두세요). 같은 컨트롤을 다시 학습하면 덮어씁니다."))
                    .font(.caption).foregroundColor(.secondary)
                if !midi.status.isEmpty { Text(midi.status).font(.caption) }
                if device?.name.lowercased().contains("nanokontrol") == true {
                    Text(L("nanoKONTROL2 LED를 쓰려면 KORG KONTROL Editor에서 LED Mode를 External로 바꾸세요."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }
}


/// Behringer X-Touch / Mackie Control: on/off and connection status.
private struct MackieSection: View {
    @ObservedObject var mackie: MackieControl
    @ViewState private var networkHelp = false

    var body: some View {
        Section(L("Mackie Control (Behringer X-Touch)")) {
            Toggle(L("X-Touch를 믹서로 사용"), isOn: $mackie.enabled)
            Picker(L("MIDI 포트"), selection: $mackie.port) {
                Text(L("자동 (X-Touch / Mackie)")).tag("")
                ForEach(mackie.ports.filter { $0 != mackie.port }, id: \.self) { Text($0).tag($0) }
                if !mackie.port.isEmpty { Text(mackie.port).tag(mackie.port) }
            }
            .help(L("네트워크: macOS 'MIDI 네트워크 설정'에서 X-Touch에 연결한 뒤 그 세션을 여기서 고르세요"))
            Button { networkHelp.toggle() } label: { Label(L("네트워크로 연결하는 방법"), systemImage: "info.circle") }
                .buttonStyle(.link)
                .popover(isPresented: $networkHelp, arrowEdge: .bottom) { NetworkHelp() }
            if let name = mackie.deviceName {
                LabeledContent(L("연결됨"), value: mackie.enabled ? Lf("%@ · 채널 %@", name, "\(mackie.bankStart + 1)–\(mackie.bankStart + 8)") : name)
            } else {
                Text(L("X-Touch를 찾을 수 없습니다. MC 모드로 설정하세요 (USB, 또는 네트워크: 위에서 포트 선택).")).font(.caption).foregroundColor(.secondary)
            }
            Text(L("페이더 = 오디오 믹서의 입력 채널 (페이더 9 = Master) · MUTE, SOLO · SELECT = Preview · REC = 오디오가 비디오를 따름 · 노브 = 밸런스 (누르면 가운데) · BANK/CHANNEL = 다음 채널"))
                .font(.caption).foregroundColor(.secondary)
        }
    }
}

/// X-Touch over Ethernet: the steps in macOS, since HongMix only sees the MIDI port that a network session makes.
private struct NetworkHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("X-Touch를 네트워크로 연결하기")).font(.headline)
            ForEach([
                L("1. X-Touch: 채널 1의 SELECT를 누른 채 전원을 켜고 설정에서 Mode = MC, Ifc = Network, Role = Slave, 포트 5004로 설정합니다."),
                L("2. Mac: '오디오 MIDI 설정'을 열고 '윈도우 → MIDI 스튜디오 보기'를 선택한 뒤 도구 막대의 지구본 아이콘을 누릅니다 (MIDI 네트워크 설정)."),
                L("3. '새 세션 만들기 → RTP'를 고르고 켭니다. 세션 이름을 'X-Touch'로 바꾸면 HongMix가 자동으로 찾습니다. 연결 정책: 모든 사람."),
                L("4. '추가'로 X-Touch의 IP 주소와 포트 5004를 넣고, 그 항목을 선택한 뒤 '연결'을 누릅니다. X-Touch가 '연결된 피어'에 보이면 성공입니다."),
                L("5. HongMix: 위의 'MIDI 포트'에서 그 세션을 고르세요 (이름이 'X-Touch'이면 자동)."),
                L("네트워크 MIDI 2가 아니라 RTP를 고르세요. Mac을 다시 시작한 뒤에는 '연결'을 다시 눌러야 할 수 있습니다."),
            ], id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .padding()
        .frame(width: 420)
    }
}
