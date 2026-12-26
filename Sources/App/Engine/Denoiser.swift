import Foundation

/// Light noise reduction without delay: a 5-band downward expander that learns the noise floor itself.
///
/// The sound is split into bands (below 200 Hz, 200–800, 800–3k, 3k–8k, above 8k) by subtracting low-passed
/// parts, so the bands always add up to the input exactly. Per band an envelope follows the level and a slow
/// "noise floor" settles on the quiet parts. A band that is not clearly above its floor is turned down, at most
/// by `amountDB`; sound well above the noise (voice, music) passes at full level. No look-ahead, no FFT:
/// zero latency and a few filters per sample. Works on steady noise (hiss, hum, fans), not on clicks or voices.
/// Render thread only.
final class Denoiser {
    static let rate: Float = 48000
    private static let crossovers: [Float] = [200, 800, 3000, 8000]
    private static let bands = crossovers.count + 1

    /// 2nd-order Butterworth low-pass (transposed direct form II)
    private struct LowPass {
        var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
        var z1: Float = 0, z2: Float = 0
        init(_ freq: Float) {
            let w0 = 2 * Float.pi * freq / Denoiser.rate
            let cw = cosf(w0), alpha = sinf(w0) / (2 * 0.7071)
            let a0 = 1 + alpha
            b0 = (1 - cw) / 2 / a0; b1 = (1 - cw) / a0; b2 = b0
            a1 = -2 * cw / a0; a2 = (1 - alpha) / a0
        }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private var lpL = Denoiser.crossovers.map { LowPass($0) }
    private var lpR = Denoiser.crossovers.map { LowPass($0) }
    private var env = [Float](repeating: 0, count: Denoiser.bands)
    private var floor = [Float](repeating: Denoiser.floorStart, count: Denoiser.bands)   // −60 dBFS, settles onto the noise
    private var gain = [Float](repeating: 1, count: Denoiser.bands)
    private var bl = [Float](repeating: 0, count: Denoiser.bands)     // scratch: one sample split into bands
    private var br = [Float](repeating: 0, count: Denoiser.bands)

    private static func coeff(_ seconds: Float) -> Float { expf(-1 / (seconds * rate)) }
    private let envCoef = Denoiser.coeff(0.010)           // level follower: 10 ms
    private let floorFall = Denoiser.coeff(1.0)           // floor moves down onto quieter parts in ~1 s
    private let floorFallFast = Denoiser.coeff(0.15)      // … fast while it is far above (start, after a change)
    private let floorRise = powf(10, 2.0 / 20 / Denoiser.rate)   // and creeps up 2 dB per second …
    /// … but only while the band is near the floor (noise), never above −40 dBFS, never below −120 dBFS: a held
    /// note or continuous music is not learned as noise, and digital silence can't freeze the floor (denormals).
    private let floorRiseFast = powf(10, 6.0 / 20 / Denoiser.rate)   // 6 dB/s while far below the level
    private static let floorStart: Float = 0.001
    private static let floorMax: Float = 0.01
    private static let floorMin: Float = 1e-5     // −100 dBFS
    private let gainUp = Denoiser.coeff(0.003)            // opens in 3 ms (no clipped word starts)
    private let gainDown = Denoiser.coeff(0.080)          // closes in 80 ms (no pumping)
    /// a band counts as "sound" above floor × this (+9 dB)
    private let margin: Float = 2.8

    /// Memory of another one (InputDSPState fades between two). No allocation: the arrays keep their size.
    func copyState(from o: Denoiser) {
        for j in 0..<Denoiser.crossovers.count { lpL[j] = o.lpL[j]; lpR[j] = o.lpR[j] }
        for k in 0..<Denoiser.bands { env[k] = o.env[k]; floor[k] = o.floor[k]; gain[k] = o.gain[k] }
    }

    /// Interleaved stereo, in place. Both channels share the band gains (keeps the stereo image).
    func process(_ buf: UnsafeMutablePointer<Float>, frames n: Int, amountDB: Float) {
        guard amountDB > 0 else { return }
        let minGain = powf(10, -min(amountDB, 40) / 20)
        let nb = Denoiser.bands, nc = Denoiser.crossovers.count
        let envC = envCoef, fall = floorFall, fallFast = floorFallFast, rise = floorRise, riseFast = floorRiseFast, up = gainUp, down = gainDown, mg = margin
        // the state as raw buffers for the sample loop (no per-sample exclusivity checks on class arrays)
        lpL.withUnsafeMutableBufferPointer { LL in lpR.withUnsafeMutableBufferPointer { LR in
        env.withUnsafeMutableBufferPointer { E in floor.withUnsafeMutableBufferPointer { F in
        gain.withUnsafeMutableBufferPointer { G in bl.withUnsafeMutableBufferPointer { BL in br.withUnsafeMutableBufferPointer { BR in
            for i in 0..<n {
                var rl = buf[i * 2], rr = buf[i * 2 + 1]
                for k in 0..<nc {
                    let l = LL[k].process(rl), r = LR[k].process(rr)
                    BL[k] = l; BR[k] = r
                    rl -= l; rr -= r
                }
                BL[nb - 1] = rl; BR[nb - 1] = rr
                var outL: Float = 0, outR: Float = 0
                for k in 0..<nb {
                    let level = max(abs(BL[k]), abs(BR[k]))
                    let e = max(Denoiser.floorMin, envC * E[k] + (1 - envC) * level)
                    E[k] = e
                    var f = F[k]
                    if e < f {
                        let c = e * 4 < f ? fallFast : fall
                        f = c * f + (1 - c) * e
                    } else {
                        f *= e > f * mg * 4 ? riseFast : rise   // creeps up (faster from far below, e.g.
                    }                                           // after silence); capped at floorMax below
                    f = min(Denoiser.floorMax, max(Denoiser.floorMin, f))
                    F[k] = f
                    let thr = f * mg
                    var target: Float = 1
                    if e < thr {
                        let x = e / thr
                        target = max(minGain, x * x)      // 1:3 expander below the threshold
                    }
                    let c = target > G[k] ? up : down
                    let g = c * G[k] + (1 - c) * target
                    G[k] = g
                    outL += BL[k] * g
                    outR += BR[k] * g
                }
                buf[i * 2] = outL
                buf[i * 2 + 1] = outR
            }
            // a NaN/inf sample must not poison the state for good
            var ok = n == 0 || (buf[(n - 1) * 2].isFinite && buf[(n - 1) * 2 + 1].isFinite)
            for k in 0..<nb where !(E[k].isFinite && F[k].isFinite && G[k].isFinite) { ok = false }
            if !ok {
                for k in 0..<nb { E[k] = 0; F[k] = Denoiser.floorStart; G[k] = 1 }
                for j in 0..<nc { LL[j] = LowPass(Denoiser.crossovers[j]); LR[j] = LowPass(Denoiser.crossovers[j]) }
            }
        } } } } } } }
    }
}
