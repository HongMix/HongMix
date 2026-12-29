// 2.9.5: audio own clock block timing (B-4) and input frame sync decisions (B-6), both off by default in the app.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { print("ok    \(what)") } else { print("FAIL  \(what)"); failures += 1 }
}

// MARK: AudioBlockClock.Schedule
do {
    var s = AudioBlockClock.Schedule(blockFrames: 480)          // 10 ms blocks
    check(s.due(at: 0) == 1, "first block due at once")
    check(s.due(at: 0.005) == 0, "nothing more inside the first block")
    check(abs(s.nextDeadline - 0.010) < 1e-9, "next deadline 10 ms")
    check(s.due(at: 0.0101) == 1, "second block at 10 ms")
    check(s.due(at: 0.0305) == 2, "two late blocks caught up")
    // 1 hour of on-time wakeups: exactly one block per 10 ms, no drift
    var t = 0.0305, total = 0
    var r = AudioBlockClock.Schedule(blockFrames: 480)
    _ = r.due(at: 0)
    total = 1
    t = 0
    for _ in 0..<360_000 { t += 0.010; total += r.due(at: t + 0.0001) }
    check(total == 360_001, "1 h: one block per period, no drift (\(total))")
    check(r.resyncs == 0, "no resync while on time")
    // a 2 s stall: catches up at most maxCatchUp blocks, then resyncs (no burst of 200 blocks)
    let n = r.due(at: t + 2)
    check(n == r.maxCatchUp, "stall: at most \(r.maxCatchUp) blocks at once (got \(n))")
    check(r.resyncs == 1, "stall counted as one resync")
    check(r.due(at: t + 2.0001) == 0, "after resync nothing pending")
    var odd = AudioBlockClock.Schedule(blockFrames: 800)          // 60 fps-sized blocks
    var c = 0
    for i in 0...600 { c += odd.due(at: Double(i) / 60 + 1e-6) }
    check(c == 601, "800-frame blocks: 60 per second")
}

// MARK: AudioBlockClock thread (real time, ~1 s)
do {
    let lock = NSLock()
    var blocks = 0, maxGap = 0.0, last = 0.0
    let clock = AudioBlockClock(blockFrames: 480) { frames in
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if last > 0 { maxGap = max(maxGap, now - last) }
        last = now
        blocks += frames == 480 ? 1 : 0
        lock.unlock()
    }
    clock.start()
    clock.start()                                   // second start: no second thread
    Thread.sleep(forTimeInterval: 1.0)
    clock.stop()
    Thread.sleep(forTimeInterval: 0.05)
    lock.lock(); let b = blocks, g = maxGap; lock.unlock()
    check(b >= 95 && b <= 106, "thread: ~100 blocks in 1 s (\(b))")
    check(g < 0.030, "thread: no gap over 30 ms (max \(String(format: "%.1f", g * 1000)) ms)")
    Thread.sleep(forTimeInterval: 0.05)
    lock.lock(); let after = blocks; lock.unlock()
    check(after == b, "stopped: no more blocks")
    check(!clock.isRunning, "not running after stop")
}

// MARK: InputFrameSync.decide
do {
    let tick = 1.0 / 50
    // arrivals far from the pick time: never guards (unchanged behaviour)
    var d = InputFrameSync.Decision(minAge: 0, danger: 0, guarding: false)
    for _ in 0..<500 { d = InputFrameSync.decide(age: 0.5 * tick, tick: tick, inputInterval: tick, danger: d.danger, guarding: d.guarding) }
    check(d.minAge == 0 && !d.guarding, "mid-tick arrivals: newest frame, no guard")
    // arrivals jittering around the pick time: switches to the half-tick boundary and stays there
    var flips = 0
    d = InputFrameSync.Decision(minAge: 0, danger: 0, guarding: false)
    var prev = d.guarding
    for i in 0..<500 {
        let age = (i % 2 == 0 ? 0.03 : 0.97) * tick
        d = InputFrameSync.decide(age: age, tick: tick, inputInterval: tick, danger: d.danger, guarding: d.guarding)
        if d.guarding != prev { flips += 1; prev = d.guarding }
    }
    check(d.guarding && d.minAge == tick / 2, "boundary arrivals: guard half a tick")
    check(flips == 1, "one switch only (\(flips))")
    // input faster than the program: never
    d = InputFrameSync.decide(age: 0.01 * tick, tick: tick, inputInterval: tick / 2, danger: 0.9, guarding: true)
    check(d.minAge == 0 && !d.guarding, "faster source: off")
    // stale source (no frames for a while): off
    d = InputFrameSync.decide(age: 5 * tick, tick: tick, inputInterval: tick, danger: 0.9, guarding: true)
    check(d.minAge == 0 && !d.guarding, "stalled source: off")
    check(!InputFrameSync.enabled, "inputFrameSync off by default")
    check(InputFrameSync.captureEnabled, "cameras and capture cards: on by default")
    // a camera's pictures in order: two between two ticks are both shown, one waits at most
    func skipped(_ arrivals: [Double], interval: Double, tick: Double, inOrder: Bool) -> (lost: Int, wait: Int) {
        var came = 0, shown = 0, lost = 0, wait = 0, t = 0.0
        while came < arrivals.count {
            t += tick
            while came < arrivals.count, arrivals[came] <= t { came += 1 }
            let back = inOrder ? InputFrameSync.back(unseen: UInt64(came - shown), inputInterval: interval, tick: tick) : 0
            let now = came - back
            if now > shown { lost += now - shown - 1; shown = now }
            wait = max(wait, back)
        }
        return (lost, wait)
    }
    let p = 1001.0 / 60000
    let late30 = (1...900).map { (i: Int) -> Double in Double(i) * 2 * p + (i % 20 == 0 ? 0.036 : 0.005) }       // every 20th comes 31 ms late
    check(skipped(late30, interval: 2 * p, tick: p, inOrder: false).lost > 30, "30 fps, late pictures: the newest only loses some")
    let kept = skipped(late30, interval: 2 * p, tick: p, inOrder: true)
    check(kept.lost == 0 && kept.wait == 1, "30 fps, late pictures: none lost, one waits")
    let edge60 = (1...900).map { (i: Int) -> Double in Double(i) * p + (i % 2 == 0 ? 0.002 : -0.002) }           // around the tick
    check(skipped(edge60, interval: p, tick: p, inOrder: false).lost > 300 && skipped(edge60, interval: p, tick: p, inOrder: true).lost <= 1, "60 fps right at the tick: none lost")
    let even30 = (1...900).map { (i: Int) -> Double in Double(i) * 2 * p + 0.005 }
    let calm = skipped(even30, interval: 2 * p, tick: p, inOrder: true)
    check(calm.lost == 0 && calm.wait == 0, "an even camera: nothing waits")
    check(InputFrameSync.back(unseen: 2, inputInterval: p, tick: 2 * p) == 0, "60 fps into 29.97: the newest, as before")
    check(!AudioBlockClock.enabled, "audioOwnClock off by default")
}

// 3.0.2: live pictures by their time stamps — the even line must stay at the stamps, also when the source changes its rate
do {
    struct R: RandomNumberGenerator { var x: UInt64 = 7; mutating func next() -> UInt64 { x = x &* 6364136223846793005 &+ 1442695040888963407; return x } }
    let a = 1 / 59.94
    func furthest(_ steps: [Double], jitter: Double) -> (Double, Double) {     // furthest from the true time, unevenness of the last 300 steps
        var r = R(), c = PictureClock(), t = 10.0, prev = 0.0, far = 0.0, uneven = 0.0
        for (i, s) in steps.enumerated() {
            t += s
            let j = Double.random(in: 0...max(jitter, 1e-9), using: &r), shown = c.arrived(pts: t + j, at: t + j + 0.05)
            c.follow(at: t + j + 0.05)
            if i > 60 { far = max(far, abs(shown - t)) }
            if i > steps.count - 300 { uneven = max(uneven, abs(shown - prev - s)) }
            prev = shown
        }
        return (far, uneven)
    }
    let faster = [Double](repeating: 2 * a, count: 180) + [Double](repeating: a, count: 900)
    var blocks: [Double] = []
    for i in 0..<14 { blocks += [Double](repeating: a, count: 20 + i * 5) + [Double](repeating: 2 * a, count: 8 + i * 2) }
    for (name, steps) in [("30 to 60", faster), ("blocks of 60 and 30", blocks), ("first step of 4 pictures", [4 * a] + [Double](repeating: a, count: 600))] {
        check(furthest(steps, jitter: 0).0 < 0.011, "picture clock, exact stamps, \(name): \(furthest(steps, jitter: 0))")
        check(furthest(steps, jitter: 0.008).0 < 0.019, "picture clock, stamps 0-8 ms late, \(name): \(furthest(steps, jitter: 0.008))")
    }
    let even = [Double](repeating: a, count: 3000)
    check(furthest(even, jitter: 0).1 < 1e-6, "picture clock: exact stamps are taken as they are")
    check(furthest(even, jitter: 0.008).1 < 0.002, "picture clock: stamps 0-8 ms late are laid even: \(furthest(even, jitter: 0.008))")
}

// Virtual inputs are held back for lip sync as long as their original, and only once
do {
    let cam = VideoSlot(), virt = VideoSlot(), virt2 = VideoSlot()
    cam.setAVDelay(0.12)
    cam.addMirror(virt)
    check(abs(virt.currentAVDelay - 0.12) < 1e-9, "a new virtual input takes over the delay at once")
    virt.addMirror(virt2)
    cam.setAVDelay(0.15)
    check(abs(virt.currentAVDelay - 0.15) < 1e-9 && abs(virt2.currentAVDelay - 0.15) < 1e-9, "a change reaches it, and one behind it")
    check(abs(cam.currentAVDelay - 0.15) < 1e-9, "the original keeps its own delay")
    cam.setAVDelay(0)
    check(virt.currentAVDelay == 0 && virt2.currentAVDelay == 0, "switched off on the original: off everywhere")
    cam.setAVDelay(0.12)
    cam.removeMirror(virt)
    check(virt.currentAVDelay == 0 && virt2.currentAVDelay == 0 && cam.currentAVDelay > 0, "unlinked: no delay left")
    cam.setAVDelay(0.2)
    check(virt.currentAVDelay == 0, "… and later changes do not reach it")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("audioclock: all passed")
