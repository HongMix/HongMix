import AppKit
import SwiftUI

/// 3.0.2: asks before a click starts more than this Mac can encode. Only clicks ask: shortcuts, the API, Companion and
/// automatic starts go straight on. Nothing else waits for the answer, and the callout takes no keys.
final class EncodeWarning: ObservableObject {
    static let shared = EncodeWarning()
    enum Place: Hashable { case record, stream, tools, replay, replayModule, replayDelay, output(UUID) }
    struct Ask {
        let id = UUID()
        let place: Place, text: String, load: Double, hevc: Bool
        let over: () -> Bool, go: (Bool) -> Void
    }
    @Published private(set) var ask: Ask?
    private(set) var asked = 0      // questions so far (API)
    var testScale = 1.0             // QC hook "testencodeload": as if everything needed so much more
    fileprivate var shown: UUID?    // the callout that really is on the screen
    fileprivate weak var window: NSWindow?

    /// go(true) = start with HEVC, this once.
    func start(_ what: EncodeStart, at place: Place, _ e: SwitcherEngine, text: String, go: @escaping (Bool) -> Void) {
        if let ev = NSApp.currentEvent, ev.type == .keyDown || ev.type == .keyUp,
           ProcessInfo.processInfo.systemUptime - ev.timestamp < 0.5 { ask = nil; return go(false) }
        guard let load = e.encodeLoad(adding: what), load > EncodeLoad.limit else {
            ask = nil
            go(false)
            if e.isRunning(what), let m = e.sharedEncodeRisk(settings: false) { e.lastMessage = "⚠︎ " + m }
            return
        }
        // clicked again while it asks: the same question stays. A new one would never count as shown (the callout is drawn
        // once per place), so it would start by itself after 0.5 s.
        if let a = ask, a.place == place, a.text == text { return }
        let hevc = e.canStartInHEVC(what) && (e.encodeLoad(adding: what, hevc: true) ?? 9) <= EncodeLoad.limit
        let a = Ask(place: place, text: text, load: load, hevc: hevc,
                    over: { [weak e] in e.map { !$0.isRunning(what) } ?? false }, go: go)
        ask = a
        asked += 1
        // a click must never come to nothing: without a place to ask, start as before
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.ask?.id == a.id, self.shown != a.id else { return }
            self.answer(start: true)
        }
    }

    func answer(start: Bool, hevc: Bool = false) {
        guard let a = ask else { return }       // a second click finds nothing
        ask = nil
        if start { a.go(hevc) }
    }

    /// Quit, New Project, Open: the click no longer counts, whatever is answered there.
    func drop() { if ask != nil { ask = nil } }

    /// Once a second: gone when it was started another way. It stays when it fits by now (an export ended): the click would be lost,
    /// and nobody would notice that nothing records. Its window closed, minimized or hidden: nobody can
    /// answer any more. Closing a question is not a yes: nothing starts, and the status line says so.
    func refresh() {
        guard let a = ask else { return }
        if !a.over() { ask = nil } else if shown == a.id, window.map({ !$0.isVisible || $0.isMiniaturized }) ?? true {
            ask = nil
            SwitcherEngine.main?.lastMessage = L("시작하지 않았습니다: 인코더 한도 경고에 답하지 않고 창을 닫았습니다")
        }
    }
}

enum EncodeStart { case outputs([OutputChannel]), multiCorder, replay }

extension SwitcherEngine {
    private func job(_ c: OutputConfig, codec: String? = nil) -> EncodeLoad.Job? {
        guard c.kind == .stream || c.kind == .record else { return nil }       // also with "hardware" off: this build has no other H.264 / HEVC encoder
        let size: (Int, Int)
        if c.aspect != .original { size = ReframeGeometry.size(aspect: c.aspect, program: (format.width, format.height), height: c.reframeHeight) }
        else { size = OutputScaler.size(program: c.orientation.size(format.width, format.height), height: c.outHeight) }
        return .init(codec: codec ?? c.videoCodec, pixels: size.0 * size.1, fps: format.fps / Double(OutputScaler.divisor(c.fpsDivisor, programFPS: format.fps)))
    }
    /// Shared encode: outputs with the same key have one encoder together and count once.
    private func once(_ all: [(key: String?, job: EncodeLoad.Job?)], _ seen: inout Set<String>) -> [EncodeLoad.Job] {
        var jobs: [EncodeLoad.Job] = []
        for x in all {
            guard let j = x.job else { continue }
            if let k = x.key, !seen.insert(k).inserted { continue }
            jobs.append(j)
        }
        return jobs
    }
    /// An output that would be started now.
    private func planned(_ c: OutputConfig, codec: String? = nil) -> (key: String?, job: EncodeLoad.Job?) {
        var c = c
        if let codec { c.videoCodec = codec }
        return (OutputChannel.shareKey(c, format: format), job(c))
    }
    private func multiCorderJobs(_ codec: String?) -> [EncodeLoad.Job] {
        let n = inputs.filter { $0.multiCorder }.count
        return Array(repeating: .init(codec: codec ?? multiCorderSettings.videoCodec, pixels: format.width * format.height, fps: format.fps), count: n)
    }
    private func replayJobs() -> [EncodeLoad.Job] {
        let r = ReplayEngine.shared, f = ReplayEngine.recordFormat(format)
        let n = r.settings.slots.filter { $0.flatMap { input(withID: $0) } != nil }.count
        return Array(repeating: .init(codec: r.settings.codec, pixels: f.width * f.height, fps: f.fps, intra: true), count: n)
    }
    private func estimate(_ jobs: [EncodeLoad.Job]) -> Double? {
        EncodeLoad.estimate(jobs, on: EncoderTestRun.shared.speeds, side: SideScreen.shared.pixels).map { $0 * EncodeWarning.shared.testScale }
    }

    func isRunning(_ what: EncodeStart) -> Bool {
        switch what {
        case .outputs(let o): return o.allSatisfy(\.running)
        case .multiCorder: return multiCorderOn
        case .replay: return ReplayEngine.shared.recording
        }
    }

    /// What runs now plus `what`. apart: as after the shared encoder failed, one for each output.
    /// background: with the Telestrator clip and the 9:16 export being made.
    func encodeLoad(adding what: EncodeStart?, hevc: Bool = false, apart: Bool = false, background: Bool = true) -> Double? {
        var seen = Set<String>()
        var jobs = once(outputs.filter(\.running).map { (key: apart ? nil : $0.sharedEncoderKey, job: job($0.config, codec: $0.codecOnce)) }, &seen)
        if multiCorderOn { jobs += multiCorderJobs(multiCorderCodecOnce) }
        if ReplayEngine.shared.recording { jobs += replayJobs() }
        if background { for j in [Telestrator.job.withLock({ $0 }), ClipStudio.job.withLock({ $0 })] { if let j { jobs.append(j) } } }
        if let what, !isRunning(what) {
            switch what {
            case .outputs(let o): jobs += once(o.filter { !$0.running }.map { planned($0.config, codec: hevc && $0.config.videoCodec == "h264" ? "hevc" : nil) }, &seen)
            case .multiCorder: jobs += multiCorderJobs(hevc ? "hevc" : nil)
            case .replay: jobs += replayJobs()
            }
        }
        return estimate(jobs)
    }

    private var jobsOfSettings: [EncodeLoad.Job] { settingsJobs(apart: false) }
    private func settingsJobs(apart: Bool) -> [EncodeLoad.Job] {
        var seen = Set<String>()
        let all: [(key: String?, job: EncodeLoad.Job?)] = outputs.map { apart ? (key: nil, job: job($0.config)) : planned($0.config) }
        return once(all, &seen) + multiCorderJobs(nil) + replayJobs()
    }
    /// Shared encode fits, but the same outputs would not with an encoder each, which they get when the shared one fails.
    func sharedEncodeRisk(settings: Bool) -> String? {
        guard let l = settings ? encodeLoadOfSettings() : encodeLoad(adding: nil), l <= EncodeLoad.limit,
              let a = settings ? estimate(settingsJobs(apart: true)) : encodeLoad(adding: nil, apart: true), a > EncodeLoad.limit else { return nil }
        return Lf("함께 쓰는 인코더에 문제가 생기면 출력마다 따로 인코딩합니다. 그때는 예상 사용량이 %@여서 프레임이 빠질 수 있습니다.", EncodeLoadMeter.percent(a))
    }
    /// Everything in the settings at once.
    func encodeLoadOfSettings() -> Double? { estimate(jobsOfSettings) }
    /// ProRes is set somewhere, and this Mac (a base M1) has no hardware for it.
    var proResOnCPU: Bool { !ReplayCaps.proResHardware && jobsOfSettings.contains { $0.codec.hasPrefix("prores") } }

    /// Files only: the far end of a stream may not take HEVC, captions need H.264, and a new Replay format
    /// would throw away what Replay has recorded so far.
    func canStartInHEVC(_ what: EncodeStart) -> Bool {
        switch what {
        case .outputs(let o):
            let new = o.filter { !$0.running && $0.config.videoCodec == "h264" }
            return !new.isEmpty && new.allSatisfy { $0.config.kind == .record && !($0.config.ccEnabled && $0.config.ccSupported) }
        case .multiCorder: return multiCorderSettings.videoCodec == "h264"
        case .replay: return false
        }
    }

    // MARK: The buttons

    /// Start button of outputs of one kind in the bottom bar.
    func clickStart(kinds: [OutputKind], at place: EncodeWarning.Place) {
        func go(_ hevc: Bool) { for k in kinds { setOutputs(kind: k, running: true, hevcOnce: hevc) } }
        let new = outputs.filter { kinds.contains($0.config.kind) && !$0.config.returnFeed && !$0.running }
        guard let kind = kinds.first, kind == .record || kind == .stream, !new.isEmpty else { return go(false) }
        EncodeWarning.shared.start(.outputs(new), at: place, self, text: Self.startText(kind), go: go)
    }
    /// Start button of one output in the settings window.
    func clickStart(_ o: OutputChannel) {
        guard o.config.kind == .record || o.config.kind == .stream else { _ = startOutput(o); return }
        EncodeWarning.shared.start(.outputs([o]), at: .output(o.id), self, text: Self.startText(o.config.kind)) { [weak self] in _ = self?.startOutput(o, hevcOnce: $0) }
    }
    private static func startText(_ k: OutputKind) -> String {
        k == .record ? L("녹화를 켜면 이 맥의 한도를 넘습니다.") : L("스트림을 켜면 이 맥의 한도를 넘습니다.")
    }
    func clickStartMultiCorder() {
        let n = inputs.filter { $0.multiCorder }.count
        EncodeWarning.shared.start(.multiCorder, at: .tools, self,
                                   text: n == 1 ? L("MultiCorder 1개를 켜면 이 맥의 한도를 넘습니다.") : Lf("MultiCorder %@개를 켜면 이 맥의 한도를 넘습니다.", "\(n)")) { [weak self] in
            self?.startMultiCorder(codecOnce: $0 ? "hevc" : nil)
        }
    }
    func clickStartReplay(at place: EncodeWarning.Place, message: @escaping (String?) -> Void) {
        EncodeWarning.shared.start(.replay, at: place, self, text: L("리플레이 녹화를 켜면 이 맥의 한도를 넘습니다.")) { _ in
            message(ReplayEngine.shared.startRecording())
        }
    }
}

// MARK: - Callout

private struct EncodeWarningKey: PreferenceKey {
    static let defaultValue: [EncodeWarning.Place: Anchor<CGRect>] = [:]
    static func reduce(value: inout [EncodeWarning.Place: Anchor<CGRect>], nextValue: () -> [EncodeWarning.Place: Anchor<CGRect>]) {
        value.merge(nextValue()) { a, _ in a }
    }
}

private struct EncodeWarningSpot: ViewModifier {
    let place: EncodeWarning.Place, radius: CGFloat
    @ObservedObject private var warning = EncodeWarning.shared
    func body(content: Content) -> some View {
        let on = warning.ask?.place == place
        content
            .overlay {
                if on { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.orange, lineWidth: 2).allowsHitTesting(false) }
            }
            .anchorPreference(key: EncodeWarningKey.self, value: .bounds) { on ? [place: $0] : [:] }
    }
}

extension View {
    /// The button a warning points at.
    func encodeWarning(at place: EncodeWarning.Place, radius: CGFloat = 15) -> some View { modifier(EncodeWarningSpot(place: place, radius: radius)) }
    /// On the root of a window: draws the callout over everything, at its button. Nothing at all while there is none.
    func encodeWarningHost() -> some View {
        overlayPreferenceValue(EncodeWarningKey.self) { spots in
            if let a = EncodeWarning.shared.ask, let spot = spots[a.place] {
                GeometryReader { g in EncodeCallout(ask: a, button: g[spot], room: g.size) }
            }
        }
    }
}

/// Tells the warning which window its callout is in.
private struct WindowOf: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() { if let window { EncodeWarning.shared.window = window } }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

struct EncodeCallout: View {
    let ask: EncodeWarning.Ask, button: CGRect, room: CGSize
    static let width: CGFloat = 300

    var body: some View {
        let above = button.minY > 190           // the Replay window has its button at the top
        let x = min(max(8, button.midX - Self.width / 2), max(8, room.width - Self.width - 8))
        VStack(spacing: -1) {
            if !above { arrow(up: true, x: button.midX - x) }
            box
            if above { arrow(up: false, x: button.midX - x) }
        }
        .frame(width: Self.width)
        .offset(x: x, y: above ? button.minY - room.height - 3 : button.maxY + 3)
        .frame(width: room.width, height: room.height, alignment: above ? .bottomLeading : .topLeading)
        .background(WindowOf())
        .onAppear { EncodeWarning.shared.shown = ask.id }
        .onChange(of: ask.id) { _, id in EncodeWarning.shared.shown = id }
    }

    private func arrow(up: Bool, x: CGFloat) -> some View {
        Path { p in
            let c = min(max(18, x), Self.width - 18)
            p.move(to: CGPoint(x: c - 9, y: up ? 9 : 0)); p.addLine(to: CGPoint(x: c, y: up ? 0 : 9)); p.addLine(to: CGPoint(x: c + 9, y: up ? 9 : 0))
        }
        .fill(Color.orange).frame(width: Self.width, height: 9).allowsHitTesting(false)
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("이 조합은 프레임이 빠질 수 있습니다")).font(.system(size: 13, weight: .bold)).foregroundColor(Color(red: 1, green: 0.7, blue: 0.25))
            Text(ask.text).font(.system(size: 12)).foregroundColor(Color(white: 0.85))
            EncodeLoadMeter(load: ask.load)
            Text(Lf("예상 사용량 %@", EncodeLoadMeter.percent(ask.load))).font(.system(size: 11)).foregroundColor(Color(white: 0.65))
            if SideScreen.shared.pixels > 0 { Text(SideScreen.says).font(.system(size: 11)).foregroundColor(Color(red: 1, green: 0.7, blue: 0.25)) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                button(L("취소")) { EncodeWarning.shared.answer(start: false) }
                button(L("그래도 켜기")) { EncodeWarning.shared.answer(start: true) }
                if ask.hevc { button(L("HEVC로 켜기"), main: true) { EncodeWarning.shared.answer(start: true, hevc: true) } }
            }
            .padding(.top, 2)
            if ask.hevc { Text(L("이번만 HEVC로 녹화합니다. 저장된 설정은 그대로입니다.")).font(.system(size: 10)).foregroundColor(Color(white: 0.6)) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12).frame(width: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(red: 0.16, green: 0.17, blue: 0.19)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {}            // a click on the box must not reach the tile under it
    }

    private func button(_ t: String, main: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize().foregroundColor(.white)
                .padding(.horizontal, 10).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(main ? Color(red: 0.18, green: 0.44, blue: 0.88) : Color(white: 0.25)))
        }
        .buttonStyle(.plain).focusable(false)
    }
}

// MARK: - Settings windows

struct EncodeLoadMeter: View {
    let load: Double
    /// Never "85%" or "100%" for something above it, nor "100%" for 99.6: rounded up.
    static func percent(_ l: Double) -> String { "\(Int((l * 100 - 0.001).rounded(.up)))%" }
    static func says(_ l: Double) -> String { l > EncodeLoad.limit ? L("프레임이 빠집니다") : l > EncodeLoad.tight ? L("되지만 여유가 적습니다") : L("안정 범위입니다") }
    static func color(_ l: Double) -> Color {
        l > EncodeLoad.limit ? Color(red: 0.85, green: 0.2, blue: 0.17) : l > EncodeLoad.tight ? .orange : Color(red: 0.23, green: 0.47, blue: 0.86)        // not green: that is Preview
    }
    var body: some View {
        Capsule().fill(Color(white: 0.25)).frame(height: 8)
            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Self.color(load)).frame(width: g.size.width * min(1, load)) } }
            .accessibilityHidden(true)
    }
}

/// Recording, MultiCorder and Replay settings. Until the Encoding Test was run there is only its line.
struct EncodeLoadSection: View {
    @Environment(SwitcherEngine.self) var engine
    var body: some View {
        Ticker(every: 1) { _ in
            if let l = engine.encodeLoadOfSettings() {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("맥 압축 사용량")).font(.system(size: 12, weight: .semibold))
                    Text(L("지금 설정을 모두 켰을 때의 예상입니다.")).font(.caption).foregroundColor(.secondary)
                    EncodeLoadMeter(load: l)
                    Text(EncodeLoadMeter.percent(l) + " · " + EncodeLoadMeter.says(l))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let m = engine.sharedEncodeRisk(settings: true) { Text("⚠︎ " + m).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            if SideScreen.shared.pixels > 0 { Text("⚠︎ " + SideScreen.says).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            if engine.proResOnCPU {
                Text("⚠︎ " + L("이 맥에는 ProRes 하드웨어가 없어 CPU로 압축합니다. 위 예상에 들어 있지 않고, 여러 개를 켜면 프레임이 빠질 수 있습니다."))
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            EncoderTestRow()
        }
    }
}
