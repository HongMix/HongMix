import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
let MB = 1_000_000.0

// verdict: judged on the slowest moment, not the average (a dip is what drops frames)
check(DiskSpeed.verdict(worst: 400 * MB, needed: 30 * MB, rotational: false) == .safe, "SSD 400 MB/s for 30 MB/s: safe")
check(DiskSpeed.verdict(worst: 45 * MB, needed: 30 * MB, rotational: false) == .tight, "1.5× margin: tight")
check(DiskSpeed.verdict(worst: 32 * MB, needed: 30 * MB, rotational: false) == .unsafe, "barely above: unsafe (no room for a dip)")
check(DiskSpeed.verdict(worst: 70 * MB, needed: 30 * MB, rotational: false) == .safe, "SSD needs 2×")
check(DiskSpeed.verdict(worst: 70 * MB, needed: 30 * MB, rotational: true) == .tight, "HDD needs 3× (slower as it fills)")
check(DiskSpeed.verdict(worst: 100 * MB, needed: 30 * MB, rotational: true) == .safe, "HDD with 3× margin: safe")
check(DiskSpeed.verdict(worst: 100 * MB, needed: 0, rotational: false) == .safe, "nothing to record: safe")

// a real short write in a temp folder: measures something, leaves nothing behind
let dir = NSTemporaryDirectory() + "hm-diskspeed-\(getpid())"
try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
if let r = DiskSpeed.measure(folder: dir, seconds: 1, maxBytes: 300_000_000) {
    check(r.average > 1 * MB && r.worst > 0 && r.worst <= r.average * 1.5, "measured \(Int(r.average / MB)) MB/s, worst \(Int(r.worst / MB))")
    check(!r.volumeName.isEmpty, "volume name")
    print("  temp disk: \(Int(r.average / MB)) MB/s avg, \(Int(r.worst / MB)) worst, \(r.medium ?? "?") over \(r.interconnect ?? "?"), \(r.fileSystem)")
} else { check(false, "measure returned nil") }
check(((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? ["x"]).isEmpty, "test file removed")
var polls = 0
let t0 = Date()
check(DiskSpeed.measure(folder: dir, seconds: 5, maxBytes: 300_000_000, stop: { polls += 1; return polls > 3 }) == nil
      && Date().timeIntervalSince(t0) < 2, "stop (a recording started) ends the test at once")
check(((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? ["x"]).isEmpty, "test file removed after stop")
check(DiskSpeed.measure(folder: dir + "/does-not-exist", seconds: 1, maxBytes: 1_000_000) == nil, "missing folder: nil, not a crash")
try? FileManager.default.removeItem(atPath: dir)

if failures == 0 { print("diskspeed: all checks passed") } else { print("diskspeed: \(failures) failed"); exit(1) }
