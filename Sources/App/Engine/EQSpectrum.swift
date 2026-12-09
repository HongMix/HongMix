import Accelerate
import Foundation

/// Live spectrum of the detailed EQ graph: FFT (Hann window) of the newest samples, mono, on log-spaced points
/// between 20 Hz and 20 kHz, smoothed (fast rise, slow fall), in dBFS (a full-scale sine ≈ 0 dB at 1 kHz).
/// A +3 dB/octave tilt around 1 kHz makes speech and music look about flat, as in most EQ plugins.
/// Runs on the window's analysis queue, never on the render thread. One caller at a time (not thread-safe).
final class SpectrumAnalyzer {
    let fftSize: Int
    let points: Int
    let rate: Double
    static let minFreq = 20.0, maxFreq = 20000.0
    /// Shown range: anything below is drawn at the floor.
    static let floorDB: Float = -96
    static let tiltPerOctave: Float = 3

    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var history: [Float]          // mono, circular
    private var writePos = 0
    private var window: [Float]
    private var frame: [Float]
    private var real: [Float], imag: [Float]
    private var power: [Float]
    private var lo: [Int], hi: [Int]       // FFT bins of each point
    private var exact: [Double]            // fractional bin of each point (interpolated where bins are sparse)
    private var tilt: [Float]
    /// Smoothed level of each point (dBFS + tilt).
    private(set) var levels: [Float]

    init(fftSize: Int = 4096, points: Int = 240, rate: Double = 48000) {
        var l = 0
        while (1 << l) < fftSize { l += 1 }
        self.fftSize = 1 << l
        self.points = points
        self.rate = rate
        log2n = vDSP_Length(l)
        setup = vDSP_create_fftsetup(vDSP_Length(l), FFTRadix(kFFTRadix2))!
        let n = self.fftSize, half = n / 2
        history = [Float](repeating: 0, count: n)
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_DENORM))
        frame = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: half)
        imag = [Float](repeating: 0, count: half)
        power = [Float](repeating: 0, count: half)
        levels = [Float](repeating: Self.floorDB, count: points)
        lo = []; hi = []; exact = []; tilt = []
        let binHz = rate / Double(n)
        for i in 0..<points {
            let f = Self.frequency(ofPoint: i, points: points)
            let f0 = Self.frequency(ofPoint: Double(i) - 0.5, points: points)
            let f1 = Self.frequency(ofPoint: Double(i) + 0.5, points: points)
            lo.append(max(1, Int((f0 / binHz).rounded(.up))))
            hi.append(min(half - 1, Int((f1 / binHz).rounded(.down))))
            exact.append(min(Double(half - 2), max(1, f / binHz)))
            tilt.append(Self.tiltPerOctave * Float(log2(f / 1000)))
        }
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Frequency of display point `i` (0 = 20 Hz, points-1 = 20 kHz), log spaced.
    static func frequency(ofPoint i: Double, points: Int) -> Double {
        minFreq * pow(maxFreq / minFreq, i / Double(max(1, points - 1)))
    }
    static func frequency(ofPoint i: Int, points: Int) -> Double { frequency(ofPoint: Double(i), points: points) }

    /// Interleaved stereo in; kept as mono (L+R)/2.
    func push(stereo: UnsafePointer<Float>, frames: Int) {
        let n = fftSize
        for i in 0..<frames {
            history[writePos] = 0.5 * (stereo[i * 2] + stereo[i * 2 + 1])
            writePos += 1
            if writePos == n { writePos = 0 }
        }
    }

    /// No sound arrived (strip not playing): the spectrum falls away instead of freezing.
    func pushSilence(frames: Int) {
        let n = fftSize
        for _ in 0..<min(frames, n) {
            history[writePos] = 0
            writePos += 1
            if writePos == n { writePos = 0 }
        }
    }

    /// One analysis of the newest `fftSize` samples; updates and returns `levels`.
    @discardableResult
    func analyze() -> [Float] {
        let n = fftSize, half = n / 2
        // oldest → newest, windowed
        history.withUnsafeBufferPointer { h in
            frame.withUnsafeMutableBufferPointer { f in
                let tail = n - writePos
                f.baseAddress!.update(from: h.baseAddress! + writePos, count: tail)
                (f.baseAddress! + tail).update(from: h.baseAddress!, count: writePos)
            }
        }
        vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(n))
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                frame.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                ip[0] = 0           // packed Nyquist; DC is not drawn
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        // zrip is 2 × the DFT; a Hann-windowed sine of amplitude A peaks at A·N/4 → |X|·2/N = A
        let scale = 2 / Float(n)
        let scaleDB = 20 * log10f(scale)
        for i in 0..<points {
            var p: Float
            if hi[i] >= lo[i] {
                p = 0
                for k in lo[i]...hi[i] { p = max(p, power[k]) }
            } else {
                let x = exact[i], k = Int(x), t = Float(x - Double(k))
                p = power[k] * (1 - t) + power[k + 1] * t
            }
            var db = 10 * log10f(max(p, 1e-20)) + scaleDB + tilt[i]
            db = max(Self.floorDB, db)
            let old = levels[i]
            levels[i] = db > old ? old + (db - old) * 0.7 : old + (db - old) * 0.2
        }
        return levels
    }
}
