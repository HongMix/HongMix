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

/// Render-thread processing state for one input (channel mode, gate, EQ, compressor).
final class InputDSPState {
    private let eq = ParametricEQProcessor()
    private var compEnv: Float = 0
    private var gateEnv: Float = 0
    private var gateGain: Float = 1
    private let denoiser = Denoiser()
    /// Buses and Master never run NR: on a mix, music or a held note would be learned as noise.
    var allowsDenoise = true
    /// Identifies this strip to the detailed EQ window's spectrum (EQSpectrumTap.watched); never 0.
    var tapID: Int { Int(bitPattern: ObjectIdentifier(self)) }

    private static let rate: Float = 48000
    private let compAttack = expf(-1 / (0.005 * InputDSPState.rate))
    private let compRelease = expf(-1 / (0.120 * InputDSPState.rate))
    private let gateRelease = expf(-1 / (0.050 * InputDSPState.rate))
    private let gateStep: Float = 1 / (0.010 * InputDSPState.rate)   // 10 ms gain ramp

    /// A bus without plugins (process() is not called): still feeds the detailed EQ window's spectrum.
    @inline(__always) func tapOnly(_ buf: UnsafeMutablePointer<Float>, frames n: Int) {
        if EQSpectrumTap.watched == tapID { EQSpectrumTap.ring.write(buf, frames: n) }
    }

    /// Processes interleaved stereo in place.
    func process(_ fx: AudioFX, _ buf: UnsafeMutablePointer<Float>, frames n: Int) {
        // channel selection
        switch fx.channelMode {
        case 1: for i in 0..<n { buf[i * 2 + 1] = buf[i * 2] }
        case 2: for i in 0..<n { buf[i * 2] = buf[i * 2 + 1] }
        case 3: for i in 0..<n { let l = buf[i * 2]; buf[i * 2] = buf[i * 2 + 1]; buf[i * 2 + 1] = l }
        default: break
        }
        // noise reduction first: the gate, EQ and compressor then work on the cleaner sound
        if fx.denoiseOn && allowsDenoise { denoiser.process(buf, frames: n, amountDB: fx.denoiseAmount) }
        if fx.gateOn {
            let thr = powf(10, fx.gateThreshold / 20)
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
        let tap = EQSpectrumTap.watched == tapID
        let tapPre = tap && EQSpectrumTap.preEQ
        if tapPre { EQSpectrumTap.ring.write(buf, frames: n) }
        // EQ: bands switched off never run; flat settings run nothing (old 3-band settings: the same sound, bit for bit)
        if fx.eqOn {
            let settings = fx.eq
            if settings.hasEffect { eq.process(settings, buf, frames: n) }
        }
        if tap && !tapPre { EQSpectrumTap.ring.write(buf, frames: n) }
        if fx.compOn && fx.compRatio > 1 {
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
