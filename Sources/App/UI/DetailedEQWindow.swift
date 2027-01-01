import AppKit
import SwiftUI

/// Detailed EQ window: one strip's parametric EQ (ParametricEQ.swift) on a graph with its live spectrum.
/// Opened from a strip's plugin settings (EQ tab › "Detailed EQ…") or Properties › Audio.
enum DetailedEQ {
    static let windowID = "detailedEQ"
    /// The strip shown: "bus:0" = Master, "bus:1…7" = buses A–G, "in:<UUID>" = an input.
    static let stripKey = "detailedEQStrip"
    static func ref(input id: UUID) -> String { "in:" + id.uuidString }
    static func ref(bus b: Int) -> String { "bus:\(b)" }
    /// Shows this strip in the window (set before opening it).
    /// `mirror`: it is a strip of the main Mac (kept in memory only; this Mac's own choice stays).
    static func select(_ ref: String, main mirror: MixerMirror? = nil) {
        let main = mirror == nil ? nil : ref
        if MixerMirror.shared.eqStrip != main { MixerMirror.shared.eqStrip = main }
        if mirror == nil { UserDefaults.standard.set(ref, forKey: stripKey) }
    }
    static let partCount = 6          // bands 1–4, high-pass (4), low-pass (5)

    static func bandColor(_ part: Int) -> Color {
        switch part {
        case 0: return Color(red: 1.00, green: 0.55, blue: 0.20)
        case 1: return Color(red: 0.98, green: 0.84, blue: 0.25)
        case 2: return Color(red: 0.35, green: 0.85, blue: 0.45)
        case 3: return Color(red: 0.35, green: 0.70, blue: 1.00)
        default: return Color(white: 0.78)
        }
    }
    static func partTitle(_ part: Int) -> String {
        switch part {
        case 4: return "HP"
        case 5: return "LP"
        default: return "\(part + 1)"
        }
    }
    static func typeTitle(_ t: EQBandType) -> String {
        switch t {
        case .bell: return L("벨")
        case .lowShelf: return L("로우 셸프")
        case .highShelf: return L("하이 셸프")
        }
    }
    static func hz(_ f: Float) -> String {
        f >= 1000 ? String(format: f >= 10000 ? "%.1fk" : "%.2fk", f / 1000) : String(format: "%.0f", f)
    }
}

// MARK: Spectrum feed (analysis queue)

/// Reads the watched strip's samples (EQSpectrumTap.ring), runs the FFT ~30 times a second on its own queue and
/// keeps the newest levels for the graph. Runs only while a detailed EQ window is open; the render thread
/// only copies samples into the ring, and only for the watched strip.
final class EQSpectrumFeed {
    static let shared = EQSpectrumFeed()
    private let queue = DispatchQueue(label: "HongMix.EQSpectrum", qos: .userInitiated)
    private var timer: DispatchSourceTimer?          // main
    private var opened = 0                           // main: windows shown (a rebuild can appear before the old one goes)
    private var wanted = (tap: 0, pre: false)        // main: the strip the editor shows (its onAppear can come first)
    private var away: (tap: Int, pre: Bool)?         // main: the strip a sub Mac's EQ window shows
    private let analyzer = SpectrumAnalyzer()       // queue
    private let chunkFrames = 2048
    private let scratch: UnsafeMutablePointer<Float> // queue
    private let lock = NSLock()
    private var latest: [Float]

    private init() {
        scratch = .allocate(capacity: 2048 * 2)
        latest = [Float](repeating: SpectrumAnalyzer.floorDB, count: analyzer.points)
    }

    var points: Int { analyzer.points }

    /// Newest smoothed levels (dBFS per display point). Main thread, for drawing.
    func snapshot() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    /// Main: a window appeared.
    func open() {
        opened += 1
        if timer != nil { if opened == 1 { tap(wanted.tap, wanted.pre) }; return }      // it ran for a sub Mac: this window goes first
        start(wanted.tap, wanted.pre)
    }

    /// Main: a sub Mac looks at this strip (nil = no longer). A window open on this Mac goes first.
    func remote(_ w: (tap: Int, pre: Bool)?) {
        away = w
        guard opened == 0 else { return }
        if let w { if timer == nil { start(w.tap, w.pre) } else { tap(w.tap, w.pre) } } else { stop() }
    }
    /// Main: what the sub Mac may show; nil = this Mac's own window looks at another strip.
    func remoteSnapshot() -> [Float]? {
        guard let away, opened == 0 || away == wanted else { return nil }
        return snapshot()
    }

    private func start(_ tapID: Int, _ pre: Bool) {
        _ = EQSpectrumTap.ring                     // created here, never on the render thread
        EQSpectrumTap.preEQ = pre
        EQSpectrumTap.watched = tapID
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Main: a window went away. The last one stops the tap (the render thread is back to one compare per strip).
    func close() {
        opened = max(0, opened - 1)
        guard opened == 0 else { return }
        if let away { tap(away.tap, away.pre) } else { stop() }
    }

    private func stop() {
        guard timer != nil else { return }
        EQSpectrumTap.watched = 0
        timer?.cancel()
        timer = nil
        queue.async { [self] in
            for _ in 0..<40 { analyzer.pushSilence(frames: 4096); analyzer.analyze() }
            lock.lock(); latest = analyzer.levels; lock.unlock()
        }
    }

    /// Main: which strip to listen to (its InputDSPState.tapID), before or after its EQ.
    func watch(_ tapID: Int, preEQ: Bool) {
        wanted = (tapID, preEQ)
        guard opened > 0 else { return }
        tap(tapID, preEQ)
    }

    private func tap(_ tapID: Int, _ preEQ: Bool) {
        _ = EQSpectrumTap.ring
        EQSpectrumTap.preEQ = preEQ
        EQSpectrumTap.watched = tapID
        // the previous strip's samples still in the ring are dropped (by the queue, the ring's only reader)
        queue.async { [self] in while EQSpectrumTap.ring.read(into: scratch, frames: chunkFrames) > 0 {} }
    }

    private func tick() {
        let ring = EQSpectrumTap.ring
        var got = 0
        while true {
            let n = ring.read(into: scratch, frames: chunkFrames)
            if n <= 0 { break }
            analyzer.push(stereo: scratch, frames: n)
            got += n
            if got > 48000 { break }
        }
        if got == 0 { analyzer.pushSilence(frames: 1600) }   // nothing playing: fall away, do not freeze
        let lv = analyzer.analyze()
        lock.lock(); latest = lv; lock.unlock()
    }
}

// MARK: Window

/// This Mac's strips, or the main Mac's when it was opened from an Audio Mixer window that operates it.
struct DetailedEQWindow: View {
    @ObservedObject private var link = MacLink.shared
    var body: some View {
        if MixerMirror.shared.eqStrip != nil, link.isRemote(.mixer) {
            let why = link.trouble(.mixer), up = why == nil
            VStack(spacing: 0) {
                Text(why ?? link.mainName).font(.system(size: 12, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 26)
                    .background(up ? Color(red: 0.08, green: 0.24, blue: 0.14) : Color(red: 0.32, green: 0.2, blue: 0.05))
                DetailedEQStrips().disabled(!up).opacity(up ? 1 : 0.5)
            }
            .environment(\.mixerMirror, MixerMirror.shared)
        } else {
            DetailedEQStrips()
                .onAppear { EQSpectrumFeed.shared.open() }
                .onDisappear { EQSpectrumFeed.shared.close() }
        }
    }
}

private struct DetailedEQStrips: View {
    @Environment(SwitcherEngine.self) private var own
    @Environment(\.mixerMirror) private var mirror
    private var engine: MixerDesk { mirror ?? own }
    @AppStorage(DetailedEQ.stripKey) private var ownRef = "bus:0"
    private var stripRef: String { mirror.map { $0.eqStrip ?? "bus:0" } ?? ownRef }

    private struct StripItem: Identifiable { let id: String; let title: String }

    /// Master, the buses in use, then the inputs with sound (as the mixer shows them).
    private var strips: [StripItem] {
        var s = [StripItem(id: DetailedEQ.ref(bus: 0), title: "Master")]
        for b in 1..<AudioMixer.busCount where engine.busInUse(b) {
            s.append(StripItem(id: DetailedEQ.ref(bus: b), title: engine.busSettings[b].title(b)))
        }
        for i in engine.inputs where i.hasAudio || i.id.uuidString == stripRef.dropFirst(3) {
            s.append(StripItem(id: DetailedEQ.ref(input: i.id), title: "\(engine.number(of: i))  \(i.name)"))
        }
        return s
    }

    private var input: InputSource? {
        guard stripRef.hasPrefix("in:") else { return nil }
        let id = String(stripRef.dropFirst(3))
        return engine.inputs.first { $0.id.uuidString == id }
    }

    private var bus: Int {
        guard stripRef.hasPrefix("bus:"), let b = Int(stripRef.dropFirst(4)), (0..<AudioMixer.busCount).contains(b) else { return 0 }
        return b
    }

    private var picker: AnyView {
        let items = strips
        let current = items.contains { $0.id == stripRef } ? stripRef : DetailedEQ.ref(bus: input == nil ? bus : 0)
        return AnyView(
            Picker("", selection: Binding(get: { current }, set: { if let mirror { mirror.eqStrip = $0 } else { ownRef = $0 } })) {
                ForEach(items) { Text($0.title).tag($0.id) }
            }
            .labelsHidden()
            .frame(width: 200)
            .help(L("채널"))
        )
    }

    var body: some View {
        Group {
            if let input {
                InputEQHost(input: input, picker: picker)
            } else {
                let b = bus
                DetailedEQEditor(fx: engine.bus(b, \.fx), tapID: mirror == nil ? own.audioMixer.busTapID(b) : 0, strip: DetailedEQ.ref(bus: b), picker: picker)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(Theme.window)
    }
}

/// An input's EQ (observed, so changes from its strip's sliders or the API show here too).
private struct InputEQHost: View {
    @ObservedObject var input: InputSource
    let picker: AnyView
    var body: some View {
        DetailedEQEditor(fx: $input.audioFX, tapID: input.dsp.tapID, strip: DetailedEQ.ref(input: input.id), picker: picker)
    }
}

/// The editor of one strip: top bar, graph, controls of the selected band.
struct DetailedEQEditor: View {
    @Binding var fx: AudioFX
    let tapID: Int
    let strip: String
    let picker: AnyView
    @Environment(\.mixerMirror) private var mirror
    @AppStorage("detailedEQPreSpectrum") private var preEQ = false
    /// 0–3 bands 1–4, 4 high-pass, 5 low-pass
    @ViewState private var selected = 0

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Theme.hairline).frame(height: 1)
            EQGraph(eq: $fx.eq, active: fx.eqOn, selected: $selected)
                .frame(minHeight: 300, maxHeight: .infinity)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            EQPartPanel(eq: $fx.eq, selected: $selected)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(spacing: 14) {
                Label(L("점을 끌면 주파수·게인"), systemImage: "hand.draw")
                Label(L("⌥ 드래그 또는 스크롤: 폭(Q)"), systemImage: "arrow.left.and.right")
                Label(L("더블클릭: 밴드 초기화"), systemImage: "arrow.counterclockwise")
                Label(L("HP/LP: 저역·고역 잘라내기"), systemImage: "line.diagonal")
                Spacer(minLength: 0)
                Text(L("파란 영역 = 지금 소리 (스펙트럼)")).foregroundColor(Color(red: 0.6, green: 0.8, blue: 1))
            }
            .font(.caption).foregroundColor(.secondary).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Theme.panel)
        }
        .onAppear { watch(preEQ) }
        .onChange(of: tapID) { _, _ in watch(preEQ) }
        .onChange(of: strip) { _, _ in if mirror != nil { watch(preEQ) } }
        .onChange(of: preEQ) { _, pre in watch(pre) }
        .onDisappear { mirror?.unwatchSpectrum(strip) }
    }

    private func watch(_ pre: Bool) {
        if let mirror { mirror.watchSpectrum(strip, pre: pre) } else { EQSpectrumFeed.shared.watch(tapID, preEQ: pre) }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(L("상세 EQ")).font(.headline)
            picker
            Toggle(L("EQ 사용"), isOn: $fx.eqOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(fx.eqOn ? L("EQ 켜짐 — 끄면 바이패스") : L("EQ 꺼짐 (바이패스) — 켜야 소리에 적용됩니다"))
            Spacer()
            Text(L("스펙트럼")).foregroundColor(.secondary)
            Picker("", selection: $preEQ) {
                Text(L("EQ 전")).tag(true)
                Text(L("EQ 후")).tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 130)
            Button(L("기본값으로")) { fx.eq = ParametricEQ() }
                .help(L("모든 밴드와 필터를 처음 값으로"))
                .disabled(fx.eq == ParametricEQ())
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.panel)
    }
}

// MARK: Graph

/// Frequency (log, 20 Hz–20 kHz) and gain (±18 dB) ↔ points in the graph.
struct EQGraphMap {
    let size: CGSize
    static let maxDB: Double = 18
    private static let lf0 = log10(20.0), lfSpan = log10(20000.0) - log10(20.0)
    private var plotH: Double { max(1, Double(size.height) - 20) }     // the bottom 20 pt hold the Hz labels
    func x(_ f: Double) -> CGFloat { CGFloat((log10(max(1, f)) - Self.lf0) / Self.lfSpan * Double(size.width)) }
    func freq(_ x: CGFloat) -> Double { pow(10, Self.lf0 + Double(x) / Double(max(1, size.width)) * Self.lfSpan) }
    func y(_ db: Double) -> CGFloat { CGFloat(plotH / 2 - db / Self.maxDB * (plotH / 2 - 12)) }
    func db(_ y: CGFloat) -> Double { (plotH / 2 - Double(y)) / (plotH / 2 - 12) * Self.maxDB }
    /// Spectrum: −90…0 dBFS over the plot height.
    func ySpectrum(_ db: Float) -> CGFloat { CGFloat(plotH * (1 - Double(max(-90, min(0, db)) + 90) / 90)) }
    var plotBottom: CGFloat { CGFloat(plotH) }
}

struct EQGraph: View {
    @Binding var eq: ParametricEQ
    let active: Bool
    @Binding var selected: Int
    @ViewState private var dragging: DragStart? = nil
    @ViewState private var lastClick: (part: Int, at: Date)? = nil

    struct DragStart {
        let part: Int               // -1: started on empty space
        let freq: Double, gain: Double, q: Float
        var moved = false
    }

    var body: some View {
        GeometryReader { geo in
            let map = EQGraphMap(size: geo.size)
            ZStack {
                EQGridLayer()
                EQSpectrumLayer()
                curveLayer(map)
                ScrollCatcher { dy, precise in scrollQ(dy, precise: precise) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in dragChanged(v, map) }.onEnded { v in dragEnded(v) })
        }
        .background(Color(white: 0.055))
        .clipped()
        .help(L("드래그: 주파수·게인 · ⌥드래그 또는 스크롤: Q · 더블클릭: 밴드 초기화"))
    }

    // the EQ curve and the nodes: redrawn only when the EQ or the selection changes
    private func curveLayer(_ map: EQGraphMap) -> some View {
        let eq = self.eq, sel = selected, on = active
        let resp = eq.response()
        return Canvas { ctx, size in
            let steps = max(64, Int(size.width / 3))
            let zeroY = map.y(0)
            // selected band alone: a light fill
            if sel < 4 ? eq[sel].on : (sel == 4 ? eq.hpOn : eq.lpOn) {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: zeroY))
                for i in 0...steps {
                    let x = CGFloat(i) / CGFloat(steps) * size.width
                    p.addLine(to: CGPoint(x: x, y: map.y(max(-30, resp.partDB(sel, at: map.freq(x))))))
                }
                p.addLine(to: CGPoint(x: size.width, y: zeroY))
                p.closeSubpath()
                ctx.fill(p, with: .color(DetailedEQ.bandColor(sel).opacity(0.16)))
            }
            // the summed response
            var curve = Path()
            for i in 0...steps {
                let x = CGFloat(i) / CGFloat(steps) * size.width
                let pt = CGPoint(x: x, y: map.y(max(-30, resp.db(at: map.freq(x)))))
                if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: size.width, y: zeroY))
            fill.addLine(to: CGPoint(x: 0, y: zeroY))
            fill.closeSubpath()
            let tint = on ? Color(red: 0.45, green: 0.75, blue: 1.0) : Color(white: 0.55)
            ctx.fill(fill, with: .color(tint.opacity(0.14)))
            ctx.stroke(curve, with: .color(tint.opacity(on ? 1 : 0.6)), lineWidth: 2)
            // nodes
            for part in 0..<DetailedEQ.partCount {
                let c = nodePoint(part, eq, map)
                let isOn = part < 4 ? eq[part].on : (part == 4 ? eq.hpOn : eq.lpOn)
                let r: CGFloat = part == sel ? 11 : 9
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                let col = DetailedEQ.bandColor(part)
                if isOn {
                    ctx.fill(Path(ellipseIn: rect), with: .color(col.opacity(on ? 0.95 : 0.5)))
                } else {
                    ctx.fill(Path(ellipseIn: rect), with: .color(Color.black.opacity(0.6)))
                    ctx.stroke(Path(ellipseIn: rect), with: .color(col.opacity(0.6)), lineWidth: 1.2)
                }
                if part == sel { ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(.white.opacity(0.85)), lineWidth: 1.5) }
                ctx.draw(Text(DetailedEQ.partTitle(part)).font(.system(size: part < 4 ? 10 : 8, weight: .heavy))
                            .foregroundColor(isOn ? .black : col), at: c)
            }
            if !on {
                ctx.draw(Text(L("EQ 꺼짐 (바이패스) — 위 'EQ 사용'을 켜야 소리에 적용됩니다")).font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color.orange.opacity(0.9)),
                         at: CGPoint(x: size.width / 2, y: 18))
            }
        }
        .allowsHitTesting(false)
    }

    private func nodePoint(_ part: Int, _ eq: ParametricEQ, _ map: EQGraphMap) -> CGPoint {
        switch part {
        case 4: return CGPoint(x: map.x(Double(eq.hpFreq)), y: map.y(0))
        case 5: return CGPoint(x: map.x(Double(eq.lpFreq)), y: map.y(0))
        default: return CGPoint(x: map.x(Double(eq[part].freq)), y: map.y(Double(EQBand.clamp(eq[part].gain, EQBand.gainRange))))
        }
    }

    private func hit(_ p: CGPoint, _ map: EQGraphMap) -> Int {
        var best = -1, bestD: CGFloat = 16
        // the selected node first when nodes overlap
        for part in [selected] + (0..<DetailedEQ.partCount).filter({ $0 != selected }) {
            let c = nodePoint(part, eq, map)
            let d = hypot(c.x - p.x, c.y - p.y)
            if d < bestD - 0.5 { best = part; bestD = d }
        }
        return best
    }

    private func dragChanged(_ v: DragGesture.Value, _ map: EQGraphMap) {
        if dragging == nil {
            let part = hit(v.startLocation, map)
            if part >= 0 { selected = part }
            let f: Double, g: Double, q: Float
            switch part {
            case 4: f = Double(eq.hpFreq); g = 0; q = 1
            case 5: f = Double(eq.lpFreq); g = 0; q = 1
            case 0...3: f = Double(eq[part].freq); g = Double(eq[part].gain); q = eq[part].q
            default: f = 1000; g = 0; q = 1
            }
            dragging = DragStart(part: part, freq: f, gain: g, q: q)
        }
        guard var d = dragging, d.part >= 0 else { return }
        let dx = v.translation.width, dy = v.translation.height
        if !d.moved && hypot(dx, dy) < 2 { return }
        if !d.moved { d.moved = true; dragging = d }
        var e = eq
        let newFreq = Float(min(20000, max(20, map.freq(map.x(d.freq) + dx))))
        switch d.part {
        case 4: e.hpOn = true; e.hpFreq = newFreq
        case 5: e.lpOn = true; e.lpFreq = newFreq
        default:
            var b = e[d.part]
            b.on = true
            if NSEvent.modifierFlags.contains(.option) {
                b.q = d.q * Float(pow(2, -Double(dy) / 80))      // up = narrower
            } else {
                b.freq = newFreq
                b.gain = Float((map.db(map.y(d.gain) + dy) * 10).rounded() / 10)
            }
            e[d.part] = b.clamped
        }
        if e != eq { eq = e }
    }

    private func dragEnded(_ v: DragGesture.Value) {
        defer { dragging = nil }
        guard let d = dragging, d.part >= 0, !d.moved else { return }
        // a click on a node: twice quickly = put that band back to its starting values
        if let last = lastClick, last.part == d.part, Date().timeIntervalSince(last.at) < NSEvent.doubleClickInterval {
            resetPart(d.part)
            lastClick = nil
        } else {
            lastClick = (d.part, Date())
        }
    }

    private func resetPart(_ part: Int) {
        var e = eq
        let d = ParametricEQ()
        switch part {
        case 4: e.hpOn = false; e.hpFreq = d.hpFreq; e.hpSlope = d.hpSlope
        case 5: e.lpOn = false; e.lpFreq = d.lpFreq; e.lpSlope = d.lpSlope
        default: e[part] = ParametricEQ.defaultBand(part)
        }
        eq = e
    }

    private func scrollQ(_ dy: CGFloat, precise: Bool) {
        guard selected < 4, dy != 0 else { return }
        var b = eq[selected]
        b.q *= Float(exp(Double(dy) * (precise ? 0.01 : 0.08)))
        eq[selected] = b.clamped
    }
}

/// Grid and labels (static: drawn again only on resize).
private struct EQGridLayer: View {
    var body: some View {
        Canvas { ctx, size in
            let map = EQGraphMap(size: size)
            let line = Color.white.opacity(0.07), strong = Color.white.opacity(0.16)
            let label = Color(white: 0.55)
            for f in [20.0, 30, 40, 50, 60, 70, 80, 90, 100, 200, 300, 400, 500, 600, 700, 800, 900,
                      1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000, 20000] {
                let x = map.x(f)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: map.plotBottom))
                ctx.stroke(p, with: .color(line), lineWidth: 1)
            }
            for (f, t) in [(50.0, "50"), (100, "100"), (200, "200"), (500, "500"), (1000, "1k"), (2000, "2k"), (5000, "5k"), (10000, "10k")] {
                let x = map.x(f)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: map.plotBottom))
                ctx.stroke(p, with: .color(strong), lineWidth: 1)
                ctx.draw(Text(t).font(.system(size: 10).monospacedDigit()).foregroundColor(label),
                         at: CGPoint(x: x, y: map.plotBottom + 10))
            }
            for db in stride(from: -18.0, through: 18.0, by: 6) {
                let y = map.y(db)
                var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(db == 0 ? Color.white.opacity(0.28) : line), lineWidth: 1)
                ctx.draw(Text(db > 0 ? "+\(Int(db))" : "\(Int(db))").font(.system(size: 9).monospacedDigit()).foregroundColor(label),
                         at: CGPoint(x: size.width - 6, y: y - 7), anchor: .trailing)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The live spectrum: the only part redrawn ~30 times a second.
private struct EQSpectrumLayer: View {
    @Environment(\.mixerMirror) private var mirror
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            // a new value each tick: the drawing below depends on it, so it is redrawn
            EQSpectrumCanvas(lv: mirror?.spectrum ?? EQSpectrumFeed.shared.snapshot())
        }
        .allowsHitTesting(false)
    }
}

private struct EQSpectrumCanvas: View, Equatable {
    let lv: [Float]
    var body: some View {
        Canvas { ctx, size in
            guard lv.count > 1 else { return }
            let map = EQGraphMap(size: size)
            let bottom = map.plotBottom
            var p = Path()
            p.move(to: CGPoint(x: 0, y: bottom))
            for (i, db) in lv.enumerated() {
                let f = SpectrumAnalyzer.frequency(ofPoint: i, points: lv.count)
                p.addLine(to: CGPoint(x: map.x(f), y: map.ySpectrum(db)))
            }
            var top = p                           // the outline alone (bright), over the filled area (soft)
            p.addLine(to: CGPoint(x: size.width, y: bottom))
            p.closeSubpath()
            ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(red: 0.45, green: 0.7, blue: 1).opacity(0.42),
                                                                Color(red: 0.45, green: 0.7, blue: 1).opacity(0.06)]),
                                              startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: bottom)))
            top.addLine(to: CGPoint(x: size.width, y: bottom))
            ctx.stroke(top, with: .color(Color(red: 0.6, green: 0.8, blue: 1).opacity(0.7)), lineWidth: 1)
        }
    }
}

/// Catches only the scroll wheel over the graph (Q of the selected band); clicks and drags pass through.
private struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    final class View: NSView {
        var onScroll: ((CGFloat, Bool) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
        override func scrollWheel(with event: NSEvent) {
            onScroll?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
        }
    }

    func makeNSView(context: Context) -> View {
        let v = View()
        v.onScroll = onScroll
        return v
    }

    func updateNSView(_ v: View, context: Context) { v.onScroll = onScroll }
}

// MARK: Band controls

/// Controls of the selected band (or high-/low-pass), under the graph.
struct EQPartPanel: View {
    @Binding var eq: ParametricEQ
    @Binding var selected: Int

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            HStack(spacing: 4) {
                ForEach([4, 0, 1, 2, 3, 5], id: \.self) { part in partButton(part) }
            }
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 44)
            if selected < 4 { bandControls(selected) } else { passControls(lowCut: selected == 4) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 76)
        .background(Theme.panel)
    }

    private func isOn(_ part: Int) -> Bool { part < 4 ? eq[part].on : (part == 4 ? eq.hpOn : eq.lpOn) }

    private func partButton(_ part: Int) -> some View {
        let col = DetailedEQ.bandColor(part)
        return Button { selected = part } label: {
            Text(DetailedEQ.partTitle(part))
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(isOn(part) ? .black : col)
                .frame(width: 30, height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(isOn(part) ? col : Color.black.opacity(0.4)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected == part ? Color.white : col.opacity(0.5),
                                                                  lineWidth: selected == part ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .help(part == 4 ? L("로우 컷") : part == 5 ? L("하이 컷") : Lf("밴드 %@", "\(part + 1)"))
    }

    private func band(_ i: Int) -> Binding<EQBand> {
        Binding(get: { eq[i] }, set: { eq[i] = $0.clamped })
    }

    @ViewBuilder private func bandControls(_ i: Int) -> some View {
        let b = band(i)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("켜기"), isOn: b.on)
            Picker("", selection: b.type) {
                ForEach(EQBandType.allCases, id: \.self) { Text(DetailedEQ.typeTitle($0)).tag($0) }
            }
            .labelsHidden().frame(width: 110)
        }
        freqControl(b.freq)
        ParamControl(title: L("게인"), value: b.gain, range: EQBand.gainRange, unit: "dB", reset: 0)
        ParamControl(title: "Q", value: b.q, range: EQBand.qRange, unit: "",
                     reset: ParametricEQ.defaultBand(i).q, logScale: true)
        Button(L("밴드 초기화")) { eq[i] = ParametricEQ.defaultBand(i) }
            .disabled(eq[i] == ParametricEQ.defaultBand(i))
    }

    @ViewBuilder private func passControls(lowCut: Bool) -> some View {
        let on = lowCut ? $eq.hpOn : $eq.lpOn
        let freq = lowCut ? $eq.hpFreq : $eq.lpFreq
        let slope = lowCut ? $eq.hpSlope : $eq.lpSlope
        VStack(alignment: .leading, spacing: 6) {
            Toggle(lowCut ? L("로우 컷") : L("하이 컷"), isOn: on)
            Picker("", selection: slope) {
                Text("12 dB/oct").tag(12)
                Text("24 dB/oct").tag(24)
            }
            .labelsHidden().frame(width: 110)
            .help(L("기울기"))
        }
        freqControl(Binding(get: { freq.wrappedValue }, set: { freq.wrappedValue = EQBand.clamp($0, ParametricEQ.passFreqRange) }))
    }

    private func freqControl(_ v: Binding<Float>) -> some View {
        ParamControl(title: L("주파수"), value: v, range: EQBand.freqRange, unit: "Hz", reset: nil, logScale: true)
    }
}

/// One value: title, slider (log for frequency and Q), number field.
private struct ParamControl: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let unit: String
    var reset: Float? = nil
    var logScale = false

    private var slider: Binding<Double> {
        Binding(get: {
            logScale ? log10(Double(max(range.lowerBound, value))) : Double(value)
        }, set: { s in
            let v = Float(logScale ? pow(10, s) : s)
            value = EQBand.clamp(v, range)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title).font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 2)
                TextField("", value: Binding(get: { Double(value) }, set: { value = EQBand.clamp(Float($0), range) }),
                          format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 64)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundColor(.secondary) }
            }
            let lo = logScale ? log10(Double(range.lowerBound)) : Double(range.lowerBound)
            let hi = logScale ? log10(Double(range.upperBound)) : Double(range.upperBound)
            Slider(value: slider, in: lo...hi)
                .controlSize(.small)
                .contextMenu { if let reset { Button(L("초기값")) { value = reset } } }
        }
        .frame(width: 150)
    }
}

/// The strip's EQ curve, small and read-only (FX › EQ popover): the same curve and band colours as the detailed
/// window, so the two views read as one EQ.
struct EQMiniGraph: View {
    let eq: ParametricEQ
    let active: Bool

    var body: some View {
        Canvas { ctx, size in
            let map = EQGraphMap(size: CGSize(width: size.width, height: size.height + 20))   // no Hz label strip
            for f in [100.0, 1000, 10000] {
                var g = Path(); g.move(to: CGPoint(x: map.x(f), y: 0)); g.addLine(to: CGPoint(x: map.x(f), y: size.height))
                ctx.stroke(g, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
            }
            var z = Path(); z.move(to: CGPoint(x: 0, y: map.y(0))); z.addLine(to: CGPoint(x: size.width, y: map.y(0)))
            ctx.stroke(z, with: .color(Color.white.opacity(0.18)), lineWidth: 1)
            var p = Path()
            let resp = eq.response()
            let steps = max(48, Int(size.width / 3))
            for i in 0...steps {
                let x = CGFloat(i) / CGFloat(steps) * size.width
                let y = map.y(max(-EQGraphMap.maxDB, min(EQGraphMap.maxDB, resp.db(at: map.freq(x)))))
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(p, with: .color(Color.white.opacity(active ? 0.9 : 0.35)), lineWidth: 1.5)
            for part in 0..<4 where eq[part].on {
                let b = eq[part]
                let c = CGPoint(x: map.x(Double(b.freq)), y: map.y(Double(b.gain)))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)),
                         with: .color(DetailedEQ.bandColor(part).opacity(active ? 1 : 0.45)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.055)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
