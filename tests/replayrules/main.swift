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
print(bad == 0 ? "replayrules: all checks passed" : "replayrules: \(bad) FAILED")
exit(bad == 0 ? 0 : 1)
