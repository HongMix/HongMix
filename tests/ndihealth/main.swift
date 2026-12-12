import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
var s = NDIStats()
check(s.health == .bad, "no receiver → red")
s.active = true; s.connections = 1; s.fpsNum = 60000; s.fpsDen = 1001; s.width = 1920; s.height = 1080
check(s.health == .bad, "connected but no frame yet → red")
s.frameAgeMs = 10
check(s.health == .ok, "fresh frame → green")
s.frameAgeMs = 40
check(s.health == .warning, "59.94: 40 ms > 2 frames → yellow")
s.frameAgeMs = 10; s.dropAgeMs = 9_000
check(s.health == .warning, "drop 9 s ago → yellow")
s.dropAgeMs = 11_000
check(s.health == .ok, "drop 11 s ago → green")
s.frameAgeMs = 1500
check(s.health == .warning, "no frame for 1.5 s while connected → yellow (still screen)")
s.frameAgeMs = 10; s.connections = 0
check(s.health == .bad, "no connection → red")
check(s.formatText == "1920×1080 59.94", "format text \(s.formatText)")
s.fpsNum = 50; s.fpsDen = 1
check(s.formatText == "1920×1080 50", "integer fps text")
if failures == 0 { print("ndihealth: all checks passed") } else { print("ndihealth: \(failures) failed"); exit(1) }
