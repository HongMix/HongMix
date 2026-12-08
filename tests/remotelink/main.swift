// Standalone check of the Hongmix2Hongmix link logic (bash tests/remotelink/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// Via a MediaMTX bridge: both sides call the bridge on one port; the stream ID picks the signal
var a = RemoteLink()
a.mode = .bridge; a.host = "bridge.example.com"; a.port = 8890
a.ourName = "studioA"; a.theirName = "studioB"
check(a.send == SRTEndpoint(mode: "caller", host: "bridge.example.com", port: 8890, streamID: "publish:studioA"), "bridge send (\(a.send))")
check(a.receive == SRTEndpoint(mode: "caller", host: "bridge.example.com", port: 8890, streamID: "read:studioB"), "bridge receive (\(a.receive))")
check(a.problem == nil, "valid bridge link (\(a.problem ?? ""))")

// The other studio is the mirror image: what A publishes, B reads
var b = a; b.ourName = "studioB"; b.theirName = "studioA"
check(b.receive.streamID == "read:" + a.ourName && b.send.streamID == "publish:" + a.theirName, "mirror image")

// Other bridges (e.g. one with a matrix): the stream IDs are typed in as they are
var c = a; c.bridge = .custom; c.customSendID = "cam1"; c.customReceiveID = "out1*forward"
check(c.send.streamID == "cam1" && c.receive.streamID == "out1*forward", "custom stream IDs (\(c.send), \(c.receive))")

// Direct: the studio with open ports listens on P (in) and P+1 (out); the other one calls those
var l = RemoteLink(); l.mode = .listen; l.port = 9000
check(l.receive == SRTEndpoint(mode: "listener", host: "", port: 9000, streamID: ""), "listen: input on P (\(l.receive))")
check(l.send == SRTEndpoint(mode: "listener", host: "", port: 9001, streamID: ""), "listen: output on P+1 (\(l.send))")
check(l.problem == nil, "listener needs no host (\(l.problem ?? ""))")
var k = RemoteLink(); k.mode = .call; k.host = "studio.example.com"; k.port = 9000
check(k.send == SRTEndpoint(mode: "caller", host: "studio.example.com", port: 9000, streamID: ""), "call: send to their input on P (\(k.send))")
check(k.receive == SRTEndpoint(mode: "caller", host: "studio.example.com", port: 9001, streamID: ""), "call: fetch their output on P+1 (\(k.receive))")

// The input URL: the same form as the input editor's SRT fields (stream ID and passphrase percent-encoded)
var u = a; u.passphrase = "geheim wachtwoord"
check(u.inputURL == "srt://bridge.example.com:8890?mode=caller&latency=300000&passphrase=geheim%20wachtwoord&streamid=read%3AstudioB", "input URL (\(u.inputURL))")
check(l.inputURL == "srt://0.0.0.0:9000?mode=listener&latency=300000", "listener input URL (\(l.inputURL))")

// Mistakes the operator gets told about instead of a silent "no signal"
var bad = k; bad.host = " "
check(bad.problem != nil, "caller without host")
bad = l; bad.port = 65535
check(bad.problem != nil, "port + 1 must still be a port")
bad = k; bad.passphrase = "short"
check(bad.problem != nil, "SRT passphrase is 10–79 characters")
bad = k; bad.passphrase = "longenough1"
check(bad.problem == nil, "10+ character passphrase is fine (\(bad.problem ?? ""))")
bad = k; bad.latencyMs = 5
check(bad.problem != nil, "latency below 20 ms")
bad = a; bad.theirName = "studioA"
check(bad.problem != nil, "own and remote name must differ on a bridge")
bad = a; bad.ourName = "studio A"
check(bad.problem != nil, "names: no spaces (bridge paths)")
bad = c; bad.customReceiveID = ""
check(bad.problem != nil, "custom bridge needs both stream IDs")

// Saved like the other settings: old entries without newer keys still load
let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Kerk","mode":"call","host":"h","port":2000}"#
let dec = try? JSONDecoder().decode(RemoteLink.self, from: Data(old.utf8))
check(dec?.name == "Kerk" && dec?.mode == .call && dec?.port == 2000 && dec?.latencyMs == RemoteLink().latencyMs, "lenient decoding (\(String(describing: dec)))")

if failures == 0 { print("remotelink: all checks passed") } else { print("remotelink: \(failures) failed"); exit(1) }
