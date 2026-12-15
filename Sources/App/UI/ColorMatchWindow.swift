import AppKit
import os
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// 2.9.4 v2: camera colour match state (the window and the ColorMatchTest hook share it).
@MainActor
final class ColorMatchModel: ObservableObject {
    static let shared = ColorMatchModel()

    struct TargetResult {
        var grade: ColorMatch.Grade
        var before: (avg: Float, max: Float)
        var after: (avg: Float, max: Float)
        var area: CGRect?
        /// 2.9.5: white balance and gain only, at reduced strength (the full fit was uncertain or a check said so)
        var safe = false
        var warnings: [String] = []
        /// why the safe fit was used: the scenes differ (scene mode) or the fit was uncertain (chart / face)
        var safeText: String { sceneSafe ? L("장면이 달라 화이트밸런스와 게인만 맞췄습니다") : L("결과가 불확실해 화이트밸런스와 게인만 맞췄습니다") }
        var sceneSafe = true
        /// ΔE average under about 3 before: the cameras already match
        var alreadyClose: Bool { before.avg < 3 }
    }

    @Published var referenceID: UUID? { didSet { if referenceID != oldValue { clearResults() } } }
    @Published var targets: [UUID] = [] { didSet { if targets != oldValue { clearResults(keepFor: targets) } } }
    @Published var area = ColorMatch.Area.scene { didSet { if area != oldValue { clearResults() } } }
    @Published var matchBrightness = true { didSet { if matchBrightness != oldValue { clearResults() } } }
    @Published var previewFirst = true
    @Published var saveCube = false
    @Published var selected: UUID?
    @Published private(set) var results: [UUID: TargetResult] = [:]
    @Published private(set) var problems: [UUID: String] = [:]
    @Published private(set) var refArea: CGRect?
    @Published private(set) var measuring = false
    @Published var note = ""
    @Published private(set) var undo: [UUID: ColorMatch.Grade] = [:]
    // scopes under the pictures (v3): reference | target before (grey) + after (colour)
    enum ScopeMode: String, CaseIterable { case parade, vector, wave }
    @Published var scopeMode = ScopeMode.parade
    @Published private(set) var refScope: CGImage?
    @Published private(set) var beforeScope: CGImage?
    @Published private(set) var afterScope: CGImage?

    weak var engine: SwitcherEngine?
    /// Looks the Metal previews draw with (read on the monitor display thread; set on main at 10 Hz).
    let refLook = LookBox(), beforeLook = LookBox(), afterLook = LookBox()
    private var timer: Timer?
    private var viewers = 0
    private var rendering = false
    private var lastChartLook = 0.0
    private let queue = DispatchQueue(label: "HongMix.colormatch", qos: .utility)
    // as encoded, like the renderer's colour stage (no colour management in between)
    private static let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    nonisolated(unsafe) private static var cubes: [(VideoAdjust, Data)] = []    // only touched on `queue`

    private var generation = 0

    private func clearResults(keepFor: [UUID]? = nil) {
        generation += 1
        measuring = false
        if let keep = keepFor { results = results.filter { keep.contains($0.key) }; problems = problems.filter { keep.contains($0.key) } }
        else { results = [:]; problems = [:]; refArea = nil }
        if let s = selected, !targets.contains(s) { selected = targets.first }
        if selected == nil { selected = targets.first }
    }

    // MARK: live pictures (5 a second while the window is open)

    func startLive(_ e: SwitcherEngine) {
        engine = e
        viewers += 1
        guard timer == nil else { return }
        // 10 a second; the work runs on a utility queue, never the render thread
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickLive() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tickLive()
    }

    func stopLive() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate(); timer = nil
        // "changes go live directly" (default): nothing else releases these, so a closed window leaves no waiting look
        if let e = engine, e.changesDirectLive {
            for id in targets { if let i = e.input(withID: id), i.hasHeld { ColorMatchApply.dropWaiting(i) } }
        }
    }

    private func tickLive() {
        guard !rendering, let e = engine else { return }
        // nothing while the window is hidden behind others / minimized / on another Space
        let mine = NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix("colormatch") ?? false }
        if !mine.isEmpty && !mine.contains(where: { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }) { return }
        let ref = referenceID.flatMap { e.input(withID: $0) }
        let tgt = (selected ?? targets.first).flatMap { e.input(withID: $0) }
        let refPB = ref?.currentFrame(), tgtPB = tgt?.currentFrame()
        let refA = ref.map { $0.heldAdjust ?? $0.adjust } ?? VideoAdjust()   // the reference as it is on air
        let nowA = tgt?.adjust ?? VideoAdjust()                              // the target's look the match builds on
        let newA = tgt.flatMap { t in results[t.id].map { $0.grade.applied(to: t.adjust) } }
        refLook.set(ref == nil ? nil : refA); beforeLook.set(tgt == nil ? nil : nowA); afterLook.set(tgt == nil ? nil : (newA ?? nowA))
        let lookChart = area == .chart && results.isEmpty && CACurrentMediaTime() - lastChartLook > 1
        if lookChart { lastChartLook = CACurrentMediaTime() }
        rendering = true
        let mode = scopeMode
        queue.async {
            let r = refPB.flatMap { Self.graded($0, refA, mode, slot: 0) }
            let b = tgtPB.flatMap { Self.graded($0, nowA, mode, slot: 1) }
            let a = newA == nil ? b : tgtPB.flatMap { Self.graded($0, newA!, mode, slot: 2) }
            let chart = lookChart ? refPB.flatMap { ColorMatch.findChart($0) } : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.rendering = false
                    _ = (r?.0, b?.0, a?.0)    // pictures: drawn by Metal previews, not these images
                    self.refScope = r?.1; self.beforeScope = b?.1; self.afterScope = a?.1
                    if lookChart { self.refArea = chart }
                }
            }
        }
    }

    /// The picture through the colour stage and its scope (the Scopes window's analyser, on a 480-wide copy).
    nonisolated(unsafe) private static var scopeBuffers: [Int: CVPixelBuffer] = [:]     // one per picture, only on `queue`

    nonisolated private static func graded(_ pb: CVPixelBuffer, _ a: VideoAdjust, _ mode: ScopeMode, slot: Int) -> (CGImage?, CGImage?)? {
        guard let img = image(pb, a) else { return nil }
        var scope: CGImage?
        let w = img.width, h = img.height
        var out = scopeBuffers[slot]
        if out.map({ CVPixelBufferGetWidth($0) != w || CVPixelBufferGetHeight($0) != h }) ?? true {
            out = nil
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &out)
            scopeBuffers[slot] = out
        }
        if let out {
            // the CGImage (sRGB-tagged, values as encoded) drawn back without conversion
            ci.render(CIImage(cgImage: img), to: out, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: nil)
            if let r = ScopeAnalyzer.analyze(out, gain: 1.5) {
                switch mode {
                case .parade: scope = r.parade
                case .vector: scope = r.vector
                case .wave: scope = r.wave
                }
            }
        }
        return (img, scope)
    }

    /// The picture through the input's colour stage (a 33³ cube of ColorMatch.correct, cached per look).
    nonisolated private static func image(_ pb: CVPixelBuffer, _ a: VideoAdjust) -> CGImage? {
        var img = CIImage(cvPixelBuffer: pb)
        let s = 480 / max(1, img.extent.width)
        img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let data: Data
        if let hit = cubes.first(where: { $0.0 == a }) { data = hit.1 } else {
            data = ColorMatch.cubeData(a)
            cubes.append((a, data))
            if cubes.count > 6 { cubes.removeFirst() }
        }
        img = img.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 33, "inputCubeData": data])
        return ci.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: measure

    /// Frames taken for one analysis: about one second (flicker shows, noise averages out). Each frame is cut to a
    /// small grid on the colour match queue at once, so no camera buffer is held (no pool pressure on the inputs).
    private static let captureFrames = 6, captureGap = 0.18
    /// Frames are cut to grids here, apart from the live scopes on `queue` (a camera buffer is held for one grid only).
    private static let grabQueue = DispatchQueue(label: "HongMix.colormatch.grab", qos: .userInitiated)

    /// Queue-only state of one analysis.
    private final class Capture: @unchecked Sendable {
        /// inputs with a frame still waiting on the queue: the next grab of that input is skipped (one buffer
        /// per input at most, so the inputs' pools never run short)
        let inFlight = OSAllocatedUnfairLock(initialState: Set<UUID>())
        var grids: [UUID: [[Float]]] = [:]
        var located: [UUID: Result<ColorMatch.Located, ColorMatch.Failure>] = [:]
    }

    func measure() {
        guard let e = engine ?? ColorMatchModel.shared.engine else { return }
        guard let rid = referenceID, let ref = e.input(withID: rid), ref.currentFrame() != nil else {
            note = L("기준 카메라의 화면이 없습니다"); return
        }
        let area = self.area, bright = matchBrightness
        let refA = ref.heldAdjust ?? ref.adjust
        let tids = targets.filter { $0 != rid }
        let nows = Dictionary(uniqueKeysWithValues: tids.compactMap { id in e.input(withID: id).map { (id, $0.adjust) } })
        let ids = [rid] + tids
        generation += 1
        let gen = generation
        measuring = true
        note = L("측정 중…")
        let cap = Capture()
        func grab(_ k: Int) {
            guard gen == generation else { return }
            guard let e = engine else { measuring = false; note = ""; return }
            for id in ids {
                guard cap.inFlight.withLock({ $0.insert(id).inserted }), let pb = e.input(withID: id)?.currentFrame() else {
                    continue   // the previous frame of this input is still being read: skip this one
                }
                Self.grabQueue.async {
                    let g = ColorMatch.grid(pb)
                    let at = k == 0 ? ColorMatch.locate(pb, area: area) : nil
                    cap.inFlight.withLock { _ = $0.remove(id) }   // the buffer is let go here
                    self.queue.async {
                        if let at { cap.located[id] = at }
                        if let g { cap.grids[id, default: []].append(g) }
                    }
                }
            }
            if k + 1 < Self.captureFrames {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.captureGap) { MainActor.assumeIsolated { grab(k + 1) } }
            } else {
                // after the grab queue has emptied, then on the analysis queue (after the last grid is stored)
                Self.grabQueue.async { self.queue.async { self.analyse(cap, rid: rid, tids: tids, refA: refA, nows: nows, area: area, bright: bright, gen: gen) } }
            }
        }
        grab(0)
    }

    nonisolated private func analyse(_ cap: Capture, rid: UUID, tids: [UUID], refA: VideoAdjust, nows: [UUID: VideoAdjust],
                                     area: ColorMatch.Area, bright: Bool, gen: Int) {
        func measured(_ id: UUID) -> Result<ColorMatch.Measurement, ColorMatch.Failure> {
            guard let l = cap.located[id], let g = cap.grids[id], !g.isEmpty else { return .failure(.noPicture) }
            switch l {
            case .failure(let f): return .failure(f)
            case .success(let at): return ColorMatch.measure(grids: g, at: at, area: area)
            }
        }
        var res: [UUID: TargetResult] = [:], probs: [UUID: String] = [:]
        var refArea: CGRect?
        var refProblem: String?
        switch measured(rid) {
        case .failure(let f): refProblem = Self.text(f, reference: true)
        case .success(let m):
            refArea = m.area
            for id in tids {
                guard let now = nows[id] else { continue }
                switch measured(id) {
                case .failure(let f): probs[id] = Self.text(f, reference: false)
                case .success(let t):
                    let v = ColorCheck.check(reference: m.stats, target: t.stats, sceneMode: area == .scene)
                    var warnings = v.warnings.map(Self.text)
                    if m.angled { warnings.append(L("기준") + ": " + L("차트가 기울어져 있습니다 — 카메라와 마주 보게 놓으세요")) }
                    if t.angled { warnings.append(L("대상") + ": " + L("차트가 기울어져 있습니다 — 카메라와 마주 보게 놓으세요")) }
                    if v.noFit {   // log footage: say so (and keep the other findings) instead of fitting
                        let logText = v.warnings.first { if case .log = $0 { return true }; return false }.map(Self.text)
                        probs[id] = ([logText ?? L("측정할 수 없음")] + warnings.filter { $0 != logText }).joined(separator: "\n")
                        continue
                    }
                    // patches usable on both sides only (clipped ones are left out)
                    let pairs = zip(m.patches, t.patches).compactMap { a, b in a.flatMap { a in b.map { (a, $0) } } }
                    guard !pairs.isEmpty else { probs[id] = L("측정할 수 없음"); continue }
                    let rp = pairs.map(\.0), tp = pairs.map(\.1)
                    let fewPatches = pairs.count * 2 < m.patches.count
                    let brightness = bright && !v.colorOnly
                    var safe = v.safe || m.angled || t.angled || fewPatches
                    var g: ColorMatch.Grade?
                    if !safe, let full = ColorMatch.fit(reference: rp, referenceAdjust: refA, target: tp, targetAdjust: now,
                                                         area: area, matchBrightness: brightness, safe: false) {
                        let e = ColorMatch.deltaE(reference: rp, referenceAdjust: refA, target: tp, adjust: full.grade.applied(to: now))
                        if !full.atLimit && ColorMatch.verdict(avg: e.avg, max: e.max) != .check { g = full.grade } else { safe = true }
                    }
                    if g == nil {
                        safe = true
                        g = ColorMatch.fit(reference: rp, referenceAdjust: refA, target: tp, targetAdjust: now,
                                           area: area, matchBrightness: brightness, safe: true)?.grade
                    }
                    guard let g else { probs[id] = L("측정할 수 없음"); continue }
                    res[id] = TargetResult(grade: g,
                                           before: ColorMatch.deltaE(reference: rp, referenceAdjust: refA, target: tp, adjust: now),
                                           after: ColorMatch.deltaE(reference: rp, referenceAdjust: refA, target: tp, adjust: g.applied(to: now)),
                                           area: t.area, safe: safe, warnings: warnings, sceneSafe: area == .scene)
                }
            }
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard gen == self.generation else { return }   // settings changed meanwhile: a stale result
                self.measuring = false
                self.results = res; self.problems = probs
                self.refArea = refArea
                self.note = refProblem ?? (res.isEmpty && !probs.isEmpty ? L("측정하지 못함") : "")
                if self.selected == nil { self.selected = self.targets.first }
            }
        }
    }

    nonisolated private static func text(_ w: ColorCheck.Warning) -> String {
        func who(_ ref: Bool) -> String { (ref ? L("기준") : L("대상")) + ": " }
        switch w {
        case .clipped(let r): return who(r) + L("하이라이트가 잘려 있습니다 (조리개/노출 먼저)")
        case .crushed(let r): return who(r) + L("블랙이 뭉개져 있습니다 (조리개/노출 먼저)")
        case .exposureGap(let st): return L("노출 차이가 큽니다 — 카메라에서 조리개/ND로 먼저 맞추세요") + String(format: " (%+.1f EV)", st)
        case .log(let r): return who(r) + L("로그(LOG) 영상으로 보입니다 — 변환 LUT를 먼저 적용하세요")
        case .range: return L("범위(Legal/Full) 차이 — 한쪽은 16–235, 다른 쪽은 0–255로 보입니다")
        case .cast(let r, let c):
            let words = c.map { c -> String in
                switch c {
                case .warm: return L("따뜻함(주황)")
                case .cool: return L("차가움(파랑)")
                case .green: return L("초록")
                case .magenta: return L("마젠타(분홍)")
                }
            }
            return who(r) + Lf("색이 치우쳐 있습니다: %@", words.joined(separator: "·"))
        case .mixedLight(let r): return who(r) + L("조명이 섞여 있습니다 (화면 왼쪽·오른쪽 색이 다름)")
        case .flicker(let r): return who(r) + L("깜빡임 (셔터/조명 주파수)")
        case .framing: return L("구도/장면이 다릅니다")
        }
    }

    nonisolated private static func text(_ f: ColorMatch.Failure, reference: Bool) -> String {
        switch f {
        case .noPicture: return reference ? L("기준 카메라의 화면이 없습니다") : L("영상 없음")
        case .noChart: return (reference ? L("기준") : L("대상")) + ": " + L("차트를 찾지 못했습니다 / 너무 작습니다")
        case .noFace: return (reference ? L("기준") : L("대상")) + ": " + L("얼굴을 찾지 못했습니다")
        case .tooDark: return L("측정할 수 없음 (너무 어두움)")
        }
    }

    // MARK: apply / undo

    /// Inputs that are on air: Program / overlays, or carried by a running AUX output.
    func onAir(_ id: UUID) -> Bool {
        guard let e = engine else { return false }
        if e.isOnAir(id) { return true }
        return (2...4).contains { b in e.busSources[b - 2] == .input(id) && e.outputs.contains { $0.running && $0.config.bus == b && $0.config.source == nil } }
    }

    func apply(undoManager: UndoManager?) {
        guard let e = engine else { return }
        var firsts: [UUID: ColorMatch.Grade] = [:]
        var n = 0
        var cubes: [(String, VideoAdjust)] = []
        for id in targets where id != referenceID {
            guard let g = results[id]?.grade, let i = e.input(withID: id) else { continue }
            firsts[id] = ColorMatchApply.target(of: i)
            ColorMatchApply.apply(g, to: i, previewFirst: previewFirst)
            cubes.append((i.name, g.applied(to: i.adjust)))
            n += 1
        }
        guard n > 0 else { return }
        undo.merge(firsts) { old, _ in old }          // "Original" goes back to the first values
        let back = firsts
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.restore(back) } }
        undoManager?.setActionName(L("카메라 색 맞춤"))
        let liveNow = targets.contains { id in onAir(id) && e.input(withID: id)?.hasHeld != true }
        note = liveNow ? L("AUX 출력 등에 나가는 카메라는 1초에 걸쳐 바로 바뀌었습니다")
            : previewFirst && targets.contains(where: { e.input(withID: $0)?.hasHeld == true })
            ? L("미리보기에만 적용함 — '방송에 내보내기'를 누르면 1초에 걸쳐 바뀝니다") : Lf("%@대에 적용함", "\(n)")
        if saveCube { saveCubes(cubes) }
    }

    var waitingForAir: Bool { targets.contains { engine?.input(withID: $0)?.hasHeld == true } }

    func sendToAir() {
        for id in targets { if let i = engine?.input(withID: id) { ColorMatchApply.sendToAir(i) } }
        note = L("방송에 1초에 걸쳐 내보냄")
    }

    func revertAll() {
        restore(undo)
        undo = [:]
        note = L("원래대로 돌려놓음")
    }

    private func restore(_ g: [UUID: ColorMatch.Grade]) {
        for (id, v) in g { if let i = engine?.input(withID: id) { ColorMatchApply.apply(v, to: i, previewFirst: false) } }
    }

    private func saveCubes(_ list: [(String, VideoAdjust)]) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = L("저장")
        p.message = L(".cube LUT를 저장할 폴더")
        guard p.runModal() == .OK, let dir = p.url else { return }
        for (name, g) in list {
            let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            try? ColorMatch.cube(g, title: "HongMix color match \(name)")
                .write(to: dir.appendingPathComponent("\(safe)-colormatch.cube"), atomically: true, encoding: .utf8)
        }
    }

    /// API ColorMatchTest (this Mac only): set reference / targets / mode and measure — never applies.
    func test(reference: UUID, targets t: [UUID], area a: ColorMatch.Area?, scope: ScopeMode? = nil, engine e: SwitcherEngine) {
        engine = e
        if let scope { scopeMode = scope }
        referenceID = reference
        targets = t.filter { $0 != reference }
        if let a { area = a }
        selected = targets.first
        measure()
    }
}

struct ColorMatchWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.undoManager) private var undoManager
    @ObservedObject private var m = ColorMatchModel.shared
    @ViewState private var split: CGFloat = 0.5
    @ViewState private var confirmUnsure = false
    var snapshot = false

    private var videoInputs: [InputSource] {
        engine.inputs.filter { [.camera, .ndi, .decklink, .stream, .screen, .media, .replay].contains($0.kind) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            pickers
            KeyPicker(selection: $m.area, items: ColorMatch.Area.allCases.map { ($0, $0.label) })
            pictures.bcPanel()
            scopes.bcPanel()
            metrics
            table.bcPanel()
            options
            buttons
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fittedToolWindow(width: 940, minWidth: 860)
        .onAppear {
            m.engine = engine
            if m.referenceID == nil {
                m.referenceID = videoInputs.first(where: { [.camera, .decklink, .ndi].contains($0.kind) })?.id ?? videoInputs.first?.id
            }
            if !snapshot { m.startLive(engine) }
        }
        .onDisappear { if !snapshot { m.stopLive() } }
        .toolWindow("colormatch")
    }

    private func name(_ id: UUID?) -> String { id.flatMap { engine.input(withID: $0) }.map { "\(engine.number(of: $0)). \($0.name)" } ?? "—" }

    private var targetsLabel: String {
        guard !m.targets.isEmpty else { return L("맞출 카메라 고르기") }
        let s = m.targets.map { name($0) }.joined(separator: ", ")
        return s.count > 44 ? String(s.prefix(43)) + "…" : s
    }

    private var pickers: some View {
        HStack(spacing: 14) {
            Picker(L("기준 카메라"), selection: $m.referenceID) {
                Text(L("고르세요")).tag(UUID?.none)
                ForEach(videoInputs) { i in Text("\(engine.number(of: i)). \(i.name)").tag(UUID?.some(i.id)) }
            }
            .frame(width: 300)
            HStack(spacing: 6) {
            Text(L("맞출 카메라")).fixedSize()
            Menu {
                ForEach(videoInputs.filter { $0.id != m.referenceID }) { i in
                    Toggle("\(engine.number(of: i)). \(i.name)", isOn: Binding(
                        get: { m.targets.contains(i.id) },
                        set: { on in if on { m.targets.append(i.id) } else { m.targets.removeAll { $0 == i.id } } }))
                }
            } label: {
                Text(targetsLabel).lineLimit(1)
            }
            .fixedSize()            // the button right after its label, as wide as its text (names cut with "…")
            }
            Spacer()
        }
    }

    // MARK: pictures

    private var pictures: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Lf("기준 · %@", name(m.referenceID))).font(.caption.weight(.semibold)).foregroundColor(.yellow)
                preview(m.referenceID, m.refLook, hasPicture: m.refScope != nil,
                        placeholder: m.referenceID == nil ? L("기준 카메라를 고르세요") : L("영상 없음"))
                    .overlay(GeometryReader { g in
                        if let r = m.refArea, m.area != .scene {
                            Rectangle().stroke(Color.orange, lineWidth: 2)
                                .frame(width: r.width * g.size.width, height: r.height * g.size.height)
                                .offset(x: r.minX * g.size.width, y: (1 - r.maxY) * g.size.height)
                        }
                    })
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.yellow, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(Lf("대상 · %@", name(m.selected ?? m.targets.first))).font(.caption.weight(.semibold))
                    Spacer()
                    Text(L("왼쪽 원래 · 오른쪽 맞춘 뒤")).font(.caption2).foregroundColor(.secondary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        let tid = m.selected ?? m.targets.first
                        preview(tid, m.beforeLook, hasPicture: m.beforeScope != nil,
                                placeholder: m.targets.isEmpty ? L("맞출 카메라를 고르세요") : L("영상 없음"))
                        // the "after" view, full size, clipped to the right of the split (no per-frame image);
                        // no target camera yet: just the message, no split line across it
                        if tid != nil {
                            let sx = g.size.width * split
                            preview(tid, m.afterLook, hasPicture: true, placeholder: "")
                                .frame(width: g.size.width, height: g.size.height)
                                .offset(x: -sx)
                                .frame(width: max(1, g.size.width - sx), height: g.size.height, alignment: .leading)
                                .clipped()
                                .offset(x: sx)
                            Rectangle().fill(Color.white).frame(width: 2).offset(x: g.size.width * split - 1)
                            Circle().fill(Color.white).frame(width: 14, height: 14)
                                .offset(x: g.size.width * split - 7, y: g.size.height / 2 - 7)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in split = min(0.95, max(0.05, v.location.x / max(1, g.size.width))) })
                }
                .aspectRatio(16 / 9, contentMode: .fit)
            }
        }
    }

    /// Live picture through a look: the app's Metal monitor view (display rate, own display thread, paused when
    /// hidden); the colour stage runs in its shader (the same maths as Program). Offscreen snapshots have no layer.
    @ViewBuilder private func preview(_ id: UUID?, _ look: LookBox, hasPicture: Bool, placeholder: String) -> some View {
        if snapshot || id == nil {
            live(nil, placeholder: placeholder)
        } else if let input = engine.input(withID: id!) {
            ZStack {
                Color(white: 0.12)
                MonitorView(fps: 60, placement: { look.get() }, fullLook: true,
                            premultiplied: { [weak input] in input.map { $0.composed != nil || $0.alphaPremultiplied } ?? false }) { [weak input] in
                    input?.currentFrame()
                }
                .id(id)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            live(nil, placeholder: placeholder)
        }
    }

    private func live(_ img: CGImage?, placeholder: String) -> some View {
        ZStack {
            Color(white: 0.12)
            if let img { Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            else if !placeholder.isEmpty { Text(placeholder).font(.caption).foregroundColor(.secondary) }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    // MARK: scopes (v3)

    private var scopes: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                KeyPicker(selection: $m.scopeMode, items: [(.parade, L("RGB 퍼레이드")), (.vector, L("벡터스코프")), (.wave, L("웨이브폼"))])
                Spacer()
                Text(L("대상: 회색 = 원래 · 색 = 맞춘 뒤")).font(.caption2).foregroundColor(.secondary)
            }
            HStack(spacing: 12) {
                scopePane(Lf("기준 · %@", name(m.referenceID))) {
                    if let r = m.refScope { scopeImage(r) }
                    else { Text(m.referenceID == nil ? L("기준 카메라를 고르세요") : L("영상 없음")).font(.caption).foregroundColor(.secondary) }
                }
                scopePane(Lf("대상 · %@", name(m.selected ?? m.targets.first))) {
                    ZStack {
                        if let b = m.beforeScope { scopeImage(b).saturation(0).opacity(0.45) }
                        if let a = m.afterScope, !m.results.isEmpty { scopeImage(a).blendMode(.screen) }
                        if m.beforeScope == nil {
                            Text(m.targets.isEmpty ? L("맞출 카메라를 고르세요") : L("영상 없음")).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func scopeImage(_ img: CGImage) -> some View {
        Image(decorative: img, scale: 1).resizable().interpolation(.high)
            .aspectRatio(m.scopeMode == .vector ? 1 : nil, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if m.scopeMode == .vector { skinLine } }
    }

    /// 2.9.5: the skin-tone (I) line on the vectorscope, plain to see in every mode (the scope's own is dim).
    private var skinLine: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height), c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let a = 123.0 * Double.pi / 180, r = side / 2
            Path { p in
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x - cos(a) * r, y: c.y - sin(a) * r))
            }
            .stroke(Color(red: 1, green: 0.72, blue: 0.5).opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            Text(L("피부톤")).font(.system(size: 9, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.72, blue: 0.5))
                .position(x: c.x - cos(a) * r * 0.8 + 18, y: c.y - sin(a) * r * 0.8)
        }
        .allowsHitTesting(false)
    }

    private func scopePane<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).lineLimit(1)
            ZStack { Color.black; content() }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: metrics and values

    private var current: ColorMatchModel.TargetResult? { (m.selected ?? m.targets.first).flatMap { m.results[$0] } }

    private var metrics: some View {
        HStack(spacing: 10) {
            card(L("색 차이 ΔE 평균"), current.map { String(format: "%.1f → %.1f", $0.before.avg, $0.after.avg) } ?? "—")
            card(L("가장 큰 차이"), current.map { String(format: "%.1f → %.1f", $0.before.max, $0.after.max) } ?? "—")
            let v = current.map { ColorMatch.verdict(avg: $0.after.avg, max: $0.after.max) }
            if let c = current, c.alreadyClose {
                card(L("판정"), L("이미 비슷합니다 — 바꿀 필요 없음"), tint: BC.ok, small: true)
            } else if let c = current, c.safe {
                card(L("판정"), c.safeText, tint: BC.amber, small: true)
            } else {
                card(L("판정"), v.map { v -> String in
                    switch v {
                    case .good: return L("잘 맞음")
                    case .slight: return L("조금 다름")
                    case .check: return m.area == .chart ? L("차트를 확인하세요") : L("장면을 확인하세요")
                    }
                } ?? "—", tint: v.map { $0 == .good ? BC.ok : ($0 == .slight ? BC.amber : BC.onAir) })
            }
        }
    }

    private func card(_ title: String, _ value: String, tint: Color? = nil, small: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(size: 9, weight: .heavy)).tracking(0.5).foregroundColor(.secondary)
            Text(value).font(small ? .system(size: 12, weight: .bold) : BC.mono(18, .bold)).foregroundColor(tint ?? .primary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bcPanel()
    }

    @ViewBuilder private var table: some View {
        if m.targets.count > 1 {
            Picker("", selection: Binding(get: { m.selected ?? m.targets.first }, set: { m.selected = $0 })) {
                ForEach(m.targets, id: \.self) { id in Text(name(id)).tag(UUID?.some(id)) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        if let id = m.selected ?? m.targets.first, let i = engine.input(withID: id) {
            let a = i.adjust
            let g = m.results[id].map { $0.grade.applied(to: a) }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                GridRow {
                    Text("").frame(width: 160, alignment: .leading)
                    Text(L("지금 값")).font(.caption.bold())
                    Text(L("맞춘 뒤")).font(.caption.bold())
                }
                Divider()
                row(L("색온도 / 틴트"), a, g) { String(format: "%.0f / %.0f", $0.temperature, $0.tint) }
                row("Gain RGB", a, g) { String(format: "%.2f  %.2f  %.2f", $0.gainR, $0.gainG, $0.gainB) }
                row("Gamma RGB", a, g) { String(format: "%.2f  %.2f  %.2f", $0.gammaR, $0.gammaG, $0.gammaB) }
                row("Lift", a, g) { String(format: "%.3f  %.3f  %.3f", $0.liftR, $0.liftG, $0.liftB) }
                row(L("채도"), a, g) { String(format: "%.2f", $0.saturation) }
            }
            .font(BC.mono(12))
            if let p = m.problems[id] { Text(p).font(.caption).foregroundColor(.orange) }
            if let r = m.results[id] {
                ForEach(Array(r.warnings.enumerated()), id: \.offset) { _, w in
                    Text("⚠︎ " + w).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if r.safe && m.area != .chart {
                    HStack(spacing: 8) {
                        Text(r.safeText).font(.caption).foregroundColor(BC.amber)
                        Menu(L("컬러 차트나 얼굴 피부톤으로 다시 맞추세요")) {
                            Button(ColorMatch.Area.chart.label) { m.area = .chart }
                            Button(ColorMatch.Area.face.label) { m.area = .face }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                } else if r.safe {
                    Text(r.safeText).font(.caption).foregroundColor(BC.amber)
                }
            }
            if !i.lutPath.isEmpty || (m.referenceID.flatMap { engine.input(withID: $0) }.map { !$0.lutPath.isEmpty } ?? false) {
                Text(L("3D LUT를 쓰는 입력이 있어 결과가 조금 다를 수 있음 (LUT는 맞춤에 넣지 않음)")).font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func row(_ t: String, _ now: VideoAdjust, _ after: VideoAdjust?, _ f: (VideoAdjust) -> String) -> some View {
        let n = f(now), a = after.map(f)
        return GridRow {
            Text(t).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 160, alignment: .leading)
            Text(n)
            Text(a ?? "—").foregroundColor(a != nil && a != n ? BC.amber : .primary)
        }
    }

    // MARK: options and buttons

    private var options: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 18) {
                Toggle(L("미리보기(PVW)와 이 창에서만 먼저 보기"), isOn: $m.previewFirst)
                Toggle(L(".cube LUT로도 저장"), isOn: $m.saveCube)
                Toggle(L("밝기도 맞추기"), isOn: $m.matchBrightness)
            }
            .toggleStyle(.checkbox)
            if m.targets.contains(where: { m.onAir($0) }) {
                Text(L("⚠︎ 방송 중인 카메라가 있습니다. 1초에 걸쳐 바뀌며, 되돌리려면 '원래대로' 또는 ⌘Z."))
                    .font(.caption.weight(.bold)).foregroundColor(.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(BC.warn))
            }
        }
    }

    private var buttons: some View {
        HStack {
            Button(L("원래대로")) { m.revertAll() }.disabled(m.undo.isEmpty).buttonStyle(HardwareKey())
            Button(m.measuring ? L("측정 중…") : (m.results.isEmpty ? L("분석") : L("다시 분석"))) { m.measure() }
                .disabled(m.referenceID == nil || m.targets.isEmpty || m.measuring)
                .buttonStyle(HardwareKey(lit: m.measuring ? BC.amber : nil))
            if m.waitingForAir {
                Button(L("방송에 내보내기 (1초)")) { m.sendToAir() }.buttonStyle(HardwareKey(lit: BC.onAir))
            }
            if !m.note.isEmpty { Text(m.note).font(.caption).foregroundColor(.secondary).lineLimit(2) }
            Spacer()
            let names = m.targets.filter { m.results[$0] != nil }.compactMap { engine.input(withID: $0)?.name }
            // a fit marked "check the scene / chart" (or hitting its limits) asks first and shows in warning colour
            let unsure = m.targets.contains { id in m.results[id].map { $0.safe || ColorMatch.verdict(avg: $0.after.avg, max: $0.after.max) == .check } ?? false }
            // all already close: Apply stays plain (nothing needs changing)
            let allClose = m.targets.allSatisfy { id in m.results[id].map(\.alreadyClose) ?? true }
            Button(names.isEmpty ? L("적용") : Lf("%@에 적용", names.joined(separator: "·"))) {
                if unsure { confirmUnsure = true } else { m.apply(undoManager: undoManager) }
            }
                .disabled(names.isEmpty || m.measuring)
                .buttonStyle(HardwareKey(lit: names.isEmpty || allClose ? nil : (unsure ? BC.warn : BC.ok)))
                .confirmationDialog(L("맞춤 결과가 불확실합니다. 그래도 적용할까요?"), isPresented: $confirmUnsure) {
                    Button(L("그래도 적용")) { m.apply(undoManager: undoManager) }
                    Button(L("취소"), role: .cancel) {}
                }
        }
    }
}


/// A look shared with the monitor display thread: only the colour stage of `VideoAdjust` (placement, crop, key
/// and opacity left at their defaults, so the picture is the whole source).
final class LookBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: VideoAdjust?
    func set(_ a: VideoAdjust?) {
        let v = a.map(Self.colorOnly)
        lock.lock(); value = v; lock.unlock()
    }
    func get() -> VideoAdjust? { lock.lock(); defer { lock.unlock() }; return value }
    static func colorOnly(_ a: VideoAdjust) -> VideoAdjust {
        var v = VideoAdjust()
        v.gainR = a.gainR; v.gainG = a.gainG; v.gainB = a.gainB
        v.gammaR = a.gammaR; v.gammaG = a.gammaG; v.gammaB = a.gammaB
        v.liftR = a.liftR; v.liftG = a.liftG; v.liftB = a.liftB
        v.saturation = a.saturation; v.hue = a.hue
        v.exposure = a.exposure; v.contrast = a.contrast; v.highlights = a.highlights; v.shadows = a.shadows; v.blacks = a.blacks
        v.temperature = a.temperature; v.tint = a.tint
        return v
    }
}
