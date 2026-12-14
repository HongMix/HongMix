// Standalone test of AR follow: where the title goes next to a followed object, smoothing, prediction, lost.
// Run: bash tests/arfollow/run.sh
import Foundation
import CoreGraphics

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    if ok { passes += 1; print("PASS  \(what)") } else { failures += 1; print("FAIL  \(what) \(detail())") }
}
func near(_ a: CGFloat, _ b: CGFloat, _ eps: CGFloat = 0.001) -> Bool { abs(a - b) < eps }

// MARK: placement
// A lower third drawn at the bottom left of its frame; a rider in the middle of the picture.
let lowerThird = CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)
let rider = CGRect(x: 0.45, y: 0.4, width: 0.1, height: 0.3)
do {
    let s = ARPlace.shift(content: lowerThird, box: rider, anchor: .above, gap: 0.02)
    check(near(s.dx, 0.25) && near(s.dy, -0.52), "above: centred over the rider, its bottom a gap above the head", "\(s)")
    let b = ARPlace.shift(content: lowerThird, box: rider, anchor: .below, gap: 0.02)
    check(near(b.dx, 0.25) && near(b.dy, -0.08), "below: centred under the rider, its top a gap below", "\(b)")
    let l = ARPlace.shift(content: lowerThird, box: rider, anchor: .left, gap: 0.02)
    check(near(l.dx, 0.03) && near(l.dy, -0.30), "left: its right edge a gap left of the rider, centred in height", "\(l)")
    let r = ARPlace.shift(content: lowerThird, box: rider, anchor: .right, gap: 0.02)
    check(near(r.dx, 0.47) && near(r.dy, -0.30), "right: its left edge a gap right of the rider", "\(r)")
}
do {
    // the rider's head at the top of the picture: no room above, so the title goes below instead of covering them
    let high = CGRect(x: 0.45, y: 0.05, width: 0.1, height: 0.3)
    let s = ARPlace.shift(content: lowerThird, box: high, anchor: .above, gap: 0.02)
    check(near(s.dy, 0.37 - 0.8), "above without room: flips below", "\(s)")
    // at the left edge: the title slides right to stay in the picture (margin 0.02)
    let edge = CGRect(x: 0.0, y: 0.4, width: 0.1, height: 0.3)
    let e = ARPlace.shift(content: lowerThird, box: edge, anchor: .above, gap: 0.02)
    check(near(0.1 + e.dx, 0.02), "near the edge: kept a margin inside the picture", "\(e)")
    // a huge object filling the picture: no side has room, stays inside (no NaN, no flying off)
    let all = CGRect(x: 0, y: 0, width: 1, height: 1)
    let f = ARPlace.shift(content: lowerThird, box: all, anchor: .above, gap: 0.02)
    let top = 0.8 + f.dy
    check(top >= 0.02 - 0.0001 && top + 0.1 <= 0.98 + 0.0001, "object fills the picture: title stays inside", "\(f)")
}

// MARK: track (smoothing, prediction, lost)
let rate = 1.0 / 25   // the tracker's measurements
func centre(_ r: CGRect?) -> CGPoint { r.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: -9, y: -9) }
do {
    var t = ARTrack()
    check(t.box(at: 0) == nil, "nothing measured yet: no box")
    for k in 0..<10 { t.measure(rider, confidence: 0.9, at: Double(k) * rate) }
    let b = t.box(at: 9 * rate)
    check(b.map { near($0.midX, rider.midX) && near($0.midY, rider.midY) && near($0.width, rider.width) } ?? false,
          "a still object: the box stays where it is", "\(String(describing: b))")
}
do {
    // the tracker wobbles ±0.01 around a still rider: the title must not shake
    var t = ARTrack(), worst: CGFloat = 0
    for k in 0..<75 {
        let wobble: CGFloat = k % 2 == 0 ? 0.01 : -0.01
        t.measure(rider.offsetBy(dx: wobble, dy: wobble), confidence: 0.9, at: Double(k) * rate)
        if k > 25 { worst = max(worst, abs(centre(t.box(at: Double(k) * rate)).x - rider.midX)) }
    }
    check(worst < 0.004, "jitter of ±0.01 shrinks to under 0.004", "worst \(worst)")
}
do {
    // a horse cantering left to right at 0.2 picture widths a second; the picture on air is 0.1 s newer than the
    // measurement, so the title is drawn where the horse is now, not where it was
    var t = ARTrack()
    var x: CGFloat = 0.2
    for k in 0..<50 {
        x = 0.2 + 0.2 * CGFloat(Double(k) * rate)
        t.measure(CGRect(x: x - 0.05, y: 0.4, width: 0.1, height: 0.3), confidence: 0.9, at: Double(k) * rate)
    }
    let ahead = centre(t.box(at: 49 * rate + 0.1)).x
    check(near(ahead, x + 0.02, 0.006), "moving object: predicted 0.1 s ahead", "got \(ahead), want \(x + 0.02)")
    // a sudden turn: it follows a jump of 0.2 within 0.4 s
    for k in 50..<60 { t.measure(CGRect(x: 0.75, y: 0.4, width: 0.1, height: 0.3), confidence: 0.9, at: Double(k) * rate) }
    let settled = centre(t.box(at: 59 * rate)).x
    check(abs(settled - 0.8) < 0.03, "a sudden jump is followed within 0.4 s", "got \(settled)")
}
do {
    var t = ARTrack()
    for k in 0..<10 { t.measure(rider, confidence: 0.9, at: Double(k) * rate) }
    let last = 9 * rate
    t.measure(rider, confidence: 0.1, at: last + rate)   // unsure: counts as not seen
    t.measure(nil, confidence: 0, at: last + 2 * rate)
    check(t.box(at: last + 0.3) != nil, "briefly not seen (0.3 s): still shown, held in place")
    check(t.lost(at: last + 0.7), "not seen for 0.7 s: lost")
    let v = t.visibility(at: last + 0.65)
    check(t.box(at: last + 0.65) != nil && v > 0.2 && v < 0.8, "while lost the title fades out in place", "\(v)")
    check(t.box(at: last + 0.9) == nil && t.visibility(at: last + 0.9) == 0, "faded out after 0.3 s: gone")
    t.measure(rider, confidence: 0.9, at: last + 0.8)
    check(t.box(at: last + 0.8) != nil && !t.lost(at: last + 0.8), "seen again: back at once")
    check(t.visibility(at: last + 0.8) == 0 && abs(t.visibility(at: last + 0.95) - 0.5) < 0.01
          && t.visibility(at: last + 1.2) == 1, "and fades in over 0.3 s", "\(t.visibility(at: last + 0.95))")
    let held = centre(t.box(at: last + 0.8 + 0.4)).x
    check(near(held, rider.midX, 0.01), "a hold does not fly off with an old speed", "\(held)")
}

// MARK: picking and finding again
do {
    let horse = CGRect(x: 0.2, y: 0.4, width: 0.2, height: 0.3), car = CGRect(x: 0.6, y: 0.5, width: 0.3, height: 0.2)
    let riderOnHorse = CGRect(x: 0.27, y: 0.3, width: 0.06, height: 0.2)
    check(ARPick.at(CGPoint(x: 0.7, y: 0.6), in: [horse, car]) == car, "click inside a suggestion picks it")
    check(ARPick.at(CGPoint(x: 0.3, y: 0.35), in: [horse, riderOnHorse]) == riderOnHorse,
          "click where two overlap picks the smaller (the rider, not the horse)")
    check(ARPick.at(CGPoint(x: 0.05, y: 0.05), in: [horse, car]) == nil, "click on nothing picks nothing")

    // lost behind a fence at `last`; the finder now sees these
    let last = CGRect(x: 0.5, y: 0.4, width: 0.1, height: 0.3)
    let same = CGRect(x: 0.53, y: 0.41, width: 0.11, height: 0.29)
    let other = CGRect(x: 0.1, y: 0.4, width: 0.1, height: 0.3)
    check(ARPick.again(last, in: [other, same]) == same, "found again: the one near where it was lost, of its size")
    check(ARPick.again(last, in: [other]) == nil, "someone else far away is not taken for it")
    let giant = CGRect(x: 0.3, y: 0.2, width: 0.6, height: 0.7)
    check(ARPick.again(last, in: [giant]) == nil, "a much bigger thing around it is not taken for it")
}

// MARK: the graphic's own position (input zoom / pan)
do {
    // the operator shrank the title to 70 %: its visible part is smaller and nearer the middle
    let shown = ARPlace.shown(lowerThird, zoomX: 0.7, zoomY: 0.7, panX: 0, panY: 0)
    check(near(shown.minX, 0.5 + (0.1 - 0.5) * 0.7) && near(shown.width, 0.21) && near(shown.minY, 0.5 + 0.3 * 0.7),
          "a zoomed title: placed by the part that is really shown", "\(shown)")
    // pan 1 moves the picture half a frame right; panY 1 moves it half a frame up (as the mixer draws it)
    let moved = ARPlace.shown(lowerThird, zoomX: 1, zoomY: 1, panX: 1, panY: 1)
    check(near(moved.minX, 0.6) && near(moved.minY, 0.3), "a panned title: placed by where it really is", "\(moved)")
}

// MARK: glide (per rendered frame, 50 a second)
do {
    let frame = 1.0 / 50
    // the target steps 25× a second (each tracker measurement); the graphic glides without stepping
    var g = ARGlide(), worstStep: CGFloat = 0, last = CGPoint.zero
    var target = CGPoint(x: 0.3, y: 0.3)
    _ = g.step(to: target, speed: .zero, dt: frame)
    last = g.step(to: target, speed: .zero, dt: frame)
    for k in 0..<100 {
        if k % 2 == 0 { target.x += k % 4 == 0 ? 0.01 : -0.01 }   // measurement wobble, ±0.01
        let p = g.step(to: target, speed: .zero, dt: frame)
        if k > 10 { worstStep = max(worstStep, abs(p.x - last.x)) }
        last = p
    }
    check(worstStep < 0.004, "a wobbling target: the graphic moves under 0.004 a frame", "\(worstStep)")
    // a still target after a jump: arrives without overshooting
    var h = ARGlide(); _ = h.step(to: CGPoint(x: 0, y: 0), speed: .zero, dt: frame)
    var maxX: CGFloat = 0, p = CGPoint.zero
    for _ in 0..<50 { p = h.step(to: CGPoint(x: 0.2, y: 0), speed: .zero, dt: frame); maxX = max(maxX, p.x) }
    check(abs(p.x - 0.2) < 0.0045 && maxX <= 0.2 + 0.002, "a jump (e.g. flipping below): slides over in about a second (to within the dead zone), no overshoot", "end \(p.x) max \(maxX)")
    // an object moving at a steady speed: the graphic keeps up (no trailing behind)
    var m = ARGlide(); var x: CGFloat = 0.2; var q = CGPoint.zero
    for _ in 0..<100 { x += 0.2 * CGFloat(frame); q = m.step(to: CGPoint(x: x, y: 0.5), speed: CGVector(dx: 0.2, dy: 0), dt: frame) }
    check(abs(q.x - x) < 0.003, "steady motion: no lag", "lag \(x - q.x)")
    // a frame drawn twice (two outputs in the same tick): no extra step
    let a = m.step(to: CGPoint(x: x, y: 0.5), speed: CGVector(dx: 0.2, dy: 0), dt: 0)
    check(a == q, "dt 0: stays put")
    // first frame: starts where the target is (no glide in from the corner)
    var n = ARGlide()
    check(n.step(to: CGPoint(x: 0.7, y: 0.2), speed: .zero, dt: frame) == CGPoint(x: 0.7, y: 0.2), "first frame: at the target")
}

// MARK: dead zone (2.9.6): a target trembling inside it doesn't move the graphic at all
do {
    let frame = 1.0 / 50
    var g = ARGlide()
    let rest = CGPoint(x: 0.4, y: 0.3)
    var first = g.step(to: rest, speed: .zero, dt: frame), moved: CGFloat = 0
    for k in 0..<200 {   // ±0.0013 tremble on both axes (0.0018, under the 0.002 dead zone), with a jittery speed estimate
        let j: CGFloat = k % 2 == 0 ? 0.0013 : -0.0013
        let p = g.step(to: CGPoint(x: rest.x + j, y: rest.y - j), speed: CGVector(dx: j * 5, dy: 0), dt: frame)
        moved = max(moved, hypot(p.x - first.x, p.y - first.y))
    }
    check(moved < 1e-9, "tremble inside the dead zone: the graphic holds perfectly still", "moved \(moved)")
    // a real move past the dead zone is followed, ending within the dead zone of the target
    var p = first
    for _ in 0..<100 { p = g.step(to: CGPoint(x: 0.5, y: 0.3), speed: .zero, dt: frame) }
    check(abs(p.x - 0.5) <= 0.0021, "a real move is followed (to within the dead zone)", "\(p.x)")
    first = p
}

// MARK: Program / Preview gate and on-air weight (2.9.6)
do {
    let cam = UUID(), other = UUID(), third = UUID()
    check(ARBus.tracks(camera: cam, program: cam, preview: other), "on Program: tracking runs")
    check(ARBus.tracks(camera: cam, program: other, preview: cam), "on Preview: tracking warms up")
    check(!ARBus.tracks(camera: cam, program: other, preview: third), "on neither: tracking is idle")
    check(!ARBus.tracks(camera: cam, program: nil, preview: nil), "nothing on the buses: idle")
    check(ARBus.weight(camera: cam, program: cam, preview: other, mix: nil) == 1, "on Program: shown fully")
    check(ARBus.weight(camera: cam, program: other, preview: cam, mix: nil) == 0, "on Preview only: not shown")
    check(ARBus.weight(camera: cam, program: other, preview: third, mix: nil) == 0, "elsewhere: not shown")
    check(near(ARBus.weight(camera: cam, program: cam, preview: other, mix: 0.25), 0.75), "mixing out: fades with its camera")
    check(near(ARBus.weight(camera: cam, program: other, preview: cam, mix: 0.25), 0.25), "mixing in: fades in with its camera")
    check(ARBus.weight(camera: cam, program: other, preview: third, mix: 0.5) == 0, "a mix between two other cameras: not shown")
}

// MARK: re-acquire after a cut / a loss, people only (2.9.6, 247)
do {
    let wide = CGRect(x: 0.30, y: 0.40, width: 0.08, height: 0.30)        // a presenter in the wide shot
    let close = CGRect(x: 0.30, y: 0.05, width: 0.45, height: 0.95)       // the close-up after the cut
    let other = CGRect(x: 0.60, y: 0.45, width: 0.07, height: 0.28)       // a second person in the wide
    let moved = wide.offsetBy(dx: 0.02, dy: 0)
    typealias D = ARReacquire.Decision
    // steady shot: a false cut (a flash) while it still tracks the same person: keep, no re-seed, no hop
    check(ARReacquire.decide(near: wide, candidates: [moved, other], cut: true, tracking: true, lostFor: nil, canFresh: true) == D.keep,
          "cut, same person still there: keep (no jitter, no hop)")
    // cut wide → close-up: nothing near and of similar size, so the biggest person, at once (bug: stuck at the old spot)
    check(ARReacquire.decide(near: wide, candidates: [close], cut: true, tracking: true, lostFor: nil, canFresh: true) == D.fresh(close),
          "cut to a close-up: fresh pick on the close-up at once")
    // cut to a graphics-only frame (no person): hide, never stay over the graphic
    check(ARReacquire.decide(near: wide, candidates: [], cut: true, tracking: true, lostFor: nil, canFresh: true) == D.hide,
          "cut to graphics only: hide")
    // lost in a steady shot: the same person nearby first (hysteresis: not the bigger one elsewhere)
    let big = CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.7)
    check(ARReacquire.decide(near: wide, candidates: [big, moved], cut: false, tracking: false, lostFor: 0.5, canFresh: true) == D.seed(moved),
          "lost: the same person near the old spot wins over a bigger one")
    // lost briefly, nothing near: wait (no hop while a person is only hidden for a moment)
    check(ARReacquire.decide(near: wide, candidates: [big], cut: false, tracking: false, lostFor: 0.1, canFresh: true) == D.wait,
          "lost briefly, nothing near: wait")
    // lost past the short timeout (bug: hidden 17–26 s): the biggest person
    check(ARReacquire.decide(near: wide, candidates: [CGRect(x: 0.05, y: 0.1, width: 0.04, height: 0.1), big], cut: false, tracking: false, lostFor: ARReacquire.freshAfter, canFresh: true) == D.fresh(big),
          "lost past the timeout: fresh pick of the biggest person")
    // an operator-chosen subject (not a person): as before, only near the old spot, never a fresh jump
    check(ARReacquire.decide(near: wide, candidates: [big], cut: true, tracking: true, lostFor: 5, canFresh: false) == D.wait,
          "other subject: no fresh pick after a cut")
    check(ARReacquire.decide(near: wide, candidates: [moved], cut: false, tracking: false, lostFor: 5, canFresh: false) == D.seed(moved),
          "other subject: found again near the old spot")
    check(ARPick.biggest([wide, big, other]) == big && ARPick.biggest([]) == nil, "biggest: by area, nil when none")
}

// MARK: scene cut in the proxy (2.9.6, 247)
do {
    let w = 64, h = 36, row = w * 4
    func frame(_ f: (Int, Int) -> UInt8) -> [Float] {
        var px = [UInt8](repeating: 255, count: row * h)
        for y in 0..<h { for x in 0..<w { let v = f(x, y); px[y * row + x * 4] = v; px[y * row + x * 4 + 1] = v; px[y * row + x * 4 + 2] = v } }
        return px.withUnsafeBytes { ARScene.signature($0.baseAddress!, width: w, height: h, rowBytes: row) }
    }
    let studio = frame { x, y in UInt8((x * 3 + y * 2) % 200) }
    let person = frame { x, y in (x >= 20 && x < 28 && y >= 8) ? 30 : UInt8((x * 3 + y * 2) % 200) }   // someone stepping in
    let moved = frame { x, y in UInt8(((x + 2) * 3 + y * 2) % 200) }                                     // a small pan
    let closeUp = frame { x, _ in x < 32 ? 220 : 40 }
    check(ARScene.signature(UnsafeRawPointer(bitPattern: 1)!, width: 0, height: 0, rowBytes: 0).count == ARScene.cols * ARScene.rows,
          "signature: fixed grid size, empty picture safe")
    check(!ARScene.isCut(studio, studio), "same picture: no cut")
    check(!ARScene.isCut(studio, person), "a person moving in the shot: no cut", "\(ARScene.change(studio, person))")
    check(!ARScene.isCut(studio, moved), "a small pan: no cut", "\(ARScene.change(studio, moved))")
    check(ARScene.isCut(studio, closeUp), "a different shot: cut", "\(ARScene.change(studio, closeUp))")
}

// MARK: close-up → wide and dissolves (2.9.6, 249)
do {
    typealias D = ARReacquire.Decision
    let closeUp = CGRect(x: 0.25, y: 0.05, width: 0.5, height: 0.95)
    let left = CGRect(x: 0.02, y: 0.14, width: 0.46, height: 0.83)     // "near" by the old rule (centre within reach, area ×2)
    let right = CGRect(x: 0.60, y: 0.15, width: 0.30, height: 0.85)
    check(ARPick.again(closeUp, in: [left]) == left, "(the old near rule did call the wide's person the same)")
    let d = ARReacquire.decide(near: closeUp, candidates: [right, left], cut: true, tracking: true, lostFor: nil, canFresh: true)
    check(d == D.fresh(left), "cut close-up → wide: a fresh pick at once (no 2 s glide)", "\(d)")
    check(ARReacquire.overlap(closeUp, closeUp) == 1 && ARReacquire.overlap(left, right) == 0, "overlap: same box 1, apart 0")
}
do {
    // a steady shot with small noise, then a 0.6 s dissolve into another picture, then still again
    let a: [Float] = (0..<48).map { Float($0 % 7) / 10 }, b: [Float] = (0..<48).map { Float(($0 + 3) % 7) / 10 }
    func mix(_ t: Float) -> [Float] { zip(a, b).map { $0 * (1 - t) + $1 * t } }
    var w = ARSceneWatch(), events: [(Double, ARSceneWatch.Event)] = [], t = 0.0
    for k in 0..<50 { let n: Float = k % 2 == 0 ? 0.003 : -0.003; let e = w.step(a.map { $0 + n }, at: t); if e != .none { events.append((t, e)) }; t += 0.04 }
    check(events.isEmpty, "steady shot with noise: no event", "\(events)")
    let start = t
    for k in 1...15 { let e = w.step(mix(Float(k) / 15), at: t); if e != .none { events.append((t, e)) }; t += 0.04 }   // 0.6 s
    let end = t
    for _ in 0..<20 { let e = w.step(b, at: t); if e != .none { events.append((t, e)) }; t += 0.04 }
    check(!events.contains { $0.1 == .cut }, "dissolve: never taken for a cut (no jump mid-dissolve)", "\(events)")
    check(events.first.map { $0.1 == .transition && $0.0 > start && $0.0 < end } ?? false, "dissolve: noticed while it runs", "\(events)")
    let settled = events.first { $0.1 == .settled }?.0
    check(settled.map { $0 >= end && $0 < end + 0.25 } ?? false, "dissolve: re-pick right after it ends (< 0.25 s)", "\(String(describing: settled)) end \(end)")
    var c = ARSceneWatch(); var ce: [ARSceneWatch.Event] = []; t = 0
    for _ in 0..<15 { ce.append(c.step(a, at: t)); t += 0.04 }
    for _ in 0..<15 { ce.append(c.step(b, at: t)); t += 0.04 }
    check(ce.filter { $0 != .none } == [.cut], "a hard cut: exactly one cut event", "\(ce.filter { $0 != .none })")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
