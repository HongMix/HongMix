import SwiftUI
import CoreVideo

// Settings › Streaming: platform list, picture shape (9:16 / 1:1 crop with a live preview) and quality.

/// The platform list: one flat menu, each row with its recommended picture and bitrate.
struct PlatformPicker: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel

    var body: some View {
        Picker(L("플랫폼"), selection: Binding(get: { output.config.platformID },
                                              set: { id in
                                                  if let p = StreamPlatform.find(id) { output.config.apply(platform: p, program: engine.format) }
                                                  else { output.config.platformID = "" }
                                              })) {
            ForEach(StreamPlatform.all) { p in
                row(p).tag(p.id)
            }
            Divider()
            Text(L("기타 RTMP 서버")).tag("")
        }
    }

    private func row(_ p: StreamPlatform) -> Text {
        var t = Text(p.name) + Text("   ") + Text(p.spec).foregroundColor(.secondary)
        if p.rtmpsOnly { t = t + Text("  ") + Text(Image(systemName: "lock.fill")) }
        if p.vertical { t = t + Text("  ") + Text(Image(systemName: "rectangle.portrait")) }
        return t
    }
}

/// Recommended values of the chosen platform, where its key is and a link to its own guidance.
struct PlatformInfoCard: View {
    let platform: StreamPlatform

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(platform.name).font(.system(size: 13, weight: .bold))
                if platform.rtmpsOnly { tag("RTMPS", systemImage: "lock.fill") }
                if platform.vertical { tag(L("세로형"), systemImage: "rectangle.portrait") }
                if platform.hevc { tag("HEVC") }
            }
            Text(L("권장 설정")).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                GridRow { label(L("비율")); value(platform.aspect == .original ? "16:9" : platform.aspect.rawValue) }
                GridRow { label(L("해상도")); value(platform.aspect == .vertical ? "\(platform.height * 9 / 16)×\(platform.height)" : "\(platform.height)p") }
                GridRow { label(L("프레임")); value("\(platform.fps) fps") }
                GridRow { label(L("비디오")); value("\(platform.videoKbps) kbps") }
                GridRow { label(L("오디오")); value("AAC \(platform.audioKbps) kbps") }
            }
            Divider()
            Label {
                Text(platform.keyHint).fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "key.fill") }
            .font(.caption)
            if platform.vertical {
                Label {
                    Text(L("가로 방송과 함께 보내려면 '스트림 추가'로 출력을 하나 더 만들어 각각 다른 키를 넣으세요."))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "rectangle.on.rectangle") }
                .font(.caption).foregroundColor(.secondary)
            }
            if let d = platform.docs, let url = URL(string: d) {
                Link(destination: url) {
                    Label(L("공식 권장 설정 보기"), systemImage: "arrow.up.right.square")
                }
                .font(.caption)
            }
        }
        .padding(10)
        .frame(width: 250, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18)))
    }

    private func label(_ s: String) -> some View { Text(s).font(.caption).foregroundColor(.secondary) }
    private func value(_ s: String) -> some View { Text(s).font(.caption.monospacedDigit()) }
    private func tag(_ s: String, systemImage: String? = nil) -> some View {
        HStack(spacing: 2) {
            if let i = systemImage { Image(systemName: i) }
            Text(s)
        }
        .font(.system(size: 9, weight: .bold))
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(Capsule().fill(Color.secondary.opacity(0.18)))
    }
}

/// "권장 6000 kbps보다 높음 · 변경됨  ↺ 권장값으로" under a field that differs from the platform's value.
struct RecommendedNote: View {
    let changed: Bool
    /// Text of the recommendation, e.g. "6000 kbps".
    let recommended: String
    /// true = higher, false = lower, nil = just different.
    var higher: Bool? = nil
    /// One-window layout: "✎ 권장 6000 ↺" with the full sentence as help.
    var compact = false
    let reset: () -> Void

    var body: some View {
        if changed && compact {
            HStack(spacing: 4) {
                Image(systemName: "pencil.circle.fill").foregroundColor(.orange)
                Text(Lf("권장 %@", recommended)).foregroundColor(.secondary).lineLimit(1)
                Button(L("↺"), action: reset).buttonStyle(.link)
            }
            .font(.caption)
            .help(note)
        } else if changed {
            HStack(spacing: 6) {
                Image(systemName: "pencil.circle.fill").foregroundColor(.orange)
                Text(note).foregroundColor(.secondary)
                Button(L("↺ 권장값으로"), action: reset)
                    .buttonStyle(.link)
            }
            .font(.caption)
        }
    }

    private var note: String {
        switch higher {
        case true?: return Lf("권장 %@보다 높음 · 변경됨", recommended)
        case false?: return Lf("권장 %@보다 낮음 · 변경됨", recommended)
        case nil: return Lf("권장 %@ · 변경됨", recommended)
        }
    }
}

/// Draws a small reframed picture for the settings preview (display-link thread; settings from the main thread).
final class ReframePreviewSource {
    private let lock = NSLock()
    private var reframer: OutputReframer?
    private var key = ""
    private var last: (CVPixelBuffer, CVPixelBuffer)?
    var cropX = 0.5 { didSet { lock.lock(); reframer?.target = cropX; lock.unlock() } }

    func configure(aspect: OutputAspect, fill: OutputFill, cropX x: Double) {
        let k = "\(aspect.rawValue)/\(fill.rawValue)"
        lock.lock()
        if k != key || reframer == nil {
            let r = aspect.ratio ?? 16.0 / 9.0
            let h = 320, w = Int((Double(h) * r).rounded()) & ~1
            reframer = aspect == .original ? nil : OutputReframer(width: w, height: h, aspect: aspect, fill: fill, x: x, upscale: false)
            key = k; last = nil
        }
        reframer?.target = x
        lock.unlock()
    }

    func frame(_ program: CVPixelBuffer?) -> CVPixelBuffer? {
        guard let program else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let r = reframer else { return program }
        if let l = last, l.0 === program, r.target == lastTarget { return l.1 }
        guard let out = r.apply(program) else { return last?.1 }
        last = (program, out); lastTarget = r.target
        return out
    }
    private var lastTarget = -1.0
}

/// Settings › 화면: picture shape, fill, the crop preview and position (the position works while on air).
struct ReframeSection: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel
    /// One-window stream layout: no Form section, smaller previews, rarely used switches in a popover.
    var compact = false
    @AppStorage("previewReframeGuide") private var guide = false
    @ViewState private var preview = ReframePreviewSource()
    @ViewState private var more = false

    private var running: Bool { output.running }
    private var program: (Int, Int) { (engine.format.width, engine.format.height) }

    var body: some View {
        Group {
            if compact { compactBody } else { formBody }
        }
        .onAppear { sync() }
        .onChange(of: output.config.aspect) { _, _ in sync() }
        .onChange(of: output.config.fill) { _, _ in sync() }
        .onChange(of: output.config.cropX) { _, x in preview.cropX = x }
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $output.config.aspect) {
                Text(Lf("원본 (%@)", ratioLabel)).tag(OutputAspect.original)
                Text(L("세로 9:16")).tag(OutputAspect.vertical)
                Text(L("정사각 1:1")).tag(OutputAspect.square)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(running)
            if output.config.aspect != .original {
                Picker("", selection: $output.config.fill) {
                    Text(L("크롭")).tag(OutputFill.crop)
                    Text(L("블러 배경")).tag(OutputFill.blur)
                    Text(L("검정 배경")).tag(OutputFill.black)
                }
                .pickerStyle(.segmented).labelsHidden()
                .disabled(running)
                previews(height: 100)
                HStack(spacing: 6) {
                    if output.config.fill == .crop {
                        Button(L("왼쪽")) { output.config.cropX = 0 }
                        Button(L("가운데")) { output.config.cropX = 0.5 }
                        Button(L("오른쪽")) { output.config.cropX = 1 }
                        Slider(value: $output.config.cropX, in: 0...1)
                            .help(L("방송 중에도 움직일 수 있습니다 — 새 위치로 부드럽게 이동합니다. API: SetOutputCrop"))
                    } else {
                        Spacer()
                    }
                    Button { more.toggle() } label: { Image(systemName: "ellipsis.circle") }
                        .buttonStyle(.borderless)
                        .help(L("세로 안전 영역 · MetalFX"))
                        .popover(isPresented: $more, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle(L("Preview에 세로 안전 영역 표시"), isOn: $guide)
                                if output.config.fill == .crop {
                                    Toggle(isOn: $output.config.metalFXUpscale) {
                                        HStack(spacing: 6) {
                                            Text(L("MetalFX 업스케일"))
                                            Text(L("실험적")).font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.25)))
                                        }
                                    }
                                    .disabled(running)
                                    Text(L("확대되는 크롭(예: 1080p 프로그램 → 1080×1920)을 일반 확대보다 선명하게 만듭니다. GPU를 조금 더 씁니다. 다음 시작부터 적용됩니다."))
                                        .font(.caption).foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(12).frame(width: 300)
                        }
                }
                .controlSize(.small)
            } else {
                Text(L("세로(9:16)나 정사각(1:1)을 고르면 프로그램에서 잘라 이 출력만 그 모양으로 내보냅니다. 가로와 세로를 동시에 보내려면 스트림 출력을 하나 더 만드세요."))
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var formBody: some View {
        Section(L("출력 화면")) {
            Picker(L("화면 비율"), selection: $output.config.aspect) {
                Text(Lf("원본 (%@)", ratioLabel)).tag(OutputAspect.original)
                Text(L("세로 9:16")).tag(OutputAspect.vertical)
                Text(L("정사각 1:1")).tag(OutputAspect.square)
            }
            .pickerStyle(.segmented)
            .disabled(running)
            if output.config.aspect != .original {
                Picker(L("채우기"), selection: $output.config.fill) {
                    Text(L("크롭")).tag(OutputFill.crop)
                    Text(L("맞춤 + 블러 배경")).tag(OutputFill.blur)
                    Text(L("맞춤 + 검정")).tag(OutputFill.black)
                }
                .pickerStyle(.segmented)
                .disabled(running)
                previews(height: 150)
                if output.config.fill == .crop {
                    LabeledContent(L("크롭 위치")) {
                        HStack(spacing: 6) {
                            Button(L("왼쪽")) { output.config.cropX = 0 }
                            Button(L("가운데")) { output.config.cropX = 0.5 }
                            Button(L("오른쪽")) { output.config.cropX = 1 }
                            Slider(value: $output.config.cropX, in: 0...1)
                                .frame(minWidth: 120)
                        }
                        .controlSize(.small)
                    }
                    Text(L("방송 중에도 움직일 수 있습니다 — 새 위치로 부드럽게 이동합니다. API: SetOutputCrop"))
                        .font(.caption).foregroundColor(.secondary)
                }
                Toggle(L("Preview에 세로 안전 영역 표시"), isOn: $guide)
                if output.config.fill == .crop {
                    Toggle(isOn: $output.config.metalFXUpscale) {
                        HStack(spacing: 6) {
                            Text(L("MetalFX 업스케일"))
                            Text(L("실험적")).font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.25)))
                        }
                    }
                    .disabled(running)
                    Text(L("확대되는 크롭(예: 1080p 프로그램 → 1080×1920)을 일반 확대보다 선명하게 만듭니다. GPU를 조금 더 씁니다. 다음 시작부터 적용됩니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    private func sync() { preview.configure(aspect: output.config.aspect, fill: output.config.fill, cropX: output.config.cropX) }

    private var ratioLabel: String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = max(1, gcd(program.0, program.1))
        return "\(program.0 / g):\(program.1 / g)"
    }

    /// Program with the crop box (drag it) → what this output sends.
    private func previews(height ph: CGFloat) -> some View {
        let pw = ph * CGFloat(program.0) / CGFloat(max(1, program.1))
        let size = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: output.config.reframeHeight)
        let rw = ph * CGFloat(size.0) / CGFloat(size.1)
        let src = preview
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("프로그램")).font(.caption).foregroundColor(.secondary)
                ZStack(alignment: .topLeading) {
                    MonitorView(fps: 30, source: { [engine] in engine.programSlot.latest() })
                    if output.config.fill == .crop {
                        cropBox(width: pw, height: ph, out: size)
                    }
                }
                .frame(width: pw, height: ph)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            Image(systemName: "arrow.right").foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(Lf("결과 %@×%@", "\(size.0)", "\(size.1)")).font(.caption).foregroundColor(.secondary)
                    .fixedSize().frame(width: rw, alignment: .trailing)
                MonitorView(fps: 30, source: { [engine] in src.frame(engine.programSlot.latest()) })
                    .frame(width: rw, height: ph)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.orange, lineWidth: 1.5))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 0 : 4)
    }

    private func cropBox(width: CGFloat, height: CGFloat, out: (Int, Int)) -> some View {
        let r = ReframeGeometry.cropRect(source: program, out: out, x: output.config.cropX)
        let s = width / CGFloat(program.0)
        let bw = r.width * s, bh = r.height * s, bx = r.minX * s, by = r.minY * s
        return ZStack(alignment: .topLeading) {
            // dim what is cut away
            Path { p in
                p.addRect(CGRect(x: 0, y: 0, width: width, height: height))
                p.addRect(CGRect(x: bx, y: by, width: bw, height: bh))
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Rectangle().stroke(Color.orange, lineWidth: 2)
                .frame(width: bw, height: bh)
                .offset(x: bx, y: by)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            // the box centre follows the pointer
            output.config.cropX = min(max(Double(g.location.x / width), 0), 1)
        })
        .help(L("주황색 상자를 끌어 내보낼 부분을 고르세요"))
    }
}

/// The main Preview monitor: the part a 9:16 / 1:1 output sends (Settings › 화면 › Preview에 세로 안전 영역 표시).
struct ReframeGuide: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel

    var body: some View {
        GeometryReader { g in
            let prog = (engine.format.width, engine.format.height)
            let size = ReframeGeometry.size(aspect: output.config.aspect, program: prog, height: output.config.reframeHeight)
            let crop = output.config.fill == .crop
            let r = crop ? ReframeGeometry.cropRect(source: prog, out: size, x: output.config.cropX)
                         : CGRect(x: 0, y: 0, width: prog.0, height: prog.1)
            let s = g.size.width / CGFloat(prog.0)
            let rect = CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s)
            ZStack(alignment: .topLeading) {
                if crop {
                    Path { p in
                        p.addRect(CGRect(origin: .zero, size: g.size))
                        p.addRect(rect)
                    }
                    .fill(Color.black.opacity(0.35), style: FillStyle(eoFill: true))
                }
                Rectangle().stroke(Color.orange.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                Text(output.config.name + " · " + output.config.aspect.rawValue)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.orange.opacity(0.9)).foregroundColor(.black)
                    .offset(x: rect.minX + 3, y: rect.minY + 3)
            }
        }
    }
}

extension OutputEditor {
    /// Streaming: picture size, frame rate and bitrate (with the platform's recommendation), the rest folded.
    @ViewBuilder var streamQualitySection: some View {
        let p = output.config.platform
        let dev = p.map { output.config.deviation(from: $0, program: engine.format) } ?? []
        let program = (engine.format.width, engine.format.height)
        Section(L("화질")) {
            if output.config.aspect == .original {
                Picker(L("해상도"), selection: $output.config.outHeight) {
                    Text(Lf("프로젝트와 같게 (%@p)", "\(engine.format.height)")).tag(0)
                    ForEach([1440, 1080, 720, 540].filter { $0 < engine.format.height }, id: \.self) { h in
                        Text("\(h)p").tag(h)
                    }
                }
            } else {
                let auto = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: 0)
                let options = output.config.aspect == .vertical ? [1280, 1920] : [720, 1080]
                Picker(L("해상도"), selection: $output.config.reframeHeight) {
                    Text(Lf("자동 (%@)", "\(auto.0)×\(auto.1)")).tag(0)
                    ForEach(options, id: \.self) { h in
                        let s = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: h)
                        Text(verbatim: "\(s.0)×\(s.1)").tag(h)
                    }
                }
                if output.config.fill == .crop {
                    let size = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: output.config.reframeHeight)
                    let up = ReframeGeometry.upscale(source: program, out: size)
                    Text(up > 1.01
                         ? Lf("프로그램 일부를 %@배 확대해 내보냅니다 (4K 프로그램이면 1080×1920도 확대 없이 나갑니다).", String(format: "%.2f", up))
                         : L("확대 없이 프로그램에서 잘라 냅니다."))
                        .font(.caption).foregroundColor(up > 1.3 ? .orange : .secondary)
                }
            }
            if let p, dev.contains(.size) {
                RecommendedNote(changed: true, recommended: p.aspect == .vertical ? "\(p.height * 9 / 16)×\(p.height)" : "\(p.height)p") {
                    output.config.outHeight = p.recommendedOutHeight(program: engine.format)
                    output.config.reframeHeight = p.recommendedReframeHeight(program: engine.format)
                    if output.config.aspect != p.aspect { output.config.aspect = p.aspect }
                }
            }
            if engine.format.fps >= 47.9 {
                Picker(L("프레임레이트"), selection: $output.config.fpsDivisor) {
                    Text(Lf("프로젝트와 같게 (%@)", CanvasFormat.rateLabel(engine.format.fps))).tag(1)
                    Text(Lf("절반 (%@)", CanvasFormat.rateLabel(engine.format.fps / 2))).tag(2)
                }
                if let p, dev.contains(.fps) {
                    RecommendedNote(changed: true, recommended: "\(p.fps) fps",
                                    higher: output.config.fpsDivisor < p.recommendedFPSDivisor(program: engine.format)) {
                        output.config.fpsDivisor = p.recommendedFPSDivisor(program: engine.format)
                    }
                }
            }
            NumberField(L("비디오 비트레이트"), value: $output.config.videoKbps, in: 500...100000, unit: "kbps")
            if let p, dev.contains(.videoKbps) {
                RecommendedNote(changed: true, recommended: "\(p.videoKbps) kbps", higher: output.config.videoKbps > p.videoKbps) {
                    output.config.videoKbps = p.videoKbps
                }
            }
            Picker(L("오디오 비트레이트 (AAC)"), selection: $output.config.audioKbps) {
                ForEach([96, 128, 160, 192, 256, 320], id: \.self) { Text("\($0) kbps").tag($0) }
            }
            if let p, dev.contains(.audioKbps) {
                RecommendedNote(changed: true, recommended: "\(p.audioKbps) kbps", higher: output.config.audioKbps > p.audioKbps) {
                    output.config.audioKbps = p.audioKbps
                }
            }
            DisclosureGroup(L("고급 (코덱 · CBR · 키프레임 · 하드웨어 인코더)")) {
                Picker(L("비디오 코덱"), selection: $output.config.videoCodec) {
                    Text("H.264").tag("h264")
                    Text("HEVC (H.265)").tag("hevc")
                }
                if output.config.videoCodec == "hevc", output.config.proto == .rtmp, let p, !p.hevc {
                    Label(Lf("%@ — RTMP로 HEVC를 받지 않을 수 있습니다. 연결이 안 되면 H.264로 바꾸세요.", p.name),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundColor(.orange)
                }
                Picker(L("비트레이트 방식"), selection: $output.config.cbr) {
                    Text("VBR").tag(false)
                    Text(L("CBR (고정)")).tag(true)
                }
                .pickerStyle(.segmented)
                DecimalField(L("키프레임 간격"), value: $output.config.keyintSeconds, in: 1...10, unit: L("초"), step: 1)
                Toggle(L("하드웨어 인코더 (VideoToolbox) 우선"), isOn: $output.config.hardwareEncoder)
            }
        }
        .disabled(output.running)
    }
}

/// Sum of what the stream outputs send (Settings › Streaming, under the list).
struct UploadTotal: View {
    @Environment(SwitcherEngine.self) var engine
    let outputs: [OutputChannel]

    var body: some View {
        // configs are per-output objects: refresh once a second instead of observing each
        TimelineView(.periodic(from: .now, by: 1)) { _ in content }
    }

    @ViewBuilder private var content: some View {
        let streams = outputs.filter { $0.config.kind == .stream }
        let kbps = streams.reduce(0) { $0 + $1.config.videoKbps + $1.config.audioKbps }
        let live = streams.filter(\.running).reduce(0) { $0 + $1.config.videoKbps + $1.config.audioKbps }
        if !streams.isEmpty {
            HStack {
                Image(systemName: "arrow.up.circle")
                Text(L("업로드 합계"))
                Spacer()
                Text(String(format: "%.1f Mbps", Double(kbps) / 1000)).monospacedDigit().fontWeight(.semibold)
            }
            .font(.caption)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .help(live > 0 ? Lf("지금 송출 중: %@ Mbps. 회선 업로드 속도는 이 합계의 1.5배 이상이 안전합니다.", String(format: "%.1f", Double(live) / 1000))
                           : L("모든 스트림 출력의 비디오 + 오디오 비트레이트 합계입니다. 회선 업로드 속도는 이 합계의 1.5배 이상이 안전합니다."))
        }
    }
}

// MARK: one-window stream layout

/// A titled box of the stream layout (looks like a grouped Form section).
struct StreamBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundColor(.secondary).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 7) { content }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
    }
}

/// The chosen platform in two lines: its recommendation, where the key is, its own guidance.
struct PlatformInfoLine: View {
    let platform: StreamPlatform

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(Lf("권장 %@ · AAC %@ kbps", platform.spec, "\(platform.audioKbps)"))
                if platform.rtmpsOnly { chip("RTMPS", "lock.fill") }
                if platform.hevc { chip("HEVC", nil) }
            }
            Label { Text(platform.keyHint).lineLimit(2).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "key.fill") }
                .foregroundColor(.secondary)
            if let d = platform.docs, let url = URL(string: d) {
                Link(destination: url) { Label(L("공식 권장 설정 보기"), systemImage: "arrow.up.right.square") }
            }
        }
        .font(.caption)
    }

    private func chip(_ t: String, _ icon: String?) -> some View {
        HStack(spacing: 2) { if let i = icon { Image(systemName: i) }; Text(t) }
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.18)))
    }
}

extension OutputEditor {
    /// Settings › Streaming in one window: source on top, destination and picture side by side, quality below;
    /// rarely used settings in popovers.
    private func deleteButton(_ label: some View) -> some View {
        Button(role: .destructive) { engine.removeOutput(output) } label: { label }
            .controlSize(.small).fixedSize()
    }

    var streamLayout: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = engine.delayNote(output) {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                TextField(L("이름"), text: $output.config.name).labelsHidden().frame(minWidth: 96, maxWidth: 130)
                // 3.0.0: the source name gets the room first ("Output 1 (Program)" was cut at the minimum width in EN)
                Picker(L("비디오 소스"), selection: sourceChoice) { sourceItems }.frame(maxWidth: 260).layoutPriority(1)
                Picker(L("오디오 버스"), selection: $output.config.audioBus) {
                    ForEach(AudioBus.all, id: \.self) { b in Text(b == "M" ? "Master" : "Bus \(b)").tag(b) }
                }
                .frame(maxWidth: 170).fixedSize()
                Button { routingMore.toggle() } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help(L("오버레이 · 믹스마이너스 · 이중 경로"))
                    .popover(isPresented: $routingMore, arrowEdge: .bottom) { routingPopover }
                Spacer(minLength: 0)
                // 3.0.0: icon only when the full label doesn't fit (EN at the minimum width)
                ViewThatFits(in: .horizontal) {
                    deleteButton(Label(L("이 출력 삭제"), systemImage: "trash"))
                    deleteButton(Label(L("이 출력 삭제"), systemImage: "trash").labelStyle(.iconOnly)).help(L("이 출력 삭제"))
                }
            }
            .disabled(output.running)
            HStack(alignment: .top, spacing: 12) {
                // equal halves: a long line on one side wraps instead of pushing the other out of the window
                StreamBox(title: L("대상")) { destination }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .disabled(output.running)
                StreamBox(title: L("출력 화면")) { ReframeSection(output: output, compact: true) }
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            StreamBox(title: L("화질")) { quality }
                .fixedSize(horizontal: false, vertical: true)
                .disabled(output.running)
            StreamBox(title: L("고급")) { streamAdvanced }
                .fixedSize(horizontal: false, vertical: true)
                .disabled(output.running)
            StreamBox(title: L("숨김 자막 (CC)")) {      // 3.0.2 (#143)
                ClosedCaptionSection(output: output, captions: engine.captions, feed: engine.closedCaptions, compact: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .textFieldStyle(.roundedBorder)
    }

    private var routingPopover: some View {
        Form {
            if showsProgram {
                LabeledContent(L("오버레이")) {
                    OverlayToggles(hidden: Binding(get: { output.config.source?.hiddenOverlays ?? 0 },
                                                   set: { output.config.source = $0 == 0 ? nil : .programWithout($0) }))
                }
            }
            Picker(L("믹스마이너스"), selection: $output.config.audioMinusInput) {
                Text(L("끔")).tag(UUID?.none)
                ForEach(engine.inputs, id: \.id) { i in
                    Text(String(format: L("Master, %@ 제외"), "\(engine.number(of: i)). \(i.name)")).tag(UUID?.some(i.id))
                }
            }
            if !output.isReframed {
                OrientationControls(orientation: $output.config.orientation)
            }
            backupSection
        }
        .formStyle(.grouped)
        .frame(width: 520, height: showsProgram ? 400 : 340)
    }

    @ViewBuilder private var destination: some View {
        HStack(spacing: 6) {
            Picker("", selection: $output.config.proto) {
                Text(StreamProtocol.rtmp.label).tag(StreamProtocol.rtmp)
                Text(StreamProtocol.srt.label).tag(StreamProtocol.srt)
                if output.config.proto == .custom { Text(StreamProtocol.custom.label).tag(StreamProtocol.custom) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 0)
            Menu(L("⋯ 고급")) {
                Button(StreamProtocol.custom.label) { output.config.proto = .custom }
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
        switch output.config.proto {
        case .rtmp:
            PlatformPicker(output: output)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text(L("서버 URL")).gridColumnAlignment(.trailing)
                    TextField("", text: $output.config.rtmpServer, prompt: Text(verbatim: "rtmp://… / rtmps://…")).labelsHidden()
                }
                GridRow {
                    Text(L("스트림 키"))
                    SecureField("", text: $output.config.streamKey).labelsHidden()
                }
                if !output.config.rtmpUsername.isEmpty || !output.config.rtmpPassword.isEmpty || output.config.platformID.isEmpty {
                    GridRow {
                        Text(L("로그인"))
                        // 3.0.0: one field per line, so "(optional)" is never cut in EN
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("", text: $output.config.rtmpUsername, prompt: Text(L("사용자 이름 (선택)"))).labelsHidden()
                            SecureField("", text: $output.config.rtmpPassword, prompt: Text(L("비밀번호 (선택)"))).labelsHidden()
                        }
                    }
                }
            }
            Toggle(L("TLS 인증서 확인 (RTMPS/HTTPS)"), isOn: $output.config.verifyTLS)
                .help(L("끄면 서버 인증서를 확인하지 않습니다. 자체 서명 서버처럼 마지막 수단일 때만 끄세요."))
            if let p = output.config.platform {
                if output.config.rtmpServer.trimmingCharacters(in: .whitespaces).isEmpty {
                    Label(p.server.isEmpty ? Lf("%@ 서버 주소는 계정·방송마다 다릅니다 — 대시보드에서 서버 URL을 복사해 넣으세요.", p.name)
                                           : L("서버 URL을 입력하세요."), systemImage: "info.circle")
                        .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
                PlatformInfoLine(platform: p)
            }
        case .srt:
            Picker(L("모드"), selection: $output.config.srtMode) {
                Text(L("콜러 (상대에게 접속)")).tag("caller")
                Text(L("리스너 (접속 대기)")).tag("listener")
            }
            if output.config.srtMode == "caller" {
                TextField(L("호스트"), text: $output.config.srtHost)
            }
            HStack(spacing: 12) {
                NumberField(L("포트"), value: $output.config.srtPort, in: 1...65535, width: 70)
                NumberField(L("지연 (latency)"), value: $output.config.srtLatencyMs, in: 20...8000, unit: "ms", width: 60)
            }
            SecureField(L("암호 (선택, 10자 이상)"), text: $output.config.srtPassphrase)
            if output.config.srtPassphraseBad { Text(L("SRT 암호는 10–79자여야 합니다")).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            TextField(L("Stream ID (선택)"), text: $output.config.srtStreamID)
        case .custom:
            TextField("URL", text: $output.config.customURL)
            Text(L("예: srt://host:port?mode=caller, rtmp://…, udp://239.0.0.1:5000?pkt_size=1316"))
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text(maskedURL)
            .font(.caption.monospaced()).foregroundColor(.secondary)
            .lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled)
    }

    @ViewBuilder private var quality: some View {
        let p = output.config.platform
        let dev = p.map { output.config.deviation(from: $0, program: engine.format) } ?? []
        let program = (engine.format.width, engine.format.height)
        let reframed = output.config.aspect != .original
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                head(L("해상도")); head(L("프레임레이트")); head(L("비디오 비트레이트")); head(L("오디오 비트레이트 (AAC)"))
            }
            GridRow {
                Group {
                    if reframed {
                        let auto = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: 0)
                        Picker("", selection: $output.config.reframeHeight) {
                            Text(Lf("자동 (%@)", "\(auto.0)×\(auto.1)")).tag(0)
                            ForEach(output.config.aspect == .vertical ? [1280, 1920] : [720, 1080], id: \.self) { h in
                                let sz = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: h)
                                Text(verbatim: "\(sz.0)×\(sz.1)").tag(h)
                            }
                        }
                    } else {
                        Picker("", selection: $output.config.outHeight) {
                            Text(Lf("원본 (%@)", "\(engine.format.height)p")).tag(0)
                            ForEach([1440, 1080, 720, 540].filter { $0 < engine.format.height }, id: \.self) { h in
                                Text(verbatim: "\(h)p").tag(h)
                            }
                        }
                    }
                }
                .labelsHidden().frame(minWidth: 0, maxWidth: .infinity)
                if engine.format.fps >= 47.9 {
                    Picker("", selection: $output.config.fpsDivisor) {
                        Text(Lf("원본 (%@)", CanvasFormat.rateLabel(engine.format.fps))).tag(1)
                        Text(Lf("절반 (%@)", CanvasFormat.rateLabel(engine.format.fps / 2))).tag(2)
                    }
                    .labelsHidden()
                } else {
                    Text(CanvasFormat.rateLabel(engine.format.fps) + " fps").foregroundColor(.secondary)
                }
                NumberField("", value: $output.config.videoKbps, in: 500...100000, unit: "kbps", width: 70)
                Picker("", selection: $output.config.audioKbps) {
                    ForEach([96, 128, 160, 192, 256, 320], id: \.self) { Text(verbatim: "\($0) kbps").tag($0) }
                }
                .labelsHidden()
            }
            GridRow {
                Group {
                    if let p, dev.contains(.size) {
                        RecommendedNote(changed: true, recommended: p.aspect == .vertical ? "\(p.height * 9 / 16)×\(p.height)" : "\(p.height)p",
                                        compact: true) {
                            output.config.outHeight = p.recommendedOutHeight(program: engine.format)
                            output.config.reframeHeight = p.recommendedReframeHeight(program: engine.format)
                        }
                    } else { Color.clear.frame(height: 1) }
                }
                Group {
                    if let p, dev.contains(.fps) {
                        RecommendedNote(changed: true, recommended: "\(p.fps) fps",
                                        higher: output.config.fpsDivisor < p.recommendedFPSDivisor(program: engine.format), compact: true) {
                            output.config.fpsDivisor = p.recommendedFPSDivisor(program: engine.format)
                        }
                    } else { Color.clear.frame(height: 1) }
                }
                Group {
                    if let p, dev.contains(.videoKbps) {
                        RecommendedNote(changed: true, recommended: "\(p.videoKbps)", higher: output.config.videoKbps > p.videoKbps, compact: true) {
                            output.config.videoKbps = p.videoKbps
                        }
                    } else { Color.clear.frame(height: 1) }
                }
                Group {
                    if let p, dev.contains(.audioKbps) {
                        RecommendedNote(changed: true, recommended: "\(p.audioKbps)", higher: output.config.audioKbps > p.audioKbps, compact: true) {
                            output.config.audioKbps = p.audioKbps
                        }
                    } else { Color.clear.frame(height: 1) }
                }
            }
        }
        HStack(spacing: 10) {
            if reframed && output.config.fill == .crop {
                let size = ReframeGeometry.size(aspect: output.config.aspect, program: program, height: output.config.reframeHeight)
                let up = ReframeGeometry.upscale(source: program, out: size)
                Text(up > 1.01 ? Lf("프로그램 일부를 %@배 확대해 내보냅니다.", String(format: "%.2f", up))
                               : L("확대 없이 프로그램에서 잘라 냅니다."))
                    .font(.caption).foregroundColor(up > 1.3 ? .orange : .secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func head(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary).lineLimit(1)
    }

    /// Codec, rate control, keyframes, encoder and delay — shown under 화질 (one window, nothing folded).
    @ViewBuilder var streamAdvanced: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                head(L("비디오 코덱")); head(L("비트레이트 방식")); head(L("키프레임 간격")); head(L("방송 딜레이"))
            }
            GridRow {
                Picker("", selection: $output.config.videoCodec) {
                    Text(verbatim: "H.264").tag("h264")
                    Text(verbatim: "HEVC (H.265)").tag("hevc")
                }
                .labelsHidden()
                Picker("", selection: $output.config.cbr) {
                    Text(verbatim: "VBR").tag(false)
                    Text(L("CBR (고정)")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                DecimalField("", value: $output.config.keyintSeconds, in: 1...10, unit: L("초"), step: 1)
                Picker("", selection: $output.config.delaySeconds) {
                    Text(L("끔 (실시간)")).tag(0)
                    ForEach(OutputEditor.delayChoices(including: output.config.delaySeconds), id: \.self) { s in
                        Text(OutputEditor.delayLabel(s)).tag(s)
                    }
                }
                .labelsHidden()
            }
        }
        HStack(spacing: 10) {
            Toggle(L("하드웨어 인코더 (VideoToolbox) 우선"), isOn: $output.config.hardwareEncoder)
            Spacer(minLength: 0)
            if output.config.delaySeconds > 0 {
                Picker(L("딜레이 보관 위치"), selection: $output.config.delayStorage) {
                    Text(L("자동 (1분 이하 메모리, 그 이상 디스크)")).tag("auto")
                    Text(L("메모리")).tag("memory")
                    Text(L("디스크 (SSD)")).tag("disk")
                }
                .fixedSize()
            }
        }
        if output.config.videoCodec == "hevc", output.config.proto == .rtmp, let p = output.config.platform, !p.hevc {
            Label(Lf("%@ — RTMP로 HEVC를 받지 않을 수 있습니다. 연결이 안 되면 H.264로 바꾸세요.", p.name),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundColor(.orange).lineLimit(2)
        }
        if output.config.delaySeconds > 0 {
            Text(output.config.delaySummary(format: engine.format))
                .font(.caption).monospacedDigit()
                .foregroundColor(output.config.delaySummary(format: engine.format).hasSuffix(L("공간 부족!")) ? .orange : .secondary)
        }
    }
}

/// 2.8.9 NDI / DeckLink: own output format (size, p/i, frame rate) or the program's. Frames are only dropped
/// (output rate ≤ program rate) and scaled on the GPU; "Same as program" leaves the output path untouched.
struct OutputFormatSection: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var output: OutputChannel

    struct Mode: Hashable { let width, height, num, den: Int; let interlaced: Bool }

    /// Asked once per device and session (the card's modes don't change; the view reads them many times per draw).
    nonisolated(unsafe) private static var modeCache: [Int: [Mode]] = [:]
    static func deckLinkModes(_ device: Int) -> [Mode] {
        if let m = modeCache[device] { return m }
        let m = queryModes(device)
        modeCache[device] = m
        return m
    }
    private static func queryModes(_ device: Int) -> [Mode] {
        var buf = [CChar](repeating: 0, count: 16384)
        guard mc_decklink_out_modes(Int32(device), &buf, Int32(buf.count)) > 0 else { return [] }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        return String(cString: buf).split(whereSeparator: \.isNewline).compactMap { l in
            let v = l.split(separator: " ").compactMap { Int($0) }
            guard v.count == 5, v[3] > 0, v[1] != 486 else { return nil }   // NTSC 486-line SDI: not offered
            let g = max(1, gcd(v[2], v[3]))
            return Mode(width: v[0], height: v[1], num: v[2] / g, den: v[3] / g, interlaced: v[4] != 0)
        }
    }
    static let ndiSizes: [(Int, Int)] = [(3840, 2160), (2560, 1440), (1920, 1080), (1280, 720), (720, 576), (720, 480)]

    private var modes: [Mode] { output.config.kind == .decklink ? Self.deckLinkModes(output.config.deckLinkIndex) : [] }
    private var c: OutputConfig { output.config }
    private var program: VideoFormat { engine.format }
    private var rateNum: Int { c.fmtNum > 0 ? c.fmtNum : program.fpsNum }
    private var rateDen: Int { c.fmtNum > 0 ? c.fmtDen : program.fpsDen }

    private func sizeName(_ w: Int, _ h: Int) -> String {
        switch (w, h) {
        case (720, 576): return "720×576 (PAL SD)"
        case (720, 480): return "720×480 (NTSC SD)"
        default: return CanvasFormat.size(width: w, height: h).map { "\($0.name) · \(w)×\(h)" } ?? "\(w)×\(h)"
        }
    }
    private var sizes: [(Int, Int)] {
        let m = modes
        if m.isEmpty { return Self.ndiSizes }
        var seen = Set<Int>(), out: [(Int, Int)] = []
        for x in m.sorted(by: { $0.width * $0.height > $1.width * $1.height }) where seen.insert(x.width * 100_000 + x.height).inserted {
            out.append((x.width, x.height))
        }
        return out
    }
    private func rateAllowed(_ r: CanvasFormat.Rate, interlaced: Bool) -> Bool {
        guard Double(r.num) / Double(r.den) <= program.fps + 0.001 else { return false }
        if interlaced && !CanvasFormat.interlaceAllowed(width: c.fmtWidth, height: c.fmtHeight, num: r.num, den: r.den) { return false }
        let m = modes
        return m.isEmpty || m.contains { $0.width == c.fmtWidth && $0.height == c.fmtHeight && $0.interlaced == interlaced
            && $0.num * r.den == r.num * $0.den }
    }
    private func fixRate() {   // keep a rate the chosen size / scan offers
        let cur = CanvasFormat.Rate(name: "", num: rateNum, den: rateDen)
        if rateAllowed(cur, interlaced: c.fmtInterlaced) { return }
        if let r = CanvasFormat.rates.reversed().first(where: { rateAllowed($0, interlaced: c.fmtInterlaced) }) {
            output.config.fmtNum = r.num; output.config.fmtDen = r.den
        } else if c.fmtInterlaced {
            output.config.fmtInterlaced = false; fixRate()
        }
    }

    var body: some View {
        Section(L("출력 포맷")) {
            Picker(L("출력 포맷"), selection: Binding<Bool>(get: { c.customFormat }, set: { on in
                if on && !c.customFormat {
                    output.config.fmtWidth = program.width; output.config.fmtHeight = program.height
                    output.config.fmtNum = program.fpsNum; output.config.fmtDen = program.fpsDen
                    output.config.fmtInterlaced = engine.scanInterlaced && c.kind != .omt
                    if !sizes.contains(where: { $0 == (program.width, program.height) }), let s = sizes.first(where: { $0.1 <= program.height }) ?? sizes.first {
                        output.config.fmtWidth = s.0; output.config.fmtHeight = s.1   // a size this output can send
                    }
                }
                output.config.customFormat = on
                if on { fixRate() }
            })) {
                Text(Lf("프로그램과 같게 (%@)", engine.formatLabel)).tag(false)
                Text(L("직접 지정")).tag(true)
            }
            if c.customFormat {
                Picker(L("해상도"), selection: Binding<Int>(get: { c.fmtWidth * 100_000 + c.fmtHeight }, set: { v in
                    output.config.fmtWidth = v / 100_000; output.config.fmtHeight = v % 100_000; fixRate()
                })) {
                    ForEach(Array(sizes.enumerated()), id: \.offset) { _, s in Text(sizeName(s.0, s.1)).tag(s.0 * 100_000 + s.1) }
                }
                if c.kind != .omt {      // OMT goes out progressive
                    let iOK = CanvasFormat.rates.contains { rateAllowed($0, interlaced: true) }
                    Picker(L("주사 방식"), selection: Binding<Bool>(get: { c.fmtInterlaced }, set: { v in
                        output.config.fmtInterlaced = v; fixRate()
                    })) {
                        Text("p").tag(false)
                        Text("i").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!iOK && !c.fmtInterlaced)
                }
                Picker(L("프레임레이트"), selection: Binding<String>(get: { "\(rateNum)/\(rateDen)" }, set: { v in
                    let p = v.split(separator: "/").compactMap { Int($0) }
                    if p.count == 2 { output.config.fmtNum = p[0]; output.config.fmtDen = p[1] }
                })) {
                    ForEach(CanvasFormat.rates.filter { rateAllowed($0, interlaced: c.fmtInterlaced) }, id: \.self) { r in
                        Text(CanvasPicker.rateMenuName(r)).tag("\(r.num)/\(r.den)")
                    }
                }
                resultLine
            }
        }
    }

    @ViewBuilder private var resultLine: some View {
        let inter = c.fmtInterlaced && CanvasFormat.interlaceAllowed(width: c.fmtWidth, height: c.fmtHeight, num: rateNum, den: rateDen)
        let name = CanvasFormat.name(width: c.fmtWidth, height: c.fmtHeight, num: rateNum, den: rateDen, interlaced: inter)
        let kind = CanvasFormat.conversion(programNum: program.fpsNum, programDen: program.fpsDen, num: rateNum, den: rateDen)
        let note: String = {
            switch kind {
            case .same: return name == engine.formatLabel ? L("변환 없음") : L("프레임 손실 없음")
            case .clean: return L("정수 비율 · 깔끔한 프레임 드롭")
            case .mixedFamily, .judder: return L("프레임 드롭 · 저더 주의")
            }
        }()
        Text(name == engine.formatLabel ? name + " · " + note : name + " · " + Lf("프로그램 %@에서 변환", engine.formatLabel) + " · " + note)
            .font(.caption.monospacedDigit())
        if kind == .judder {
            Label(L("정수 비율이 아니어서 움직임이 고르지 않을 수 있습니다(저더)."), systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundColor(.yellow)
        } else if kind == .mixedFamily {
            Label(L("NTSC(÷1.001) 레이트와 정수 레이트 사이 변환: 주기적으로 프레임이 빠져 움직임이 끊길 수 있습니다(저더)."),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundColor(.yellow)
        }
        Text(L("인터레이스에서 프레임레이트는 필드 레이트입니다(1080i50 = 초당 25프레임). 프로그램보다 높은 레이트는 고를 수 없습니다. 크기 변환은 GPU에서 하고, 소리는 그대로 따라갑니다."))
            .font(.caption).foregroundColor(.secondary)
    }
}
