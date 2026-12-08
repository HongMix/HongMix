// The client against tests/videohub/fake_hub.py (bash tests/videohub/run.sh starts it).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
let port = UInt16(CommandLine.arguments[1])!
let c = VideohubClient()
var last = (VideohubState(), VideohubClient.Status.off)
c.onChange = { last = ($0, $1) }
func wait(_ secs: Double, until ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(secs)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    return ok()
}
c.connect(host: "127.0.0.1", port: port)
check(wait(5) { last.1 == .connected }, "connects and reads the prelude (\(last.1))")
check(last.0.inputLabels.count == 40 && last.0.outputLabels.count == 40 && last.0.model == "Fake Videohub 40x40", "40×40 hub")
c.route(output: 4, input: 7)
check(wait(3) { last.0.routing[4] == 7 }, "route OUT 5 ← CAM 8 confirmed by the hub")
c.route(output: 2, input: 9)
check(!wait(1) { last.0.routing[2] == 9 } && last.0.routing[2] == 2, "locked output stays")
check(last.0.locks[2] == .lockedByOther, "lock shown")
c.rename(input: true, 0, "Presenter")
check(wait(3) { last.0.inputLabels[0] == "Presenter" }, "input renamed, confirmed by the hub")
c.rename(input: false, 39, "Talent")
check(wait(3) { last.0.outputLabels[39] == "Talent" }, "output renamed")
c.disconnect()
check(wait(2) { last.1 == .off }, "disconnect")
print(failures == 0 ? "videohub client: all checks passed" : "videohub client: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
