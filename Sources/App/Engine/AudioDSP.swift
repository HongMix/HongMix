import Foundation

// Biquad and the parametric EQ: ParametricEQ.swift

/// Feed of the detailed EQ window's live spectrum (DetailedEQWindow / EQSpectrumFeed).
/// The render thread copies the watched strip's audio into `ring` and does nothing else; with no window open
/// `watched` is 0 and each strip costs one integer compare per block.
enum EQSpectrumTap {
    /// `InputDSPState.tapID` of the strip being watched, 0 = none. Written on the main thread, read on the
    /// render thread: a word-sized flag, as AUChainBox.enabled (the reader only ever writes into the ring).
    nonisolated(unsafe) static var watched = 0
    /// Spectrum before the EQ (true) or after it (false).
    nonisolated(unsafe) static var preEQ = false
    /// Single writer (render thread), single reader (the window's analysis queue). Created by the window
    /// before it sets `watched`, so the render thread never creates it.
    static let ring = RealtimeAudioRing(seconds: 0.5)
}

/// What the strip's plugins do to the sound: only settings that are heard (a plugin that is off counts as absent).
struct DSPSettings: Equatable {
    var channelMode = 0
    var denoise: Float = 0            // dB, 0 = off
    var gate: Float? = nil            // threshold, dBFS
    var eq: ParametricEQ? = nil
    var compThreshold: Float = 0
    var compRatio: Float = 1          // 1 = off

    init() {}
    init(_ fx: AudioFX, denoise allowed: Bool) {
        channelMode = (1...3).contains(fx.channelMode) ? fx.channelMode : 0
        if fx.denoiseOn && allowed { denoise = max(0, fx.denoiseAmount) }
        if fx.gateOn { gate = fx.gateThreshold }
        if fx.eqOn && fx.eq.hasEffect { eq = fx.eq }     // flat settings run nothing (old 3-band settings: the same sound, bit for bit)
        if fx.compOn && fx.compRatio > 1 { compThreshold = fx.compThreshold; compRatio = fx.compRatio }
    }
}

/// Channel mode, noise reduction, gate, EQ and compressor of one strip, with their memory. Render thread.
final class DSPChain {
    private let eq = ParametricEQProcessor()
    private var compEnv: Float = 0
    private var gateEnv: Float = 0
    private var gateGain: Float = 1
    private let denoiser = Denoiser()

    private static let rate: Float = 48000
    private let compAttack = expf(-1 / (0.005 * DSPChain.rate))
    private let compRelease = expf(-1 / (0.120 * DSPChain.rate))
    private let gateRelease = expf(-1 / (0.050 * DSPChain.rate))
    private let gateStep: Float = 1 / (0.010 * DSPChain.rate)   // 10 ms gain ramp

    func copyState(from o: DSPChain) {
        eq.copyState(from: o.eq)
        denoiser.copyState(from: o.denoiser)
        compEnv = o.compEnv; gateEnv = o.gateEnv; gateGain = o.gateGain
    }

    /// Interleaved stereo in place. `tap`: this strip's sound goes to the detailed EQ window's spectrum.
    func run(_ fx: DSPSettings, _ buf: UnsafeMutablePointer<Float>, frames n: Int, tap: Bool) {
        // channel selection
        switch fx.channelMode {
        case 1: for i in 0..<n { buf[i * 2 + 1] = buf[i * 2] }
        case 2: for i in 0..<n { buf[i * 2] = buf[i * 2 + 1] }
        case 3: for i in 0..<n { let l = buf[i * 2]; buf[i * 2] = buf[i * 2 + 1]; buf[i * 2 + 1] = l }
        default: break
        }
        // noise reduction first: the gate, EQ and compressor then work on the cleaner sound
        if fx.denoise > 0 { denoiser.process(buf, frames: n, amountDB: fx.denoise) }
        if let threshold = fx.gate {
            let thr = powf(10, threshold / 20)
            for i in 0..<n {
                let level = max(abs(buf[i * 2]), abs(buf[i * 2 + 1]))
                gateEnv = max(level, gateEnv * gateRelease)
                let target: Float = gateEnv >= thr ? 1 : 0
                if gateGain < target { gateGain = min(target, gateGain + gateStep) }
                if gateGain > target { gateGain = max(target, gateGain - gateStep * 0.2) }
                buf[i * 2] *= gateGain
                buf[i * 2 + 1] *= gateGain
            }
        }
        // the detailed EQ window's spectrum: a copy of this strip's sound, only while the window watches it
        let tapPre = tap && EQSpectrumTap.preEQ
        if tapPre { EQSpectrumTap.ring.write(buf, frames: n) }
        if let settings = fx.eq { eq.process(settings, buf, frames: n) }     // bands switched off never run
        if tap && !tapPre { EQSpectrumTap.ring.write(buf, frames: n) }
        if fx.compRatio > 1 {
            let thr = fx.compThreshold
            let ratio = fx.compRatio
            for i in 0..<n {
                let level = max(abs(buf[i * 2]), abs(buf[i * 2 + 1]))
                let coeff = level > compEnv ? compAttack : compRelease
                compEnv = coeff * compEnv + (1 - coeff) * level
                let db = 20 * log10f(max(compEnv, 1e-6))
                if db > thr {
                    let g = powf(10, ((thr + (db - thr) / ratio) - db) / 20)
                    buf[i * 2] *= g
                    buf[i * 2 + 1] *= g
                }
            }
        }
    }
}

/// Render-thread processing state for one input or bus. A plugin switched on or off, or a setting moved, took effect between two
/// blocks: a step in the sound, a click. Now both settings run for that one block and it fades from the old sound to the new.
final class InputDSPState {
    private var chain = DSPChain(), spare = DSPChain()
    private var last: DSPSettings? = nil              // of the last block, nil = none yet
    private static let part = 256
    private let old = UnsafeMutablePointer<Float>.allocate(capacity: InputDSPState.part * 2)
    /// Buses and Master never run NR: on a mix, music or a held note would be learned as noise.
    var allowsDenoise = true
    /// Identifies this strip to the detailed EQ window's spectrum (EQSpectrumTap.watched); never 0.
    var tapID: Int { Int(bitPattern: ObjectIdentifier(self)) }
    /// The last block was changed by a plugin: one more has to go through process(), also when all are off now.
    var running: Bool { last.map { $0 != DSPSettings() } ?? false }

    deinit { old.deallocate() }

    /// A bus without plugins (process() is not called): still feeds the detailed EQ window's spectrum.
    @inline(__always) func tapOnly(_ buf: UnsafeMutablePointer<Float>, frames n: Int) {
        if last == nil { last = DSPSettings() }
        if EQSpectrumTap.watched == tapID { EQSpectrumTap.ring.write(buf, frames: n) }
    }

    /// Processes interleaved stereo in place. `goesOn` false: the strip was silent before this block, there is nothing to fade from.
    func process(_ fx: AudioFX, _ buf: UnsafeMutablePointer<Float>, frames n: Int, goesOn: Bool = true) {
        let now = DSPSettings(fx, denoise: allowsDenoise), tap = EQSpectrumTap.watched == tapID
        guard let was = last, was != now, goesOn, n > 0 else {
            last = now
            chain.run(now, buf, frames: n, tap: tap)
            return
        }
        last = now
        let from = chain, to = spare
        to.copyState(from: from)
        chain = to
        spare = from
        let step = 1 / Float(n)
        var at = 0
        while at < n {
            let k = min(Self.part, n - at), p = buf + at * 2
            old.update(from: p, count: k * 2)
            from.run(was, old, frames: k, tap: false)
            to.run(now, p, frames: k, tap: tap)
            for i in 0..<k {
                let t = Float(at + i + 1) * step
                p[i * 2] = old[i * 2] + (p[i * 2] - old[i * 2]) * t
                p[i * 2 + 1] = old[i * 2 + 1] + (p[i * 2 + 1] - old[i * 2 + 1]) * t
            }
            at += k
        }
    }
}
