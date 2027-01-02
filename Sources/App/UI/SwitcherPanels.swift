import SwiftUI
import CoreVideo

// MARK: - Shared controls

struct FlatButton: View {
    enum Style { case normal, primary, outline }
    let title: String
    var active = false
    var activeColor: Color = Theme.live
    var height: CGFloat = 26
    var fontSize: CGFloat = 11
    var weight: Font.Weight = .semibold
    /// Monochrome only: primary = white fill (CUT), outline = white border (transition).
    var style: Style = .normal
    let action: () -> Void

    var body: some View {
        Button(action: action) { face }
        .buttonStyle(.plain)
    }

    /// The key itself without the Button (2.9.6: input tiles draw it statically until the pointer is over them).
    var face: some View {
        let mono = AppSkin.isMono
        let primary = mono && style == .primary && !active
        let outline = mono && style == .outline && !active
        return Text(title)
            .font(.system(size: fontSize, weight: weight))
            .tracking(mono && style != .normal ? 0.5 : 0)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundColor(primary ? .black : Theme.buttonText)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(active ? activeColor : (primary ? Theme.primaryFill : (outline ? Color.clear : (AppLook.hardware ? HWLook.key : Theme.button))))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .stroke(outline ? Color.white.opacity(0.6) : .clear, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .hmBevel(cornerRadius: Theme.radius)
    }
}

/// Numbered overlay control. The channel color remains visible while idle and brightens
/// when the channel is on air, so operators can distinguish simultaneous layers quickly.
private struct OverlayChannelButton: View {
    let channel: Int
    let active: Bool
    /// The channel remembers this input (the centre Overlay key brings it back) while it is off air.
    var linked = false
    var height: CGFloat = 20
    var fontSize: CGFloat = 9
    let action: () -> Void

    private var color: Color { Theme.overlayChannel(channel) }

    var body: some View {
        Button(action: action) { face }
        .buttonStyle(.plain)
    }

    /// The key without the Button (static input-tile rows, 2.9.6).
    var face: some View {
        ZStack(alignment: .topTrailing) {
            Text("\(channel)")
                .font(.system(size: fontSize, weight: .heavy).monospacedDigit())
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            if active {
                Circle().fill(Color.white.opacity(0.95))
                    .frame(width: 4, height: 4)
                    .padding(2)
            }
        }
        .background(active ? color : color.opacity(0.24))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(linked && !active ? Color.white.opacity(0.9) : color.opacity(active ? 1 : 0.65),
                          lineWidth: linked && !active ? 2 : active ? 1.2 : 0.8))
    }
}

// MARK: - Transition column (2.3.4): transition tabs + length, CUT / AUTO / Quick Play, T-bar,
// Overlay 1–8, Stinger, FTB. HongMix orange marks the transition AUTO and the T-bar will use.

struct TransitionColumn: View {
    @ObservedObject private var transitionUI = TransitionUI.shared   // AUTO lamp + T-bar (not via engine refresh)
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(TransitionColumn.clockKey) private var showClock = false   // option, off by default
    static let clockKey = "transitionColumnClock"

    var body: some View {
        VStack(spacing: 8) {
            if showClock {
                Ticker(every: 1) { ctx in
                    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: ctx.date)
                    Text(String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0))   // always 24 h
                        .font(.system(size: 18, weight: .bold).monospacedDigit())
                        .foregroundColor(Color(white: 0.85))
                        .frame(maxWidth: .infinity, minHeight: 22, maxHeight: .infinity)   // centred in the free space above the tabs
                }
                .layoutPriority(-1)          // the CUT / AUTO buttons get their height first
            } else {
                Spacer().frame(height: 22)
            }
            TransitionTabs()
            TransitionLength()
            VStack(spacing: 6) {         // one row each: the buttons take the free height (2.3.5)
                BigTakeButton(title: "CUT", sub: nil, fill: AppLook.hardware ? HWLook.cream : Theme.primaryFill, text: .black) { engine.cut() }
                    .help(L("컷 — 바로 넘김 (Space)"))
                let sel = engine.transitionSlots[max(0, min(3, engine.autoSlot))]
                BigTakeButton(title: "AUTO", sub: "\(sel.type.label) \(TransitionLength.seconds(sel.durationMs))", fill: Theme.brand,
                              text: Color(red: 0.16, green: 0.07, blue: 0.02), active: engine.transitioning) {
                    engine.transition(slot: engine.autoSlot + 1)
                }
                .help(Lf("선택한 트랜지션으로 넘김 (%@ · %@ ms)", sel.type.label, "\(sel.durationMs)"))
                BigTakeButton(title: "Quick Play", sub: nil, fill: Theme.quickPlay,
                              text: Color(red: 0.84, green: 0.87, blue: 1.0)) {
                    engine.transition(slot: 1)
                }
                .help(L("Quick Play — 첫 번째 트랜지션으로 넘김 (Return)"))
            }
            .frame(maxHeight: 3 * 72 + 12)
            HTBar(value: Binding(get: { engine.tbar }, set: { engine.setTBar($0) }))
                .frame(height: 24)
            OverlayBank()
            StingerRow()
            FlatButton(title: "FTB", active: engine.ftbOn, height: 26, fontSize: 12, weight: .bold) {
                engine.toggleFTB()
            }
            .help("Fade To Black (⇧⌘B)")
        }
        .padding(.bottom, 2)
    }
}

/// The four transitions as tabs: click = the one AUTO / T-bar use, right-click = change its effect.
private struct TransitionTabs: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        let hw = AppLook.hardware
        HStack(spacing: hw ? 1 : 2) {
            ForEach(0..<4, id: \.self) { i in
                let on = engine.autoSlot == i
                // compact look: one segmented row, only its outer corners round
                let seg = AppLook.compact
                let l: CGFloat = !seg || i == 0 ? 5 : 0, r: CGFloat = !seg || i == 3 ? 5 : 0
                let shape = UnevenRoundedRectangle(topLeadingRadius: l, bottomLeadingRadius: l, bottomTrailingRadius: r, topTrailingRadius: r, style: .continuous)
                Button { engine.autoSlot = i } label: {
                    Text(engine.transitionSlots[i].type.label)
                        .font(.system(size: hw ? 11 : 10, weight: hw ? .bold : .semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundColor(on ? Color(red: 0.16, green: 0.07, blue: 0.02) : Color(white: hw ? 0.82 : 0.75))
                        .frame(maxWidth: .infinity, minHeight: hw ? 24 : 22)
                        .background(on ? Theme.brand : (hw ? HWLook.key : Color.clear))
                        .clipShape(shape)
                        .hmBevel(shape)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    ForEach(TransitionType.allCases) { t in
                        Button((engine.transitionSlots[i].type == t ? "✓ " : "") + t.label) { engine.transitionSlots[i].type = t }
                    }
                }
                .help(Lf("트랜지션 %@ — 클릭: AUTO·T-바에 사용 · 우클릭: 효과 바꾸기 · 바로 실행 ⌥%@", "\(i + 1)", "\(i + 1)"))
            }
        }
        .padding(hw ? 0 : 2)
        .background(hw ? Color.black.opacity(0.6) : Theme.panelDark)
        .clipShape(RoundedRectangle(cornerRadius: hw ? 6 : 7, style: .continuous))
    }
}

/// Hardware-look colours of the transition column.
enum HWLook {
    static let key = Color(white: 0.19)
    static let cream = Color(red: 0.91, green: 0.88, blue: 0.85)
}

/// Hardware-look slider: dark groove, silver thumb.
struct GrooveSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { g in
            let thumbW: CGFloat = 26, w = g.size.width
            let f = (value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound)
            let x = (w - thumbW) * CGFloat(max(0, min(1, f)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.75)).frame(height: 7)
                    .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.68)], startPoint: .top, endPoint: .bottom))
                    .frame(width: thumbW, height: 14)
                    .hwDrop(RoundedRectangle(cornerRadius: 4, style: .continuous), opacity: 0.6, y: 1.5)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let t = Double((d.location.x - thumbW / 2) / max(1, w - thumbW))
                value = range.lowerBound + max(0, min(1, t)) * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: 16)
    }
}

/// Effect and length of the selected transition.
struct TransitionLength: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        let i = max(0, min(3, engine.autoSlot))
        let slot = engine.transitionSlots[i]
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(TransitionType.allCases) { t in
                        Button((slot.type == t ? "✓ " : "") + t.label) { engine.transitionSlots[i].type = t }
                    }
                } label: {
                    if AppLook.hardware {
                        HStack(spacing: 6) {
                            Text(slot.type.label)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(white: 0.85))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(HWLook.key)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .hmBevel(cornerRadius: 5)
                    } else {
                        HStack(spacing: 2) {
                            Text(slot.type.label)
                            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                        }
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("효과 바꾸기"))
                Spacer(minLength: 0)
                Text(Self.seconds(slot.durationMs))
                    .font(.system(size: AppLook.hardware ? 14 : 10, weight: .bold).monospacedDigit())
                    .foregroundColor(Theme.brand)
            }
            let ms = Binding(get: { Double(slot.durationMs) },
                             set: { engine.transitionSlots[i].durationMs = Int(($0 / 50).rounded() * 50) })
            Group {
                if AppLook.hardware {
                    GrooveSlider(value: ms, range: 0...5000)
                } else {
                    Slider(value: ms, in: 0...5000).controlSize(.mini).tint(Theme.brand)
                }
            }
            .help(L("전환 시간 (0–5초)"))
        }
    }
}

extension TransitionLength {
    /// 500 → "0.5 s", 1000 → "1 s", 1250 → "1.25 s"
    static func seconds(_ ms: Int) -> String {
        var t = String(format: "%.2f", Double(ms) / 1000)
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t + " s"
    }
}

/// CUT / AUTO / Quick Play — three equal take buttons.
private struct BigTakeButton: View {
    let title: String
    let sub: String?
    let fill: Color
    let text: Color
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.6)
                if let sub {
                    Text(sub).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).opacity(0.85)
                }
            }
            .multilineTextAlignment(.center)
            .foregroundColor(text)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 72)
            .background(fill.opacity(active ? 0.75 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .hmBevel(cornerRadius: 10)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(active ? 0.9 : 0), lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

/// Overlay 1–8 as round keys in each channel's colour (filled when on air).
private struct OverlayBank: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(L("오버레이")).font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                Spacer()
            }
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(1...4, id: \.self) { col in
                        let channel = row * 4 + col
                        let active = engine.overlayOn[channel - 1]
                        let savedInput = engine.input(withID: engine.overlayIDs[channel - 1])
                        let color = Theme.overlayChannel(channel)
                        Button { engine.toggleOverlayChannel(channel) } label: {
                            Text("\(channel)")
                                .font(.system(size: 11, weight: .heavy).monospacedDigit())
                                .foregroundColor(active ? .white : color.opacity(savedInput == nil ? 0.45 : 1))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(active ? color : (AppLook.hardware ? Color(white: 0.15) : Color.clear)))
                                .overlay(Circle().fill(AppLook.hardware ? LinearGradient(colors: [.white.opacity(active ? 0.22 : 0.05), .black.opacity(active ? 0.15 : 0.2)],
                                                                                         startPoint: .top, endPoint: .bottom)
                                                                        : LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom)))
                                .overlay(Circle().stroke(color.opacity(savedInput == nil ? 0.35 : 0.9), lineWidth: 1.5))
                                .hwDrop(Circle(), opacity: AppLook.hardware ? 0.55 : 0, y: 1.5)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .disabled(savedInput == nil)
                        .help(savedInput.map { Lf("Overlay %@ · 저장된 입력: %@", "\(channel)", $0.name) }
                              ?? Lf("Overlay %@ · 입력 타일에서 소스를 먼저 지정하세요", "\(channel)"))
                    }
                }
            }
        }
    }
}

/// Stinger: the 2.9.3 picker + STINGER button. 2.9.4: the picker chooses Stinger 1–4 (by name) and, as before, the
/// chosen one's media input and cut point; STINGER runs the chosen one. Its full settings are in Tools › Stinger
/// Settings, which opens on the chosen one.
private struct StingerRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var model = StingerSettingsModel.shared

    private func title(_ n: Int) -> String? {
        let c = engine.stingers[n - 1]
        if !c.name.isEmpty { return c.name }
        return engine.input(withID: c.inputID)?.name
    }

    var body: some View {
        let slot = model.tab
        let cfg = engine.stingers[slot - 1]
        let name = engine.input(withID: cfg.inputID)?.name
        HStack(spacing: 4) {
            Menu {
                Section("Stinger") {
                    ForEach(1...SwitcherEngine.stingerCount, id: \.self) { n in
                        Button((slot == n ? "✓ " : "") + "Stinger \(n)" + (title(n).map { " · \($0)" } ?? " · " + L("비어 있음"))
                               + "  ⌃⌥\(n)") { model.tab = n }
                    }
                }
                Section(L("미디어 입력")) {
                    ForEach(engine.inputs.filter { $0.kind == .media }) { i in
                        Button((cfg.inputID == i.id ? "✓ " : "") + i.name) { engine.stingers[slot - 1].inputID = i.id }
                    }
                }
                Section(L("컷 지점")) {
                    ForEach([250, 500, 750, 1000, 1500, 2000], id: \.self) { ms in
                        Button((cfg.cutPointMs == ms ? "✓ " : "") + "\(ms) ms") { engine.stingers[slot - 1].cutPointMs = ms }
                    }
                }
            } label: {
                HStack(spacing: 2) {
                    Text(slot == 1 ? (name ?? "Stinger 1") : "\(slot) · " + (title(slot) ?? "Stinger \(slot)"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .font(.system(size: 10))
                .foregroundColor(Theme.buttonText)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(AppLook.hardware ? HWLook.key : Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .hmBevel(cornerRadius: 5)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(name.map { Lf("%@ · 컷 지점 %@ms", "\($0)", "\(cfg.cutPointMs)") } ?? L("미디어 입력을 지정하세요 (▾)"))
            let on = engine.stingerActive == slot
            let pink = Theme.overlayChannel(5)
            Button { engine.stinger(slot) } label: {
                Text("STINGER")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(on ? .white : pink)
                    .frame(width: 62, height: 24)
                    .background(on ? pink : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(pink, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .disabled(name == nil)
            .help(L("스팅어 실행"))
        }
    }
}

/// Horizontal T-bar (0 at left … 1 at right). Reaching the end completes the transition.
struct HTBar: View {
    @Binding var value: Double
    private final class Latch { var on = false }
    private let latch = Latch()

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let hw = AppLook.hardware
            let handleW: CGFloat = hw ? 26 : 16
            let x = (w - handleW) * CGFloat(value)
            ZStack(alignment: .leading) {
                if hw {
                    Capsule().fill(Color.black.opacity(0.75)).frame(height: h * 0.55)
                        .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.brand)
                        .frame(width: handleW, height: h)
                        .hmBevel(cornerRadius: 5)
                        .offset(x: x)
                } else {
                    Capsule().fill(Color.black.opacity(0.55)).frame(height: 6)
                    Capsule().fill(Theme.brand.opacity(0.45)).frame(width: max(0, x + handleW / 2), height: 6)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.brand)
                        .frame(width: handleW, height: h)
                        .offset(x: x)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if latch.on { return }
                        let v = Double(max(0, min(1, (g.location.x - handleW / 2) / max(1, w - handleW))))
                        value = v
                        if v >= 0.999 { latch.on = true }
                    }
                    .onEnded { _ in latch.on = false }
            )
        }
        .help(L("T-바 — 오른쪽 끝까지 밀면 선택한 트랜지션으로 수동 전환"))
    }
}

// MARK: - Inputs

/// Red "SIGNAL LOST mm:ss" banner (live inputs that stopped delivering frames).
struct SignalLostBadge: View {
    @ObservedObject var input: InputSource
    var big = false

    var body: some View {
        Ticker(every: 1) { _ in
            let secs = Int(Date().timeIntervalSince(input.lostSince ?? Date()))
            Text(String(format: "SIGNAL LOST %d:%02d", secs / 60, secs % 60))
                .font(.system(size: big ? 13 : 10, weight: .heavy).monospacedDigit())
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.live)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .padding(4)
                .allowsHitTesting(false)
        }
    }
}

/// Measured format of an input, e.g. "1080p59.94" (refreshed once a second).
struct InputFormatLabel: View {
    @Environment(SwitcherEngine.self) var engine
    let slot: VideoSlot
    var size: CGFloat = 9

    var body: some View {
        Ticker(every: 1) { _ in
            let st = slot.stats
            // A paused file (e.g. waiting in Preview) delivers no frames, so the measured rate is 0;
            // fall back to the file's declared rate so the format is still shown.
            let shown: VideoSlot.Stats = {
                var s = st
                if s.fps <= 0.5, slot.nominalFPS > 0, s.height > 0 { s.fps = slot.nominalFPS }
                return s
            }()
            if let label = VideoSlot.formatLabel(shown, ntsc: engine.format.fpsDen == 1001) {
                Text(label)
                    .font(.system(size: size, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 3)
                    .background(Color.black.opacity(0.3))
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .lineLimit(1)
                    .fixedSize()
                    .help(slot.followsProgramRate
                          ? String(format: L("%d×%d · 프로그램 레이트로 출력 (페이지 실제 갱신 %.0f fps)"), st.width, st.height, st.updateFPS)
                          : String(format: L("%d×%d · 측정 %.2f fps · 늦게 도착한 프레임 %d"), st.width, st.height, st.fps, st.late))
            }
        }
    }
}

struct InputGrid: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var sheet: SheetRequest?
    /// 0 small, 1 medium, 2 large (input preview size)
    @AppStorage("inputSize") private var inputSize = 1
    @AppStorage("compactInputTiles") private var compactInputTiles = false
    @AppStorage("tileButtonsOnHover") private var tileButtonsOnHover = false
    @AppStorage("inputDockLeft") private var inputDockLeft = false
    @AppStorage(ModulesLayout.key) private var modulesOn = false
    @AppStorage(InterfaceZoom.key) private var zoom = 1.0
    @ViewState private var fileDropTarget = false

    private var widths: (CGFloat, CGFloat) {
        switch inputSize {
        case 0: return (160, 190)
        case 2: return (300, 360)
        default: return (214, 260)
        }
    }

    @AppStorage("inputCategory") private var category = 0      // 0 = all
    @ViewState private var search = ""

    private var shown: [InputSource] {
        engine.inputsForGrid.filter { i in   // 2.9.6: not `inputs` (that follows every input's every change)
            !i.hiddenInInputs &&
            (category == 0 || i.category == category) &&
            (search.isEmpty || i.name.localizedCaseInsensitiveContains(search) || "\(engine.number(of: i))" == search)
        }
    }

    private var foldedInputs: [InputSource] { shown.filter(\.folded) }
    private var expandedInputs: [InputSource] { shown.filter { !$0.folded } }

    var body: some View {
        HStack(spacing: 0) {
            CategoryBar(category: $category, search: $search)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(L("입력"))
                        .font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                    Text("\(shown.count)").font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundColor(.secondary)
                    Spacer()
                    if modulesOn {
                    Menu {
                        ModuleMenuItems(engine: engine)
                    } label: {
                        Label(L("모듈"), systemImage: "plus.rectangle.on.rectangle").font(.system(size: 10, weight: .semibold))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("모듈 추가: 입력과 오디오 믹서 사이의 빠른 조작 열 (Video Cue · Talent Cue · 스코어보드 · Replay · PTZ)"))
                    }
                    Button {
                        compactInputTiles.toggle()
                        engine.inputs.forEach { $0.collapsed = compactInputTiles }
                    } label: {
                        Label(compactInputTiles ? L("타일 펼치기") : L("컴팩트 타일"),
                              systemImage: compactInputTiles ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(L("입력 타일 보기 전환. 접은 상태에서도 미리보기, 컷, 오버레이, 오디오 버튼을 표시합니다."))
                    Button { tileButtonsOnHover.toggle() } label: {
                        Image(systemName: tileButtonsOnHover ? "cursorarrow.rays" : "cursorarrow")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(tileButtonsOnHover ? Theme.accent : .primary)
                    }
                    .buttonStyle(.borderless)
                    .help(tileButtonsOnHover ? L("타일 버튼: 마우스를 올렸을 때만 (클릭하면 항상 보이기)")
                                             : L("타일 버튼: 항상 보이기 (클릭하면 마우스를 올렸을 때만 — 화면이 덜 복잡해집니다)"))
                    Button { withAnimation(.easeInOut(duration: 0.18)) { inputDockLeft.toggle() } } label: {
                        Image(systemName: inputDockLeft ? "rectangle.rightthird.inset.filled" : "sidebar.left")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(inputDockLeft ? L("입력 패널을 아래 전체 폭으로 펼치기") : L("입력 패널을 왼쪽 세로 도크로 배치"))
                }
                .padding(.horizontal, 8).frame(height: 26)
                Divider().overlay(Color.black.opacity(0.35))
                Group {
                // Zoomed (≠ 100 %), SwiftUI scales the AppKit grid with a layer transform and the tiles' own SwiftUI
                // then misses every click: zoomed, the SwiftUI grid is used (Window › Zoom Out on a laptop screen)
                if TileGridAppKit.enabled && InterfaceZoom.effective(zoom) == 1 {
                    // 2.9.6 option: AppKit scroll view, one hosting view per tile — a scroll step does no SwiftUI work
                    AppKitTileGrid(engine: engine, folded: foldedInputs, expanded: expandedInputs, sheet: $sheet,
                                   minWidth: inputDockLeft ? 180 : widths.0, maxWidth: inputDockLeft ? 260 : widths.1,
                                   dockLeft: inputDockLeft,
                                   backdrop: AnyView(InputAreaBackdrop(engine: engine, dropTarget: Binding(get: { fileDropTarget },
                                                                                                           set: { fileDropTarget = $0 }))))
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .background { if TileGrid.enabled { TileGridHost() } }
                } else {
                ScrollView {
                    HStack(alignment: .top, spacing: 6) {
                        if !foldedInputs.isEmpty {
                            FoldedRail(engine: engine, folded: foldedInputs, sheet: $sheet)
                        }

                        if TileFlow.enabled {
                            // 2.9.6 option: every tile built once, so a scroll step does no SwiftUI work
                            TileFlowLayout(minWidth: inputDockLeft ? 180 : widths.0, maxWidth: inputDockLeft ? 260 : widths.1,
                                           spacing: 6) {
                                ForEach(expandedInputs) { input in
                                    InputBox(input: input, number: engine.number(of: input), sheet: $sheet, compactDock: inputDockLeft)
                                }
                            }
                        } else {
                            LazyVGrid(columns: inputDockLeft
                                      ? [GridItem(.flexible(minimum: 180, maximum: 260), spacing: 6, alignment: .top)]
                                      : [GridItem(.adaptive(minimum: widths.0, maximum: widths.1), spacing: 6, alignment: .top)],
                                      alignment: .leading, spacing: 6) {
                                ForEach(expandedInputs) { input in
                                    InputBox(input: input, number: engine.number(of: input), sheet: $sheet, compactDock: inputDockLeft)
                                }
                            }
                        }
                    }
                    .padding(6)
                    // Same room as the AppKit grid: the glass bottom bar floats over the input area's bottom edge,
                    // so without it the last row's bus buttons stay under the bar at the scroll end.
                    .padding(.bottom, AppKitTileDocView.bottomBarInset)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                }
                .background { if TileGrid.enabled { TileGridHost() } }
                }
                }
                // Finder → empty input area: new inputs from the dropped files (⌥ = several videos as one List)
                .onDrop(of: [.fileURL], isTargeted: Binding(get: { fileDropTarget }, set: { fileDropTarget = $0 })) { providers in
                    FileDrop.add(providers, engine: engine)
                }
                .overlay {
                    if fileDropTarget {
                        RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .overlay(Text(L("놓으면 새 입력으로 추가 · ⌥ 여러 영상 = List · ⌘ 타일 위 = 파일 교체")).font(.caption)
                                .padding(6).background(Color.black.opacity(0.7)).clipShape(RoundedRectangle(cornerRadius: 4)))
                            .padding(4)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .top) {
                if category != 0 { Rectangle().fill(InputCategory.color(category)).frame(height: 2) }
            }
        }
        .frame(width: inputDockLeft ? 290 : nil)
        .background(BrushedMetal(base: Theme.window))
        .contextMenu { InputAreaMenuItems(engine: engine) }
    }
}

/// The input area's right-click menu (2.9.6: one view, for the SwiftUI grid and the AppKit grid's backdrop).
struct InputAreaMenuItems: View {
    let engine: SwitcherEngine
    @AppStorage("inputSize") private var inputSize = 1
    @AppStorage("compactInputTiles") private var compactInputTiles = false
    @AppStorage("tileButtonsOnHover") private var tileButtonsOnHover = false

    var body: some View {
            Picker(L("입력 크기"), selection: $inputSize) {
                Text(L("작게")).tag(0)
                Text(L("보통")).tag(1)
                Text(L("크게")).tag(2)
            }
            Divider()
            Button(L("모든 입력 접기")) { engine.inputs.forEach { $0.folded = true } }
            Button(L("모든 입력 펼치기")) { engine.inputs.forEach { $0.folded = false } }
            Button(L("컴팩트 타일 모드 전환")) {
                compactInputTiles.toggle()
                engine.inputs.forEach { $0.collapsed = compactInputTiles }
            }
            Toggle(L("타일 버튼은 마우스를 올렸을 때만"), isOn: $tileButtonsOnHover)
            Button(L("오디오 전용 입력만 접기")) {
                engine.inputs.forEach { if $0.kind.isAudioOnly { $0.collapsed = true } }
            }
    }
}

/// AppKit tile grid: the empty area behind the tiles keeps the input area's right-click menu and Finder file drop
/// (a drop on a tile still goes to the tile).
struct InputAreaBackdrop: View {
    let engine: SwitcherEngine
    @Binding var dropTarget: Bool

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in FileDrop.add(providers, engine: engine) }
            .contextMenu { InputAreaMenuItems(engine: engine) }
    }
}

/// The input area's left rail of folded inputs (2.9.6: one view, shared by the SwiftUI and AppKit grids).
struct FoldedRail: View {
    let engine: SwitcherEngine
    let folded: [InputSource]
    @Binding var sheet: SheetRequest?

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "rectangle.compress.vertical")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.secondary)
                .overlay(alignment: .topTrailing) {
                    Text("\(folded.count)")
                        .font(.system(size: 7, weight: .bold).monospacedDigit())
                        .foregroundColor(.white)
                        .offset(x: 7, y: -4)
                }
                .frame(height: 18)
                .help(L("접힌 입력"))

            ForEach(folded) { input in
                FoldedInputRow(input: input, number: engine.number(of: input), sheet: $sheet)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 54)
        .padding(.vertical, 5)
        .background(Theme.panel.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// A folded source becomes a narrow vertical tab in the input area's left rail.
struct FoldedInputRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: InputSource
    let number: Int
    @Binding var sheet: SheetRequest?

    private var stateColor: Color {
        switch input.state {
        case Int32(MC_STATE_RUNNING): return .green
        case Int32(MC_STATE_CONNECTING): return .yellow
        case Int32(MC_STATE_ERROR): return .red
        default: return .gray
        }
    }

    private var selectedColor: Color {
        if engine.programID == input.id { return Theme.program }
        if engine.previewID == input.id { return Theme.preview }
        if let channel = engine.overlayChannels(of: input.id).first { return Theme.overlayChannel(channel) }
        return Theme.button
    }

    private var overlayChannels: [Int] { engine.overlayChannels(of: input.id) }

    var body: some View {
        VStack(spacing: 5) {
            Text("\(number)")
                .font(.system(size: 12, weight: .heavy).monospacedDigit())
                .foregroundColor(.white)
            Circle().fill(stateColor).frame(width: 7, height: 7)
            Text(input.name)
                .font(.system(size: 8, weight: .semibold))
                .lineLimit(3).multilineTextAlignment(.center)
                .foregroundColor(.white.opacity(0.88))
                .frame(maxHeight: .infinity)
            if !overlayChannels.isEmpty {
                VStack(spacing: 2) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(0..<4, id: \.self) { col in
                                let index = row * 4 + col
                                if overlayChannels.indices.contains(index) {
                                    let channel = overlayChannels[index]
                                    Text("\(channel)")
                                        .font(.system(size: 7, weight: .heavy).monospacedDigit())
                                        .foregroundColor(.white)
                                        .frame(width: 8, height: 9)
                                        .background(Theme.overlayChannel(channel))
                                        .clipShape(RoundedRectangle(cornerRadius: 2))
                                }
                            }
                        }
                    }
                }
            }
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { input.folded = false }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 26, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("입력 타일 펼치기"))
        }
        .padding(.vertical, 6)
        // minHeight (not a fixed height): number + dot + name + overlay chips + chevron need more
        // than 76 pt once overlay chips appear; a fixed frame clipped the chevron/number.
        .frame(width: 46)
        .frame(minHeight: 76)
        .background(selectedColor.opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture { engine.setPreview(input.id) }
        .contextMenu {
            Button(L("미리보기로 선택")) { engine.setPreview(input.id) }
            Button(L("펼치기")) { withAnimation(.easeInOut(duration: 0.15)) { input.folded = false } }
            Button(L("속성…")) { sheet = SheetRequest(kind: input.kind, editing: input, mode: .properties) }
            Button(L("입력 설정…")) { sheet = SheetRequest(kind: input.kind, editing: input) }
            Button(L("가상 입력 복사")) { engine.createVirtualInput(of: input) }
                .disabled(input.kind.isAudioOnly)
            Button(L("가상 입력 만들기 (Virtual PTZ)…")) { VirtualPTZEngine.openCreate(for: input) }
                .disabled(input.kind.isAudioOnly)
        }
        .draggable(input.id.uuidString) { Text("\(number). \(input.name)").padding(6).background(Theme.panel) }
        .onDrop(of: FileDrop.dropTypes, isTargeted: nil) { providers in
            // a file from Finder replaces this input's source; a dragged tile reorders
            FileDrop.dropOnTile(providers, input: input, number: number, engine: engine)
        }
        .help(L("번호는 원래 입력 번호를 유지 · 클릭: Preview 선택 · 화살표: 타일 펼치기 · 우클릭: 추가 작업"))
    }
}

/// vMix input categories: colour tabs to the left of the input bar (+ search).
enum InputCategory {
    static let colors: [Color] = [.gray, Color(red: 0.86, green: 0.2, blue: 0.2), Color(red: 0.2, green: 0.7, blue: 0.3),
                                  Color(red: 0.95, green: 0.55, blue: 0.1), Color(red: 0.6, green: 0.3, blue: 0.85),
                                  Color(red: 0.1, green: 0.75, blue: 0.8), Color(red: 0.2, green: 0.45, blue: 0.95)]
    static let defaultNames = ["", "RED", "GREEN", "ORANGE", "PURPLE", "AQUA", "BLUE"]
    static func color(_ i: Int) -> Color { colors[max(0, min(colors.count - 1, i))] }
    static func name(_ i: Int) -> String {
        let n = UserDefaults.standard.string(forKey: "categoryName\(i)") ?? ""
        return n.isEmpty ? defaultNames[max(0, min(6, i))] : n
    }
    /// The category tab open in the input bar (0 = ALL). New inputs added while a tab is open land in it.
    static var current: Int { max(0, min(6, UserDefaults.standard.integer(forKey: "inputCategory"))) }
}

struct CategoryBar: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var category: Int
    @Binding var search: String
    @ViewState private var searching = false
    @ViewState private var renaming: Int? = nil
    @ViewState private var newName = ""
    @ViewState private var dropTarget: Int? = nil

    var body: some View {
        VStack(spacing: 4) {
            tab(0, label: "ALL")
            ForEach(1...6, id: \.self) { k in
                let n = engine.inputs.filter { $0.category == k }.count
                tab(k, label: n > 0 ? "\(n)" : "")
                    .contextMenu {
                        Button(L("이름 바꾸기…")) { newName = InputCategory.name(k); renaming = k }
                    }
            }
            Spacer()
            Button { searching.toggle(); if !searching { search = "" } } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 24)
                    .background(search.isEmpty ? Theme.button : Theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
            }
            .buttonStyle(.plain)
            .help(L("입력 이름/번호로 찾기"))
            .popover(isPresented: $searching, arrowEdge: .trailing) {
                TextField(L("입력 이름 또는 번호"), text: $search)
                    .textFieldStyle(.roundedBorder).frame(width: 200).padding(8)
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 3)
        .frame(width: 34)
        .background(Theme.panelDark)
        .alert(L("카테고리 이름"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("", text: $newName)
            Button(L("저장")) { if let k = renaming { UserDefaults.standard.set(newName, forKey: "categoryName\(k)") }; renaming = nil }
            Button(L("취소"), role: .cancel) { renaming = nil }
        }
    }

    private func tab(_ k: Int, label: String) -> some View {
        Button { category = k } label: {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 26, height: 24)
                .background(InputCategory.color(k).opacity(category == k ? 1 : 0.55))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(Color.white, lineWidth: category == k ? 2 : 0))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .hmBevel(cornerRadius: Theme.radius)
                .scaleEffect(dropTarget == k ? 1.15 : 1)
                .animation(.easeOut(duration: 0.1), value: dropTarget)
        }
        .buttonStyle(.plain)
        // a dragged input tile (its UUID string) dropped on a tab gets that category; on ALL it loses it
        .onDrop(of: [.utf8PlainText, .plainText], isTargeted: Binding(get: { dropTarget == k },
                                                                    set: { dropTarget = $0 ? k : (dropTarget == k ? nil : dropTarget) })) { providers in
            assign(providers, to: k)
        }
        .help(k == 0 ? L("모든 입력 (입력을 여기로 끌면 카테고리 해제)")
                     : Lf("%@ 카테고리 (입력을 여기로 끌어서 지정 · 우클릭: 이름 바꾸기)", InputCategory.name(k)))
    }

    private func assign(_ providers: [NSItemProvider], to k: Int) -> Bool {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
            guard let s = s as? String, let id = UUID(uuidString: s) else { return }
            DispatchQueue.main.async {
                guard let input = engine.inputs.first(where: { $0.id == id }) else { return }
                input.category = k
                engine.lastMessage = k == 0 ? Lf("%@: 카테고리 해제", input.name)
                                            : Lf("%@ → %@", input.name, InputCategory.name(k))
            }
        }
        return true
    }
}

/// Catches a right-click on the view it covers (vMix: right-click an input title to collapse it).
struct RightClickCatcher: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> RightClickView {
        let v = RightClickView()
        v.action = action
        return v
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: RightClickView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: RightClickView, context: Context) { v.action = action }

    final class RightClickView: NSView {
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            // only claim right-clicks; everything else falls through to SwiftUI
            guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.type == .rightMouseUp else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { action?() }
    }
}

struct InputBox: View {
    /// Hardware look: squarer corners (like a hardware multiviewer); the clean look keeps Theme.radius.
    private var tileRadius: CGFloat { AppLook.hardware ? 3 : Theme.radius }
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: InputSource
    let number: Int
    @Binding var sheet: SheetRequest?
    var compactDock = false
    /// Tile buttons only while the pointer is over the tile (Inputs header / right-click menu). Off = as before.
    @AppStorage("tileButtonsOnHover") private var buttonsOnHover = false
    @AppStorage(ReplaySlotChip.tidyKey) private var tidyTiles = false   // option, off by default
    @ViewState private var hovering = false
    /// 2.9.6 light tiles (default on, `defaults write … tileLite -bool NO` = 2.9.5 tiles): until the pointer is over the
    /// tile, the ⚙ menu is a plain glyph, the button rows are drawn without Buttons / tooltips / context menus, and the
    /// only tooltip is the picture's. The real controls (identical faces) come in on hover, before any click.
    @AppStorage("tileLite") private var lite = true
    @ViewState private var tileHover = false
    private var idle: Bool { lite && !tileHover }
    private var helpOn: Bool { !idle }
    @ViewState private var confirmNDIReconnect = false
    /// A HyperDeck linked to this input puts its clip and buttons under the picture (option, off by default).
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeckOn = false

    /// 2.9.6: per-tile tally object, so a cut doesn't redraw every tile.
    private var tallyCode: Int { engine.tileTally(for: input.id).code }
    private var isProgram: Bool { tallyCode == 1 }
    private var isPreview: Bool { tallyCode == 2 }
    /// Double-click: a stream input (SRT, RTMP, UDP…) opens its connection settings — address, latency,
    /// the recent / saved SRT list; every other input opens Input Settings (vMix habit).
    private var doubleClickSheet: SheetRequest {
        input.kind == .stream ? SheetRequest(kind: input.kind, editing: input)
                              : SheetRequest(kind: input.kind, editing: input, mode: .properties)
    }

    private var headerColor: Color {
        if isProgram { return Theme.program }
        if isPreview { return Theme.preview }
        if tallyCode > 10 { return Theme.overlayChannel(tallyCode - 10) }
        return Theme.panel
    }

    private var stateColor: Color {
        switch input.state {
        case Int32(MC_STATE_RUNNING): return .green
        case Int32(MC_STATE_CONNECTING): return .yellow
        case Int32(MC_STATE_ERROR): return .red
        default: return .gray
        }
    }

    @ViewBuilder private var listNowPlaying: some View {
        if let media = input as? FFmpegInput, media.isList,
           media.playlist.indices.contains(media.playlistIndex) {
            HStack(spacing: 5) {
                Image(systemName: media.playing ? "play.fill" : "pause.fill")
                    .foregroundColor(media.playing ? Theme.program : .secondary)
                Text("\(media.playlistIndex + 1)/\(media.playlist.count)")
                    .fontWeight(.semibold).monospacedDigit().foregroundColor(.secondary)
                Text((media.playlist[media.playlistIndex] as NSString).lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundColor(Theme.buttonText)
                Spacer(minLength: 0)
                Button { media.previousItem() } label: { Image(systemName: "backward.end.fill") }
                    .help(L("이전 리스트 항목"))
                Button { media.nextItem() } label: { Image(systemName: "forward.end.fill") }
                    .help(L("다음 리스트 항목"))
            }
            .font(.system(size: 9))
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Theme.panel.opacity(0.9))
            .help(L("현재 재생 중인 리스트 항목 · 속성 › List에서 전체 순서 관리"))
        }
    }

    var body: some View {
        let _ = UIDebug.on ? Self._printChanges() : ()
        VStack(spacing: 0) {
            // Title bar: number + name, settings / close
            HStack(spacing: 4) {
                Text("\(number)")
                    .font(.system(size: 12, weight: .heavy))
                Text(input.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .tileHelp(input.name, helpOn)
                fillKeyBadge
                if input.hasHeld {
                    Text(L("송출 대기")).font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 3))
                        .tileHelp(L("변경 사항은 프리뷰에만 보입니다 — 다음 전환이나 '변경 사항 송출'로 방송에 나갑니다"), helpOn)
                }
                // option "tidy tiles": shown only once the input records for Replay (assign it in the ⚙ menu › Replay)
                if !(input is ReplayInput) { ReplaySlotChip(input: input) }
                if let ndi = input as? NDIInput { NDIHealthDot(input: ndi) }
                if AVSyncMonitor.shared.flagged.contains(input.id) { AVSyncTileMark() }   // B1 watch: A/V off > 1 frame
                Circle().fill(stateColor).frame(width: 7, height: 7)
                    .tileHelp(input.status, helpOn)
                if tidyTiles {
                Button { sheet = SheetRequest(kind: input.kind, editing: input, mode: .properties) } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 10))
                        .frame(width: 16, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tileHelp(L("속성 (위치·색보정·오디오·재생)…"), helpOn)
                }
                if idle { gearGlyph } else { gearMenu }
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { input.folded.toggle() }
                } label: {
                    Image(systemName: input.folded ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tileHelp(input.folded ? L("펼치기") : L("접기 (제목만 표시)"), helpOn)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(AppSkin.isMono ? Theme.panelDark : headerColor)
            .contentShape(Rectangle())
            .onTapGesture {
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                    sheet = doubleClickSheet
                } else if input.collapsed || input.folded {
                    engine.setPreview(input.id)
                }
            }
            .overlay(RightClickCatcher { withAnimation(.easeInOut(duration: 0.15)) { input.folded.toggle() } })
            .tileHelp(input.kind == .stream ? L("더블클릭: 연결 설정 (SRT 주소·Latency) · 우클릭: 접기/펼치기")
                                            : L("더블클릭: Input Settings · 우클릭: 접기/펼치기"), helpOn)

            if input.folded {
                EmptyView()
            } else if !input.collapsed && !compactDock {
                expandedBody
            } else {
                compactBody
            }
        }
        .background {
            // 2.9.6 option "Metal tile grid": the panel is drawn by the input area's one Metal layer
            if TileGrid.enabled { TileGridMarker(input: input, role: .panel, radius: tileRadius, color: Theme.panel) } else { Theme.panel }
        }
        .clipShape(RoundedRectangle(cornerRadius: tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: tileRadius, style: .continuous).stroke(dropTarget ? Color.white : Color.clear, lineWidth: 2))
        .overlay(RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
            .stroke(headerColor == Theme.panel ? (AppSkin.isMono ? Theme.hairline : Color.black.opacity(0.5)) : headerColor, lineWidth: 2))
        .onHover { h in
            guard lite else { return }
            if h {
                TileMenuWatch.start()
                if !tileHover { tileHover = true }
            } else {
                // keep the real ⚙ / overlay-key menus in place while one of them is open
                TileMenuWatch.whenIdle { if tileHover { tileHover = false } }
            }
        }
        .draggable(input.id.uuidString) {
            Text("\(number). \(input.name)").padding(6).background(Theme.panel)
        }
        .onDrop(of: FileDrop.dropTypes, isTargeted: Binding(get: { dropTarget }, set: { dropTarget = $0 })) { providers in
            // vMix: drag an input onto another to change the order · a file from Finder replaces the source
            FileDrop.dropOnTile(providers, input: input, number: number, engine: engine)
        }
    }

    /// The ⚙ glyph as the real menu draws it — a plain image while the pointer is elsewhere (no NSPopUpButton per tile).
    private var gearGlyph: some View {
        Image(systemName: "gearshape.fill").font(.system(size: 10))
            .foregroundColor(input.category > 0 ? InputCategory.color(input.category) : .primary)
            .frame(width: 16)
            .contentShape(Rectangle())
            .onTapGesture { tileHover = true }   // no hover seen yet (scrolled under a still pointer): bring the menu in
    }

    private var gearMenu: some View {
                Menu {
                    if let t = input as? TitleInput, t.document.template == .liveCaptions {
                        Button(L("실시간 자막 설정…")) { sheet = SheetRequest(kind: input.kind, editing: input, mode: .captions) }
                    }
                    if input.kind == .title {
                        Button(L("H 타이틀 편집기…")) { sheet = SheetRequest(kind: input.kind, editing: input, mode: .title) }
                    }
                    Button(input.folded ? L("펼치기") : L("접기 (제목만 표시)")) { input.folded.toggle() }
                    Button(input.collapsed ? L("타일 펼치기") : L("컴팩트 타일")) { input.collapsed.toggle() }
                    Button(L("속성 (위치·색보정·오디오·재생)…")) {
                        sheet = SheetRequest(kind: input.kind, editing: input, mode: .properties)
                    }
                    Button(L("소스 설정…")) { sheet = SheetRequest(kind: input.kind, editing: input) }
                    Button(L("스냅샷 저장")) { engine.snapshot(input: input) }
                    if !(input is ReplayInput) { Menu(L("리플레이 소스")) { ReplaySlotMenuItems(input: input) } }
                    if input.supportsTransport { Button(L("처음부터 (Restart)")) { input.restart() } }
                    if let media = input as? FFmpegInput, media.kind == .media, !media.config.url.isEmpty {
                        Button(media.isSoftwareDecoded ? L("최적화 미디어 만들기 (ProRes) — 권장: CPU 디코딩 중")
                                                       : L("최적화 미디어 만들기 (ProRes)")) {
                            let path = media.config.url
                            let name = (path as NSString).lastPathComponent
                            engine.lastMessage = Lf("ProRes 변환 시작: %@", name)
                            OptimizedMedia.makeProRes(from: path, progress: { p in
                                engine.lastMessage = Lf("ProRes 변환 중 %@%% · %@", "\(Int(p * 100))", name)
                            }, done: { result in
                                switch result {
                                case .success(let out):
                                    media.replaceFile(with: out)
                                    engine.lastMessage = Lf("✓ 최적화 미디어로 교체: %@", (out as NSString).lastPathComponent)
                                case .failure(let err):
                                    engine.lastMessage = Lf("ProRes 변환 실패: %@", err.localizedDescription)
                                }
                            })
                        }
                    }
                    Divider()
                    Button(L("앞으로 이동")) { engine.moveInput(from: number - 1, to: number - 2) }
                    Button(L("뒤로 이동")) { engine.moveInput(from: number - 1, to: number) }
                    Menu(L("카테고리")) {
                        ForEach(0...6, id: \.self) { k in
                            Button((input.category == k ? "✓ " : "   ") + (k == 0 ? L("없음") : InputCategory.name(k))) { input.category = k }
                        }
                    }
                    Divider()
                    Button(L("입력 닫기"), role: .destructive) { InputCloseConfirm.close(input, engine: engine) }
                } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 10))
                        .foregroundColor(input.category > 0 ? InputCategory.color(input.category) : .primary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 16)
    }

    @ViewState private var dropTarget = false
    @AppStorage(InputTileRate.key) private var tileFPS = 6

    @ViewBuilder private var fillKeyBadge: some View {
        if input.alphaKey.mode == "key",
           let key = engine.inputsUntracked.first(where: { $0.id.uuidString == input.alphaKey.keyInputID }) {
            Text("F+K \(engine.number(of: key))")
                .font(.system(size: 8, weight: .bold)).padding(.horizontal, 4).frame(height: 14)
                .background(Color.purple.opacity(0.9), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .tileHelp(Lf("Fill 입력 · Key = 입력 %@", "\(engine.number(of: key))"), helpOn)
        } else {
            KeyTargetBadge(input: input, helpOn: helpOn)
        }
    }

    /// vMix-style compact input tile: retain source identity and useful live controls while
    /// removing the large settings-heavy presentation from the input grid.
    /// Explicitly constrain the monitor viewport to 16:9. LazyVGrid equalizes row heights,
    /// so an unconstrained monitor can otherwise inherit a taller neighbor's height and
    /// make the picture look vertically offset or undersized in only some tiles.
    private var inputMonitor: some View {
        ZStack(alignment: .center) {
            if TileGrid.enabled {
                TileGridMarker(input: input, role: .picture)     // picture drawn by the input area's Metal layer
            } else {
                MonitorView(fps: tileFPS, onActiveChange: { input.setInputTileVisible($0) },
                            placement: { [weak input] in input?.videoAdjust }, tile: true) { input.monitorFrame() }
                    .background(Color.black)
            }
            // vMix habit: click = Preview at once, double-click = Input Settings (the first click has
            // already previewed it). Simultaneous so the single click never waits for a possible second one.
            // AppKit's click count: every click fires at once (no wait for a possible second one).
            Color.clear.contentShape(Rectangle())
                .onTapGesture {
                    engine.setPreview(input.id)
                    if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                        // 3.0.0: a Virtual PTZ input opens its editor
                        if VirtualPTZEngine.isVPTZ(input) { VirtualPTZEngine.openEditor(input) } else { sheet = doubleClickSheet }
                    }
                }
            if VirtualPTZEngine.isVPTZ(input) {   // 3.0.0: Virtual PTZ badge
                Text("⤢")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
                    .foregroundColor(Color(red: 0.91, green: 0.53, blue: 0.16))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(3)
                    .allowsHitTesting(false)
            }
            if input.adjust.fitMode != 0 {
                // the tile is shown as placed in Program; say so when it differs from the raw source
                Text(input.adjust.fitMode == 1 ? "FILL" : "STRETCH")
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(3)
                    .allowsHitTesting(false)
            }
            if input.signalLost {
                SignalLostBadge(input: input)
            } else if input.state == Int32(MC_STATE_ERROR) || input.state == Int32(MC_STATE_CONNECTING) {
                Text(input.status)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .padding(3)
                    .background(Color.black.opacity(0.7))
                    .foregroundColor(input.state == Int32(MC_STATE_ERROR) ? .red : .yellow)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .fixedSize(horizontal: false, vertical: true)
        .contextMenu {
            Button(L("미리보기로 선택")) { engine.setPreview(input.id) }
            Button(L("속성…")) { sheet = SheetRequest(kind: input.kind, editing: input, mode: .properties) }
            Button(L("크게 보기 (별도 창)")) { InputMonitorWindow.show(input, engine: engine) }
            Button(L("AR: 그래픽이 따라가게…")) { ARFollowWindow.show(input, engine: engine) }
                .disabled(input.kind == .audio)
                .help(L("이 카메라에서 사람·말·차를 고르면 이름 타이틀 같은 그래픽이 그 위나 아래에 붙어 따라갑니다"))
            MultiLayoutBoxMenu(input: input)
            Divider()
            Button(L("가상 입력 복사")) { engine.createVirtualInput(of: input) }
                .disabled(input.kind.isAudioOnly)
                .help(L("같은 화면을 다시 디코딩하지 않고 입력을 하나 더 만듭니다. 위치·자르기·레이어는 따로, 재생·소리는 원본을 따라갑니다."))
            Button(L("가상 입력 만들기 (Virtual PTZ)…")) { VirtualPTZEngine.openCreate(for: input) }
                .disabled(input.kind.isAudioOnly)
                .help(L("이 화면의 일부를 잘라 움직이는 입력을 만듭니다 (진행자·게스트·투샷, 사람 자동 따라가기)"))
            if input is NDIInput {
                Divider()
                Button(L("NDI 다시 연결")) {
                    // on air: ask first (the picture holds still for a moment while it reconnects)
                    if engine.tally(of: input) == 1 { confirmNDIReconnect = true } else { reconnectNDI() }
                }
                .help(L("NDI 수신을 바로 새로 시작합니다. 송신기 주소를 다시 찾고 재시도 대기를 건너뜁니다. 다시 연결되는 동안 마지막 화면이 잠깐 멈춰 보입니다."))
            }
        }
        .alert(L("이 NDI 입력은 지금 방송 중입니다. 다시 연결할까요?"), isPresented: $confirmNDIReconnect) {
            Button(L("NDI 다시 연결")) { reconnectNDI() }
            Button(L("취소"), role: .cancel) { }
        } message: {
            Text(L("다시 연결되는 동안 마지막 화면이 잠깐 멈춰 보입니다."))
        }
    }

    /// Only sets a flag for the NDI receive thread: never blocks the main or render thread.
    private func reconnectNDI() {
        guard let n = input as? NDIInput else { return }
        engine.lastMessage = n.reconnect() ? Lf("%@: NDI 다시 연결 중", input.name) : L("NDI 수신기가 열려 있지 않습니다")
    }

    // One tile layout for every size and input kind (compact or expanded), so buttons never
    // appear or disappear depending on tile width. Transport buttons stay in place and dim when
    // the input has no transport (camera, title, NDI …).
    private var compactBody: some View { tileBody }
    private var expandedBody: some View { tileBody }

    private func iconFace(_ symbol: String, active: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(active ? .white : Theme.buttonText)
            .frame(width: 24, height: 22)
            .background(active ? Theme.live : Theme.button)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .hmBevel(cornerRadius: Theme.radius)
    }

    private func tileIcon(_ symbol: String, enabled: Bool = true, active: Bool = false,
                          help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconFace(symbol, active: active) }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
    }

    /// Light tiles, pointer elsewhere: the same face without the Button. A click that arrives without a hover first
    /// (content scrolled under a still pointer) still acts. A disabled key stays a real disabled Button, so its dimmed
    /// look is exactly the Button's.
    @ViewBuilder private func staticIcon(_ symbol: String, enabled: Bool = true,
                                         action: @escaping () -> Void) -> some View {
        if enabled {
            iconFace(symbol).contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            Button(action: action) { iconFace(symbol) }
                .buttonStyle(.plain).disabled(true).opacity(0.35)
        }
    }

    private var muteFace: some View {
        Image(systemName: input.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(input.muted ? .white : Theme.buttonText)
            .frame(width: 24, height: 34)
            .background(input.muted ? Theme.live : Theme.button)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .hmBevel(cornerRadius: Theme.radius)
    }

    @ViewBuilder private var tileBody: some View {
        if buttonsOnHover {
            // calm tiles: picture + name; the buttons come up over the picture while the pointer is on the tile
            VStack(spacing: 3) {
                inputMonitor.help(L("클릭: Preview · 더블클릭: Input Settings"))
                    .overlay(alignment: .topLeading) { if input.config.kind == .videoCall { GuestTileBadge(input: input) } }
                    .overlay(alignment: .topTrailing) { if input is TestSignalInput { TestSignalBadge(onAir: isProgram) } }
                    .overlay(alignment: .bottom) {
                        if hovering {
                            tileControls.padding(.top, 3)
                                .background(Color.black.opacity(0.78))
                        } else if input.muted || input.looping {
                            HStack(spacing: 4) {
                                if input.muted { Image(systemName: "speaker.slash.fill").tileHelp(L("오디오 끄기"), helpOn) }
                                if input.looping { Image(systemName: "repeat").tileHelp(L("Loop"), helpOn) }
                            }
                            .font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(input.muted ? Theme.live : Color.black.opacity(0.7))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(4)
                        }
                    }
                listNowPlaying
                if let deck = input as? SlideDeckInput { TileSlideStrip(deck: deck) }
                if hyperdeckOn { TileHyperDeckSlot(inputID: input.id) }
                if let ml = input as? MultiLayoutInput { TileSceneStrip(ml: ml) }
                if let c = input as? VideoCueInput { TileCueStrip(player: c.player) }
            }
            .padding(.bottom, 3)
            .onHover { h in if hovering != h { hovering = h } }
        } else {
            VStack(spacing: 3) {
                inputMonitor.help(L("클릭: Preview · 더블클릭: Input Settings"))
                    .overlay(alignment: .topLeading) { if input.config.kind == .videoCall { GuestTileBadge(input: input) } }
                    .overlay(alignment: .topTrailing) { if input is TestSignalInput { TestSignalBadge(onAir: isProgram) } }
                listNowPlaying
                if let deck = input as? SlideDeckInput { TileSlideStrip(deck: deck) }
                if hyperdeckOn { TileHyperDeckSlot(inputID: input.id) }
                if let ml = input as? MultiLayoutInput { TileSceneStrip(ml: ml) }
                if let c = input as? VideoCueInput { TileCueStrip(player: c.player) }
                if idle { staticControls } else { tileControls }
            }
        }
    }

    private var tileControls: some View {
        let transport = input.supportsTransport
        return VStack(spacing: 3) {
            // Row 1: Close · Restart · Play/Pause · Cut · Loop  (Quick Play removed)
            HStack(spacing: 3) {
                tileIcon("xmark", help: L("입력 닫기")) { InputCloseConfirm.close(input, engine: engine) }
                tileIcon("backward.end.fill", enabled: transport, help: L("처음부터 (Restart)")) { input.restart() }
                tileIcon(input.playing ? "pause.fill" : "play.fill", enabled: transport,
                         help: input.playing ? L("일시정지") : L("재생")) { input.playing.toggle() }
                FlatButton(title: L("Cut"), height: 22, fontSize: 10) { engine.cutDirect(input.id) }
                FlatButton(title: L("Loop"), active: input.looping, activeColor: Theme.accent, height: 22, fontSize: 10) {
                    input.looping.toggle()
                }
                .disabled(!transport)
                .opacity(transport ? 1 : 0.35)
                tileIcon("display", help: L("크게 보기 (별도 창)")) { InputMonitorWindow.show(input, engine: engine) }
            }
            .padding(.horizontal, 3)

            // Row 2: Audio (left) · Overlay 1–8
            HStack(spacing: 3) {
                Button { input.muted.toggle() } label: { muteFace }
                .buttonStyle(.plain)
                .help(input.muted ? L("오디오 켜기") : L("오디오 끄기"))
                VStack(spacing: 2) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(1...4, id: \.self) { col in
                                let channel = row * 4 + col
                                let assigned = engine.overlayIDs[channel - 1] == input.id
                                let onAir = engine.overlayOn[channel - 1] && assigned
                                OverlayChannelButton(channel: channel, active: onAir, linked: assigned, height: 16, fontSize: 8) {
                                    engine.toggleOverlay(channel, input.id)
                                }
                                .contextMenu { OverlayAssignMenu(input: input); ME2TileOverlayMenu(input: input) }
                                .help(Lf("Overlay %@ · %@", "\(channel)", onAir ? L("출력 중 · 클릭해 종료") : assigned ? L("지정됨 · 클릭해 출력") : L("이 입력을 지정하고 출력")))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 3).padding(.bottom, 3)
        }
    }

    /// `tileControls` drawn without Buttons, tooltips or context menus (light tiles, pointer not over the tile):
    /// the same faces in the same stacks, so the swap on hover changes no pixel. Same actions on a direct click.
    private var staticControls: some View {
        let transport = input.supportsTransport
        return VStack(spacing: 3) {
            HStack(spacing: 3) {
                staticIcon("xmark") { InputCloseConfirm.close(input, engine: engine) }
                staticIcon("backward.end.fill", enabled: transport) { input.restart() }
                staticIcon(input.playing ? "pause.fill" : "play.fill", enabled: transport) { input.playing.toggle() }
                FlatButton(title: L("Cut"), height: 22, fontSize: 10) {}.face
                    .contentShape(Rectangle()).onTapGesture { engine.cutDirect(input.id) }
                if transport {
                    FlatButton(title: L("Loop"), active: input.looping, activeColor: Theme.accent, height: 22, fontSize: 10) {}.face
                        .contentShape(Rectangle()).onTapGesture { input.looping.toggle() }
                } else {
                    FlatButton(title: L("Loop"), active: input.looping, activeColor: Theme.accent, height: 22, fontSize: 10) {}
                        .disabled(true).opacity(0.35)
                }
                staticIcon("display") { InputMonitorWindow.show(input, engine: engine) }
            }
            .padding(.horizontal, 3)

            HStack(spacing: 3) {
                muteFace.contentShape(Rectangle()).onTapGesture { input.muted.toggle() }
                VStack(spacing: 2) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(1...4, id: \.self) { col in
                                let channel = row * 4 + col
                                let assigned = engine.overlayIDs[channel - 1] == input.id
                                let onAir = engine.overlayOn[channel - 1] && assigned
                                OverlayChannelButton(channel: channel, active: onAir, linked: assigned, height: 16, fontSize: 8) {}.face
                                    .contentShape(Rectangle()).onTapGesture { engine.toggleOverlay(channel, input.id) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 3).padding(.bottom, 3)
        }
    }
}

/// `.help` only while `on` (light input tiles: tooltips exist only on the tile under the pointer).
private struct TileHelp: ViewModifier {
    let text: String
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.help(text) } else { content }
    }
}

extension View {
    fileprivate func tileHelp(_ text: String, _ on: Bool) -> some View { modifier(TileHelp(text: text, on: on)) }
}

/// Whether an NSMenu (⚙ pop-up, context menu) is open: a light tile keeps its real controls until it closes,
/// so a menu is never torn out from under the pointer.
@MainActor enum TileMenuWatch {
    private static var depth = 0
    private static var pending: [() -> Void] = []
    private static let observers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TileMenuWatch.depth += 1 }
        },
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                TileMenuWatch.depth = max(0, TileMenuWatch.depth - 1)
                guard TileMenuWatch.depth == 0 else { return }
                let run = TileMenuWatch.pending
                TileMenuWatch.pending = []
                run.forEach { $0() }
            }
        },
    ]
    /// Called on hover enter, before any of the tile's menus can open, so their begin is counted.
    static func start() { _ = observers }
    static func whenIdle(_ f: @escaping () -> Void) {
        _ = observers
        if depth == 0 { f() } else { pending.append(f) }
    }
}

/// "KEY→n" on a key input: depends on other inputs' key settings, so it follows only key-link changes
/// (2.9.6), in this small view instead of the whole tile.
private struct KeyTargetBadge: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource
    let helpOn: Bool
    var body: some View {
        if let fill = engine.inputsKeyLinked.first(where: {
            $0.id != input.id && $0.alphaKey.mode == "key" && $0.alphaKey.keyInputID == input.id.uuidString
        }) {
            Text("KEY→\(engine.number(of: fill))")
                .font(.system(size: 8, weight: .bold)).padding(.horizontal, 4).frame(height: 14)
                .background(Color.blue.opacity(0.9), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .tileHelp(Lf("입력 %@의 Key 신호", "\(engine.number(of: fill))"), helpOn)
        }
    }
}

// MARK: - Audio mixer (vertical channel strips)

struct AudioMixerPanel: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    /// 2.9.6: read once here for every strip (not one defaults observer per strip)
    @AppStorage(MuteOnly.key) private var muteOnlyOn = false
    /// Height of the strips' scroll area; below `tightBelow` the strips' normal paddings + 90 pt fader
    /// (plus a legacy scroller) don't fit, and the bottom key row would be clipped.
    @ViewState private var stripAreaHeight: CGFloat = 0
    private static let tightBelow: CGFloat = 332
    @Binding var sheet: SheetRequest?
    @Binding var inputStripsCollapsed: Bool
    /// Docked mixer only: opens it as a separate window
    var onPopOut: (() -> Void)? = nil
    /// In the main window's module row: the same header as the other modules (⋯ menu, open as window, hide).
    var module: ModuleMenuBuilder? = nil
    @ViewState private var showAudioOutputs = false
    @AppStorage("audioMetersCollapsed") private var metersCollapsed = false
    /// What the input faders control: 0 = the channel (Master), 1…7 = that bus's own level per input (sends on faders)
    @AppStorage("mixerFaderBus") private var faderBusStored = 0
    private var faderBusPick: Binding<Int> {
        guard let mirror else { return $faderBusStored }
        return Binding(get: { mirror.faderBus }, set: { mirror.faderBus = $0 })
    }
    private var faderBus: Int { let b = faderBusPick.wrappedValue; return engine.visibleBuses.contains(b) ? b : 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if module == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.accent)
                        Text(inputStripsCollapsed ? "Audio" : "Audio Mixer")
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                } else {
                    // module row: title and controls on one line (right-click: move / hide, as on every module)
                    HStack(spacing: 5) {
                        Image(systemName: ModuleKind.audioMixer.symbol)
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                        Text("Audio Mixer").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).lineLimit(1)
                    }
                    .layoutPriority(-1)
                    .contextMenu {
                        if let module {
                            ForEach(Array(module.items().enumerated()), id: \.offset) { _, item in
                                Button(item.title, action: item.action).disabled(!item.enabled)
                            }
                        }
                    }
                }
                if !inputStripsCollapsed {
                    // headphone (monitor) volume; in the module row with an icon in front (it read as an unlabeled slider)
                    HStack(spacing: 3) {
                        if module != nil {
                            Image(systemName: "headphones").font(.system(size: 9, weight: .semibold)).foregroundColor(.secondary)
                        }
                        Slider(value: engine.headphones, in: 0...1)
                            .controlSize(.mini)
                            .frame(width: 54)
                    }
                    .help(L("헤드폰 볼륨"))
                }
                Spacer(minLength: 4)
                if !inputStripsCollapsed && !engine.visibleBuses.isEmpty {
                    Picker("", selection: faderBusPick) {
                        Text("M").tag(0)
                        ForEach(engine.visibleBuses, id: \.self) { b in Text(AudioBus.all[b]).tag(b) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .fixedSize()
                    .help(L("입력 페이더가 조절하는 것: M = 채널(Master), A–G = 그 버스로 보내는 입력별 레벨 (Master는 그대로)"))
                    if faderBus > 0 {
                        // which mix the faders are on now, in the bus colour
                        Text("→ " + engine.busSettings[faderBus].title(faderBus))
                            .font(.system(size: 10, weight: .bold)).foregroundColor(.white).lineLimit(1)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(BusLook.color(engine, faderBus), in: RoundedRectangle(cornerRadius: 4))
                            .frame(maxWidth: 140)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                    }
                }
                Button { withAnimation(.easeInOut(duration: 0.15)) { metersCollapsed.toggle() } } label: {
                    Image(systemName: metersCollapsed ? "waveform" : "waveform.path")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(metersCollapsed ? .secondary : Theme.accent)
                        .frame(width: 26, height: 24)
                        .background(metersCollapsed ? Color.clear : Theme.button.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help(metersCollapsed ? L("오디오 레벨 미터 펼치기") : L("오디오 레벨 미터 접기"))
                BusManagerButton()
                // Keep output routing reachable even when the mixer is collapsed or narrow.
                Button { showAudioOutputs = true } label: {
                    Image(systemName: "cable.connector.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Theme.button.opacity(0.55), in: RoundedRectangle(cornerRadius: 5))
                .help(L("Audio Outputs — Master, Headphones, Bus A–G의 CoreAudio 장치와 채널 지정"))
                Toggle(isOn: engine.monitor) {
                    Image(systemName: engine.monitorOn ? "headphones" : "headphones")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 27, height: 24)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help(L("헤드폰 모니터. Solo가 켜져 있으면 Solo 신호를 듣습니다."))
                if let onPopOut, module == nil {
                    Button(action: onPopOut) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Audio Mixer를 별도 창으로 열기 (창을 닫으면 다시 여기로)"))
                }
                Button { withAnimation(.easeInOut(duration: 0.18)) { inputStripsCollapsed.toggle() } } label: {
                    Image(systemName: inputStripsCollapsed ? "chevron.left" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(inputStripsCollapsed ? L("오디오 입력 채널 펼치기") : L("오디오 입력 채널 접기"))
                if let module {
                // the module controls, as on every module: ⋯ menu, open as window, hide
                Menu {
                    ForEach(Array(module.items().enumerated()), id: \.offset) { _, item in
                        Button(item.title, action: item.action).disabled(!item.enabled)
                    }
                    if let onPopOut {
                        Divider()
                        Button(L("창으로 열기"), action: onPopOut)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 11))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L("모듈 메뉴"))
                if let onPopOut {
                    Button(action: onPopOut) { Image(systemName: "macwindow").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.borderless)
                        .help(L("Audio Mixer를 별도 창으로 열기 (창을 닫으면 다시 여기로)"))
                }
                Button { module.engine.bottomLayout.remove(module.module.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.borderless)
                .help(L("오디오 믹서 숨기기"))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: module == nil ? 30 : 28)
            .background(module == nil ? AnyShapeStyle(LinearGradient(colors: [Theme.panelDark, Theme.panel], startPoint: .top, endPoint: .bottom))
                                      : AnyShapeStyle(Color.clear))
            .overlay(alignment: .bottom) {
                if module == nil { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                else { Divider().overlay(Color.black.opacity(0.35)) }
            }
            .sheet(isPresented: $showAudioOutputs) { AudioOutputsSheet().environment(own).environment(\.mixerMirror, mirror) }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 2) {
                    ChannelStrip(title: "Master", volume: engine.bus(0, \.volume), muted: engine.bus(0, \.muted),
                                 meter: { [engine] in engine.meter(bus: 0) }, highlight: Theme.accent,
                                 fx: engine.bus(0, \.fx), eqStrip: DetailedEQ.ref(bus: 0), onTitleTap: { faderBusPick.wrappedValue = 0 }) {
                        Color.clear
                    }
                    ForEach(engine.visibleBuses, id: \.self) { b in
                        BusChannelStrip(index: b)
                    }
                    AddBusColumn()
                    Rectangle().fill(Color.black).frame(width: 2)
                    if !inputStripsCollapsed {
                        // a bus chosen at the top: only the inputs that are on that bus
                        ForEach(engine.inputs.filter { $0.hasAudio && $0.audioFX.visibleInMixer
                                    && (faderBus == 0 || $0.onBus(AudioBus.all[faderBus])) }) { input in
                            InputChannelStrip(input: input, number: engine.number(of: input), faderBus: faderBus, muteOnlyOn: mirror?.muteOnly ?? muteOnlyOn) {
                                sheet = SheetRequest(kind: input.kind, editing: input, mode: .properties, tab: 4)
                            }
                        }
                    }
                }
                .padding(4)
                .frame(maxHeight: .infinity, alignment: .top)
                // a click on an empty part of the mixer: back to the channel faders (Master)
                .background(Color.black.opacity(0.001).onTapGesture { faderBusPick.wrappedValue = 0 })
            }
            .scrollIndicators(.visible)   // always show: the last strips can be off-screen
            .frame(maxHeight: .infinity)
            // 2.9.6: measured only when the panel is resized (not per frame)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { stripAreaHeight = g.size.height }
                    .onChange(of: g.size.height) { _, h in stripAreaHeight = h }
            })
            .environment(\.mixerTight, stripAreaHeight > 0 && stripAreaHeight < Self.tightBelow)
        }
        // in the module row: no own fill, so the window's (hardware) background shows, as behind Video Cue
        .background(module == nil ? Theme.panel : Color.clear)
    }
}

struct AudioOutputsSheet: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @Environment(\.dismiss) private var dismiss
    private let ownDevices = CoreAudioOutputs.devices().map { MixerDevice(id: $0.uid, name: $0.name, channels: $0.channels) }
    private var devices: [MixerDevice] { mirror?.devices ?? ownDevices }

    private var names: [String] { ["Master", "Bus A", "Bus B", "Bus C", "Bus D", "Bus E", "Bus F", "Bus G", "Headphones"] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Audio Outputs")).font(.title2.bold())
            Text(L("각 믹스를 실제 CoreAudio 장치와 스테레오 채널 쌍으로 보냅니다. Headphones는 Solo가 켜지면 Solo 믹스를 출력합니다."))
                .font(.caption).foregroundColor(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text(L("믹스")).bold(); Text(L("사용")).bold(); Text(L("출력 장치")).bold(); Text(L("채널")).bold()
                }.font(.caption)
                ForEach(0..<9, id: \.self) { index in
                    routeRow(index)
                }
            }
            Divider()
            Text(L("같은 다채널 인터페이스에서 Master=1–2, Bus A=3–4처럼 지정할 수 있습니다. 동일 장치·채널을 여러 믹스에 중복 지정하면 신호가 합산될 수 있습니다."))
                .font(.caption).foregroundColor(.orange)
            HStack { Spacer(); Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(18).frame(width: 720)
        .onAppear { mirror?.loadDevices() }
    }

    @ViewBuilder private func routeRow(_ index: Int) -> some View {
        let route = engine.audioOutputRoutes[index]
        let selected = devices.first { $0.id == route.deviceUID }
        GridRow {
            Text(names[index]).font(.system(size: 12, weight: .semibold)).frame(width: 90, alignment: .leading)
            Toggle("", isOn: index == 8 ? engine.monitor : binding(index, \.enabled)).labelsHidden()
            Picker("", selection: binding(index, \.deviceUID)) {
                Text(L("시스템 기본 출력")).tag("")
                ForEach(devices) { Text($0.name).tag($0.id) }
            }.labelsHidden().frame(width: 360)
            Picker("", selection: binding(index, \.firstChannel)) {
                let channels = max(2, selected?.channels ?? 2)
                ForEach(Array(stride(from: 0, to: channels, by: 2)), id: \.self) { c in
                    Text("\(c + 1)–\(min(c + 2, channels))").tag(c)
                }
            }.labelsHidden().frame(width: 90).disabled(route.deviceUID.isEmpty)
        }
    }

    private func binding<T>(_ index: Int, _ keyPath: WritableKeyPath<AudioOutputRoute, T>) -> Binding<T> {
        Binding(get: { engine.audioOutputRoutes[index][keyPath: keyPath] }, set: { value in
            var routes = engine.audioOutputRoutes
            routes[index][keyPath: keyPath] = value
            engine.audioOutputRoutes = routes
        })
    }
}

/// Name-plate clicks: a double-click handler (if any) is checked first, then the single click.
struct TitleTaps: ViewModifier {
    var single: (() -> Void)?
    var double: (() -> Void)?
    func body(content: Content) -> some View {
        if let double, let single {
            content.contentShape(Rectangle()).onTapGesture(count: 2, perform: double).onTapGesture(perform: single)
        } else if let single {
            content.contentShape(Rectangle()).onTapGesture(perform: single)
        } else if let double {
            content.contentShape(Rectangle()).onTapGesture(count: 2, perform: double)
        } else {
            content
        }
    }
}

/// The plugins of a channel strip: one row under the name with a dropdown (switch Gate / EQ / Compressor on
/// or off, open their settings) and a button that opens the settings.
struct PluginRow: View {
    static let height: CGFloat = 20
    @Binding var fx: AudioFX
    /// Input strips only: gain before the fader, for a source that is too quiet even with the fader all the way up.
    var gain: Binding<Float>? = nil
    /// 2.9.1 input strips only: the input whose audio delay the FX menu edits
    var delayInput: InputSource? = nil
    /// The strip, for the detailed EQ window (DetailedEQ.ref); nil = no "Detailed EQ…" button.
    var eqStrip: String? = nil
    @Environment(\.openWindow) private var openWindow
    @ViewState private var editing: PluginKind? = nil
    @ViewState private var editingGain = false
    @ViewState private var editingDelay = false
    @ObservedObject private var library = AUPluginLibrary.shared
    @ObservedObject private var host = AUHost.shared
    @Environment(\.mixerMirror) private var mirror
    /// Audio Units: switched on / error of a slot, on the Mac this strip belongs to
    private var auOn: Bool { mirror?.auOn ?? AUChainBox.enabled }
    private func auError(_ id: UUID) -> String? { mirror.map { $0.auInfo[id.uuidString]?.err } ?? host.errors[id] }

    private var active: [PluginKind] { PluginKind.allCases.filter { $0.isOn(fx) } }
    private var auCount: Int { fx.au.filter { !$0.bypass }.count }
    /// Something on this strip processes sound (built-in plugins, or Audio Units while the option is on).
    private var lit: Bool { !active.isEmpty || (auCount > 0 && auOn) || GainText.shows(gain?.wrappedValue ?? 0) || delayMs != 0 }
    /// the delay in effect (a live input ignores a saved negative value); buses have none
    private var delayMs: Int { delayInput.map { AudioFX.clampedDelayMs($0.audioFX.delayMs, file: $0.kind == .media) } ?? 0 }
    /// "EQ·AU2"; the Audio Unit part greyed while the option is off (saved, but not running).
    private var label: Text {
        var parts = active.map(\.short)
        if let g = gain?.wrappedValue, GainText.shows(g) { parts.insert(GainText.short(g) + "dB", at: 0) }
        if delayMs != 0 { parts.append((delayMs > 0 ? "+" : "") + "\(delayMs)ms") }   // 2.9.1: audio delay
        let builtIn = parts.joined(separator: "·")
        let au = auCount > 0 ? Text("AU\(auCount)").foregroundColor(auOn ? .white : Color(white: 0.5)) : nil
        if builtIn.isEmpty { return au ?? Text("FX").foregroundColor(Color(white: 0.6)) }
        let b = Text(builtIn).foregroundColor(.white)
        return au.map { b + Text("·").foregroundColor(.white) + $0 } ?? b
    }
    private var helpText: String {
        if auProblem { return L("Audio Unit 문제 — 메뉴에서 확인하세요") }
        if !auOn && !fx.au.isEmpty { return L("Audio Unit 꺼짐 (설정 › 일반) — 이 채널은 플러그인 없이 나갑니다") }
        return L("플러그인: Gate, EQ, 컴프레서 켜기·끄기와 설정")
    }

    var body: some View {
        let _ = UIDebug.on ? Self._printChanges() : ()
        HStack(spacing: 2) {
            Menu {
                Toggle(L("노이즈 감소"), isOn: $fx.denoiseOn)
                Toggle("Gate", isOn: $fx.gateOn)
                Toggle("EQ", isOn: $fx.eqOn)
                Toggle(L("컴프레서"), isOn: $fx.compOn)
                Divider()
                // one settings item per plugin; EQ opens its full editor (graph, bands, spectrum) when it has one
                ForEach(PluginKind.allCases) { k in
                    Button(Lf("%@ 설정…", k.title)) {
                        if k == .eq, let s = eqStrip {
                            DetailedEQ.select(s, main: mirror)
                            openWindow(id: DetailedEQ.windowID)
                        } else {
                            editing = k
                        }
                    }
                }
                if let g = gain {
                    Divider()
                    Button(Lf("게인 %@ dB …", GainText.short(g.wrappedValue))) { editingGain = true }
                }
                if let d = delayInput {
                    if gain == nil { Divider() }
                    Button(Lf("오디오 지연 %@ ms …", "\(AudioFX.clampedDelayMs(d.audioFX.delayMs, file: d.kind == .media))")) { editingDelay = true }
                }
                if auOn || !fx.au.isEmpty { Divider() }
                // Audio Units (experimental, Settings › General): the strip's plugins (open / bypass / move / remove), then add one
                ForEach(fx.au) { slot in
                    Menu {
                        if auError(slot.id) != nil {
                            Button(L("다시 불러오기")) { if let mirror { mirror.reloadPlugin(slot.id) } else { AUHost.shared.reload(slot.id) } }
                        }
                        if let mirror {         // a main Mac on 3.0.8 has no settings for a sub Mac
                            Button(mirror.lib == nil ? L("플러그인 창은 메인 맥에서 엽니다") : L("플러그인 설정 열기…")) { MainMacWindows.plugin(slot.id) }
                                .disabled(mirror.lib == nil || !auOn || auError(slot.id) != nil)
                        } else {
                            Button(L("플러그인 창 열기")) { AUEditorWindows.open(slot.id, title: slot.name) }.disabled(host.unit(slot.id) == nil)
                        }
                        Toggle(L("바이패스"), isOn: Binding(get: { slot.bypass }, set: { v in
                            if let i = fx.au.firstIndex(where: { $0.id == slot.id }) { fx.au[i].bypass = v }
                        }))
                        Button(L("위로")) { moveAU(slot.id, -1) }.disabled(fx.au.first?.id == slot.id)
                        Button(L("아래로")) { moveAU(slot.id, 1) }.disabled(fx.au.last?.id == slot.id)
                        Divider()
                        Button(L("제거"), role: .destructive) { fx.au.removeAll { $0.id == slot.id } }
                    } label: {
                        Text(slotTitle(slot))
                    }
                }
                if auOn { Menu(L("Audio Unit 추가 (실험적)")) {
                    let groups = Dictionary(grouping: mirror?.plugins ?? library.shown.map { MixerPlugin(id: $0.id, name: $0.name, manufacturer: $0.manufacturer) }, by: \.manufacturer)
                    ForEach(groups.keys.sorted(), id: \.self) { m in
                        Menu(m.isEmpty ? "—" : m) {
                            ForEach(groups[m] ?? []) { item in
                                Button(item.name) {
                                    if fx.au.count < 8 { fx.au.append(AUPluginSlot(component: item.id, name: item.name, manufacturer: item.manufacturer)) }
                                }
                            }
                        }
                    }
                    Divider()
                    let old = mirror != nil && mirror?.lib == nil
                    Button(old ? L("플러그인 관리는 메인 맥에서 합니다") : L("플러그인 관리…")) { if mirror == nil { AUPluginManagerWindow.show() } else { MainMacWindows.manager() } }.disabled(old)
                }
                .onAppear { if mirror == nil, library.items.isEmpty { library.refresh() } } }
            } label: {
                label
                    .font(.system(size: 9, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
            .popover(isPresented: $editingGain) { if let gain { GainEditor(gain: gain) } }
            .background(buttonColor, in: RoundedRectangle(cornerRadius: 4))
            .help(helpText)
            Button { editing = active.first ?? .eq } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
            .help(L("플러그인 설정"))
            .popover(isPresented: $editingDelay) {
                if let delayInput { AudioDelayField(input: delayInput).padding(14).frame(width: 460) }
            }
        }
        .frame(height: Self.height)
        .popover(item: $editing) { k in PluginEditor(kind: k, fx: $fx, eqStrip: eqStrip) }
    }

    /// A plugin of this strip is missing, crashed, refused or skipped: the FX button turns orange, so it shows on
    /// the strip (also for a project opened mid-session, not only in the pre-show check).
    private var auProblem: Bool { auOn && fx.au.contains { auError($0.id) != nil } }

    private var buttonColor: Color {
        if auProblem { return Color.orange.opacity(0.9) }
        return lit ? MixerLook.blue.opacity(0.85) : Color.black.opacity(0.35)
    }

    private func slotTitle(_ s: AUPluginSlot) -> String {
        var t = (s.bypass ? "◌ " : "● ") + s.name
        if !auOn { t += " — " + L("꺼짐 (설정 › 일반)") }
        else if let e = auError(s.id) { t += " — " + e }
        else if let mirror {
            if let i = mirror.auInfo[s.id.uuidString] {
                if i.load > 0 { t += "  \(i.load)%" }
                if i.dry > 0 { t += "  " + Lf("원음 %@%%", "\(i.dry)") }
                if i.bad > 0 { t += "  " + Lf("오류 %@블록/초", "\(i.bad)") }
                if i.late > 5 { t += "  ⚠︎ " + Lf("지연 %@ ms (보정 안 됨)", "\(i.late)") }
            }
        } else {
            if let l = host.loads[s.id], l >= 0.005 { t += String(format: "  %.0f%%", l * 100) }
            if let d = host.dryShare[s.id], d >= 0.01 { t += "  " + Lf("원음 %@%%", String(format: "%.0f", d * 100)) }
            if let n = host.renderErrors[s.id], n > 0 { t += "  " + Lf("오류 %@블록/초", "\(n)") }
            // the plugin's delay isn't compensated: a wet/dry switch (skip, bypass) shifts the sound by this much
            if let u = host.unit(s.id), u.latency > 0.005 {
                t += "  ⚠︎ " + Lf("지연 %@ ms (보정 안 됨)", String(format: "%.0f", u.latency * 1000))
            }
        }
        return t
    }

    private func moveAU(_ id: UUID, _ d: Int) {
        guard let i = fx.au.firstIndex(where: { $0.id == id }), fx.au.indices.contains(i + d) else { return }
        fx.au.swapAt(i, i + d)
    }
}

enum PluginKind: String, CaseIterable, Identifiable {
    case denoise, gate, eq, comp
    var id: String { rawValue }
    var title: String {
        switch self { case .denoise: return L("노이즈 감소"); case .gate: return "Gate"; case .eq: return "EQ"; case .comp: return L("컴프레서") }
    }
    var short: String { switch self { case .denoise: return "NR"; case .gate: return "GATE"; case .eq: return "EQ"; case .comp: return "COMP" } }
    func isOn(_ f: AudioFX) -> Bool {
        switch self { case .denoise: return f.denoiseOn; case .gate: return f.gateOn; case .eq: return f.eqOn; case .comp: return f.compOn }
    }
}

/// Gain as the strip shows it: "+6", "+13.4", "-3" (Properties' slider is not stepped; a stray value like
/// 13.4219 must not fill the narrow FX row). Shown when it rounds to something other than 0.
enum GainText {
    static func shows(_ g: Float) -> Bool { g.isFinite && abs(g) >= 0.05 }
    static func short(_ g: Float) -> String {
        let r = (g * 10).rounded() / 10
        let t = r == r.rounded() ? String(format: "%+.0f", r) : String(format: "%+.1f", r)
        return t == "-0" || t == "+0" ? "0" : t
    }
}

/// Gain of an input from its strip's FX menu (the same value as Properties › Audio › Gain).
struct GainEditor: View {
    @Binding var gain: Float

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("게인 (dB)")).bold()
                Spacer()
                Text(String(format: "%+.1f dB", gain)).monospacedDigit()
                Button { gain = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless).help(L("초기값")).disabled(gain == 0)
            }
            Slider(value: $gain, in: 0...24, step: 0.5)
            Text(L("페이더를 끝까지 올려도 너무 작은 소스용. +6 dB ≈ 두 배. 평소 말소리가 미터에서 -18~-12 dB 정도가 되게 맞추세요."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 280)
    }
}

/// Settings of the plugins, one tab each (opened from a strip's plugin row).
struct PluginEditor: View {
    @ViewState var kind: PluginKind   // @State is a macro Command Line Tools builds cannot expand (ViewState.swift)
    @Binding var fx: AudioFX
    /// The strip (DetailedEQ.ref) for "Detailed EQ…"; nil = no button.
    var eqStrip: String? = nil
    @Environment(\.openWindow) private var openWindow
    @Environment(\.mixerMirror) private var mirror

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $kind) {
                ForEach(PluginKind.allCases) { k in Text(k.title).tag(k) }
            }
            .pickerStyle(.segmented).labelsHidden()
            switch kind {
            case .denoise:
                Toggle(L("노이즈 감소 사용"), isOn: $fx.denoiseOn)
                row(L("최대 감소 (dB)"), $fx.denoiseAmount, 3...24)
                Text(L("일정한 잡음(히스, 험, 팬 소리)을 스스로 배워서 줄입니다. 지연 없음. 목소리와 음악은 그대로 둡니다. 몇 초 동안 잡음만 있으면 가장 잘 배웁니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            case .gate:
                Toggle(L("Gate 사용"), isOn: $fx.gateOn)
                row(L("임계값 (dB)"), $fx.gateThreshold, -80...0)
                Text(L("이 레벨보다 조용하면 소리를 막습니다 (마이크 잡음).")).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .eq:
                Toggle(L("EQ 사용"), isOn: $fx.eqOn)
                // the same curve as the detailed window (click: open it)
                EQMiniGraph(eq: fx.eq, active: fx.eqOn)
                    .frame(height: 64)
                    .onTapGesture {
                        guard let eqStrip else { return }
                        DetailedEQ.select(eqStrip, main: mirror)
                        openWindow(id: DetailedEQ.windowID)
                    }
                    .help(L("누르면 상세 EQ (4밴드 · HP/LP · 실시간 스펙트럼)"))
                // the sliders are bands 1–3's gains while those bands keep their shape (else they would lie)
                let simple = fx.eq.simpleCompatible
                Group {
                    bandRow(0, "Low 100 Hz", $fx.eqLow)
                    bandRow(1, "Mid 1 kHz", $fx.eqMid)
                    bandRow(2, "High 8 kHz", $fx.eqHigh)
                }
                .disabled(!simple)
                .opacity(simple ? 1 : 0.45)
                HStack {
                    if !simple {
                        Text(L("상세 EQ에서 편집 중")).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if let eqStrip {
                        Button(L("상세 EQ…")) {
                            DetailedEQ.select(eqStrip, main: mirror)
                            openWindow(id: DetailedEQ.windowID)
                        }
                        .help(L("이 채널의 EQ를 그래프와 실시간 스펙트럼으로 편집"))
                    }
                }
            case .comp:
                Toggle(L("컴프레서 사용"), isOn: $fx.compOn)
                row(L("임계값 (dB)"), $fx.compThreshold, -60...0)
                row(L("비율"), $fx.compRatio, 1...20, unit: ":1")
            }
        }
        .padding(14)
        .frame(width: 420)      // 2.9.1: wide enough for the English tabs and labels (they were cut off at 300)
    }

    /// An EQ slider marked with its band's colour and number, as in the detailed window.
    private func bandRow(_ part: Int, _ label: String, _ v: Binding<Float>) -> some View {
        HStack(spacing: 8) {
            Text("\(part + 1)").font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                .frame(width: 14, height: 14).background(Circle().fill(DetailedEQ.bandColor(part)))
            Text(label).lineLimit(1).fixedSize().frame(minWidth: 80, alignment: .leading)
            Slider(value: v, in: -15...15)
            Text(String(format: "%.1f", v.wrappedValue)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }

    private func row(_ label: String, _ v: Binding<Float>, _ r: ClosedRange<Float>, unit: String = "") -> some View {
        HStack(spacing: 8) {
            Text(label).lineLimit(1).fixedSize().frame(minWidth: 110, alignment: .leading)
            Slider(value: v, in: r)
            Text(String(format: "%.1f", v.wrappedValue) + unit).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }
}

/// Bus colours as SwiftUI colours.
enum BusLook {
    static func color(_ hex: String) -> Color {
        guard let c = HexColor.parse(hex) else { return .gray }
        return Color(red: Double(c.0), green: Double(c.1), blue: Double(c.2))
    }
    static func color(_ engine: MixerDesk, _ b: Int) -> Color { color(engine.busSettings[b].colorHex(b)) }
}

struct BusChannelStrip: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    let index: Int
    @AppStorage("mixerFaderBus") private var ownFaderBus = 0
    private var faderBus: Int {
        get { mirror?.faderBus ?? ownFaderBus }
        nonmutating set { if let mirror { mirror.faderBus = newValue } else { ownFaderBus = newValue } }
    }
    @ViewState private var renaming = false

    var body: some View {
        let mixer = engine
        let b = index
        let s = engine.busSettings[b]
        let col = BusLook.color(engine, b)
        ChannelStrip(title: s.title(b), volume: engine.bus(b, \.volume),
                     muted: engine.bus(b, \.muted), meter: { mixer.meter(bus: b) }, highlight: col,
                     badge: s.name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : AudioBus.all[b],
                     tint: faderBus == b ? col : nil, fx: engine.bus(b, \.fx), eqStrip: DetailedEQ.ref(bus: b),
                     onTitleTap: { faderBus = faderBus == b ? 0 : b }, onTitleDoubleTap: { renaming = true }) {
            HStack(spacing: MixerLook.gap) {
                MixerKey(color: engine.busSettings[b].sendToMaster ? MixerLook.blue : MixerLook.key,
                         action: { engine.busSettings[b].sendToMaster.toggle() }) { Text("M") }
                    .help(L("Master로 보내기 (BusXSendToMaster)"))
                MixerKey(color: engine.busSettings[b].solo ? .yellow : MixerLook.key,
                         action: { engine.busSettings[b].solo.toggle() }) {
                    Text("S").foregroundColor(engine.busSettings[b].solo ? .black : .white)
                }
                .help(L("Solo (헤드폰)"))
            }
        }
        .help(Lf("Bus %@ · 이름 클릭: 이 버스의 페이더 보기 · 더블클릭 또는 우클릭: 이름과 색", AudioBus.all[b]))
        .popover(isPresented: $renaming) {
            VStack(alignment: .leading, spacing: 8) {
                Text(Lf("Bus %@ 이름", AudioBus.all[b])).font(.headline)
                TextField("Bus " + AudioBus.all[b], text: engine.bus(b, \.name))
                    .textFieldStyle(.roundedBorder).frame(width: 200)
                    .onSubmit { renaming = false }
                HStack(spacing: 6) {
                    ForEach(BusSettings.palette, id: \.1) { p in
                        Button { engine.busSettings[b].color = p.1 } label: {
                            Circle().fill(BusLook.color(p.1)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.white, lineWidth: s.colorHex(b) == p.1 ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(L(p.0))
                    }
                }
            }
            .padding(12)
        }
        .contextMenu {
            Button(L("이름과 색…")) { renaming = true }
            Menu(L("색")) {
                ForEach(BusSettings.palette, id: \.1) { p in
                    Button((s.colorHex(b) == p.1 ? "✓ " : "   ") + L(p.0)) { engine.busSettings[b].color = p.1 }
                }
            }
            if !s.name.isEmpty { Button(L("이름 지우기")) { engine.busSettings[b].name = "" } }
            Divider()
            Button(Lf("Bus %@ 숨기기", "\(AudioBus.all[b])")) { engine.busSettings[b].enabled = false }
                .disabled(!engine.busSettings[b].enabled)
            Text(L("입력·출력이 이 버스를 쓰는 동안은 계속 표시됩니다")).font(.caption)
        }
    }
}

/// "+" column after the bus strips: enable another bus (vMix: right-click A/B to enable C–G).
struct AddBusColumn: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }

    var body: some View {
        let hidden = (1..<AudioMixer.busCount).filter { !engine.busInUse($0) }
        if !hidden.isEmpty {
            Menu {
                ForEach(hidden, id: \.self) { b in
                    Button(Lf("Bus %@ 추가", "\(AudioBus.all[b])")) { engine.busSettings[b].enabled = true }
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                    Text("Bus").font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(.secondary)
                .frame(width: 30, height: 60)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30)
            .help(L("버스 A~G 추가 — 쓰는 버스만 믹서에 표시됩니다"))
        }
    }
}

/// vMix Audio Bus Manager: inputs × buses grid in one window.
struct BusManagerButton: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @ViewState private var show = false

    var body: some View {
        Button { show = true } label: {
            Image(systemName: "square.grid.3x3").font(.system(size: 10))
        }
        .buttonStyle(.plain)
        .help(L("오디오 버스 매니저 — 입력별 버스 라우팅을 한 화면에서"))
        .sheet(isPresented: $show) { BusManagerSheet().environment(own).environment(\.mixerMirror, mirror) }
    }
}

/// Audio matrix (2.9.4, was the bus manager): inputs × Master/A–G with the send level and Pre/Post per cell,
/// bus meters, and which bus each output carries. Also opens as its own window (Window › Audio Matrix).
struct BusManagerSheet: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    var floating = false
    /// The main Mac's floating matrix (MainMacWindows): not the window the Tools menu opens.
    var main = false
    @ViewState private var rowsHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("오디오 매트릭스")).font(.headline)
                Spacer()
                if !floating {
                    Button(L("창으로 띄우기")) { if mirror == nil { openWindow(id: "audiomatrix") } else { MainMacWindows.matrix() }; dismiss() }
                }
            }
            Text(L("칸 클릭 = 켜기/끄기 · 위아래로 끌기 = 보내는 음량 · ⌥클릭 = Pre/Post. 버스를 쓰기 시작하면 믹서에 자동으로 나타납니다."))
                .font(.caption).foregroundColor(.secondary)
            // Header, "always in the mixer", outputs and legend stay in view; only the input rows scroll
            // (all cells have fixed widths, so the three grids line up).
            ScrollView(.horizontal) {
              VStack(alignment: .leading, spacing: 4) {
                Grid(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                    GridRow {
                        Text(L("입력")).font(.caption.bold()).frame(width: 180, alignment: .leading)
                        ForEach(Array(AudioBus.all.enumerated()), id: \.offset) { k, b in
                            VStack(spacing: 3) {
                                if k > 0 {
                                    // the editable name once; the letter as a small tag when the name is custom
                                    HStack(spacing: 3) {
                                        if !engine.busSettings[k].name.isEmpty {
                                            Text(b).font(BC.mono(8, .heavy)).foregroundColor(.black)
                                                .padding(.horizontal, 3).background(RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.6)))
                                        }
                                        TextField("", text: engine.bus(k, \.name), prompt: Text("Bus \(b)"))
                                            .textFieldStyle(.plain).font(.system(size: 11, weight: .bold))
                                            .multilineTextAlignment(.center)
                                    }
                                    .frame(width: 62)
                                } else {
                                    Text("Master").font(.system(size: 11, weight: .bold))
                                }
                                BusMeterCell(index: k)
                            }
                            .frame(width: 64)
                        }
                    }
                    Divider()
                }
                // 2.9.6 (R5): at its own width. The grids below are wider (mix-minus column), and this one spread its
                // columns over that width, so "Bus G" sat over empty space and A–F were shifted.
                .fixedSize(horizontal: true, vertical: false)
                ScrollView(.vertical) {
                    Grid(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                        ForEach(engine.inputs.filter { $0.audioFX.visibleInMixer }) { i in
                            BusManagerRow(input: i, number: engine.number(of: i))
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)     // same column widths as the header
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GeometryReader { g in Color.clear.preference(key: RowsHeightKey.self, value: g.size.height) })
                }
                // exactly as tall as the rows, up to about 10; then they scroll
                .frame(height: min(max(rowsHeight, 1), 320))
                .onPreferenceChange(RowsHeightKey.self) { rowsHeight = $0 }
                Grid(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                    Divider()
                    GridRow {
                        Text(L("믹서에 항상 표시")).font(.caption).frame(width: 180, alignment: .leading)
                        Text("—").frame(width: 64).foregroundColor(.secondary)
                        ForEach(1..<AudioMixer.busCount, id: \.self) { b in
                            Toggle("", isOn: engine.bus(b, \.enabled)).labelsHidden().toggleStyle(.checkbox)
                                .frame(width: 64)
                        }
                    }
                    if !(mirror?.outputs.isEmpty ?? own.outputs.isEmpty) {
                        Divider()
                        GridRow {
                            Text(L("출력 ← 버스")).font(.caption.bold()).frame(width: 180, alignment: .leading)
                            ForEach(AudioBus.all, id: \.self) { _ in Color.clear.frame(width: 64, height: 1) }
                            Text(L("믹스마이너스")).font(.caption.bold()).frame(width: 110)
                        }
                        if let mirror { ForEach(mirror.outputs) { o in MirrorOutputRow(output: o, mirror: mirror) } }
                        else { ForEach(own.outputs) { o in OutputBusRow(output: o) } }
                    }
                }
              }
              .padding(.trailing, 4)
            }
            .bcPanel(padding: 8)
            HStack(spacing: 12) {
                legend(BC.pre, "PRE", L("자기 음량 (페이더와 상관없음)"))
                legend(BC.ok, "POST", L("채널 페이더를 따라감"))
                Text(L("숫자 = 보내는 음량 (dB)")).font(.caption2).foregroundColor(.secondary)
                Spacer()
                if !floating { Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding()
        .frame(minWidth: 820, minHeight: floating ? nil : 460)     // floating: as tall as its content (2.9.5)
        .frame(width: floating ? nil : 900, height: floating ? nil : 600)
        .modifier(ToolWindowMark(id: floating && !main ? "audiomatrix" : nil))
        .modifier(FitIfFloating(floating: floating && !main))
    }

    private func legend(_ c: Color, _ t: String, _ d: String) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.system(size: 8, weight: .heavy)).foregroundColor(.black).padding(.horizontal, 3).background(c)
                .clipShape(RoundedRectangle(cornerRadius: 2))
            Text(d).font(.caption2).foregroundColor(.secondary)
        }
    }
}

private struct RowsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct FitIfFloating: ViewModifier {
    let floating: Bool
    func body(content: Content) -> some View {
        if floating { content.fittedToolWindow(width: 960, minWidth: 720) } else { content }
    }
}

private struct ToolWindowMark: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.toolWindow(id) } else { content }
    }
}

private struct BusMeterCell: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    let index: Int

    /// Core Animation meter on the app's shared 30 Hz meter clock (the same as the mixer strips); a TimelineView
    /// here never redrew inside the tool window.
    var body: some View {
        let mixer = engine, b = index
        LayerMeter(meter: { mixer.meter(bus: b) }, horizontal: true)
            .frame(width: 56, height: 7)
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private struct BusManagerRow: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @ObservedObject var input: InputSource
    let number: Int

    var body: some View {
        GridRow {
            Text("\(number). \(input.name)").lineLimit(1).frame(width: 180, alignment: .leading)
            ForEach(AudioBus.all, id: \.self) { b in SendCell(input: input, bus: b) }
        }
    }
}

/// One cell: click = on/off · drag up/down = send level · ⌥click = Pre/Post. Shows the level in dB and a bar;
/// Pre blue with "PRE", Post amber.
private struct SendCell: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @ObservedObject var input: InputSource
    let bus: String
    @ViewState private var dragStart: Float?

    static let pre = BC.pre, post = BC.ok      // v3: on = green, Pre = blue

    static func db(_ level: Float) -> String {
        let g = level * level
        guard g > 0.00001 else { return "−∞" }
        let d = 20 * log10(g)
        return abs(d) < 0.05 ? "0.0" : String(format: "%.1f", d).replacingOccurrences(of: "-", with: "−")
    }

    var body: some View {
        let on = input.onBus(bus)
        let send = input.send(bus)
        let aux = bus != "M"
        let tint = aux ? (send.followsFader ? Self.post : Self.pre) : BC.ok
        VStack(spacing: 1) {
            if on {
                // Master follows the channel fader; a bus send has its own level
                let level = aux ? send.level : input.volume
                Text(aux && !send.followsFader ? "PRE " + Self.db(level).replacingOccurrences(of: ".0", with: "") : Self.db(level))
                    .font(BC.mono(10, .bold))
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.black.opacity(0.35))
                        Capsule().fill(Color.black.opacity(0.75)).frame(width: g.size.width * CGFloat(min(1, max(0, level))))
                    }
                }
                .frame(height: 3).padding(.horizontal, 6)
            }
        }
        .foregroundColor(on ? .black : .clear)
        .frame(width: 64, height: 28)
        .background(on ? tint : Theme.button)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .hmBevel(cornerRadius: Theme.radius)
        .contentShape(Rectangle())
        .onTapGesture {
            if aux && NSEvent.modifierFlags.contains(.option) {
                var s = send; s.followsFader.toggle(); input.setSend(bus, s)
                if !on { turnOn() }
                return
            }
            if on { input.setBus(bus, false) } else { turnOn() }
        }
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { g in
                guard aux else { return }
                if dragStart == nil { dragStart = send.level; if !on { turnOn() } }
                var s = input.send(bus)
                s.level = max(0, min(1, (dragStart ?? 1) - Float(g.translation.height) / 150))
                input.setSend(bus, s)
            }
            .onEnded { _ in dragStart = nil })
        .help(aux ? Lf("%@ → 버스 %@ · %@ dB · %@", input.name, bus, Self.db(send.level),
                       send.followsFader ? L("Post (페이더 따라감)") : L("Pre (자기 레벨)")) : "")
    }

    private func turnOn() {
        input.setBus(bus, true)
        if let i = AudioBus.index(bus), i > 0 { engine.busSettings[i].enabled = true }
    }
}

/// One output: which bus it carries (or the mix-minus of an input).
private struct OutputBusRow: View {
    @ObservedObject var output: OutputChannel
    var body: some View {
        OutputBusCells(kind: output.config.kind, name: output.config.name, bus: output.config.audioBus, minus: output.config.audioMinusInput) { b in
            output.config.audioMinusInput = nil; output.config.audioMinusInput2 = nil
            output.config.audioBus = b
        } setMinus: { id in
            output.config.audioMinusInput = id
            if id == nil { output.config.audioMinusInput2 = nil }
        }
    }
}

/// The same for an output of the main Mac.
private struct MirrorOutputRow: View {
    let output: MixerMirrorOutput
    let mirror: MixerMirror
    var body: some View {
        OutputBusCells(kind: output.kind, name: output.name, bus: output.bus, minus: output.minus) { mirror.set(output, bus: $0) } setMinus: { mirror.set(output, minus: $0) }
    }
}

private struct OutputBusCells: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    let kind: OutputKind
    let name: String
    let bus: String
    let minus: UUID?
    let setBus: (String) -> Void
    let setMinus: (UUID?) -> Void

    var body: some View {
        GridRow {
            HStack(spacing: 4) {
                Image(systemName: kind.symbol).font(.caption)
                Text(name).lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
            ForEach(AudioBus.all, id: \.self) { b in
                let on = (minus == nil || kind != .stream) && bus == b
                Button { setBus(b) } label: {
                    Text(on ? "◉" : "○").font(.system(size: 12))
                        .foregroundColor(on ? .white : .secondary)
                        .frame(width: 64, height: 22)
                        .background(on ? Theme.program.opacity(0.7) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            if kind == .stream {     // mix-minus is used by stream outputs only (syncRouting)
            Menu {
                Button((minus == nil ? "✓ " : "") + L("끔")) { setMinus(nil) }
                ForEach(engine.inputs.filter(\.hasAudio)) { i in
                    Button((minus == i.id ? "✓ " : "") + Lf("Master − %@", i.name)) { setMinus(i.id) }
                }
            } label: {
                Text(minus.flatMap { engine.input(withID: $0)?.name }.map { "− " + $0 } ?? L("끔")).lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 110)
            } else {
                Text("—").foregroundColor(.secondary).frame(width: 110)
            }
        }
    }
}

struct InputChannelStrip: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @ObservedObject var input: InputSource
    @ViewState private var renaming = false
    @ViewState private var nameDraft = ""
    @AppStorage("mixerShowsNumbers") private var showsNumbers = true
    let number: Int
    /// 0: the fader is the channel fader; 1…7: the fader is this input's level into that bus
    var faderBus = 0
    /// Settings "mixerMuteOnly", read once by the mixer (off: the audio key mutes everywhere, as before)
    var muteOnlyOn = false
    let openSettings: () -> Void

    private var busName: String { AudioBus.all[faderBus] }
    /// The fader: the channel volume, or (sends on faders) this input's own level into the chosen bus.
    private var faderValue: Binding<Float> {
        guard faderBus > 0 else { return $input.volume }
        return Binding(get: { input.send(busName).level },
                       set: { v in var s = input.send(busName); s.level = v; input.setSend(busName, s) })
    }

    var body: some View {
        let _ = UIDebug.on ? Self._printChanges() : ()
        let mixer = engine
        let id = input.id
        let hl: Color? = engine.programID == id ? Theme.program : (engine.previewID == id ? Theme.preview : nil)
        let onAir = engine.programID == id || !engine.overlayChannels(of: id).isEmpty
        // muted everywhere, or only off the bus this view is about (Master view: M; bus view: that bus)
        let only = faderBus > 0 ? busName : "M"
        let state: InputAudioState = input.muted ? .mute : (muteOnlyOn && input.onBus(only) && input.mutedOn(only) ? .muteOnly(only) : (!input.audioFollowsVideo ? .on : (onAir ? .onAir : .auto)))
        let label = showsNumbers ? "\(number) \(input.name)" : input.name
        ChannelStrip(title: faderBus > 0 ? "→\(busName)  \(label)" : label,
                     volume: faderValue, muted: $input.muted,
                     meter: { mixer.meter(input: id) }, highlight: hl, meterSupported: input.hasAudio,
                     audioState: state, onAudioState: { press(state) }, setAudioState: { set($0) }, muteOnly: muteOnlyOn && input.onBus(only) ? only : nil,
                     meterDim: { !mixer.reachesMaster(id) },
                     tint: faderBus > 0 ? BusLook.color(engine, faderBus) : nil, fx: $input.audioFX, gain: $input.gainDB, delayInput: input,
                     eqStrip: DetailedEQ.ref(input: input.id), onTitleDoubleTap: { renaming = true }) {
            VStack(spacing: MixerLook.gap) {
                if faderBus > 0 {
                    // this bus follows the channel fader, or has its own level (Master is not touched)
                    let follows = input.send(busName).followsFader
                    MixerKey(color: follows ? BC.ok : BC.pre, height: 24, action: {
                        var s = input.send(busName); s.followsFader.toggle(); input.setSend(busName, s)
                    }) {
                        Text(follows ? "POST" : "PRE").lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .help(follows ? Lf("버스 %@: 채널 페이더를 따라갑니다 (×). 누르면 자체 레벨", busName)
                                  : Lf("버스 %@: 채널 페이더와 상관없는 자체 레벨. 누르면 페이더 따라감", busName))
                } else {
                    HStack(spacing: MixerLook.gap) {
                        busButton("M")
                        ForEach(engine.visibleBuses.prefix(MixerLook.inlineBuses), id: \.self) { b in busButton(AudioBus.all[b]) }
                        if (!AppLook.hardware || AppLook.compact) && engine.visibleBuses.isEmpty { Color.clear.frame(maxWidth: .infinity, maxHeight: 20) }
                    }
                }
                HStack(spacing: MixerLook.gap) {
                    MixerKey(color: input.solo ? .yellow : MixerLook.key, height: 22, action: { input.solo.toggle() }) {
                        Text("S").foregroundColor(input.solo ? .black : .white)
                    }
                    .help(L("Solo (헤드폰)"))
                    MixerKey(color: input.audioFollowsVideo ? MixerLook.green : MixerLook.key, height: 22,
                             action: { input.audioFollowsVideo.toggle() }) {
                        Image(systemName: "arrow.right")
                    }
                    .help(L("Follow: 비디오가 Output에 있을 때만 오디오 On (Audio Auto)"))
                    Menu {
                        ForEach(["A", "B", "C", "D", "E", "F", "G"], id: \.self) { bus in
                            Button((input.onBus(bus) ? "✓ " : "   ") + "Bus " + bus) {
                                let on = !input.onBus(bus)
                                input.setBus(bus, on)
                                if on, let i = AudioBus.index(bus) { engine.busSettings[i].enabled = true }
                            }
                        }
                        Divider()
                        Button(L("오디오 설정…"), action: openSettings)
                    } label: {
                        Image(systemName: "gearshape.fill").font(.system(size: 12))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(maxWidth: .infinity, minHeight: AppLook.hardware && !AppLook.compact ? 22 : 20, maxHeight: AppLook.hardware && !AppLook.compact ? 22 : 20)
                    .background(extraBuses.isEmpty ? MixerLook.key : MixerLook.blue)
                    .clipShape(RoundedRectangle(cornerRadius: AppLook.hardware ? 5 : Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: 5)
                    .help(extraBuses.isEmpty ? L("버스 A~G 보내기, Audio Settings") : Lf("버스 %@ · Audio Settings", "\(extraBuses)"))
                }
                // 2.9.1: read-only badge (edit in FX › Audio delay…); the old text field per strip redrew with every input change
                let d = AudioFX.clampedDelayMs(input.audioFX.delayMs, file: input.kind == .media)
                if faderBus == 0, d != 0 {
                    Text(Lf("지연 %@ ms", (d > 0 ? "+" : "") + "\(d)")).font(.system(size: 9).monospacedDigit())
                        .foregroundColor(.orange).lineLimit(1).fixedSize()
                        .help(L("오디오 지연 — FX 메뉴 › 오디오 지연…에서 바꿉니다"))
                }
            }
        }
        .popover(isPresented: $renaming) {
            ChannelRenameForm(name: $nameDraft, showsNumbers: $showsNumbers) { renaming = false }
        }
        // an empty name is not kept: the strip (and the input list, API, Companion) would show nothing
        // edited as a copy: the input (list, API, Companion, X-Touch) is renamed once, on Return or close; empty is not kept
        .onChange(of: renaming) { _, open in
            if open { nameDraft = input.name; return }
            let n = nameDraft.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty && n != input.name { input.name = n }
        }
    }

    /// Right-click on the audio button: pick the mode directly (the click cycle never leads back to AUTO).
    private func set(_ state: InputAudioState) {
        switch state {
        // 2.9.6: a bus mute is its own flag (mutedBuses): AUTO / ON only clear it, never add or remove routing
        case .auto, .onAir: input.audioFollowsVideo = true; input.muted = false; if muteOnlyOn { input.setMutedOn(muteTarget, false) }
        case .on: input.audioFollowsVideo = false; input.muted = false; if muteOnlyOn { input.setMutedOn(muteTarget, false) }
        case .mute: input.muted = true
        case .muteOnly(let b): input.muted = false; input.setMutedOn(b, true)
        }
    }

    /// vMix-style audio button: AUTO → manual ON (Follow off), ON / ON AIR → MUTE, MUTE → back.
    private func press(_ state: InputAudioState) {
        switch state {
        case .muteOnly(let b): input.setMutedOn(b, false)
        case .mute: input.muted = false
        // bus view: the key mutes this bus only (routing untouched; a bus the input does not feed: as before)
        case _ where muteOnlyOn && faderBus > 0 && input.onBus(busName): input.setMutedOn(busName, true)
        case .auto: input.audioFollowsVideo = false; input.muted = false
        case .on, .onAir: input.muted = true
        }
    }

    /// the bus "mute only" acts on: Master in the Master view, the chosen bus in a bus view
    private var muteTarget: String { faderBus > 0 ? busName : "M" }

    private func busButton(_ bus: String) -> some View {
        MixerKey(color: input.onBus(bus) ? MixerLook.blue : MixerLook.key, height: 24,
                 action: { input.setBus(bus, !input.onBus(bus)) }) { Text(bus) }
            .help(bus == "M" ? "Master" : "Bus \(bus)")
    }

    /// buses this input uses that have no inline button
    private var extraBuses: String {
        let inline = Set(engine.visibleBuses.prefix(MixerLook.inlineBuses).map { AudioBus.all[$0] })
        return ["A", "B", "C", "D", "E", "F", "G"].filter { input.onBus($0) && !inline.contains($0) }.joined()
    }
}

/// Input channel audio state shown on its strip button (vMix: Audio On / Audio Auto).
enum InputAudioState: Equatable {
    case onAir, auto, on, mute
    /// sounds everywhere except this bus ("M" = Master)
    case muteOnly(String)

    var label: String {
        switch self {
        case .onAir: return "ON AIR"
        case .auto: return "AUTO"
        case .on: return "ON"
        case .mute: return "MUTE"
        case .muteOnly(let b): return "MUTE \(b)"
        }
    }
    var symbol: String {
        switch self {
        case .mute, .muteOnly: return "speaker.slash.fill"
        case .auto: return "speaker.fill"
        default: return "speaker.wave.2.fill"
        }
    }
    var color: Color {
        switch self {
        case .onAir: return Theme.program
        case .auto: return Theme.panelDark
        case .on: return AppSkin.isMono ? Theme.primaryFill : Theme.accent
        case .mute: return AppSkin.isMono ? Color(white: 0.2) : Theme.live
        case .muteOnly: return MixerLook.orange
        }
    }
    var textColor: Color {
        switch self {
        case .auto: return Color(white: 0.75)
        case .on: return AppSkin.isMono ? .black : .white
        case .mute: return AppSkin.isMono ? Color(red: 1, green: 0.42, blue: 0.38) : .white
        case .muteOnly: return .black
        case .onAir: return .white
        }
    }
    var isMuteOnly: Bool { if case .muteOnly = self { return true } else { return false } }
    var help: String {
        switch self {
        case .onAir: return L("Follow 로 지금 마스터에 나가는 중 — 누르면 MUTE")
        case .auto: return L("Follow 대기 — 출력되면 자동으로 켜짐. 누르면 수동 ON (Follow 꺼짐)")
        case .on: return L("수동 ON — 출력과 관계없이 항상 마스터로. 누르면 MUTE")
        case .mute: return L("음소거 — 누르면 다시 켜짐 (→ 가 켜져 있으면 AUTO)")
        case .muteOnly(let b): return b == "M" ? L("마스터에서만 음소거 — 버스에는 그대로 나감. 누르면 다시 켜짐")
                                               : Lf("버스 %@에서만 음소거 — 마스터와 다른 버스에는 그대로 나감. 누르면 다시 켜짐", b)
        }
    }
}

/// Mixer hardware look (the user's channel-strip design): colours shared by the strip parts.
enum MixerLook {
    static var hw: Bool { AppLook.hardware }
    static var blue: Color { hw ? Color(red: 0.13, green: 0.40, blue: 0.84) : Theme.accent }
    static var green: Color { hw ? Color(red: 0.20, green: 0.55, blue: 0.15) : (AppSkin.isMono ? Color(white: 0.36) : Theme.program) }
    static var red: Color { hw ? Color(red: 0.78, green: 0.16, blue: 0.14) : Theme.live }
    static let orange = Color(red: 0.95, green: 0.55, blue: 0.12)     // muted on one bus only
    static var key: Color { hw ? Color(white: 0.24) : Theme.button }
    static let panelTop = Color(white: 0.16), panelBottom = Color(white: 0.11)
    /// spacing between the strip keys (the compact look keeps the clean look's sizes)
    static var gap: CGFloat { hw && !AppLook.compact ? 6 : 2 }
    /// buses with their own key next to M
    static var inlineBuses: Int { hw && !AppLook.compact ? 1 : 2 }
}

/// Square-ish hardware key of the strip (M, A, S, →, ⚙): rounded, raised, coloured when on.
struct MixerKey<Label: View>: View {
    var color: Color = MixerLook.key
    var height: CGFloat = 24
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let hw = AppLook.hardware
        let r: CGFloat = hw ? 5 : Theme.radius
        let big = hw && !AppLook.compact
        Button(action: action) {
            label()
                .font(.system(size: big ? 12 : 10, weight: hw ? .heavy : .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: big ? height : 20, maxHeight: big ? height : 20)
                .background(color)
                .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
                .hmBevel(cornerRadius: r)
        }
        .buttonStyle(.plain)
    }
}

/// Small countersunk screw head (strip corners, name plate).
private struct Screw: View {
    var size: CGFloat = 7
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(ZStack {
                Rectangle().frame(width: size * 0.62, height: 1)
                Rectangle().frame(width: 1, height: size * 0.62)
            }.foregroundColor(.black.opacity(0.75)))
            .overlay(Circle().stroke(Color.black.opacity(0.7), lineWidth: 0.5))
            .frame(width: size, height: size)
    }
}

private struct MixerTightKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// 2.9.6: the docked mixer is too short for the strip's normal paddings; strips tighten
    /// their spacing and let the fader shrink so the S / → / ⚙ row is never cut off.
    var mixerTight: Bool {
        get { self[MixerTightKey.self] }
        set { self[MixerTightKey.self] = newValue }
    }
}

struct ChannelStrip<Accessory: View>: View {
    @Environment(\.mixerTight) private var tight
    let title: String
    @Binding var volume: Float
    @Binding var muted: Bool
    let meter: () -> (Float, Float)
    var highlight: Color?
    var meterSupported = true
    var audioState: InputAudioState? = nil
    var onAudioState: (() -> Void)? = nil
    /// Right-click menu on the audio button: AUTO / ON / MUTE.
    var setAudioState: ((InputAudioState) -> Void)? = nil
    /// bus for the "mute only" menu item ("M" = Master); nil: no such item
    var muteOnly: String? = nil
    var meterDim: (() -> Bool)? = nil
    /// small badge before the title (a renamed bus keeps showing its letter)
    var badge: String? = nil
    /// background colour of the whole strip (bus colour while its sends are on the faders)
    var tint: Color? = nil
    /// plugins of this strip (gate, EQ, compressor); nil = none (an empty row keeps the faders lined up)
    var fx: Binding<AudioFX>? = nil
    /// Input strips: the input's gain (dB, 0–24), set from the FX menu.
    var gain: Binding<Float>? = nil
    /// 2.9.1: input strips — the FX menu's audio delay item
    var delayInput: InputSource? = nil
    /// The strip for the detailed EQ window (DetailedEQ.ref)
    var eqStrip: String? = nil
    /// click / double-click on the name plate
    var onTitleTap: (() -> Void)? = nil
    var onTitleDoubleTap: (() -> Void)? = nil
    @AppStorage("audioMetersCollapsed") private var metersCollapsed = false
    let accessory: Accessory

    init(title: String, volume: Binding<Float>, muted: Binding<Bool>, meter: @escaping () -> (Float, Float),
         highlight: Color?, meterSupported: Bool = true, audioState: InputAudioState? = nil,
         onAudioState: (() -> Void)? = nil, setAudioState: ((InputAudioState) -> Void)? = nil, muteOnly: String? = nil, meterDim: (() -> Bool)? = nil, badge: String? = nil, tint: Color? = nil,
         fx: Binding<AudioFX>? = nil, gain: Binding<Float>? = nil, delayInput: InputSource? = nil, eqStrip: String? = nil, onTitleTap: (() -> Void)? = nil,
         onTitleDoubleTap: (() -> Void)? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.fx = fx
        self.eqStrip = eqStrip
        self.gain = gain
        self.delayInput = delayInput
        self.onTitleTap = onTitleTap
        self.onTitleDoubleTap = onTitleDoubleTap
        self.badge = badge
        self.tint = tint
        self.title = title
        self._volume = volume
        self._muted = muted
        self.meter = meter
        self.highlight = highlight
        self.meterSupported = meterSupported
        self.audioState = audioState
        self.onAudioState = onAudioState
        self.setAudioState = setAudioState
        self.muteOnly = muteOnly
        self.meterDim = meterDim
        self.accessory = accessory()
    }

    var body: some View {
        let _ = UIDebug.on ? Self._printChanges() : ()
        Group { if AppLook.hardware { hardwareBody } else { classicBody } }
            // Master / bus strips: a click on the strip itself (not on a fader or key) does what the name plate does
            .contentShape(Rectangle())
            .onTapGesture { onTitleTap?() }       // faders, keys and the name plate keep their own gestures first
    }

    // the clean look HongMix had before (Settings › General › Hardware look off)
    private var classicBody: some View {
        VStack(spacing: 4) {
            Text(badge.map { "\($0) · \(title)" } ?? title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(2).truncationMode(.middle)          // 2.9.6: two lines, the end of a file name stays
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 62)
                .help(title)
                .padding(.vertical, 2)
                .background(highlight ?? Theme.panelDark)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .modifier(TitleTaps(single: onTitleTap, double: onTitleDoubleTap))
            pluginRow.frame(width: 62)
            HStack(spacing: 3) {
                if !metersCollapsed && meterSupported {
                    LayerMeter(meter: meter, dim: meterDim).frame(width: 11)
                } else {
                    Spacer(minLength: 0)
                }
                ClassicVerticalFader(value: $volume)
                    .frame(width: 26)
                if metersCollapsed || !meterSupported { Spacer(minLength: 0) }
            }
            .frame(minHeight: tight ? 40 : 70, maxHeight: .infinity)
            Text(volume <= 0.0001 ? "-inf" : String(format: "%.1f", 20 * log10(Double(volume * volume))))
                .font(.system(size: 9).monospacedDigit())
                .foregroundColor(.secondary)
            if let st = audioState, let press = onAudioState {
                Button(action: press) {
                    HStack(spacing: 3) {
                        Image(systemName: st.symbol).font(.system(size: 9))
                        Text(st.label).font(.system(size: 9, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(width: 58, height: 20)
                    .foregroundColor(st.textColor)
                    .background(st.color)
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(st == .auto ? Color(white: 0.45) : .clear, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                }
                .buttonStyle(.plain)
                .contextMenu { audioMenu }
                .help(st.help)
            } else {
                Button {
                    muted.toggle()
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10))
                        .frame(width: 58, height: 20)
                        .foregroundColor(.white)
                        .background(muted ? Theme.live : Theme.button)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L("음소거"))
            }
            accessory
                .frame(width: 58, height: 44, alignment: .top)   // same height on every strip → faders line up
        }
        .padding(4)
        .frame(width: 70)
        .frame(maxHeight: .infinity)
        .background((tint ?? .clear).opacity(0.35))
        .background(Theme.panelDark.opacity(0.6))
    }

    // compact look: hardware styling with the clean look's sizes (strip 70 wide, 20 pt keys)
    private var hardwareBody: some View {
        let k = AppLook.compact
        let t = tight && !k            // compact already uses the small paddings
        return VStack(spacing: k ? 4 : (t ? 3 : 6)) {
            namePlate
                .modifier(TitleTaps(single: onTitleTap, double: onTitleDoubleTap))
            pluginRow
            HStack(alignment: .top, spacing: 4) {
                if !metersCollapsed && meterSupported {
                    LayerMeter(meter: meter, dim: meterDim, segment: MeterSegments.pitch)
                        .frame(width: 11)
                        .overlay(MeterSegments().allowsHitTesting(false))
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.black, lineWidth: 1))
                        .padding(.top, 14)
                }
                VerticalFader(value: $volume)
            }
            .frame(minHeight: t ? 46 : 90, maxHeight: .infinity)
            Text(volume <= 0.0001 ? "-inf" : String(format: "%.1f", 20 * log10(Double(volume * volume))))
                .font(.system(size: k ? 10 : 13, weight: .bold).monospacedDigit())
                .foregroundColor(Color(white: 0.88))
                .frame(maxWidth: .infinity, minHeight: k ? 16 : 22)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.09)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.8), lineWidth: 1))
            audioButton
            accessory
                .frame(height: k ? 44 : 54, alignment: .top)   // same height on every strip → faders line up
        }
        .padding(.horizontal, k ? 4 : 7)
        .padding(.top, k ? 4 : (t ? 5 : 14))
        .padding(.bottom, k ? 4 : (t ? 5 : 12))
        .frame(width: SwitcherLayout.stripWidth - 2)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill((tint ?? .clear).opacity(0.30)))
        .background(RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [MixerLook.panelTop, MixerLook.panelBottom],
                                                                          startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(0.85), lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 6).inset(by: 1).stroke(Color.white.opacity(0.05), lineWidth: 1))
        .overlay(alignment: .topLeading) { if !k && !t { Screw().padding(4) } }
        .overlay(alignment: .topTrailing) { if !k && !t { Screw().padding(4) } }
        .overlay(alignment: .bottomLeading) { if !k && !t { Screw().padding(4) } }
        .overlay(alignment: .bottomTrailing) { if !k && !t { Screw().padding(4) } }
    }

    @ViewBuilder private var pluginRow: some View {
        if let fx { PluginRow(fx: fx, gain: gain, delayInput: delayInput, eqStrip: eqStrip) } else { Color.clear.frame(height: PluginRow.height) }
    }

    private var namePlate: some View {
        let lit = highlight != nil
        return HStack(spacing: 3) {
            if let badge {
                Text(badge).font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                    .padding(.horizontal, 3).background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 2))
            } else {
                Screw(size: 5)
            }
            Text(title)
                .font(.system(size: AppLook.compact ? 10 : 11, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)   // 2.9.6: "01_h2…48k.mp4", full name on hover
                .frame(maxWidth: .infinity)
                .help(title)
            Screw(size: 5)
        }
        .padding(.horizontal, AppLook.compact ? 3 : 4)
        .frame(height: AppLook.compact ? 18 : 22)
        .background(RoundedRectangle(cornerRadius: 4).fill(LinearGradient(
            colors: lit ? [highlight!.opacity(1), highlight!.opacity(0.75)] : [Color(white: 0.17), Color(white: 0.10)],
            startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(lit ? Color.white.opacity(0.25) : Color.black.opacity(0.8), lineWidth: 1))
        .hwDrop(RoundedRectangle(cornerRadius: 4), opacity: 0.5, y: 1)
    }

    @ViewBuilder private var audioButton: some View {
        let st = audioState
        let color: Color = st.map { s in
            switch s { case .onAir: MixerLook.green; case .on: MixerLook.blue; case .mute: MixerLook.red; case .muteOnly: MixerLook.orange; case .auto: MixerLook.key }
        } ?? (muted ? MixerLook.red : MixerLook.blue)
        Button(action: onAudioState ?? { muted.toggle() }) {
            let k = AppLook.compact
            HStack(spacing: k ? 3 : 6) {
                Image(systemName: st?.symbol ?? (muted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                    .font(.system(size: k ? 9 : 12, weight: .semibold))
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: 1, height: k ? 12 : 16)
                Text(st?.label ?? (muted ? "MUTE" : "ON"))
                    .font(.system(size: k ? 9 : 12, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundColor(st == .auto ? Color(white: 0.75) : (st?.isMuteOnly == true ? .black : .white))
            .frame(maxWidth: .infinity, minHeight: k ? 20 : 28, maxHeight: k ? 20 : 28)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .hmBevel(cornerRadius: 5)
        }
        .buttonStyle(.plain)
        .help(st?.help ?? L("음소거"))
        .contextMenu { audioMenu }
    }

    /// right-click on the audio key: AUTO / ON / MUTE everywhere / MUTE on this bus only
    @ViewBuilder private var audioMenu: some View {
        if let set = setAudioState, let st = audioState {
            Button((st == .auto || st == .onAir ? "✓ " : "") + "AUTO") { set(.auto) }
            Button((st == .on ? "✓ " : "") + "ON") { set(.on) }
            Button((st == .mute ? "✓ " : "") + (muteOnly == nil ? "MUTE" : L("MUTE (전체)"))) { set(.mute) }
            if let b = muteOnly {
                Button((st == .muteOnly(b) ? "✓ " : "") + (b == "M" ? L("MUTE 마스터만") : Lf("MUTE 버스 %@만", b))) { set(.muteOnly(b)) }
            }
        }
    }
}

/// Dark lines across the level meter so it reads as LED segments.
struct MeterSegments: View {
    static let pitch: CGFloat = 4
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = 0
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.85)))
                y += Self.pitch
            }
            ctx.fill(Path(CGRect(x: size.width / 2 - 0.5, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.85)))
        }
    }
}

/// The plain fader of the clean look.
struct ClassicVerticalFader: View {
    @Binding var value: Float

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capH: CGFloat = 14
            let y = (h - capH) * CGFloat(1 - value)
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Color.black)
                    .frame(width: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.5)], startPoint: .top, endPoint: .bottom))
                    .frame(height: capH)
                    .overlay(Rectangle().fill(Color.black.opacity(0.7)).frame(height: 1))
                    .offset(y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                let v = 1 - (g.location.y - capH / 2) / max(1, h - capH)
                value = Float(max(0, min(1, v)))
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 1 })
            .onTapGesture { }      // a click on the groove / cap stays here (the strip's own click switches Master / bus faders)
        }
    }
}

/// Vertical fader 0...1 (unity at top), drag to change, double-click resets to 0 dB.
/// Hardware look: deep black slot, silver cap, dB scale on the right at the fader's real positions
/// (gain = volume², so dB = 40·log10(volume); the fader tops out at 0 dB, so the scale does too).
struct VerticalFader: View {
    @Binding var value: Float
    private static let marks: [(String, Double)] = [("0", 0), ("-3", -3), ("-6", -6), ("-9", -9), ("-12", -12), ("-15", -15),
                                                    ("-18", -18), ("-20", -20), ("-24", -24), ("-30", -30), ("-40", -40),
                                                    ("-60", -60), ("-inf", -.infinity)]

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capW: CGFloat = 22, capH: CGFloat = 22
            let top: CGFloat = 14                       // room for "dB"
            let travel = max(1, h - top - capH)
            let y = top + travel * CGFloat(1 - value)
            let scaleX = capW + 4
            let compact = AppLook.compact
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    // slot
                    let slot = CGRect(x: capW / 2 - 4, y: top + capH / 2 - 6, width: 8, height: travel + 12)
                    ctx.fill(Path(roundedRect: slot, cornerRadius: 4), with: .color(.black))
                    ctx.stroke(Path(roundedRect: slot.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4), with: .color(.white.opacity(0.08)), lineWidth: 1)
                    // minor ticks, evenly spaced
                    var ty = top + capH / 2
                    while ty <= top + capH / 2 + travel + 0.5 {
                        ctx.fill(Path(CGRect(x: scaleX, y: ty.rounded(), width: 3, height: 1)), with: .color(.white.opacity(0.22)))
                        ty += 5
                    }
                    // major ticks + labels, skipping labels that would collide
                    var lastY = -CGFloat.infinity
                    for (label, db) in Self.marks {
                        let v = db.isFinite ? pow(10, db / 40) : 0
                        let my = (top + capH / 2 + travel * CGFloat(1 - v)).rounded()
                        ctx.fill(Path(CGRect(x: scaleX, y: my, width: compact ? 5 : 8, height: 1)), with: .color(.white.opacity(0.55)))
                        guard my - lastY >= 10 else { continue }
                        lastY = my
                        ctx.draw(Text(label).font(.system(size: compact ? 7.5 : 8.5, weight: .medium)).foregroundColor(Color(white: 0.75)),
                                 at: CGPoint(x: scaleX + (compact ? 7 : 11), y: my + 0.5), anchor: .leading)   // compact: "-12" fits the 70 pt strip
                    }
                    ctx.draw(Text("dB").font(.system(size: compact ? 7.5 : 8.5, weight: .medium)).foregroundColor(Color(white: 0.6)),
                             at: CGPoint(x: scaleX + (compact ? 7 : 11), y: 5), anchor: .leading)
                }
                FaderCap()
                    .frame(width: capW, height: capH)
                    .offset(y: y)
            }
            // only the groove and the cap belong to the fader: a click on the dB scale or the strip's empty sides
            // goes to the strip (Master / bus strips: does what the name plate does)
            .contentShape(Path(CGRect(x: 0, y: 0, width: capW + 2, height: h)))
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                let v = 1 - (g.location.y - top - capH / 2) / travel
                value = Float(max(0, min(1, v)))
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 1 })
            .onTapGesture { }      // a click on the groove / cap stays here (the strip's own click switches Master / bus faders)
        }
    }
}

/// The fader knob: silver, lit from above, a dark groove across the middle.
struct FaderCap: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape
            .fill(LinearGradient(stops: [
                .init(color: Color(white: 0.93), location: 0),
                .init(color: Color(white: 0.74), location: 0.42),
                .init(color: Color(white: 0.30), location: 0.47),
                .init(color: Color(white: 0.20), location: 0.53),
                .init(color: Color(white: 0.62), location: 0.58),
                .init(color: Color(white: 0.84), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .black.opacity(0.28), location: 0),
                .init(color: .clear, location: 0.2),
                .init(color: .white.opacity(0.14), location: 0.5),
                .init(color: .clear, location: 0.8),
                .init(color: .black.opacity(0.28), location: 1),
            ], startPoint: .leading, endPoint: .trailing)))
            .overlay(shape.strokeBorder(Color.black.opacity(0.55), lineWidth: 0.75))
            .hwDrop(shape, opacity: 0.7, y: 2.5)
    }
}

struct VerticalMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            let db = level > 0 ? 20 * log10(Double(level)) : -90
            let frac = max(0, min(1, (db + 60) / 60))
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.black)
                Rectangle()
                    .fill(LinearGradient(stops: [
                        .init(color: .green, location: 0),
                        .init(color: .green, location: 0.7),
                        .init(color: .yellow, location: 0.85),
                        .init(color: .red, location: 1),
                    ], startPoint: .bottom, endPoint: .top))
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: geo.size.height * CGFloat(frac))
                    }
            }
        }
    }
}

/// Input tile of a PDF / PowerPoint / Photos input: ◀ n / N ▶ like a player's controls (2.3.3).
/// Video Call input tile: the guest on it (ready lamp, name) and a LIVE label when their sound stays open.
private struct GuestTileBadge: View {
    let input: InputSource
    @ObservedObject var gc = GuestCallEngine.shared
    var body: some View {
        if let g = gc.guest(onInput: input) {
            HStack(spacing: 4) {
                Circle().fill(g.ready ? Color.green : Theme.live).frame(width: 7, height: 7)
                Text(g.label).lineLimit(1)
                if g.live {
                    Text("LIVE").font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Theme.live).clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            .font(.system(size: 9, weight: .semibold)).foregroundColor(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.black.opacity(0.7)).clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(4)
            .allowsHitTesting(false)
        }
    }
}

private struct TileSlideStrip: View {
    @ObservedObject var deck: SlideDeckInput

    var body: some View {
        HStack(spacing: 5) {
            Button { deck.previous() } label: { Image(systemName: "chevron.left").frame(width: 22, height: 16) }
                .help(L("이전 슬라이드 (PreviousPicture)"))
            Text(deck.count > 0 ? "\(deck.currentIndex + 1) / \(deck.count)" : "– / –")
                .fontWeight(.semibold).monospacedDigit().foregroundColor(Theme.buttonText)
            if deck is PhotosInput {
                Text(deck.currentName).lineLimit(1).truncationMode(.middle).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Button { deck.next() } label: { Image(systemName: "chevron.right").frame(width: 22, height: 16) }
                .help(L("다음 슬라이드 (NextPicture)"))
        }
        .font(.system(size: 10))
        .buttonStyle(.borderless)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(Theme.panel.opacity(0.9))
    }
}

/// Under a tile whose input shows a HyperDeck: which deck, the clip (click = the deck's clip list), the time
/// left, and ⏮ ▶/⏸ ⏭ ● like a video file's buttons. The deck itself plays when the input goes on Program.
/// 2.9.5: only this small view follows the HyperDeck device list (not the whole tile).
private struct TileHyperDeckSlot: View {
    let inputID: UUID
    @ObservedObject private var hyperdecks = HyperDeckEngine.shared
    var body: some View {
        if let hd = hyperdecks.device(linkedTo: inputID) { TileHyperDeckStrip(deck: hd) }
    }
}

private struct TileHyperDeckStrip: View {
    @ObservedObject var deck: HyperDeckDevice

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(deck.displayName)
                    .font(.system(size: 9, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.accent.opacity(0.3)))
                    .help(Lf("HyperDeck %@ · %@", "\(deck.number)", deck.host))
                if deck.connected {
                    Menu {
                        ForEach(deck.state.clips) { c in
                            Button("\(c.id) · \(c.name)" + (c.duration.isEmpty ? "" : "  \(c.duration)")) { deck.cue(clip: c.id) }
                        }
                    } label: {
                        Text(deck.clip.map { "\($0.id) · \($0.name)" } ?? L("클립 없음")).lineLimit(1).truncationMode(.middle)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
                    .help(L("HyperDeck 클립 고르기 (대기)"))
                } else {
                    Text(L("연결 끊김")).foregroundColor(Theme.live).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let r = deck.remaining {
                    Text((deck.playing ? "-" : "") + HyperDeckLogic.clock(r))
                        .monospacedDigit()
                        .foregroundColor(deck.playing && r <= 30 ? .yellow : .secondary)
                }
            }
            HStack(spacing: 3) {
                stripButton(deck.recording ? "record.circle.fill" : "record.circle", deck.recording ? L("녹화 정지") : L("녹화"),
                            active: deck.recording) { if deck.recording { ShowLock.run(L("녹화 멈추기")) { if deck.recording { deck.recordToggle() } } } else { deck.recordToggle() } }
                stripButton("backward.end.fill", L("이전 클립")) { keepsRecording { deck.step(-1) } }
                stripButton(deck.playing ? "pause.fill" : "play.fill", deck.playing ? L("일시정지") : L("재생"),
                            active: deck.playing) { keepsRecording { deck.playPause() } }
                stripButton("forward.end.fill", L("다음 클립")) { keepsRecording { deck.step(1) } }
            }
            .disabled(!deck.connected)
            .opacity(deck.connected ? 1 : 0.4)
        }
        .font(.system(size: 10))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Theme.panel.opacity(0.9))
    }

    /// 3.0.7: any of these ends a recording on the deck
    private func keepsRecording(_ go: @escaping () -> Void) { if deck.recording { ShowLock.run(L("녹화 멈추기"), go) } else { go() } }

    private func stripButton(_ icon: String, _ help: String, active: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
                .foregroundColor(active ? .white : Theme.buttonText)
                .frame(maxWidth: .infinity).frame(height: 16)
                .background(active ? (icon.hasPrefix("record") ? Theme.live : Theme.accent) : Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain).help(help)
    }
}

/// Hardware look: a faint brushed-aluminium grain over a background colour. The texture is made once
/// (a small tile, horizontal streaks) and tiled; nothing animates, so it costs nothing per frame.
struct BrushedMetal: View {
    var base: Color
    var body: some View {
        if AppLook.hardware && AppLook.metalTexture {
            base.overlay(Image(nsImage: Self.tile).resizable(resizingMode: .tile).opacity(0.5))
        } else {
            base
        }
    }

    static let tile: NSImage = {
        let w = 512, h = 128
        let cs = CGColorSpaceCreateDeviceGray()
        // the context owns its pixels (data: nil), so makeImage() never reads freed memory
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 2, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return NSImage() }
        let px = raw.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
        let stride = ctx.bytesPerRow
        var rng = SystemRandomNumberGenerator()
        for y in 0..<h {
            let row = Double.random(in: -1...1, using: &rng)        // each line its own tone = the streak
            var smooth = 0.0
            for x in 0..<w {
                smooth = smooth * 0.92 + Double.random(in: -1...1, using: &rng) * 0.08
                let v = row * 0.7 + smooth * 3.0                     // -1…1-ish
                let i = y * stride + x * 2
                let a = UInt8(min(255, abs(v) * 22))                 // very low alpha
                px[i] = v >= 0 ? a : 0                               // premultiplied: light = white × alpha, dark = black
                px[i + 1] = a
            }
        }
        guard let img = ctx.makeImage() else { return NSImage() }
        return NSImage(cgImage: img, size: NSSize(width: w, height: h))
    }()
}


/// Right-click on a tile's overlay key: put this input on an overlay channel without taking it on air.
struct OverlayAssignMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource

    // one string step at a time: a single long + chain times out the Swift 6.2 type checker
    private func title(_ ch: Int, cur: UUID?, onAir: Bool) -> String {
        var t = cur == input.id ? "✓ " : ""
        t += "Overlay \(ch)"
        if let name = cur.flatMap({ engine.input(withID: $0)?.name }) { t += " — " + name }
        if onAir { t += L(" (출력 중)") }
        return t
    }

    var body: some View {
        Menu(L("오버레이에 지정 (출력 안 함)")) {
            ForEach(1...SwitcherEngine.overlayCount, id: \.self) { ch in
                let cur = engine.overlayIDs[ch - 1]
                let onAir = engine.overlayOn[ch - 1]
                Button(title(ch, cur: cur, onAir: onAir)) {
                    engine.assignOverlay(ch, input.id)
                }
                .disabled(onAir || cur == input.id)
            }
        }
        Divider()
    }
}

/// Right-click on a tile while a MultiLayout is on Preview: put this input in one of its boxes. Preview only, so a
/// stray right-click never changes Program (the pick is refused if a take moved the MultiLayout while the menu was open).
struct MultiLayoutBoxMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource

    var body: some View {
        if let id = engine.previewID, id != input.id, !input.kind.isAudioOnly,
           let m = engine.input(withID: id) as? MultiLayoutInput {
            MultiLayoutBoxMenuItems(ml: m, input: input, shownOnAir: engine.multiLayoutBoxMenuOnAir(m.id))
        }
    }
}

private struct MultiLayoutBoxMenuItems: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var ml: MultiLayoutInput     // box inputs and waiting boxes change without Preview changing
    let input: InputSource
    let shownOnAir: Bool

    var body: some View {
        Menu(Lf("%@ (Preview)의 상자에 놓기", ml.name)) {
            ForEach(0..<MLScene.boxCount, id: \.self) { k in
                let cur = ml.wantedInput(box: k)
                let name = cur.flatMap { engine.input(withID: $0)?.name } ?? L("비어 있음")
                Button((cur == input.id ? "✓ " : "") + Lf("상자 %@ — %@", "\(k + 1)", name)) {
                    engine.chooseMultiLayoutBox(ml, input.id, box: k, shownOnAir: shownOnAir)
                }
                .disabled(cur == input.id)
            }
        }
    }
}

/// The mixer strip's rename popover (double-click the name): the channel = input name, and the numbers toggle.
struct ChannelRenameForm: View {
    @Binding var name: String
    @Binding var showsNumbers: Bool
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("채널 이름")).font(.headline)
            TextField(L("채널 이름"), text: $name)
                .textFieldStyle(.roundedBorder).frame(width: 220)
                .onSubmit(done)
            Text(L("입력 이름이 바뀝니다 (입력 목록, API, Companion에도 보임)"))
                .font(.caption).foregroundColor(.secondary)
            Toggle(L("입력 번호 표시 (모든 채널)"), isOn: $showsNumbers)
        }
        .padding(12)
    }
}

/// Corner badge of a Test Signal input tile: always marks it as a test signal, red while it is on Program (2.8.8).
struct TestSignalBadge: View {
    let onAir: Bool
    var body: some View {
        Text(onAir ? "⚠ TEST SIGNAL" : "TEST")
            .font(.system(size: 9, weight: .heavy)).foregroundColor(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(onAir ? Theme.live : Color.black.opacity(0.7))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(4)
            .help(L("테스트 신호 입력입니다. Program에 올라가면 빨갛게 표시됩니다."))
    }
}
