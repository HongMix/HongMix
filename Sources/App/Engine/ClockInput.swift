import Foundation
import AppKit
import CoreVideo
import QuartzCore

/// Input "Clock": the time, a countdown (from a duration or to a time of day), count up or a stopwatch, drawn as
/// large digits or as a studio clock (a ring of 60 second dots around the time). By default "never on air"
/// (InputConfig.neverOnAir): shown in a MultiView or on a monitor, not switched. What it shows is ClockFace
/// (ClockFace.swift, tested); this draws it 10× a second on its own queue, only when the picture changes.
final class ClockInput: InputSource {
    /// Main thread; the drawing queue reads its copy under `lock`.
    @Published var settings: ClockSettings {
        didSet {
            config.clock = settings
            lock.lock(); drawSettings = settings; lastKey = nil; lock.unlock()
        }
    }
    @Published private(set) var running = false

    private let lock = NSLock()
    private var drawSettings: ClockSettings
    private var clockTimer = ClockTimer()            // under `lock`
    private var lastKey: String?                     // what the last frame showed (under `lock`)
    private var tick: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "hongmix.clock", qos: .userInitiated)
    private var pool: CVPixelBufferPool?
    private static let size = (w: 1920, h: 1080)

    override init(config: InputConfig) {
        let s = config.clock ?? ClockSettings()
        settings = s
        drawSettings = s
        super.init(config: config)
        self.config.clock = s
        video.followsProgramRate = true
        if s.mode == .countup { clockTimer.start(at: CACurrentMediaTime()); running = true }
    }

    override func start() {
        pool = PixelBufferFactory.makePool(width: Self.size.w, height: Self.size.h, minimumCount: 3)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in self?.draw() }
        t.resume()
        tick = t
        postStatus(Int32(MC_STATE_RUNNING), L("시계"))
    }

    override func stop() {
        tick?.cancel()
        tick = nil
    }

    // MARK: Timer keys (window, API)

    func startTimer() { lock.lock(); clockTimer.start(at: CACurrentMediaTime()); lock.unlock(); running = true; redraw() }
    func stopTimer() { lock.lock(); clockTimer.stop(at: CACurrentMediaTime()); lock.unlock(); running = false; redraw() }
    func resetTimer() { lock.lock(); clockTimer.reset(at: CACurrentMediaTime()); lock.unlock(); redraw() }
    func toggleTimer() { running ? stopTimer() : startTimer() }
    private func redraw() { lock.lock(); lastKey = nil; lock.unlock() }

    // MARK: Drawing (own queue)

    private func draw() {
        lock.lock()
        let s = drawSettings
        let elapsed = clockTimer.elapsed(at: CACurrentMediaTime())
        lock.unlock()
        let r = ClockFace.reading(s, now: Date(), elapsed: elapsed)
        let key = r.main + "|" + (r.date ?? "") + "|\(r.ringSecond)|\(r.over)"
        lock.lock()
        if key == lastKey { lock.unlock(); return }
        lastKey = key
        lock.unlock()
        guard let pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: Self.size.w, height: Self.size.h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        ClockPainter.paint(ctx, s, r, w: CGFloat(Self.size.w), h: CGFloat(Self.size.h))
        video.store(pb)
    }

}
