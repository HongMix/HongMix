import SwiftUI
import AppKit

/// Tools › A/V 싱크 측정 (B1). Two modes: 정밀 측정 (flash + beep sent to one output, timed on an input) and
/// 얼굴 싱크 검사 (read-only lip-sync check of any input or PGM). Values change only with Apply (⌘Z undoes).
final class AVSyncModel: ObservableObject {
    static let shared = AVSyncModel()
    enum Mode: String { case flash, face }

    @Published var mode: Mode = .flash
    // mode 1
    @Published var dest: AVSyncFlashRun.Destination?
    @Published var rx: UUID?
    @Published private(set) var running = false
    @Published private(set) var progress: AVSyncFlashRun.Progress?
    @Published var flashMessage: String?            // why it can't start / why it stopped
    // mode 2
    @Published var faceInput: UUID?
    @Published var facePGM = false
    /// result side of the face check (changes about once a second); the live picture and curves are in AVSyncLive
    @Published private(set) var snapshot = AVSyncFaceAnalyzer.Snapshot()
    /// 2.9.0: the last result that could be judged, shown when the current one can't be (no "Can't tell")
    @Published private(set) var lastGood: AVSyncLogic.FaceResult?
    private(set) var lastGoodAt: Date?
    /// 2.9.2: a judged result came in the last 2 s — show it as current, not as "last value" (one unjudgeable
    /// update in between no longer flips the window to "last value · 0 s ago")
    @Published private(set) var resultFresh = false
    /// 2.9.2: the big number — median of the last 3 results, then eased (≈ 1.2 s), rounded to 10 ms
    @Published private(set) var shownOffsetMs: Double?
    /// 2.9.2: the eased number has reached the median (within 10 ms) — only then can it be applied
    @Published private(set) var settled = false
    private var recentOffsets: [Double] = []
    /// 1 s: freshness, settling while results pause, and the curves' idle flag (runs with the face check)
    private var tickTimer: Timer?
    private var easedOffset: Double?, easedAt: Date?
    @Published var watch = false {                  // "방송 중 계속 지켜보기" (default off)
        didSet { if watch != oldValue { watchChanged() } }
    }
    @Published private(set) var windowOpen = false
    /// the input's audio delay when the shown result was measured (suggestions add to this, never to a value
    /// changed since — Apply twice can't stack). nil = no result to apply.
    @Published private(set) var flashBase: Int?
    @Published private(set) var faceBase: Int?
    /// "Applied …" after Apply (the result is cleared: measure again for a new one)
    @Published private(set) var appliedNote: String?

    private var run: AVSyncFlashRun?
    private var analyzer: AVSyncFaceAnalyzer?
    /// 2.9.2: the face check is analysing (the window then shows the source live)
    var faceAnalysing: Bool { analyzer != nil }
    private var budgetTimer: Timer?
    private weak var engine: SwitcherEngine?

    /// Opens the window with this input chosen (both modes). `face`: open on the face check.
    static func open(input: UUID, face: Bool = false) {
        let m = shared
        m.rx = input
        m.faceInput = input
        m.facePGM = false
        if !m.running { m.mode = face ? .face : .flash }
        ContentView.apiOpenWindow?("avsync")
        if m.windowOpen { m.sourceChanged() }
    }

    // MARK: Window

    func appeared(_ e: SwitcherEngine) {
        engine = e
        windowOpen = true
        prefill(e)
        AVSyncTap.abortHandler = { [weak self] why in
            guard let self, self.running else { return }
            self.flashMessage = why
            self.stopFlash()
        }
        analyzer?.setWatchOnly(false)
        if mode == .face { startFace() }
    }

    /// Default choices (also for the offscreen screenshot, which measures nothing).
    func prefill(_ e: SwitcherEngine) {
        if rx == nil || e.input(withID: rx) == nil { rx = e.inputs.first?.id }
        if faceInput == nil || e.input(withID: faceInput) == nil { faceInput = e.inputs.first?.id }
        if dest == nil { dest = defaultDest(e) }
    }

    /// Window closed: the measure stops and the destination gets its own source back; the face check stops
    /// unless it is being watched.
    func closed() {
        windowOpen = false
        stopFlash()
        if watch, !facePGM, analyzer != nil {
            analyzer?.setWatchOnly(true)
        } else {
            stopFace()
        }
    }

    func modeChanged() {
        if mode == .face { startFace() } else if !watch { stopFace() }
    }

    func sourceChanged() {
        if facePGM && watch { watch = false }       // PGM is never watched (no tile to mark)
        if watch { AVSyncMonitor.shared.watching = faceInput }
        guard mode == .face || watch else { return }
        stopFace()
        clearFlags()
        startFace()
    }

    private func defaultDest(_ e: SwitcherEngine) -> AVSyncFlashRun.Destination {
        let outs = e.outputs.filter { $0.config.kind == .decklink || $0.config.kind == .ndi }
        if let o = outs.first(where: { AVSyncFlashRun.blockReason(.output($0.id), engine: e) == nil }) ?? outs.first {
            return .output(o.id)
        }
        return .program
    }

    // MARK: Mode 1

    func startFlash() {
        guard let e = engine, let d = dest, let rx else { return }
        stopFlash()
        flashMessage = nil
        progress = nil
        appliedNote = nil
        flashBase = e.input(withID: rx)?.audioFX.delayMs
        let hadFace = analyzer != nil
        analyzer?.stop()                       // one tap at a time; picked up again after
        let r = AVSyncFlashRun(engine: e, dest: d, rx: rx)
        r.onUpdate = { [weak self] p in
            guard let self else { return }
            self.progress = p
            if p.finished { self.finishFlash() }
        }
        r.onAbort = { [weak self] why in
            self?.flashMessage = why
            self?.finishFlash()
        }
        if let why = r.start() {
            flashMessage = why
            if hadFace { analyzer?.start() }
            return
        }
        run = r
        running = true
    }

    func stopFlash() {
        guard let r = run else { return }
        r.stop()
        finishFlash()
    }

    private func finishFlash() {
        run?.stop()
        run = nil
        running = false
        if analyzer != nil && (mode == .face || watch) { analyzer?.start() }
    }

    var summary: AVSyncLogic.Summary? { progress.flatMap { AVSyncLogic.summarize($0.offsets) } }

    // MARK: Mode 2

    var faceSource: AVSyncFaceAnalyzer.Source? {
        if facePGM { return .program }
        return faceInput.map { .input($0) }
    }

    func startFace() {
        guard let e = engine, let src = faceSource, !running else { return }
        if let a = analyzer, a.source == src { if !a.isRunning { a.start() }; return }
        analyzer?.stop()
        snapshot = AVSyncFaceAnalyzer.Snapshot()
        lastGood = nil; lastGoodAt = nil; resultFresh = false
        shownOffsetMs = nil; settled = false; recentOffsets = []; easedOffset = nil; easedAt = nil; unsettledSince = nil
        AVSyncLive.shared.restart()
        appliedNote = nil
        if case .input(let id) = src { faceBase = e.input(withID: id)?.audioFX.delayMs } else { faceBase = nil }
        let a = AVSyncFaceAnalyzer(engine: e, source: src, looksPerSecond: windowOpen ? 5 : 2.5)
        a.onSnapshot = { [weak self] s in self?.got(s) }
        analyzer = a
        a.start()
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        if watch { startBudgetWatch() }
    }

    func stopFace() {
        analyzer?.stop()
        analyzer = nil
        tickTimer?.invalidate(); tickTimer = nil
        if resultFresh { resultFresh = false }
        AVSyncLive.shared.setIdle(true)
        budgetTimer?.invalidate(); budgetTimer = nil
        AVSyncMonitor.shared.paused = false
    }

    func recheck() {
        stopFace()
        startFace()
    }

    private func got(_ s: AVSyncFaceAnalyzer.Snapshot) {
        let now = Date()
        if windowOpen {
            AVSyncLive.shared.take(s, at: now)    // picture + curves: only that small view redraws, 4 a second
            if s.result != snapshot.result || Int(s.seconds) != Int(snapshot.seconds)
                || Int(s.usableSeconds) != Int(snapshot.usableSeconds) || s.faces != snapshot.faces { snapshot = s }
        }
        if let r = s.result, r.confidence != .unknown {
            lastGoodAt = now
            if r != lastGood { lastGood = r; ease(r.offsetMs, at: now) }
        }
        let fresh = lastGoodAt.map { now.timeIntervalSince($0) < 2 } ?? false
        if fresh != resultFresh { resultFresh = fresh }
        guard watch, case .input(let id)? = analyzer?.source, let e = engine else { return }
        let frameMs = e.format.frameDuration * 1000
        var f = AVSyncMonitor.shared.flagged
        if AVSyncLogic.flag(s.result, frameMs: frameMs) { f.insert(id) } else if s.result?.confidence == .high { f.remove(id) }
        if f != AVSyncMonitor.shared.flagged { AVSyncMonitor.shared.flagged = f }
    }

    /// one new result → the shown number: a single odd result can't move it (median of 3), and it glides
    private func ease(_ v: Double, at now: Date) {
        recentOffsets.append(v)
        if recentOffsets.count > 3 { recentOffsets.removeFirst(recentOffsets.count - 3) }
        easeStep(at: now)
    }

    /// moves the eased number toward the median of the recent results (also called each second, so it
    /// settles when results pause); `settled` once within 10 ms — what's shown is then what Apply uses
    private var unsettledSince: Date?
    private func easeStep(at now: Date) {
        guard !recentOffsets.isEmpty else { return }
        let med = recentOffsets.sorted()[recentOffsets.count / 2]
        if let e = easedOffset, let t = easedAt {
            let a = 1 - exp(-max(0, now.timeIntervalSince(t)) / 1.2)
            easedOffset = e + (med - e) * a
        } else {
            easedOffset = med
        }
        easedAt = now
        var eased = easedOffset ?? med
        // close enough, or still moving 2 s on (noisy results keep shifting the median): land on it,
        // so Apply is never greyed out for long
        if abs(eased - med) < 10 || now.timeIntervalSince(unsettledSince ?? now) > 2 { eased = med; easedOffset = med }
        unsettledSince = eased == med ? nil : (unsettledSince ?? now)
        let shown = (eased / 10).rounded() * 10
        if shown != shownOffsetMs { shownOffsetMs = shown }
        let ok = eased == med
        if ok != settled { settled = ok }
    }

    private func tick() {
        let now = Date()
        if !settled { easeStep(at: now) }
        let fresh = lastGoodAt.map { now.timeIntervalSince($0) < 2 } ?? false
        if fresh != resultFresh { resultFresh = fresh }
        let live = AVSyncLive.shared
        live.setIdle(now.timeIntervalSince(live.at) > live.interval + 0.2)
    }

    private func watchChanged() {
        if watch {
            AVSyncMonitor.shared.watching = facePGM ? nil : faceInput
            if analyzer == nil { startFace() }
            startBudgetWatch()
        } else {
            AVSyncMonitor.shared.watching = nil
            clearFlags()
            budgetTimer?.invalidate(); budgetTimer = nil
            AVSyncMonitor.shared.paused = false
            if !windowOpen || mode != .face { stopFace() }
        }
    }

    private func clearFlags() {
        if !AVSyncMonitor.shared.flagged.isEmpty { AVSyncMonitor.shared.flagged = [] }
    }

    /// Watching never costs frames: over 80 % of the frame time → pause; under 60 % → go on.
    private func startBudgetWatch() {
        budgetTimer?.invalidate()
        budgetTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let e = self.engine, let a = self.analyzer, !self.running else { return }
            let budget = e.format.frameDuration * 1000
            let mon = AVSyncMonitor.shared
            if !mon.paused, e.renderMs > 0.8 * budget {
                a.stop(); mon.paused = true
                if self.resultFresh { self.resultFresh = false }
                AVSyncLive.shared.setIdle(true)
            } else if mon.paused, e.renderMs < 0.6 * budget {
                mon.paused = false; a.start()
            }
        }
    }

    // MARK: Apply

    /// Sets the input's audio delay (rounded ms, kept in its range) through the same property the Audio settings
    /// use; ⌘Z puts the old value back.
    func apply(_ input: InputSource, to value: Int, undo: UndoManager?) {
        setDelay(input, value, undo: undo)
        let note = Lf("%@ 오디오 지연을 %@로 바꿨습니다 (⌘Z로 되돌리기). 새 값은 다시 재서 확인하세요.",
                         input.name, "\(input.audioFX.delayMs) ms")
        // the result is used up: no second Apply on top of it
        if mode == .flash {
            progress = nil
            flashBase = nil
        } else {
            recheck()                          // a fresh window measured with the new value
        }
        appliedNote = note
    }

    private func setDelay(_ input: InputSource, _ value: Int, undo: UndoManager?) {
        let old = input.audioFX.delayMs
        let v = AudioFX.clampedDelayMs(value, file: input.kind == .media)
        guard v != old else { return }
        input.audioFX.delayMs = v
        undo?.registerUndo(withTarget: input) { [weak self] i in self?.setDelay(i, old, undo: undo) }
        undo?.setActionName(L("오디오 지연"))
    }

    /// From the delay the result was measured with. nil = no usable base (none, or changed since → measure again).
    func suggestion(for input: InputSource, offsetMs: Double, base: Int?) -> AVSyncLogic.Suggestion? {
        guard let base, base == input.audioFX.delayMs else { return nil }
        return AVSyncLogic.suggest(current: base, offsetMs: offsetMs, isFile: input.kind == .media,
                                   maxDelay: AudioFX.maxDelayMs, maxAdvance: AudioFX.maxAdvanceMs)
    }
}

struct AVSyncWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.undoManager) private var undo
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var m = AVSyncModel.shared
    /// offscreen screenshot (UISnapshots): no measuring, no tap
    var snapshot = false
    var snapshotMode: AVSyncModel.Mode?

    init(snapshot: Bool = false, snapshotMode: AVSyncModel.Mode? = nil) {
        self.snapshot = snapshot
        self.snapshotMode = snapshotMode
    }

    private var mode: AVSyncModel.Mode { snapshotMode ?? m.mode }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: Binding(get: { mode }, set: { m.mode = $0; if !snapshot { m.modeChanged() } })) {
                Text(L("정밀 측정 (번쩍+삐)")).tag(AVSyncModel.Mode.flash)
                Text(L("얼굴 싱크 검사")).tag(AVSyncModel.Mode.face)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(m.running)
            .padding(14)
            Divider()
            if mode == .flash { flashBody } else { faceBody }
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 640)
        .background(Theme.window)
        .onAppear { if snapshot { m.prefill(engine) } else { m.appeared(engine) } }
        .onDisappear { if !snapshot { m.closed() } }
    }

    // MARK: Shared bits

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func banner(_ text: String, error: Bool) -> some View {
        Text("⚠ " + text).font(.system(size: 12, weight: .medium))
            .foregroundColor(error ? Color(red: 1, green: 0.55, blue: 0.5) : Color(red: 0.98, green: 0.78, blue: 0.3))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background((error ? Color.red : Color.yellow).opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func inputLabel(_ i: InputSource) -> String { "\(engine.number(of: i)). \(i.name)" }

    private func ms(_ v: Double, sign: Bool = true) -> String {
        let r = Int(v.rounded())
        return (sign && r > 0 ? "+" : (r < 0 ? "−" : "")) + "\(abs(r)) ms"
    }

    private func msInt(_ v: Int) -> String { (v < 0 ? "−" : "") + "\(abs(v)) ms" }

    /// "카메라 1 오디오 지연  0 ms → 42 ms (note)" or why not.
    @ViewBuilder
    private func delayLine(_ input: InputSource?, offset: Double?, base: Int?, label: String) -> some View {
        if let input, let offset {
            let isFile = input.kind == .media
            let note = isFile ? L("(파일은 앞뒤 모두 조정 가능)") : L("(실시간 입력은 + 방향만)")
            switch m.suggestion(for: input, offsetMs: offset, base: base) {
            case nil:
                Text(L("측정한 뒤 이 입력의 오디오 지연이 바뀌었습니다 — 다시 재세요."))
                    .font(.system(size: 12)).foregroundColor(.orange)
            case .set(let v)?, .outOfRange(let v)?:
                HStack(spacing: 6) {
                    Text(label).font(.system(size: 13, weight: .medium))
                    Text(msInt(base ?? input.audioFX.delayMs) + " →").font(.system(size: 13))
                    Text(msInt(v)).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.accent)
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            case .inSync?:
                Text(L("맞습니다 — 바꿀 필요가 없습니다")).font(.system(size: 13)).foregroundColor(.green)
            case .liveTooLate?:
                Text(L("소리가 늦습니다 — 오디오 지연으로는 맞출 수 없습니다"))
                    .font(.system(size: 13, weight: .medium)).foregroundColor(.orange)
                Text(L("실시간 입력은 소리를 당길 수 없습니다. 영상을 늦추거나(카메라·컨버터 설정) 다른 입력의 소리를 늦추세요."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func applyValue(_ input: InputSource?, offset: Double?, base: Int?) -> Int? {
        guard let input, let offset else { return nil }
        switch m.suggestion(for: input, offsetMs: offset, base: base) {
        case .set(let v)?, .outOfRange(let v)?: return v
        default: return nil
        }
    }

    private func close() {
        if snapshot { return }
        dismiss()
    }

    // MARK: Mode 1

    private var destOutputs: [OutputChannel] {
        engine.outputs.filter { $0.config.kind == .decklink || $0.config.kind == .ndi }
    }

    private var destBlock: String? {
        guard let d = m.dest else { return L("신호를 보낼 곳을 고르세요.") }
        return AVSyncFlashRun.blockReason(d, engine: engine)
    }

    private var flashBody: some View {
        let rxInput = engine.input(withID: m.rx)
        let p = m.progress
        let sum = m.summary
        let found = sum?.found ?? 0
        let done = p?.finished == true
        let enough = done && found >= 7
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                section(L("연결"))
                HStack {
                    Text(L("신호 보내기")).frame(width: 90, alignment: .leading)
                    Picker("", selection: $m.dest) {
                        ForEach(destOutputs) { o in
                            Text(o.config.name + " · " + o.config.kind.label + (o.running ? "" : " " + L("(꺼짐)")))
                                .tag(Optional(AVSyncFlashRun.Destination.output(o.id)))
                        }
                        Text(L("송출(PGM)")).tag(Optional(AVSyncFlashRun.Destination.program))
                    }.labelsHidden()
                }
                HStack {
                    Text(L("신호 받기")).frame(width: 90, alignment: .leading)
                    Picker("", selection: $m.rx) {
                        ForEach(engine.inputs, id: \.id) { i in Text(inputLabel(i)).tag(Optional(i.id)) }
                    }.labelsHidden()
                }
                Text(L("예: DeckLink 1 → 모니터 → 카메라 1이 그 모니터를 찍음 · 또는 출력 케이블을 입력에 바로 연결(루프백)"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if let msg = m.flashMessage {
                    banner(msg, error: true)
                } else if let why = destBlock, !m.running {
                    banner(why, error: true)
                } else {
                    banner(L("측정하는 동안 이 출력에만 테스트 신호가 나갑니다. 방송 중에는 시작할 수 없습니다."), error: false)
                }
            }
            .padding(14)
            Divider()
            HStack(spacing: 12) {
                Button {
                    if snapshot { return }
                    if m.running { m.stopFlash() } else { m.startFlash() }
                } label: {
                    Label(m.running ? L("측정 중지") : L("측정 시작"), systemImage: m.running ? "stop.fill" : "play.fill")
                }
                .disabled(!m.running && (destBlock != nil || m.rx == nil))
                Text(L("10초 · 번쩍+삐 10번")).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if let p {
                    if m.running {
                        chip(Lf("측정 중 %@/10", "\(min(10, p.offsets.count))"), .secondary)
                    } else if done {
                        chip(Lf("완료 %@/10", "\(found)"), enough ? .green : .orange)
                    }
                }
            }
            .padding(14)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                section(L("결과"))
                if let sum, done || m.running {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ms(sum.offsetMs)).font(.system(size: 40, weight: .semibold)).monospacedDigit()
                        Text((sum.offsetMs >= 0.5 ? L("소리가 그림보다 빠름") : (sum.offsetMs <= -0.5 ? L("소리가 그림보다 늦음") : L("맞음")))
                             + " · " + Lf("흩어짐 ±%@ ms", "\(Int(sum.spreadMs.rounded()))"))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    eventChips(p?.offsets ?? [], median: sum.offsetMs)
                    if enough { delayLine(rxInput, offset: sum.offsetMs, base: m.flashBase, label: Lf("%@ 오디오 지연", rxInput?.name ?? "")) }
                } else {
                    Text(m.running ? L("번쩍임과 삐 소리를 찾는 중…") : L("측정 시작을 누르면 약 10초 동안 잽니다."))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                if let note = m.appliedNote {
                    Text(note).font(.system(size: 12)).foregroundColor(.green)
                }
                if p?.ambiguous == true {
                    Text(L("범위 밖 (±1000 ms 넘음) 또는 번쩍+삐 짝을 확실히 못 찾았습니다 — 값을 내지 않습니다."))
                        .font(.system(size: 11)).foregroundColor(.orange)
                } else if done && !enough {
                    Text(L("찾은 번쩍+삐가 7번보다 적어 적용할 수 없습니다. 카메라가 화면 전체를 찍는지, 마이크가 스피커 소리를 듣는지, 받는 입력이 맞는지 확인하세요."))
                        .font(.system(size: 11)).foregroundColor(.orange)
                }
                if p?.lumaUnreadable == true {
                    Text(L("이 입력의 화면 형식은 밝기를 읽을 수 없습니다.")).font(.system(size: 11)).foregroundColor(.orange)
                }
            }
            .padding(14)
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button(L("닫기")) { close() }
                Button(L("다시 재기")) { if !snapshot { m.startFlash() } }
                    .disabled(m.running || destBlock != nil)
                let v = enough ? applyValue(rxInput, offset: sum?.offsetMs, base: m.flashBase) : nil
                Button(v.map { Lf("%@ 적용", msInt($0)) } ?? L("적용")) {
                    if let rxInput, let v { m.apply(rxInput, to: v, undo: undo) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(v == nil || m.running || v == rxInput?.audioFX.delayMs)
            }
            .padding(14)
        }
    }

    private func eventChips(_ offs: [Double], median: Double) -> some View {
        let frameMs = engine.format.frameDuration * 1000
        return HStack(spacing: 6) {
            ForEach(0..<10, id: \.self) { k in
                let has = k < offs.count
                let ok = has && abs(offs[k] - median) <= max(frameMs, 50) && abs(offs[k] - median) <= 50
                Text(has ? "\(Int(offs[k].rounded()))" : "—")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundColor(has ? (ok ? .green : .orange) : .secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                    .background((has ? (ok ? Color.green : Color.orange) : Color.gray).opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
    }

    // MARK: Mode 2

    /// 2.9.2: the live picture for the face check — the same zero-copy Metal path as the input tiles
    private var faceFrameSource: () -> CVPixelBuffer? {
        // resolved here (main thread); the monitor's draw loop then only touches the slot / input
        if m.facePGM { let slot = engine.programSlot; return { slot.latest() } }
        let input = engine.input(withID: m.faceInput)
        return { [weak input] in input?.currentFrame() }
    }

    private var faceBody: some View {
        let s = m.snapshot
        let input = m.facePGM ? nil : engine.input(withID: m.faceInput)
        // 2.9.2: the last judged result is current for 2 s; after that it is shown as "last value"
        let r = m.lastGood
        let stale = r != nil && !m.resultFresh
        let usable = r != nil
        let shown = m.shownOffsetMs ?? r?.offsetMs
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                section(L("검사할 소스"))
                HStack {
                    Picker("", selection: Binding(get: { m.faceInput }, set: { m.faceInput = $0; m.facePGM = false; if !snapshot { m.sourceChanged() } })) {
                        ForEach(engine.inputs, id: \.id) { i in Text(inputLabel(i)).tag(Optional(i.id)) }
                    }.labelsHidden().disabled(m.facePGM)
                    Picker("", selection: Binding(get: { m.facePGM }, set: { m.facePGM = $0; if !snapshot { m.sourceChanged() } })) {
                        Text(L("고른 입력")).tag(false)
                        Text(L("또는 PGM")).tag(true)
                    }.labelsHidden().frame(width: 150)
                }
                Text(L("파일·카메라·NDI·PGM 어느 것이든 고를 수 있습니다. 송출에는 영향이 없습니다 (보기만 함)."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(14)
            Divider()
            HStack(alignment: .top, spacing: 14) {
                AVSyncFaceLive(offscreen: snapshot, frame: m.faceAnalysing ? faceFrameSource : nil)
            }
            .padding(14)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    section(L("결과"))
                    Spacer()
                    if stale {
                        chip(L("마지막 값"), .secondary)
                    } else if let r {
                        switch r.confidence {
                        case .high: chip(L("신뢰도 높음"), .green)
                        case .low: chip(L("신뢰도 낮음"), .orange)
                        case .unknown: chip(L("판단 불가"), .secondary)
                        }
                    }
                }
                if let v = shown, usable {
                    let frames = abs(v) / (engine.format.frameDuration * 1000)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(L("약") + " " + ms(v)).font(.system(size: 36, weight: .semibold)).monospacedDigit()
                            .contentTransition(.numericText(value: v))
                        Text(v > 0.5 ? L("소리가 입보다 빠름") : (v < -0.5 ? L("소리가 입보다 늦음") : L("맞음")))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                        Text(Lf("(≈ %@프레임)", String(format: "%.1f", frames)))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: v))
                    }
                    .animation(.easeOut(duration: 0.4), value: v)
                } else {
                    Text(L("분석 중…"))
                        .font(.system(size: 28, weight: .semibold)).foregroundStyle(.secondary)
                }
                if stale, let at = m.lastGoodAt {
                    Ticker(every: 1) { ctx in
                        let ago = "\(max(0, Int(ctx.date.timeIntervalSince(at))))"
                        // someone is talking but there isn't enough clear speech yet ≠ nothing to judge at all
                        Text(AVSyncLive.shared.faces == 1 ? Lf("새 결과를 낼 만큼 말하는 장면이 아직 부족해 마지막 값을 보여 줍니다 · %@초 전", ago)
                                          : Lf("지금은 판단할 장면이 없어 마지막 값을 보여 줍니다 · %@초 전", ago))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Text(Lf("쓸 수 있는 원샷 말하기 %@초", "\(Int(s.usableSeconds.rounded()))") + " · "
                     + L("화면에 얼굴이 정확히 1명이고 그 사람이 말할 때만 씁니다. 8초보다 적거나 여러 명·옆모습·음악뿐이면 마지막 값을 그대로 보여 줍니다."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if m.facePGM {
                    Text(L("PGM은 보기만 합니다. 적용하려면 입력을 고르세요.")).font(.system(size: 11)).foregroundStyle(.secondary)
                } else if let v = shown, usable {
                    delayLine(input, offset: v, base: m.faceBase, label: L("이 입력의 오디오 오프셋"))
                }
                if let note = m.appliedNote, !m.facePGM {
                    Text(note).font(.system(size: 12)).foregroundColor(.green)
                }
            }
            .padding(14)
            Divider()
            HStack(spacing: 8) {
                Toggle(isOn: $m.watch) { Text(L("방송 중 계속 지켜보기")).font(.system(size: 13, weight: .medium)) }
                    .toggleStyle(.checkbox)
                    .disabled(m.facePGM)
                Text(L("— 어긋남이 1프레임을 넘으면 입력 타일에 노란 표시 (자동 변경 없음)"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if AVSyncMonitor.shared.paused {
                    chip(L("일시 정지 (렌더 여유 없음)"), .orange)
                }
            }
            .padding(14)
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button(L("닫기")) { close() }
                Button(L("다시 검사")) { if !snapshot { m.recheck() } }
                // 2.9.1: the kept last value is for reading only — Apply (and Return) needs a current result
                // 2.9.2: and only once the shown number has settled — what's shown is what's applied
                let v = (usable && !stale && m.settled && !m.facePGM) ? applyValue(input, offset: shown, base: m.faceBase) : nil
                Button(v.map { Lf("%@ 적용", msInt($0)) } ?? L("적용")) {
                    if let input, let v { m.apply(input, to: v, undo: undo) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(v == nil || v == input?.audioFX.delayMs)
            }
            .padding(14)
        }
    }
}

/// 2.9.0: the face check's live part (picture, boxes, curves). Only this view follows AVSyncLive (4 a second),
/// so the rest of the window — pickers, result, buttons — doesn't redraw with it.
final class AVSyncLive: ObservableObject {
    static let shared = AVSyncLive()
    @Published private(set) var snap = AVSyncFaceAnalyzer.Snapshot()
    /// 2.9.2: when `snap` came, and the usual gap between updates — the curves scroll on by the time since
    private(set) var at = Date.distantPast
    private(set) var interval = 0.25
    /// 2.9.2: the face count the badge shows — a new count must last 0.5 s before it switches (no flicker)
    private(set) var faces = 0
    private var pending = 0, pendingSince = Date.distantPast
    /// 2.9.2: no update for a while (stopped, paused) — the 30 fps curve clock stops too
    @Published private(set) var idle = false
    func setIdle(_ v: Bool) { if v != idle { idle = v } }

    func take(_ s: AVSyncFaceAnalyzer.Snapshot, at now: Date) {
        let d = now.timeIntervalSince(at)
        if d > 0, d < 1 { interval += (d - interval) * 0.2 }
        at = now
        if s.faces == faces {
            pending = faces
        } else if s.faces != pending {
            pending = s.faces; pendingSince = now
        } else if now.timeIntervalSince(pendingSince) >= 0.5 {
            faces = s.faces
        }
        if idle { idle = false }
        snap = s
    }

    func restart() {
        at = .distantPast; interval = 0.25; faces = 0; pending = 0
        snap = AVSyncFaceAnalyzer.Snapshot()
    }

}

struct AVSyncFaceLive: View {
    @ObservedObject private var live = AVSyncLive.shared
    /// offscreen screenshot: plain SwiftUI drawing (Core Animation layers don't show in cacheDisplay)
    var offscreen = false
    /// 2.9.2: the source's frames, drawn live at the program rate (nil: the analysed still, ≤ 4 a second)
    var frame: (() -> CVPixelBuffer?)? = nil
    /// 2.9.2: the curves glide only while the window can be seen (not hidden, minimised or covered)
    @ViewState private var visible = true

    var body: some View {
        let s = live.snap
        HStack(alignment: .top, spacing: 14) {
            facePreview(s).frame(width: 240, height: 135)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("입 모양 ↔ 소리 (지난 12초)")).font(.system(size: 11)).foregroundStyle(.secondary)
                // 2.9.2: the glide between updates is a Core Animation move done by the window server —
                // SwiftUI redraws only when data comes (≤ 4 a second), nothing per frame on the main thread
                let glide = visible && !live.idle ? live.interval : 0
                Text(L("입 벌림")).font(.system(size: 10, weight: .semibold)).foregroundColor(.yellow)
                curve(s.mouthCurve, s.curveLastAge, glide, .yellow, mirrored: false).frame(height: 40)
                Text(L("소리 크기")).font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.accent)
                curve(s.audioCurve, s.curveLastAge, glide, Theme.accent, mirrored: true).frame(height: 44)
                HStack {
                    Text("−12 s"); Spacer(); Text("−8 s"); Spacer(); Text("−4 s"); Spacer(); Text(L("지금"))
                }
                .font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .background(WindowVisibility { visible = $0 })
    }

    @ViewBuilder
    private func curve(_ v: [Double], _ age: Double, _ glide: Double, _ c: Color, mirrored: Bool) -> some View {
        if offscreen {
            AVSyncCurve(values: v, lastAge: age, color: c, mirrored: mirrored)
        } else {
            AVSyncCurveLayer(values: v, lastAge: age, glide: glide, color: NSColor(c), mirrored: mirrored)
        }
    }

    private func facePreview(_ s: AVSyncFaceAnalyzer.Snapshot) -> some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(white: 0.16))
                if !offscreen, visible, let frame {
                    // only while the window can be seen: the monitor stops drawing when it is hidden or covered
                    MonitorView(fps: min(60, max(24, Int(VideoSlot.programFPS.rounded()))), source: frame)
                        .frame(width: g.size.width, height: g.size.height)
                } else if let t = s.thumb {
                    Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: g.size.width, height: g.size.height)
                }
                // 2.9.2: the boxes glide to the new place (0.15 s, Core Animation) instead of jumping
                if offscreen {
                    if let f = s.faceBox {
                        Rectangle().stroke(Color.green, lineWidth: 2)
                            .frame(width: f.width * g.size.width, height: f.height * g.size.height)
                            .offset(x: f.minX * g.size.width, y: f.minY * g.size.height)
                    }
                    if let mb = s.mouthBox {
                        Rectangle().stroke(Color.yellow, lineWidth: 1.5)
                            .frame(width: mb.width * g.size.width, height: mb.height * g.size.height)
                            .offset(x: mb.minX * g.size.width, y: mb.minY * g.size.height)
                    }
                } else {
                    AVSyncBoxesLayer(face: s.faceBox, mouth: s.mouthBox)
                        .frame(width: g.size.width, height: g.size.height)
                }
                HStack(spacing: 6) {
                    Text(Lf("분석 중 · %@초", "\(Int(s.seconds.rounded()))"))
                        .font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.black.opacity(0.6))
                    let faces = live.faces
                    Text(faces == 1 ? L("말하는 사람 1명") : Lf("얼굴 %@명", "\(faces)"))
                        .font(.system(size: 10, weight: .semibold)).foregroundColor(faces == 1 ? .green : .orange)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.black.opacity(0.6))
                }
                .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

/// Reports whether the window this sits in can be seen (occlusion: hidden, minimised, fully covered → false).
private struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> Probe { Probe(changed) }
    func updateNSView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: NSView {
        var changed: (Bool) -> Void
        private var token: NSObjectProtocol?
        init(_ changed: @escaping (Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let w = window else { return }
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                           object: w, queue: .main) { [weak self, weak w] _ in
                guard let self, let w else { return }
                self.changed(w.occlusionState.contains(.visible))
            }
            let v = w.occlusionState.contains(.visible)
            DispatchQueue.main.async { [weak self] in self?.changed(v) }
        }
    }
}

/// One 12 s trace of the face check, drawn like a broadcast scope: a dark track with 1 s ticks (brighter every
/// 4 s) and a "now" line at the right. `mirrored` draws a filled envelope around the centre (sound); otherwise
/// a smooth line over a soft fill (mouth). One Canvas: a single cheap draw per frame.
/// 2.9.2: points are placed by age (0.1 s apart, the newest `lastAge` s old), so the trace can scroll smoothly.
struct AVSyncCurve: View {
    let values: [Double]
    var lastAge = 0.0
    let color: Color
    var mirrored = false

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(Color.white.opacity(0.045)))
            for k in 1..<12 {
                let x = (w * CGFloat(k) / 12).rounded() + 0.5
                var tick = Path(); tick.move(to: CGPoint(x: x, y: 0)); tick.addLine(to: CGPoint(x: x, y: h))
                ctx.stroke(tick, with: .color(Color.white.opacity(k % 4 == 0 ? 0.11 : 0.05)), lineWidth: 1)
            }
            if mirrored {
                var mid = Path(); mid.move(to: CGPoint(x: 0, y: h / 2)); mid.addLine(to: CGPoint(x: w, y: h / 2))
                ctx.stroke(mid, with: .color(Color.white.opacity(0.10)), lineWidth: 1)
            }
            if values.count > 1 {
                let now = w - 2                                  // the NOW line
                let perSecond = now / CGFloat(AVSyncFaceAnalyzer.curveSeconds)
                let n = values.count
                var runs: [[CGPoint]] = [], run: [CGPoint] = []
                for (i, v) in values.enumerated() {
                    let x = now - CGFloat(lastAge + Double(n - 1 - i) * 0.1) * perSecond
                    if x < -perSecond { continue }               // well past the left edge
                    if v.isNaN { if run.count > 1 { runs.append(run) }; run = []; continue }
                    run.append(CGPoint(x: x, y: CGFloat(min(1, max(0, v)))))
                }
                if run.count > 1 { runs.append(run) }
                var c = ctx
                c.clip(to: Path(CGRect(x: 0, y: 0, width: now, height: h)))   // new points slide in from behind NOW
                for r in runs {
                    if mirrored {
                        let mid = h / 2, amp = h / 2 - 2
                        let top = r.map { CGPoint(x: $0.x, y: mid - max(0.04, $0.y) * amp) }
                        let bottom = r.map { CGPoint(x: $0.x, y: mid + max(0.04, $0.y) * amp) }
                        var area = Self.smooth(top)
                        Self.appendSmooth(&area, Array(bottom.reversed()))   // continue the same subpath
                        area.closeSubpath()
                        c.fill(area, with: .color(color.opacity(0.32)))
                        c.stroke(Self.smooth(top), with: .color(color), lineWidth: 1.25)
                        c.stroke(Self.smooth(bottom), with: .color(color.opacity(0.7)), lineWidth: 1)
                    } else {
                        let base = h - 1.5, amp = h - 5
                        let pts = r.map { CGPoint(x: $0.x, y: base - $0.y * amp) }
                        let line = Self.smooth(pts)
                        var area = line
                        area.addLine(to: CGPoint(x: pts.last!.x, y: base))
                        area.addLine(to: CGPoint(x: pts[0].x, y: base))
                        area.closeSubpath()
                        c.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.34), color.opacity(0.02)]),
                                                           startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
                        c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            ctx.fill(Path(CGRect(x: w - 2, y: 0, width: 2, height: h)), with: .color(Color.white.opacity(0.35)))
        }
    }

    /// A smooth line through the points (quadratic curves through the midpoints).
    static func smooth(_ a: [CGPoint]) -> Path {
        var p = Path()
        guard let first = a.first else { return p }
        p.move(to: first)
        appendSmooth(&p, Array(a.dropFirst()), lineToFirst: false)
        return p
    }

    /// Continues `p` smoothly through `a` (first a straight line to a[0] unless told not to).
    static func appendSmooth(_ p: inout Path, _ a: [CGPoint], lineToFirst: Bool = true) {
        guard let first = a.first else { return }
        if lineToFirst { p.addLine(to: first) }
        guard a.count > 1 else { return }
        let all = lineToFirst ? a : [p.currentPoint ?? first] + a
        for i in 1..<all.count - 1 {
            let mid = CGPoint(x: (all[i].x + all[i + 1].x) / 2, y: (all[i].y + all[i + 1].y) / 2)
            p.addQuadCurve(to: mid, control: all[i])
        }
        p.addLine(to: all[all.count - 1])
    }
}

/// Input tile: the watched input's face check is more than one frame off (yellow, no change made).
struct AVSyncTileMark: View {
    var body: some View {
        Text("A/V").font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(Color.yellow)
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .help(L("A/V 싱크 측정: 소리와 입 모양이 1프레임 넘게 어긋나 보입니다 (자동 변경 없음)"))
    }
}

/// 2.9.2: the face check's trace on Core Animation layers. The path is rebuilt only when new data comes
/// (≤ 4 a second); between updates the trace slides left by one update's worth with a linear CA animation
/// that the window server runs — no SwiftUI or main-thread work per frame. `glide` = the usual time between
/// updates (0 = still: window hidden or no data coming). Looks like AVSyncCurve (used for offscreen shots).
struct AVSyncCurveLayer: NSViewRepresentable {
    let values: [Double]
    let lastAge: Double
    let glide: Double
    let color: NSColor
    var mirrored = false

    func makeNSView(context: Context) -> CurveLayerView { CurveLayerView() }
    func updateNSView(_ v: CurveLayerView, context: Context) {
        v.update(values: values, lastAge: lastAge, glide: glide, color: color, mirrored: mirrored)
    }

    final class CurveLayerView: NSView {
        private let track = CAShapeLayer(), ticks = CAShapeLayer(), nowLine = CALayer()
        private let clip = CALayer(), slide = CALayer()
        private let fill = CAShapeLayer(), line = CAShapeLayer(), line2 = CAShapeLayer()
        private let gradient = CAGradientLayer(), gradientMask = CAShapeLayer()
        private var values: [Double] = [], lastAge = 0.0, glide = 0.0, mirrored = false
        private var color = NSColor.yellow
        private var drawnSize = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            let root = CALayer()
            layer = root                             // layer-hosting: AppKit leaves the sublayers alone
            wantsLayer = true
            track.fillColor = NSColor.white.withAlphaComponent(0.045).cgColor
            ticks.fillColor = nil
            ticks.lineWidth = 1
            clip.masksToBounds = true
            for l in [fill, line, line2] as [CAShapeLayer] { l.fillColor = nil; l.lineJoin = .round; l.lineCap = .round }
            gradient.mask = gradientMask
            nowLine.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
            root.addSublayer(track); root.addSublayer(ticks); root.addSublayer(clip)
            clip.addSublayer(slide)
            slide.addSublayer(gradient); slide.addSublayer(fill); slide.addSublayer(line); slide.addSublayer(line2)
            root.addSublayer(nowLine)
            let none: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(),
                                            "frame": NSNull(), "contents": NSNull(), "hidden": NSNull()]
            for l in [track, ticks, nowLine, clip, slide, fill, line, line2, gradient, gradientMask] as [CALayer] { l.actions = none }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            let s = window?.backingScaleFactor ?? 2
            for l in [track, ticks, fill, line, line2, gradientMask] as [CALayer] { l.contentsScale = s }
        }

        /// y down like the face/mouth rects and the curves: AppKit sets the hosted layer's flip from this
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            if bounds.size != drawnSize { redraw(animate: false) }
        }

        func update(values: [Double], lastAge: Double, glide: Double, color: NSColor, mirrored: Bool) {
            // NaN gaps compare equal here, so a redraw for another reason doesn't restart the glide
            let same = values.count == self.values.count
                && zip(values, self.values).allSatisfy { $0 == $1 || ($0.isNaN && $1.isNaN) }
            let changed = !same || lastAge != self.lastAge || mirrored != self.mirrored || color.cgColor != self.color.cgColor
            let glideChanged = glide != self.glide
            self.values = values; self.lastAge = lastAge; self.glide = glide; self.color = color; self.mirrored = mirrored
            if changed || glideChanged { redraw(animate: changed) }
        }

        private func redraw(animate: Bool) {
            let w = bounds.width, h = bounds.height
            guard w > 4, h > 4 else { return }
            drawnSize = bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let rect = CGRect(origin: .zero, size: bounds.size)
            track.frame = rect
            track.path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            let tp = CGMutablePath()
            for k in 1..<12 {
                let x = (w * CGFloat(k) / 12).rounded() + 0.5
                tp.move(to: CGPoint(x: x, y: 0)); tp.addLine(to: CGPoint(x: x, y: h))
            }
            if mirrored { tp.move(to: CGPoint(x: 0, y: h / 2)); tp.addLine(to: CGPoint(x: w, y: h / 2)) }
            ticks.frame = rect
            ticks.path = tp
            ticks.strokeColor = NSColor.white.withAlphaComponent(0.07).cgColor
            nowLine.frame = CGRect(x: w - 2, y: 0, width: 2, height: h)
            let now = w - 2
            clip.frame = CGRect(x: 0, y: 0, width: now, height: h)
            let perSecond = now / CGFloat(AVSyncFaceAnalyzer.curveSeconds)
            let shift = CGFloat(glide) * perSecond                 // one update's worth of scrolling
            // the slide layer is wider on the right by `shift`; its points start one update "in the future"
            slide.frame = CGRect(x: 0, y: 0, width: now + shift + 2, height: h)
            for l in [fill, line, line2, gradient, gradientMask] as [CALayer] { l.frame = slide.bounds }
            let paths = buildPaths(h: h, now: now + shift, perSecond: perSecond)
            if mirrored {
                gradient.isHidden = true
                fill.path = paths.area; fill.fillColor = color.withAlphaComponent(0.32).cgColor
                line.path = paths.top; line.strokeColor = color.cgColor; line.lineWidth = 1.25
                line2.path = paths.bottom; line2.strokeColor = color.withAlphaComponent(0.7).cgColor; line2.lineWidth = 1
                line2.isHidden = false
            } else {
                gradient.isHidden = false
                gradient.colors = [color.withAlphaComponent(0.34).cgColor, color.withAlphaComponent(0.02).cgColor]
                gradient.startPoint = CGPoint(x: 0.5, y: 0); gradient.endPoint = CGPoint(x: 0.5, y: 1)
                gradientMask.path = paths.area
                fill.path = nil
                line.path = paths.top; line.strokeColor = color.cgColor; line.lineWidth = 1.75
                line2.isHidden = true
            }
            slide.removeAnimation(forKey: "glide")
            slide.position = CGPoint(x: slide.bounds.width / 2 - shift, y: h / 2)   // end of the slide (model value)
            CATransaction.commit()
            if animate && glide > 0 {
                let a = CABasicAnimation(keyPath: "position.x")
                a.fromValue = slide.bounds.width / 2
                a.toValue = slide.bounds.width / 2 - shift
                a.duration = glide
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                slide.add(a, forKey: "glide")
            }
        }

        private func buildPaths(h: CGFloat, now: CGFloat, perSecond: CGFloat) -> (top: CGPath?, bottom: CGPath?, area: CGPath?) {
            guard values.count > 1 else { return (nil, nil, nil) }
            let n = values.count
            var runs: [[CGPoint]] = [], run: [CGPoint] = []
            for (i, v) in values.enumerated() {
                let x = now - CGFloat(lastAge + Double(n - 1 - i) * 0.1) * perSecond
                if x < -perSecond { continue }
                if v.isNaN { if run.count > 1 { runs.append(run) }; run = []; continue }
                run.append(CGPoint(x: x, y: CGFloat(min(1, max(0, v)))))
            }
            if run.count > 1 { runs.append(run) }
            let top = CGMutablePath(), bottom = CGMutablePath(), area = CGMutablePath()
            for r in runs {
                if mirrored {
                    let mid = h / 2, amp = h / 2 - 2
                    let t = r.map { CGPoint(x: $0.x, y: mid - max(0.04, $0.y) * amp) }
                    let b = r.map { CGPoint(x: $0.x, y: mid + max(0.04, $0.y) * amp) }
                    var a = AVSyncCurve.smooth(t)
                    AVSyncCurve.appendSmooth(&a, Array(b.reversed()))
                    a.closeSubpath()
                    area.addPath(a.cgPath)
                    top.addPath(AVSyncCurve.smooth(t).cgPath)
                    bottom.addPath(AVSyncCurve.smooth(b).cgPath)
                } else {
                    let base = h - 1.5, amp = h - 5
                    let pts = r.map { CGPoint(x: $0.x, y: base - $0.y * amp) }
                    let l = AVSyncCurve.smooth(pts)
                    var a = l
                    a.addLine(to: CGPoint(x: pts.last!.x, y: base))
                    a.addLine(to: CGPoint(x: pts[0].x, y: base))
                    a.closeSubpath()
                    area.addPath(a.cgPath)
                    top.addPath(l.cgPath)
                }
            }
            return (top, bottom, area)
        }
    }
}

/// 2.9.2: the face (green) and mouth (yellow) boxes on the picture, moved with a 0.15 s Core Animation ease.
struct AVSyncBoxesLayer: NSViewRepresentable {
    let face: CGRect?
    let mouth: CGRect?

    func makeNSView(context: Context) -> BoxesView { BoxesView() }
    func updateNSView(_ v: BoxesView, context: Context) { v.update(face: face, mouth: mouth) }

    final class BoxesView: NSView {
        private let faceL = CAShapeLayer(), mouthL = CAShapeLayer()
        private var face: CGRect?, mouth: CGRect?

        override init(frame: NSRect) {
            super.init(frame: frame)
            let root = CALayer()
            layer = root
            wantsLayer = true
            faceL.strokeColor = NSColor.systemGreen.cgColor; faceL.lineWidth = 2
            mouthL.strokeColor = NSColor.systemYellow.cgColor; mouthL.lineWidth = 1.5
            for l in [faceL, mouthL] { l.fillColor = nil; l.isHidden = true; root.addSublayer(l) }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// y down like the face/mouth rects and the curves: AppKit sets the hosted layer's flip from this
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            place(animate: false)
        }

        func update(face: CGRect?, mouth: CGRect?) {
            guard face != self.face || mouth != self.mouth else { return }
            self.face = face; self.mouth = mouth
            place(animate: true)
        }

        private func place(animate: Bool) {
            let w = bounds.width, h = bounds.height
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            for (l, r) in [(faceL, face), (mouthL, mouth)] {
                guard let r else {
                    CATransaction.begin(); CATransaction.setDisableActions(true); l.isHidden = true; CATransaction.commit()
                    continue
                }
                let f = CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)
                let wasHidden = l.isHidden
                if !animate || wasHidden {
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    l.frame = f; l.path = CGPath(rect: CGRect(origin: .zero, size: f.size), transform: nil); l.isHidden = false
                    CATransaction.commit()
                } else {
                    // frame animates (implicit); the path is redrawn at the new size and animates with it
                    l.frame = f
                    l.path = CGPath(rect: CGRect(origin: .zero, size: f.size), transform: nil)
                }
            }
            CATransaction.commit()
        }
    }
}
