// Standalone test of the PTZ tracking "operator" (PTZFramer): free zone, following, settling, picking, lost.
// Run: bash tests/ptztrack/run.sh
import Foundation
import CoreGraphics

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    if ok { passes += 1; print("PASS  \(what)") } else { failures += 1; print("FAIL  \(what) \(detail())") }
}

/// A standing person whose eyes are at (x, eyeY); shoulders/hips below, box around them (Waist-like size).
func person(_ x: Double, eyeY: Double = 0.30) -> PTZTrackPerson {
    PTZTrackPerson(eyes: CGPoint(x: x, y: eyeY), shoulders: CGPoint(x: x, y: eyeY + 0.14), hips: CGPoint(x: x, y: eyeY + 0.55),
                   box: CGRect(x: x - 0.12, y: eyeY - 0.08, width: 0.24, height: 0.7))
}

// MARK: free zone, direction, settling (no camera model)
do {
    var f = PTZFramer()
    var moved = false
    for k in 0..<30 { let c = f.step([person(0.58, eyeY: 0.34)], now: Double(k) * 0.1); if c.pan != 0 || c.tilt != 0 { moved = true } }
    check(!moved, "a person moving a little inside the shot: the camera stays still (free zone)")
    let c = f.step([person(0.80)], now: 3.1)
    check(c.pan > 0 && c.tilt == 0, "person well to the right: pans right, no tilt", "\(c)")
    var t = PTZFramer()
    let d = t.step([person(0.5, eyeY: 0.52)], now: 0)
    check(d.tilt < 0 && d.pan == 0, "eyes far below the eye line: tilts down", "\(d)")
    var h = PTZFramer()
    _ = h.step([person(0.75)], now: 0)
    let mid = h.step([person(0.56)], now: 0.1)
    check(mid.pan > 0, "once following, keeps going inside the free zone until the framing is good (no stop at the zone edge)", "\(mid)")
    let done = h.step([person(0.52)], now: 0.2)
    check(done.pan == 0, "framing good again (not exactly centred): stops", "\(done)")
}

// MARK: simulated camera with preview delay
struct Sim {
    var camPan = 0.0, camTilt = 0.0           // degrees
    var speedPan = 0.0, speedTilt = 0.0       // deg/s actually moving (ramps like the easer)
    let hfov = 60.0, vfov = 34.0, maxSpeed = 60.0, delay = 0.25, dt = 0.1
    var history: [(Double, Double, Double)] = []   // time, pan, tilt
    var f = PTZFramer()
    var t = 0.0
    var starts = 0, wasMoving = false
    var worstX = 0.0
    /// One frame: person at world angle `x`, eye height angle `y`; returns the person's x in the picture.
    mutating func frame(x: Double, y: Double = 0) -> Double {
        history.append((t, camPan, camTilt))
        let seen = history.last { $0.0 <= t - delay } ?? history[0]       // the picture is `delay` old
        let px = 0.5 + (x - seen.1) / hfov
        let py = 0.30 + (seen.2 - y) / vfov
        let c = f.step(px > 0 && px < 1 ? [person(px, eyeY: py)] : [], now: t)
        let moving = c.pan != 0 || c.tilt != 0
        if moving && !wasMoving { starts += 1 }
        wasMoving = moving
        // the camera eases towards the commanded speed (~0.4 s), like PTZEaser
        speedPan += (c.pan * maxSpeed - speedPan) * 0.25
        speedTilt += (c.tilt * maxSpeed - speedTilt) * 0.25
        camPan += speedPan * dt; camTilt += speedTilt * dt
        t += dt
        let real = 0.5 + (x - camPan) / hfov
        worstX = max(worstX, abs(real - 0.5))
        return real
    }
}

do {
    var s = Sim()
    for _ in 0..<20 { _ = s.frame(x: 0) }
    for k in 0..<80 { _ = s.frame(x: min(Double(k) * 1.0, 20)) }      // walks 10°/s for 2 s, then stands
    var last = 0.0
    for _ in 0..<60 { last = s.frame(x: 20) }
    check(abs(last - 0.5) < PTZFramer.freeX, "walks out and stops: the camera follows and ends with them in the free zone", "x=\(last)")
    check(s.worstX < 0.32, "they never leave the picture while walking", "worst \(s.worstX)")
    check(s.starts <= 3, "no hunting: few starts for one walk", "\(s.starts) starts")
    check(abs(s.speedPan) < 1, "camera at rest at the end", "\(s.speedPan)")
}
do {
    var s = Sim()
    for k in 0..<120 { _ = s.frame(x: Double(k) * 0.6) }               // a steady walk across the stage, 6°/s
    check(s.worstX < 0.3, "steady walk: stays in the shot", "worst \(s.worstX)")
    check(s.starts <= 4, "steady walk: follows without constant start/stop", "\(s.starts) starts")
}
do {
    var s = Sim()
    for k in 0..<100 { _ = s.frame(x: sin(Double(k) * 0.2) * 4) }      // sways ±4° (±7 % of the frame) in place
    check(s.starts == 0, "swaying in place: the camera doesn't chase it", "\(s.starts) starts")
}

// MARK: picking, other people, lost
do {
    var f = PTZFramer()
    let c = f.step([person(0.15), person(0.55)], now: 0)
    check(f.target?.eyes?.x == 0.55 && c.pan == 0, "starts on the person nearest the middle")
    _ = f.step([person(0.15), person(0.56)], now: 0.1)
    _ = f.step([person(0.40), person(0.57)], now: 0.2)                // the other one walks closer
    check(f.target?.eyes?.x == 0.57, "keeps the same person when someone else comes closer")
    var p = PTZFramer(pick: CGPoint(x: 0.16, y: 0.5))
    _ = p.step([person(0.15), person(0.55)], now: 0)
    check(p.target?.eyes?.x == 0.15, "clicked person is followed")
    var l = PTZFramer()
    _ = l.step([person(0.5)], now: 0)
    _ = l.step([], now: 0.3)
    check(!l.lost, "a frame or two without them: not lost yet")
    let gone = l.step([], now: 0.8)
    check(l.lost && gone.pan == 0 && gone.tilt == 0, "gone for over 0.6 s: lost, camera holds still")
    _ = l.step([person(0.95)], now: 1.0)
    check(l.lost, "lost: someone far from where they were is not picked up")
    _ = l.step([person(0.55)], now: 1.2)
    check(!l.lost && l.target?.eyes?.x == 0.55, "back near where they were: followed again")
}

print("RESULT: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
