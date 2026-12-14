import SwiftUI

/// CCU panel for a Sony camera (SonyLink, Camera Remote SDK): Sony's licence consent once, finding and connecting
/// the camera, then exposure, white balance and record. Every value comes from the camera's own list, so a camera
/// shows only what it supports; values set on the camera body (a dial) show greyed.
struct CCUSonyPanel: View {
    let input: InputSource
    @ObservedObject private var sony = SonyLink.shared
    @ViewState private var camera: String?
    @ViewState private var password = ""
    @ViewState private var pendingFingerprint: String?
    @ViewState private var consent = SonyLink.consented

    var body: some View {
        Group {
            if !sony.available {
                ccuSection("Sony") { hint(L("이 빌드에는 Sony Camera Remote SDK가 없습니다. SDK를 ~/SDKs/CrSDK 에 두고 다시 빌드하면 켜집니다.")) }
            } else if !consent {
                consentBox
            } else {
                connection
                if sony.status[input.id] == .connected, let p = sony.props[input.id] {
                    exposure(p)
                    whiteBalance(p)
                    record(p)
                }
            }
        }
        .onAppear { camera = input.config.sonyCamera; if consent, sony.found.isEmpty { sony.search() } }
    }

    // MARK: licence (Sony requires this before anyone controls a camera through the SDK)

    private var consentBox: some View {
        ccuSection(L("Sony 카메라 제어")) {
            hint(L("Sony 카메라는 Sony Camera Remote SDK로 제어합니다. Sony의 사용 조건:"))
            VStack(alignment: .leading, spacing: 6) {
                bullet(L("이 방식으로 제어한 카메라는 Sony의 제조사 보증 대상에서 제외될 수 있습니다."))
                bullet(L("무기, 군사 목적(정보 수집·감시·정찰 포함)에는 사용할 수 없습니다."))
                bullet(L("HongMix는 Sony가 만들거나 지원하는 앱이 아닙니다. 지원은 HongMix 쪽에서 합니다."))
            }
            Button(L("동의하고 Sony 제어 켜기")) { SonyLink.consented = true; consent = true; sony.search() }
                .cueKey(Theme.quickPlay)
        }
    }

    private func bullet(_ t: String) -> some View {
        HStack(alignment: .top, spacing: 6) { Text("•"); hint(t) }
    }

    // MARK: connection

    private var connection: some View {
        let status = sony.status[input.id] ?? .off
        let found = sony.found.first { $0.id == camera }
        return ccuSection(L("연결")) {
            HStack(spacing: 6) {
                Circle().fill(statusColor(status)).frame(width: 8, height: 8)
                Text(statusText(status)).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                Spacer()
            }
            HStack {
                Picker("", selection: Binding(get: { camera }, set: { pick($0) })) {
                    Text(L("카메라 선택")).tag(String?.none)
                    ForEach(sony.found) { f in Text("\(f.model) · \(f.connection) \(f.id)").tag(String?.some(f.id)) }
                    if let c = camera, found == nil { Text(c).tag(String?.some(c)) }
                }
                .labelsHidden()
                Button { sony.search() } label: {
                    if sony.searching { ProgressView().controlSize(.small) } else { Image(systemName: "magnifyingglass") }
                }
                .help(L("네트워크와 USB에서 Sony 카메라 찾기"))
            }
            if found?.ssh == true || isPasswordError(status) {
                SecureField(L("카메라 비밀번호 (접근 인증)"), text: $password).textFieldStyle(.roundedBorder)
            }
            if let fp = pendingFingerprint {
                hint(L("처음 연결합니다. 카메라 화면의 지문과 같은지 확인하세요:"))
                Text(fp.isEmpty ? L("(지문을 읽지 못했습니다)") : fp).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button(L("신뢰하고 연결")) { trust(fp) }.cueKey(Theme.quickPlay).disabled(fp.isEmpty)
                    Button(L("취소")) { pendingFingerprint = nil }
                }
            } else {
                HStack {
                    if status == .connected || status == .connecting {
                        Button(L("연결 끊기")) { sony.disconnect(input.id) }
                    } else {
                        Button(L("연결")) { connect() }.cueKey(Theme.quickPlay).disabled(camera == nil)
                    }
                    if input.config.sonyFingerprint != nil {
                        Button(L("지문 잊기")) { input.config.sonyFingerprint = nil }
                            .help(L("카메라를 초기화했거나 교체했을 때: 다음 연결에서 지문을 다시 확인합니다"))
                    }
                }
            }
        }
    }

    private func pick(_ id: String?) {
        guard id != camera else { return }
        sony.disconnect(input.id)
        camera = id
        input.config.sonyCamera = id
        input.config.sonyFingerprint = nil
        CCUEngine.shared.objectWillChange.send()
    }

    private func connect() {
        guard let cam = camera else { return }
        if sony.found.first(where: { $0.id == cam })?.ssh == true, input.config.sonyFingerprint == nil {
            sony.fingerprint(cam) { pendingFingerprint = $0 ?? "" }
        } else {
            sony.connect(input, password: password.isEmpty ? nil : password)
        }
    }

    private func trust(_ fp: String) {
        input.config.sonyFingerprint = fp
        pendingFingerprint = nil
        sony.connect(input, password: password.isEmpty ? nil : password)
    }

    private func isPasswordError(_ s: SonyLink.Status) -> Bool {
        if case .failed = s { return true }
        return false
    }

    private func statusText(_ s: SonyLink.Status) -> String {
        switch s {
        case .off: return camera == nil ? L("카메라를 고르세요 (카메라: 네트워크 › PC 원격 켜기)") : L("연결 안 됨")
        case .connecting: return L("연결 중…")
        case .connected: return L("연결됨")
        case .failed(let m): return m
        }
    }

    private func statusColor(_ s: SonyLink.Status) -> Color {
        switch s {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .orange
        case .off: return .gray
        }
    }

    // MARK: controls

    private func exposure(_ p: [SonyParam: SonyLink.Prop]) -> some View {
        ccuSection(L("노출")) {
            if let m = p[.exposureMode] { modePicker("Mode", .exposureMode, m) }
            HStack(alignment: .top, spacing: 18) {
                knob("Iris", .iris, p)
                knob("ISO", .iso, p)
                knob("Shutter", .shutter, p)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func whiteBalance(_ p: [SonyParam: SonyLink.Prop]) -> some View {
        ccuSection(L("화이트밸런스")) {
            if let m = p[.whiteBalance] { modePicker("WB", .whiteBalance, m) }
            HStack(alignment: .top, spacing: 18) {
                if p[.whiteBalance]?.current == 0x100 { knob("Kelvin", .kelvin, p) }
                knob("Tint", .tint, p)
                VStack(spacing: 8) {
                    PTZHWLabel("AWB")
                    Button { sony.awbPush(camera: input.id) } label: { Text(L("원푸시")).frame(width: 64, height: 40) }
                        .cueKey(Theme.quickPlay)
                        .help(L("원푸시: 카메라가 지금 흰색을 맞춥니다 (흰 종이를 화면에 채우고 누르세요)"))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func record(_ p: [SonyParam: SonyLink.Prop]) -> some View {
        if let r = p[.recording] {
            ccuSection(L("녹화")) {
                HStack {
                    Button { sony.toggleRecord(camera: input.id) } label: {
                        Label(r.current == 1 ? L("녹화 중지") : L("카메라 녹화"), systemImage: r.current == 1 ? "stop.fill" : "record.circle")
                            .frame(minWidth: 140, minHeight: 34)
                    }
                    .cueKey(r.current == 1 ? Theme.program : ReplayKey.neutral)
                    ccuReadout(SonyParam.recording.label(r.current))
                }
            }
        }
    }

    /// A stepped knob over the camera's own list, value and − / +. Greyed when the camera body owns it.
    @ViewBuilder private func knob(_ label: String, _ k: SonyParam, _ p: [SonyParam: SonyLink.Prop]) -> some View {
        if let pr = p[k] {
            let live = pr.writable && pr.values.count > 1
            VStack(spacing: 8) {
                PTZHWLabel(label)
                CCUStepKnob(codes: pr.values.map { Int($0) }, value: Int(pr.current), pixelsPerStep: k == .tint || k == .kelvin ? 4 : 12) {
                    sony.set(k, Int64($0), camera: input.id)
                }
                .disabled(!live).opacity(live ? 1 : 0.4)
                ccuReadout(k.label(pr.current))
                HStack(spacing: 5) {
                    Button { sony.step(k, up: false, camera: input.id) } label: { Image(systemName: "minus").frame(width: 14) }.cueKey()
                    Button { sony.step(k, up: true, camera: input.id) } label: { Image(systemName: "plus").frame(width: 14) }.cueKey()
                }
                .disabled(!live)
            }
            .help(live ? "" : L("카메라 본체에서 정해집니다 (다이얼이나 모드)"))
        }
    }

    private func modePicker(_ label: String, _ k: SonyParam, _ pr: SonyLink.Prop) -> some View {
        HStack {
            PTZHWLabel(label)
            if pr.writable && pr.values.count > 1 {
                Picker("", selection: Binding(get: { pr.current }, set: { sony.set(k, $0, camera: input.id) })) {
                    ForEach(pr.values, id: \.self) { Text(k.label($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            } else {
                ccuReadout(k.label(pr.current))
            }
            Spacer()
        }
    }

    private func hint(_ t: String) -> some View {
        Text(t).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
