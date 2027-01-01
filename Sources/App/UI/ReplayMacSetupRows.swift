import SwiftUI

/// Replay settings on a sub Mac: which Mac records, and how pictures and clips go between the two. Nothing until this Mac
/// has a main Mac. The choices stay on this Mac (ReplayMacHooks.setup).
struct ReplayMacSetupRows: View {
    @ObservedObject private var link = MacLink.shared
    @ObservedObject private var sub = MacMedia.shared.sub
    @ViewState private var setup = ReplayMacHooks.setup

    var body: some View {
        if link.hasMain {
            let main = link.isRemote(.replay)
            Section(L("1. 어느 맥이 녹화하나요?")) {
                HStack(spacing: 10) {
                    card(L("메인 맥"), L("서브 맥은 IN·OUT과 타임코드만 보냄"), main) { sub.choose(.replay, true) }
                    card(L("이 맥 (서브)"), L("메인 맥의 부담을 덜어 줌"), !main) { sub.choose(.replay, false) }
                }
            }
            if main {
                Section(L("2. 영상을 어디서 보나요?")) {
                    HStack(spacing: 10) {
                        card(L("메인 맥의 모니터"), L("네트워크 거의 안 씀"), setup.watch == .monitor) { set { $0.watch = .monitor } }
                        card(L("이 맥, 한 장으로"), L("OMT 또는 NDI 1개"), setup.watch == .combined) { set { $0.watch = .combined } }
                    }
                }
                Section(L("3. 재생")) { card(L("메인 맥이 바로 재생"), L("보낼 파일이 없음"), true) {} }
            } else {
                Section {
                    ForEach(0..<4, id: \.self) { k in
                        Picker("CAM \(k + 1)", selection: Binding(get: { setup.receive[k] }, set: { v in ask { $0.choose(k, v, $0.from[k]) } })) {
                            Text(L("캡처 카드")).tag(ReplayMacSetup.Receive.card)
                            Text("OMT").tag(ReplayMacSetup.Receive.omt)
                            Text("NDI").tag(ReplayMacSetup.Receive.ndi)
                        }
                        .pickerStyle(.segmented).id(sub.refused)
                        if setup.receive[k] != .card {
                            Picker(L("메인 맥의 카메라"), selection: Binding(get: { setup.from[k] }, set: { v in ask { $0.choose(k, $0.receive[k], v) } })) {
                                Text(L("안 고름")).tag(UUID?.none)
                                ForEach(sub.main?.cameras ?? []) { Text("\($0.number). \($0.name)").tag(UUID?.some($0.id)) }
                                if let id = setup.from[k], sub.main?.cameras.contains(where: { $0.id == id }) != true { Text(L("지금 메인 맥에 없음")).tag(UUID?.some(id)) }
                            }
                        }
                    }
                    Text(L("캡처 카드는 네트워크 부담이 없고, OMT와 NDI는 카메라마다 1개씩 받습니다. 캡처 카드는 아래 리플레이 소스에서 고르고, 메인 맥의 카메라는 고르면 자동으로 들어옵니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                } header: { Text(L("2. 카메라를 어떻게 받나요? 카메라마다 다르게 해도 됩니다")) }
                .onReceive(sub.$main) { _ in setup = ReplayMacHooks.setup }       // unticked in the Mac Link window or on the main Mac
                Section(L("3. 메인 맥에 어떻게 보내나요?")) {
                    HStack(spacing: 10) {
                        card(L("재생 영상을 바로"), L("OMT · NDI · SDI, 가장 빠름"), setup.back == .live) { ask(pictures: false) { $0.back = .live } }
                        card(L("클립 파일을 복사"), L("HongMix가 자동으로 보냄"), setup.back == .copy) { ask(pictures: false) { $0.back = .copy } }
                        card(L("공유 폴더"), L("NAS가 있을 때"), setup.back == .folder) { ask(pictures: false) { $0.back = .folder } }
                    }
                    if setup.back == .folder {
                        HStack {
                            Text(setup.folder.isEmpty ? L("폴더를 고르세요") : (setup.folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                                .foregroundColor(setup.folder.isEmpty ? .orange : .primary)
                            Spacer()
                            Button(L("폴더 선택…")) {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                                if p.runModal() == .OK, let u = p.url { set { $0.folder = u.path } }
                            }
                        }
                    }
                }
            }
        }
    }

    private func ask(pictures: Bool = true, _ f: @escaping (inout ReplayMacSetup) -> Void) {
        var s = ReplayMacHooks.setup; f(&s)
        guard s != ReplayMacHooks.setup else { return }
        sub.careful(pictures: pictures, { set(f) }, no: { setup = ReplayMacHooks.setup })
    }
    private func set(_ f: (inout ReplayMacSetup) -> Void) { setup = ReplayMacHooks.setup; f(&setup); ReplayMacHooks.setup = setup }

    private func card(_ title: String, _ text: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundColor(.primary)
                Text(text).font(.system(size: 11)).foregroundColor(.secondary)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
