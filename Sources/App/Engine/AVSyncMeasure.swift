import Foundation
import CoreVideo
import QuartzCore
import os

/// A/V sync measure (B1), render-thread side. The render loop asks `tickState()` once a tick (one lock, nil when
/// idle: nothing else runs). While a measure runs it
///  • hands the received input's picture (or Program) and its sound (the input's ISO feed, after its audio delay,
///    or the Master bus) to the analysis queue through two small single-writer rings, no allocation, try-lock only;
///  • mode 1: draws a hidden Test Signal (flash + beep, muted in the mix) on ONE output instead of its source,
///    or on Program. Nothing in the project or the output settings is changed, so stopping restores everything.
final class AVSyncTap {
    static let shared = AVSyncTap()

    struct Tick {
        var test: TestSignalInput? = nil        // hidden flash + beep signal (mode 1)
        var testToPGM = false                    // … on Program (and the Master bus)
        var testOutput: UUID? = nil              // … on this one output only
        var liveAtStart: Set<UUID> = []          // outputs already sending when it started (any other → abort)
        var replayAtStart = false                // replay already wanted frames (else: replay starting → abort)
        var rx: UUID? = nil                      // input analysed
        var rxPGM = false                        // or Program + Master
        var isoIDs: Set<UUID> = []               // ISO feeds the mixer has to make for this
        var videoStride = 1                      // hand over every n-th frame
    }

    private let cfgLock = NSLock()
    private var cfg: Tick?                       // under cfgLock
    private var resetPending = false             // under cfgLock
    private var generation = 0                   // under cfgLock

    // rings: written by the render thread, read by one analysis queue; indices under `idx` (try-lock on the writer)
    private let idx: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    static let audioCap = 1 << 20                // mono samples (≈ 21 s)
    private let aBuf = UnsafeMutablePointer<Float>.allocate(capacity: AVSyncTap.audioCap)
    private var aWritten: Int64 = 0              // render thread
    private var aPublished: Int64 = 0            // idx
    private static let vCap = 4
    private let vBuf: UnsafeMutablePointer<CVPixelBuffer?> = {
        let p = UnsafeMutablePointer<CVPixelBuffer?>.allocate(capacity: AVSyncTap.vCap)
        p.initialize(repeating: nil, count: AVSyncTap.vCap)
        return p
    }()
    private let vAt = UnsafeMutablePointer<Int64>.allocate(capacity: AVSyncTap.vCap)
    private var vWritten = 0                     // idx
    private var vRead = 0                        // idx
    private var vDropped = 0                     // idx: frames not handed over (ring full / lock busy)
    private var pubGeneration = 0                // idx
    private var tickCount = 0                    // render thread
    private var writerGeneration = -1            // render thread

    private init() {
        aBuf.initialize(repeating: 0, count: Self.audioCap)
        vAt.initialize(repeating: 0, count: Self.vCap)
    }

    /// Main thread: what to tap from the next tick on (nil = idle). Starts the rings again.
    func configure(_ t: Tick?) {
        cfgLock.lock()
        cfg = t
        generation += 1
        resetPending = true
        cfgLock.unlock()
    }

    /// Render thread, once a tick. nil = idle.
    func tickState() -> Tick? {
        cfgLock.lock()
        let t = cfg, reset = resetPending, gen = generation
        resetPending = false
        cfgLock.unlock()
        if reset || gen != writerGeneration {
            writerGeneration = gen
            aWritten = 0
            tickCount = 0
            os_unfair_lock_lock(idx)              // the reader only holds this for a few pointer moves
            aPublished = 0
            for i in 0..<Self.vCap { vBuf[i] = nil }
            vWritten = 0; vRead = 0; vDropped = 0
            pubGeneration = gen
            os_unfair_lock_unlock(idx)
        }
        return t
    }

    /// Render thread: the analysed picture of this tick (before this tick's sound is written).
    func captureVideo(_ t: Tick, _ pb: CVPixelBuffer?, audioLead: Int = 0) {
        let k = tickCount
        tickCount += 1
        guard k % max(1, t.videoStride) == 0, let pb else { return }
        guard os_unfair_lock_trylock(idx) else { return }
        if vWritten - vRead < Self.vCap {
            vBuf[vWritten % Self.vCap] = pb
            vAt[vWritten % Self.vCap] = aWritten + Int64(audioLead)    // audioLead: 2.9.5 audioOwnClock only
            vWritten += 1
        } else {
            vDropped += 1
        }
        os_unfair_lock_unlock(idx)
    }

    /// Render thread, right after the audio mix: the test beep onto Master (Program destination), then the
    /// analysed sound into the ring.
    func afterMix(_ t: Tick, mixer: AudioMixer, frames n: Int) {
        if t.testToPGM, let test = t.test, let p = mixer.iso(test.id) {
            mixer.bus(0).update(from: p, count: n * 2)
        }
        let src: UnsafePointer<Float>? = t.rxPGM ? UnsafePointer(mixer.bus(0)) : t.rx.flatMap { mixer.iso($0) }
        let mask = Int64(Self.audioCap - 1)
        var w = aWritten
        if let src {
            for i in 0..<n { aBuf[Int(w & mask)] = (src[i * 2] + src[i * 2 + 1]) * 0.5; w += 1 }
        } else {
            for _ in 0..<n { aBuf[Int(w & mask)] = 0; w += 1 }
        }
        aWritten = w
        if os_unfair_lock_trylock(idx) { aPublished = w; os_unfair_lock_unlock(idx) }   // else: next tick publishes
    }

    /// 2.9.5 audioOwnClock, audio clock thread: only the test beep onto Master (the mix runs there).
    func injectTest(_ t: Tick, mixer: AudioMixer, frames n: Int) {
        if t.testToPGM, let test = t.test, let p = mixer.iso(test.id) {
            mixer.bus(0).update(from: p, count: n * 2)
        }
    }

    /// 2.9.5 audioOwnClock, render thread: this tick's analysed sound (taken from the clock's rings) into the
    /// ring, as `afterMix` does on the render-thread path. The writer stays the render thread.
    func recordAnalysed(_ t: Tick, src: UnsafePointer<Float>?, frames n: Int) {
        let mask = Int64(Self.audioCap - 1)
        var w = aWritten
        if let src {
            for i in 0..<n { aBuf[Int(w & mask)] = (src[i * 2] + src[i * 2 + 1]) * 0.5; w += 1 }
        } else {
            for _ in 0..<n { aBuf[Int(w & mask)] = 0; w += 1 }
        }
        aWritten = w
        if os_unfair_lock_trylock(idx) { aPublished = w; os_unfair_lock_unlock(idx) }
    }

    /// Render thread: the hidden test signal if `o` is the measured output.
    func override(_ t: Tick, _ o: OutputChannel) -> TestSignalInput? {
        t.testOutput == o.id ? t.test : nil
    }

    /// Main thread: called when an output / MultiCorder starts or a project loads. A running flash + beep
    /// measure is dropped at once (the next frame is clean) and the window is told why.
    static var abortHandler: ((String) -> Void)?
    func abortMeasure(_ why: String) {
        cfgLock.lock()
        let had = cfg?.test != nil
        if had { cfg = nil; generation += 1; resetPending = true }
        cfgLock.unlock()
        guard had else { return }
        if Thread.isMainThread { Self.abortHandler?(why) } else { DispatchQueue.main.async { Self.abortHandler?(why) } }
    }

    /// Render thread, every tick before anything is drawn: the test signal never reaches a recording or stream.
    /// An output that started sending after the measure (REC, STREAM, external, Remote Studio, a return feed …)
    /// or, for Program, MultiCorder ISOs / replay recording → the tap is dropped in this very tick.
    func renderGuard(_ t: Tick, outs: [OutputChannel], isoRecording: Bool) -> Tick? {
        guard t.test != nil else { return t }
        var bad = t.testToPGM && (isoRecording || (!t.replayAtStart && ReplayEngine.shared.wantsFrames))
        if !bad { for o in outs where o.hasHandle && !t.liveAtStart.contains(o.id) { bad = true; break } }
        guard bad else { return t }
        cfgLock.lock()
        if cfg?.test === t.test { cfg = nil; generation += 1; resetPending = true }
        cfgLock.unlock()
        DispatchQueue.main.async { Self.abortHandler?(L("녹화·스트리밍·출력이 켜져 측정을 바로 멈췄습니다.")) }
        return nil
    }

    // MARK: Reader (one analysis queue)

    struct Batch {
        var generation = 0
        var frames: [(pb: CVPixelBuffer, at: Int64)] = []
        var audioStart: Int64 = 0
        var audio: [Float] = []
        var dropped = 0
    }

    /// Analysis queue: takes what arrived since `from` (an audio sample position of `generation`).
    /// A different generation in the result = the tap started again: the caller resets.
    func drain(generation g: Int, from: Int64) -> Batch {
        var b = Batch()
        os_unfair_lock_lock(idx)
        b.generation = pubGeneration
        let pub = aPublished
        while vRead < vWritten {
            let i = vRead % Self.vCap
            if let pb = vBuf[i] { b.frames.append((pb, vAt[i])) }
            vBuf[i] = nil
            vRead += 1
        }
        b.dropped = vDropped
        os_unfair_lock_unlock(idx)
        let start = b.generation == g ? from : 0
        b.audioStart = start
        let n = Int(max(0, min(pub - start, Int64(Self.audioCap / 2))))
        let first = pub - Int64(n)
        b.audioStart = first
        if n > 0 {
            let mask = Int64(Self.audioCap - 1)
            b.audio = (0..<n).map { aBuf[Int((first + Int64($0)) & mask)] }
        }
        return b
    }

    // MARK: Luma

    /// Mean luma (0…1) of a 32 × 18 grid of points: cheap enough for every frame. nil = pixel format not read.
    static func meanLuma(_ pb: CVPixelBuffer) -> Double? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        let planar = CVPixelBufferIsPlanar(pb)
        let w = planar ? CVPixelBufferGetWidthOfPlane(pb, 0) : CVPixelBufferGetWidth(pb)
        let h = planar ? CVPixelBufferGetHeightOfPlane(pb, 0) : CVPixelBufferGetHeight(pb)
        guard w > 0, h > 0,
              let base = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb) else { return nil }
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0, cnt = 0.0
        for gy in 0..<18 {
            let y = (gy * 2 + 1) * h / 36
            let row = p + y * stride
            for gx in 0..<32 {
                let x = (gx * 2 + 1) * w / 64
                var v: Double
                switch fmt {
                case kCVPixelFormatType_32BGRA:
                    v = (0.0722 * Double(row[x * 4]) + 0.7152 * Double(row[x * 4 + 1]) + 0.2126 * Double(row[x * 4 + 2])) / 255
                case kCVPixelFormatType_32ARGB:
                    v = (0.2126 * Double(row[x * 4 + 1]) + 0.7152 * Double(row[x * 4 + 2]) + 0.0722 * Double(row[x * 4 + 3])) / 255
                case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                     kCVPixelFormatType_420YpCbCr8Planar, kCVPixelFormatType_420YpCbCr8PlanarFullRange:
                    v = Double(row[x]) / 255
                case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                     kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
                     kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange:
                    if fmt == kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange || fmt == kCVPixelFormatType_422YpCbCr8BiPlanarFullRange {
                        v = Double(row[x]) / 255
                    } else {
                        v = Double(UnsafeRawPointer(row + x * 2).loadUnaligned(as: UInt16.self)) / 65535
                    }
                case kCVPixelFormatType_422YpCbCr8:            // 2vuy: U Y V Y
                    v = Double(row[x * 2 + 1]) / 255
                case kCVPixelFormatType_422YpCbCr8_yuvs:       // Y U Y V
                    v = Double(row[x * 2]) / 255
                default:
                    return nil
                }
                sum += v; cnt += 1
            }
        }
        return cnt > 0 ? sum / cnt : nil
    }
}

/// Mode 1 — 정밀 측정: sends flash + beep to one destination for ~12 s and times them on the received input.
/// Main thread object; the detection runs on its own queue.
final class AVSyncFlashRun {
    enum Destination: Hashable { case output(UUID), program }

    struct Progress {
        var flashes = 0
        var beeps = 0
        var offsets: [Double] = []      // per event, ms (+ = sound early)
        var ambiguous = false           // flashes and beeps found but no clear pairing (range or too few)
        var finished = false
        var lumaUnreadable = false
        var droppedFrames = 0
    }

    static let events = 10
    static let seconds = 13.0

    /// Why this destination can't be used now (nil = OK). Main thread.
    /// `atStart`: also asks the web preview hub (a short wait on its queue) — not in the 0.2 s guard.
    static func blockReason(_ dest: Destination, engine e: SwitcherEngine, atStart: Bool = false) -> String? {
        let recOrStream = e.anyRunning(kind: .record) || e.anyRunning(kind: .stream)
        switch dest {
        case .program:
            if (e.outputs + e.remoteOutputs).contains(where: { $0.running }) || e.multiCorderOn || ReplayEngine.shared.recording {
                return L("송출 중(녹화·스트리밍·외부 출력·리턴·MultiCorder·리플레이)에는 PGM으로 측정할 수 없습니다. 쓰지 않는 DeckLink·NDI 출력을 고르세요.")
            }
            if GuestReturnServer.shared.port != 0 {
                return L("게스트 리턴이 PGM을 보내는 중이라 PGM으로 측정할 수 없습니다.")
            }
            if atStart, WebStreamHub.shared.viewerCount > 0 {
                return L("웹 미리보기를 보는 사람이 있어 PGM으로 측정할 수 없습니다.")
            }
            return nil
        case .output(let id):
            guard let o = e.outputs.first(where: { $0.id == id }) else { return L("출력을 찾을 수 없습니다.") }
            guard o.config.kind == .decklink || o.config.kind == .ndi else { return L("DeckLink·NDI 출력만 고를 수 있습니다.") }
            guard o.running else { return L("이 출력이 꺼져 있습니다. 출력을 먼저 켜 주세요.") }
            if recOrStream && carriesProgram(o.config, engine: e) {
                return L("이 출력은 PGM을 내보내는 중이고 녹화·스트리밍이 켜져 있습니다. 방송에 쓰는 출력으로는 측정할 수 없습니다.")
            }
            return nil
        }
    }

    /// The output shows Program (or Program without some overlays / Clean).
    static func carriesProgram(_ c: OutputConfig, engine e: SwitcherEngine) -> Bool {
        func prog(_ s: BusSource) -> Bool {
            if s.isProgram || s == .clean { return true }
            if case .output(let n) = s, (2...4).contains(n) { return prog(e.busSources[n - 2]) }
            return false
        }
        if let s = c.source { return prog(s) }
        if c.bus <= 1 { return true }
        let i = c.bus - 2
        return e.busSources.indices.contains(i) ? prog(e.busSources[i]) : true
    }

    let dest: Destination
    let rx: UUID
    private weak var engine: SwitcherEngine?
    private var test: TestSignalInput?
    private let queue = DispatchQueue(label: "hongmix.avsync.flash", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var guardTimer: Timer?
    private var stopped = false
    private var configured = false              // the tap is ours (stop gives it back)
    var onUpdate: ((Progress) -> Void)?
    /// called once if the run stops itself for safety (REC / STREAM started, output gone …)
    var onAbort: ((String) -> Void)?

    // queue only
    private var gen = -1
    private var cursor: Int64 = 0
    private var flash = AVSyncLogic.FlashFinder(frameSamples: 1600)
    private var beep = AVSyncLogic.BeepFinder()
    private var flashes: [Double] = []
    private var beeps: [Double] = []
    private var t0 = CACurrentMediaTime()
    private var unreadable = false
    private var doneQ = false

    init(engine: SwitcherEngine, dest: Destination, rx: UUID) {
        self.engine = engine
        self.dest = dest
        self.rx = rx
    }

    deinit { stop() }

    /// Starts sending and measuring. Returns why not (nil = started).
    func start() -> String? {
        guard let e = engine else { return L("엔진이 없습니다.") }
        if let r = Self.blockReason(dest, engine: e, atStart: true) { return r }
        guard e.input(withID: rx) != nil else { return L("받는 입력을 찾을 수 없습니다.") }
        var cfg = InputConfig(kind: .color, name: L("A/V 싱크 측정"))
        cfg.color = "black"
        cfg.muted = true                     // never in Master or a bus: the ISO feed carries it to the output
        cfg.audioFollowsVideo = false
        var s = TestSignalSettings()
        s.pattern = .black
        s.sync = .flash
        s.flashSides = .both
        // uneven pattern (flashes 1 s, 1 s, 0.5 s apart): a 2.5 s countdown that loops (AVSyncLogic.match)
        s.countdown = true
        s.seconds = AVSyncLogic.patternSeconds
        s.end = .loop
        s.audio = .beep
        s.leftDB = -12; s.rightDB = -12
        s.showTC = false; s.showFrame = false; s.showLabel = false
        cfg.testSignal = s
        let t = TestSignalInput(config: cfg)
        t.start()
        test = t
        let fs = e.format.frameDuration * AVSyncLogic.sampleRate
        queue.sync {
            gen = -1; cursor = 0
            flash = AVSyncLogic.FlashFinder(frameSamples: fs)
            beep = AVSyncLogic.BeepFinder()
            flashes = []; beeps = []; unreadable = false; doneQ = false
            t0 = CACurrentMediaTime()
        }
        var tick = AVSyncTap.Tick()
        tick.test = t
        tick.rx = rx
        tick.isoIDs = [t.id, rx]
        switch dest {
        case .program: tick.testToPGM = true
        case .output(let id):
            guard e.outputs.contains(where: { $0.id == id }) else { stop(); return L("출력을 찾을 수 없습니다.") }
            tick.testOutput = id
        }
        tick.replayAtStart = ReplayEngine.shared.wantsFrames
        tick.liveAtStart = Set((e.outputs + e.remoteOutputs).filter { $0.hasHandle }.map(\.id))
        AVSyncTap.shared.configure(tick)
        configured = true
        let tm = DispatchSource.makeTimerSource(queue: queue)
        tm.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(10), leeway: .milliseconds(3))
        tm.setEventHandler { [weak self] in self?.step() }
        tm.resume()
        timer = tm
        // safety: REC / STREAM started on that output, the output stopped, the input closed → stop at once
        guardTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, !self.stopped, let e = self.engine else { return }
            var why = Self.blockReason(self.dest, engine: e)
            if why == nil, e.input(withID: self.rx) == nil { why = L("받는 입력을 찾을 수 없습니다.") }
            if let why { self.stop(); self.onAbort?(why) }
        }
        return nil
    }

    /// Stops sending (the destination shows its own source again from the next frame). Safe to call twice.
    func stop() {
        guard !stopped else { return }
        stopped = true
        guardTimer?.invalidate(); guardTimer = nil
        timer?.cancel(); timer = nil
        if configured { AVSyncTap.shared.configure(nil); configured = false }
        test?.stop()
        test = nil
    }

    /// queue
    private func step() {
        guard !doneQ else { return }
        let b = AVSyncTap.shared.drain(generation: gen, from: cursor)
        if b.generation != gen {
            gen = b.generation
            flash = AVSyncLogic.FlashFinder(frameSamples: flash.frameSamples)
            beep = AVSyncLogic.BeepFinder()
            flashes = []; beeps = []
        }
        for f in b.frames {
            if let l = AVSyncTap.meanLuma(f.pb) {
                if let o = flash.feed(luma: l, at: f.at) { flashes.append(o) }
            } else { unreadable = true }
        }
        if !b.audio.isEmpty {
            b.audio.withUnsafeBufferPointer { beeps += beep.feed($0, start: b.audioStart) }
        }
        cursor = b.audioStart + Int64(b.audio.count)
        let mt = AVSyncLogic.match(flashes: flashes, beeps: beeps)
        let offs = mt.ambiguous ? [] : mt.offsets
        let done = offs.count >= Self.events || CACurrentMediaTime() - t0 > Self.seconds
        let p = Progress(flashes: flashes.count, beeps: beeps.count, offsets: offs, ambiguous: mt.ambiguous && done,
                         finished: done, lumaUnreadable: unreadable, droppedFrames: b.dropped)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped else { return }
            if done { self.stop() }
            self.onUpdate?(p)
        }
        if done { doneQ = true }
    }
}
