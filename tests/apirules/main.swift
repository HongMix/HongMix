import Foundation
// Control-API access rules (APIRules): who reaches the full API, TCP 8099, and which Host headers a browser may use.
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL:", what) } }

// full API
check(APIRules.fullAccess(peer: "127.0.0.1", mode: "links"), "this Mac always has the full API")
check(APIRules.fullAccess(peer: "::1", mode: "links"), "IPv6 loopback")
check(!APIRules.fullAccess(peer: "192.168.1.20", mode: "links"), "links mode: other device has no full API")
check(APIRules.fullAccess(peer: "192.168.1.20", mode: "lan"), "lan mode: full API")

// TCP 8099
check(APIRules.tcpAllowed(peer: "192.168.1.20", mode: "lan", password: "", allowed: []), "lan, no password: open")
check(!APIRules.tcpAllowed(peer: "192.168.1.20", mode: "lan", password: "pw", allowed: []), "password set: unlisted device refused")
check(APIRules.tcpAllowed(peer: "192.168.1.20", mode: "lan", password: "pw", allowed: ["192.168.1.20"]), "password set: listed device ok")
check(!APIRules.tcpAllowed(peer: "192.168.1.20", mode: "links", password: "", allowed: []), "links mode: no TCP from others")
check(APIRules.tcpAllowed(peer: "127.0.0.1", mode: "links", password: "pw", allowed: []), "this Mac: TCP ok")

// Host header (DNS rebinding)
for h in ["192.168.1.10:8088", "127.0.0.1:8088", "localhost:8088", "studio-mac.local:8088", "[fe80::1]:8088", "10.0.0.5"] {
    check(APIRules.safeHostHeader(h), "safe host \(h)")
}
for h in ["evil.com:8088", "evil.com", "192.168.1.10.evil.com", "256.1.1.1:8088", "1.2.3:8088", "local:8088"] {
    check(!APIRules.safeHostHeader(h), "unsafe host \(h)")
}

// Web pages with the password
let wp = { (option: Bool, pw: String, peer: String, origin: String?, host: String?) in
    APIRules.webPageAllowed(option: option, password: pw, peer: peer, origin: origin, host: host) }
check(wp(true, "k", "127.0.0.1", "https://otiumlive.nl", "127.0.0.1:8088"), "web page on this Mac with option + password")
check(!wp(false, "k", "127.0.0.1", "https://otiumlive.nl", "127.0.0.1:8088"), "option off")
check(!wp(true, "", "127.0.0.1", "https://otiumlive.nl", "127.0.0.1:8088"), "no password: never")
check(!wp(true, "k", "192.168.1.20", "https://otiumlive.nl", "192.168.1.10:8088"), "other device: never")
check(!wp(true, "k", "127.0.0.1", "https://otiumlive.nl", "evil.com:8088"), "foreign Host (rebinding): never")
check(!wp(true, "k", "127.0.0.1", "http://127.0.0.1:8088", "127.0.0.1:8088"), "same origin is not a web page")
check(!wp(true, "k", "127.0.0.1", nil, "127.0.0.1:8088"), "no Origin (Companion, curl) is not a web page")

var g = APIRules.WebPageGuard()
for i in 0..<4 { g.failed(now: Double(i)) }
check(!g.blocked(now: 4), "4 wrong: not blocked")
g.failed(now: 5)
check(g.blocked(now: 6) && g.blocked(now: 64), "5 wrong in a minute: blocked a minute")
check(!g.blocked(now: 66), "unblocked after a minute")
var g2 = APIRules.WebPageGuard()
for i in 0..<4 { g2.failed(now: Double(i * 20)) }
g2.failed(now: 100)
check(!g2.blocked(now: 101), "spread over more than a minute: not blocked")

check(APIRules.basicPassword("Basic " + Data(":geheim".utf8).base64EncodedString()) == "geheim", "basic password, empty user")
check(APIRules.basicPassword("Basic " + Data("x:a:b".utf8).base64EncodedString()) == "a:b", "password with colon")
check(APIRules.basicPassword("Bearer abc") == nil && APIRules.basicPassword(nil) == nil, "no basic header")

for l in ["POST / HTTP/1.1", "GET /api HTTP/1.0", "options * http/1.1", "Host: 127.0.0.1:8099", "Origin: https://evil.example",
          "Content-Type: text/plain", "Sec-Fetch-Site: cross-site"] { check(APIRules.looksLikeHTTP(l), "HTTP line: \(l)") }
for l in ["FUNCTION Cut", "FUNCTION SetText Input=1&Value=Time: 10:00", "TALLY", "XMLTEXT vmix/inputs/input[1]/@title",
          "SUBSCRIBE TALLY", "QUIT", "FUNCTION StartStreaming", "ACTS Input 1"] { check(!APIRules.looksLikeHTTP(l), "TCP command: \(l)") }

if fails == 0 { print("apirules: all tests passed") } else { print("apirules: \(fails) failed"); exit(1) }
