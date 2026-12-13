import SwiftUI

/// Bottom-bar "Overlay" button: opens the overlay channel / stinger settings.
struct OverlaySettingsButton: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var show = false

    var body: some View {
        Button {
            show = true
        } label: {
            Text("Overlay")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(engine.overlayOn.contains(true) ? Theme.overlay : Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .hmBevel(cornerRadius: 3)
        }
        .buttonStyle(.plain)
        .help(L("오버레이 채널 1~8 / Stinger 설정"))
        .sheet(isPresented: $show) {
            OverlaySettingsSheet().environment(engine)
        }
    }
}

struct OverlaySettingsSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ViewState private var number = 1

    var body: some View {
        VStack(spacing: 0) {
            Text(L("Overlay 설정")).font(.headline).padding()
            Picker(L("번호"), selection: $number) {
                ForEach(1...SwitcherEngine.overlayCount, id: \.self) { Text("Overlay \($0)").tag($0) }
                ForEach(1...SwitcherEngine.stingerCount, id: \.self) { Text("Stinger \($0)").tag(SwitcherEngine.overlayCount + $0) }
            }
            .pickerStyle(.menu)
            .frame(width: 260)

            Form {
                if number <= SwitcherEngine.overlayCount {
                    overlaySection(number - 1)
                } else {
                    stingerSection(number - SwitcherEngine.overlayCount - 1)
                }
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 520, height: 520)
    }

    @ViewBuilder private func overlaySection(_ i: Int) -> some View {
        Section("Overlay \(i + 1)") {
            Picker(L("종류"), selection: Bindable(engine).overlaySettings[i].pip) {
                Text(L("전체 화면")).tag(false)
                Text(L("화면 속 화면 (PIP)")).tag(true)
            }
            Picker(L("전환 효과"), selection: Bindable(engine).overlaySettings[i].effect) {
                ForEach(OverlayEffect.allCases) { Text($0.label).tag($0) }
            }
            NumberField("Effect Duration", value: Bindable(engine).overlaySettings[i].durationMs, in: 0...5000, unit: "ms", step: 100)
            DecimalField("Duration", value: Bindable(engine).overlaySettings[i].autoCloseSeconds, in: 0...600,
                         unit: engine.overlaySettings[i].autoCloseSeconds == 0 ? L("초 · 0 = 자동으로 닫지 않음") : L("초 후 자동으로 닫힘"),
                         step: 1)
        }
        if engine.overlaySettings[i].pip {
            Section(L("Picture In Picture 위치")) {
                HStack {
                    Text(L("줌"))
                    Slider(value: Bindable(engine).overlaySettings[i].pipZoom, in: 0.1...1)
                    Text(String(format: "%.2f", engine.overlaySettings[i].pipZoom)).frame(width: 40)
                }
                HStack {
                    Text(L("가로 이동"))
                    Slider(value: Bindable(engine).overlaySettings[i].pipX, in: -2...2)
                    Text(String(format: "%.2f", engine.overlaySettings[i].pipX)).frame(width: 40)
                }
                HStack {
                    Text(L("세로 이동"))
                    Slider(value: Bindable(engine).overlaySettings[i].pipY, in: -2...2)
                    Text(String(format: "%.2f", engine.overlaySettings[i].pipY)).frame(width: 40)
                }
                HStack {
                    Button(L("왼쪽 위")) { setPiP(i, -0.9, 0.9) }
                    Button(L("오른쪽 위")) { setPiP(i, 0.9, 0.9) }
                    Button(L("왼쪽 아래")) { setPiP(i, -0.9, -0.9) }
                    Button(L("오른쪽 아래")) { setPiP(i, 0.9, -0.9) }
                }
            }
        }
    }

    private func setPiP(_ i: Int, _ x: Float, _ y: Float) {
        engine.overlaySettings[i].pipX = x
        engine.overlaySettings[i].pipY = y
    }

    @ViewBuilder private func stingerSection(_ i: Int) -> some View {
        Section("Stinger \(i + 1)") {
            Picker(L("Stinger 입력"), selection: Bindable(engine).stingers[i].inputID) {
                Text(L("없음")).tag(UUID?.none)
                ForEach(engine.inputs.filter { $0.kind == .media }) { input in
                    Text("\(engine.number(of: input)). \(input.name)").tag(UUID?.some(input.id))
                }
            }
            TextField(L("이름"), text: Bindable(engine).stingers[i].name, prompt: Text(L("비우면 미디어 이름")))
            NumberField("Cut Point", value: Bindable(engine).stingers[i].cutPointMs, in: 0...10000, unit: "ms", step: 50)
            Toggle(L("스팅어 소리 자동으로 켜기"), isOn: Bindable(engine).stingers[i].audio)
            Text(Lf("투명 배경 애니메이션(ProRes 4444 MOV 등)을 미디어 입력으로 추가한 뒤 지정하세요. Stinger %@ 버튼을 누르면 설정한 컷 지점에서 Preview가 Output으로 전환됩니다.", "\(i + 1)"))
                .font(.caption).foregroundColor(.secondary)
        }
        if let id = engine.stingers[i].inputID, let input = engine.input(withID: id) {
            StingerStrip(slot: i, path: input.config.url).id("\(i)|\(input.config.url)")
        }
    }
}

/// 2.9.4: filmstrip of the stinger clip with its cut point, and "find the cut point" (the frame that covers the
/// most of the picture).
private struct StingerStrip: View {
    @Environment(SwitcherEngine.self) var engine
    let slot: Int
    let path: String
    @ViewState private var result: StingerAnalysis.Result?
    @ViewState private var busy = false
    @ViewState private var note = ""
    @ViewState private var pendingApply = false

    var body: some View {
        Section(L("컷 지점 찾기")) {
            if let r = result {
                let cutS = Double(engine.stingers[slot].cutPointMs) / 1000
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 1) {
                            ForEach(Array(r.frames.enumerated()), id: \.offset) { _, f in
                                Image(decorative: f.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: max(1, w / CGFloat(r.frames.count) - 1), height: 34).clipped()
                                    .background(Checker())
                                    .onTapGesture { engine.stingers[slot].cutPointMs = Int((f.time * 1000).rounded()) }
                            }
                        }
                        Rectangle().fill(Color.yellow).frame(width: 2, height: 42)
                            .offset(x: CGFloat(min(1, max(0, cutS / r.duration))) * w - 1, y: -4)
                    }
                }
                .frame(height: 34)
                .padding(.vertical, 4)
            }
            HStack {
                Button(busy ? L("분석 중…") : L("컷 지점 자동 찾기")) { analyze(apply: true) }
                    .disabled(busy || path.isEmpty)
                if !note.isEmpty { Text(note).font(.caption).foregroundColor(.secondary) }
            }
            Text(L("가장 많이 가리는 프레임을 컷 지점으로 정합니다. 필름스트립을 누르면 그 위치로 정합니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .onAppear { if result == nil { analyze(apply: false) } }
    }

    private func analyze(apply: Bool) {
        guard !path.isEmpty else { return }
        if busy { if apply { pendingApply = true }; return }
        busy = true
        let p = path
        Task.detached(priority: .utility) {
            let r = await StingerAnalysis.analyze(path: p)
            await MainActor.run {
                busy = false
                result = r
                let doApply = apply || pendingApply
                pendingApply = false
                guard doApply else { return }
                if let r, let t = r.bestCut {
                    engine.stingers[slot].cutPointMs = Int((t * 1000).rounded())
                    note = Lf("컷 지점 %@ms", "\(engine.stingers[slot].cutPointMs)")
                } else {
                    note = r == nil ? L("파일을 읽을 수 없음") : L("투명 영역이 없어 찾을 수 없음")
                }
            }
        }
    }
}

private struct Checker: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 5
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(.gray.opacity(0.35)))
                }
            }
        }
    }
}
