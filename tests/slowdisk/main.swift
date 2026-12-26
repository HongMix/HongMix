import Foundation
// stand-ins for the app's
enum AppLog { static func warn(_ s: String) {} }
func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { s }
var passes = 0, failures = 0
func check(_ ok: Bool, _ msg: String) { if ok { passes += 1 } else { failures += 1; print("FAIL: \(msg)") } }
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

check(SlowDisk.run(key: "a", timeout: 2) { 7 } == 7, "a disk that answers")
var told: [String] = []
func slow(_ who: String, all: Bool) -> Int? {
    SlowDisk.run(key: "b", timeout: 0.05, all: all, late: { (v: Int) in told.append("\(who)\(v)") }) { usleep(400_000); return 1 }
}
check(slow("Record", all: true) == nil && slow("Record2", all: true) == nil && slow("other", all: false) == nil, "no answer yet")
check(told.isEmpty, "nobody is told before the disk answers")
spin(0.8)
check(told == ["Record1", "Record21"], "both recorders are told, in order, once: \(told)")
check(SlowDisk.run(key: "b", timeout: 2) { 3 } == 3, "the key is free again")

SlowDisk.testDelayMs = 300
var made = 0
let dir = NSTemporaryDirectory() + "hongmix-slowdisk-\(UUID().uuidString)"
check(SlowDisk.makeFolder(dir, timeout: 0.05, late: { made += 1 }) == nil && SlowDisk.makeFolder(dir, timeout: 0.05, late: { made += 1 }) == nil, "the folder's disk is slow")
spin(0.7)
check(made == 2 && FileManager.default.fileExists(atPath: dir), "made, both told (\(made))")
SlowDisk.testDelayMs = 0
try? FileManager.default.removeItem(atPath: dir)

let t = Date()
var l = LateStart()
let a = l.ask(t)
check(l.take(a, t.addingTimeInterval(5)) && !l.take(a, t.addingTimeInterval(5)), "in time: starts, once")
let b = l.ask(t); l.cancel()
check(!l.take(b, t.addingTimeInterval(5)), "stopped meanwhile")
let c = l.ask(t), d = l.ask(t.addingTimeInterval(14))
check(!l.take(c, t.addingTimeInterval(16)) && l.take(d, t.addingTimeInterval(16)), "pressed again at 14 s: that one counts, with its own 15 s")
let e = l.ask(t)
check(!l.take(e, t.addingTimeInterval(15.1)), "too late")
check(!l.waits, "nothing waits any more")

print("slowdisk: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
