import AppKit
import CoreVideo
import QuartzCore

/// 2.8.7: the pictures MultiView scope and audio-meter cells show. The render thread only reads the latest picture
/// (and notes that it is wanted); a main-thread timer, running only while such a cell is on a screen or output,
/// grabs the frames, and a background queue analyses them (ScopeAnalyzer, the Monitoring window's scopes) and
/// draws into pooled buffers. One analysis per source serves every scope of that source; at most four sources.
final class MultiViewExtras {
    static let shared = MultiViewExtras()
    static let maxScopeSources = 4

    struct ScopeKey: Hashable { let target: String; let scope: MultiViewSpecial.Scope }

    private let lock = NSLock()
    private var wanted: [ScopeKey: Double] = [:]          // lock: last time the render thread asked
    private var audioWantedAt: Double = 0                 // lock
    private var scopeFrames: [ScopeKey: CVPixelBuffer] = [:]   // lock
    private var audioFrame: CVPixelBuffer?                // lock
    private var timerAsked = false                        // lock

    private weak var engine: SwitcherEngine?
    private var timer: Timer?                             // main
    private var tick = 0                                  // main
    private var busyScopes = false, busyAudio = false     // main
    private let queue = DispatchQueue(label: "multiview-extras", qos: .utility)
    private var scopePool: CVPixelBufferPool?             // queue
    private var audioPool: CVPixelBufferPool?             // queue

    static let scopeSize = (w: 640, h: 360)
    static let audioSize = (w: 960, h: 540)

    // MARK: Render thread

    /// The latest picture of `scope` on `target` (nil until the first one is drawn).
    func scopeFrame(target: String, scope: MultiViewSpecial.Scope, engine e: SwitcherEngine) -> CVPixelBuffer? {
        let key = ScopeKey(target: target, scope: scope)
        lock.lock(); defer { lock.unlock() }
        wanted[key] = CACurrentMediaTime()
        askTimer(e)
        return scopeFrames[key]
    }

    /// The latest audio-meter panel.
    func audioPanel(engine e: SwitcherEngine) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        audioWantedAt = CACurrentMediaTime()
        askTimer(e)
        return audioFrame
    }

    /// lock held
    private func askTimer(_ e: SwitcherEngine) {
        guard !timerAsked else { return }
        timerAsked = true
        DispatchQueue.main.async { [weak self, weak e] in
            guard let self, let e else { return }
            self.engine = e
            self.startTimer()
        }
    }

    // MARK: Main thread

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 20 times a second: the audio panel every time, scopes every other time (10 Hz).
    private func step() {
        let now = CACurrentMediaTime()
        lock.lock()
        wanted = wanted.filter { now - $0.value < 1 }
        let keys = Array(wanted.keys)
        let audio = now - audioWantedAt < 1
        if keys.isEmpty && !audio {   // nothing on screen: stop, free the pictures
            timerAsked = false
            scopeFrames.removeAll(); audioFrame = nil
            lock.unlock()
            timer?.invalidate(); timer = nil
            return
        }
        for k in Array(scopeFrames.keys) where wanted[k] == nil { scopeFrames.removeValue(forKey: k) }
        if !audio { audioFrame = nil }
        lock.unlock()
        guard let e = engine else { return }
        tick &+= 1
        if audio && !busyAudio { drawAudio(e) }
        if tick % 2 == 0 && !keys.isEmpty && !busyScopes { analyse(keys, e) }
    }

    private func frame(_ target: String, _ e: SwitcherEngine) -> CVPixelBuffer? {
        switch target {
        case "program": return e.programSlot.latest()
        case "preview": return e.input(withID: e.previewID)?.currentFrame()
        default: return UUID(uuidString: target).flatMap { e.input(withID: $0)?.currentFrame() }
        }
    }

    private func analyse(_ keys: [ScopeKey], _ e: SwitcherEngine) {
        // Program and Preview first, then inputs; a source with no picture (input removed, nothing on Preview)
        // neither takes one of the four places nor keeps showing its last scope
        let order = { (t: String) -> Int in t == "program" ? 0 : t == "preview" ? 1 : 2 }
        let all = Array(Set(keys.map(\.target))).sorted { (order($0), $0) < (order($1), $1) }
        var jobs: [(String, CVPixelBuffer, [MultiViewSpecial.Scope])] = []
        var gone: [String] = []
        for t in all {
            guard let pb = frame(t, e) else { gone.append(t); continue }
            guard jobs.count < Self.maxScopeSources else { gone.append(t); continue }
            jobs.append((t, pb, keys.filter { $0.target == t }.map(\.scope)))
        }
        if !gone.isEmpty {
            lock.lock()
            for k in Array(scopeFrames.keys) where gone.contains(k.target) { scopeFrames.removeValue(forKey: k) }
            lock.unlock()
        }
        guard !jobs.isEmpty else { return }
        busyScopes = true
        queue.async { [weak self] in
            guard let self else { return }
            var out: [(ScopeKey, CVPixelBuffer)] = []
            for (t, pb, scopes) in jobs {
                guard let r = ScopeAnalyzer.analyze(pb, gain: 1.5) else { continue }
                for s in scopes {
                    let img: CGImage? = switch s {
                    case .waveform: r.wave
                    case .parade: r.parade
                    case .vector: r.vector
                    case .histogram: r.hist
                    }
                    if let img, let b = self.draw(scope: img, square: s == .vector) { out.append((ScopeKey(target: t, scope: s), b)) }
                }
            }
            self.lock.lock()
            for (k, b) in out where self.wanted[k] != nil { self.scopeFrames[k] = b }
            self.lock.unlock()
            DispatchQueue.main.async { self.busyScopes = false }
        }
    }

    /// queue: the scope picture on black, fitted (the vectorscope square, the rest stretched to the cell).
    private func draw(scope img: CGImage, square: Bool) -> CVPixelBuffer? {
        let (w, h) = Self.scopeSize
        if scopePool == nil { scopePool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 8) }
        guard let pool = scopePool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        return Self.withContext(pb) { cg in
            cg.setFillColor(CGColor(gray: 0.04, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let r: CGRect
            if square {
                let d = CGFloat(h) * 0.94
                r = CGRect(x: (CGFloat(w) - d) / 2, y: (CGFloat(h) - d) / 2, width: d, height: d)
            } else {
                r = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: 8, dy: 10)
            }
            cg.interpolationQuality = .medium
            cg.draw(img, in: r)
        }
    }

    // MARK: Audio panel

    struct Meter { let name: String; let color: CGColor; let l: Float; let r: Float }

    /// Master, the buses in use, then every input with sound (24 at most), as level bars with names.
    private func drawAudio(_ e: SwitcherEngine) {
        let m = e.audioMixer
        var meters: [Meter] = []
        let master = m.busMeter(0)
        meters.append(Meter(name: "MASTER", color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), l: master.0, r: master.1))
        for b in 1..<AudioMixer.busCount where e.busSettings.indices.contains(b) && e.busSettings[b].enabled {
            let s = e.busSettings[b], v = m.busMeter(b)
            meters.append(Meter(name: s.title(b), color: Self.color(hex: s.colorHex(b)), l: v.0, r: v.1))
        }
        for (k, i) in e.inputs.enumerated() where i.hasAudio && meters.count < 32 {
            let v = m.meter(for: i.id)
            meters.append(Meter(name: "\(k + 1) \(i.name)", color: CGColor(gray: 0.75, alpha: 1), l: v.0, r: v.1))
        }
        busyAudio = true
        queue.async { [weak self] in
            guard let self else { return }
            let b = self.draw(meters: meters)
            self.lock.lock(); if let b { self.audioFrame = b }; self.lock.unlock()
            DispatchQueue.main.async { self.busyAudio = false }
        }
    }

    private func draw(meters: [Meter]) -> CVPixelBuffer? {
        let (w, h) = Self.audioSize
        if audioPool == nil { audioPool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 6) }
        guard let pool = audioPool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        return Self.withContext(pb) { cg in
            let W = CGFloat(w), H = CGFloat(h)
            cg.setFillColor(CGColor(gray: 0.04, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let n = max(meters.count, 8)
            let colW = (W - 24) / CGFloat(n)
            // names on top; the bottom stays free for the cell's own label bar (about a tenth of the cell)
            let nameH: CGFloat = 44, bottom = H * 0.12
            let barH = H - nameH - bottom - 8
            let barW = max(3, min(22, colW * 0.28))
            // scale marks: 0, -6, -18, -40 dBFS
            for db: Float in [0, -6, -18, -40] {
                let y = bottom + barH * CGFloat(Self.fraction(db: db))
                cg.setFillColor(CGColor(gray: 0.22, alpha: 1)); cg.fill(CGRect(x: 12, y: y, width: W - 24, height: 1))
            }
            for (k, m) in meters.enumerated() {
                let x0 = 12 + CGFloat(k) * colW + colW / 2
                for (j, v) in [m.l, m.r].enumerated() {
                    let x = x0 + (j == 0 ? -barW - 1 : 1)
                    cg.setFillColor(CGColor(gray: 0.13, alpha: 1))
                    cg.fill(CGRect(x: x, y: bottom, width: barW, height: barH))
                    Self.bar(cg, x: x, y: bottom, w: barW, h: barH, level: v)
                }
                Self.name(m.name, color: m.color, in: cg, center: x0, width: colW - 4, y: H - nameH + 4, height: nameH - 8)
            }
        }
    }

    // MARK: Shared drawing

    /// dBFS of a linear peak, as 0…1 of a meter (−60 dB … 0 dB).
    static func fraction(level: Float) -> Float {
        fraction(db: 20 * log10(max(level, 0.000_001)))
    }
    static func fraction(db: Float) -> Float { min(1, max(0, (db + 60) / 60)) }
    /// Where a meter turns yellow (−18 dBFS) and red (−6 dBFS), as fractions.
    static let yellowAt = fraction(db: -18), redAt = fraction(db: -6)

    private static func bar(_ cg: CGContext, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, level: Float) {
        let f = fraction(level: level)
        let parts: [(Float, Float, CGColor)] = [
            (0, min(f, yellowAt), CGColor(red: 0.16, green: 0.78, blue: 0.3, alpha: 1)),
            (yellowAt, min(f, redAt), CGColor(red: 0.95, green: 0.8, blue: 0.15, alpha: 1)),
            (redAt, f, CGColor(red: 0.92, green: 0.2, blue: 0.2, alpha: 1)),
        ]
        for (a, b, c) in parts where b > a {
            cg.setFillColor(c)
            cg.fill(CGRect(x: x, y: y + h * CGFloat(a), width: w, height: h * CGFloat(b - a)))
        }
    }

    private static func name(_ s: String, color: CGColor, in cg: CGContext, center: CGFloat, width: CGFloat, y: CGFloat, height: CGFloat) {
        let font = NSFont.systemFont(ofSize: min(17, max(10, width / 6)), weight: .semibold)
        let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color) ?? .white,
                                                           .paragraphStyle: style])
        let ns = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        a.draw(with: CGRect(x: center - width / 2, y: y, width: width, height: height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }

    static func color(hex: String) -> CGColor {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return CGColor(gray: 0.8, alpha: 1) }
        return CGColor(red: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    /// Draws into a BGRA buffer (CG origin bottom-left) and hands it back.
    private static func withContext(_ pb: CVPixelBuffer, _ body: (CGContext) -> Void) -> CVPixelBuffer? {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let cg = CGContext(data: base, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb),
                                 bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        body(cg)
        return pb
    }
}
