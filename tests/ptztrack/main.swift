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

// MARK: appearance (clothing colours)
/// A 64×64 RGBA picture: background grey, a person-sized block with `shirt` above `trousers`, brightness × `light`.
func picture(shirt: (UInt8, UInt8, UInt8), trousers: (UInt8, UInt8, UInt8), light: Double = 1) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
    for y in 0..<64 { for x in 0..<64 {
        var c: (UInt8, UInt8, UInt8) = (120, 120, 120)
        if x >= 24 && x < 40 { if y >= 16 && y < 36 { c = shirt } else if y >= 36 && y < 56 { c = trousers } }
        let i = (y * 64 + x) * 4
        px[i] = UInt8(min(255, Double(c.0) * light)); px[i + 1] = UInt8(min(255, Double(c.1) * light))
        px[i + 2] = UInt8(min(255, Double(c.2) * light)); px[i + 3] = 255
    } }
    return px
}
do {
    // shoulders at y 16/64, hips at 36/64, centred: the torso is the shirt, below the hips the trousers
    let body = PTZTrackPerson(eyes: CGPoint(x: 0.5, y: 0.15), shoulders: CGPoint(x: 0.5, y: 0.25), hips: CGPoint(x: 0.5, y: 0.5625),
                              box: CGRect(x: 0.33, y: 0.1, width: 0.34, height: 0.8))
    func look(_ p: [UInt8]) -> PTZLook? { p.withUnsafeBufferPointer { PTZLook(rgba: $0.baseAddress!, width: 64, height: 64, rowBytes: 256, of: body) } }
    let red = look(picture(shirt: (200, 30, 30), trousers: (30, 30, 40)))
    let redDim = look(picture(shirt: (200, 30, 30), trousers: (30, 30, 40), light: 0.6))
    let blue = look(picture(shirt: (30, 60, 200), trousers: (30, 30, 40)))
    let redLight = look(picture(shirt: (200, 30, 30), trousers: (200, 190, 160)))
    check(red != nil, "appearance: measured from the torso and below")
    if let red, let redDim, let blue, let redLight {
        check(red.similarity(redDim) > 0.75, "appearance: same clothes in dimmer light look alike", "\(red.similarity(redDim))")
        check(red.similarity(blue) < 0.6, "appearance: red shirt vs blue shirt differ", "\(red.similarity(blue))")
        check(red.similarity(redLight) < 0.8, "appearance: same shirt, other trousers differ", "\(red.similarity(redLight))")
    }
}

// MARK: free zone, direction, settling (no camera model)
do {
    var f = PTZFramer()
    var moved = false
    for k in 0..<30 { let c = f.step([person(0.58, eyeY: 0.34)], now: Double(k) * 0.1); if c.pan != 0 || c.tilt != 0 { moved = true } }
    check(!moved, "a person moving a little inside the shot: the camera stays still (free zone)")
    var c = (pan: 0.0, tilt: 0.0, zoom: 0.0)
    for (k, x) in [0.63, 0.68, 0.73, 0.78, 0.80].enumerated() { c = f.step([person(x)], now: 3.1 + Double(k) * 0.1) }
    check(c.pan > 0 && c.tilt == 0, "person walks well to the right: pans right, no tilt", "\(c)")
    var t = PTZFramer()
    let d = t.step([person(0.5, eyeY: 0.52)], now: 0)
    check(d.tilt < 0 && d.pan == 0, "eyes far below the eye line: tilts down", "\(d)")
    var h = PTZFramer()
    for k in 0..<5 { _ = h.step([person(0.75)], now: Double(k) * 0.1) }
    let mid = h.step([person(0.58)], now: 0.6)
    check(mid.pan > 0, "once following, keeps going inside the free zone until the framing is good (no stop at the zone edge)", "\(mid)")
    for k in 0..<4 { _ = h.step([person(0.52)], now: 0.7 + Double(k) * 0.1) }
    let done = h.step([person(0.52)], now: 1.1)
    check(done.pan == 0, "framing good again (not exactly centred): stops", "\(done)")
    var turned = PTZFramer()
    var back = person(0.5, eyeY: 0.30); back.eyes = nil
    _ = turned.step([person(0.5)], now: 0)
    let tb = turned.step([back], now: 0.1)
    check(tb.tilt == 0, "turned away (no eyes): tilt holds", "\(tb)")
}

// MARK: pan / tilt lock
do {
    var p = PTZFramer(framing: PTZFraming(panLock: true))
    var c = (pan: 0.0, tilt: 0.0, zoom: 0.0)
    for (k, x) in [0.7, 0.75, 0.8, 0.85, 0.9].enumerated() { c = p.step([person(x, eyeY: 0.55)], now: Double(k) * 0.1) }
    check(c.pan == 0 && c.tilt < 0, "pan lock: walks off to the right, only tilts", "\(c)")
    var t = PTZFramer(framing: PTZFraming(tiltLock: true))
    for (k, x) in [0.7, 0.75, 0.8, 0.85, 0.9].enumerated() { c = t.step([person(x, eyeY: 0.55)], now: Double(k) * 0.1) }
    check(c.pan > 0 && c.tilt == 0, "tilt lock: eyes far too low, only pans", "\(c)")
    // zoom along with the tilt locked and the eyes off their line: still zooms in (the lock can't fix the eye line)
    var z = PTZFramer(framing: PTZFraming(shot: .waist, zoom: true, tiltLock: true))
    func small(_ eyeY: Double) -> PTZTrackPerson {
        PTZTrackPerson(eyes: CGPoint(x: 0.5, y: eyeY), shoulders: CGPoint(x: 0.5, y: eyeY + 0.05), hips: CGPoint(x: 0.5, y: eyeY + 0.2),
                       box: CGRect(x: 0.45, y: eyeY - 0.03, width: 0.1, height: 0.3))
    }
    var zoomed = false
    for k in 0..<80 { if z.step([small(0.6)], now: Double(k) * 0.1).zoom > 0 { zoomed = true } }
    check(zoomed, "tilt lock + zoom along: zooms in although the eyes are off their line")
    var u = PTZFramer(framing: PTZFraming(shot: .waist, zoom: true))
    zoomed = false
    for k in 0..<80 { if u.step([small(0.6)], now: Double(k) * 0.1).zoom > 0 { zoomed = true } }
    check(!zoomed, "no lock: waits to zoom in while the eyes are off their line (the tilt fixes it first)")
}

// MARK: simulated camera with preview delay
struct Jitter {
    var state: UInt64 = 42
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 33) / Double(1 << 31) - 0.5) * 0.008
    }
}
struct Sim {
    init(hfov: Double = 60, vfov: Double = 34, maxSpeed: Double = 60, delay: Double = 0.25, sceneScale: Double = 1,
         shot: PTZShot = .waist, zoom: Bool = false, tightness: Double = 1, distance: Double = 4, zoomRate: Double = 0.6) {
        self.wideH = hfov; self.wideV = vfov; self.maxSpeed = maxSpeed; self.delay = delay; self.sceneScale = sceneScale
        self.distance = distance; self.zoomRate = zoomRate
        f = PTZFramer(framing: PTZFraming(shot: shot, zoom: zoom, tightness: tightness))
    }
    /// zoom: ln of the zoom factor (0 = as wide as `hfov`); `zoomRate` = ln-zoom per second at full zoom speed
    var lnZoom = 0.0, zoomSpeed = 0.0, zoomStarts = 0, zoomReversals = 0, lastZoomDir = 0.0, zoomInOffCentre = 0
    let wideH: Double, wideV: Double, zoomRate: Double
    var distance: Double
    /// looking down at notes: the eyes come this much closer to the shoulders (1 = looking ahead)
    var headDown = 1.0
    /// body-point jitter like Vision's (±0.004 ≈ ±3 px at 640 wide)
    var noise = Jitter()
    var hfov: Double { wideH / exp(lnZoom) }
    var vfov: Double { wideV / exp(lnZoom) }
    /// eyes → shoulders, share of the picture height, as the picture shows it now
    var size: Double { atan(0.25 / distance) * 180 / .pi / vfov }
    /// 0: the background reading follows the person (fills the frame), not the camera
    let sceneScale: Double
    var reversals = 0, lastDir = 0.0
    var camPan = 0.0, camTilt = 0.0           // degrees
    var speedPan = 0.0, speedTilt = 0.0       // deg/s actually moving (ramps like the easer)
    let maxSpeed: Double, delay: Double, dt = 0.1
    var history: [(Double, Double, Double, Double)] = []   // time, pan, tilt, lnZoom
    var f: PTZFramer
    var t = 0.0
    var starts = 0, wasMoving = false
    var worstX = 0.0
    /// One frame: person at world angle `x`, eye height angle `y`; returns the person's x in the picture.
    mutating func frame(x: Double, y: Double = 0) -> Double {
        history.append((t, camPan, camTilt, lnZoom))
        let seen = history.last { $0.0 <= t - delay } ?? history[0]       // the picture is `delay` old
        let sh = wideH / exp(seen.3), sv = wideV / exp(seen.3)
        // zoom pivots on the picture's centre; at the widest the eyes sit at 0.30 with the camera level
        var rng = noise
        let px = 0.5 + (x - seen.1) / sh + rng.next()
        let py = 0.5 + (seen.2 - y - 0.2 * wideV) / sv + rng.next()
        let deg = 180 / Double.pi
        let shoulders = atan(0.25 / distance) * deg / sv * headDown + rng.next(), hips = atan(0.75 / distance) * deg / sv
        noise = rng
        // the background slides by the camera's (delayed) move since the last frame
        let prevSeen = history.count > 1 ? (history.dropLast().last { $0.0 <= t - dt - delay } ?? history[0]) : seen
        let scene = CGVector(dx: -(seen.1 - prevSeen.1) / sh * sceneScale, dy: (seen.2 - prevSeen.2) / sv * sceneScale)
        let body = PTZTrackPerson(eyes: CGPoint(x: px, y: py), shoulders: CGPoint(x: px, y: py + shoulders),
                                  hips: CGPoint(x: px, y: py + hips),
                                  box: CGRect(x: px - shoulders, y: py - shoulders * 0.6, width: shoulders * 2, height: hips * 1.2))
        let c = f.step(px > 0 && px < 1 ? [body] : [], scene: scene, now: t)
        if ProcessInfo.processInfo.environment["TRACE"] != nil { print(String(format: "t=%.1f seen=%.3f cmd=%.2f spd=%.1f cam=%.2f k=%.2f true=%.2f d=%.2f", t, px, c.pan, speedPan, camPan, f.panRate, maxSpeed / hfov, f.panDelay)) }
        let moving = c.pan != 0 || c.tilt != 0
        if moving && !wasMoving { starts += 1 }
        if c.pan != 0 { if lastDir != 0 && (c.pan > 0) != (lastDir > 0) { reversals += 1 }; lastDir = c.pan }
        wasMoving = moving
        // the camera eases towards the commanded speed (~0.4 s), like PTZEaser
        if c.zoom > 0 && abs(px - 0.5) > PTZFramer.freeX { zoomInOffCentre += 1 }
        if c.zoom != 0 && zoomSpeed == 0 { zoomStarts += 1 }
        if c.zoom != 0 { if lastZoomDir != 0 && (c.zoom > 0) != (lastZoomDir > 0) { zoomReversals += 1 }; lastZoomDir = c.zoom }
        zoomSpeed += (c.zoom * zoomRate - zoomSpeed) * 0.25
        if c.zoom == 0 && abs(zoomSpeed) < 0.002 { zoomSpeed = 0 }
        lnZoom = max(0, min(log(20), lnZoom + zoomSpeed * dt))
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
    // the background reading is useless (a person filling the frame): what it learned must not run away
    var s = Sim(sceneScale: 0)
    for k in 0..<200 { _ = s.frame(x: Double(k) * 0.6) }               // 20 s steady walk
    check(s.f.panRate >= 3, "background unreadable: the camera's speed isn't 'learned' down to nothing", "k=\(s.f.panRate)")
    check(s.worstX < 0.4, "background unreadable: still follows", "worst \(s.worstX)")
}
do {
    var s = Sim()
    for k in 0..<100 { _ = s.frame(x: sin(Double(k) * 0.2) * 4) }      // sways ±4° (±7 % of the frame) in place
    check(s.starts == 0, "swaying in place: the camera doesn't chase it", "\(s.starts) starts")
}

// Any camera: wide or zoomed in, slow or fast pan, short or long picture delay (the framer knows none of
// these). Someone steps a third of the frame aside: follow without losing them, settle, no back-and-forth.
for (hfov, maxSpeed, delay) in [(60.0, 60.0, 0.25), (60.0, 120.0, 0.5), (30.0, 60.0, 0.4), (20.0, 30.0, 0.5),
                                (12.0, 20.0, 0.4), (12.0, 40.0, 0.5), (12.0, 40.0, 0.8), (6.0, 60.0, 0.6)] {
    var s = Sim(hfov: hfov, vfov: hfov * 0.5625, maxSpeed: maxSpeed, delay: delay)
    let step = hfov / 3
    for _ in 0..<10 { _ = s.frame(x: 0) }
    for k in 0..<10 { _ = s.frame(x: step * Double(k + 1) / 10) }     // walks a third of the frame in 1 s
    var last = 0.0
    for _ in 0..<120 { last = s.frame(x: step) }
    let name = "fov \(Int(hfov))°, \(Int(maxSpeed))°/s, \(delay) s delay"
    // 20× zoom on a 60°/s camera: the first move, before it has learned the camera, may reach the edge
    check(s.worstX < (hfov < 10 ? 0.5 : 0.45), "\(name): never loses them", "worst \(s.worstX)")
    check(abs(last - 0.5) < PTZFramer.freeX, "\(name): settles in the free zone", "x=\(last)")
    check(s.reversals <= 1, "\(name): no back-and-forth", "\(s.reversals) reversals, \(s.starts) starts")
}

// MARK: shot size (zoom)
do {
    // far away on a wide camera, Waist asked: zooms in until the eyes-to-shoulders distance fits a waist shot
    var s = Sim(shot: .waist, zoom: true, distance: 6)
    let before = s.size
    for _ in 0..<200 { _ = s.frame(x: 0) }
    let target = PTZShot.waist.size
    check(before < target * 0.7, "zoom test starts too small", "\(before) vs \(target)")
    check(abs(log(s.size / target)) < 0.2, "Waist, person far away: zooms in to a waist shot", "size \(s.size) target \(target)")
    check(s.zoomStarts <= 2 && s.zoomReversals == 0, "Waist: one calm zoom, no in-and-out", "\(s.zoomStarts) starts, \(s.zoomReversals) reversals")
    check(s.zoomSpeed == 0, "Waist: zoom at rest at the end", "\(s.zoomSpeed)")
}

do {
    // zoomed in 4× on someone, Full asked: zooms out until head to feet fits
    var s = Sim(shot: .full, zoom: true, distance: 4)
    s.lnZoom = log(4)
    for _ in 0..<200 { _ = s.frame(x: 0) }
    let target = PTZShot.full.size
    check(abs(log(s.size / target)) < 0.2, "Full, zoomed in on them: zooms out to a full shot", "size \(s.size) target \(target)")
    check(s.zoomReversals == 0 && s.zoomSpeed == 0, "Full: no in-and-out, at rest", "\(s.zoomReversals) reversals, speed \(s.zoomSpeed)")
}

do {
    // far away and off to the side, Waist asked: first pans them into the shot, then zooms in
    var s = Sim(shot: .waist, zoom: true, distance: 6)
    var worst = 0.0
    for _ in 0..<250 { let x = s.frame(x: 22); worst = max(worst, abs(x - 0.5)) }
    check(s.zoomInOffCentre == 0, "Waist, off to the side: never zooms in while they're off centre", "\(s.zoomInOffCentre) frames")
    check(abs(log(s.size / PTZShot.waist.size)) < 0.2, "Waist, off to the side: ends at a waist shot", "size \(s.size)")
    check(worst < 0.45, "Waist, off to the side: never pushed out of the picture", "worst \(worst)")
}

do {
    // at a waist shot, they step half a metre forward and back: the camera doesn't chase it
    var s = Sim(shot: .waist, zoom: true, distance: 6)
    s.lnZoom = log(PTZShot.waist.size / s.size)                       // already framed
    for k in 0..<150 { s.distance = 6 + sin(Double(k) * 0.08) * 0.5; _ = s.frame(x: 0) }
    check(s.zoomStarts == 0, "Waist, stepping back and forth a little: no zooming", "\(s.zoomStarts) starts")
    // no shot size chosen: never zooms, also when far away
    var n = Sim(distance: 12)
    for _ in 0..<100 { _ = n.frame(x: 0) }
    check(n.zoomStarts == 0, "no shot size: never zooms")
}
do {
    // at a close shot, reading notes for 3 s (eyes drop towards the shoulders): no zooming in
    var s = Sim(shot: .close, zoom: true, distance: 5)
    for _ in 0..<300 { _ = s.frame(x: 0) }                                  // framed first
    let starts = s.zoomStarts, z = s.lnZoom
    s.headDown = 0.6
    for _ in 0..<30 { _ = s.frame(x: 0) }
    s.headDown = 1
    for _ in 0..<30 { _ = s.frame(x: 0) }
    check(s.zoomStarts == starts && abs(s.lnZoom - z) < 0.05, "Close, looking down at notes for 3 s: no zooming", "\(s.zoomStarts - starts) starts, zoom \(s.lnZoom - z)")
}
do {
    // waist shot from far, they walk towards the camera from 10 m to 4 m while it zooms: no overshoot or hunting
    var s = Sim(shot: .waist, zoom: true, distance: 10)
    for k in 0..<300 { s.distance = max(4, 10 - Double(k) * 0.1 * 0.8); _ = s.frame(x: 0) }
    check(abs(log(s.size / PTZShot.waist.size)) < 0.2, "Waist, walking towards the camera: still a waist shot", "size \(s.size)")
    check(s.zoomReversals <= 1, "Waist, walking towards the camera: no in-and-out", "\(s.zoomReversals) reversals, \(s.zoomStarts) starts")
}
do {
    // Close chosen, zoom off: frames them close (eyes lower) but never zooms, also when they're far away
    var s = Sim(shot: .close, distance: 8)
    var eyes = 0.0
    for _ in 0..<150 { _ = s.frame(x: 0, y: 3) ; eyes = Double(s.f.target?.eyes?.y ?? 0) }
    check(s.zoomStarts == 0, "shot chosen, zoom off: never zooms")
    check(abs(eyes - PTZShot.close.eyeLine) < PTZFramer.freeY, "shot chosen, zoom off: the eyes go to that shot's eye line", "eyes \(eyes)")
    // the sizes can be set: a tighter waist shot
    var t = Sim(shot: .waist, zoom: true, tightness: 1.3, distance: 6)
    for _ in 0..<200 { _ = t.frame(x: 0) }
    check(abs(log(t.size / (PTZShot.waist.size * 1.3))) < 0.2, "a tighter waist shot (×1.3): zooms to that size", "size \(t.size)")
}
// any zoom: slow or fast lens, short or long picture delay
for (rate, delay) in [(0.2, 0.25), (0.6, 0.6), (1.5, 0.4), (1.5, 0.8)] {
    var s = Sim(delay: delay, shot: .close, zoom: true, distance: 5, zoomRate: rate)
    for _ in 0..<400 { _ = s.frame(x: 0) }
    let name = "zoom \(rate) ln/s, \(delay) s delay"
    check(abs(log(s.size / PTZShot.close.size)) < 0.2, "\(name): reaches a close shot", "size \(s.size)")
    check(s.zoomReversals <= 1 && s.zoomSpeed == 0, "\(name): no in-and-out, at rest", "\(s.zoomReversals) reversals, \(s.zoomStarts) starts")
}

// MARK: telling people apart by appearance
let redShirt = PTZLook(torso: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], legs: [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0])
let blueShirt = PTZLook(torso: [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0], legs: [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0])
func dressed(_ x: Double, _ look: PTZLook) -> PTZTrackPerson { var p = person(x); p.look = look; return p }
do {
    // A (red) stands at 0.45; B (blue) walks right to left in front of A, hiding A while they overlap
    var f = PTZFramer()
    _ = f.step([dressed(0.45, redShirt), dressed(0.8, blueShirt)], now: 0)
    var t = 0.1
    for k in 0..<14 {
        let b = 0.8 - Double(k) * 0.05
        let seen = abs(b - 0.45) < 0.08 ? [dressed(b, blueShirt)] : [dressed(0.45, redShirt), dressed(b, blueShirt)]
        _ = f.step(seen, now: t); t += 0.1
    }
    for _ in 0..<5 { _ = f.step([dressed(0.45, redShirt), dressed(0.1, blueShirt)], now: t); t += 0.1 }
    check(f.target?.look == redShirt && !f.lost, "someone walks past in front: still follows the same person", "x \(String(describing: f.target?.anchor.x))")
}
do {
    // A walks out of the picture, B steps into A's spot: B is not "them"
    var f = PTZFramer()
    _ = f.step([dressed(0.5, redShirt)], now: 0)
    _ = f.step([], now: 0.1)
    for k in 0..<10 { _ = f.step([dressed(0.5, blueShirt)], now: 0.2 + Double(k) * 0.1) }
    check(f.lost, "they're gone and someone else stands in their spot: waits, doesn't follow them")
    // A comes back somewhere else entirely: picked up again by their looks
    _ = f.step([dressed(0.5, blueShirt), dressed(0.1, redShirt)], now: 1.5)
    check(!f.lost && f.target?.look == redShirt, "lost, then back at the other side: recognised and followed again")
}

do {
    // a red shirt with a touch of blue noise looks like the same red shirt
    func one(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> PTZLook {
        let body = PTZTrackPerson(eyes: CGPoint(x: 0.5, y: 0.15), shoulders: CGPoint(x: 0.5, y: 0.25), hips: nil,
                                  box: CGRect(x: 0.33, y: 0.1, width: 0.34, height: 0.8))
        let p = picture(shirt: (r, g, b), trousers: (r, g, b))
        return p.withUnsafeBufferPointer { PTZLook(rgba: $0.baseAddress!, width: 64, height: 64, rowBytes: 256, of: body)! }
    }
    check(one(200, 30, 30).similarity(one(200, 30, 36)) > 0.8, "appearance: red with a little noise is still the same red",
          "\(one(200, 30, 30).similarity(one(200, 30, 36)))")
    // lost, then two people who both look like them (a panel in dark suits): no guessing
    var f = PTZFramer()
    _ = f.step([dressed(0.5, redShirt)], now: 0)
    _ = f.step([], now: 1)
    _ = f.step([dressed(0.1, redShirt), dressed(0.9, redShirt)], now: 1.1)
    check(f.lost, "lost, two lookalikes far apart: waits instead of guessing")
    // clicking where nobody stands keeps the person followed
    var c = PTZFramer()
    _ = c.step([dressed(0.4, redShirt), dressed(0.7, blueShirt)], now: 0)                  // red: nearest the middle
    c.repick(CGPoint(x: 0.5, y: 0.9))
    for k in 1...5 { _ = c.step([dressed(0.4, redShirt), dressed(0.7, blueShirt)], now: Double(k) * 0.1) }
    check(c.target?.look == redShirt, "a click next to everyone changes nothing", "\(String(describing: c.target?.anchor.x))")
    // a click on someone switches, also when Vision missed everyone in the frame right after the click
    c.repick(CGPoint(x: 0.7, y: 0.5))
    _ = c.step([], now: 0.6)
    _ = c.step([dressed(0.4, redShirt), dressed(0.7, blueShirt)], now: 0.7)
    check(c.target?.look == blueShirt, "a click on someone follows them (also after a missed frame)")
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
    var n = PTZFramer()
    _ = n.step([person(0.50), person(0.70)], now: 0)
    _ = n.step([person(0.70)], now: 0.1)                                 // the followed one hidden for a frame
    _ = n.step([person(0.70)], now: 0.2)
    _ = n.step([person(0.50), person(0.70)], now: 0.3)
    check(n.target?.eyes?.x == 0.50, "hidden for a moment: doesn't jump to the neighbour", "\(String(describing: n.target?.eyes?.x))")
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
