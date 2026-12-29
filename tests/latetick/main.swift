import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { failed += 1 } }

/// Pictures of `fps` arrive `phase` ticks before the ticks; the tick `at` takes `stall` ms. What each tick shows.
func run(program: Double, fps: Double, phase: Double, stall: Double, fix: Bool, ask: (Int) -> Double = { _ in 0.0002 }, setup: (VideoSlot) -> Void = { _ in }) -> (shown: [Int], most: Int) {
    let s = VideoSlot(); s.keepsRecent = true; let tick = 1 / program, t0 = 100.0
    setup(s)
    VideoSlot.lateTickPick = fix; VideoSlot.programFPS = program
    var arrivals = (0..<400).map { t0 + Double($0) / fps - phase * tick }, k = 0, most = 0, shown: [Int] = []
    arrivals.append(.infinity)
    func deliver(until t: Double) {
        while arrivals[k] <= t { clockNow = arrivals[k]; s.noteRecentLocked(now: clockNow); most = max(most, s.recent.count); s.buffer = k; s.lastTime = clockNow; k += 1 }
        clockNow = t
    }
    var free = 0.0
    for n in 1..<120 {
        let due = t0 + Double(n) * tick, began = max(due + 0.0001, free), start = began + ask(n)
        deliver(until: start)
        VideoSlot.renderTickAt = due; VideoSlot.renderTickLate = began - due; VideoSlot.renderTickID = UInt64(n); s.markOnAir(start)
        if let late = s.pickForLateTickLocked() { shown.append(late.pb); s.renderedArrival = late.at } else { shown.append(s.buffer ?? -1); s.renderedArrival = s.lastTime }
        free = start + (n == 60 ? stall / 1000 : 0.0045)
    }
    return (shown, most)
}

for (program, fps, phase) in [(59.94, 59.94, 0.5), (59.94, 59.94, 0.1), (59.94, 59.94, 0.9), (59.94, 29.97, 0.5), (29.97, 29.97, 0.5), (29.97, 59.94, 0.5), (50, 50, 0.5), (50, 25, 0.3)] {
    let good = run(program: program, fps: fps, phase: phase, stall: 4.5, fix: true).shown
    for stall in [24.0, 33.6, 52.7] {
        let r = run(program: program, fps: fps, phase: phase, stall: stall, fix: true)
        if r.shown != good { for (i, (a, b)) in zip(r.shown, good).enumerated() where a != b { print("  tick", i + 1, "shows", a, "on time", b) } }
        check(r.shown == good, "\(program) with \(fps), phase \(phase), stall \(stall) ms: every tick shows what it would have on time")
        check(r.most <= 5, "  at most 5 pictures kept (\(r.most))")
    }
}
let good = run(program: 59.94, fps: 59.94, phase: 0.5, stall: 4.5, fix: true).shown
check(run(program: 59.94, fps: 59.94, phase: 0.5, stall: 4.5, fix: false).shown == good, "on time nothing changes")
check(run(program: 59.94, fps: 59.94, phase: 0.5, stall: 33.6, fix: false).shown != good, "without the fix the test sees the fault")
// pictures that arrive just after a tick is due, asked for a few ms into the tick at a moment that varies: on time every one goes out as before
for phase in [-0.02, -0.12, -0.2, -0.27] {
    let ask: (Int) -> Double = { [0.0039, 0.0044, 0.0041, 0.0046, 0.0038][$0 % 5] }
    let old = run(program: 59.94, fps: 59.94, phase: phase, stall: 4.5, fix: false, ask: ask).shown
    check(run(program: 59.94, fps: 59.94, phase: phase, stall: 4.5, fix: true, ask: ask).shown == old, "asked 3.8-4.6 ms into the tick, phase \(phase): on time nothing changes")
    for stall in [24.0, 33.6, 52.7] {
        let r = run(program: 59.94, fps: 59.94, phase: phase, stall: stall, fix: true, ask: ask).shown
        check(!zip(r, r.dropFirst()).contains { $1 < $0 }, "  stall \(stall) ms: never an older picture after a newer one")
        if abs(phase) < 0.2 { check(r == old, "  stall \(stall) ms: every tick shows what it would have on time") }
    }
}
for (name, set) in [("camera, screen capture, Replay deck", { (s: VideoSlot) in s.keepsRecent = false }), ("frame sync", { $0.frameSync = true }), ("lip sync", { $0.avDelay = 0.1 }), ("titles", { $0.followsProgramRate = true })] {
    let r = run(program: 59.94, fps: 59.94, phase: 0.5, stall: 33.6, fix: true, setup: set)
    check(r.most == 0, "\(name): no pictures kept")
}
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
