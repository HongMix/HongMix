import CoreGraphics
import Foundation
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }

// sound
let cam = UUID(), other = UUID()
check(ReplayCamSound("") == .own && ReplayCamSound("garbage") == .own && ReplayCamSound("bus:9") == .own, "unknown text = own sound")
for s in [ReplayCamSound.own, .none, .bus(0), .bus(7), .input(other)] { check(ReplayCamSound(s.text) == s, "round trip \(s)") }
check(ReplayCamSound.own.feed(camera: cam) { _ in true } == cam, "own follows the camera")
check(ReplayCamSound.own.feed(camera: other) { _ in true } == other, "own follows a changed source")
check(ReplayCamSound.input(other).feed(camera: cam) { _ in true } == other, "chosen input")
check(ReplayCamSound.input(other).feed(camera: cam) { _ in false } == cam, "deleted input → own")
check(ReplayCamSound.none.feed(camera: cam) { _ in true } == nil, "none")
check(ReplayCamSound.bus(3).feed(camera: nil) { _ in true } == nil, "no source, no sound")
for b in 0..<8 { check(ReplayCamSound.bus(of: ReplayCamSound.busFeed(b)) == b, "bus \(b)") }
for _ in 0..<10_000 { check(ReplayCamSound.bus(of: UUID()) == nil, "an input is never a bus") }

// typed times
check(ReplayTrim.parse("02:05:21:08", rate: 60) == .clock(2, 5, 21, 8), "clock")
check(ReplayTrim.parse(" 23:59:59 ", rate: 60) == .clock(23, 59, 59, 0), "clock without frames")
check(ReplayTrim.parse("+2", rate: 60) == .shift(2) && ReplayTrim.parse("-1.5", rate: 60) == .shift(-1.5) && ReplayTrim.parse("−1", rate: 60) == .shift(-1), "shift")
for t in ["", "+", "24:00:00:00", "02:60:00:00", "02:05:21:60", "2", "a:b:c", "02:05", "+nan", "+inf", "02::05:01"] { check(ReplayTrim.parse(t, rate: 60) == nil, "refused: \(t)") }
for fps in [60000.0 / 1001, 60, 50, 30000.0 / 1001, 25] {
    let rate = Int(fps.rounded())
    var off: Int64 = 0
    for f in stride(from: Int64(1000), to: 400_000, by: 7919) {
        // what the window writes for frame f, typed back in
        let w = { (x: Int64) -> Double? in 1_700_000_000.0 + Double(x) / fps }
        let t = w(f)!, frac = t - t.rounded(.down)
        let typed = t.rounded(.down) + Double(min(rate - 1, Int(frac * Double(rate)))) / Double(rate)
        let g = ReplayTrim.frame(at: typed, from: 0, to: 500_000, wall: w)
        off = max(off, abs((g ?? -99) - f))
    }
    check(off <= 1, "\(fps): typed time is within a frame (\(off))")
}
check(ReplayTrim.frame(at: 5, from: 100, to: 200, wall: { Double($0) }) == nil, "before the recording")
check(ReplayTrim.frame(at: 500, from: 100, to: 200, wall: { Double($0) }) == nil, "after the recording")
check(ReplayTrim.check(10, 10, first: 0, head: 100) == .order && ReplayTrim.check(20, 10, first: 0, head: 100) == .order, "order")
check(ReplayTrim.check(5, 50, first: 10, head: 100) == .notRecorded && ReplayTrim.check(20, 101, first: 10, head: 100) == .notRecorded
      && ReplayTrim.check(1, 2, first: -1, head: -1) == .notRecorded && ReplayTrim.check(10, 100, first: 10, head: 100) == nil, "range")

// window sizes
for used in 0...4 {
    for w in stride(from: CGFloat(1176), through: 3800, by: 8) {
        for h in stride(from: CGFloat(200), through: 900, by: 25) {
            let l = ReplayLowerLayout.make(width: w, height: h, used: used)
            let total = l.sideBySide ? l.sources + ReplayLowerLayout.divider + l.clips : max(l.sources, l.clips)
            check(total <= w + 1, "\(used) cams \(w)×\(h): fits (\(total))")
            check(l.clips >= ReplayLowerLayout.clipsMin - 1, "\(used) cams \(w)×\(h): list \(l.clips)")
            check(l.card >= 150, "\(used) cams \(w)×\(h): card \(l.card)")
            check(l.stackedMenus || l.card >= ReplayLowerLayout.menusBeside, "\(used) cams \(w)×\(h): menus fit")
        }
    }
}
print(ReplayLowerLayout.make(width: 1976, height: 470, used: 2), ReplayLowerLayout.make(width: 1336, height: 300, used: 4), separator: "\n")

// maximum size and stopping (D4, D12)
check(ReplayRoom.bytes(gb: 2) == 2_000_000_000 && ReplayRoom.bytes(gb: 0) == 0 && ReplayRoom.bytes(gb: -5) == 0, "GB")
for g in [1e10, 1e300, .infinity, .nan] { check(ReplayRoom.bytes(gb: g) >= 0, "\(g) GB does not stop the app") }
func full(_ auto: Bool, _ delay: Bool, _ used: Int64, _ most: Int64, _ free: Int64) -> ReplayRoom.Full? {
    ReplayRoom.full(autoDelete: auto, delay: delay, used: used, maximum: most, free: free, keep: 30)
}
check(full(false, false, 100, 100, 500) == .maximum, "auto-delete off: stops at the maximum")
check(full(false, false, 99, 100, 500) == nil, "below it")
check(full(false, false, 50, 100, 30) == .reserve, "auto-delete off with a maximum: the reserve comes first")
check(full(false, false, 50, 0, 30) == .reserve && full(false, false, 50, 0, 31) == nil, "no maximum")
check(full(true, false, 200, 100, 1) == nil && full(false, true, 200, 100, 1) == nil, "auto-delete, or a Delay: goes on")

// clips (D9, O18)
check(ReplayDeck.isGone(out: 100, first: 100) && ReplayDeck.isGone(out: 100, first: 500) && ReplayDeck.isGone(out: 100, first: -1), "footage deleted")
check(!ReplayDeck.isGone(out: 100, first: 99), "a part is left")
let pause: (from: Int64, to: Int64) = (1000, 5000)
check([999, 1000, 4999, 5000].map { ReplayDeck.afterGap($0, pause) } == [999, 5000, 5000, 5000] && ReplayDeck.afterGap(7, nil) == 7, "IN in a recording pause")

// footage of another rate than the program (D6): pictures shown in 10 s
for (footage, program) in [(30000.0 / 1001, 60000.0 / 1001), (60000.0 / 1001, 30000.0 / 1001), (25, 60), (60000.0 / 1001, 25), (50, 50)] as [(Double, Double)] {
    var p = ReplayPace(), n = 0, most = 0
    for _ in 0..<Int(program * 10) { let k = p.steps(1, footage: footage, program: program); n += k; most = max(most, k) }
    check(abs(Double(n) - footage * 10) <= 2, "\(footage) in \(program): \(n) frames")
    check(Double(most) < footage / program + 1, "\(footage) in \(program): even steps")
}
var pace = ReplayPace()
check(pace.steps(3, footage: 59.94, program: 60000.0 / 1001) == 3, "the same rate: a late tick is made up as before")

// back to the camera after a clip (D7)
let deck = UUID(), one = UUID(), two = UUID()
func back(_ seen: [UUID?], from: UUID? = one) -> UUID? {
    var r = ReplayReturn(); r.take(deck: deck, from: from)
    for s in seen { r.programIs(s) }
    return r.target
}
check(back([one, deck]) == one, "clip on air to its end: back to the camera")
check(back([one, one, one, deck, deck]) == one, "during a mix Program is still the camera")
check(back([one, deck, two, deck]) == nil, "left the deck and came back by hand: no return")
check(back([one, deck, one, deck]) == nil, "also when it was the same camera")
check(back([one, two]) == nil, "another camera before the clip came: no return")
check(back([nil, deck], from: nil) == nil, "nothing was on Program")

// another CAM on a deck that plays recorded pictures (O17)
check(!ReplayDeck.hasPicture(first: -1, at: 500, soon: 60), "a camera that never recorded: refused")
check(!ReplayDeck.hasPicture(first: 5000, at: 500, soon: 60), "a camera that recorded only later: refused")
check(ReplayDeck.hasPicture(first: 500, at: 500.7, soon: 0) && ReplayDeck.hasPicture(first: 0, at: 500, soon: 0), "one that has a picture: taken")
check(ReplayDeck.hasPicture(first: 505, at: 500, soon: 60) && !ReplayDeck.hasPicture(first: 505, at: 500, soon: 0), "a few frames later: only while it plays")
check(ReplayDeck.wait(runs: true, delay: false, pos: 900, first: 0, rate: 60) == 60 && ReplayDeck.wait(runs: true, delay: true, pos: 0, first: 0, rate: 60) == 60, "a running deck or Delay waits a second")
check(ReplayDeck.wait(runs: false, delay: false, pos: 300, first: 300, rate: 60) == 12 && ReplayDeck.wait(runs: false, delay: false, pos: 301, first: 300, rate: 60) == 0, "standing: a few frames, only at the oldest footage")
check(ReplayDeck.wait(runs: false, delay: true, pos: 300, first: 300, rate: 60) == 0, "a held Delay does not wait")
check(ReplayDeck.ended(last: 400, at: 500, rate: 60) && !ReplayDeck.ended(last: 450, at: 500, rate: 60) && !ReplayDeck.ended(last: -1, at: 500, rate: 60), "its recording ended before this place")

// export shapes (D13)
for (pw, ph) in [(1920.0, 1080.0), (1080.0, 1920.0), (1080.0, 1080.0), (1280.0, 720.0)] {
    for (shape, name) in [(9.0 / 16, "9:16"), (1.0, "1:1")] {
        for x in [0.0, 0.5, 1.0] {
            let c = ReplayDeck.crop(width: pw, height: ph, aspect: shape, at: x)
            check(abs(c.width / c.height - shape) < 1e-6, "\(pw)×\(ph) \(name): not squeezed")
            check(c.minX >= -1e-6 && c.minY >= -1e-6 && c.maxX <= pw + 1e-6 && c.maxY <= ph + 1e-6, "\(pw)×\(ph) \(name): inside the picture")
        }
    }
}
check(ReplayDeck.crop(width: 1920, height: 1080, aspect: 1, at: 0.5) == CGRect(x: 420, y: 0, width: 1080, height: 1080), "horizontal programs as before")

print(bad == 0 ? "replayrules: all checks passed" : "replayrules: \(bad) FAILED")
exit(bad == 0 ? 0 : 1)
