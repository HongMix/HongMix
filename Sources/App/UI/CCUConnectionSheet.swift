import SwiftUI

/// 2.9.6 CCU v7: a CAM key's connection (long-press the key, or ⚙): which input's picture the key shows, the
/// camera's protocol, its address and port, and a Test that sends one harmless request. VISCA protocols use the
/// input's PTZ link; network protocols keep their own address. Nothing is sent until Test or Save.
struct CCUConnectionSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var ccu = CCUEngine.shared
    let input: InputSource
    let key: Int
    let close: () -> Void
    @ViewState private var videoInput: UUID?
    @ViewState private var brand: CameraBrand = .none
    @ViewState private var host = ""
    @ViewState private var port = ""
    @ViewState private var ident = "1"
    @ViewState private var testResult: String?
    @ViewState private var testing = false
    @ViewState private var loaded = false

    static let protocols: [CameraBrand] = [.blackmagic, .atem, .sonyVISCA, .sony, .visca, .panasonicPTZ, .canon, .sonyHDC, .none]

    private var target: InputSource { videoInput.flatMap { engine.input(withID: $0) } ?? input }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Lf("CAM %@ 연결", String(key + 1))).font(.system(size: 17, weight: .heavy))
            Form {
                Picker(L("영상 입력"), selection: Binding(get: { videoInput ?? input.id }, set: { videoInput = $0; load(engine.input(withID: $0)) })) {
                    ForEach(Array(engine.inputs.enumerated()), id: \.element.id) { n, i in Text("\(n + 1). \(i.name)").tag(i.id) }
                }
                .help(L("이 CAM 키가 보여 주고 조정할 입력"))
                Picker(L("프로토콜"), selection: $brand) {
                    ForEach(Self.protocols) { b in
                        Text(CCUEngine.brandName(b) + (b.experimental || b == .sonyVISCA ? " — " + L("실험") : "")).tag(b)
                    }
                }
                if brand == .sonyHDC {
                    Text(L("지원 안 됨 (공개 규격 없음): Sony HDC / HXC 시스템 카메라의 RCP 프로토콜은 공개되지 않았습니다. 화면과 스코프는 그대로 씁니다."))
                        .font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                } else if brand.usesVISCA || brand.usesNet {
                    TextField(L("IP 주소"), text: $host, prompt: Text(verbatim: "10.0.0.11"))
                    TextField(L("포트"), text: $port, prompt: Text(verbatim: String(brand.defaultPort)))
                    if brand == .atem {
                        TextField(L("ATEM 카메라 번호"), text: $ident, prompt: Text(verbatim: "1"))
                    } else if brand.usesVISCA {
                        TextField(L("VISCA 주소 (1–7)"), text: $ident, prompt: Text(verbatim: "1"))
                    }
                    HStack(spacing: 10) {
                        Button(testing ? L("확인 중…") : L("테스트")) { test() }
                            .disabled(testing || host.trimmingCharacters(in: .whitespaces).isEmpty)
                        if let r = testResult {
                            Text(r.isEmpty ? L("응답 있음 ✓") : Lf("응답 없음: %@", r))
                                .font(.system(size: 11, weight: .semibold)).foregroundColor(r.isEmpty ? .green : .red)
                        }
                    }
                }
                if brand.experimental || brand == .sonyVISCA {
                    Text(L("실험: 공식 문서로 만들었지만 실제 카메라로 확인하지 못했습니다. 되거나 안 되는 조작을 GitHub에 알려 주세요."))
                        .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            if brand == .sony {
                ScrollView { CCUSonyPanel(input: target).id(target.id) }.frame(maxHeight: 260)
            }
            HStack {
                Spacer()
                Button(L("취소"), action: close).keyboardShortcut(.cancelAction)
                Button(L("저장")) { save(); close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .onAppear { if !loaded { loaded = true; videoInput = input.id; load(input) } }
    }

    private func load(_ i: InputSource?) {
        guard let i else { return }
        brand = ccu.brand(i)
        testResult = nil
        if brand.usesVISCA, let p = i.config.ptz {
            host = SnapshotPrivacy.camera(p.host, key: key); port = String(p.port); ident = String(p.address)
        } else if let c = i.config.ccu {
            host = SnapshotPrivacy.camera(c.host, key: key); port = String(c.port); ident = String(c.cameraID)
        } else {
            host = ""; port = ""; ident = "1"
        }
    }

    private func save() {
        let t = target
        if t.id != input.id { ccu.assign(key, to: t, engine) }
        ccu.setConnection(t, brand: brand, host: host, port: Int(port), id: Int(ident))
        ccu.select(t.id)
    }

    private func test() {
        save()
        testing = true
        testResult = nil
        let t = target
        if brand.usesVISCA {
            if let w = CCUNet.probe(brand, address: Int(ident) ?? 1) { ccu.sendVISCAWires([w], t) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let c = PTZManager.shared.controller(for: t)
                testing = false
                testResult = c.cameraError == nil && c.isConnected ? "" : (c.cameraError ?? L("연결 안 됨"))
            }
        } else if let tg = ccu.netTarget(t) {
            CCUNetLink.shared.test(tg, camera: t.id) { r in testing = false; testResult = r }
        } else {
            testing = false
        }
    }
}
