import SwiftUI

/// Tools › Virtual Camera: HongMix as a webcam ("HongMix Virtual Camera") in Zoom, Teams, browsers ….
struct VirtualCameraSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var cam = VirtualCamera.shared

    private var sources: [BusSource] {
        [.program, .clean, .preview] + engine.multiViewSources + engine.inputs.map { .input($0.id) }
    }
    private func title(_ s: BusSource) -> String {
        if case .input(let id) = s, let i = engine.input(withID: id) { return "\(engine.number(of: i)). \(i.name)" }
        if let n = engine.multiViewName(s) { return n }
        return s.label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("가상 카메라")).font(.headline)
            Text(L("HongMix를 Zoom·Teams·브라우저 등에서 웹캠 'HongMix Virtual Camera'로 씁니다 (1920×1080, 30 fps)."))
                .font(.caption).foregroundColor(.secondary)
            Picker(L("소스"), selection: Binding(get: { cam.source }, set: { cam.setSource($0) })) {
                ForEach(sources, id: \.self) { Text(title($0)).tag($0) }
            }
            HStack {
                Circle().fill(cam.state == .running ? Color.green : Color.secondary).frame(width: 8, height: 8)
                Text(cam.stateText).font(.callout)
            }
            if cam.state == .needsApproval {
                Text(L("시스템 설정 › 일반 › 로그인 항목 및 확장 프로그램 › 카메라 확장 프로그램에서 HongMix를 켜세요. 처음 한 번만 필요합니다."))
                    .font(.caption).foregroundColor(.orange)
                Button(L("시스템 설정 열기")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
            }
            if !cam.isBundled {
                Text(L("이 빌드에는 가상 카메라가 없습니다. Apple 개발자 팀으로 서명한 빌드에서만 쓸 수 있습니다."))
                    .font(.caption).foregroundColor(.orange)
            }
            HStack {
                if cam.state == .running || cam.state == .waitingForCamera {
                    Button(L("중지")) { cam.stop() }
                } else {
                    Button(L("시작")) { cam.start(engine: engine) }.disabled(!cam.isBundled).keyboardShortcut(.defaultAction)
                }
                Button(L("카메라 제거…")) { cam.uninstall() }.disabled(!cam.isBundled)
                    .help(L("macOS에서 가상 카메라를 제거합니다 (관리자 암호)."))
                Spacer()
                Button(L("닫기")) { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
