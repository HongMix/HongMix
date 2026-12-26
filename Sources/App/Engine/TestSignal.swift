import Foundation
import AppKit
import CoreText
import CoreVideo
import QuartzCore

/// Input "Test Signal" (2.8.8): one test card made inside the app at the canvas size and rate — SMPTE bars (or
/// grayscale / black) above, a black band below with a sweep bar running left ↔ right over a 0–100 % track.
/// When the bar touches the left end the left channel beeps and the big "L" box lights (and, by default, the frame
/// flashes white); at the right end the same for "R". A countdown box in the middle, stamps (timecode, frame number,
/// name / format, a line of text) where the user puts them.
///
/// Picture and sound both come from the frame number (TestSignalLogic, tested): frame n starts n frame durations
/// after start, its audio at sample firstSample(n). The frame number follows the clock, not a count of frames made:
/// if this queue is ever late a number is skipped, so a skipped frame shows on the counter.
/// Runs on its own queue only while the input exists; the render loop only checks a counter (`live`).
final class TestSignalInput: InputSource {
    @Published var settings: TestSignalSettings {
        didSet {
            config.testSignal = settings
            lock.lock(); drawSettings = settings; staticKey = ""; lock.unlock()
        }
    }

    /// How many test-signal inputs exist (the MultiView checks this before looking for one on Program).
    private static let liveLock = NSLock()
    nonisolated(unsafe) private static var _live = 0
    static var live: Int { liveLock.lock(); defer { liveLock.unlock() }; return _live }

    private let lock = NSLock()
    private var drawSettings: TestSignalSettings          // under `lock`
    private var staticKey = ""                            // under `lock`: "" = make the still picture again
    private let queue = DispatchQueue(label: "hongmix.testsignal", qos: .userInteractive)
    private var tick: DispatchSourceTimer?

    // queue only
    private var t0: CFTimeInterval = 0                    // frame 0's sound starts here
    private var tv: CFTimeInterval = 0                    // when frame 0 was made (frame numbers count from here)
    private var aligned = false                           // tv / t0 set from an output frame since the last reset
    private var pool: CVPixelBufferPool?
    private var size = (w: 0, h: 0)
    private var fr0 = (num: 30, den: 1)                   // canvas rate
    private var still: UnsafeMutableRawPointer?           // the picture without the moving parts
    private var stillStride = 0, stillBytes = 0
    private var lastFrame: Int64 = -1
    private var queueTick: DispatchSourceTimer?          // queue's own reference (rate changes reschedule it)
    private var lastRender: Int64 = -1                    // SwitcherEngine.renderFrames when the last frame was made
    private var cutSent = false
    private var audioPos: Int64 = 0                       // next sample to write
    private var phaseL = 0.0, phaseR = 0.0
    private var startWall = Date()
    private var fonts: [Int: CTFont] = [:]
    private static let chunkFrames = 4800                 // 100 ms
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: chunkFrames * 2)

    override init(config: InputConfig) {
        let s = config.testSignal ?? TestSignalSettings()
        settings = s
        drawSettings = s
        super.init(config: config)
        self.config.testSignal = s
        self.config.color = "bars"            // what a version without test signals shows instead
        video.followsProgramRate = true
        Self.liveLock.lock(); Self._live += 1; Self.liveLock.unlock()
    }

    deinit {
        tick?.cancel()
        Self.liveLock.lock(); Self._live -= 1; Self.liveLock.unlock()
        scratch.deallocate()
        still?.deallocate()
    }

    override func start() {
        tick?.cancel()
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.setEventHandler { [weak self] in self?.step() }
        queue.sync {
            queueTick = t
            resetClock()
            fr0 = (0, 0)                        // the first step makes the pool and the still picture
        }
        tick = t
        schedule(t, SwitcherEngine.liveFormat)
        t.resume()
        postStatus(Int32(MC_STATE_RUNNING), L("테스트 신호"))
    }

    override func stop() {
        tick?.cancel()
        tick = nil
        queue.async { [weak self] in        // give the memory back while stopped
            guard let self else { return }
            self.queueTick = nil
            self.pool = nil
            self.still?.deallocate(); self.still = nil; self.stillBytes = 0
            self.fonts.removeAll()
        }
    }

    /// Back to frame 0 (and the countdown to its full length).
    override func restart() {
        queue.async { [weak self] in
            guard let self else { return }
            self.resetClock()
            self.audio.clear()
        }
    }

    /// queue only
    private func resetClock() {
        aligned = false                         // the next output frame sets the clock (step)
        lastFrame = -1; lastRender = -1; audioPos = 0; cutSent = false; phaseL = 0; phaseR = 0
    }

    /// Four times a frame: the next picture is made within a quarter frame after each output frame.
    private func schedule(_ t: DispatchSourceTimer, _ f: VideoFormat) {
        t.schedule(deadline: .now(), repeating: max(0.003, f.frameDuration / 4), leeway: .microseconds(300))
    }

    // MARK: Own queue

    private func step() {
        lock.lock()
        let s = drawSettings, key = staticKey
        lock.unlock()
        let label = nameSnapshot
        let f = SwitcherEngine.liveFormat
        if f.width != size.w || f.height != size.h || f.fpsNum != fr0.num || f.fpsDen != fr0.den || pool == nil {
            let rateChanged = f.fpsNum != fr0.num || f.fpsDen != fr0.den
            size = (f.width, f.height); fr0 = (f.fpsNum, f.fpsDen)
            pool = PixelBufferFactory.makePool(width: size.w, height: size.h, minimumCount: 3)
            resetClock()                        // a new format starts the signal again (sound and countdown too)
            audio.clear()
            setStaticKey("")
            if rateChanged, let t = queueTick { schedule(t, f) }
        }
        // Locked to the output frame clock. Each picture is made right after the render loop takes a frame (within a
        // quarter frame: this runs 4× a frame), for the frame it shows next. The clock is set on the first output frame
        // after a reset, so every later output frame falls in the middle of a frame number, never on a boundary:
        // no number is made twice or missed; if the output itself skips a frame, the number skips too.
        let rf = SwitcherEngine.renderFrames
        let dur = f.frameDuration
        if !aligned {
            guard lastRender >= 0, rf != lastRender else { lastRender = rf; return }    // wait for an output frame
            let at = CACurrentMediaTime()
            tv = at
            t0 = at + dur                       // frame 0 goes out with the next output frame: its sound starts then
            startWall = Date().addingTimeInterval(dur)
            aligned = true
        }
        // The mixer starts reading a source once its ring holds a frame + its cushion, oldest sample first.
        // Writing that much ahead makes it start on frame 0's own output frame, so sample firstSample(n) is
        // mixed with picture n (before 2.8.9 the sound came out a cushion + a frame late).
        // 2.8.10: at least 4002 samples (two frames at 23.976). The mixer mixes an output frame's sound ahead of the
        // frame; at 59.94/60 two frames (33 ms) were not always enough to prime the ring on frame 0's mix, so the sound
        // started one frame late. More lead can't start it early (no mix falls between the clock set and frame 0), adds
        // no delay (the start is sample 0 whenever it primes) and stays under the mixer's excess-latency trim.
        let lead = Int64(AudioMixer.liveInputCushion) + max(2 * Int64((dur * Double(TestSignalLogic.sampleRate)).rounded(.up)), 4002)
        writeAudio(upTo: max(0, Int64((CACurrentMediaTime() - t0) * Double(TestSignalLogic.sampleRate))) + lead, s)
        guard rf != lastRender || lastFrame < 0 else { return }
        lastRender = rf
        let x = (CACurrentMediaTime() - tv) / dur
        let n = max(0, Int64(x.rounded()))
        // keep output frames in the middle of a number: if the render loop re-phased itself (late, after sleep),
        // move the clock back to centre so timer jitter can never make a number repeat or skip
        let frac = x - x.rounded()
        if abs(frac) > 0.3 { tv += frac * dur; t0 += frac * dur }
        guard n != lastFrame else { return }
        lastFrame = n
        let fr = TestSignalLogic.frame(n, s, num: fr0.num, den: fr0.den)
        if fr.ended, s.end == .cut, !cutSent {
            cutSent = true                      // once per run: Restart arms it again
            let target = UUID(uuidString: s.cutTo), me = id
            DispatchQueue.main.async {
                guard let e = SwitcherEngine.main, let target, e.programID == me, e.input(withID: target) != nil else { return }
                e.cutDirect(target)
            }
        }
        // only what the still picture shows: typing a stamp text does not rebuild it
        let want = "\(size.w)x\(size.h)|\(L("테스트 신호"))|\(s.pattern)|\(s.sync)|" + toneLine(s)
        if key != want || still == nil { if makeStill(s) { setStaticKey(want) } }
        draw(fr, s, n, label)
    }

    private func setStaticKey(_ k: String) { lock.lock(); staticKey = k; lock.unlock() }

    /// Sound from `audioPos` up to `target`, sample by sample from the frame each sample is in.
    private func writeAudio(upTo target: Int64, _ s: TestSignalSettings) {
        if target - audioPos > Int64(TestSignalLogic.sampleRate / 2) { audioPos = target - Int64(Self.chunkFrames) }
        let gl = TestSignalLogic.gain(dB: s.leftDB), gr = TestSignalLogic.gain(dB: s.rightDB)
        let sr = Double(TestSignalLogic.sampleRate)
        let dl = 2 * Double.pi * s.leftHz / sr, dr = 2 * Double.pi * s.rightHz / sr
        while audioPos < target {
            let n = Int(min(Int64(Self.chunkFrames), target - audioPos))
            var frameNo = TestSignalLogic.frameOf(sample: audioPos, num: fr0.num, den: fr0.den)
            var fr = TestSignalLogic.frame(frameNo, s, num: fr0.num, den: fr0.den)
            var nextAt = TestSignalLogic.firstSample(ofFrame: frameNo + 1, num: fr0.num, den: fr0.den)
            for i in 0..<n {
                let pos = audioPos + Int64(i)
                if pos >= nextAt {
                    frameNo += 1
                    fr = TestSignalLogic.frame(frameNo, s, num: fr0.num, den: fr0.den)
                    nextAt = TestSignalLogic.firstSample(ofFrame: frameNo + 1, num: fr0.num, den: fr0.den)
                }
                // a beep starts at phase 0 on its frame's first sample
                if fr.left { scratch[i * 2] = Float(sin(phaseL)) * gl; phaseL += dl } else { scratch[i * 2] = 0; phaseL = 0 }
                if fr.right { scratch[i * 2 + 1] = Float(sin(phaseR)) * gr; phaseR += dr } else { scratch[i * 2 + 1] = 0; phaseR = 0 }
                if phaseL > 2 * .pi { phaseL -= 2 * .pi }
                if phaseR > 2 * .pi { phaseR -= 2 * .pi }
            }
            noteAudioFrame()   // 2.9.1: a strip in the mixer (fader/mute/FX/delay) like any input with sound
            audio.write(scratch, frames: n)
            audioPos += Int64(n)
        }
    }

    // MARK: Layout (fractions of the frame, top-left origin)

    private static let barsBottom = 0.62, reverseBottom = 0.70
    private static let trackY = 0.80, trackH = 0.045, trackL = 0.14, trackR = 0.86
    private static let boxW = 0.12, boxH = 0.24, boxY = 0.31

    private static let green = CGColor(red: 0.16, green: 0.78, blue: 0.3, alpha: 1)
    private static let red = CGColor(red: 0.86, green: 0.12, blue: 0.12, alpha: 1)
    private static let white = CGColor(gray: 1, alpha: 1)
    private static let dim = CGColor(gray: 1, alpha: 0.35)
    private static let plate = CGColor(gray: 0, alpha: 0.75)
    private static let clear = CGColor(gray: 0, alpha: 0)

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> (UInt8, UInt8, UInt8) {
        (UInt8(max(0, min(255, r * 255))), UInt8(max(0, min(255, g * 255))), UInt8(max(0, min(255, b * 255))))
    }

    private func context(_ base: UnsafeMutableRawPointer, _ stride: Int) -> CGContext? {
        CGContext(data: base, width: size.w, height: size.h, bitsPerComponent: 8, bytesPerRow: stride,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// The picture without the moving parts: pattern, band, track and scale, badge, tone line, unlit L / R boxes.
    @discardableResult
    private func makeStill(_ s: TestSignalSettings) -> Bool {
        guard let pool, let probe = PixelBufferFactory.makeBuffer(pool: pool) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(probe)
        let w = size.w, h = size.h
        if still == nil || stillBytes != stride * h {
            still?.deallocate()
            still = UnsafeMutableRawPointer.allocate(byteCount: stride * h, alignment: 64)
            stillBytes = stride * h
        }
        stillStride = stride
        guard let raw = still else { return false }
        let base = raw.assumingMemoryBound(to: UInt8.self)
        let lv = s.pattern == .bars100 ? 1.0 : 0.75
        let bars = [Self.rgb(lv, lv, lv), Self.rgb(lv, lv, 0), Self.rgb(0, lv, lv), Self.rgb(0, lv, 0),
                    Self.rgb(lv, 0, lv), Self.rgb(lv, 0, 0), Self.rgb(0, 0, lv)]
        let rev = [Self.rgb(0, 0, lv), Self.rgb(0, 0, 0), Self.rgb(lv, 0, lv), Self.rgb(0, 0, 0),
                   Self.rgb(0, lv, lv), Self.rgb(0, 0, 0), Self.rgb(lv, lv, lv)]
        let barsEnd = Int(Double(h) * Self.barsBottom), revEnd = Int(Double(h) * Self.reverseBottom)
        for y in 0..<h {
            let row = base + y * stride
            for x in 0..<w {
                var c: (UInt8, UInt8, UInt8) = (0, 0, 0)
                if y < revEnd {
                    switch s.pattern {
                    case .black: break
                    case .grayscale:
                        let v = UInt8(min(10, x * 11 / max(1, w)) * 255 / 10); c = (v, v, v)
                    case .bars75, .bars100:
                        c = y < barsEnd ? bars[min(6, x * 7 / max(1, w))] : rev[min(6, x * 7 / max(1, w))]
                    }
                }
                row[x * 4] = c.2; row[x * 4 + 1] = c.1; row[x * 4 + 2] = c.0; row[x * 4 + 3] = 255
            }
        }
        guard let ctx = context(raw, stride) else { return false }
        let W = CGFloat(w), H = CGFloat(h)
        // sweep track and its scale (ends green)
        if s.sync == .sweepFlash || s.sync == .sweep {
            let x0 = W * Self.trackL, x1 = W * Self.trackR, ty = H * Self.trackY, th = H * Self.trackH
            ctx.setFillColor(CGColor(gray: 0.16, alpha: 1))
            fill(ctx, CGRect(x: x0, y: ty - th / 2, width: x1 - x0, height: th))
            for (i, pct) in [0, 25, 50, 75, 100].enumerated() {
                let x = x0 + (x1 - x0) * CGFloat(pct) / 100
                let end = i == 0 || i == 4
                ctx.setFillColor(end ? Self.green : CGColor(gray: 0.6, alpha: 1))
                fill(ctx, CGRect(x: x - H * 0.002, y: ty - th / 2 - H * 0.012, width: H * 0.004, height: th + H * 0.024))
                text(ctx, "\(pct)", size: H * 0.022, at: CGPoint(x: x, y: ty + th / 2 + H * 0.03), align: 0,
                     ink: end ? Self.green : CGColor(gray: 0.7, alpha: 1), plate: Self.clear)
            }
        }
        // corners: badge and the tone
        text(ctx, " " + L("테스트 신호").uppercased() + " ", size: H * 0.032, at: CGPoint(x: H * 0.03, y: H * 0.045), align: -1,
             ink: Self.white, plate: Self.red, bold: true)
        text(ctx, toneLine(s), size: H * 0.03, at: CGPoint(x: W - H * 0.03, y: H * 0.045), align: 1, ink: Self.white, plate: Self.plate)
        // L / R boxes, unlit (outline and a dim letter)
        for (letter, cx) in [("L", 0.09), ("R", 0.91)] { box(ctx, letter, cx: W * cx, lit: false) }
        return true
    }

    private func toneLine(_ s: TestSignalSettings) -> String {
        guard s.audio != .off, s.leftOn || s.rightOn else { return "♪ " + L("소리 끔") }
        let l = "\(TestSignalLogic.hz(s.leftHz)) \(Int(s.leftDB.rounded())) dBFS"
        let r = "\(TestSignalLogic.hz(s.rightHz)) \(Int(s.rightDB.rounded())) dBFS"
        if s.leftOn && s.rightOn { return l == r ? "♪ " + l : "♪ L " + l + "   R " + r }
        return s.leftOn ? "♪ L " + l : "♪ R " + r
    }

    private func box(_ ctx: CGContext, _ letter: String, cx: CGFloat, lit: Bool) {
        let W = CGFloat(size.w), H = CGFloat(size.h)
        let r = CGRect(x: cx - W * Self.boxW / 2, y: H * Self.boxY - H * Self.boxH / 2, width: W * Self.boxW, height: H * Self.boxH)
        let cg = flip(r)
        ctx.setFillColor(lit ? Self.green : Self.plate)
        TitleInk.paint { ctx.fill(cg) }
        ctx.setStrokeColor(lit ? Self.white : Self.dim)
        ctx.setLineWidth(max(2, H * 0.005))
        TitleInk.paint { ctx.stroke(cg.insetBy(dx: H * 0.003, dy: H * 0.003)) }
        text(ctx, letter, size: H * 0.19, at: CGPoint(x: cx, y: H * Self.boxY), align: 0,
             ink: lit ? Self.white : Self.dim, plate: Self.clear, bold: true)
    }

    private func draw(_ fr: TestSignalLogic.Frame, _ s: TestSignalSettings, _ n: Int64, _ name: String) {
        guard let pool, let pb = PixelBufferFactory.makeBuffer(pool: pool), let still else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let stride = CVPixelBufferGetBytesPerRow(pb), h = size.h
        if fr.black {
            let p = base.assumingMemoryBound(to: UInt32.self)
            for i in 0..<(stride * h / 4) { p[i] = 0xFF00_0000 }    // opaque black (BGRA)
            video.store(pb)
            return
        }
        if fr.flash { memset(base, 255, stride * h) }
        else if stride == stillStride { memcpy(base, still, min(stride * h, stillBytes)) }
        else {
            let row = min(stride, stillStride)
            for y in 0..<h where y * stillStride + row <= stillBytes { memcpy(base + y * stride, still + y * stillStride, row) }
        }
        guard let ctx = context(base, stride) else { video.store(pb); return }
        let W = CGFloat(size.w), H = CGFloat(size.h)
        // sweep bar
        if let p = fr.sweep {
            let x = W * (Self.trackL + (Self.trackR - Self.trackL) * p)
            ctx.setFillColor(fr.flash ? CGColor(gray: 0, alpha: 1) : Self.white)
            fill(ctx, CGRect(x: x - H * 0.005, y: H * (Self.trackY - Self.trackH), width: H * 0.01, height: H * Self.trackH * 2))
        }
        if fr.left { box(ctx, "L", cx: W * 0.09, lit: true) }
        if fr.right { box(ctx, "R", cx: W * 0.91, lit: true) }
        // countdown box: time left (or running time), then what is placed in the middle
        let main = fr.remaining.map { TestSignalLogic.short($0, num: fr0.num, den: fr0.den) }
            ?? TestSignalLogic.short(fr.index, num: fr0.num, den: fr0.den)
        var lines: [TestSignalSettings.Place: [String]] = [:]
        func put(_ on: Bool, _ p: TestSignalSettings.Place, _ t: String) { if on, !t.isEmpty { lines[p, default: []].append(t) } }
        put(s.showLabel, s.labelPlace, "HongMix TEST · \(name) · \(rateText)")
        put(!s.text.isEmpty, s.textPlace, s.text)
        put(s.showTC, s.tcPlace, tcText(s, fr.index, n))
        put(s.showFrame, s.framePlace, Lf("프레임 %@", "\(fr.index)"))
        text(ctx, main, size: H * 0.12, at: CGPoint(x: W / 2, y: H * Self.boxY - H * 0.03), align: 0,
             ink: Self.white, plate: Self.plate, mono: true)
        for (i, t) in (lines[.center] ?? []).enumerated() {
            text(ctx, t, size: H * 0.035, at: CGPoint(x: W / 2, y: H * (Self.boxY + 0.07 + 0.05 * Double(i))), align: 0,
                 ink: Self.white, plate: Self.plate, mono: true)
        }
        for (i, t) in (lines[.top] ?? []).enumerated() {
            text(ctx, t, size: H * 0.035, at: CGPoint(x: W / 2, y: H * (0.045 + 0.05 * Double(i))), align: 0,
                 ink: Self.white, plate: Self.plate)
        }
        for (i, t) in (lines[.bottomLeft] ?? []).enumerated() {
            text(ctx, t, size: H * 0.028, at: CGPoint(x: H * 0.04, y: H * (0.91 + 0.045 * Double(i))), align: -1,
                 ink: Self.white, plate: Self.clear, mono: true)
        }
        for (i, t) in (lines[.bottomRight] ?? []).enumerated() {
            text(ctx, t, size: H * 0.028, at: CGPoint(x: W - H * 0.04, y: H * (0.91 + 0.045 * Double(i))), align: 1,
                 ink: Self.white, plate: Self.clear, mono: true)
        }
        video.store(pb)
    }

    private var rateText: String {
        // "1080p59.94", "1080i50", "1600×900 25" (2.8.9: the same label as everywhere else)
        CanvasFormat.name(width: size.w, height: size.h, num: fr0.num, den: fr0.den, interlaced: SwitcherEngine.liveInterlaced)
    }

    private func tcText(_ s: TestSignalSettings, _ index: Int64, _ n: Int64) -> String {
        switch s.tcFormat {
        case .timecode: return "TC " + TestSignalLogic.timecode(index, num: fr0.num, den: fr0.den)
        case .elapsed: return L("경과") + " " + TestSignalLogic.elapsed(n, num: fr0.num, den: fr0.den)
        case .clock:
            let t = startWall.addingTimeInterval(Double(n) * Double(fr0.den) / Double(max(1, fr0.num)))
            let c = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: t)
            let ff = Int(Double(c.nanosecond ?? 0) / 1e9 * Double(TestSignalLogic.wholeFPS(num: fr0.num, den: fr0.den)))
            return String(format: "%02d:%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ff)
        }
    }

    // MARK: Drawing helpers (top-left coordinates in, CG bottom-left out)

    private func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(size.h) - r.maxY, width: r.width, height: r.height) }
    private func fill(_ ctx: CGContext, _ r: CGRect) { TitleInk.paint { ctx.fill(flip(r)) } }

    private func font(_ size: CGFloat, mono: Bool, bold: Bool) -> CTFont {
        let key = Int(size * 10) * 4 + (mono ? 1 : 0) + (bold ? 2 : 0)
        if let f = fonts[key] { return f }
        let f = mono ? CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
                     : CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, size, nil)
        fonts[key] = f
        return f
    }

    /// `str` with its middle-left (align −1), centre (0) or middle-right (1) at `at`, on a plate.
    private func text(_ ctx: CGContext, _ str: String, size: CGFloat, at: CGPoint, align: Int, ink: CGColor, plate: CGColor,
                      mono: Bool = false, bold: Bool = false) {
        let attr = NSAttributedString(string: str, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size, mono: mono, bold: bold),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink])
        let line = CTLineCreateWithAttributedString(attr)
        let b = CTLineGetBoundsWithOptions(line, [])
        let x = align < 0 ? at.x : (align > 0 ? at.x - b.width : at.x - b.width / 2)
        let y = CGFloat(self.size.h) - at.y
        if plate.alpha > 0 {
            let pad = size * 0.18
            ctx.setFillColor(plate)
            TitleInk.paint { ctx.fill(CGRect(x: x - pad, y: y - b.height / 2 - pad, width: b.width + pad * 2, height: b.height + pad * 2)) }
        }
        ctx.textPosition = CGPoint(x: x - b.minX, y: y - b.height / 2 - b.minY)
        TitleInk.line(line, ctx)
    }
}
