import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL: \(what)") } else { print("ok   \(what)") }
}

// HangJudge: picture still running → never frozen
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0, render: Int64 = 0
    var v = HangJudge.Verdict.ok
    for _ in 0..<60 {          // 30 s: main thread stuck since t=1000, render keeps going
        t += 0.5; render += 30
        v = j.check(now: t, beat: Heartbeat(pid: 5, wrote: t, main: 1000, render: render), alive: true, watched: 5)
        if v == .frozen { break }
    }
    check(v == .uiOnly, "main stuck, picture running → uiOnly (not restarted)")
}
// main + render stuck → frozen after the limit, not before
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0
    var firstFrozen: Double? = nil
    for _ in 0..<40 {
        t += 0.5
        let v = j.check(now: t, beat: Heartbeat(pid: 5, wrote: t, main: 1000, render: 77), alive: true, watched: 5)
        if v == .frozen && firstFrozen == nil { firstFrozen = t }
    }
    check(firstFrozen != nil && firstFrozen! > 1010 && firstFrozen! <= 1011.5, "main + picture stuck → frozen just after 10 s (\(firstFrozen ?? -1))")
}
// whole process stopped (writer stale too) → frozen
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0, v = HangJudge.Verdict.ok
    for _ in 0..<30 { t += 0.5; v = j.check(now: t, beat: Heartbeat(pid: 5, wrote: 1000, main: 1000, render: 3), alive: true, watched: 5) }
    check(v == .frozen, "heartbeat file stopped and no frames → frozen")
}
// healthy
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0, r: Int64 = 0, bad = false
    for _ in 0..<100 { t += 0.5; r += 30; if j.check(now: t, beat: Heartbeat(pid: 5, wrote: t - 0.4, main: t - 0.3, render: r), alive: true, watched: 5) != .ok { bad = true } }
    check(!bad, "healthy heartbeat → ok")
}
// Mac slept: Backstage's own gap resets the clocks (no restart right after wake)
do {
    var j = HangJudge(limit: 10)
    _ = j.check(now: 1000, beat: Heartbeat(pid: 5, wrote: 1000, main: 1000, render: 10), alive: true, watched: 5)
    let v = j.check(now: 4600, beat: Heartbeat(pid: 5, wrote: 1000, main: 1000, render: 10), alive: true, watched: 5)
    let v2 = j.check(now: 4600.5, beat: Heartbeat(pid: 5, wrote: 4600.4, main: 4600.4, render: 11), alive: true, watched: 5)
    check(v == .ok || v == .uiOnly, "woke from sleep → not frozen at once (\(v))")
    check(v2 == .ok, "fresh beat after wake → ok")
}
// new pid (HongMix restarted) starts over; dead process → ok (exit watch handles it)
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0
    for _ in 0..<15 { t += 0.5; _ = j.check(now: t, beat: Heartbeat(pid: 5, wrote: t, main: 1000, render: 1), alive: true, watched: 5) }
    let v = j.check(now: t + 0.5, beat: Heartbeat(pid: 6, wrote: t, main: t, render: 1), alive: true, watched: 6)
    check(v == .ok, "another HongMix (new pid) → fresh start")
    check(j.check(now: t + 1, beat: nil, alive: true, watched: 5) == .ok, "no heartbeat file → ok")
    check(j.check(now: t + 1.5, beat: Heartbeat(pid: 6, wrote: 0, main: 0, render: 0), alive: false, watched: 6) == .ok, "process gone → left to the exit watch")
}
// heartbeat left by the dead HongMix: the new one is never judged by it (no kill during its launch)
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0, v = HangJudge.Verdict.ok
    for _ in 0..<80 { t += 0.5; v = j.check(now: t, beat: Heartbeat(pid: 5, wrote: 990, main: 990, render: 4), alive: true, watched: 9); if v != .ok { break } }
    check(v == .ok, "stale heartbeat of an earlier pid → never frozen")
}
// starved writer, main and frames recent in the last write: not frozen before 3x the limit
do {
    var j = HangJudge(limit: 10)
    var t = 1000.0, first: Double? = nil
    _ = j.check(now: t, beat: Heartbeat(pid: 5, wrote: 1000, main: 1000, render: 50), alive: true, watched: 5)
    for _ in 0..<80 { t += 0.5; if j.check(now: t, beat: Heartbeat(pid: 5, wrote: 1000, main: 1000, render: 50), alive: true, watched: 5) == .frozen, first == nil { first = t } }
    check(first != nil && first! > 1010, "file not updated: frozen only once main and frames are stale too (\(first ?? -1))")
}
// LiveState
do {
    var a = LiveState()
    check(!a.hasLive, "empty state: nothing to restore")
    let o = UUID(), i = UUID()
    a.outputs = [o]; a.overlays = [2: i]; a.media = [i: .init(playing: true, position: 12)]
    check(a.hasLive, "outputs → something to restore")
    var b = a; b.media[i]!.position = 40
    check(a.sameLive(as: b), "playhead moved only → same live set")
    var r = LiveState(); r.replay = true
    check(r.hasLive, "replay recording → something to restore")
    var m = LiveState(); m.multiCorder = true; m.overlays = [1: UUID()]
    var rest = m; rest.paused = [UUID()]
    check((try? JSONDecoder().decode(LiveState.self, from: JSONEncoder().encode(rest)))?.paused == rest.paused && rest != m, "paused recordings survive JSON and count as a change")
    var some = m; some.multiCorderOnly = [UUID()]
    check((try? JSONDecoder().decode(LiveState.self, from: JSONEncoder().encode(some)))?.multiCorderOnly == some.multiCorderOnly && !some.sameLive(as: m), "an input ended on its own: which ones still record survives JSON and counts as a change")
    var obj = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(m))) as? [String: Any] ?? [:]
    obj["replay"] = nil                                       // as written by 2.9.2
    let old = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    let dec = try? JSONDecoder().decode(LiveState.self, from: old)
    check(dec?.multiCorder == true && dec?.replay == false, "2.9.2 state file still decodes")
    b.overlays = [:]
    check(!a.sameLive(as: b), "overlay off → changed")
    let d = try! JSONEncoder().encode(a)
    let back = try! JSONDecoder().decode(LiveState.self, from: d)
    check(back == a, "live state survives JSON")
    var p = a; p.program = i; p.me2Program = o
    check(!a.sameLive(as: p), "another Program is written at once, not with the next autosave")
    check((try? JSONDecoder().decode(LiveState.self, from: JSONEncoder().encode(p))) == p, "Program of both MEs survives JSON")
    check(dec?.program == nil && dec?.me2Program == nil, "a file without Program: none (the project's own stays)")
    var only = LiveState(); only.program = i
    check(!only.hasLive, "Program alone is nothing to restore")
    var c = a; c.clean = true
    check(!a.sameLive(as: c), "clean flag counts as a change")
}
print(failures == 0 ? "recovery: all passed" : "recovery: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
