import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL: \(what)") } }

let rates = [(30, 1), (30000, 1001), (25, 1), (50, 1), (60000, 1001), (24000, 1001)]

// every frame's first sample, and back
for (num, den) in rates {
    var prev: Int64 = -1
    for n in Int64(0)..<Int64(5000) {
        let a = TestSignalLogic.firstSample(ofFrame: n, num: num, den: den)
        check(a > prev, "first samples increase \(num)/\(den) n=\(n)")
        check(TestSignalLogic.frameOf(sample: a, num: num, den: den) == n, "sample \(a) is in frame \(n) at \(num)/\(den)")
        if a > 0 { check(TestSignalLogic.frameOf(sample: a - 1, num: num, den: den) == n - 1, "sample before frame \(n) is in frame \(n - 1)") }
        prev = a
    }
    // a day of samples: no overflow, still exact
    let day = Int64(48_000) * 86_400
    let f = TestSignalLogic.frameOf(sample: day, num: num, den: den)
    check(TestSignalLogic.firstSample(ofFrame: f, num: num, den: den) <= day && TestSignalLogic.firstSample(ofFrame: f + 1, num: num, den: den) > day, "a day in at \(num)/\(den)")
}

// flash mode: flash and beep on the same frame, once a second, alternating L / R
var s = TestSignalSettings(); s.sync = .flash
for (num, den) in rates {
    let fps = TestSignalLogic.wholeFPS(num: num, den: den)
    var flashes = 0
    for n in Int64(0)..<fps * 10 {
        let f = TestSignalLogic.frame(n, s, num: num, den: den)
        check(f.flash == (n % fps == 0), "flash once a second \(num)/\(den) n=\(n)")
        check((f.left || f.right) == f.flash, "beep on the flash frame only \(num)/\(den) n=\(n)")
        if f.flash { check(f.left == ((n / fps) % 2 == 0) && f.right == ((n / fps) % 2 == 1), "alternate sides n=\(n)") }
        if f.flash { flashes += 1 }
    }
    check(flashes == 10, "10 flashes in 10 s at \(num)/\(den)")
}
for (side, l, r) in [(TestSignalSettings.FlashSides.both, true, true), (.left, true, false), (.right, false, true)] {
    s.flashSides = side
    let f = TestSignalLogic.frame(30, s, num: 30, den: 1)
    check(f.left == l && f.right == r, "flash sides \(side)")
}
// sweep (+ flash): the bar's ends are the beep frames, L at the left end, R at the right end
var w = TestSignalSettings()
for (num, den) in rates {
    for secs in [1.0, 2.0, 4.0] {
        w.sweepSeconds = secs
        let half = TestSignalLogic.halfSweep(w, num: num, den: den)
        check(half == Int64((secs * Double(TestSignalLogic.wholeFPS(num: num, den: den)) / 2).rounded()), "half sweep \(secs) s at \(num)/\(den)")
        var lastPos = -1.0
        for n in Int64(0)...(4 * half) {
            let f = TestSignalLogic.frame(n, w, num: num, den: den)
            let k = n % (2 * half)
            check(f.left == (k == 0) && f.right == (k == half), "sweep beeps only at the ends \(num)/\(den) \(secs) n=\(n)")
            check(f.flash == (f.left || f.right), "sweep+flash: flash with the beep n=\(n)")
            check(f.sweep == (k <= half ? Double(k) / Double(half) : Double(2 * half - k) / Double(half)), "bar position n=\(n)")
            if k == 0 { check(f.sweep == 0, "left end at 0") }
            if k == half { check(f.sweep == 1, "right end at 1") }
            if k > 0 && k <= half { check(f.sweep! > lastPos, "bar moves right") }
            lastPos = f.sweep!
        }
    }
}
w.sync = .sweep
check(!TestSignalLogic.frame(0, w, num: 30, den: 1).flash && TestSignalLogic.frame(0, w, num: 30, den: 1).left, "sweep only: beep, no flash")
// sample-accurate: a beep's first sample is its frame's first sample, its last the frame's last
do {
    let (num, den) = (30000, 1001)
    var t = TestSignalSettings(); t.sync = .flash; t.flashSides = .both
    for n in [Int64(0), 30, 60, 300, 3000] {
        let a = TestSignalLogic.firstSample(ofFrame: n, num: num, den: den)
        let b = TestSignalLogic.firstSample(ofFrame: n + 1, num: num, den: den)
        check(TestSignalLogic.frame(TestSignalLogic.frameOf(sample: a, num: num, den: den), t, num: num, den: den).left, "beep starts at the flash frame's first sample (n=\(n))")
        check(a == 0 || !TestSignalLogic.frame(TestSignalLogic.frameOf(sample: a - 1, num: num, den: den), t, num: num, den: den).left, "silent the sample before (n=\(n))")
        check(!TestSignalLogic.frame(TestSignalLogic.frameOf(sample: b, num: num, den: den), t, num: num, den: den).left, "silent after the frame (n=\(n))")
        check(b - a >= 1601 && b - a <= 1602, "one 29.97 frame is 1601–1602 samples (got \(b - a))")
    }
}
// channel switches, tone, off
var t = TestSignalSettings(); t.sync = .flash; t.flashSides = .both
t.rightOn = false
check(TestSignalLogic.frame(0, t, num: 30, den: 1).left && !TestSignalLogic.frame(0, t, num: 30, den: 1).right, "right switched off")
t.rightOn = true; t.audio = .tone
check(TestSignalLogic.frame(7, t, num: 30, den: 1).left && TestSignalLogic.frame(7, t, num: 30, den: 1).right, "tone: both all the time")
t.audio = .off
check(!TestSignalLogic.frame(0, t, num: 30, den: 1).left, "audio off")
t.sync = .none; t.audio = .beep
check(!TestSignalLogic.frame(0, t, num: 30, den: 1).flash && !TestSignalLogic.frame(0, t, num: 30, den: 1).left, "no sync events")

// countdown
var c = TestSignalSettings(); c.countdown = true; c.seconds = 2
check(TestSignalLogic.frame(0, c, num: 30, den: 1).remaining == 60, "countdown starts at 60 frames")
check(TestSignalLogic.frame(59, c, num: 30, den: 1).remaining == 1, "last frame shows 1")
c.end = .loop
check(TestSignalLogic.frame(60, c, num: 30, den: 1).remaining == 60 && TestSignalLogic.frame(60, c, num: 30, den: 1).ended, "loop starts again")
check(TestSignalLogic.frame(60, c, num: 30, den: 1).left, "loop: the sweep starts again at the left end")
c.end = .hold
let h = TestSignalLogic.frame(500, c, num: 30, den: 1)
check(h.remaining == 0 && h.ended && !h.flash && !h.left, "hold: 0, quiet")
c.end = .black
check(TestSignalLogic.frame(61, c, num: 30, den: 1).black, "black at the end")
c.end = .cut
check(TestSignalLogic.frame(60, c, num: 30, den: 1).ended && !TestSignalLogic.frame(59, c, num: 30, den: 1).ended, "cut: ended exactly at the end")
check(TestSignalLogic.totalFrames(c, num: 30000, den: 1001) == 60, "2 s at 29.97 = 60 frames")

// countdown at every canvas rate: frame-exact length and each frame one less
for (num, den) in rates {
    var cd = TestSignalSettings(); cd.countdown = true; cd.seconds = 10
    let total = TestSignalLogic.totalFrames(cd, num: num, den: den)
    check(total == Int64((10 * Double(num) / Double(den)).rounded()), "10 s countdown length at \(num)/\(den)")
    for n in Int64(0)..<total { check(TestSignalLogic.frame(n, cd, num: num, den: den).remaining == total - n, "one frame less each frame") }
}
check(TestSignalLogic.short(61 * 30 + 5, num: 30, den: 1) == "01:01:05", "mm:ss:ff")
check(TestSignalLogic.elapsed(60000, num: 60000, den: 1001) == "00:16:41.000", "elapsed is real time at 59.94")
check(TestSignalLogic.hz(1000) == "1 kHz" && TestSignalLogic.hz(440) == "440 Hz", "Hz text")
// timecode
check(TestSignalLogic.timecode(0, num: 30, den: 1) == "00:00:00:00", "tc 0")
check(TestSignalLogic.timecode(30 * 3661 + 29, num: 30, den: 1) == "01:01:01:29", "tc 1h1m1s29f")
check(abs(TestSignalLogic.gain(dB: -20) - 0.1) < 1e-6, "-20 dBFS = 0.1")
check(TestSignalLogic.gain(dB: 6) == 1, "never above 0 dBFS")

// saved settings: round trip, unknown values keep defaults, unknown keys ignored
do {
    var t = TestSignalSettings(); t.pattern = .grayscale; t.leftHz = 440; t.sync = .flash; t.end = .cut; t.cutTo = "X"
    t.tcFormat = .clock; t.textPlace = .bottomRight; t.text = "CAM 3"; t.sweepSeconds = 4
    let back = try JSONDecoder().decode(TestSignalSettings.self, from: JSONEncoder().encode(t))
    check(back == t, "round trip")
    let odd = #"{"pattern":"zoneplate","leftHz":800,"future":1,"end":"fade"}"#.data(using: .utf8)!
    let o = try JSONDecoder().decode(TestSignalSettings.self, from: odd)
    check(o.pattern == .bars75 && o.leftHz == 800 && o.end == .loop, "unknown values keep defaults")
    let empty = try JSONDecoder().decode(TestSignalSettings.self, from: "{}".data(using: .utf8)!)
    check(empty == TestSignalSettings(), "empty = defaults")
} catch { check(false, "decode threw \(error)") }

print(failed == 0 ? "OK testsignal" : "FAILED \(failed)")
exit(failed == 0 ? 0 : 1)
