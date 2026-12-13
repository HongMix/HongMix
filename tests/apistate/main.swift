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

print(fails == 0 ? "apistate: all passed" : "apistate: \(fails) failed")
exit(fails == 0 ? 0 : 1)
