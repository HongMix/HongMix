import SwiftUI

struct OverlaySettingsSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ViewState private var number = 1

    var body: some View {
        VStack(spacing: 0) {
            Text(L("Overlay 설정")).font(.headline).padding()
            Picker(L("번호"), selection: $number) {
                ForEach(1...SwitcherEngine.overlayCount, id: \.self) { Text("Overlay \($0)").tag($0) }
                if engine.me2 != nil {
                    ForEach(1...MasterState.overlayCount, id: \.self) { Text(Lf("Master Overlay %@ (두 ME 모두)", "\($0)")).tag(100 + $0) }
                }
            }
            .pickerStyle(.menu)
            .frame(width: 260)

            Form {
                if number > 100 && engine.me2 != nil {
                    settingsSection("Master Overlay \(min(MasterState.overlayCount, number - 100))",
                                    masterBinding(min(MasterState.overlayCount, number - 100)))
                } else {
                    overlaySection(max(0, min(SwitcherEngine.overlayCount, number) - 1))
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
        settingsSection("Overlay \(i + 1)", Bindable(engine).overlaySettings[i])
        if engine.me2 != nil && i < MEPanel.overlayCount {
            Text(L("ME 2의 같은 번호 오버레이도 이 설정을 씁니다 (켜고 끄기는 ME마다 따로)."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func masterBinding(_ ch: Int) -> Binding<OverlaySettings> {
        Binding(get: { engine.master.overlaySettings[ch - 1] }, set: { engine.setMasterOverlaySettings(ch, $0) })
    }

    /// Both coordinates in one write (one engine change, one save).
    private func setPiP(_ o: Binding<OverlaySettings>, _ x: Float, _ y: Float) {
        var v = o.wrappedValue
        v.pipX = x
        v.pipY = y
        o.wrappedValue = v
    }

    @ViewBuilder private func settingsSection(_ title: String, _ o: Binding<OverlaySettings>) -> some View {
        Section(title) {
            Picker(L("종류"), selection: o.pip) {
                Text(L("전체 화면")).tag(false)
                Text(L("화면 속 화면 (PIP)")).tag(true)
            }
            Picker(L("전환 효과"), selection: o.effect) {
                ForEach(OverlayEffect.allCases) { Text($0.label).tag($0) }
            }
            NumberField("Effect Duration", value: o.durationMs, in: 0...5000, unit: "ms", step: 100)
            DecimalField("Duration", value: o.autoCloseSeconds, in: 0...600,
                         unit: o.wrappedValue.autoCloseSeconds == 0 ? L("초 · 0 = 자동으로 닫지 않음") : L("초 후 자동으로 닫힘"),
                         step: 1)
        }
        if o.wrappedValue.pip {
            Section(L("Picture In Picture 위치")) {
                HStack {
                    Text(L("줌"))
                    Slider(value: o.pipZoom, in: 0.1...1)
                    Text(String(format: "%.2f", o.wrappedValue.pipZoom)).frame(width: 40)
                }
                HStack {
                    Text(L("가로 이동"))
                    Slider(value: o.pipX, in: -2...2)
                    Text(String(format: "%.2f", o.wrappedValue.pipX)).frame(width: 40)
                }
                HStack {
                    Text(L("세로 이동"))
                    Slider(value: o.pipY, in: -2...2)
                    Text(String(format: "%.2f", o.wrappedValue.pipY)).frame(width: 40)
                }
                HStack {
                    Button(L("왼쪽 위")) { setPiP(o, -0.9, 0.9) }
                    Button(L("오른쪽 위")) { setPiP(o, 0.9, 0.9) }
                    Button(L("왼쪽 아래")) { setPiP(o, -0.9, -0.9) }
                    Button(L("오른쪽 아래")) { setPiP(o, 0.9, -0.9) }
                }
            }
        }
    }

}
