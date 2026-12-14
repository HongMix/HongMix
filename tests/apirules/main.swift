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

// TCP sign-in (2.9.4): option + AUTH state machine
let tokS = APIRules.TCPToken(name: "Stream Deck", token: "switchtoken-0123456789AB", scope: .switch)
let tokF = APIRules.TCPToken(name: "Companion", token: "fulltoken-0123456789ABCD", scope: .full)
check(!APIRules.tcpAuthRequired(option: false, password: "pw", tokens: [tokS]), "option off: no sign-in (old behaviour)")
check(!APIRules.tcpAuthRequired(option: true, password: "", tokens: []), "option on, nothing to check: no sign-in")
check(APIRules.tcpAuthRequired(option: true, password: "pw", tokens: []), "option on + password: sign-in")
check(APIRules.tcpAuthRequired(option: true, password: "", tokens: [tokS]), "option on + token: sign-in")

check(APIRules.tcpScope(forSecret: "pw", password: "pw", tokens: [tokS]) == .full, "password = full")
check(APIRules.tcpScope(forSecret: tokS.token, password: "pw", tokens: [tokS, tokF]) == .switch, "switch token")
check(APIRules.tcpScope(forSecret: tokF.token, password: "", tokens: [tokS, tokF]) == .full, "full token")
check(APIRules.tcpScope(forSecret: "", password: "", tokens: []) == nil, "empty secret never matches empty password")
check(APIRules.tcpScope(forSecret: "pw2", password: "pw", tokens: [tokS]) == nil, "wrong secret")
check(APIRules.tcpScope(forSecret: "p", password: "pw", tokens: []) == nil, "prefix of the password is wrong")

do {   // required: commands before AUTH are refused
    var s = APIRules.TCPAuthSession(required: true), g = APIRules.WebPageGuard()
    check(s.scope == nil, "required: not signed in")
    if case .refused = s.next(command: "FUNCTION", argument: "", password: "pw", tokens: [], guard: &g, now: 0) {} else { check(false, "command before AUTH refused") }
    if case .refused = s.next(command: "TALLY", argument: "", password: "pw", tokens: [], guard: &g, now: 0) {} else { check(false, "TALLY before AUTH refused") }
    check(s.next(command: "auth", argument: "pw", password: "pw", tokens: [], guard: &g, now: 0) == .authOK, "AUTH password OK")
    check(s.next(command: "FUNCTION", argument: "", password: "pw", tokens: [], guard: &g, now: 0) == .run(.full), "then full")
    check(s.signedIn && !s.secretGone(password: "pw", tokens: []), "signed in, password still valid")
    check(s.secretGone(password: "new", tokens: []), "password changed: secret gone")
}
do {   // token maps the scope
    var s = APIRules.TCPAuthSession(required: true), g = APIRules.WebPageGuard()
    check(s.next(command: "AUTH", argument: tokS.token, password: "pw", tokens: [tokS], guard: &g, now: 0) == .authOK, "AUTH token OK")
    check(s.next(command: "FUNCTION", argument: "", password: "pw", tokens: [tokS], guard: &g, now: 0) == .run(.switch), "token scope switch")
    check(s.secretGone(password: "pw", tokens: []), "token removed: secret gone")
}
do {   // wrong AUTH, lockout after 5 in a minute (shared per device)
    var g = APIRules.WebPageGuard()
    for i in 0..<5 {
        var s = APIRules.TCPAuthSession(required: true)
        if case .authFailed = s.next(command: "AUTH", argument: "nope", password: "pw", tokens: [], guard: &g, now: Double(i)) {} else { check(false, "wrong AUTH fails") }
        check(s.scope == nil, "wrong AUTH: still not signed in")
    }
    var s = APIRules.TCPAuthSession(required: true)
    check(s.next(command: "AUTH", argument: "pw", password: "pw", tokens: [], guard: &g, now: 10)
          == .authFailed("Too many wrong passwords, wait a minute"), "locked out: even the right password waits")
    check(s.next(command: "AUTH", argument: "pw", password: "pw", tokens: [], guard: &g, now: 70) == .authOK, "after a minute: OK")
}
do {   // not required: old behaviour (full), AUTH with a token narrows
    var s = APIRules.TCPAuthSession(required: false), g = APIRules.WebPageGuard()
    check(s.next(command: "FUNCTION", argument: "", password: "", tokens: [], guard: &g, now: 0) == .run(.full), "option off: full without AUTH")
    check(s.next(command: "AUTH", argument: tokS.token, password: "", tokens: [tokS], guard: &g, now: 0) == .authOK, "option off: AUTH token")
    check(s.scope == .switch, "option off: token narrows to switch")
}

// Scope table
for f in ["Cut", "cutdirect", "PreviewInput", "Fade", "Merge", "Stinger1", "Stinger4", "Transition2", "FadeToBlack", "SetFader",
          "OverlayInput1", "OverlayInput2In", "OverlayInput4Out", "overlayinput3off", "OverlayInput1Last", "OverlayInputAllOff",
          "SetVolume", "AudioOn", "SetMasterVolume", "MasterAudioOff", "BusAAudio", "BusBAudioOn", "SetBusAVolume",
          "RundownNext", "RundownPrevious", " cut "] {
    check(APIRules.tcpRequiredScope(f) == .switch, "switch scope: \(f)")
    check(APIRules.tcpScopePermits(.switch, function: f), "switch token may: \(f)")
}
for f in ["StartStreaming", "StopRecording", "StartExternal", "AddInput", "RemoveInput", "SetStinger", "SetStinger2", "Stinger5",
          "Transition5", "SetTransitionDuration1", "OverlayInput5", "OverlayInput1Foo", "StreamingSetKey", "BrowserEvalJS",
          "TestReplaceFile", "SnapshotWindow", "SetText", "ScriptStart", "ReplayPlay", "HyperDeckRecord", "VideohubRoute",
          "SetOutput2", "SetLUT", "BusASendToMaster", "SetGain", "Snapshot", "RundownGo", "SomethingNew", ""] {
    check(APIRules.tcpRequiredScope(f) == .full, "full scope: \(f)")
    check(!APIRules.tcpScopePermits(.switch, function: f), "switch token may not: \(f)")
    check(APIRules.tcpScopePermits(.full, function: f), "full token may: \(f)")
}

// Token store and generator
let gen = Set((0..<200).map { _ in APIRules.newTCPToken() })
check(gen.count == 200, "tokens are unique")
check(gen.allSatisfy { $0.count == 32 && $0.allSatisfy { $0.isLetter || $0.isNumber } }, "32 letters/digits")
check(APIRules.newTCPToken(length: 8).count == 24, "never shorter than 24")
let stored: [[String: Any]] = [["name": "A", "token": tokS.token, "scope": "switch"], ["name": "B", "token": tokF.token, "scope": "FULL"],
                               ["name": "C", "token": "short", "scope": "full"], ["name": "D", "token": "weird-scope-0123456789", "scope": "admin"],
                               ["name": "E"]]
let parsed = APIRules.tcpTokens(from: stored)
check(parsed.count == 3, "short / missing tokens ignored")
check(parsed.first?.scope == .switch && parsed[1].scope == .full, "scopes read")
check(parsed.last?.scope == .switch, "unknown scope = switch (smaller right)")
check(APIRules.tcpTokens(from: APIRules.plist(parsed)) == parsed, "plist round trip")
check(APIRules.tcpTokens(from: nil).isEmpty && APIRules.tcpTokens(from: "x").isEmpty, "no store = no tokens")

// 2.9.6: refused functions are 400/403/409, not 500
check(APIRules.functionErrorStatus("Input/Value required").hasPrefix("400"), "missing argument = 400")
check(APIRules.functionErrorStatus("Value=layer,x,y,width,height").hasPrefix("400"), "usage = 400")
check(APIRules.functionErrorStatus("Input not found: 99").hasPrefix("400"), "unknown input = 400")
check(APIRules.functionErrorStatus("Function not found: Foo").hasPrefix("400"), "unknown function = 400")
check(APIRules.functionErrorStatus("Only from this Mac").hasPrefix("403"), "local only = 403")
check(APIRules.functionErrorStatus("No SRT output configured").hasPrefix("409"), "no SRT output = 409")
check(APIRules.functionErrorStatus("Window not open").hasPrefix("409"), "window not open = 409")
check(APIRules.functionErrorStatus("No presets").hasPrefix("409"), "no presets = 409")
check(APIRules.functionErrorStatus("can't write the file").hasPrefix("500"), "write fault = 500")

if fails == 0 { print("apirules: all tests passed") } else { print("apirules: \(fails) failed"); exit(1) }
