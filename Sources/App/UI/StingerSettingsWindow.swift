import SwiftUI

/// Which Stinger tab the settings window shows (main-window tiles and the API open it on a tab).
@MainActor
final class StingerSettingsModel: ObservableObject {
    static let shared = StingerSettingsModel()
    /// The chosen Stinger: the main window's picker and STINGER button, and the tab this window opens on.
    @Published var tab = max(1, min(SwitcherEngine.stingerCount, UserDefaults.standard.integer(forKey: "stingerSelected").nonZero ?? 1)) {
        didSet { UserDefaults.standard.set(tab, forKey: "stingerSelected") }
    }

    func open(tab: Int, openWindow: OpenWindowAction) {
        self.tab = max(1, min(SwitcherEngine.stingerCount, tab))
        openWindow(id: "stingers")
    }
}

/// 2.9.4 v2: Stinger settings window — tabs 1–4: name, media (codec, alpha), length, filmstrip with the cut point,
/// automatic cut point, sound and level, program −10 dB, shortcut / API, play in Preview.
struct StingerSettingsWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismissWindow) private var dismissWindow
    @ObservedObject private var model = StingerSettingsModel.shared
    @ViewState private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            tabs
            StingerSlotEditor(slot: model.tab, note: $note).id(model.tab)
            HStack {
                Button(L("미리보기에서 재생 (방송 안 나감)")) {
                    note = engine.previewStinger(model.tab) ?? L("Preview에서 재생 중")
                }
                .disabled(engine.stingers[model.tab - 1].inputID == nil)
                .buttonStyle(HardwareKey(lit: BC.ok))
                if !note.isEmpty { Text(note).font(.caption).foregroundColor(.secondary) }
                Spacer()
                Button(L("닫기")) { dismissWindow(id: "stingers") }.keyboardShortcut(.cancelAction).buttonStyle(HardwareKey())
            }
        }
        .padding(16)
        .fittedToolWindow(width: 680, minWidth: 620)
        .toolWindow("stingers")
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(1...SwitcherEngine.stingerCount, id: \.self) { n in
                let cfg = engine.stingers[n - 1]
                let empty = cfg.inputID == nil
                let sel = model.tab == n
                Button { model.tab = n; note = "" } label: {
                    VStack(spacing: 1) {
                        Text("Stinger \(n)").font(.system(size: 12, weight: .bold))
                        Text(empty ? L("비어 있음") : (cfg.name.isEmpty ? (engine.input(withID: cfg.inputID)?.name ?? "") : cfg.name))
                            .font(.system(size: 9)).lineLimit(2).truncationMode(.middle)   // 2.9.6: two lines (U7)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 3)
                    }
                    .foregroundColor(sel ? .black : (empty ? .secondary : BC.keyText))
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(ZStack {
                        (sel ? BC.amber : BC.key)
                        LinearGradient(colors: [Color.white.opacity(sel ? 0.25 : 0.10), .clear], startPoint: .top, endPoint: .center)
                    })
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.6)))
                    .overlay(empty && !sel ? RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.6),
                                                                                         style: StrokeStyle(lineWidth: 1, dash: [3, 3])) : nil)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct StingerSlotEditor: View {
    @Environment(SwitcherEngine.self) var engine
    let slot: Int
    @Binding var note: String
    @ViewState private var infos: [String: StingerAnalysis.Info] = [:]
    @ViewState private var result: StingerAnalysis.Result?
    @ViewState private var analyzedPath = ""
    @ViewState private var busy = false
    @ViewState private var pendingApply = false
    @ViewState private var badge = ""

    private var i: Int { slot - 1 }
    private var media: [InputSource] { engine.inputs.filter { $0.kind == .media } }
    private var path: String { engine.input(withID: engine.stingers[i].inputID)?.config.url ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sec("Stinger \(slot)") {
                TextField(L("이름"), text: Bindable(engine).stingers[i].name, prompt: Text(L("비우면 미디어 이름")))
                Picker(L("미디어 입력"), selection: Bindable(engine).stingers[i].inputID) {
                    Text(L("없음")).tag(UUID?.none)
                    ForEach(media) { m in
                        Text(itemLabel(m)).tag(UUID?.some(m.id))
                    }
                }
                if let info = infos[path] {
                    LabeledContent(L("길이"), value: Lf("%@초 · %@프레임", String(format: "%.2f", info.duration), "\(info.frames)"))
                }
            }
            sec(L("컷 지점")) {
                if let r = result, analyzedPath == path { filmstrip(r) }
                let dur = result.map { $0.info.duration } ?? infos[path]?.duration ?? 10
                // the full width of the filmstrip, so the knob sits under the marker
                Slider(value: Binding(get: { Double(engine.stingers[i].cutPointMs) / 1000 },
                                      set: { engine.stingers[i].cutPointMs = Int(($0 * 1000).rounded()); badge = "" }),
                       in: 0...max(0.1, dur))
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                HStack {
                    NumberField("", value: Binding(get: { engine.stingers[i].cutPointMs },
                                                          set: { engine.stingers[i].cutPointMs = $0; badge = "" }),
                                in: 0...600_000, unit: "ms")
                    Button(busy ? L("분석 중…") : L("자동으로 찾기")) { analyze(apply: true) }
                        .disabled(path.isEmpty)
                    if !badge.isEmpty {
                        Text(badge).font(BC.mono(11, .bold)).foregroundColor(.black).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(BC.ok))
                    }
                }
                if let r = result, analyzedPath == path, !r.hasAlpha {
                    Text(L("투명 부분 없음, 컷 지점을 직접 정하세요")).font(.caption).foregroundColor(.orange)
                }
            }
            sec(L("소리")) {
                Toggle(L("Stinger 소리 내보내기"), isOn: Bindable(engine).stingers[i].audio)
                HStack {
                    Text(L("음량"))
                    Slider(value: Bindable(engine).stingers[i].levelDB, in: -40...0, step: 1)
                        .disabled(!engine.stingers[i].audio)
                    Text(String(format: "%.0f dB", engine.stingers[i].levelDB)).font(.callout.monospacedDigit()).frame(width: 56, alignment: .trailing)
                }
                Toggle(L("Stinger 동안 프로그램 소리 −10 dB 줄이기"), isOn: Bindable(engine).stingers[i].duckProgram)
                Text(L("음량과 −10 dB는 오디오 자동(AFV) 채널에 적용됩니다. 항상 켜진 마이크 등은 그대로입니다."))
                    .font(.caption).foregroundColor(.secondary)
                if let s = engine.input(withID: engine.stingers[i].inputID), !s.audioFollowsVideo, engine.stingers[i].audio {
                    Text(L("이 미디어 입력은 오디오 자동(AFV)이 꺼져 있어 음량 설정이 적용되지 않습니다."))
                        .font(.caption).foregroundColor(.orange)
                }
            }
            sec(L("단축키 / API")) {
                LabeledContent(L("단축키")) { Text("⌃⌥\(slot)").font(BC.mono(12, .bold)) }
                LabeledContent("API", value: "Stinger\(slot) · SetStinger\(slot)")
                LabeledContent(L("런다운 동작"), value: "Stinger\(slot)")
            }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear { loadInfos(); analyze(apply: false) }
        .onChange(of: path) { _, _ in result = nil; badge = ""; analyze(apply: false) }
    }

    /// One group of settings on a dark panel (the window scrolls as a whole; no inner Form scrolling).
    private func sec<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(0.5).foregroundColor(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bcPanel()
    }

    private func itemLabel(_ m: InputSource) -> String {
        let base = "\(engine.number(of: m)). \(m.name)"
        guard let info = infos[m.config.url] else { return base }
        return base + " — " + info.codec + " · " + (info.alphaCodec ? L("알파 있음") : L("알파 없음"))
    }

    private func loadInfos() {
        for m in media where infos[m.config.url] == nil && !m.config.url.isEmpty {
            let p = m.config.url
            Task.detached(priority: .utility) {
                let info = await StingerAnalysis.info(path: p)
                await MainActor.run { if let info { infos[p] = info } }
            }
        }
    }

    private func filmstrip(_ r: StingerAnalysis.Result) -> some View {
        let cutS = Double(engine.stingers[i].cutPointMs) / 1000
        return GeometryReader { geo in
            let w = geo.size.width
            let cell = w / CGFloat(max(1, r.frames.count))
            ZStack(alignment: .topLeading) {
                HStack(spacing: 1) {
                    ForEach(Array(r.frames.enumerated()), id: \.offset) { _, f in
                        VStack(spacing: 1) {
                            Image(decorative: f.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: max(1, cell - 1), height: 40).clipped()
                                .background(Checker())
                            Text(r.hasAlpha ? "\(Int((f.coverage * 100).rounded()))%" : "")
                                .font(.system(size: 8).monospacedDigit()).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { engine.stingers[i].cutPointMs = Int((f.time * 1000).rounded()); badge = "" }
                    }
                }
                Rectangle().fill(Color.yellow).frame(width: 2, height: 46)
                    .offset(x: CGFloat(min(1, max(0, cutS / max(0.01, r.info.duration)))) * w - 1, y: -3)
                // time scale under the strip: start, middle, end
                HStack {
                    Text("0").font(.system(size: 8))
                    Spacer()
                    Text(String(format: "%.1fs", r.info.duration / 2)).font(.system(size: 8))
                    Spacer()
                    Text(String(format: "%.1fs", r.info.duration)).font(.system(size: 8))
                }
                .foregroundColor(.secondary)
                .offset(y: 56)
            }
        }
        .frame(height: 68)
        .padding(.vertical, 4)
    }

    private func analyze(apply: Bool) {
        let p = path
        guard !p.isEmpty else { return }
        if busy { if apply { pendingApply = true }; return }
        if !apply, analyzedPath == p, result != nil { return }
        busy = true
        Task.detached(priority: .utility) {
            let r = await StingerAnalysis.analyze(path: p)
            await MainActor.run {
                busy = false
                result = r; analyzedPath = p
                if let r { infos[p] = r.info }
                let doApply = apply || pendingApply
                pendingApply = false
                if path != p { analyze(apply: doApply); return }       // the media changed meanwhile
                guard doApply else { return }
                if let r, let b = r.best {
                    engine.stingers[i].cutPointMs = Int((b.time * 1000).rounded())
                    badge = Lf("%@초 · 가림 %@%%", String(format: "%.2f", b.time), "\(Int((b.coverage * 100).rounded()))")
                } else {
                    badge = ""
                    note = r == nil ? L("파일을 읽을 수 없음") : L("투명 부분 없음, 컷 지점을 직접 정하세요")
                }
            }
        }
    }
}

struct Checker: View {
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

private extension Int { var nonZero: Int? { self == 0 ? nil : self } }
