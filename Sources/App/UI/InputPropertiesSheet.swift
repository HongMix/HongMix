import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Live input properties (changes apply immediately): position/crop, colour, audio, playback, recording.
struct InputPropertiesSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var input: InputSource
    @ObservedObject private var transport: InputTransportState
    var initialTab: Int = 0
    var onChangeSource: (() -> Void)? = nil
    /// Set: an input of the main Mac (Mac link, Audio Mixer), only its sound can be changed here.
    @Environment(\.mixerMirror) private var mirror
    @ViewState private var tab = 0
    @ViewState private var zoomUnlinked = false
    /// Key tab: preview shows the alpha; a click in the preview picks the key colour.
    @ViewState private var showMatte = false
    @ViewState private var picking = false

    init(input: InputSource, initialTab: Int = 0, onChangeSource: (() -> Void)? = nil) {
        self.input = input
        self._transport = ObservedObject(wrappedValue: input.transport)
        self.initialTab = initialTab
        self.onChangeSource = onChangeSource
    }

    var body: some View {
        if let mirror { audioOnly(mirror) } else { full }
    }

    private func audioOnly(_ mirror: MixerMirror) -> some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: input.kind.symbol)
                Text(Lf("%@. %@ — 속성", "\(mirror.number(of: input))", "\(input.name)")).font(.headline)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            .padding()
            audioTab
            HStack {
                Spacer()
                Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 760, height: 700)
        .disabled(!mirror.up)
    }

    private var full: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: input.kind.symbol)
                Text(Lf("%@. %@ — 속성", "\(engine.number(of: input))", "\(input.name)")).font(.headline)
                    .lineLimit(1).truncationMode(.middle)
                InputFormatLabel(slot: input.video, size: 11)
                Spacer()
                MonitorView(fps: 12, placement: { [weak input] in input?.videoAdjust }, fullLook: true,
                            premultiplied: { [weak input] in input.map { $0.composed != nil || $0.alphaPremultiplied } ?? false }) { input.monitorFrame() }
                    .frame(width: 160, height: 90)
                    .background(Color.black)
            }
            .padding()

            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(propertyTabs, id: \.id) { item in
                            Button {
                                tab = item.id
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: item.icon).frame(width: 17)
                                    Text(item.title).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .font(.system(size: 11, weight: tab == item.id ? .semibold : .regular))
                                .foregroundColor(tab == item.id ? .white : Theme.buttonText.opacity(0.82))
                                .padding(.horizontal, 9)
                                .frame(height: 30)
                                .background(tab == item.id ? Theme.accent : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .hmBevel(cornerRadius: 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(width: 158)
                .background(Theme.panel.opacity(0.55))

                Divider()

                Group {
                    switch tab {
                    case 1: withPreview(colorTab)
                    case 2: withPreview(keyTab, matte: showMatte, pick: picking ? { pickKeyColor(at: $0, viewSize: $1) } : nil)
                    case 3: positionTab
                    case 4: audioTab
                    case 5: withPreview(playbackTab)
                    case 6: LayersEditor(input: input)
                    case 7: TriggersEditor(input: input)
                    case 8: if let f = input as? FFmpegInput { withPreview(ListEditor(input: f)) }
                    case 9: PTZPanel(ptz: PTZManager.shared.controller(for: input))
                    default: generalTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
            }
            .onAppear { tab = initialTab }

            HStack {
                Button(L("모두 초기화")) {
                    input.adjust = VideoAdjust()
                }
                Spacer()
                Button(L("닫기")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        // Position / Layers put the live picture beside the values; that size for every tab, so it never jumps
        .frame(width: 1240, height: 800)   // one size for every tab (the largest, Position / Triggers): no jumping
    }

    private var propertyTabs: [(id: Int, title: String, icon: String)] {
        var tabs: [(Int, String, String)] = [
            (0, L("일반"), "slider.horizontal.3"),
            (1, L("색 보정"), "sun.max"),
            (2, L("Key / Fill & Key"), "viewfinder"),
            (3, L("위치"), "rectangle.dashed"),
            (6, L("레이어"), "square.3.layers.3d"),
            (4, L("오디오 설정"), "speaker.wave.2"),
        ]
        if input.supportsTransport { tabs.append((5, L("재생 설정"), "play.rectangle")) }
        if input.supportsTransport, input is FFmpegInput { tabs.append((8, L("목록"), "list.number")) }
        tabs.append((7, L("트리거"), "bolt"))
        if input.isLiveSource { tabs.append((9, "PTZ", "camera.metering.center.weighted")) }
        return tabs.map { (id: $0.0, title: $0.1, icon: $0.2) }
    }

    private var generalTab: some View {
        Form {
            Section(L("일반")) {
                TextField(L("이름"), text: $input.name)
                LabeledContent(L("종류"), value: input.kind.label)
                LabeledContent(L("상태"), value: input.status)
                if let change = onChangeSource {
                    Button(L("바꾸기… (소스 바꾸기, 설정 유지)")) { change() }
                }
            }
            Section(L("비디오")) {
                Toggle(L("디인터레이스 (블렌드)"), isOn: $input.adjust.deinterlace)
                Toggle(L("샤픈"), isOn: $input.adjust.sharpen)
                Toggle(L("좌우 반전"), isOn: $input.adjust.mirror)
                if let file = input as? FFmpegInput, file.kind == .media {
                    Toggle(L("파일에 적힌 방향·화면 비율대로 표시"), isOn: Binding(get: { file.upright }, set: { file.upright = $0 }))
                        .help(L("휴대폰 세로 영상을 바로 세우고, 픽셀이 정사각형이 아닌 영상을 맞는 비율로 보여 줍니다. 바꾸면 파일을 다시 엽니다"))
                }
            }
            Section(L("오디오 / 전환")) {
                Toggle(L("오디오 자동 믹스 (Audio Auto)"), isOn: $input.audioFollowsVideo)
                if input.supportsTransport {
                    Toggle(L("전환할 때 자동 재생"), isOn: $input.autoPlay)
                    Toggle(L("전환할 때 자동 일시정지"), isOn: $input.autoPause)
                    Toggle(L("전환할 때 자동으로 처음부터"), isOn: $input.autoRestart)
                }
            }
            if engine.me2 != nil || input.destination != .normal {
                Section(L("ME 대상 (ME 2)")) {
                    Picker(L("이 입력이 갈 ME"), selection: $input.destination) {
                        ForEach(InputDestination.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if input.destination == .me2Only && input.supportsTransport {
                        Toggle(L("끝나면 ME 2가 다시 ME 1을 따라가기"), isOn: $input.returnAfterEnd)
                    }
                    Text(L("ME 2 전용 입력은 ME 1에서 전환해도 ME 2에만 올라갑니다 (방송용 광고). ME 1 전용은 ME 2에 올라가지 않습니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Section(L("방송")) {
                Toggle(L("방송에 내보내지 않음 (MultiView·모니터 전용)"), isOn: Binding(get: { input.neverOnAir }, set: { engine.setNeverOnAir(input, $0) }))
                Text(L("켜면 Preview·Program·오버레이·레이어에 올릴 수 없고, MultiView와 모니터 출력에는 보입니다. 시계는 기본으로 켜져 있습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            if let clock = input as? ClockInput {
                ClockSettingsForm(settings: Binding(get: { clock.settings }, set: { clock.settings = $0 }))
                Section { ClockTimerKeys(clock: clock) }
            }
            Section("MultiCorder") {
                Toggle(L("MultiCorder로 녹화 (입력별 ISO)"), isOn: $input.multiCorder)
            }
            if input.isLiveSource {
                Section(L("신호 끊김 / 페일오버")) {
                    Picker(L("끊겼을 때 화면"), selection: $input.lossMode) {
                        Text(L("마지막 화면 유지")).tag(0)
                        Text(L("검정")).tag(1)
                        Text(L("컬러바 + NO SIGNAL")).tag(2)
                    }
                    Picker(L("백업 입력 (온에어 중 끊기면 자동 전환)"), selection: $input.backupInputID) {
                        Text(L("없음")).tag(UUID?.none)
                        ForEach(engine.inputs.filter { $0.id != input.id }) { i in
                            Text("\(engine.number(of: i)). \(i.name)").tag(UUID?.some(i.id))
                        }
                    }
                    Toggle(L("신호가 돌아오면 원래 입력으로 복귀"), isOn: $input.autoReturn)
                    Toggle(L("경고음 + 알림"), isOn: $input.lossAlert)
                    Text(L("1초 이상 프레임이 안 들어오면 끊김으로 판단하고, 2초 이상 안정되면 복구로 봅니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            if let b = input as? BrowserInput {
                Section(L("웹 브라우저")) {
                    HStack {
                        Button(L("뒤로")) { b.goBack() }
                        Button(L("앞으로")) { b.goForward() }
                        Button(L("새로 고침")) { b.reload() }
                        Button(L("브라우저 창 열기 (조작)")) { b.showInteractive(true) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

    private var keyTab: some View {
        Form {
            AlphaKeySection(input: input)
            BGRemovalSection(input: input)
            Section(L("컬러 키 / 크로마 키")) {
                Toggle(L("Colour Key 사용"), isOn: $input.adjust.keyOn)
                Picker(L("방식"), selection: $input.adjust.keyMode) {
                    Text(L("고급 (매트)")).tag(1)
                    Text(L("기본")).tag(0)
                }
                .pickerStyle(.segmented)
                HStack {
                    Text(L("Key 색상"))
                    TextField("#RRGGBB", text: $input.adjust.keyColor)
                        .frame(width: 100)
                        .font(.system(size: 12).monospaced())
                    ColorSwatch(hex: input.adjust.keyColor)
                    Button(L("초록")) { input.adjust.keyColor = "#00B140" }
                    Button(L("파랑")) { input.adjust.keyColor = "#0047BB" }
                    Button(L("자동")) { autoKeyColor() }
                        .help(L("화면에서 배경색을 찾아 Key 색상으로 씁니다"))
                    Toggle(isOn: $picking) { Image(systemName: "eyedropper") }
                        .toggleStyle(.button)
                        .help(L("스포이트: 오른쪽 미리보기에서 배경을 클릭하세요"))
                }
                if input.adjust.keyMode == 1 {
                    slider(L("강도"), $input.adjust.keyStrength, 0.5...2, reset: 1)
                    slider(L("배경 정리 (Clip Black)"), $input.adjust.keyClipBlack, 0...0.9, reset: 0.25)
                    slider(L("전경 채우기 (Clip White)"), $input.adjust.keyClipWhite, 0.1...1, reset: 0.85)
                    slider(L("가장자리 줄이기 (px)"), $input.adjust.keyChoke, -10...10, format: "%.0f", reset: 0)
                    slider(L("부드러운 가장자리 (px)"), $input.adjust.keyFeather, 0...10, format: "%.0f", reset: 1)
                    slider(L("Spill 제거"), $input.adjust.keyDespill, 0...1, reset: 0.8)
                } else {
                    slider("Tolerance", $input.adjust.keyTolerance, 0...0.5, reset: 0.12)
                    slider("Softness", $input.adjust.keySoftness, 0...0.3, reset: 0.08)
                    slider(L("Spill 제거"), $input.adjust.keySpill, 0...1, reset: 0.5)
                }
                Toggle(L("매트 보기 (흑백: 흰색 = 보임)"), isOn: $showMatte)
                Text(input.adjust.keyMode == 1
                     ? L("자동 또는 스포이트로 배경색을 고르고, 매트 보기에서 배경이 완전히 검고 사람이 완전히 흰색이 되게 맞추세요: 배경에 회색이 남으면 배경 정리를 올리고, 사람에 구멍이 있으면 전경 채우기를 내리세요. 가장자리에 색 테두리가 남으면 가장자리 줄이기 1~2 px.")
                     : L("초록/파랑 배경을 투명하게 합니다. 키를 건 입력을 오버레이(1~8)로 올리면 배경 위에 합성됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

    /// Slider + number field (type a value, ↑↓ = one step, ⇧ = ten, ± buttons) + reset — vMix-style value entry.
    /// `percent`: the value is a fraction shown as % (crop). Every change can be undone with ⌘Z.
    private func slider(_ label: String, _ value: Binding<Float>, _ range: ClosedRange<Float>, format: String = "%.2f",
                        reset: Float, percent: Bool = false) -> some View {
        let k: Double = percent ? 100 : 1
        let decimals = percent ? 1 : (Int(format.dropFirst(2).prefix(1)) ?? 2)
        let step = percent ? 0.5 : pow(10, -Double(decimals))
        return HStack(spacing: 6) {
            // natural width (never wraps/truncates English labels like "Gate Threshold dB"), min 110 keeps columns aligned
            Text(label).lineLimit(1).fixedSize().frame(minWidth: 96, alignment: .leading)
            Slider(value: value, in: range) { editing in if editing { PlacementHistory.push(input) } }
            StepperField(label: "", value: Binding(get: { Double(value.wrappedValue) * k }, set: { value.wrappedValue = Float($0 / k) }),
                         step: step, bigStep: step * 10, decimals: decimals,
                         range: Double(range.lowerBound) * k...Double(range.upperBound) * k, unit: percent ? "%" : "",
                         onEdit: { PlacementHistory.push(input, coalesce: true) })
            Button {
                NSApp.keyWindow?.makeFirstResponder(nil)   // a number field being edited shows the reset value too
                PlacementHistory.push(input)
                value.wrappedValue = reset
            } label: {
                // the whole 24×24 square clicks, not just the arrow's pixels (looks the same)
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L("초기값"))
        }
    }

    /// Effective horizontal / vertical zoom (= zoom × axis factor) as one slider value.
    private func zoomAxis(_ kp: WritableKeyPath<VideoAdjust, Float>) -> Binding<Float> {
        Binding(get: { input.adjust.zoom * input.adjust[keyPath: kp] },
                set: { v in
                    var a = input.adjust
                    a[keyPath: kp] = max(0.01, v) / max(0.01, a.zoom)
                    input.adjust = a
                })
    }

    /// Key tab › Auto: the screen colour from the current frame.
    private func autoKeyColor() {
        let k = HexColor.parse(input.adjust.keyColor)
        let blue = k.map { $0.2 > $0.1 } ?? false
        guard let pb = input.video.latest(), let c = ChromaKeyPick.auto(pb, blue: blue) else { NSSound.beep(); return }
        PlacementHistory.push(input)
        input.adjust.keyColor = ChromaKeyPick.hex(c)
    }

    /// Key tab › eyedropper: `uv` is the click in the preview (0…1); mapped through the input's placement.
    private func pickKeyColor(at uv: CGPoint, viewSize: CGSize) {
        let a = input.videoAdjust
        guard let pb = input.video.latest(),
              let s = ChromaKeyPick.sourceUV(view: uv, zoomX: a.zoom * a.zoomX, zoomY: a.zoom * a.zoomY, panX: a.panX, panY: a.panY,
                                             fitMode: a.fitMode, mirror: a.mirror,
                                             srcW: CGFloat(CVPixelBufferGetWidth(pb)), srcH: CGFloat(CVPixelBufferGetHeight(pb)),
                                             viewW: viewSize.width, viewH: viewSize.height),
              let c = ChromaKeyPick.color(pb, at: s) else { NSSound.beep(); return }
        PlacementHistory.push(input)
        input.adjust.keyColor = ChromaKeyPick.hex(c)
        picking = false
    }

    /// Settings on the left, the input's live picture on the right as it goes on air: placement, colour
    /// correction, key and opacity (the same preview the Position tab has, without its handles).
    /// `matte`: the alpha as black / white; `pick`: a click in the picture calls it (point 0…1, view size).
    private func withPreview<V: View>(_ form: V, matte: Bool = false, pick: ((CGPoint, CGSize) -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            form.frame(minWidth: 480, maxWidth: 620)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("미리보기 (출력과 같은 배치)")).font(.subheadline.bold())
                MonitorView(fps: 30, placement: { [weak input] in input?.videoAdjust }, fullLook: true,
                            premultiplied: { [weak input] in
                                input.map { $0.videoAdjust.chromaKey != nil || $0.composed != nil || $0.alphaPremultiplied } ?? false
                            },
                            showMatte: matte) { [weak input] in
                    guard let input, let f = input.monitorFrame() else { return nil }
                    // advanced key: keyed here with the look being edited (the layer shader only does the classic key)
                    guard let ck = input.videoAdjust.chromaKey else { return f }
                    // from the frame before the on-air key (`composed` already has it: keyed twice otherwise)
                    if let raw = input.chromaRaw { return ChromaKeyPreview.shared.key(raw.buf, premultiplied: raw.premul, settings: ck) ?? f }
                    return ChromaKeyPreview.shared.key(f, premultiplied: input.composed != nil || input.alphaPremultiplied, settings: ck) ?? f
                }
                .onDisappear { ChromaKeyPreview.shared.reset() }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .background(Color.black)
                .overlay {
                    if let pick {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { v in
                                    pick(CGPoint(x: v.location.x / max(g.size.width, 1), y: v.location.y / max(g.size.height, 1)), g.size)
                                })
                        }
                    }
                }
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity)
        }
    }

    /// Values on the left (scroll), the live picture on the right (always in view): drag it to move,
    /// corners to resize, orange edges to crop (PlacementCanvas) — the same editor as the Layers tab.
    private var positionTab: some View {
        HStack(alignment: .top, spacing: 12) {
            positionForm.frame(width: 480)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("미리보기 (출력과 같은 배치)")).font(.subheadline.bold())
                PlacementCanvas(input: input, target: .constant(.input), layersView: false)
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity)
        }
    }

    private var positionForm: some View {
        Form {
            Section(L("위치 (SetZoom / SetPanX / SetPanY)")) {
                Picker(L("화면 맞춤"), selection: $input.adjust.fitMode) {
                    Text(L("맞추기")).tag(0)
                    Text(L("꽉 채우기 (잘림)")).tag(1)
                    Text(L("늘리기")).tag(2)
                }
                .pickerStyle(.segmented)
                .help(L("맞추기: 비율 유지·검은 띠 · 꽉 채우기: 비율 유지·넘치는 부분 잘림 · 늘리기: 비율 무시하고 화면 전체 (LED 와이드 등)"))
                Toggle(L("가로·세로 줌 따로"), isOn: Binding(get: { input.adjust.zoomX != input.adjust.zoomY || zoomUnlinked },
                                                         set: { on in
                                                             zoomUnlinked = on
                                                             if !on {   // relink: keep the horizontal size
                                                                 var a = input.adjust
                                                                 a.zoom = max(0.01, a.zoom * a.zoomX); a.zoomX = 1; a.zoomY = 1
                                                                 input.adjust = a
                                                             }
                                                         }))
                if input.adjust.zoomX != input.adjust.zoomY || zoomUnlinked {
                    slider(L("가로 줌"), zoomAxis(\.zoomX), 0.1...5, reset: 1)
                    slider(L("세로 줌"), zoomAxis(\.zoomY), 0.1...5, reset: 1)
                } else {
                    slider(L("줌"), $input.adjust.zoom, 0.1...5, reset: 1)
                }
                slider(L("가로 이동 (Pan X)"), $input.adjust.panX, -2...2, reset: 0)
                slider(L("세로 이동 (Pan Y)"), $input.adjust.panY, -2...2, reset: 0)
                Text(L("숫자를 넣으면 바로 적용돼요. 칸 위에서 ↑↓ = 한 칸, ⇧+↑↓ = 열 칸. 오른쪽 미리보기를 클릭하면 화살표 키로 1px씩 옮길 수 있고, ⌘Z로 되돌립니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("크롭 (가장자리에서 잘라낼 비율)")) {
                slider(L("왼쪽"), $input.adjust.cropL, 0...0.9, reset: 0, percent: true)
                slider(L("오른쪽"), $input.adjust.cropR, 0...0.9, reset: 0, percent: true)
                slider(L("위"), $input.adjust.cropT, 0...0.9, reset: 0, percent: true)
                slider(L("아래"), $input.adjust.cropB, 0...0.9, reset: 0, percent: true)
                Text(L("자르기는 크기를 바꾸지 않고 가장자리만 감춥니다. 미리보기의 주황 손잡이를 끌어도 됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            UpscaleSection(input: input)
            Section(L("기타")) {
                slider(L("불투명도 (Alpha)"), $input.adjust.alpha, 0...1, reset: 1)
                Toggle(L("좌우 반전 (Mirror)"), isOn: $input.adjust.mirror)
                Toggle(L("디인터레이스"), isOn: $input.adjust.deinterlace)
                Toggle(L("샤픈"), isOn: $input.adjust.sharpen)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

    private var colorTab: some View {
        Form {
            Section(L("빛")) {
                VStack(spacing: 2) {
                    ccRow(L("노출 (EV)"), $input.adjust.exposure, -3...3, decimals: 2, reset: 0)
                    ccRow(L("대비"), $input.adjust.contrast, -100...100, reset: 0)
                    ccRow(L("하이라이트"), $input.adjust.highlights, -100...100, reset: 0)
                    ccRow(L("섀도"), $input.adjust.shadows, -100...100, reset: 0)
                    ccRow(L("블랙"), $input.adjust.blacks, -100...100, reset: 0)
                }
            }
            Section(L("색")) {
                VStack(spacing: 2) {
                    ccRow(L("색온도"), $input.adjust.temperature, -100...100, reset: 0)
                    ccRow(L("틴트"), $input.adjust.tint, -100...100, reset: 0)
                    ccRow(L("채도"), $input.adjust.saturation, 0...2, decimals: 2, reset: 1)
                    ccRow(L("색상 (Hue°)"), $input.adjust.hue, -180...180, reset: 0)
                }
            }
            Section("Lift / Gamma / Gain") {
                VStack(spacing: 2) {
                    rgbRow("Gain", $input.adjust.gainR, $input.adjust.gainG, $input.adjust.gainB, 0...2, reset: 1)
                    rgbRow("Gamma", $input.adjust.gammaR, $input.adjust.gammaG, $input.adjust.gammaB, 0.2...3, reset: 1)
                    rgbRow("Lift", $input.adjust.liftR, $input.adjust.liftG, $input.adjust.liftB, -0.5...0.5, reset: 0)
                    HStack {
                        Text(L("Gain = 밝은 영역, Gamma = 중간, Lift = 어두운 영역 (R · G · B)"))
                            .font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button(L("모두 초기화")) {
                            PlacementHistory.push(input)
                            input.adjust.resetColor()
                        }
                        .controlSize(.small)
                        .help(L("색보정 초기화 (ColourCorrectionReset)"))
                    }
                    .padding(.top, 4)
                }
            }
            LUTSection(input: input)
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

    /// A compact colour row: label, slider, number field (↑↓ / ⇧↑↓ step), reset. About half the height of `slider`.
    private func ccRow(_ label: String, _ value: Binding<Float>, _ range: ClosedRange<Float>, decimals: Int = 0,
                       reset: Float) -> some View {
        let step = decimals == 0 ? 1.0 : 0.01
        return HStack(spacing: 8) {
            Text(label).lineLimit(1).fixedSize().frame(minWidth: 96, alignment: .leading)
            Slider(value: value, in: range) { editing in if editing { PlacementHistory.push(input) } }
                .controlSize(.small)
            NudgeField(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Float($0) }),
                       step: step, bigStep: step * 10, decimals: decimals,
                       range: Double(range.lowerBound)...Double(range.upperBound), width: 52,
                       onEdit: { PlacementHistory.push(input, coalesce: true) })
                .frame(width: 52)
            resetButton(value.wrappedValue != reset) {
                PlacementHistory.push(input)
                value.wrappedValue = reset
            }
        }
        .frame(height: 24)
    }

    /// One Lift/Gamma/Gain row: R, G and B number fields side by side (instead of three slider rows).
    private func rgbRow(_ label: String, _ r: Binding<Float>, _ g: Binding<Float>, _ b: Binding<Float>,
                        _ range: ClosedRange<Float>, reset: Float) -> some View {
        func field(_ ch: String, _ color: Color, _ v: Binding<Float>) -> some View {
            HStack(spacing: 4) {
                Text(ch).font(.caption.bold()).foregroundColor(color)
                NudgeField(value: Binding(get: { Double(v.wrappedValue) }, set: { v.wrappedValue = Float($0) }),
                           step: 0.01, bigStep: 0.1, decimals: 2,
                           range: Double(range.lowerBound)...Double(range.upperBound), width: 52,
                           onEdit: { PlacementHistory.push(input, coalesce: true) })
                    .frame(width: 52)
            }
        }
        let changed = r.wrappedValue != reset || g.wrappedValue != reset || b.wrappedValue != reset
        return HStack(spacing: 14) {
            Text(label).lineLimit(1).fixedSize().frame(minWidth: 96, alignment: .leading)
            field("R", .red, r)
            field("G", .green, g)
            field("B", .blue, b)
            Spacer(minLength: 0)
            resetButton(changed) {
                PlacementHistory.push(input)
                r.wrappedValue = reset; g.wrappedValue = reset; b.wrappedValue = reset
            }
        }
        .frame(height: 24)
    }

    /// Small reset arrow; dimmed while the value is already the default.
    private func resetButton(_ active: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)   // a number field being edited shows the reset value too
            action()
        } label: {
            Image(systemName: "arrow.counterclockwise").font(.caption)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .opacity(active ? 1 : 0.3)
        .help(L("초기값"))
    }

    private var audioTab: some View {
        Form {
            Section(L("레벨")) {
                slider(L("볼륨"), $input.volume, 0...1, reset: 0.8)
                slider(L("게인 (dB)"), $input.gainDB, 0...24, format: "%.1f", reset: 0)
                slider(L("밸런스"), $input.balance, -1...1, reset: 0)
                slider(L("채널 1 (L)"), $input.channel1, 0...1, reset: 1)
                slider(L("채널 2 (R)"), $input.channel2, 0...1, reset: 1)
            }
            Section(L("오디오 설정")) {
                Picker(L("채널"), selection: $input.audioFX.channelMode) {
                    Text(L("스테레오")).tag(0)
                    Text(L("모노 (왼쪽)")).tag(1)
                    Text(L("모노 (오른쪽)")).tag(2)
                    Text(L("좌우 바꾸기")).tag(3)
                }
                AudioDelayField(input: input)
                Toggle(L("믹서에 표시"), isOn: $input.audioFX.visibleInMixer)
                if input.kind.isAudioOnly {
                    Toggle(L("입력 목록에 표시 안 함"), isOn: $input.hiddenInInputs)
                }
            }
            Section("EQ") {
                Toggle(L("EQ 사용"), isOn: $input.audioFX.eqOn)
                let simple = input.audioFX.eq.simpleCompatible
                Group {
                    slider("Low (100Hz) dB", $input.audioFX.eqLow, -15...15, format: "%.1f", reset: 0)
                    slider("Mid (1kHz) dB", $input.audioFX.eqMid, -15...15, format: "%.1f", reset: 0)
                    slider("High (8kHz) dB", $input.audioFX.eqHigh, -15...15, format: "%.1f", reset: 0)
                }
                .disabled(!simple)
                HStack {
                    if !simple { Text(L("상세 EQ에서 편집 중")).font(.caption).foregroundColor(.secondary) }
                    Spacer()
                    Button(L("상세 EQ…")) {
                        DetailedEQ.select(DetailedEQ.ref(input: input.id), main: mirror)
                        openWindow(id: DetailedEQ.windowID)
                    }
                    .help(L("이 채널의 EQ를 그래프와 실시간 스펙트럼으로 편집"))
                }
            }
            Section(L("컴프레서 / 노이즈 게이트")) {
                Toggle(L("컴프레서"), isOn: $input.audioFX.compOn)
                slider("Threshold dB", $input.audioFX.compThreshold, -60...0, format: "%.0f", reset: -18)
                slider("Ratio", $input.audioFX.compRatio, 1...20, format: "%.1f:1", reset: 4)
                Toggle(L("노이즈 게이트"), isOn: $input.audioFX.gateOn)
                slider("Gate Threshold dB", $input.audioFX.gateThreshold, (-90)...(-10), format: "%.0f", reset: -50)
            }
            DuckingSection(input: input)
            Section(L("버스 라우팅")) {
                HStack(spacing: 6) {
                    ForEach(AudioBus.all, id: \.self) { b in
                        Toggle(b, isOn: Binding(get: { input.onBus(b) }, set: { input.setBus(b, $0) }))
                            .toggleStyle(.button)
                    }
                }
                Toggle(L("Audio Auto (비디오가 Output에 있을 때만 오디오 On)"), isOn: $input.audioFollowsVideo)
                Toggle(L("음소거"), isOn: $input.muted)
                Toggle(L("Solo (헤드폰)"), isOn: $input.solo)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

    private var playbackTab: some View {
        Form {
            Section(L("재생 설정")) {
                HStack {
                    Button(input.playing ? L("일시정지") : L("재생")) { input.playing.toggle() }
                    Button(L("처음부터")) { input.restart() }
                    Toggle(L("반복"), isOn: $input.looping)
                }
                HStack {
                    Text(String(format: L("%.2f / %.2f 초"), transport.position, transport.duration))
                        .font(.system(size: 12).monospacedDigit())
                    Slider(value: Binding(get: { transport.position },
                                          set: { input.seek(seconds: $0); transport.position = $0 }),
                           in: 0...max(0.1, transport.duration))
                }
                HStack {
                    Text(L("재생 속도"))
                    Slider(value: $input.rate, in: 0.25...2, step: 0.05)
                    Text(String(format: "%.2fx", input.rate)).frame(width: 50)
                    Button("1x") { input.rate = 1 }
                }
                Text(L("1x가 아니면 오디오는 음소거됩니다.")).font(.caption).foregroundColor(.secondary)
            }
            Section(L("마크 인/아웃")) {
                HStack {
                    Button(L("Mark In (현재)")) { input.markIn = transport.position }
                    Text(input.markIn >= 0 ? String(format: L("%.2f초"), input.markIn) : L("없음"))
                    Spacer()
                    Button(L("Mark Out (현재)")) { input.markOut = transport.position }
                    Text(input.markOut > 0 ? String(format: L("%.2f초"), input.markOut) : L("없음"))
                    Button(L("초기화")) {
                        input.markIn = -1
                        input.markOut = -1
                    }
                }
            }
            Section(L("자동 동작")) {
                Toggle(L("Auto Play — Output/오버레이로 갈 때 자동 재생"), isOn: $input.autoPlay)
                Toggle(L("Auto Pause — Output에서 빠질 때 일시정지"), isOn: $input.autoPause)
                Toggle(L("Auto Restart — Output에서 빠질 때 처음으로"), isOn: $input.autoRestart)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
    }

}

/// Live title editor (GT): edit texts/colours/visibility, countdown, presets.
struct TitleEditorSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var title: TitleInput
    @ViewState private var countdownText = "05:00"
    @ViewState private var selectedField: String? = nil
    /// 3.0.0: the field whose data link popover is open, and whether a click on the preview opened it.
    @ViewState private var linkField: String? = nil
    @ViewState private var linkFromCanvas = false
    // 3.0.1 editor: layers / multi-select, undo, local preview, timeline, file import
    @ViewState private var multiSelection: Set<String> = []
    @StateObject private var undo = TitleUndo()
    @StateObject private var player = TitlePreviewPlayer()
    @AppStorage("titleEditorTimeline") private var showTimeline = true
    @AppStorage("titleEditorHintSeen") private var hintSeen = false
    @AppStorage("titleEditorAlignSafe") private var alignSafe = true
    /// 3.0.1 Quick Edit: only the fields an operator changes; the design is locked (default: full editor).
    @AppStorage("titleEditorQuick") private var quickEdit = false
    @ViewState private var pendingImport: TitleImportPending?
    @ViewState private var importError: String?
    @ViewState private var importing = false
    private let canvasSize = CGSize(width: 560, height: 315)
    private let timelineHeight: CGFloat = 92
    @Environment(\.toolSnapshot) private var snapshotTall    // screenshots: tall enough to show every field of a template

    init(title: TitleInput, select: String? = nil) {
        self.title = title
        if let select { _selectedField = ViewState(wrappedValue: select) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if quickEdit { quickEditBody } else {
            editorToolbar
                .padding(.horizontal).padding(.top, 10)
            if !hintSeen {
                HStack(spacing: 8) {
                    Text(L("처음 쓰는 분께")).font(.caption.bold()).foregroundColor(BC.amber)
                    Text(L("① 상자를 끌어 옮기고 노란 모서리로 크기 조절 → ② 아래 칸에서 글자 고치기 → ③ ▶ In 미리보기로 움직임 확인. 파일(PNG·PSD·AI·Lottie·MOV)은 미리보기에 끌어다 놓으면 들어갑니다."))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("닫기")) { hintSeen = true }.controlSize(.small)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(BC.amber.opacity(0.12)))
                .padding(.horizontal).padding(.top, 6)
            }
            HStack(alignment: .top, spacing: 12) {
                TitleLayerList(title: title, selected: $selectedField, multi: $multiSelection)
                    .frame(width: 190, height: canvasSize.height + (showTimeline ? timelineHeight + 6 : 0))
                VStack(spacing: 6) {
                    TitleCanvas(title: title, selected: $selectedField, onTap: { id in
                        multiSelection = []
                        linkFromCanvas = true
                        linkField = id
                    }, player: player, multi: multiSelection, onDrop: { urls in importFiles(urls) })
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .popover(isPresented: Binding(get: { linkFromCanvas && linkField != nil },
                                                  set: { if !$0 { linkField = nil; linkFromCanvas = false } }),
                             attachmentAnchor: .rect(.rect(canvasRect(of: linkField))), arrowEdge: .bottom) {
                        if let id = linkField {
                            DataLinkPopover(manager: engine.dataSources, title: title, fieldID: id) { linkField = nil; linkFromCanvas = false }
                        }
                    }
                    if showTimeline {
                        TitleTimelineStrip(title: title, player: player, selected: $selectedField)
                            .frame(width: canvasSize.width, height: timelineHeight)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(Lf("%@. %@ — H 타이틀 편집기", "\(engine.number(of: title))", "\(title.name)")).font(.headline)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(Lf("템플릿: %@", "\(title.document.displayName)")).font(.caption).foregroundColor(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    Text(L("미리보기에서 상자를 드래그해 위치를, 노란 모서리로 크기를 바꿉니다."))
                        .font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Lf("API: SetText Input=%@ SelectedName=<필드 이름> Value=<텍스트>", "\(engine.number(of: title))"))
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer()
                    Button(L("내 템플릿으로 저장…")) { saveTemplate() }
                    Button(L("파일로 내보내기…")) { exportTemplate() }
                    Button(L("선택 필드 삭제"), role: .destructive) { deleteSelected() }
                        .disabled(selectedField == nil && multiSelection.isEmpty)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()

            DataLinkBar(manager: engine.dataSources, title: title)
                .padding(.horizontal)
                .padding(.bottom, 6)

            Form {
                if let id = selectedField, let i = title.document.fields.firstIndex(where: { $0.id == id }), !title.document.fields[i].isLottieText {
                    Section(Lf("애니메이션 — %@ (이 필드만)", id)) {
                        TitleFieldTiming(title: title, index: i, player: player)
                    }
                }
                Section(L("필드")) {
                    ForEach(title.document.fields.indices, id: \.self) { i in
                        fieldRow(i)
                    }
                }
                if title.document.fields.contains(where: { $0.mode == .countdown }) {
                    Section(L("카운트다운")) {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            HStack {
                                Text(L("현재 타이틀에 표시되는 시간"))
                                    .foregroundColor(.secondary)
                                Spacer()
                                if let field = title.document.fields.first(where: { $0.mode == .countdown }) {
                                    Text(title.displayText(field))
                                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                                        .monospacedDigit()
                                } else {
                                    Text("—").foregroundColor(.secondary)
                                }
                            }
                        }
                        HStack {
                            TextField(L("시간 (mm:ss 또는 hh:mm:ss)"), text: $countdownText)
                                .frame(width: 140)
                            Button(L("설정")) {
                                if let s = TitleInput.parseTime(countdownText) { title.setCountdown(s) }
                            }
                            Button(title.countdownRunning && !title.countdownPaused && !title.countdownFinished ? L("일시정지") : L("시작")) {
                                if title.countdownRunning && !title.countdownFinished { title.pauseCountdown() } else { title.startCountdown() }
                            }
                            Button(L("정지 + 처음 값으로 리셋")) { title.resetCountdown() }
                                .help(L("카운트다운을 멈추고 설정된 시작 시간으로 되돌립니다. Output/오버레이의 타이틀은 그대로 유지됩니다."))
                            Button(L("+30초")) { title.adjustCountdown(by: 30) }
                            Button(L("-30초")) { title.adjustCountdown(by: -30) }
                        }
                        Toggle(L("Output/오버레이에 올리면 자동 시작 (끝난 경우 처음부터)"), isOn: $title.document.autoStartCountdown)
                    }
                }
                if title.document.fields.contains(where: { $0.mode == .ticker }) {
                    Section(L("티커")) {
                        HStack {
                            Text(L("속도"))
                            Slider(value: $title.document.tickerSpeed, in: 0.02...0.5)
                        }
                        Toggle(L("방송 중 새 글을 바로 바꾸기"), isOn: $title.document.tickerAtOnce)
                            .help(L("끄면 방송 중에 바뀐 글이 지금 흐르는 글 뒤에 이어서 들어옵니다. 켜면 바로 바뀌고, 흐르던 글의 위치가 튈 수 있습니다."))
                        if !title.document.tickerAtOnce {
                            Text(L("방송 중 새 글은 흐르던 글이 지나간 뒤에 나옵니다.")).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Section(L("프리셋 (SelectTitlePreset)")) {
                    HStack {
                        Button(L("현재 텍스트를 프리셋으로 저장")) { title.savePreset() }
                        Spacer()
                        Text(Lf("%@개", "\(title.document.presets.count)"))
                    }
                    ForEach(title.document.presets.indices, id: \.self) { i in
                        HStack {
                            Text("\(i)")
                                .font(.system(size: 11).monospacedDigit())
                                .frame(width: 20)
                            Text(title.document.presets[i].values.sorted().joined(separator: " / "))
                                .lineLimit(1)
                            Spacer()
                            if title.document.selectedPreset == i { Image(systemName: "checkmark") }
                            Button(L("적용")) { title.applyPreset(i) }
                            Button(role: .destructive) {
                                title.document.presets.remove(at: i)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Section(L("애니메이션")) {
                    Picker(L("효과"), selection: $title.document.inOutEffect) {
                        ForEach(TitleAnimation.allCases) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text(L("인/아웃 시간"))
                        Slider(value: $title.document.animateSeconds, in: 0...2)
                        Text(String(format: L("%.1f초"), title.document.animateSeconds)).frame(width: 50)
                        Button(L("In 재생")) { title.beginAnimation() }
                        Button(L("Out 재생")) { title.beginAnimation(out: true) }
                    }
                    if title.document.template != .liveCaptions {
                        Picker(L("컷으로 낼 때"), selection: $title.document.cutIn) {
                            ForEach(TitleCutIn.allCases) { Text($0.label).tag($0) }
                        }
                        .help(L("타이틀을 전체 화면으로 컷할 때만 씁니다. Mix, Stinger, 오버레이는 늘 In 움직임을 재생합니다."))
                        if title.document.cutIn == .play {
                            Text(L("In 움직임은 검은 바탕에서 시작합니다. 검은 화면이 싫으면 다른 방식을 고르세요."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Toggle(L("오버레이가 나갈 때 타이틀의 Out 움직임 재생"), isOn: $title.document.outWithOverlay)
                            .help(L("켜면 오버레이를 끌 때 타이틀이 자기 Out 움직임으로 나간 뒤 오버레이가 꺼집니다. 끄면 오버레이 효과(Fade, Cut …)로만 나갑니다."))
                    }
                }
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button(L("닫기")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
            }
        }
        .frame(width: 1120, height: snapshotTall ? 980 : 760)   // ≤ 780 main window / 13" screen; the Form below scrolls
        .onAppear {
            title.liveFields = []; title.lastLive = nil
            countdownText = TitleInput.formatCountdown(title.document.countdownSeconds)
        }
        .onChange(of: title.document) { old, new in
            // typed into a field that data had written: the operator's own edit is a step
            if !title.liveFields.isEmpty, new != title.lastLive {
                for (a, b) in zip(old.fields, new.fields) where a.id == b.id && !a.sameContent(b) { title.liveFields.remove(a.id) }
            }
            undo.changed(from: old, to: new, live: title.liveFields)
        }
        .onDisappear { player.stop() }
        .sheet(item: $pendingImport) { p in
            TitleImportReportSheet(pending: p, confirm: { picked in insertImported(picked); pendingImport = nil }, cancel: { pendingImport = nil })
        }
        .alert(L("파일을 가져오지 못했습니다"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(L("확인"), role: .cancel) {}
        } message: { Text(importError ?? "") }
    }

    // MARK: 3.0.1 editor toolbar / import

    private var selectionIDs: Set<String> {
        var s = multiSelection
        if let id = selectedField { s.insert(id) }
        return s
    }

    private var modePicker: some View {
        Picker("", selection: $quickEdit) {
            Text(L("빠른 수정")).tag(true)
            Text(L("디자인")).tag(false)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help(L("빠른 수정: 바꿀 글자·그림만 보이고 디자인은 잠깁니다 · 디자인: 레이어·정렬·효과 전부"))
    }

    /// Quick Edit: the picture (locked) and one box per editable field. Nothing here moves or restyles anything.
    private var quickEditBody: some View {
        let editable = title.document.fields.indices.filter {
            let f = title.document.fields[$0]
            return (f.kind == .text && f.mode == .plain) || f.kind == .image
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                modePicker
                Text(L("고칠 수 있는 칸만 보입니다. 디자인은 잠겨 있어 실수로 망가지지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button { player.playIn(title.document) } label: { Label(L("In 미리보기"), systemImage: "play.fill") }
                    .help(L("편집기 미리보기에서만 재생합니다 — 송출 화면은 그대로"))
                Button { player.playOut(title.document) } label: { Label(L("Out 미리보기"), systemImage: "play") }
            }
            .controlSize(.small)
            HStack(alignment: .top, spacing: 14) {
                TitleCanvas(title: title, selected: .constant(nil), onTap: { _ in }, player: player, multi: [], onDrop: nil)
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .allowsHitTesting(false)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if editable.isEmpty {
                            Text(L("이 타이틀에는 고칠 수 있는 글자·그림이 없습니다. '디자인'에서 텍스트 필드를 넣으세요."))
                                .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(editable, id: \.self) { i in
                            let f = title.document.fields[i]
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.isLottieText ? "\(f.lottieLayer) (Lottie)" : f.id).font(.caption.bold()).foregroundColor(.secondary)
                                if f.kind == .image {
                                    HStack {
                                        Text(f.imagePath.isEmpty ? L("없음") : (f.imagePath as NSString).lastPathComponent)
                                            .lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Button(L("찾기…")) {
                                            let p = NSOpenPanel()
                                            p.allowedContentTypes = [.image, .pdf]
                                            if p.runModal() == .OK, let u = p.url { title.document.fields[i].imagePath = u.path }
                                        }
                                    }
                                } else {
                                    TextField("", text: $title.document.fields.row(i).text, axis: .vertical)
                                        .textFieldStyle(.roundedBorder).font(.system(size: 15))
                                        .lineLimit(1...3)
                                    if f.losesLineBreaks {
                                        Text(L("한 줄 칸입니다. 줄바꿈은 화면에 나오지 않고 글자가 한 줄로 이어집니다."))
                                            .font(.caption).foregroundColor(.orange)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            DataLinkBar(manager: engine.dataSources, title: title)
            Spacer(minLength: 0)
        }
        .padding()
    }

    private var editorToolbar: some View {
        HStack(spacing: 8) {
            modePicker
            Divider().frame(height: 18)
            Button { undo.undo(title) } label: { Label(L("실행 취소"), systemImage: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command).disabled(!undo.canUndo)
            Button { undo.redo(title) } label: { Label(L("다시 하기"), systemImage: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!undo.canRedo)
            Divider().frame(height: 18)
            Menu(L("필드 추가")) {
                Button(L("텍스트")) { addField(.text) }
                Button(L("도형 (박스)")) { addField(.shape) }
                Button(L("이미지")) { addField(.image) }
                Button(L("표 (데이터)")) { addField(.table) }
                Divider()
                Button(L("영상 (MOV · MP4 · PNG 시퀀스)…")) { if let u = TitleMediaImport.chooseMedia(kind: .video) { importFiles([u]) } }
                Button(L("애프터 이펙트 (Lottie JSON)…")) { if let u = TitleMediaImport.chooseMedia(kind: .lottie) { importFiles([u]) } }
                Button(L("파일에서 가져오기 (vMix GT · PSD · AI · MOGRT · .htitle)…")) { let u = TitleImportFlow.pick(); if !u.isEmpty { importFiles(u) } }
                Divider()
                Button(L("After Effects 스크립트 받기…")) { TitleImportFlow.revealAEScript() }
                Toggle(L("실험: PDF·AI 레이어를 따로 가져오기 (Acrobat 레이어)"), isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: TitleMediaImport.pdfLayersKey) },
                    set: { UserDefaults.standard.set($0, forKey: TitleMediaImport.pdfLayersKey) }))
            }
            .fixedSize()
            .disabled(importing)
            Divider().frame(height: 18)
            TitleAlignBar(title: title, ids: selectionIDs, safe: $alignSafe)
            Toggle(L("안전 영역 기준"), isOn: $alignSafe).toggleStyle(.checkbox)
                .help(L("필드 하나를 맞출 때 화면 끝 대신 안전 영역(5 %) 안쪽에 맞춥니다"))
            Spacer()
            Toggle(L("타임라인"), isOn: $showTimeline).toggleStyle(.checkbox)
            Button { if !TypingKeys.toField() { player.playIn(title.document) } } label: { Label(L("In 미리보기"), systemImage: "play.fill") }
                .help(L("편집기 미리보기에서만 재생합니다 — 송출 화면은 그대로"))
                .keyboardShortcut(.space, modifiers: [])
            Button { player.playOut(title.document) } label: { Label(L("Out 미리보기"), systemImage: "play") }
                .help(L("편집기 미리보기에서만 재생합니다 — 송출 화면은 그대로"))
            Button { player.stop() } label: { Image(systemName: "stop.fill") }.disabled(!player.playing)
        }
        .controlSize(.small)
        .labelStyle(.titleAndIcon)
    }

    private func importFiles(_ urls: [URL]) {
        importing = true
        TitleImportFlow.read(urls, ids: Set(title.document.fields.map(\.id)), newTitle: false) { r in
            importing = false
            switch r {
            case .success(let p): pendingImport = p
            case .failure(let e): importError = e.localizedDescription
            }
        }
    }

    /// Full-frame art / video goes to the back; everything else on top, in the file's own order.
    private func insertImported(_ p: TitleImportPending) {
        var back: [TitleField] = [], front: [TitleField] = []
        for f in p.fields {
            let full = f.x <= 0.001 && f.y <= 0.001 && f.w >= 0.999 && f.h >= 0.999
            if full && (f.kind == .image || (f.kind == .video && p.fields.count == 1)) { back.append(f) } else { front.append(f) }
        }
        title.document.fields.insert(contentsOf: back, at: 0)
        title.document.fields.append(contentsOf: front)
        selectedField = (front.first ?? back.first)?.id
        multiSelection = []
    }

    private func deleteSelected() {
        let ids = selectionIDs
        // a Lottie layer takes its text fields with it
        let lottieIDs = Set(title.document.fields.filter { ids.contains($0.id) && $0.kind == .lottie }.map(\.id))
        title.document.fields.removeAll { ids.contains($0.id) || lottieIDs.contains($0.lottieField) }
        selectedField = nil
        multiSelection = []
    }

    /// The box of a field on the 480×270 preview (the popover points at it).
    private func canvasRect(of id: String?) -> CGRect {
        guard let f = title.document.fields.first(where: { $0.id == id }) else { return .zero }
        return CGRect(x: f.x * canvasSize.width, y: f.y * canvasSize.height,
                      width: max(6, f.w * canvasSize.width), height: max(6, f.h * canvasSize.height))
    }

    private func addField(_ kind: TitleFieldKind) {
        let (base, suffix): (String, String) = switch kind {
        case .text: ("Text", "Text")
        case .shape: ("Box", "Fill")
        case .image: ("Image", "Source")
        case .table: ("Table", "Data")
        case .video: ("Video", "Source")
        case .lottie: ("Anim", "Source")
        }
        var n = 1
        while title.document.fields.contains(where: { $0.id == "\(base)\(n).\(suffix)" }) { n += 1 }
        let id = "\(base)\(n).\(suffix)"
        var f = TitleField(id: id, kind: kind, text: kind == .text ? L("텍스트") : "",
                           color: kind == .shape ? "#000000B3" : "#FFFFFF", x: 0.35, y: 0.45, w: 0.3, h: 0.1)
        if kind == .image { f.w = 0.15; f.h = 0.15 }
        if kind == .table {
            f.text = DataFormats.csv([[L("이름"), L("점수")], ["A", "1"], ["B", "2"], ["C", "3"]])
            f.x = 0.25; f.y = 0.25; f.w = 0.5; f.h = 0.4; f.fontSize = 0.035; f.bold = false
        }
        // shapes go under the existing texts
        if kind == .shape { title.document.fields.insert(f, at: 0) } else { title.document.fields.append(f) }
        selectedField = id
    }

    private func saveTemplate() {
        let a = NSAlert()
        a.messageText = L("내 템플릿으로 저장")
        a.informativeText = L("이름을 입력하세요. Add Input › Title 목록에 ★로 표시됩니다.")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.stringValue = title.document.name.isEmpty ? title.name : title.document.name
        a.accessoryView = tf
        a.addButton(withTitle: L("저장"))
        a.addButton(withTitle: L("취소"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = tf.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        TitleLibrary.shared.save(title.document, name: name)
        title.document.name = name
    }

    private func exportTemplate() {
        let p = NSSavePanel()
        p.nameFieldStringValue = (title.document.name.isEmpty ? title.name : title.document.name) + ".bmtitle"
        guard p.runModal() == .OK, let url = p.url else { return }
        var d = title.document
        d.presets = []; d.selectedPreset = -1
        if d.name.isEmpty { d.name = url.deletingPathExtension().lastPathComponent }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? SafeJSON.encode(d, enc).write(to: url)
    }

    @ViewBuilder private func fieldRow(_ i: Int) -> some View {
        let field = $title.document.fields.row(i)       // by id: a field with the cursor outlives its deleted row
        let f = field.wrappedValue
        VStack(alignment: .leading, spacing: 4) {
            if selectedField == f.id {
                HStack(spacing: 8) {
                    Text(L("선택됨")).font(.caption.bold()).foregroundColor(.yellow)
                    if f.kind == .shape {
                        Text(L("그라데이션 끝 색")).font(.caption)
                        TextField("", text: field.color2, prompt: Text(L("#RRGGBB(AA) — 비우면 단색"))).labelsHidden().frame(width: 170)
                        ColorSwatch(hex: f.color2.isEmpty ? f.color : f.color2)
                        Text(L("둥글게")).font(.caption)
                        Slider(value: field.cornerRadius, in: 0...0.08).frame(width: 90)
                    }
                    if f.kind == .text {
                        Toggle(L("그림자"), isOn: field.shadow).toggleStyle(.checkbox)
                        Text(L("외곽선")).font(.caption)
                        TextField("", text: field.strokeColor, prompt: Text("#000000")).labelsHidden().frame(width: 80)
                        Slider(value: field.strokeWidth, in: 0...8).frame(width: 80)
                        Text(L("글로우")).font(.caption)
                        TextField("", text: field.glowColor, prompt: Text(L("없음"))).labelsHidden().frame(width: 80)
                            .help(L("글자 둘레에 부드러운 빛 (#RRGGBB) — 비우면 없음"))
                        Slider(value: field.glowSize, in: 0.05...0.8).frame(width: 70)
                            .disabled(f.glowColor.isEmpty)
                    }
                    Text(String(format: "X %.3f Y %.3f W %.3f H %.3f", f.x, f.y, f.w, f.h))
                        .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                }
                .controlSize(.small)
                if f.kind == .table { tableSettings(i) }
            }
            HStack {
                Toggle("", isOn: field.visible)
                    .labelsHidden()
                    .help(L("보이기 (SetTextVisible)"))
                Button { selectedField = f.id } label: { Text(f.id).lineLimit(1).truncationMode(.middle) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold).monospaced())
                    .foregroundColor(selectedField == f.id ? .yellow : .primary)
                    .frame(width: 150, alignment: .leading)
                switch f.kind {
                case .text:
                    if f.mode == .plain || f.mode == .ticker {
                        TextField("", text: field.text, prompt: Text(L("텍스트"))).labelsHidden()
                            .disabled(engine.dataSources.link(input: title.id, field: f.id, kind: .text) != nil)
                            .help(L("데이터에 연결된 칸입니다. 🔗로 '직접 입력'을 고르면 직접 쓸 수 있습니다"))
                    } else {
                        Text(f.mode == .countdown ? L("카운트다운 표시") : L("현재 시각 표시"))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                case .image:
                    TextField("", text: field.imagePath, prompt: Text(L("이미지 경로 또는 URL"))).labelsHidden()
                    Button(L("찾기…")) {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = [.image]
                        if p.runModal() == .OK, let u = p.url { field.wrappedValue.imagePath = u.path }
                    }
                case .shape:
                    Text(L("도형 (SetColor)")).foregroundColor(.secondary)
                    Spacer()
                case .video, .lottie:
                    TextField("", text: field.imagePath, prompt: Text(L("파일 경로"))).labelsHidden()
                    Button(L("찾기…")) {
                        if let u = TitleMediaImport.chooseMedia(kind: f.kind) { field.wrappedValue.imagePath = u.path }
                    }
                case .table:
                    let m = TitleTableModel(text: f.text, header: f.tableHeader, columns: f.tableColumns)
                    Text(Lf("표 · %@행 × %@열 — 선택하면 편집", "\(m.rows.count)", "\(m.columns.count)"))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                TextField("", text: field.color, prompt: Text("#RRGGBB(AA)"))
                    .labelsHidden()
                    .frame(width: 100)
                    .font(.system(size: 11).monospaced())
                ColorSwatch(hex: f.color)
                DataLinkButton(manager: engine.dataSources, title: title, field: f, linkField: $linkField, fromCanvas: $linkFromCanvas)
            }
            if f.kind == .text || f.kind == .table {
                HStack {
                    Text(L("크기")).font(.caption)
                    Slider(value: field.fontSize, in: 0.015...0.2)
                        .frame(width: 140)
                    if f.kind == .text {
                        Picker("", selection: field.align) {
                            Text(L("왼쪽")).tag("left")
                            Text(L("가운데")).tag("center")
                            Text(L("오른쪽")).tag("right")
                        }
                        .labelsHidden()
                        .frame(width: 110)
                    }
                    Toggle(L("굵게"), isOn: field.bold)
                        .toggleStyle(.checkbox)
                    Text(L("폰트")).font(.caption)
                    TextField("", text: field.fontName, prompt: Text("Helvetica Neue"))
                        .labelsHidden()
                        .frame(width: 140)
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    /// Table field (selected): data, header, columns, rows per page, pages, colours.
    @ViewBuilder private func tableSettings(_ i: Int) -> some View {
        let field = $title.document.fields.row(i)
        let f = field.wrappedValue
        let m = TitleTableModel(text: f.text, header: f.tableHeader, columns: f.tableColumns)
        VStack(alignment: .leading, spacing: 6) {
            Text(L("표 데이터 (CSV — 쉼표/세미콜론/탭, 첫 행은 머리글). Data 창에서 데이터 소스를 '표'로 연결하면 자동으로 채워집니다."))
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: field.text)
                .font(.system(size: 11).monospaced())
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.2)))
            HStack(spacing: 12) {
                Toggle(L("첫 행은 머리글"), isOn: field.tableHeader).toggleStyle(.checkbox)
                Text(L("열")).font(.caption)
                TextField("", text: field.tableColumns, prompt: Text(L("전체 (예: 1,3-4,점수)")))
                    .labelsHidden().frame(width: 170)
                    .help(L("보일 열: 번호(1부터), 범위, 또는 머리글 이름. 비우면 모든 열"))
                NumberField(L("페이지당 행"), value: field.tableRows, in: 0...100, width: 50)
                    .help(L("0 = 글자 크기에 맞게 들어가는 만큼"))
                    .fixedSize()
            }
            HStack(spacing: 12) {
                let geo = TitleRenderer.tableGeometry(f, model: m, rect: CGRect(x: 0, y: 0, width: f.w * 1920, height: f.h * 1080),
                                                      frameH: 1080)
                let pages = m.pageCount(perPage: geo.perPage)
                Button { field.wrappedValue.tablePage -= 1; field.wrappedValue.tableFollow = false } label: {
                    Image(systemName: "chevron.left")
                }
                Text(Lf("페이지 %@ / %@", "\(m.page(perPage: geo.perPage, chosen: f.tablePage, seconds: 0, time: 0, highlight: f.tableFollow ? f.tableHighlight : -1) + 1)", "\(pages)"))
                    .monospacedDigit()
                Button { field.wrappedValue.tablePage += 1; field.wrappedValue.tableFollow = false } label: {
                    Image(systemName: "chevron.right")
                }
                Toggle(L("선택 행 따라가기"), isOn: field.tableFollow).toggleStyle(.checkbox)
                    .help(L("데이터 소스의 선택 행이 있는 페이지를 보여주고 그 행을 강조합니다"))
                NumberField(L("자동 넘김"), value: Binding(get: { Int(f.tablePageSeconds) },
                                                       set: { field.wrappedValue.tablePageSeconds = Double($0) }),
                            in: 0...600, unit: L("초"), width: 50)
                    .help(L("0 = 끔. 페이지를 n초마다 넘깁니다 (SetTablePage로 직접 넘길 수도 있음)"))
                    .fixedSize()
            }
            HStack(spacing: 8) {
                tableColor(L("머리글"), field.tableHeaderFill)
                tableColor(L("머리글 글자"), field.tableHeaderColor)
                tableColor(L("행"), field.tableRowFill)
                tableColor(L("교대 행"), field.tableAltFill)
                tableColor(L("강조 행"), field.tableHighlightFill)
                tableColor(L("강조 글자"), field.tableHighlightColor)
            }
        }
        .controlSize(.small)
        .padding(.top, 2)
    }

    private func tableColor(_ label: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption)
            TextField("", text: value, prompt: Text("#RRGGBB")).labelsHidden().frame(width: 78)
                .font(.system(size: 10).monospaced())
            ColorSwatch(hex: value.wrappedValue)
        }
    }
}

struct ColorSwatch: View {
    let hex: String

    var body: some View {
        let c = HexColor.parse(hex) ?? (1, 1, 1, 1)
        RoundedRectangle(cornerRadius: 3)
            .fill(Color(.sRGB, red: Double(c.0), green: Double(c.1), blue: Double(c.2), opacity: Double(c.3)))
            .frame(width: 18, height: 18)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.4)))
    }
}
