// The client against tests/hyperdeck/fake_deck.py (bash tests/hyperdeck/run.sh starts it).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
let port = UInt16(CommandLine.arguments[1])!
let c = HyperDeckClient()
var last = (HyperDeckState(), HyperDeckClient.Status.off)
c.onChange = { last = ($0, $1) }
func wait(_ secs: Double, until ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(secs)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    return ok()
}
c.connect(host: "127.0.0.1", port: port)
check(wait(5) { last.1 == .connected && last.0.clips.count == 3 }, "connects, reads the clip list (\(last.1), \(last.0.clips.count))")
check(last.0.model == "Fake HyperDeck" && last.0.status == "stopped", "model and transport")
c.send(HyperDeckLogic.goto(clip: 2))
check(wait(3) { last.0.clipID == 2 }, "cue clip 2")
c.send(HyperDeckLogic.play)
check(wait(3) { last.0.status == "play" }, "plays (notification)")
c.send(HyperDeckLogic.stop)
check(wait(3) { last.0.status == "stopped" }, "stops")
c.send(HyperDeckLogic.goto(clip: 9))
check(wait(3) { last.0.lastError == "out of range" }, "an error reply is kept")
c.disconnect()
check(wait(2) { last.1 == .off }, "disconnect")
print(failures == 0 ? "hyperdeck client: all checks passed" : "hyperdeck client: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
