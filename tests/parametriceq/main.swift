import Foundation

// Parametric EQ: the old 3-band EQ sounds bit-for-bit the same, the response curve matches known filters
// and the processed sound, settings save and load (old projects too), the spectrum is calibrated.
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok   " : "FAIL ") + what)
    if !ok { failures += 1 }
}

// The app's helper (InputModel.swift), needed by the Codable code under test.
extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

// MARK: The EQ as it was before 2.8.2 (AudioDSP.swift), verbatim

enum LegacyKind { case lowShelf, peak, highShelf }
func legacyMake(_ kind: LegacyKind, freq: Float, gainDB: Float, q: Float = 0.707, rate: Float = 48000) -> Biquad {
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
        let alpha = sw / 2 * sqrtf(2)
        let s = 2 * sqrtf(A) * alpha
        b0 = A * ((A + 1) - (A - 1) * cw + s)
        b1 = 2 * A * ((A - 1) - (A + 1) * cw)
        b2 = A * ((A + 1) - (A - 1) * cw - s)
        a0 = (A + 1) + (A - 1) * cw + s
        a1 = -2 * ((A - 1) + (A + 1) * cw)
        a2 = (A + 1) + (A - 1) * cw - s
    case .highShelf:
        let alpha = sw / 2 * sqrtf(2)
        let s = 2 * sqrtf(A) * alpha
        b0 = A * ((A + 1) + (A - 1) * cw + s)
        b1 = -2 * A * ((A - 1) + (A + 1) * cw)
        b2 = A * ((A + 1) + (A - 1) * cw - s)
        a0 = (A + 1) - (A - 1) * cw + s
        a1 = 2 * ((A - 1) - (A + 1) * cw)
        a2 = (A + 1) - (A - 1) * cw - s
    }
    return Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
}

final class LegacyEQ {
    private var eqL = [Biquad](repeating: Biquad(), count: 3)
    private var eqR = [Biquad](repeating: Biquad(), count: 3)
    private var eqSettings: (Float, Float, Float) = (0, 0, 0)
    func process(on: Bool, _ low: Float, _ mid: Float, _ high: Float, _ buf: UnsafeMutablePointer<Float>, frames n: Int) {
        if on && (low != 0 || mid != 0 || high != 0) {
            if eqSettings != (low, mid, high) {
                eqSettings = (low, mid, high)
                let bands = [legacyMake(.lowShelf, freq: 100, gainDB: low),
                             legacyMake(.peak, freq: 1000, gainDB: mid, q: 0.9),
                             legacyMake(.highShelf, freq: 8000, gainDB: high)]
                for b in 0..<3 {
                    var l = bands[b], r = bands[b]
                    l.z1 = eqL[b].z1; l.z2 = eqL[b].z2
                    r.z1 = eqR[b].z1; r.z2 = eqR[b].z2
                    eqL[b] = l
                    eqR[b] = r
                }
            }
            for i in 0..<n {
                var l = buf[i * 2], r = buf[i * 2 + 1]
                for b in 0..<3 {
                    l = eqL[b].process(l)
                    r = eqR[b].process(r)
                }
                buf[i * 2] = l
                buf[i * 2 + 1] = r
            }
        }
    }
}

func sameCoefficients(_ a: Biquad, _ b: Biquad) -> Bool {
    a.b0.bitPattern == b.b0.bitPattern && a.b1.bitPattern == b.b1.bitPattern && a.b2.bitPattern == b.b2.bitPattern
        && a.a1.bitPattern == b.a1.bitPattern && a.a2.bitPattern == b.a2.bitPattern
}

var seed: UInt64 = 20261208
func noise() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_001 - 1_000_000) / 1_000_000
}

// 1. coefficients: old settings give the same coefficients, bit for bit
do {
    let gains: [Float] = [-15, -7.3, -0.1, 0.25, 3, 6.5, 12, 15]
    var all = true
    for g in gains {
        let e = ParametricEQ(low: g, mid: -g * 0.7, high: g * 0.4)
        let want = [legacyMake(.lowShelf, freq: 100, gainDB: g),
                    legacyMake(.peak, freq: 1000, gainDB: -g * 0.7, q: 0.9),
                    legacyMake(.highShelf, freq: 8000, gainDB: g * 0.4)]
        for b in 0..<3 {
            guard let got = e.slot(b + 2) else { all = false; continue }
            if !sameCoefficients(got, want[b]) { all = false; print("     band \(b + 1) gain \(g): \(got) vs \(want[b])") }
        }
        if e.slot(0) != nil || e.slot(1) != nil || e.slot(5) != nil || e.slot(6) != nil || e.slot(7) != nil { all = false }
    }
    check(all, "old Low/Mid/High settings: identical coefficients (bit for bit), nothing else runs")
    check(ParametricEQ(low: 3, mid: 0, high: 0).isLegacyShape && ParametricEQ().simpleCompatible, "old settings are the legacy shape")
}

// 2. output: the old EQ and the new one, same settings (changed every few blocks), bit-identical sound
do {
    let old = LegacyEQ(), new = ParametricEQProcessor()
    let settings: [(Bool, Float, Float, Float)] = [(true, 4, -3, 2), (true, 4, -3, 2), (true, 6, 0, 0), (true, 6, 1.5, 0),
                                                    (true, -12, 9, 15), (false, -12, 9, 15), (true, 0, 0, 0), (true, -2, 3.3, -4.4),
                                                    (true, -2, 3.3, -4.4), (true, 0.5, 0.5, 0.5)]
    let frames = 480
    var a = [Float](repeating: 0, count: frames * 2), b = a
    var identical = true, blocks = 0
    for (k, s) in settings.enumerated() {
        for _ in 0..<6 {
            for i in 0..<(frames * 2) { let v = noise() * 0.5 + (i % 2 == 0 ? 0.1 : -0.05); a[i] = v; b[i] = v }
            a.withUnsafeMutableBufferPointer { old.process(on: s.0, s.1, s.2, s.3, $0.baseAddress!, frames: frames) }
            var fx = ParametricEQ(low: s.1, mid: s.2, high: s.3)
            fx.hpFreq = 80        // untouched filters
            b.withUnsafeMutableBufferPointer { p in
                if s.0 && fx.hasEffect { new.process(fx, p.baseAddress!, frames: frames) }
            }
            for i in 0..<(frames * 2) where a[i].bitPattern != b[i].bitPattern {
                identical = false
                print("     setting \(k) sample \(i): \(a[i]) vs \(b[i])")
                break
            }
            blocks += 1
        }
        // as before: a 0 dB band runs (a pass-through) while another band changes the sound
        if s.0 && s.1 == 6 && s.2 == 0 { check(new.activeSlots == 3, "0 dB bands run alongside the others, as before (3 of 3)") }
    }
    check(identical, "old 3-band settings: output bit-identical to the old EQ (\(blocks) blocks, settings changing)")
}

// 3. response curve against known filters
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }
do {
    var e = ParametricEQ()
    e.band2 = EQBand(on: true, type: .bell, freq: 1000, gain: 6, q: 1)
    check(near(e.responseDB(at: 1000), 6, 0.01), String(format: "bell +6 dB 1 kHz: %.3f dB at 1 kHz", e.responseDB(at: 1000)))
    check(near(e.responseDB(at: 20), 0, 0.05), String(format: "bell: %.3f dB at 20 Hz (≈ 0)", e.responseDB(at: 20)))
    e.band2.gain = 0
    e.band1 = EQBand(on: true, type: .lowShelf, freq: 100, gain: 6, q: 0.707)
    check(near(e.responseDB(at: 100), 3, 0.05), String(format: "low shelf +6 dB 100 Hz: %.3f dB at the corner (≈ +3)", e.responseDB(at: 100)))
    check(near(e.responseDB(at: 20), 6, 0.4), String(format: "low shelf: %.2f dB at 20 Hz (≈ +6)", e.responseDB(at: 20)))
    check(near(e.responseDB(at: 10000), 0, 0.05), String(format: "low shelf: %.3f dB at 10 kHz (≈ 0)", e.responseDB(at: 10000)))
    e.band1.gain = 0
    e.hpOn = true; e.hpFreq = 100; e.hpSlope = 12
    check(near(e.responseDB(at: 100), -3.01, 0.05), String(format: "high-pass 12 dB/oct 100 Hz: %.2f dB at 100 Hz", e.responseDB(at: 100)))
    check(near(e.responseDB(at: 50), -12.30, 0.2), String(format: "high-pass 12 dB/oct: %.2f dB at 50 Hz (≈ -12.3)", e.responseDB(at: 50)))
    e.hpSlope = 24
    check(near(e.responseDB(at: 100), -3.01, 0.05), String(format: "high-pass 24 dB/oct: %.2f dB at 100 Hz", e.responseDB(at: 100)))
    check(near(e.responseDB(at: 50), -24.08, 0.3), String(format: "high-pass 24 dB/oct: %.2f dB at 50 Hz (≈ -24.1)", e.responseDB(at: 50)))
    e.hpOn = false
    e.lpOn = true; e.lpFreq = 8000; e.lpSlope = 12
    check(near(e.responseDB(at: 8000), -3.01, 0.05), String(format: "low-pass 12 dB/oct 8 kHz: %.2f dB at 8 kHz", e.responseDB(at: 8000)))
    check(near(e.responseDB(at: 100), 0, 0.01), String(format: "low-pass: %.3f dB at 100 Hz", e.responseDB(at: 100)))
}

// 4. the curve is what the processor does: a steady tone through the processor vs responseDB
do {
    var e = ParametricEQ()
    e.band1 = EQBand(on: true, type: .lowShelf, freq: 150, gain: -4, q: 1.2)
    e.band2 = EQBand(on: true, type: .bell, freq: 700, gain: 5, q: 2)
    e.band3 = EQBand(on: true, type: .highShelf, freq: 6000, gain: 3, q: 0.5)
    e.band4 = EQBand(on: true, type: .bell, freq: 2500, gain: -8, q: 4)
    e.hpOn = true; e.hpFreq = 40; e.hpSlope = 24
    e.lpOn = true; e.lpFreq = 15000
    var worst = 0.0
    for f in [60.0, 150, 400, 700, 1300, 2500, 5000, 9000, 14000] {
        let p = ParametricEQProcessor()
        let n = 48000
        var buf = [Float](repeating: 0, count: n * 2)
        for i in 0..<n { let v = Float(0.25 * sin(2 * Double.pi * f * Double(i) / 48000)); buf[i * 2] = v; buf[i * 2 + 1] = v }
        buf.withUnsafeMutableBufferPointer { p.process(e, $0.baseAddress!, frames: n) }
        var s = 0.0
        for i in (n / 2)..<n { s += Double(buf[i * 2] * buf[i * 2]) }
        let measured = 20 * log10(sqrt(s / Double(n / 2)) / (0.25 / sqrt(2)))
        worst = max(worst, abs(measured - e.responseDB(at: f)))
    }
    check(worst < 0.1, String(format: "drawn curve = processed sound (worst %.3f dB over 9 tones)", worst))
    check(ParametricEQProcessor().activeSlots == 0, "nothing set: no filter runs")
    var off = e; off.band4.on = false; off.hpOn = false
    let p = ParametricEQProcessor()
    var one = [Float](repeating: 0, count: 2)
    one.withUnsafeMutableBufferPointer { p.process(off, $0.baseAddress!, frames: 1) }
    check(p.activeSlots == 4, "a band switched off and a filter switched off cost nothing (4 of 8 filters run)")
    var flat = ParametricEQ(); flat.hpOn = true
    let q = ParametricEQProcessor()
    one.withUnsafeMutableBufferPointer { q.process(flat, $0.baseAddress!, frames: 1) }
    check(q.activeSlots == 1, "only the high-pass on: the 0 dB bands do not run")
}

// 5. saving: round trip, and a project from before 2.8.2 (no "eqDetail")
/// The EQ part of AudioFX's Codable (InputModel.swift), mirrored here because AudioFX needs the whole app.
struct FXMirror: Codable {
    var eqOn = false
    var eq = ParametricEQ()
    private enum CodingKeys: String, CodingKey { case eqOn, eqLow, eqMid, eqHigh, eqDetail }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eqOn = c.value(.eqOn, false)
        eq = ParametricEQ.decoded(c.value(.eqDetail, ParametricEQ?.none),
                                  low: c.value(.eqLow, Float(0)), mid: c.value(.eqMid, Float(0)), high: c.value(.eqHigh, Float(0)))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(eqOn, forKey: .eqOn)
        try c.encode(eq.band1.gain, forKey: .eqLow)
        try c.encode(eq.band2.gain, forKey: .eqMid)
        try c.encode(eq.band3.gain, forKey: .eqHigh)
        if !eq.isLegacyShape { try c.encode(eq, forKey: .eqDetail) }
    }
}
do {
    let old = #"{"channelMode":0,"delayMs":0,"eqOn":true,"eqLow":4.5,"eqMid":-2,"eqHigh":1,"compOn":false}"#
    let f = try! JSONDecoder().decode(FXMirror.self, from: Data(old.utf8))
    check(f.eqOn && f.eq == ParametricEQ(low: 4.5, mid: -2, high: 1), "old project: Low/Mid/High become bands 1–3, nothing else")
    let enc = String(data: try! JSONEncoder().encode(f), encoding: .utf8)!
    check(!enc.contains("eqDetail"), "untouched EQ saves exactly the old keys (no eqDetail)")
    var g = f
    g.eq.band2.freq = 2400; g.eq.band2.type = .highShelf; g.eq.band4.on = true; g.eq.band4.gain = -3
    g.eq.hpOn = true; g.eq.hpFreq = 120; g.eq.hpSlope = 24; g.eq.lpOn = true; g.eq.lpFreq = 9000
    let data = try! JSONEncoder().encode(g)
    let back = try! JSONDecoder().decode(FXMirror.self, from: data)
    check(back.eq == g.eq && back.eqOn, "detailed EQ: save and load round trip")
    check(!back.eq.simpleCompatible, "band 2 changed: the simple sliders no longer map")
    // an older HongMix changing eqMid in a new project (it keeps eqDetail as it was): its gain still wins
    var dict = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    dict["eqMid"] = 7.0
    let edited = try! JSONDecoder().decode(FXMirror.self, from: try! JSONSerialization.data(withJSONObject: dict))
    check(edited.eq.band2.gain == 7, "Low/Mid/High keys stay the gains of bands 1–3")
    // unknown or missing fields inside eqDetail fall back to defaults
    let partial = #"{"eqOn":true,"eqLow":1,"eqDetail":{"band4":{"on":true,"gain":2},"lpOn":true,"future":1}}"#
    let p = try! JSONDecoder().decode(FXMirror.self, from: Data(partial.utf8))
    check(p.eq.band4.on && p.eq.band4.gain == 2 && p.eq.band4.freq == 1000 && p.eq.lpOn && p.eq.lpFreq == 16000 && p.eq.band1.gain == 1,
          "partial eqDetail: missing fields take defaults")
}

// 6. spectrum: a 1 kHz sine at -6 dBFS shows at about -6 dB; silence falls to the floor
do {
    let a = SpectrumAnalyzer(fftSize: 4096, points: 240)
    let n = 8192
    var buf = [Float](repeating: 0, count: n * 2)
    for i in 0..<n { let v = Float(0.5 * sin(2 * Double.pi * 1000 * Double(i) / 48000)); buf[i * 2] = v; buf[i * 2 + 1] = v }
    buf.withUnsafeBufferPointer { a.push(stereo: $0.baseAddress!, frames: n) }
    var lv: [Float] = []
    for _ in 0..<20 { lv = a.analyze() }
    let i1k = (0..<a.points).min { abs(SpectrumAnalyzer.frequency(ofPoint: $0, points: a.points) - 1000) < abs(SpectrumAnalyzer.frequency(ofPoint: $1, points: a.points) - 1000) }!
    let peak = lv[max(0, i1k - 2)...min(a.points - 1, i1k + 2)].max()!
    check(peak > -7.8 && peak < -5.5, String(format: "spectrum: 1 kHz at -6 dBFS shows %.1f dB", peak))
    let i100 = (0..<a.points).first { SpectrumAnalyzer.frequency(ofPoint: $0, points: a.points) >= 100 }!
    check(lv[i100] < -60, String(format: "spectrum: nothing at 100 Hz (%.1f dB)", lv[i100]))
    for _ in 0..<60 { a.pushSilence(frames: 1600); a.analyze() }
    check(a.levels.allSatisfy { $0 <= SpectrumAnalyzer.floorDB + 1 }, "spectrum: silence falls to the floor")
}

// the graph's precomputed response = the per-point one; NaN in a file is clamped; NaN in the sound recovers
do {
    var e = ParametricEQ()
    e.hpOn = true; e.lpOn = true; e.lpSlope = 24
    e[0] = EQBand(on: true, type: .lowShelf, freq: 120, gain: -4, q: 0.7)
    e[1] = EQBand(on: true, type: .bell, freq: 2500, gain: 5, q: 2)
    let r = e.response()
    var worst = 0.0
    for f in stride(from: 20.0, through: 20000, by: 37) {
        worst = max(worst, abs(r.db(at: f) - e.responseDB(at: f)))
        for part in 0...5 { worst = max(worst, abs(r.partDB(part, at: f) - e.partResponseDB(part, at: f))) }
    }
    check(worst == 0, "precomputed response matches per point (max diff \(worst))")
    let bad = try! JSONDecoder().decode(EQBand.self, from: #"{"on":true,"type":0,"freq":1e9,"gain":1000,"q":0}"#.data(using: .utf8)!)
    check(bad.freq == 20000 && bad.gain == 18 && bad.q == 0.1, "out-of-range band in a file is clamped (\(bad.freq) Hz \(bad.gain) dB q \(bad.q))")
    let proc = ParametricEQProcessor()
    let buf = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { buf.deallocate() }
    for i in 0..<512 { buf[i] = i == 10 ? .nan : 0.1 }
    proc.process(e, buf, frames: 256)
    for i in 0..<512 { buf[i] = 0.1 }
    proc.process(e, buf, frames: 256)
    var finite = true
    for i in 0..<512 where !buf[i].isFinite { finite = false }
    check(finite, "a NaN in the sound does not stick in the filters")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all parametric EQ tests passed")
