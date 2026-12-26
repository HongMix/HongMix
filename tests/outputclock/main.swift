import Foundation

// A tone (1 kHz, 10, 15, 18) through the ring an audio device plays from. The mixer writes one picture's sound per tick by the Mac's clock; the device
// asks for `block` frames by its own (`ppm` off). A gap, a jump or a wrong pitch bends the tone.
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }

struct Outcome { var gaps = 0, jumps = 0, worst = 0.0, fillLow = 1e9, fillHigh = 0.0, pitch = 0.0, noise = 0.0, low = 9.0, high = -99.0, times: [Int] = [] }
func show(_ on: Bool, ppm: Double, hours: Double, block: Int = 512, fps: Double = 60000.0 / 1001, late: Bool = false, from: Double = 0, hz: Double = 1000,
          sizes: ((Double, Int) -> Int)? = nil, away: (at: Double, for: Double, restart: Bool)? = nil) -> Outcome {
    let ring = RealtimeAudioRing(seconds: 3); var state = OutState(on), block = block, calls = 0, gone = false, calm = 60.0, power = 0.0, powered = 0
    let buf = UnsafeMutablePointer<Float>.allocate(capacity: 9600)
    var o = Outcome(), wrote = 0.0, wi = 0, asked = from * 48000, t = 0.0, tick = 0, last = 0.0, before = 0.0, started = false, pending = false
    let w = 2 * Double.pi * hz / 48000, end = hours * 3600, devRate = 48000 * (1 + ppm / 1e6)
    var noise = 0.0, count = 0
    while t < end {
        let nextTick = Double(tick) / fps + (late && tick % 7200 == 7199 ? 0.030 : 0), nextAsk = asked / devRate
        if nextTick <= nextAsk {
            t = nextTick; tick += 1
            wrote += 48000 / fps; let n = Int(wrote); wrote -= Double(n)
            for i in 0..<n { let v = Float(0.5 * sin(w * Double((wi + i) % 48))); buf[i * 2] = v; buf[i * 2 + 1] = v }
            wi += n; ring.write(buf, frames: n)
        } else {
            t = nextAsk
            if let a = away, !gone, t > a.at {        // unplugged; comes back as makeOutputEngine starts it, or after a pause of the device only
                gone = true; asked += a.for * devRate; calm = t + a.for + 60
                pending = a.restart
                continue
            }
            if pending { pending = false; ring.clear(); state = OutState(on); started = false }
            if let sizes { block = sizes(t, calls); calls += 1 }
            asked += Double(block)
            let skipFrom = ring.available, got = Out.callback(ring, state, block)
            if !state.primed { continue }
            if started && got < block { o.gaps += 1; o.times.append(Int(t)) }
            if started && skipFrom - ring.available > block * 2 { o.jumps += 1 }
            started = true
            if t > 120, t > calm { o.fillLow = min(o.fillLow, Double(ring.available) / 48); o.fillHigh = max(o.fillHigh, Double(ring.available) / 48) }
            if let d = state.drift { o.pitch = max(o.pitch, abs(mc_audio_drift_ratio(d) - 1) * (t > 60 ? 1 : 0)) }
            for i in 0..<got {      // a sine: x[n] = 2 cos w x[n-1] - x[n-2]
                let v = Double(state.scratch[i * 2]), r = v - 2 * cos(w) * last + before
                before = last; last = v
                if t > calm, got == block {           // the level of every 10 ms
                    power += v * v; powered += 1
                    if powered == 480 { let l = 10 * log10(power / 480 / 0.125 + 1e-20); o.low = min(o.low, l); o.high = max(o.high, l); power = 0; powered = 0 }
                } else { power = 0; powered = 0 }
                if t > calm, got == block { o.worst = max(o.worst, abs(r)); noise += r * r; count += 1 }
            }
        }
    }
    o.noise = count > 0 ? 10 * log10(noise / Double(count) / 0.125 + 1e-20) : 0
    buf.deallocate(); return o
}
func line(_ o: Outcome) -> String { String(format: "gaps %d, jumps %d, largest bend %.4f, buffer %.0f...%.0f ms, rate at most %.0f ppm off, noise %.0f dB, level %+.2f...%+.2f dB", o.gaps, o.jumps, o.worst, o.fillLow, o.fillHigh, o.pitch * 1e6, o.noise, o.low, o.high) }

check(!AudioDeviceClock.follows, "off in a new installation")
let on = true
let hours = 2.0
func ck(_ what: String, _ o: Outcome) { check(o.gaps == 0 && o.jumps == 0 && o.worst < 0.002, what + ": " + line(o)) }
for (ppm, block) in [(0.0, 512), (30, 512), (-30, 512), (100, 512), (-100, 512), (100, 4096), (-100, 64)] {
    ck("device \(Int(ppm)) ppm, \(block) frames a call, \(Int(hours)) h", show(on, ppm: ppm, hours: hours, block: block))
    if on && CommandLine.arguments.contains("-old") { print("       plain read: " + line(show(false, ppm: ppm, hours: hours, block: block))) }
}
for fps in [24000.0 / 1001, 25, 30000.0 / 1001, 50] { ck(String(format: "%.2f fps, 60 ppm, 1 h", fps), show(on, ppm: 60, hours: 1, fps: fps)) }
ck("a tick 30 ms late every 2 minutes, 2 h", show(on, ppm: 60, hours: 2, late: true))
// high tones keep their level and stay clean at every place between two samples (4 points: -0.5, -2.5, -5.3 dB half way, coming and going)
for hz in [10000.0, 15000, 18000] { for ppm in [7.0, 100, -100] {
    let o = show(on, ppm: ppm, hours: 0.5, hz: hz)
    check(o.gaps == 0 && o.jumps == 0 && o.low > -0.1 && o.high < 0.1 && o.noise < -60, "\(Int(hz / 1000)) kHz, device \(Int(ppm)) ppm: " + line(o))
} }
// callbacks of uneven and of changing size
ck("aggregate device, 470 and 471 frames in turn, 1 h", show(on, ppm: 60, hours: 1, sizes: { _, k in 470 + k % 2 }))
var seed: UInt64 = 5
ck("any size from 32 to 2048 frames, 1 h", show(on, ppm: -60, hours: 1, sizes: { _, _ in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return 32 + Int(seed >> 53) % 2017 }))
ck("128 frames, 1024 from 20 min on, 256 from 40 min on", show(on, ppm: 60, hours: 1, sizes: { t, _ in t < 1200 ? 128 : t < 2400 ? 1024 : 256 }))
do {
    let grow: (Double, Int) -> Int = { t, _ in t < 600 ? 512 : 8192 }, a = show(on, ppm: 60, hours: 0.5, sizes: grow), b = show(false, ppm: 60, hours: 0.5, sizes: grow)
    check(a.gaps <= b.gaps && a.times.allSatisfy { $0 < 660 }, "512 frames, then 8192 without a restart: gaps at \(a.times.map { $0 - 600 }) s after it; plain read \(b.gaps) gaps")
}
// unplugged and back
ck("unplugged for 20 s, started again", show(on, ppm: 100, hours: 0.5, away: (600, 20, true)))
do { let o = show(on, ppm: 100, hours: 0.5, away: (600, 2, false)); check(o.gaps == 0 && o.jumps <= 1 && o.worst < 0.002 && o.fillHigh < 110, "the device stood still for 2 s: " + line(o)) }
// what it costs on the audio thread
do {
    let ring = RealtimeAudioRing(seconds: 3), st = OutState(true), b = UnsafeMutablePointer<Float>.allocate(capacity: 9600); b.initialize(repeating: 0.1, count: 9600)
    for _ in 0..<4 { ring.write(b, frames: 1024) }
    var worst = 0.0, sum = 0.0
    for k in 0..<20000 { ring.write(b, frames: 512); let t0 = DispatchTime.now().uptimeNanoseconds; _ = ring.readDrift(st.drift!, into: b, frames: 512, target: 3000); let d = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000; sum += d; if k > 100 { worst = max(worst, d) }; for i in 0..<1024 { b[i] = 0.1 } }
    check(sum / 20000 < 107, String(format: "512 frames (10667 us) take %.1f us on average, %.0f at most", sum / 20000, worst))
}
// against the plain read with a device exactly in step: no less in reserve, hardly later. Where the plain read settles depends on when the
// device happened to start (five starts).
for fps in [24000.0 / 1001, 30000.0 / 1001, 60000.0 / 1001] { for block in [128, 512, 4096] {
    let a = (0..<5).map { show(false, ppm: 0, hours: 0.1, block: block, fps: fps, from: Double($0) * 0.0171) }, b = show(true, ppm: 0, hours: 0.1, block: block, fps: fps)
    let low = a.map(\.fillLow).min()!, mean = a.map { ($0.fillLow + $0.fillHigh) / 2 }.reduce(0, +) / 5, later = (b.fillLow + b.fillHigh) / 2 - mean
    check(b.fillLow > low - 12 && b.fillLow > 25 && later < 25, String(format: "%.2f fps, %d frames a call: buffer %.0f...%.0f ms, plain read at least %.0f, on average %.0f", fps, block, b.fillLow, b.fillHigh, low, mean))
} }
print(failures == 0 ? "outputclock: all checks passed" : "outputclock: \(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
