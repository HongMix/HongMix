// 2.9.6: audio underflows split into "source sent no audio" / "ring starved", concealment, adaptive jitter target.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { print("ok    \(what)") } else { print("FAIL  \(what)"); failures += 1 }
}

/// A source writing 480 frames every 10 ms, except during `gap` (start, length in s); `catchUp`: the missing
/// sound arrives in one burst when the gap ends (late) instead of never (lost). Returns the judge's verdicts.
func run(gap: (Double, Double), catchUp: Bool, underflowAt: Double) -> (silent: Int, starved: Int) {
    var j = AudioUnderflow.Judge()
    var written: Int64 = 0
    var owed: Int64 = 0
    var silent = 0, starved = 0
    var t = 0.0
    var did = false
    while t < 6 {
        let inGap = t >= gap.0 && t < gap.0 + gap.1
        if inGap { owed += 480 } else {
            written += 480
            if catchUp { written += owed }
            owed = 0
        }
        if !did && t >= underflowAt { j.underflow(at: t, written: written); did = true }
        if j.wantsWritten(at: t), let v = j.update(at: t, written: written) { silent += v.silent; starved += v.starved }
        t += 0.01
    }
    return (silent, starved)
}

do {
    let late = run(gap: (2.0, 0.2), catchUp: true, underflowAt: 2.13)
    check(late.starved == 1 && late.silent == 0, "200 ms late, delivered in a burst: ring starved (\(late))")
    let lost = run(gap: (2.0, 0.2), catchUp: false, underflowAt: 2.13)
    check(lost.silent == 1 && lost.starved == 0, "200 ms never sent: source silent (\(lost))")
    let stall = run(gap: (2.0, 3.0), catchUp: false, underflowAt: 2.13)
    check(stall.silent == 1, "a 3 s stall: source silent (\(stall))")
    let small = run(gap: (2.0, 0.02), catchUp: false, underflowAt: 2.01)
    check(small.starved == 1, "20 ms missing (under the 30 ms margin): counted as starved (\(small))")
    // two events inside one window are judged together
    var j = AudioUnderflow.Judge()
    var w: Int64 = 0
    var tot = 0
    for k in 0..<400 {
        let t = Double(k) * 0.01
        w += 480
        if k == 150 || k == 160 { j.underflow(at: t, written: w) }
        if j.wantsWritten(at: t), let v = j.update(at: t, written: w) { tot += v.silent + v.starved; check(v.starved == 2, "two underflows, one verdict") }
    }
    check(tot == 2, "every event judged once")
    check(!j.pending, "nothing left pending")
}

// MARK: concealment
do {
    check(AudioUnderflow.concealGain(0) > 0 && AudioUnderflow.concealGain(0) < 0.05, "fades in from the silence after the real sound")
    check(AudioUnderflow.concealGain(200) == 1, "full level while held")
    check(AudioUnderflow.concealGain(AudioUnderflow.concealMax - 1) < 0.01, "almost silent at 40 ms")
    check(AudioUnderflow.concealGain(AudioUnderflow.concealMax) == 0, "silent after 40 ms")
    let h = 5
    check((0..<10).map { AudioUnderflow.mirrorIndex($0, history: h) } == [4, 3, 2, 1, 0, 1, 2, 3, 4, 3], "back and forth, no jump")
    let s = UnderflowState()
    let n = 960
    let block = UnsafeMutablePointer<Float>.allocate(capacity: n * 2)
    for i in 0..<n { block[i * 2] = Float(i); block[i * 2 + 1] = -Float(i) }
    AudioUnderflow.remember(block, frames: n, into: s)
    check(s.historyFilled == AudioUnderflow.historyFrames && s.history[(AudioUnderflow.historyFrames - 1) * 2] == Float(n - 1), "keeps the newest 10 ms")
    // a short block shifts in at the end
    let small = UnsafeMutablePointer<Float>.allocate(capacity: 20)
    for i in 0..<10 { small[i * 2] = 5000 + Float(i); small[i * 2 + 1] = 0 }
    AudioUnderflow.remember(small, frames: 10, into: s)
    check(s.history[(AudioUnderflow.historyFrames - 1) * 2] == 5009 && s.history[(AudioUnderflow.historyFrames - 11) * 2] == Float(n - 1), "short block appended, older kept in order")
    let out = UnsafeMutablePointer<Float>.allocate(capacity: 3000 * 2)
    check(AudioUnderflow.conceal(into: out, frames: 1000, state: s), "conceals after a remembered block")
    check(abs(out[0] - 5009 * AudioUnderflow.concealGain(0)) < 0.01, "starts from the newest sample (no step)")
    AudioUnderflow.conceal(into: out + 2000, frames: 1000, state: s)
    check(out[2000 + (AudioUnderflow.concealMax - 1000) * 2] == 0 && out[2000 + 999 * 2] == 0, "silence after the budget")
    check(!AudioUnderflow.conceal(into: out, frames: 10, state: s), "used up: plain silence")
    AudioUnderflow.remember(block, frames: n, into: s)
    check(s.concealed == 0, "sound again: the next gap gets a fresh budget")
    let empty = UnderflowState()
    out[0] = 9
    check(!AudioUnderflow.conceal(into: out, frames: 10, state: empty) && out[0] == 0, "no history yet: silence")
    block.deallocate(); small.deallocate(); out.deallocate()
}

// MARK: adaptive jitter target
do {
    var j = AudioUnderflow.Jitter()
    check(j.underflow(at: 10) == 1920 && j.extra == 1920, "+40 ms on an underflow")
    _ = j.underflow(at: 11)
    j.judged(silent: 0, starved: 2)
    check(j.extra == 3840, "starved: kept")
    var taken = 0
    for k in 0..<1000 { taken += j.tick(at: 11 + Double(k) * 0.01, frames: 480) }   // 10 s: still within the stable wait
    check(taken == 0 && j.extra == 3840, "no shrink within 20 s of the last underflow")
    for k in 0..<1000 { taken += j.tick(at: 31 + Double(k) * 0.01, frames: 480) }   // 10 s stable: 2 ms/s
    check(abs(taken - 960) <= 2, "then 2 ms a second (\(taken))")
    for _ in 0..<10 { _ = j.underflow(at: 50) }
    check(j.extra == AudioUnderflow.jitterMax, "capped at +200 ms")
    var k2 = AudioUnderflow.Jitter()
    _ = k2.underflow(at: 0)
    k2.judged(silent: 1, starved: 0)
    var back = 0
    for k in 0..<1000 { back += k2.tick(at: 0.5 + Double(k) * 0.01, frames: 480) }
    check(back == 1920 && k2.extra == 0, "source silent: the step is given back at 5 ms/s (\(back))")
    // lip sync: capped at one output frame
    let cap30 = AudioUnderflow.frameCap(tickSeconds: 1.0 / 30), cap60 = AudioUnderflow.frameCap(tickSeconds: 1001.0 / 60000)
    check(cap30 == 1600 && cap60 == 801, "one frame: 1600 at 30p, 801 at 59.94 (\(cap60))")
    check(AudioUnderflow.frameCap(tickSeconds: 0) == 0, "unknown frame length: no extra")
    var f = AudioUnderflow.Jitter()
    check(f.underflow(at: 0, maxExtra: cap30) == 1600, "first step only up to the frame")
    check(f.underflow(at: 1, maxExtra: cap30) == 0 && f.extra == 1600, "never past one frame")
    check(f.clamp(to: cap60) == 799 && f.extra == 801, "faster format: excess dropped")
    check(f.underflow(at: 2, maxExtra: 0) == 0, "cap 0: nothing added")
    k2.reset()
    check(k2 == AudioUnderflow.Jitter(), "reset")
}

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
