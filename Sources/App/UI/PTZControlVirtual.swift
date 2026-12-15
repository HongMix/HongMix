import SwiftUI

/// 3.0.1 (GitHub #138 / #136): a Virtual PTZ input in Tools › PTZ Control — the compact live operating panel
/// (what goes out, joystick, zoom, presets 1–8, follow). Setup stays in Tools › Virtual PTZ.
struct VirtualPTZControlBody: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: VirtualInput
    @ObservedObject private var vp = VirtualPTZEngine.shared
    @ViewState private var zooming = 0.0

    private var presetNumbers: [Int] {
        let saved = (input.vptz?.presets ?? []).map(\.number)
        return Array(Set(Array(1...4) + saved)).sorted().prefix(8).map { $0 }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    MonitorView(fps: 20) { input.monitorFrame() }
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(Color.black)
                    Text(L("나가는 화면")).font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.black.opacity(0.6)).foregroundColor(.white).padding(6)
                }
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(tallyColor, lineWidth: tallyColor == .clear ? 0 : 2))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .frame(maxWidth: 520)
                Text(L("상자를 직접 끌거나 사람을 따라가게 하려면 Tools › Virtual PTZ를 여세요. 여기서는 방송 중 조종만 합니다."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("Virtual PTZ 창 열기…")) { VirtualPTZEngine.openEditor(input) }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("조이스틱")).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(input.name).font(.system(size: 12, weight: .bold)).foregroundColor(BC.amber)
                }
                VPTZJoystick(input: input).frame(width: 170, height: 170).frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    Text(L("줌")).lineLimit(1).fixedSize()   // 3.0.1: EN "Zoom" wrapped at 34 pt
                    HoldButton(title: "−", press: { zoom(-1) }, release: { zoom(0) })
                        .help(L("누르고 있는 동안 넓게"))
                    HoldButton(title: "+", press: { zoom(1) }, release: { zoom(0) })
                        .help(L("누르고 있는 동안 가깝게"))
                    Spacer()
                    Button(L("전체")) {
                        VirtualPTZEngine.shared.setBox(input, VPTZBox(cx: 0.5, cy: 0.5, w: 1), animated: true, e: engine)
                    }
                    .help(L("원본 화면 전체로 (부드럽게)"))
                }
                .task(id: zooming) {      // keep-alive while held (the move stops 0.5 s after the last call)
                    while zooming != 0, !Task.isCancelled {
                        VirtualPTZEngine.shared.joystick(input, x: 0, y: 0, z: zooming, e: engine)
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
                Text(L("프리셋 — 누르면 이동, 오른쪽 클릭으로 저장·삭제")).font(.system(size: 11)).foregroundColor(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(presetNumbers, id: \.self) { n in presetButton(n) }
                }
                Toggle(L("사람 따라가기"), isOn: Binding(get: { input.vptz?.following ?? false },
                                                    set: { VirtualPTZEngine.shared.follow(input, on: $0) }))
                    .help(L("상자 크기는 그대로 두고 사람을 따라 움직입니다 (줌은 손으로만)"))
            }
            .frame(width: 250)
        }
        .onAppear { VirtualPTZEngine.shared.selected = input.id }
        .onDisappear { VirtualPTZEngine.shared.joystick(input, x: 0, y: 0, z: 0, e: engine) }
    }

    private var tallyColor: Color {
        let t = engine.tally(of: input)
        return t == 1 ? Theme.program : t == 2 ? Theme.preview : .clear
    }

    private func zoom(_ dir: Double) {
        zooming = dir * 0.6
        if dir == 0 { VirtualPTZEngine.shared.joystick(input, x: 0, y: 0, z: 0, e: engine) }
    }

    private func presetButton(_ n: Int) -> some View {
        let saved = input.vptz?.presets.first { $0.number == n }
        let active = input.lastPreset == n && saved != nil
        return Button {
            if saved != nil { _ = VirtualPTZEngine.shared.recall(input, preset: n, e: engine) }
            else { VirtualPTZEngine.shared.save(input, preset: n) }
        } label: {
            VStack(spacing: 1) {
                Text("\(n)").font(.system(size: 14, weight: .bold))
                Text(saved?.name == "\(n)" ? (saved == nil ? L("비어 있음") : " ") : (saved?.name ?? L("비어 있음")))
                    .font(.system(size: 9)).lineLimit(1).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 5).fill(active ? Theme.preview.opacity(0.35) : Color.secondary.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? Theme.preview : Color.secondary.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .help(saved == nil ? L("비어 있음 — 누르면 지금 위치를 저장") : L("누르면 이 위치로 이동"))
        .contextMenu {
            Button(L("지금 위치를 여기에 저장")) { VirtualPTZEngine.shared.save(input, preset: n) }
            if saved != nil { Button(L("삭제"), role: .destructive) { VirtualPTZEngine.shared.deletePreset(input, n) } }
        }
    }
}
