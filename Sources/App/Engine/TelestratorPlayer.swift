import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import Metal
import QuartzCore

/// Draws the ink the way the presenter's page does (TelestratorPage: keep both in step), at the program's own size.
enum TeleInk {
    static func color(_ n: String, _ a: CGFloat = 1) -> CGColor {
        switch n {
        case "red": CGColor(srgbRed: 1, green: 0.231, blue: 0.188, alpha: a)
        case "blue": CGColor(srgbRed: 0.118, green: 0.655, blue: 1, alpha: a)
        case "white": CGColor(srgbRed: 1, green: 1, blue: 1, alpha: a)
        default: CGColor(srgbRed: 1, green: 0.831, blue: 0, alpha: a)
        }
    }
    private static let edge = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
    private static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// Drawn around something or dragged across it: both give the box; a tap gives a standard size.
    static func oval(_ s: TeleStroke, _ W: CGFloat, _ H: CGFloat) -> CGRect {
        let x = s.pts.map { $0[0] * W }, y = s.pts.map { $0[1] * H }
        let l = x.min() ?? 0, r = x.max() ?? 0, t = y.min() ?? 0, b = y.max() ?? 0
        var rx = (r - l) / 2, ry = (b - t) / 2
        if max(rx, ry) < H * 0.025 { rx = H * 0.13; ry = rx }
        rx = max(rx, H * 0.02); ry = max(ry, H * 0.02)
        return CGRect(x: (l + r) / 2 - rx, y: (t + b) / 2 - ry, width: rx * 2, height: ry * 2)
    }

    /// `c`: y down. `part` 0…1: how much of the drawing is there (a kept drawing writes itself again).
    static func paint(_ c: CGContext, _ W: CGFloat, _ H: CGFloat, _ list: [TeleStroke], part: Double = 1) {
        func f(_ i: Int) -> CGFloat { CGFloat(max(0, min(1, part * Double(list.count) - Double(i)))) }
        let spots = list.enumerated().filter { $0.element.tool == .spot && f($0.offset) > 0 }
        if let first = spots.first {
            c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.66 * f(first.offset)))
            c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            c.setBlendMode(.destinationOut)
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
            for s in spots {
                let r = oval(s.element, W, H)
                c.saveGState(); c.translateBy(x: r.midX, y: r.midY); c.scaleBy(x: r.width / 2, y: r.height / 2)
                c.drawRadialGradient(g, startCenter: .zero, startRadius: 0.84, endCenter: .zero, endRadius: 1.08, options: .drawsBeforeStartLocation)
                c.restoreGState()
            }
            c.setBlendMode(.normal)
        }
        c.setLineCap(.round); c.setLineJoin(.round)
        for (i, s) in list.enumerated() where s.tool != .spot && f(i) > 0 { stroke(c, W, H, s, f(i)) }
    }

    private static func stroke(_ c: CGContext, _ W: CGFloat, _ H: CGFloat, _ s: TeleStroke, _ part: CGFloat) {
        let w = H * 0.011, col = color(s.color)
        func twice(_ p: CGPath) {
            for (color, width) in [(edge, w * 1.7), (col, w)] { c.setStrokeColor(color); c.setLineWidth(width); c.addPath(p); c.strokePath() }
        }
        if s.tool == .circle {
            let r = oval(s, W, H), p = CGMutablePath()
            p.addArc(center: .zero, radius: 1, startAngle: -1.9, endAngle: -1.9 + 2 * .pi * part, clockwise: false,
                     transform: CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: r.width / 2, y: r.height / 2))
            return twice(p)
        }
        var p = s.pts.map { CGPoint(x: $0[0] * W, y: $0[1] * H) }
        guard var a = p.first, let b = p.last else { return }
        if s.tool != .pen {
            let len = zip(p, p.dropFirst()).reduce(0) { $0 + dist($1.0, $1.1) }
            if s.tool == .line || len < 1.07 * dist(a, b) {        // nearly straight = straight
                p = (0..<25).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / 24, y: a.y + (b.y - a.y) * CGFloat($0) / 24) }
            }
        }
        p = Array(p.prefix(max(1, Int((CGFloat(p.count) * part).rounded(.up)))))
        a = p[0]
        var head: [CGPoint] = []
        if s.tool == .arrow, let tip = p.last, dist(a, tip) > w * 3 {
            let size = w * 5.2
            var i = p.count - 1
            while i > 0, dist(p[i], tip) < size { i -= 1 }
            let k = atan2(tip.y - p[i].y, tip.x - p[i].x)
            func at(_ d: CGFloat, _ o: CGFloat) -> CGPoint { CGPoint(x: tip.x - cos(k) * d - sin(k) * o, y: tip.y - sin(k) * d + cos(k) * o) }
            head = [tip, at(size, size * 0.56), at(size * 0.78, 0), at(size, -size * 0.56)]
            p = Array(p.prefix(i + 1)) + [at(size * 0.8, 0)]
        }
        let line = CGMutablePath()
        line.move(to: a)
        if p.count > 2 { for i in 1..<(p.count - 1) { line.addQuadCurve(to: CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2), control: p[i]) } }
        line.addLine(to: p[p.count - 1])
        twice(line)
        if !head.isEmpty {
            c.setStrokeColor(edge); c.setLineWidth(w * 0.7); c.addLines(between: head); c.closePath(); c.strokePath()
            c.setFillColor(col); c.addLines(between: head); c.closePath(); c.fillPath()
        }
    }

    static func laser(_ c: CGContext, _ W: CGFloat, _ H: CGFloat, _ trail: [(p: [Double], at: Double)], _ color: String) {
        for (i, t) in trail.enumerated() {
            let q = CGFloat(i + 1) / CGFloat(trail.count), r = H * 0.016 * (0.3 + 0.7 * q)
            c.setFillColor(Self.color(color, i == trail.count - 1 ? 1 : q * 0.5))
            c.fillEllipse(in: CGRect(x: t.p[0] * W - r, y: t.p[1] * H - r, width: r * 2, height: r * 2))
        }
    }
}

/// Plays the fragments and draws on them, one picture per program frame, for every Telestrator input.
/// Everything here lives on `q`; the render thread only calls tick(), which neither allocates nor waits.
final class TelePlayer: @unchecked Sendable {
    static let shared = TelePlayer()
    struct Clip { var work: TeleReader; var smooth: TeleReader?; var audio: Data?; var fps: Double; var end: Double }

    let q = DispatchQueue(label: "hongmix.telestrator", qos: .userInteractive)
    private let ticks: DispatchSourceUserDataAdd
    private var clips: [UUID: Clip] = [:]
    private var outs: [ObjectIdentifier: InputSource] = [:]
    private var format = VideoFormat.defaultFormat
    private var pool: CVPixelBufferPool?, blendPool: CVPixelBufferPool?, inkPool: CVPixelBufferPool?
    private let ci: CIContext = {
        let o: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false]
        return MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: o) } ?? CIContext(options: o)
    }()
    private lazy var blender = FrameBlender()

    private(set) var transport = TeleTransport()
    private var strokes: [TeleStroke] = [], inkVersion = 0
    private var ink: CVPixelBuffer?, inkKey = ""
    private var old: (CVPixelBuffer, at: Double)?       // a cleared drawing fades
    private var revealAt: Double?
    private var trail: [(p: [Double], at: Double)] = [], laserOn = false, laserColor = "white"
    private var locked = false
    private var asked: TeleMessage?                     // the last "play": a clip that opens later still gets shown
    private var shown = ""
    private var soundAt: Int?                           // next sample to write, nil = silent
    private var soundRest = 0.0
    private(set) var stats = (frames: 0, slow: 0, worst: 0.0)

    private init() {
        ticks = DispatchSource.makeUserDataAddSource(queue: q)
        ticks.setEventHandler { [weak self] in guard let self else { return }; self.draw(Int(self.ticks.data)) }
        ticks.resume()
    }

    /// Render thread, once per program frame.
    func tick() { ticks.add(data: 1) }

    // MARK: from the main thread

    func add(_ i: InputSource) { q.async { self.outs[ObjectIdentifier(i)] = i; self.shown = "" } }
    func remove(_ i: InputSource) { q.async { self.outs[ObjectIdentifier(i)] = nil } }
    func set(format f: VideoFormat) {
        q.async { if f != self.format { self.format = f; self.pool = nil; self.blendPool = nil; self.inkPool = nil; self.ink = nil; self.inkKey = ""; self.old = nil; self.shown = "" } }
    }
    func set(_ id: UUID, _ c: Clip?) { q.async { 
            self.clips[id] = c; self.shown = ""
            if c == nil { self.transport.drop(id) } else if let m = self.asked, m.panes?.contains(where: { $0.id == id }) == true, !self.transport.panes.contains(where: { $0.id == id }) {
                _ = self.transport.apply(m.panes ?? [], playing: m.playing ?? false, rate: m.rate ?? 1, clips: self.info)
            }
        }
    }
    func set(_ id: UUID, end: Double) { q.async { self.clips[id]?.end = end } }
    func set(_ id: UUID, smooth: TeleReader) { q.async { self.clips[id]?.smooth = smooth; self.warm([id]) } }
    func set(locked on: Bool) { q.async { self.locked = on; self.laserOff() } }
    func clearInk() { q.async { self.setInk([]); self.laserOff() } }
    /// The presenter's connection is gone: the last picture stays, a pointer nobody holds does not.
    func pointerOff() { q.async { self.laserOff() } }
    private func laserOff() { laserOn = false; trail = [] }
    /// Moving on screen right now (background work waits).
    var busy: Bool { q.sync { transport.playing } }

    /// Whether one of these clips is in the picture now (answers on the player's queue).
    func shows(_ ids: Set<UUID>, _ then: @escaping (Bool) -> Void) { q.async { then(self.transport.panes.contains { ids.contains($0.id) }) } }

    /// What is on now, for a page that opens (reloaded, or another tablet): it goes on from here instead of starting over.
    func now(same: Bool, _ send: @escaping (String) -> Void) {
        q.async {
            struct Now: Encodable { var op = "now"; var same: Bool; var panes: [TeleMessage.Pane]; var playing: Bool; var rate: Double; var strokes: [TeleStroke] }
            let n = Now(same: same, panes: self.transport.panes.map { .init(id: $0.id, t: $0.pos) }, playing: self.transport.playing, rate: self.transport.rate, strokes: self.strokes)
            if let d = try? JSONEncoder().encode(n) { send(String(decoding: d, as: UTF8.self)) }
        }
    }

    // MARK: from the presenter's page

    /// `hold`: called when the page must take over our positions (a stop).
    func apply(_ m: TeleMessage, hold: @escaping ([Double]) -> Void) {
        q.async {
            guard !self.locked else { return }
            switch m.op {
            case "play":
                self.asked = m
                let was = self.transport.playing, had = Set(self.transport.panes.map(\.id))
                if self.transport.apply(m.panes ?? [], playing: m.playing ?? false, rate: m.rate ?? 1, clips: self.info) { hold(self.transport.panes.map(\.pos)) }
                let on = Set(self.transport.panes.map(\.id))
                if on != had { for (id, c) in self.clips where !on.contains(id) { c.work.rest(); c.smooth?.rest() }; self.warm(on.subtracting(had)) }
                if !was || !self.transport.playing || self.transport.rate != 1 { self.silence() }
            case "ink":
                self.setInk(TeleStroke.clean(m.strokes ?? []))
                self.revealAt = m.reveal == true && !self.strokes.isEmpty ? CACurrentMediaTime() : nil
            case "pts":             // the line being drawn: only what is new
                guard var s = self.strokes.last, let n = m.from, n > 0, n <= s.pts.count,
                      let add = TeleStroke(tool: s.tool, color: s.color, pts: m.pts ?? []).clean else { return }
                s.pts = Array((s.pts.prefix(n) + add.pts).prefix(TeleStroke.maxPoints))
                self.strokes[self.strokes.count - 1] = s; self.inkVersion += 1
            case "laser":
                self.laserColor = m.color ?? "white"
                if let p = m.p.flatMap({ TeleStroke(tool: .pen, color: "white", pts: [$0]).clean?.pts.first }) { self.trail.append((p, CACurrentMediaTime())); self.laserOn = true } else { self.laserOn = false }
                if self.trail.count > 200 { self.trail.removeFirst(self.trail.count - 200) }
            default: break
            }
        }
    }

    /// Opens the slow-motion frames of a clip that is on, so pressing play at half speed does not wait for a decoder.
    private func warm(_ ids: Set<UUID>) {
        for p in transport.panes where ids.contains(p.id) { if let s = clips[p.id]?.smooth, let i = TeleMath.index(s.times, at: p.pos) { _ = s.frame(i) } }
    }

    private func info(_ id: UUID) -> TeleTransport.Clip? { clips[id].map { .init(fps: $0.fps, end: max(0, $0.end - 0.5 / max(1, $0.fps))) } }

    private func setInk(_ l: [TeleStroke]) {
        if l.isEmpty, !strokes.isEmpty, let ink { old = (ink, CACurrentMediaTime()) }
        strokes = l; inkVersion += 1
    }

    // MARK: one program frame

    private func draw(_ n: Int) {
        guard !outs.isEmpty else { return }
        let t0 = CACurrentMediaTime(), dt = format.frameDuration * Double(min(n, 10))
        let was = transport.playing
        transport.advance(dt, clips: info)
        if was && !transport.playing { silence() }
        sound(dt)
        TeleMath.fade(&trail, now: t0, held: laserOn)
        if let o = old, t0 - o.at > 0.26 { old = nil }
        var part = 1.0
        if let r = revealAt { part = (t0 - r) / (0.38 * Double(max(1, strokes.count))); if part >= 1 { part = 1; revealAt = nil } }

        var key = "\(inkVersion)|\(part)|\(old == nil ? 0 : t0)|\(trail.isEmpty ? 0 : t0)"
        var pics: [CVPixelBuffer] = []
        for p in transport.panes {
            guard let c = clips[p.id], let (pb, k) = picture(p, c) else { continue }
            pics.append(pb); key += "|\(p.id)\(k)"
        }
        guard key != shown else { return }
        let W = format.width, H = format.height
        if pool == nil { pool = PixelBufferFactory.makePool(width: W, height: H, minimumCount: 4) }
        guard let pool, let out = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        shown = key
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        var img = CIImage(color: .black).cropped(to: full)
        let gap = pics.count > 1 ? CGFloat(W / 480) : 0
        for (i, pb) in pics.enumerated() {
            let part = pics.count > 1 ? CGRect(x: i == 0 ? 0 : CGFloat(W) / 2 + gap, y: 0, width: CGFloat(W) / 2 - gap, height: CGFloat(H)) : full
            let s = CIImage(cvPixelBuffer: pb), e = s.extent
            // alone: all of it; side by side: each fills its half
            let k = pics.count > 1 ? max(part.width / e.width, part.height / e.height) : min(part.width / e.width, part.height / e.height)
            let placed = s.transformed(by: CGAffineTransform(translationX: part.midX - e.width * k / 2, y: part.midY - e.height * k / 2).scaledBy(x: k, y: k))
            img = placed.cropped(to: part).composited(over: img)
        }
        if let o = old {
            let a = max(0, 1 - (t0 - o.at) / 0.26)
            img = CIImage(cvPixelBuffer: o.0).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)]).composited(over: img)
        }
        if !strokes.isEmpty || !trail.isEmpty, let i = inkPicture(part, W, H) { img = CIImage(cvPixelBuffer: i).composited(over: img) } else { ink = nil; inkKey = "" }
        ci.render(img, to: out, bounds: full, colorSpace: nil)
        for o in outs.values { o.video.store(out) }
        let ms = (CACurrentMediaTime() - t0) * 1000
        stats.frames += 1; stats.worst = max(stats.worst, ms); if ms > format.frameDuration * 1000 { stats.slow += 1 }
    }
    func resetStats() { q.async { self.stats = (0, 0, 0) } }

    private func picture(_ p: TeleTransport.Pane, _ c: Clip) -> (CVPixelBuffer, String)? {
        let moving = transport.playing || abs(p.target - p.pos) > 0.0001
        if moving, !transport.playing || transport.rate < 0.99, let s = c.smooth, let i = TeleMath.index(s.times, at: p.pos), let f = s.frame(i) { return (f, "s\(i)") }
        guard let i = TeleMath.index(c.work.times, at: p.pos), let f = c.work.frame(i) else { return nil }
        // slow motion before the AI frames are there: blend the two neighbors
        if transport.playing, transport.rate < 0.99, i + 1 < c.work.times.count {
            let ph = ((p.pos - c.work.times[i]) * c.fps * 20).rounded() / 20
            if ph > 0.01, let g = c.work.frame(i + 1) {
                if blendPool.flatMap({ PixelBufferFactory.makeBuffer(pool: $0) }).map({ CVPixelBufferGetWidth($0) != c.work.width || CVPixelBufferGetHeight($0) != c.work.height }) ?? true {
                    blendPool = PixelBufferFactory.makePool(width: c.work.width, height: c.work.height)
                }
                if let blendPool, let o = PixelBufferFactory.makeBuffer(pool: blendPool), blender.blend(f, g, phase: ph, into: o) { return (o, "b\(i)-\(ph)") }
            }
        }
        return (f, "w\(i)")
    }

    private func inkPicture(_ part: Double, _ W: Int, _ H: Int) -> CVPixelBuffer? {
        let key = trail.isEmpty ? "\(inkVersion)|\(part)" : "\(CACurrentMediaTime())"
        if key == inkKey, let ink { return ink }
        if inkPool == nil { inkPool = PixelBufferFactory.makePool(width: W, height: H) }
        guard let inkPool, let pb = PixelBufferFactory.makeBuffer(pool: inkPool) else { return nil }
        CVPixelBufferLockBaseAddress(pb, []); defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.clear(CGRect(x: 0, y: 0, width: W, height: H))
        c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
        TeleInk.paint(c, CGFloat(W), CGFloat(H), strokes, part: part)
        TeleInk.laser(c, CGFloat(W), CGFloat(H), trail, laserColor)
        ink = pb; inkKey = key
        return pb
    }

    // MARK: sound (normal speed only, the first picture's)

    private func silence() { if soundAt != nil { soundAt = nil; for o in outs.values { o.audio.clear() } } }

    private func sound(_ dt: Double) {
        guard transport.playing, transport.rate == 1, let p = transport.panes.first, let d = clips[p.id]?.audio else { return }
        var n: Int
        if soundAt == nil {     // starts with what the mixer wants to have ready, so sound and picture begin together
            soundAt = Int(p.pos * 48000); soundRest = 0; n = 3600
        } else { soundRest += dt * 48000; n = Int(soundRest); soundRest -= Double(n) }
        let at = soundAt!, have = d.count / 8
        n = min(n, have - at)
        guard n > 0 else { return }
        d.withUnsafeBytes { raw in
            let f = raw.bindMemory(to: Float.self).baseAddress! + at * 2
            for o in outs.values { o.audio.write(f, frames: n) }
        }
        soundAt = at + n
    }
}

/// The switcher input: whatever the presenter shows.
final class TelestratorInput: InputSource {
    override init(config: InputConfig) {
        super.init(config: config)
        _ = TelePlayer.shared       // made here, not by the render thread's first tick
        video.followsProgramRate = true
    }
    override func start() {
        TelePlayer.shared.add(self)
        TelestratorRemote.input(ObjectIdentifier(self), on: true)
        DispatchQueue.main.async { MainActor.assumeIsolated { Telestrator.shared.begin() } }
        postStatus(Int32(MC_STATE_RUNNING), "Telestrator"); noteAudioTrack(true)
    }
    override func stop() { TelestratorRemote.input(ObjectIdentifier(self), on: false); TelePlayer.shared.remove(self); video.clear(); audio.clear() }
}
