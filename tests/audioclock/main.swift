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
    check(!AudioBlockClock.enabled, "audioOwnClock off by default")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("audioclock: all passed")
