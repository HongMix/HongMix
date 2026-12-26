import Foundation

// Detailed (parametric) EQ of a channel strip: high-pass, 4 bands, low-pass.
// Pure logic, no UI imports (tests/parametriceq compiles this file alone).

/// Biquad filter (RBJ audio EQ cookbook), transposed direct form II.
struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0

    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    enum Kind { case lowShelf, peak, highShelf, lowPass, highPass }

    /// Shelves: `q` 0.707 is the slope the 3-band EQ always used (S = 1); other values steepen (with a bump) or soften it.
    static func make(_ kind: Kind, freq: Float, gainDB: Float, q: Float = 0.707, rate: Float = 48000) -> Biquad {
        let A = powf(10, gainDB / 40)
        let w0 = 2 * Float.pi * freq / rate
        let cw = cosf(w0), sw = sinf(w0)
        var b0: Float, b1: Float, b2: Float, a0: Float, a1: Float, a2: Float
        switch kind {
        case .peak:
            let alpha = sw / (2 * q)
            b0 = 1 + alpha * A
            b1 = -2 * cw
            b2 = 1 - alpha * A
            a0 = 1 + alpha / A
            a1 = -2 * cw
            a2 = 1 - alpha / A
        case .lowShelf:
            // × (0.707 / q) is exactly × 1 at the default: the same coefficients, bit for bit, as before
            let alpha = sw / 2 * sqrtf(2) * (0.707 / q)
            let s = 2 * sqrtf(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s)
            b1 = 2 * A * ((A - 1) - (A + 1) * cw)
            b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s
            a1 = -2 * ((A - 1) + (A + 1) * cw)
            a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let alpha = sw / 2 * sqrtf(2) * (0.707 / q)
            let s = 2 * sqrtf(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s)
            b1 = -2 * A * ((A - 1) + (A + 1) * cw)
            b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s
            a1 = 2 * ((A - 1) - (A + 1) * cw)
            a2 = (A + 1) - (A - 1) * cw - s
        case .lowPass:
            let alpha = sw / (2 * q)
            b0 = (1 - cw) / 2
            b1 = 1 - cw
            b2 = (1 - cw) / 2
            a0 = 1 + alpha
            a1 = -2 * cw
            a2 = 1 - alpha
        case .highPass:
            let alpha = sw / (2 * q)
            b0 = (1 + cw) / 2
            b1 = -(1 + cw)
            b2 = (1 + cw) / 2
            a0 = 1 + alpha
            a1 = -2 * cw
            a2 = 1 - alpha
        }
        return Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    /// |H| in dB at `freq` (the filter's coefficients, not its state).
    func magnitudeDB(at freq: Double, rate: Double = 48000) -> Double {
        let w = 2 * Double.pi * freq / rate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        // numerator / denominator evaluated at z = e^{jw}: b0 + b1 e^{-jw} + b2 e^{-2jw}
        let nr = Double(b0) + Double(b1) * c1 + Double(b2) * c2
        let ni = -(Double(b1) * s1 + Double(b2) * s2)
        let dr = 1 + Double(a1) * c1 + Double(a2) * c2
        let di = -(Double(a1) * s1 + Double(a2) * s2)
        let num = nr * nr + ni * ni, den = dr * dr + di * di
        return 10 * log10(max(num, 1e-30) / max(den, 1e-30))
    }
}

/// Shape of one EQ band. Raw values are saved in projects: never renumber.
enum EQBandType: Int, Codable, CaseIterable {
    case bell = 0, lowShelf = 1, highShelf = 2
}

/// One band of the detailed EQ.
struct EQBand: Codable, Equatable {
    var on = true
    var type: EQBandType = .bell
    var freq: Float = 1000          // Hz, 20…20000
    var gain: Float = 0             // dB, ±18
    var q: Float = 0.707            // 0.1…10

    static let freqRange: ClosedRange<Float> = 20...20000
    static let gainRange: ClosedRange<Float> = -18...18
    static let qRange: ClosedRange<Float> = 0.1...10

    init(on: Bool = true, type: EQBandType = .bell, freq: Float = 1000, gain: Float = 0, q: Float = 0.707) {
        self.on = on; self.type = type; self.freq = freq; self.gain = gain; self.q = q
    }

    private enum CodingKeys: String, CodingKey { case on, type, freq, gain, q }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EQBand()
        on = c.value(.on, d.on)
        type = c.value(.type, d.type)
        freq = c.value(.freq, d.freq)
        gain = c.value(.gain, d.gain)
        q = c.value(.q, d.q)
        self = clamped                          // a hand-edited or damaged file never reaches the filters out of range
    }

    /// Changes the sound (a 0 dB bell or shelf is an exact pass-through).
    var isActive: Bool { on && gain != 0 }

    /// Same shape (on, type, frequency, Q), whatever the gain.
    func sameShape(_ o: EQBand) -> Bool { on == o.on && type == o.type && freq == o.freq && q == o.q }

    /// Values kept in range (from a drag, a typed number or a hand-edited project).
    var clamped: EQBand {
        var b = self
        b.freq = Self.clamp(freq.isFinite ? freq : 1000, Self.freqRange)
        b.gain = Self.clamp(gain.isFinite ? gain : 0, Self.gainRange)
        b.q = Self.clamp(q.isFinite ? q : 0.707, Self.qRange)
        return b
    }

    static func clamp(_ v: Float, _ r: ClosedRange<Float>) -> Float { min(r.upperBound, max(r.lowerBound, v)) }

    func biquad(rate: Float) -> Biquad {
        let kind: Biquad.Kind
        switch type {
        case .bell: kind = .peak
        case .lowShelf: kind = .lowShelf
        case .highShelf: kind = .highShelf
        }
        let f = min(freq, rate * 0.49)      // stays below Nyquist at any rate
        return Biquad.make(kind, freq: f, gainDB: gain, q: max(0.05, q), rate: rate)
    }
}

/// The detailed EQ of a strip: high-pass (low cut), bands 1–4, low-pass (high cut).
/// Bands 1–3 default to the old 3-slider EQ (low shelf 100 Hz, bell 1 kHz Q 0.9, high shelf 8 kHz):
/// their gains are the simple view's Low / Mid / High.
struct ParametricEQ: Codable, Equatable {
    /// Band `i` as it starts (and as "reset" / a double-click puts it back). No array: AudioFX() is made on the render thread.
    static func defaultBand(_ i: Int) -> EQBand {
        switch i {
        case 0: return EQBand(on: true, type: .lowShelf, freq: 100, gain: 0, q: 0.707)
        case 1: return EQBand(on: true, type: .bell, freq: 1000, gain: 0, q: 0.9)
        case 2: return EQBand(on: true, type: .highShelf, freq: 8000, gain: 0, q: 0.707)
        default: return EQBand(on: false, type: .bell, freq: 3000, gain: 0, q: 1.0)
        }
    }
    static let passFreqRange: ClosedRange<Float> = 20...20000

    var band1 = ParametricEQ.defaultBand(0)
    var band2 = ParametricEQ.defaultBand(1)
    var band3 = ParametricEQ.defaultBand(2)
    var band4 = ParametricEQ.defaultBand(3)
    var hpOn = false
    var hpFreq: Float = 80
    var hpSlope = 12                 // dB/oct: 12 or 24
    var lpOn = false
    var lpFreq: Float = 16000
    var lpSlope = 12

    init() {}

    /// The old 3-slider EQ with these gains (how a project without the detailed EQ sounds).
    init(low: Float, mid: Float, high: Float) {
        band1.gain = low
        band2.gain = mid
        band3.gain = high
    }

    /// From a saved AudioFX: the detailed EQ if one was saved ("eqDetail"), bands 1–3's gains from the old
    /// keys eqLow / eqMid / eqHigh (always written, and the only ones an older HongMix changes).
    static func decoded(_ saved: ParametricEQ?, low: Float, mid: Float, high: Float) -> ParametricEQ {
        var e = saved ?? ParametricEQ()
        e.band1.gain = low
        e.band2.gain = mid
        e.band3.gain = high
        return e
    }

    private enum CodingKeys: String, CodingKey {
        case band1, band2, band3, band4, hpOn, hpFreq, hpSlope, lpOn, lpFreq, lpSlope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ParametricEQ()
        band1 = c.value(.band1, d.band1)
        band2 = c.value(.band2, d.band2)
        band3 = c.value(.band3, d.band3)
        band4 = c.value(.band4, d.band4)
        hpOn = c.value(.hpOn, d.hpOn)
        hpFreq = c.value(.hpFreq, d.hpFreq)
        hpSlope = c.value(.hpSlope, d.hpSlope)
        lpOn = c.value(.lpOn, d.lpOn)
        lpFreq = c.value(.lpFreq, d.lpFreq)
        lpSlope = c.value(.lpSlope, d.lpSlope)
    }

    subscript(i: Int) -> EQBand {
        get {
            switch i { case 0: return band1; case 1: return band2; case 2: return band3; default: return band4 }
        }
        set {
            switch i { case 0: band1 = newValue; case 1: band2 = newValue; case 2: band3 = newValue; default: band4 = newValue }
        }
    }

    /// Bands 1–3 still have the simple view's shape (on, low shelf 100 Hz / bell 1 kHz / high shelf 8 kHz):
    /// the Low / Mid / High sliders mean what they say. Band 4 and the filters do not matter for that.
    var simpleCompatible: Bool {
        (0..<3).allSatisfy { self[$0].sameShape(Self.defaultBand($0)) }
    }

    /// Same as the old 3-slider EQ with bands 1–3's gains: nothing set in the detailed EQ.
    var isLegacyShape: Bool {
        simpleCompatible && band4.sameShape(Self.defaultBand(3)) && band4.gain == 0
            && !hpOn && !lpOn && hpFreq == 80 && hpSlope == 12 && lpFreq == 16000 && lpSlope == 12
    }

    /// A band changes the sound.
    var bandsRunning: Bool { band1.isActive || band2.isActive || band3.isActive || band4.isActive }

    /// Something to process (else the EQ costs nothing).
    var hasEffect: Bool { band1.isActive || band2.isActive || band3.isActive || band4.isActive || hpOn || lpOn }

    // MARK: Filter slots

    /// Fixed slots, in processing order: 0–1 high-pass stages, 2–5 bands 1–4, 6–7 low-pass stages.
    /// A slot keeps its place whatever else is on, so its filter memory survives other changes.
    static let slotCount = 8
    /// Butterworth Q of each stage: 12 dB/oct = one 2nd-order stage, 24 dB/oct = two (4th order).
    static let butterworth2: Float = 0.70710678
    static let butterworth4: (Float, Float) = (0.54119610, 1.30656296)

    /// Coefficients of slot `s`, or nil when that slot does not run.
    func slot(_ s: Int, rate: Float = 48000) -> Biquad? {
        switch s {
        case 0, 1:
            guard hpOn, s == 0 || hpSlope >= 24 else { return nil }
            let q = hpSlope >= 24 ? (s == 0 ? Self.butterworth4.0 : Self.butterworth4.1) : Self.butterworth2
            return Biquad.make(.highPass, freq: min(EQBand.clamp(hpFreq, Self.passFreqRange), rate * 0.49), gainDB: 0, q: q, rate: rate)
        case 2...5:
            // As the old 3-band EQ: while any band changes the sound, every band that is on runs (one at 0 dB
            // is an exact pass-through, and keeps its filter memory); a band switched off never runs.
            let b = self[s - 2]
            return b.on && bandsRunning ? b.biquad(rate: rate) : nil
        case 6, 7:
            guard lpOn, s == 6 || lpSlope >= 24 else { return nil }
            let q = lpSlope >= 24 ? (s == 6 ? Self.butterworth4.0 : Self.butterworth4.1) : Self.butterworth2
            return Biquad.make(.lowPass, freq: min(EQBand.clamp(lpFreq, Self.passFreqRange), rate * 0.49), gainDB: 0, q: q, rate: rate)
        default:
            return nil
        }
    }

    /// The summed response in dB at `freq` (what the processor does to a steady tone).
    func responseDB(at freq: Double, rate: Float = 48000) -> Double {
        var db = 0.0
        for s in 0..<Self.slotCount {
            if let b = slot(s, rate: rate) { db += b.magnitudeDB(at: freq, rate: Double(rate)) }
        }
        return db
    }

    /// The filters built once, for drawing a whole curve (each point then only evaluates them).
    func response(rate: Float = 48000) -> EQResponse {
        EQResponse(slots: (0..<Self.slotCount).map { slot($0, rate: rate) }, rate: Double(rate))
    }

    /// Response of one band alone (the graph's per-band outline). 0…3 = bands; 4 = high-pass; 5 = low-pass.
    func partResponseDB(_ part: Int, at freq: Double, rate: Float = 48000) -> Double {
        let slots: [Int]
        switch part {
        case 0...3: slots = [part + 2]
        case 4: slots = [0, 1]
        default: slots = [6, 7]
        }
        var db = 0.0
        for s in slots { if let b = slot(s, rate: rate) { db += b.magnitudeDB(at: freq, rate: Double(rate)) } }
        return db
    }
}

/// Runs a ParametricEQ on interleaved stereo. Render thread: no allocation after init, no locks.
/// Coefficients are recomputed only when the settings change (compared each block, as before).
final class ParametricEQProcessor {
    private let left: UnsafeMutablePointer<Biquad>
    private let right: UnsafeMutablePointer<Biquad>
    private let order: UnsafeMutablePointer<Int>
    private var count = 0
    private var cached: ParametricEQ? = nil
    private let rate: Float

    init(rate: Float = 48000) {
        self.rate = rate
        left = .allocate(capacity: ParametricEQ.slotCount)
        right = .allocate(capacity: ParametricEQ.slotCount)
        order = .allocate(capacity: ParametricEQ.slotCount)
        left.initialize(repeating: Biquad(), count: ParametricEQ.slotCount)
        right.initialize(repeating: Biquad(), count: ParametricEQ.slotCount)
        order.initialize(repeating: 0, count: ParametricEQ.slotCount)
    }

    deinit {
        left.deallocate()
        right.deallocate()
        order.deallocate()
    }

    /// Settings and filter memory of another processor (InputDSPState fades between two). No allocation.
    func copyState(from o: ParametricEQProcessor) {
        left.update(from: o.left, count: ParametricEQ.slotCount)
        right.update(from: o.right, count: ParametricEQ.slotCount)
        order.update(from: o.order, count: ParametricEQ.slotCount)
        count = o.count
        cached = o.cached
    }

    /// Filters that run now (for tests / diagnostics).
    var activeSlots: Int { count }

    private func update(_ eq: ParametricEQ) {
        cached = eq
        count = 0
        for s in 0..<ParametricEQ.slotCount {
            if var b = eq.slot(s, rate: rate) {
                // keep the filter memory: no click when only gain / frequency moves
                var r = b
                b.z1 = left[s].z1; b.z2 = left[s].z2
                r.z1 = right[s].z1; r.z2 = right[s].z2
                left[s] = b
                right[s] = r
                order[count] = s
                count += 1
            } else if s < 2 || s > 5 || !eq[s - 2].on {
                // a filter or band switched off starts clean when it comes back; a band that only paused
                // (all bands at 0 dB) keeps its memory, as the old 3-band EQ did
                left[s] = Biquad()
                right[s] = Biquad()
            }
        }
    }

    func process(_ eq: ParametricEQ, _ buf: UnsafeMutablePointer<Float>, frames n: Int) {
        if cached != eq { update(eq) }
        let c = count
        if c == 0 { return }
        for i in 0..<n {
            var l = buf[i * 2], r = buf[i * 2 + 1]
            for k in 0..<c {
                let s = order[k]
                l = left[s].process(l)
                r = right[s].process(r)
            }
            buf[i * 2] = l
            buf[i * 2 + 1] = r
        }
        // a NaN / inf that ever got in (a glitching plugin upstream) would stay in the filter memory for good:
        // checked once per block, a stuck filter starts clean (finite sound is untouched)
        for k in 0..<c {
            let s = order[k]
            if !(left[s].z1.isFinite && left[s].z2.isFinite && right[s].z1.isFinite && right[s].z2.isFinite) {
                left[s].z1 = 0; left[s].z2 = 0; right[s].z1 = 0; right[s].z2 = 0
            }
        }
    }
}

/// A ParametricEQ's filters, built once (ParametricEQ.response()): the graph evaluates hundreds of points per draw.
struct EQResponse {
    let slots: [Biquad?]
    let rate: Double

    /// Summed response in dB (same as ParametricEQ.responseDB).
    func db(at freq: Double) -> Double {
        var db = 0.0
        for b in slots { if let b { db += b.magnitudeDB(at: freq, rate: rate) } }
        return db
    }

    /// One part alone (same as ParametricEQ.partResponseDB): 0…3 bands, 4 high-pass, 5 low-pass.
    func partDB(_ part: Int, at freq: Double) -> Double {
        let r: ClosedRange<Int> = part <= 3 ? (part + 2)...(part + 2) : (part == 4 ? 0...1 : 6...7)
        var db = 0.0
        for s in r where s < slots.count { if let b = slots[s] { db += b.magnitudeDB(at: freq, rate: rate) } }
        return db
    }
}
