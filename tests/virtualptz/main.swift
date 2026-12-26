// Standalone test of Virtual PTZ (3.0.0): box geometry, shader placement, follow framing, deadzone, easing,
// spring, clamping to the source edges (HD, 4K, 4:3, 21:9), people letters A–D, saved settings.
// Run: bash tests/virtualptz/run.sh
import Foundation
import CoreGraphics

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    if ok { passes += 1; print("PASS  \(what)") } else { failures += 1; print("FAIL  \(what) \(detail())") }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-4) -> Bool { abs(a - b) < eps }

let hd = VPTZGeometry(src: 1920.0 / 1080, out: 1920.0 / 1080, srcPixels: 1920, outPixels: 1920)
let uhd = VPTZGeometry(src: 3840.0 / 2160, out: 1920.0 / 1080, srcPixels: 3840, outPixels: 1920)
let sd43 = VPTZGeometry(src: 4.0 / 3, out: 16.0 / 9, srcPixels: 1440, outPixels: 1920)
let wide = VPTZGeometry(src: 21.0 / 9, out: 16.0 / 9, srcPixels: 2560, outPixels: 1920)

/// The mixer shader's mapping (Mixer.metal sampleLayer, fit mode 0, no crop): output uv → source uv.
func shaderSample(_ uv: (Double, Double), _ p: VPTZPlacement, _ g: VPTZGeometry) -> (Double, Double) {
    let z = Double(p.zoom)
    let px = (uv.0 - 0.5 - Double(p.panX) * 0.5) / z + 0.5
    let py = (uv.1 - 0.5 + Double(p.panY) * 0.5) / z + 0.5
    let sa = g.src, da = g.out
    let scale = sa > da ? (1.0, da / sa) : (sa / da, 1.0)
    let off = ((1 - scale.0) / 2, (1 - scale.1) / 2)
    return ((px - off.0) / scale.0, (py - off.1) / scale.1)
}

// MARK: geometry + placement
for (name, g) in [("HD", hd), ("4K", uhd), ("4:3", sd43), ("21:9", wide)] {
    let b = g.clamp(VPTZBox(cx: 0.4, cy: 0.45, w: 0.35))
    let r = g.rect(b)
    let p = VPTZPlacement(b, g)
    let tl = shaderSample((0, 0), p, g), br = shaderSample((1, 1), p, g), c = shaderSample((0.5, 0.5), p, g)
    check(near(tl.0, Double(r.minX)) && near(tl.1, Double(r.minY)) && near(br.0, Double(r.maxX)) && near(br.1, Double(r.maxY))
          && near(c.0, b.cx) && near(c.1, b.cy),
          "\(name): the shader shows exactly the box (corners and centre)", "\(tl) \(br) \(r)")
    // the box has the output's aspect in pixels
    let pxAspect = Double(r.width) * g.src / Double(r.height)
    check(near(pxAspect, g.out, 1e-6), "\(name): box keeps the output aspect", "\(pxAspect)")
    // full picture: never wider than the source
    let f = g.full
    check(g.rect(f).width <= 1.000001 && g.rect(f).height <= 1.000001, "\(name): whole picture fits the source", "\(g.rect(f))")
}
check(near(hd.full.w, 1) && near(hd.height(1), 1), "HD on HD: full = whole picture")
check(near(wide.maxW, (16.0 / 9) / (21.0 / 9)), "21:9 source: widest box is limited by the height", "\(wide.maxW)")
check(near(sd43.height(1), 0.75), "4:3 source: full width box is 75 % of its height")

// MARK: clamping to the source edges
do {
    let b = hd.clamp(VPTZBox(cx: 0.02, cy: 0.99, w: 0.4))
    let r = hd.rect(b)
    check(near(Double(r.minX), 0) && near(Double(r.maxY), 1), "clamped into the bottom-left corner", "\(r)")
    let big = hd.clamp(VPTZBox(cx: 0.3, cy: 0.3, w: 3))
    check(near(big.w, 1) && near(big.cx, 0.5) && near(big.cy, 0.5), "too wide: whole picture, centred")
    let tiny = uhd.clamp(VPTZBox(cx: 0.5, cy: 0.5, w: 0.001))
    check(near(tiny.w, VPTZGeometry.minW), "narrower than 10x: limited", "\(tiny.w)")
    let nan = hd.clamp(VPTZBox(cx: .nan, cy: .infinity, w: .nan))
    check(nan.cx.isFinite && nan.cy.isFinite && nan.w.isFinite, "NaN from a hand-edited project never reaches the shader")
    let edge = wide.clamp(VPTZBox(cx: 0.9, cy: 0.1, w: 0.5))
    let er = wide.rect(edge)
    check(er.maxX <= 1.000001 && er.minY >= -0.000001, "21:9: right/top edges respected", "\(er)")
}

// MARK: zoom quality
check(near(hd.upscale(VPTZBox(w: 0.5)), 2) && hd.upscale(VPTZBox(w: 0.5)) > VPTZGeometry.softAbove, "HD half width: 2x upscale (warn)")
check(near(uhd.upscale(VPTZBox(w: 0.5)), 1) && uhd.upscale(VPTZBox(w: 0.5)) <= VPTZGeometry.softAbove, "4K half width: 1:1 (no warning)")
check(uhd.upscale(VPTZBox(w: 0.34)) < 1.5 && uhd.upscale(VPTZBox(w: 0.3)) > 1.5, "4K: warning starts below a third of the width")
check(near(hd.zoom(VPTZBox(w: 0.25)), 4), "zoom readout: quarter width = 4x")

// MARK: box drawn by the operator
do {
    let b = hd.box(around: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.4))
    check(near(b.cx, 0.25) && near(b.cy, 0.4) && near(hd.height(b.w), 0.4), "tall drag: height wins, aspect kept", "\(b)")
}

// MARK: follow framing
let fs = VPTZFollowSettings()
do {
    let cur = hd.clamp(VPTZBox(cx: 0.5, cy: 0.5, w: 0.4))
    let person = CGRect(x: 0.6, y: 0.3, width: 0.1, height: 0.5)
    let t = VPTZFollow.target(person: person, current: cur, geo: hd, settings: fs)
    check(near(t.w, cur.w), "follow never zooms: same width")
    check(near(t.cx, 0.65), "centre: person in the middle", "\(t.cx)")
    let top = t.cy - hd.height(t.w) / 2
    check(near(0.3 - top, fs.headroom * hd.height(t.w)), "headroom above the head", "\(top)")
    var l = fs; l.horizontal = .left
    let tl = VPTZFollow.target(person: person, current: cur, geo: hd, settings: l)
    check(near(0.65 - (tl.cx - tl.w / 2), tl.w / 3), "left: person on the left third", "\(tl.cx)")
    var r = fs; r.horizontal = .right
    let tr = VPTZFollow.target(person: person, current: cur, geo: hd, settings: r)
    check(near((tr.cx + tr.w / 2) - 0.65, tr.w / 3), "right: person on the right third", "\(tr.cx)")
    // deadzone: small movement ignored
    let held = hd.clamp(VPTZBox(cx: 0.64, cy: t.cy, w: 0.4))
    let tt = VPTZFollow.target(person: person, current: held, geo: hd, settings: fs)
    check(near(tt.cx, 0.64) && near(tt.cy, t.cy), "inside the deadzone: stays", "\(tt)")
    var nodz = fs; nodz.deadzone = 0
    check(near(VPTZFollow.target(person: person, current: held, geo: hd, settings: nodz).cx, 0.65), "deadzone 0: follows every move")
    // at the edge: clamped, never shows outside the source
    let edge = VPTZFollow.target(person: CGRect(x: 0.95, y: 0.02, width: 0.05, height: 0.3), current: cur, geo: hd, settings: fs)
    let er = hd.rect(edge)
    check(er.maxX <= 1.000001 && er.minY >= -0.000001, "person at the edge: box stays in the picture", "\(er)")
    // 4K, same picture fractions: same framing
    let k = VPTZFollow.target(person: person, current: uhd.clamp(cur), geo: uhd, settings: fs)
    check(near(k.cx, t.cx) && near(k.cy, t.cy), "4K source frames the same as HD")
}

// MARK: easing
check(near(VPTZEase.inOut(0), 0) && near(VPTZEase.inOut(1), 1) && near(VPTZEase.inOut(0.5), 0.5), "ease: 0, ½, 1")
check(VPTZEase.inOut(0.1) < 0.1 && VPTZEase.inOut(0.9) > 0.9, "ease: slow start and slow end")
check(near(VPTZEase.inOut(-3), 0) && near(VPTZEase.inOut(7), 1), "ease: clamped")
do {
    let a = VPTZBox(cx: 0.5, cy: 0.5, w: 1), b = VPTZBox(cx: 0.3, cy: 0.4, w: 0.25)
    let m = VPTZEase.lerp(a, b, 0.5)
    check(near(m.w, 0.5) && near(m.cx, 0.4), "zoom in even steps (half-way between 1x and 4x is 2x)", "\(m)")
}

// MARK: motion
do {
    var m = VPTZMotion(); m.geo = hd
    m.jump(VPTZBox(cx: 0.5, cy: 0.5, w: 1))
    _ = m.step(10)
    m.move(to: VPTZBox(cx: 0.3, cy: 0.4, w: 0.3), duration: 1.5, now: 10)
    let mid = m.step(10.75)
    check(mid.w < 1 && mid.w > 0.3 && m.moving, "eased move: half-way at 0.75 s", "\(mid)")
    var t = 10.75
    while t < 11.6 { t += 1.0 / 60; m.step(t) }
    check(near(m.box.cx, 0.3) && near(m.box.w, 0.3) && !m.moving, "eased move ends exactly on the target", "\(m.box)")
    m.move(to: VPTZBox(cx: 0.7, cy: 0.5, w: 0.3), duration: 0, now: t)
    check(near(m.box.cx, 0.7), "instant move (smooth off)")
}
do {
    // joystick: moves while held, stops by itself when updates stop (no stuck camera)
    var m = VPTZMotion(); m.geo = hd
    m.jump(VPTZBox(cx: 0.5, cy: 0.5, w: 0.4)); m.step(0)
    m.joystick(x: 1, y: 0, z: 0, now: 0)
    var t = 0.0
    while t < 0.4 { t += 1.0 / 60; m.step(t) }
    let moved = m.box.cx
    check(moved > 0.55, "joystick right moves the box right", "\(moved)")
    while t < 2 { t += 1.0 / 60; m.step(t) }
    check(m.box.cx < moved + 0.2 && !m.moving, "no keep-alive: stops after 0.5 s", "\(m.box.cx)")
    m.joystick(x: 0, y: 0, z: 1, now: t)
    let w0 = m.box.w
    for _ in 0..<20 { t += 1.0 / 60; m.step(t) }
    check(m.box.w < w0, "zoom in narrows the box", "\(m.box.w)")
    m.joystick(x: -1, y: -1, z: -1, now: t)
    for _ in 0..<600 { t += 1.0 / 60; m.joystick(x: -1, y: -1, z: -1, now: t); m.step(t) }
    let r = hd.rect(m.box)
    check(r.minX >= -1e-9 && r.minY >= -1e-9 && near(m.box.w, 1), "held against the corner and fully out: whole picture, never past the edge", "\(r)")
}
do {
    // follow spring: smooth, no overshoot, honours the speed limit
    var m = VPTZMotion(); m.geo = hd
    m.followSettings.speed = 0.4
    m.jump(VPTZBox(cx: 0.3, cy: 0.5, w: 0.4)); m.step(0)
    m.setFollow(VPTZBox(cx: 0.7, cy: 0.5, w: 0.4))
    var t = 0.0, maxV = 0.0, prev = m.box.cx, overshoot = false
    while t < 6 {
        t += 1.0 / 59.94
        m.step(t)
        maxV = max(maxV, (m.box.cx - prev) * 59.94); prev = m.box.cx
        if m.box.cx > 0.7 + 1e-6 { overshoot = true }
    }
    check(abs(m.box.cx - 0.7) < 0.002, "follow arrives", "\(m.box.cx)")
    check(!overshoot, "follow never overshoots")
    check(maxV <= m.followSettings.maxSpeed * 0.4 + 1e-6, "follow respects the speed limit", "\(maxV)")
    // many callers in one tick (program, preview, MultiView, outputs): same answer, no extra movement
    m.setFollow(VPTZBox(cx: 0.3, cy: 0.5, w: 0.4))
    m.step(t + 0.02)
    let a = m.box
    m.step(t + 0.02); m.step(t + 0.02)
    check(a == m.box, "several reads in the same tick don't move it further")
    // not drawn for a while (off air, no tile): jumps to where it belongs instead of gliding in
    m.step(t + 5)
    check(near(m.box.cx, 0.3), "after a gap: at the target at once")
    // fast is faster than smooth
    func time(_ speed: Double) -> Double {
        var n = VPTZMotion(); n.geo = hd; n.followSettings.speed = speed
        n.jump(VPTZBox(cx: 0.3, cy: 0.5, w: 0.4)); n.step(0)
        n.setFollow(VPTZBox(cx: 0.6, cy: 0.5, w: 0.4))
        var t = 0.0
        while abs(n.box.cx - 0.6) > 0.01 && t < 20 { t += 1.0 / 60; n.step(t) }
        return t
    }
    let slow = time(0), fast = time(1)
    check(fast < slow && fast < 1.0 && slow > 2, "speed: fast \(String(format: "%.2f", fast)) s, smooth \(String(format: "%.2f", slow)) s")
}

// MARK: people letters
do {
    var tr = VPTZPeopleTracker()
    let a = CGRect(x: 0.1, y: 0.2, width: 0.15, height: 0.6), b = CGRect(x: 0.6, y: 0.25, width: 0.12, height: 0.5)
    tr.update([b, a], at: 0)
    check(tr.person(0)?.box == a && tr.person(1)?.box == b, "biggest first: A, then B")
    tr.update([b.offsetBy(dx: -0.02, dy: 0), a.offsetBy(dx: 0.03, dy: 0)], at: 0.2)
    check(tr.person(0)?.box.minX == a.minX + 0.03 && tr.person(1)?.box.minX == b.minX - 0.02, "moving people keep their letters")
    // they cross: overlap decides, letters stay with the people
    tr.update([a.offsetBy(dx: 0.05, dy: 0), b.offsetBy(dx: -0.04, dy: 0)], at: 0.4)
    check(abs(tr.person(0)!.box.minX - (a.minX + 0.05)) < 1e-9, "order of detections doesn't swap letters")
    // B missed for a moment: still B, shown lost after `hold`
    tr.update([a.offsetBy(dx: 0.05, dy: 0)], at: 0.6)
    check(tr.person(1)?.visible == true, "missed once: still visible")
    tr.update([a.offsetBy(dx: 0.05, dy: 0)], at: 2.0)
    check(tr.person(1)?.visible == false && tr.person(1) != nil, "missed > 1 s: lost, letter kept")
    // a new person far away: a new letter, not B
    let c = CGRect(x: 0.4, y: 0.1, width: 0.08, height: 0.3)
    tr.update([a.offsetBy(dx: 0.05, dy: 0), c], at: 2.2)
    check(tr.person(2)?.box == c, "someone new: C (B stays reserved)")
    // B comes back near where it was lost: B again
    tr.update([a.offsetBy(dx: 0.05, dy: 0), c, b.offsetBy(dx: -0.02, dy: 0.01)], at: 3.0)
    check(tr.person(1)?.visible == true && abs(tr.person(1)!.box.minX - (b.minX - 0.02)) < 1e-9, "found again near its spot: B again")
    // shot change (real footage): a small person in a wide becomes a close-up elsewhere: someone new, not C
    var t3 = VPTZPeopleTracker()
    let wideP = CGRect(x: 0.16, y: 0.28, width: 0.08, height: 0.22)
    t3.update([wideP], at: 0)
    let close = CGRect(x: 0.36, y: 0.08, width: 0.33, height: 0.89)
    t3.update([close], at: 0.2)
    check(t3.person(0)?.box == wideP && t3.person(1)?.box == close, "cut to a close-up: new letter, A keeps its spot")
    // five people: only four letters
    let five = (0..<5).map { CGRect(x: 0.02 + Double($0) * 0.19, y: 0.2, width: 0.15 - Double($0) * 0.01, height: 0.5) }
    var t2 = VPTZPeopleTracker()
    t2.update(five, at: 0)
    check(t2.people.count == 4 && !t2.people.contains { $0.box == five[4] }, "five people: the four biggest get A–D")
    // forgotten after 10 s
    t2.update([], at: 11)
    check(t2.people.isEmpty, "nobody for 10 s: letters free again")
    check(VPTZPeopleTracker.letter(3) == "D" && VPTZPeopleTracker.letter(9) == "D", "letters")
}

// MARK: saved settings
do {
    var c = VirtualPTZConfig()
    c.box = VPTZBox(cx: 0.31, cy: 0.42, w: 0.37)
    c.presets = [VPTZPreset(number: 1, name: "진행자", box: VPTZBox(cx: 0.2, cy: 0.4, w: 0.3))]
    c.follow.headroom = 0.12; c.follow.horizontal = .left; c.follow.speed = 0.8; c.follow.deadzone = 0.1
    c.follow.wideWhenLost = true
    c.following = true; c.followSlot = 2; c.smooth = false; c.moveSeconds = 2.5; c.mode = .glide
    let data = try! JSONEncoder().encode(c)
    let back = try! JSONDecoder().decode(VirtualPTZConfig.self, from: data)
    check(back == c, "round trip keeps every setting")
    let empty = try! JSONDecoder().decode(VirtualPTZConfig.self, from: Data("{}".utf8))
    check(empty == VirtualPTZConfig(), "empty / older file: defaults (manual, smooth 1.5 s, separate camera)")
    let bad = try! JSONDecoder().decode(VirtualPTZConfig.self,
        from: Data(#"{"followSlot":9,"moveSeconds":-4,"mode":"zoom","follow":{"speed":7,"horizontal":"up"},"box":{"cx":"x"}}"#.utf8))
    check(bad.followSlot == 3 && bad.moveSeconds == 0.2 && bad.mode == .cut && bad.follow.speed == 1
          && bad.follow.horizontal == .center && bad.box == VPTZBox(), "bad values: clamped or defaults, never a failed load", "\(bad)")
    check(c.moveDuration == 0 && VirtualPTZConfig().moveDuration == 1.5, "smooth off = instant")
    check(back.modeText(zoom: 2.04) == "auto C" && VirtualPTZConfig().modeText(zoom: 2.04) == "manual 2.0x", "mode text")
}

// acquire move (real show footage: the spring alone took 2.4–4.4 s to settle on a person)
do {
    var s = VPTZFollowSettings()
    check(abs(VPTZFollow.acquireSeconds(s) - 1.08) < 1e-9, "acquire 1.08 s at default speed")
    s.speed = 0; check(VPTZFollow.acquireSeconds(s) == 1.4, "acquire 1.4 s at smooth")
    s.speed = 1; check(abs(VPTZFollow.acquireSeconds(s) - 0.6) < 1e-9, "acquire 0.6 s at fast")
    s = VPTZFollowSettings()
    let b = VPTZBox(cx: 0.5, cy: 0.5, w: 0.5)
    check(!VPTZFollow.far(b, VPTZBox(cx: 0.52, cy: 0.5, w: 0.5), s), "inside the deadzone: no acquire move")
    check(VPTZFollow.far(b, VPTZBox(cx: 0.6, cy: 0.5, w: 0.5), s), "outside the deadzone: acquire move")
    check(VPTZFollow.far(b, VPTZBox(cx: 0.5, cy: 0.5, w: 0.4), s), "other size: acquire move")
}

// MARK: go wide when lost — the chosen width survives save / load
do {
    var c = VirtualPTZConfig()
    c.following = true; c.follow.wideWhenLost = true
    c.followWidth = 0.35; c.box = hd.full                       // saved while wide
    let back = try! JSONDecoder().decode(VirtualPTZConfig.self, from: try! JSONEncoder().encode(c))
    check(back.startFollowWidth == 0.35, "saved while wide: comes back with the zoomed width", "\(String(describing: back.startFollowWidth))")
    let old = try! JSONDecoder().decode(VirtualPTZConfig.self, from: Data(#"{"following":true,"box":{"cx":0.5,"cy":0.5,"w":0.4}}"#.utf8))
    check(old.followWidth == nil && old.startFollowWidth == 0.4, "older project: the saved box's width")
    check(VirtualPTZConfig().startFollowWidth == nil, "not following: no kept width")
}

// MARK: manual take-over beats a detection that was already under way
do {
    var m = VPTZMotion()
    m.setGeometry(hd)
    m.jump(VPTZBox(cx: 0.3, cy: 0.5, w: 0.4))
    m.setFollow(m.resting)
    let token = m.followToken                                   // the detector "finds" with this
    m.release()                                                 // operator takes over before it steers
    m.move(to: VPTZBox(cx: 0.3, cy: 0.5, w: 0.5), duration: 0, now: 1)
    let person = CGRect(x: 0.7, y: 0.3, width: 0.1, height: 0.4)
    let found = m.steerFound(person: person, width: 0.4, settings: fs, acquire: true, back: false, token: token, now: 1.1)
    check(!found && m.follow == nil && m.ease == nil && near(m.box.cx, 0.3), "late 'found' is ignored", "\(m.box)")
    let wideOut = m.steerWide(token: token, now: 1.2)
    check(!wideOut && m.follow == nil && m.ease == nil && near(m.box.w, 0.5), "late 'lost' is ignored", "\(m.box)")
    let again = m.steerFound(person: person, width: 0.4, settings: fs, acquire: true, back: false, token: m.followToken, now: 2)
    check(again && m.follow != nil, "follow turned on again: steers")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
