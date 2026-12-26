import Foundation

var fails = 0
func check(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); fails += 1 } }

// flatten + diff (SUBSCRIBE STATE patches)
let a: [String: Any] = ["program": 1, "inputs": [["number": 1, "muted": false], ["number": 2, "muted": false]], "overlays": [Any]()]
let fa = StateDiff.flatten(a)
check(fa["inputs.1.muted"] as? Bool == false, "flatten nested array")
check(fa["overlays"] is [Any], "empty list kept as leaf")
check(StateDiff.diff(fa, fa).isEmpty, "no change: empty patch")
var b = a
b["program"] = 2
b["inputs"] = [["number": 1, "muted": false]]
let p = StateDiff.diff(fa, StateDiff.flatten(b))
check(p["program"] as? Int == 2, "changed value")
check(p["inputs.1.muted"] is NSNull && p["inputs.1.number"] is NSNull, "removed input → null")
check(p.count == 3, "only the changes (\(p.keys.sorted()))")
check(StateDiff.line(p)?.contains("\n") == false, "one line")
check(StateDiff.isMeter("inputs.2.meterL") && !StateDiff.isMeter("inputs.2.volume"), "meter paths")

// WebSocket framing (RFC 6455 example key)
check(WebSocketFrame.acceptKey("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "accept key")
let small = WebSocketFrame.text("hi")
check(small == Data([0x81, 2, 0x68, 0x69]), "small text frame")
let big = WebSocketFrame.text(String(repeating: "x", count: 300))
check(big[1] == 126 && big.count == 304, "16-bit length")
// a masked client frame "ping"
let mask: [UInt8] = [1, 2, 3, 4]
var masked = Data([0x81, 0x80 | 4] + mask)
for (i, c) in Array("ping".utf8).enumerated() { masked.append(c ^ mask[i & 3]) }
let d = WebSocketFrame.decode(masked)
check(d.frame?.payload == Data("ping".utf8) && d.frame?.length == masked.count, "decode masked")
check(WebSocketFrame.decode(masked.prefix(5)).frame == nil, "incomplete frame waits")
check(WebSocketFrame.decode(Data([0x81, 0xFF, 0, 0, 0, 0, 0x10, 0, 0, 0])).tooBig, "oversize refused")

// WebSocket auth (same rules as /api)
let up = ["upgrade": "websocket", "connection": "Upgrade", "sec-websocket-key": "dGhlIHNhbXBsZSBub25jZQ==", "sec-websocket-version": "13"]
check(APIRules.webSocket(up, fullAccess: true, password: "") == .accept, "no password: accept")
check(APIRules.webSocket(up, fullAccess: false, password: "") == .forbidden, "links-only: refused")
check(APIRules.webSocket(up, fullAccess: true, password: "pw") == .unauthorized, "password missing: refused")
var wrong = up; wrong["authorization"] = "Basic " + Data("x:nope".utf8).base64EncodedString()
check(APIRules.webSocket(wrong, fullAccess: true, password: "pw") == .unauthorized, "wrong password: refused")
var right = up; right["authorization"] = "Basic " + Data("x:pw".utf8).base64EncodedString()
check(APIRules.webSocket(right, fullAccess: true, password: "pw") == .accept, "right password")
var key = up; key["x-hongmix-key"] = "pw"
check(APIRules.webSocket(key, fullAccess: true, password: "pw") == .accept, "X-HongMix-Key")
check(APIRules.webSocket(["upgrade": "h2c"], fullAccess: true, password: "") == .notUpgrade, "not a websocket")

// Cost of one StatePush tick with 30 inputs (2.9.5 budget: ≤ 1 ms on main): build a document the size of
// /api/state, flatten, diff against the last one, serialize the patch.
func synthetic(_ t: Int) -> [String: Any] {
    var d: [String: Any] = ["version": "2.9.5", "apiVersion": "1", "program": 1 + t % 30, "preview": 2, "ftb": false,
                            "recording": true, "streaming": true, "programKey": UUID().uuidString, "format": "1080p 59.94"]
    var ins: [[String: Any]] = []
    for k in 0..<30 {
        var i: [String: Any] = [:]
        i["number"] = k + 1; i["key"] = "00000000-0000-0000-0000-0000000000\(10 + k)"
        i["title"] = "Camera \(k + 1)"; i["name"] = "Camera \(k + 1)"; i["type"] = "Capture"
        i["tally"] = k == t % 30 ? 1 : 0; i["muted"] = false; i["volume"] = 100; i["playing"] = k % 3 == 0
        i["position"] = Double(t) * 0.066; i["duration"] = 120.0; i["state"] = 2; i["loop"] = false
        i["ptzTracking"] = false; i["signalLost"] = false
        i["meterL"] = -20.0 - Double((k + t) % 17); i["meterR"] = -21.0 - Double((k + t) % 13)
        ins.append(i)
    }
    d["inputs"] = ins
    d["overlays"] = (0..<8).map { ["channel": $0 + 1, "input": 0, "on": false] }
    d["outputs"] = (0..<6).map { ["name": "Out \($0)", "kind": "stream", "running": true, "state": 2, "error": "", "output": 1] }
    d["buses"] = (0..<8).map { ["bus": "\($0)", "name": "", "volume": 100, "muted": false, "enabled": true] }
    d["hyperdecks"] = (0..<10).map { ["number": $0 + 1, "name": "HD \($0)", "status": "record", "timecode": "01:00:0\(t % 10):00"] }
    return d
}
var lastFlat: [String: Any] = [:]
let ticks = 150
let t0 = Date()
var bytes = 0
for t in 0..<ticks {
    let doc = synthetic(t)
    let flat = StateDiff.flatten(doc)
    let patch = StateDiff.diff(lastFlat, flat)
    lastFlat = flat
    bytes += (StateDiff.line(["patch": patch]) ?? "").utf8.count
}
let perTick = Date().timeIntervalSince(t0) / Double(ticks) * 1000
print(String(format: "apistate: StatePush tick with 30 inputs %.3f ms (avg patch %d bytes)", perTick, bytes / ticks))
// runs off main since 2.9.5 (StatePush.work); the bound only catches a blow-up, a loaded machine stays well under it
check(perTick < 5.0, "StatePush tick under 5 ms with 30 inputs (was \(perTick) ms)")

// a poll right after a command must not be answered from before what the command started
check(APIRules.stateMaxAge(sinceCommand: 0.05) <= 0.03 && APIRules.stateMaxAge(sinceCommand: 5) == 0.1, "state kept shorter after a command")

print(fails == 0 ? "apistate: all passed" : "apistate: \(fails) failed")
exit(fails == 0 ? 0 : 1)
