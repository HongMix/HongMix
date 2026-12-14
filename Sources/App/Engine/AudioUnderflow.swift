import Foundation

/// 2.9.6 audio underflows (plan: memory audio-underflow-plan-296). Pure logic, tested in tests/audiounderflow.
///
/// 1. Measure: an input ring that runs dry is judged ~1.5 s later from how much sound the source delivered
///    around it. Most of the missing time delivered late (a burst after the gap) = "audio arrived but HongMix's
///    ring starved" — the real regression, and what a bigger buffer fixes. Missing for good = "source sent no
///    audio" (stall, flap, a source that stopped or dropped its sound).
/// 2. Concealment (option `audioConcealUnderflow`, on by default since 248): a short gap is filled with the last 10 ms of sound
///    played back and forth (no step at the joins), held 10 ms and faded out by 40 ms, instead of silence.
/// 3. Adaptive jitter buffer (option `audioAdaptiveJitter`, off, NDI and network streams): each starved
///    underflow raises the ring target by up to 40 ms; after 20 s without one it comes down by 2 ms a second;
///    an underflow judged "source sent no audio" gives its step back (5 ms a second).
///    Lip sync: HongMix has no per-input video delay to hold the picture back by the same amount, so the extra
///    is capped at one output frame (`maxExtra`, the mixer passes the program frame length): at most one frame
///    of sound behind picture, shown in Statistics (Audio buffer "(+n)") and inputStats audioJitterExtraMs.
///
/// Everything here runs on the mixer thread with no allocation and no lock (the state lives in each input's
/// `UnderflowState`, allocated with the input).
enum AudioUnderflow {
    static let concealKey = "audioConcealUnderflow"
    static let jitterKey = "audioAdaptiveJitter"
    /// 2.9.6 (248): concealment is on unless the operator turned it off (soak A/B: ring starved 13 -> 1, lip
    /// sync unchanged). An unset key reads as on.
    static var concealEnabled: Bool { UserDefaults.standard.object(forKey: concealKey) as? Bool ?? true }
    static let rate = 48000.0

    // MARK: 1. judging an underflow

    /// Seconds between samples of the ring's written counter.
    static let markEvery = 0.5
    /// Seconds after an underflow before it is judged (a late burst has arrived by then).
    static let judgeAfter = 1.5
    /// More missing than this (frames) = the source really sent nothing for that time.
    static let lostFrames = 1440.0     // 30 ms

    struct Judge: Equatable {
        private(set) var markTime = -1.0
        private(set) var markWritten: Int64 = 0
        private(set) var prevTime = -1.0
        private(set) var prevWritten: Int64 = 0
        /// Delivery rate learned between marks without an underflow (frames/s).
        private(set) var rate = AudioUnderflow.rate
        private(set) var pending = false
        private(set) var pendingSince = 0.0
        private(set) var pendingEvents = 0
        private var refTime = 0.0
        private var refWritten: Int64 = 0

        /// Whether `update` wants the ring's written count now (keeps the ring's lock off most blocks).
        func wantsWritten(at now: Double) -> Bool {
            markTime < 0 || now - markTime >= AudioUnderflow.markEvery || (pending && now - pendingSince >= AudioUnderflow.judgeAfter)
        }

        /// An underflow (the ring had fewer frames than the block). Events within one pending window are judged together.
        mutating func underflow(at now: Double, written: Int64) {
            if pending { pendingEvents += 1; return }
            pending = true
            pendingSince = now
            pendingEvents = 1
            // reference: the older mark (0.5–1 s before), so the time just before the gap is inside the window
            if prevTime >= 0 { refTime = prevTime; refWritten = prevWritten }
            else if markTime >= 0 { refTime = markTime; refWritten = markWritten }
            else { refTime = now; refWritten = written }
        }

        /// Returns the judged events (silent, starved) when a pending underflow is decided, else nil.
        mutating func update(at now: Double, written: Int64) -> (silent: Int, starved: Int)? {
            var result: (Int, Int)?
            if pending && now - pendingSince >= AudioUnderflow.judgeAfter {
                let span = now - refTime
                let expected = span * rate
                let delivered = Double(written - refWritten)
                let lost = expected - delivered > AudioUnderflow.lostFrames
                result = lost ? (pendingEvents, 0) : (0, pendingEvents)
                pending = false
                pendingEvents = 0
                markTime = -1      // restart the marks: the window held a gap, it says nothing about the rate
            }
            if markTime < 0 || now - markTime >= AudioUnderflow.markEvery {
                if !pending, markTime >= 0, now > markTime {
                    let r = Double(written - markWritten) / (now - markTime)
                    // only a steady window teaches the rate (a resumed burst or a pause would skew it)
                    if r > 0.9 * rate && r < 1.1 * rate { rate += 0.2 * (r - rate) }
                }
                prevTime = markTime; prevWritten = markWritten
                markTime = now; markWritten = written
            }
            return result
        }
    }

    // MARK: 2. concealment

    static let historyFrames = 480      // 10 ms
    static let concealHold = 480        // full level for 10 ms
    static let concealMax = 1920        // silent after 40 ms
    static let concealFadeIn = 64       // the real sound before it was faded out: come back in from 0

    /// Gain of concealed frame `k` (0 = first frame after the real sound).
    static func concealGain(_ k: Int) -> Float {
        guard k < concealMax else { return 0 }
        let fin = min(1, Float(k + 1) / Float(concealFadeIn))
        let fout = k < concealHold ? 1 : max(0, 1 - Float(k - concealHold + 1) / Float(concealMax - concealHold))
        return fin * fout
    }

    /// History index of concealed frame `k`: back from the newest frame, then forward, and so on (ping-pong).
    static func mirrorIndex(_ k: Int, history h: Int) -> Int {
        guard h > 1 else { return 0 }
        let period = 2 * (h - 1)
        let m = k % period
        return m < h - 1 ? h - 1 - m : m - (h - 1)
    }

    /// Keeps the newest `historyFrames` of a block that read in full (interleaved stereo).
    static func remember(_ block: UnsafePointer<Float>, frames: Int, into s: UnderflowState) {
        let h = historyFrames
        if frames >= h {
            s.history.update(from: block + (frames - h) * 2, count: h * 2)
        } else {
            // shift the older part left (forward copy: the source is ahead of the destination), new frames at the end
            let keep = (h - frames) * 2, by = frames * 2
            for i in 0..<keep { s.history[i] = s.history[i + by] }
            (s.history + keep).update(from: block, count: by)
        }
        s.historyFilled = min(h, s.historyFilled + frames)
        s.concealed = 0
    }

    /// Fills `frames` frames at `dst` with concealment (silence when the history is empty or used up).
    /// Returns true while it still produced sound.
    @discardableResult
    static func conceal(into dst: UnsafeMutablePointer<Float>, frames: Int, state s: UnderflowState) -> Bool {
        guard s.historyFilled >= 64, s.concealed < concealMax else {
            dst.initialize(repeating: 0, count: frames * 2)
            return false
        }
        let h = historyFrames
        let base = h - s.historyFilled          // a partly filled history: use only its valid end
        let valid = s.historyFilled
        for i in 0..<frames {
            let k = s.concealed + i
            let g = concealGain(k)
            if g == 0 { dst[i * 2] = 0; dst[i * 2 + 1] = 0; continue }
            let j = base + mirrorIndex(k, history: valid)
            dst[i * 2] = s.history[j * 2] * g
            dst[i * 2 + 1] = s.history[j * 2 + 1] * g
        }
        s.concealed = min(concealMax, s.concealed + frames)
        return true
    }

    // MARK: 3. adaptive jitter buffer

    static let jitterStep = 1920           // +40 ms per starved underflow at most (less when the cap is smaller)
    static let jitterMax = 9600            // absolute ceiling; the mixer caps it at one frame (lip sync)

    /// One output frame in ring frames (48 kHz), the adaptive extra's cap; 0 when the frame length is unknown.
    static func frameCap(tickSeconds: Double) -> Int {
        guard tickSeconds.isFinite, tickSeconds > 0 else { return 0 }
        return min(jitterMax, Int((tickSeconds * rate).rounded()))
    }
    static let jitterStableSeconds = 20.0
    static let jitterShrinkPerSecond = 96.0     // 2 ms/s (the drift resampler absorbs up to 5 ms/s)
    static let jitterUndoPerSecond = 240.0      // 5 ms/s

    struct Jitter: Equatable {
        private(set) var extra = 0
        private(set) var lastGrow = -1e9
        private var undo = 0                 // frames still to give back (steps judged "no audio")
        private var unjudgedSteps = 0        // steps taken for underflows not judged yet
        private var acc = 0.0

        /// A live underflow: grow at once (the ring re-primes now anyway, so the bigger target costs no extra gap).
        /// Returns the frames added.
        mutating func underflow(at now: Double, maxExtra: Int = AudioUnderflow.jitterMax) -> Int {
            let add = max(0, min(AudioUnderflow.jitterStep, min(maxExtra, AudioUnderflow.jitterMax) - extra))
            extra += add
            lastGrow = now
            if add > 0 { unjudgedSteps += 1 }
            return add
        }

        /// The judge's verdict on the pending underflows: steps for "source sent no audio" are given back.
        mutating func judged(silent: Int, starved: Int) {
            guard unjudgedSteps > 0 else { return }
            if starved == 0 && silent > 0 { undo = min(extra, undo + unjudgedSteps * AudioUnderflow.jitterStep) }   // ≤ extra
            unjudgedSteps = 0
        }

        /// One mixed block of `frames`: returns the frames taken off the target now (0 most of the time).
        mutating func tick(at now: Double, frames: Int) -> Int {
            guard extra > 0 else { acc = 0; return 0 }
            let seconds = Double(frames) / AudioUnderflow.rate
            if undo > 0 {
                acc += AudioUnderflow.jitterUndoPerSecond * seconds
            } else if now - lastGrow >= AudioUnderflow.jitterStableSeconds {
                acc += AudioUnderflow.jitterShrinkPerSecond * seconds
            } else {
                return 0
            }
            let take = min(extra, Int(acc))
            guard take > 0 else { return 0 }
            acc -= Double(take)
            extra -= take
            if undo > 0 { undo = max(0, undo - take) }
            return take
        }

        /// The cap got smaller (a faster output format): drop the excess now. Returns the frames removed.
        mutating func clamp(to maxExtra: Int) -> Int {
            let over = extra - max(0, maxExtra)
            guard over > 0 else { return 0 }
            extra -= over
            undo = min(undo, extra)
            return over
        }

        mutating func reset() { self = Jitter() }
    }
}

/// Per input, mixer thread only (allocated with the input, so nothing is allocated while mixing).
final class UnderflowState {
    let history = UnsafeMutablePointer<Float>.allocate(capacity: AudioUnderflow.historyFrames * 2)
    var historyFilled = 0
    var concealed = 0
    var judge = AudioUnderflow.Judge()
    var jitter = AudioUnderflow.Jitter()
    /// The jitter extra last published to the stats (ms), so the diagnostics lock is taken only on a change.
    var publishedExtraMs = 0

    init() { history.initialize(repeating: 0, count: AudioUnderflow.historyFrames * 2) }
    deinit { history.deallocate() }
}
