import SwiftUI

/// 3.0.1 (GitHub #138 / #136): a Virtual PTZ input in Tools › PTZ Control — the compact live operating panel
/// (what goes out, joystick, zoom, presets 1–8, follow). Setup stays in Tools › Virtual PTZ.
struct VirtualPTZControlBody: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: VirtualInput
    var nextCamera: () -> Void = {}
    var selectCamera: (Int) -> Void = { _ in }
    @ObservedObject private var vp = VirtualPTZEngine.shared
    /// 3.0.2 (#150, angeloruggieri): the same control surface as a PTZ camera — joystick + Home, zoom fader,
    /// Speed and Smooth knobs, presets 1–8, W A S D · Q E keys (no focus).
    @StateObject private var drive: VirtualPTZDriver
    @StateObject private var keys = PTZKeyboard()

    init(input: VirtualInput, nextCamera: @escaping () -> Void = {}, selectCamera: @escaping (Int) -> Void = { _ in }) {
        self.input = input
        self.nextCamera = nextCamera
        self.selectCamera = selectCamera
        _drive = StateObject(wrappedValue: VirtualPTZDriver(input: input))
    }

    /// 1–8 always; presets 9 and up saved through the API (or 3.0.1) follow, so they stay reachable (3.0.2 review).
    private var presetNumbers: [Int] {
        let more = (input.vptz?.presets ?? []).map(\.number).filter { $0 > 8 }
        return Array(1...8) + Array(Set(more)).sorted().prefix(8)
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
                Toggle(L("사람 따라가기"), isOn: Binding(get: { input.vptz?.following ?? false },
                                                    set: { VirtualPTZEngine.shared.follow(input, on: $0) }))
                    .help(L("상자 크기는 그대로 두고 사람을 따라 움직입니다 (줌은 손으로만)"))
            }
            surface.frame(width: 372)
        }
        .background(PTZKeyCatcher(keys: keys))
        .onAppear {
            VirtualPTZEngine.shared.selected = input.id
            keys.bind(ptz: drive, nextCamera: nextCamera, selectCamera: selectCamera)
        }
        .onDisappear { keys.stopAll(); drive.stopAll() }
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("조이스틱")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(input.name).font(.system(size: 12, weight: .bold)).foregroundColor(BC.amber).lineLimit(1)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    PTZJoystick(ptz: drive).frame(width: 150, height: 150)
                    Button(L("홈")) { drive.home() }.buttonStyle(HWKeyStyle()).frame(width: 64)
                        .help(L("원본 화면 전체로 (부드럽게)"))
                }
                VStack(spacing: 4) {
                    PTZHWLabel(L("줌"))
                    PTZZoomFader(ptz: drive).frame(width: 50, height: 170)
                }
                VStack(spacing: 10) {
                    knob(L("속도"), "\(Int((speed * 100).rounded()))%") {
                        PTZValueKnob(value: Binding(get: { speed }, set: { v in input.vptz?.driveSpeed = (v * 100).rounded() / 100 }),
                                     range: 0.05...1)
                    }
                    knob(L("부드럽게"), smooth > 0 ? String(format: "%.1f s", smooth) : L("끔")) {
                        PTZValueKnob(value: Binding(get: { smooth }, set: { v in input.vptz?.driveSmooth = (v * 10).rounded() / 10 }),
                                     range: 0...2)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
            Text(L("프리셋 — 누르면 이동, 오른쪽 클릭으로 저장·삭제")).font(.system(size: 11)).foregroundColor(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(presetNumbers, id: \.self) { n in presetButton(n) }
            }
            Text(L("W A S D 이동 · Q E 줌 · Shift 빠르게 · U I O J K L M , = 프리셋 1~8 · 키는 이 창이 앞에 있을 때만"))
                .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var speed: Double { input.vptz?.driveSpeed ?? VirtualPTZDriver.defaultSpeed }
    private var smooth: Double { input.vptz?.driveSmooth ?? VirtualPTZDriver.defaultSmooth }

    private func knob<C: View>(_ title: String, _ value: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 4) {
            PTZHWLabel(title)
            content()
            Text(value).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
        }
        .frame(width: 84)
    }

    private var tallyColor: Color {
        let t = engine.tally(of: input)
        return t == 1 ? Theme.program : t == 2 ? Theme.preview : .clear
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
        .help((saved == nil ? L("비어 있음 — 누르면 지금 위치를 저장") : L("누르면 이 위치로 이동"))
              + (PTZKeyboard.presetKeyLabel(n).map { " · " + Lf("%@ 키", $0) } ?? ""))
        .contextMenu {
            Button(L("지금 위치를 여기에 저장")) { VirtualPTZEngine.shared.save(input, preset: n) }
            if saved != nil { Button(L("삭제"), role: .destructive) { VirtualPTZEngine.shared.deletePreset(input, n) } }
        }
    }
}
