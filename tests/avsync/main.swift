import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL: \(what)") } }

// Flash: 30 fps (1600 samples a frame), flashes in the measure's uneven pattern (frames 0, 30, 60 of a 75-frame
// loop: 1 s, 1 s, 0.5 s); the camera sees each `phase` of a frame late, split over two frames. Beep `offsetMs`
// before the flash. The measured offset must come back — also past ±500 ms, where a 1 s beat gave the wrong sign.
func flashFrames(_ count: Int) -> [Int] { (0..<count).filter { [0, 30, 60].contains($0 % 75) && $0 > 0 } }
for (phase, offsetMs) in [(0.0, 42.0), (0.5, -20.0), (0.25, 0.0), (0.8, 100.0), (0.3, 700.0), (0.6, -900.0), (0.1, -480.0), (0.1, 520.0)] {
    let fs = 1600.0
    let frames = 420
    var ff = AVSyncLogic.FlashFinder(frameSamples: fs)
    var flashes: [Double] = []
    var truth: [Double] = []
    let events = flashFrames(frames)
    for k in 0..<frames {
        let at = Int64(Double(k) * fs)
        var luma = 0.1 + Double(k % 7) * 0.003
        for e in events {
            let start = Double(e) + phase
            let overlap = max(0, min(Double(k + 1), start + 1) - max(Double(k), start))
            luma += 0.8 * overlap
            if k == e { truth.append(start * fs) }
        }
        if let o = ff.feed(luma: luma, at: at) { flashes.append(o) }
    }
    check(flashes.count == truth.count, "flash count \(flashes.count)/\(truth.count) phase \(phase)")
    for (a, b) in zip(flashes, truth) { check(abs(a - b) < 48, "flash onset \(a) vs \(b) phase \(phase)") }

    var bf = AVSyncLogic.BeepFinder()
    let total = frames * 1600 + 96_000
    var audio = [Float](repeating: 0, count: total)
    var rng = SystemRandomNumberGenerator()
    for i in 0..<total { audio[i] = Float.random(in: -0.0005...0.0005, using: &rng) }
    for t in truth {
        let s0 = Int(t - offsetMs * 48)
        for i in 0..<1600 where s0 + i < total && s0 + i >= 0 { audio[s0 + i] += 0.25 * Float(sin(2 * Double.pi * 1000 * Double(i) / 48000)) }
    }
    var beeps: [Double] = []
    var pos = 0
    while pos < total {
        let n = min(1601 + pos % 2, total - pos)
        audio.withUnsafeBufferPointer { p in beeps += bf.feed(UnsafeBufferPointer(rebasing: p[pos..<pos + n]), start: Int64(pos)) }
        pos += n
    }
    let m = AVSyncLogic.match(flashes: flashes, beeps: beeps)
    let s = AVSyncLogic.summarize(m.offsets)
    check(!m.ambiguous, "ambiguous at \(offsetMs)")
    check(s != nil && abs(s!.offsetMs - offsetMs) < 1.5, "offset \(String(describing: s)) want \(offsetMs) phase \(phase)")
    check((s?.found ?? 0) >= 9, "found \(s?.found ?? 0) at \(offsetMs)")
}
// a plain 1 s beat can't be told apart → ambiguous, not a wrong number
do {
    let fl = (1...10).map { Double($0) * 48000 }
    let m = AVSyncLogic.match(flashes: fl, beeps: fl.map { $0 + 24000 })
    check(m.ambiguous, "even beat must be ambiguous")
}

// Face check: a random "speech" envelope; the mouth follows it; the sound shifted by `shift` bins.
// Every other 2 s the face is silent (barely moving mouth, sound from elsewhere): gated out. 30 s window.
for shift in [-30, -4, 0, 4, 12, 40] {
    var env = [Double](repeating: 0, count: 3200)
    var v = 0.0
    for i in env.indices { v = 0.8 * v + Double.random(in: -1...1); env[i] = v }
    var other = [Double](repeating: 0, count: 3000)
    for i in other.indices { v = 0.8 * v + Double.random(in: -1...1); other[i] = v }
    let talking = { (i: Int) in (i / 200) % 2 == 0 }
    let mouth = (0..<3000).map { talking($0) ? env[100 + $0] : 0.02 * other[$0] }
    let audio = (0..<3000).map { talking($0 + shift) || !talking($0) ? env[100 + $0 - shift] : other[$0] }
    guard let r = AVSyncLogic.faceSync(mouth: mouth, audio: audio) else { check(false, "face nil"); continue }
    check(abs(r.usableSeconds - 16) < 0.5, "usable \(r.usableSeconds)")
    check(abs(r.offsetMs - Double(-shift * 10)) < 6, "face offset \(r.offsetMs) want \(-shift * 10)")
    check(r.confidence == .high, "face confidence \(r.confidence) shift \(shift)")
}
// no face → can't tell
check((AVSyncLogic.faceSync(mouth: [Double](repeating: .nan, count: 1200), audio: (0..<1200).map { Double($0 % 13) })?
        .confidence ?? .unknown) == .unknown, "no face → unknown")

// 2.9.3: a paused input (frozen mouth, silent sound) is never usable talking time
do {
    let frozen = [Double](repeating: 0.05, count: 3000), silence = [Double](repeating: log(1e-4), count: 3000)
    check((AVSyncLogic.faceSync(mouth: frozen, audio: silence)?.usableSeconds ?? 0) == 0, "paused: usable 0")
    var v = 0.0
    let moving = (0..<3000).map { _ -> Double in v = 0.8 * v + Double.random(in: -1...1); return v }
    check((AVSyncLogic.faceSync(mouth: moving, audio: silence)?.usableSeconds ?? 0) == 0, "silent: usable 0")
}

// resample: gaps stay empty
let rs = AVSyncLogic.resample([(0, 0), (10, 10), (100, 0)], firstBin: 0, count: 20)
check(abs(rs[5] - 5) < 1e-9 && rs[15].isNaN, "resample")

// suggestion
check(AVSyncLogic.suggest(current: 0, offsetMs: 42.4, isFile: false, maxDelay: 1000, maxAdvance: 1000) == .set(42), "live +")
check(AVSyncLogic.suggest(current: 0, offsetMs: -40, isFile: false, maxDelay: 1000, maxAdvance: 1000) == .liveTooLate, "live −")
check(AVSyncLogic.suggest(current: 100, offsetMs: -40, isFile: false, maxDelay: 1000, maxAdvance: 1000) == .set(60), "live − with delay")
check(AVSyncLogic.suggest(current: 0, offsetMs: -40, isFile: true, maxDelay: 1000, maxAdvance: 1000) == .set(-40), "file −")
check(AVSyncLogic.suggest(current: 990, offsetMs: 40, isFile: true, maxDelay: 1000, maxAdvance: 1000) == .outOfRange(1000), "range")
check(AVSyncLogic.suggest(current: 5, offsetMs: 0.3, isFile: true, maxDelay: 1000, maxAdvance: 1000) == .inSync, "in sync")
check(AVSyncLogic.flag(.init(offsetMs: 40, peak: 0.5, ratio: 2, confidence: .high, usableSeconds: 10), frameMs: 33.4), "flag")
check(!AVSyncLogic.flag(.init(offsetMs: 40, peak: 0.5, ratio: 2, confidence: .low, usableSeconds: 10), frameMs: 33.4), "no flag medium")

if failed == 0 { print("avsync: OK") } else { print("avsync: \(failed) failed"); exit(1) }
