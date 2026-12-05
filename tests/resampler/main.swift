import Foundation

// AudioDeviceHub feeds one CoreAudio callback at a time through this; it must give 48 kHz frame counts and a
// continuous signal across block edges (a step at an edge is an audible click).
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

for (rate, block) in [(44100.0, 441), (96000.0, 512), (44100.0, 4096)] {
    guard let r = StereoResampler(from: rate, maxFrames: block) else { check(false, "\(rate): no converter"); continue }
    var out: [Float] = []
    var phase = 0.0
    let blocks = Int(rate) * 2 / block                  // 2 s of sound
    for _ in 0..<blocks {
        for i in 0..<block {
            let v = Float(0.5 * sin(phase)); phase += 2 * .pi * 1000 / rate
            r.input[i * 2] = v; r.input[i * 2 + 1] = -v
        }
        r.process(frames: block) { p, n in for i in 0..<(n * 2) { out.append(p[i]) } }
    }
    let frames = out.count / 2
    let expected = Double(blocks * block) * 48000 / rate
    check(abs(Double(frames) - expected) < 600, "\(rate)/\(block): \(frames) frames out, expected about \(Int(expected))")
    // 1 kHz at 0.5: the largest honest step between 48 kHz samples is 0.5·2π·1000/48000 ≈ 0.065
    var worst: Float = 0
    for i in 400..<(frames - 1) { worst = max(worst, abs(out[(i + 1) * 2] - out[i * 2])) }
    check(worst < 0.08, "\(rate)/\(block): step of \(worst) between samples (a click)")
    let mid = (frames / 2) * 2
    check(abs(out[mid] + out[mid + 1]) < 0.001, "\(rate)/\(block): right channel stays the inverse of left")
}

if failures == 0 { print("resampler: all checks passed") } else { print("resampler: \(failures) failed"); exit(1) }
