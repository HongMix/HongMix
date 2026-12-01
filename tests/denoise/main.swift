import Foundation

// Denoiser: steady noise goes down, sound above the noise stays, 0 dB reduction changes nothing.
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok   " : "FAIL ") + what)
    if !ok { failures += 1 }
}

let rate = 48000
var seed: UInt64 = 20261129
func noise() -> Float {             // white noise, uniform −1…1 (reproducible)
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_001 - 1_000_000) / 1_000_000
}
func db(_ x: Float) -> Float { 20 * log10f(max(x, 1e-9)) }
func rms(_ b: [Float], _ from: Int, _ to: Int) -> Float {
    var s: Float = 0
    for i in from..<to { s += b[i] * b[i] }
    return sqrtf(s / Float(to - from))
}

/// Runs `secs` seconds of stereo (L = R) through a fresh denoiser, 480-frame blocks; returns the left channel.
func run(_ secs: Double, amount: Float, _ gen: (Int) -> Float) -> (input: [Float], output: [Float]) {
    let d = Denoiser()
    let n = Int(secs * Double(rate))
    var input = [Float](repeating: 0, count: n), output = input
    var buf = [Float](repeating: 0, count: 960)
    var i = 0
    while i < n {
        let m = min(480, n - i)
        for k in 0..<m { let v = gen(i + k); input[i + k] = v; buf[k * 2] = v; buf[k * 2 + 1] = v }
        buf.withUnsafeMutableBufferPointer { d.process($0.baseAddress!, frames: m, amountDB: amount) }
        for k in 0..<m { output[i + k] = buf[k * 2] }
        i += m
    }
    return (input, output)
}

let noiseAmp: Float = 0.0055        // ≈ −50 dBFS RMS
// 1. noise only: after it has learned the noise floor, at least 8 dB quieter (amount 12 dB)
do {
    let r = run(5, amount: 12) { _ in noise() * noiseAmp }
    let from = 3 * rate, to = 5 * rate
    let red = db(rms(r.input, from, to)) - db(rms(r.output, from, to))
    check(red >= 8, String(format: "noise only: %.1f dB quieter (≥ 8)", red))
    check(red <= 12.5, String(format: "noise only: no more than the amount (%.1f ≤ 12.5)", red))
}
// 2. a sustained tone well above the noise (a held note, 3 s, after 2 s of noise): level kept within 1 dB
do {
    let r = run(5, amount: 12) { i in
        (i >= 2 * rate ? 0.1 * sinf(2 * .pi * 1000 * Float(i) / Float(rate)) : 0) + noise() * noiseAmp
    }
    let from = 2 * rate + rate / 50, to = 5 * rate
    let diff = abs(db(rms(r.input, from, to)) - db(rms(r.output, from, to)))
    check(diff <= 1, String(format: "tone over noise: level kept (%.2f dB ≤ 1)", diff))
}
// 3. amount 0: the signal passes unchanged (the bands add up to the input)
do {
    let r = run(1, amount: 0) { i in 0.2 * sinf(2 * .pi * 440 * Float(i) / Float(rate)) + noise() * 0.05 }
    var maxd: Float = 0
    for i in 0..<r.input.count { maxd = max(maxd, abs(r.input[i] - r.output[i])) }
    check(maxd < 1e-4, String(format: "amount 0: unchanged (max diff %.2e)", maxd))
}
// 4. speech after silence: a burst that starts after 3 s of noise comes through at full level
do {
    let r = run(4, amount: 12) { i in
        (i >= 3 * rate ? 0.1 * sinf(2 * .pi * 300 * Float(i) / Float(rate)) : 0) + noise() * noiseAmp
    }
    let from = 3 * rate + rate / 50, to = 4 * rate      // after the first 20 ms of the burst
    let diff = abs(db(rms(r.input, from, to)) - db(rms(r.output, from, to)))
    check(diff <= 1.5, String(format: "burst after noise: level kept (%.2f dB ≤ 1.5)", diff))
}
// 5. light: 10 s of stereo audio in well under 1 % of real time per input… measured, printed
do {
    let t0 = Date()
    _ = run(10, amount: 12) { _ in noise() * noiseAmp }
    let pct = Date().timeIntervalSince(t0) / 10 * 100
    check(pct < 2, String(format: "cost: %.2f %% of real time (< 2 %%, includes the test's own work)", pct))
}

print(failures == 0 ? "denoise: all checks passed" : "denoise: \(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
