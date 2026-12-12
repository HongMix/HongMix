import Foundation
import Vision
import CoreImage
import CoreVideo
import QuartzCore
import Observation

/// Mode 2 — 얼굴 싱크 검사 (B1): read-only. Mouth opening (inner-lip height / face height, Apple Vision on a
/// downscaled frame 5–12 times a second) against the sound level of the same source (log RMS per 10 ms),
/// cross-correlated over the last 30 s within ±500 ms — only where exactly one face is on screen and talking
/// (AVSyncLogic.faceSync; tuned on real show clips where commentators talk over table shots). Runs on its own queue; nothing reaches the render path but the tap.
final class AVSyncFaceAnalyzer {
    enum Source: Hashable { case input(UUID), program }

    struct Snapshot {
        var seconds = 0.0               // sound analysed so far (≤ 30)
        var faces = 0                   // faces in the last look
        var faceBox: CGRect?            // normalised, top-left origin
        var mouthBox: CGRect?
        var thumb: CGImage?
        var mouthCurve: [Double] = []   // last 12 s, 0…1 (NaN = no face), oldest first
        var audioCurve: [Double] = []
        var result: AVSyncLogic.FaceResult?
        var usableSeconds = 0.0         // one face, talking (what the result rests on)
        var faceShare = 0.0
    }

    static let windowSeconds = 30.0
    static let curveSeconds = 12.0
    let source: Source
    /// looks a second (12.5 in the window, 5 while only watching)
    private(set) var looksPerSecond: Double
    var onSnapshot: ((Snapshot) -> Void)?

    private weak var engine: SwitcherEngine?
    private let queue = DispatchQueue(label: "hongmix.avsync.face", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var running = false

    // queue only
    private var gen = -1
    private var cursor: Int64 = 0
    private var frameSamples = 1600.0
    private var bins: [Double] = []              // RMS per 10 ms
    private var binBase: Int64 = 0               // bin number of bins[0]
    private var accSum = 0.0, accN = 0, accBin: Int64 = -1
    private var mouth: [(bin: Double, value: Double)] = []
    private var looks: [(bin: Double, faces: Int)] = []
    private var lastFace: CGRect?, lastMouth: CGRect?, lastFaces = 0
    private var lastThumbAt: CFTimeInterval = 0
    private var lastResultAt: CFTimeInterval = 0
    private var thumb: CGImage?
    private var wantsThumb = true
    private let ci = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    init(engine: SwitcherEngine, source: Source, looksPerSecond: Double) {
        self.engine = engine
        self.source = source
        self.looksPerSecond = looksPerSecond
    }

    deinit { timer?.cancel() }

    /// Main thread. Starts (or restarts) the tap for this source.
    func start() {
        guard let e = engine else { return }
        running = true
        let fs = e.format.frameDuration * AVSyncLogic.sampleRate
        let lps = looksPerSecond
        queue.sync { reset(); frameSamples = fs }
        var t = AVSyncTap.Tick()
        switch source {
        case .program: t.rxPGM = true
        case .input(let id): t.rx = id; t.isoIDs = [id]
        }
        t.videoStride = max(1, Int((e.format.fps / lps).rounded()))
        AVSyncTap.shared.configure(t)
        if timer == nil {
            let tm = DispatchSource.makeTimerSource(queue: queue)
            tm.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(40), leeway: .milliseconds(10))
            tm.setEventHandler { [weak self] in self?.step() }
            tm.resume()
            timer = tm
        }
    }

    /// Main thread. Stops the tap and the queue work.
    func stop() {
        guard running else { return }
        running = false
        timer?.cancel(); timer = nil
        AVSyncTap.shared.configure(nil)
    }

    /// Main thread: watching only (window closed) — fewer looks, no thumbnail.
    func setWatchOnly(_ on: Bool) {
        let lps = on ? 5.0 : 12.5
        let changed = lps != looksPerSecond
        looksPerSecond = lps
        queue.async { self.wantsThumb = !on }
        if changed && running { start() }
    }

    var isRunning: Bool { running }

    // MARK: Queue

    private func reset() {
        gen = -1; cursor = 0
        bins = []; binBase = 0; accSum = 0; accN = 0; accBin = -1
        mouth = []; looks = []
        lastFace = nil; lastMouth = nil; lastFaces = 0; thumb = nil
        lastThumbAt = 0; lastResultAt = 0
    }

    private func step() {
        let b = AVSyncTap.shared.drain(generation: gen, from: cursor)
        if b.generation != gen { let fs = frameSamples; reset(); frameSamples = fs; gen = b.generation }
        addAudio(b.audio, start: b.audioStart)
        cursor = b.audioStart + Int64(b.audio.count)
        // only the newest picture: Vision on every handed frame is the budget (the tap hands ~looksPerSecond)
        for f in b.frames.suffix(2) { look(f.pb, at: f.at) }
        let now = CACurrentMediaTime()
        let every = wantsThumb ? 0.25 : 1.0
        if now - lastResultAt >= every {
            lastResultAt = now
            let snap = analyse()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.running else { return }
                self.onSnapshot?(snap)
            }
        }
    }

    private func addAudio(_ a: [Float], start: Int64) {
        guard !a.isEmpty else { return }
        let bs = Int64(AVSyncLogic.binSamples)
        var pos = start
        for x in a {
            let bin = pos / bs
            if bin != accBin {
                if accBin >= 0, accN > 0 { pushBin(accBin, (accSum / Double(accN)).squareRoot()) }
                accBin = bin; accSum = 0; accN = 0
            }
            accSum += Double(x * x); accN += 1
            pos += 1
        }
        let keep = Int(Self.windowSeconds * 100) + 100
        if bins.count > keep { let d = bins.count - keep; bins.removeFirst(d); binBase += Int64(d) }
    }

    private func pushBin(_ bin: Int64, _ v: Double) {
        if bins.isEmpty { binBase = bin }
        let i = Int(bin - binBase)
        if i < 0 { return }
        while bins.count < i { bins.append(bins.last ?? 0) }    // a gap (should not happen): hold
        if i == bins.count { bins.append(v) } else { bins[i] = v }
    }

    private func look(_ pb: CVPixelBuffer, at: Int64) {
        autoreleasepool { lookInPool(pb, at: at) }    // Vision / Core Image objects go at once, not when the queue drains
    }

    private func lookInPool(_ pb: CVPixelBuffer, at: Int64) {
        let w = Double(CVPixelBufferGetWidth(pb)), h = Double(CVPixelBufferGetHeight(pb))
        guard w > 0, h > 0 else { return }
        let s = min(1, 540 / h)
        var img = CIImage(cvPixelBuffer: pb)
        if s < 1 { img = img.transformed(by: CGAffineTransform(scaleX: s, y: s)) }
        let req = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(ciImage: img, options: [.ciContext: ci])
        try? handler.perform([req])
        let faces = (req.results ?? []).filter { $0.boundingBox.height >= 0.08 }
        let bin = (Double(at) + frameSamples / 2) / Double(AVSyncLogic.binSamples)
        looks.append((bin, faces.count))
        lastFaces = faces.count
        var value = Double.nan
        if faces.count == 1, let f = faces.first {
            let bb = f.boundingBox
            lastFace = CGRect(x: bb.minX, y: 1 - bb.maxY, width: bb.width, height: bb.height)
            if let inner = f.landmarks?.innerLips?.normalizedPoints, inner.count >= 3 {
                let ys = inner.map { Double($0.y) }
                value = (ys.max()! - ys.min()!)          // points are in face-box units: already / face height
            }
            if let outer = f.landmarks?.outerLips?.normalizedPoints, !outer.isEmpty {
                let xs = outer.map { Double($0.x) }, ys = outer.map { Double($0.y) }
                let x0 = bb.minX + xs.min()! * bb.width, x1 = bb.minX + xs.max()! * bb.width
                let y0 = bb.minY + ys.min()! * bb.height, y1 = bb.minY + ys.max()! * bb.height
                lastMouth = CGRect(x: x0, y: 1 - y1, width: x1 - x0, height: y1 - y0)
            } else { lastMouth = nil }
        } else {
            lastFace = faces.count > 1 ? nil : lastFace
            if faces.isEmpty { lastFace = nil; lastMouth = nil }
        }
        mouth.append((bin, value))
        let oldest = Double(binBase) - 50
        if let k = mouth.firstIndex(where: { $0.bin >= oldest }), k > 0 { mouth.removeFirst(k) }
        if let k = looks.firstIndex(where: { $0.bin >= oldest }), k > 0 { looks.removeFirst(k) }
        // a small picture for the window, 4 a second
        let now = CACurrentMediaTime()
        if wantsThumb, now - lastThumbAt >= 0.25 {
            lastThumbAt = now
            let ts = 320 / w
            let small = CIImage(cvPixelBuffer: pb).transformed(by: CGAffineTransform(scaleX: ts, y: ts))
            thumb = ci.createCGImage(small, from: small.extent)
        }
    }

    private func analyse() -> Snapshot {
        var s = Snapshot()
        s.faces = lastFaces
        s.faceBox = lastFace
        s.mouthBox = lastMouth
        s.thumb = wantsThumb ? thumb : nil
        guard bins.count > 2, let lastMouthBin = mouth.last?.bin else { return s }
        let endBin = min(binBase + Int64(bins.count), Int64(lastMouthBin))
        let count = Int(min(Double(Self.windowSeconds * 100), Double(endBin - binBase)))
        guard count > 20 else { return s }
        let first = Int(endBin) - count
        let rms = (0..<count).map { bins[first - Int(binBase) + $0] }
        let audio = rms.map { log($0 + 1e-4) }
        let m = AVSyncLogic.resample(mouth, firstBin: first, count: count)
        s.seconds = Double(count) / 100
        let inWin = looks.filter { $0.bin >= Double(first) }
        s.faceShare = inWin.isEmpty ? 0 : Double(inWin.filter { $0.faces == 1 }.count) / Double(inWin.count)
        if count >= 400, let r = AVSyncLogic.faceSync(mouth: m, audio: audio) {
            s.result = r
            s.usableSeconds = r.usableSeconds
        }
        let tail = min(count, Int(Self.curveSeconds * 100))
        s.mouthCurve = Self.curve(Array(m.suffix(tail)))
        s.audioCurve = Self.curve(Array(audio.suffix(tail)))
        return s
    }

    /// 120 points scaled 0…1 (NaN kept as gaps).
    private static func curve(_ x: [Double]) -> [Double] {
        let n = 120
        guard !x.isEmpty else { return [] }
        let step = max(1, x.count / n)
        var out: [Double] = []
        var i = 0
        while i < x.count {
            let part = x[i..<min(x.count, i + step)].filter { !$0.isNaN }
            out.append(part.isEmpty ? .nan : part.reduce(0, +) / Double(part.count))
            i += step
        }
        let ok = out.filter { !$0.isNaN }
        guard let lo = ok.min(), let hi = ok.max(), hi > lo else { return out.map { $0.isNaN ? .nan : 0.5 } }
        return out.map { $0.isNaN ? .nan : ($0 - lo) / (hi - lo) }
    }
}

/// "방송 중 계속 지켜보기": inputs whose face check is more than one frame off with high confidence. The input
/// tile shows a yellow mark; nothing is changed automatically.
@Observable
final class AVSyncMonitor {
    static let shared = AVSyncMonitor()
    var flagged: Set<UUID> = []
    /// the input being watched (nil = off)
    var watching: UUID?
    /// watching paused: the render loop is over its time budget
    var paused = false
}
