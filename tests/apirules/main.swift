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

// after 3.0.2: the "turn on" button next to a link
check(APIRules.modeForLinkButton(stored: nil, usedBefore: false) == "links", "first time: only the links open")
check(APIRules.modeForLinkButton(stored: nil, usedBefore: true) == nil, "remote control used before: stays as it was")
check(APIRules.modeForLinkButton(stored: "lan", usedBefore: true) == nil, "a chosen mode stays")
check(APIRules.modeForLinkButton(stored: "local", usedBefore: true) == nil, "this Mac only stays")
check(APIRules.modeForLinkButton(stored: "off", usedBefore: false) == "links", "off in an old version: only the links")
// after 3.0.2: TCP 8099 with a password
check(APIRules.tcpNeedsList(option: nil, authRequired: false), "never touched: the list rule is on")
check(!APIRules.tcpNeedsList(option: nil, authRequired: true), "TCP asks for the password itself: no list needed")
check(!APIRules.tcpNeedsList(option: false, authRequired: false) && APIRules.tcpNeedsList(option: true, authRequired: true), "a chosen option wins")
check(APIRules.keepTCPOpen(seen: false, password: "pw", option: nil), "a setup from an earlier version stays open (warning shown)")
check(!APIRules.keepTCPOpen(seen: true, password: "pw", option: nil), "a password set later: protected")
check(!APIRules.keepTCPOpen(seen: false, password: "", option: nil), "no password before: protected once there is one")
check(!APIRules.keepTCPOpen(seen: false, password: "pw", option: true), "already protected: stays")
// after 3.0.2: guessing from many addresses
do {
    var g = APIRules.GuessGuard()
    g.succeeded(peer: "10.0.0.5")
    for k in 0..<4 { g.failed(peer: "10.0.0.9", now: Double(k)) }
    check(!g.blocked(peer: "10.0.0.9", now: 4), "4 wrong: still allowed")
    g.failed(peer: "10.0.0.9", now: 4)
    check(g.blocked(peer: "10.0.0.9", now: 5) && !g.blocked(peer: "10.0.0.8", now: 5), "5 wrong: that device waits, others don't")
    for k in 0..<55 { g.failed(peer: "fe80::\(k)", now: 6) }
    check(g.blocked(peer: "fe80::999", now: 7), "60 wrong in all: new devices wait")
    check(!g.blocked(peer: "10.0.0.5", now: 7) && !g.blocked(peer: "127.0.0.1", now: 7), "a device that was right before, and this Mac, go on")
    check(!g.blocked(peer: "fe80::999", now: 67), "a minute later: open again")
    check(!g.blocked(peer: "fe80::998", now: 7, known: true), "a listed device goes on")
}
// after 3.0.2: the 32 places on TCP 8099
do {
    typealias P = APIRules.TCPPlace
    let quiet = (0..<16).map { P(peer: "10.0.0.9", since: Double($0), heard: nil) }
    check(APIRules.tcpSeat(quiet, peer: "10.0.0.5", now: 1) == .free, "another device: free place")
    check(APIRules.tcpSeat(quiet, peer: "10.0.0.9", now: 9) == .refuse, "a 17th within 10 s: nobody is thrown out")
    check(APIRules.tcpSeat(quiet, peer: "10.0.0.9", now: 20) == .replace(0), "a 17th from one device replaces its own oldest silent one")
    var busy = quiet.map { P(peer: $0.peer, since: $0.since, heard: 40 - $0.since) }
    check(APIRules.tcpSeat(busy, peer: "10.0.0.9", now: 60) == .replace(15), "all talked: the one quiet for the longest")
    let deaf = busy.map { P(peer: $0.peer, since: $0.since, heard: $0.heard, listens: true) }
    check(APIRules.tcpSeat(deaf, peer: "10.0.0.9", now: 60) == .refuse, "16 that listen: none is thrown out for a 17th")
    check(APIRules.tcpSeat(deaf.dropLast() + [busy[15]], peer: "10.0.0.9", now: 60) == .replace(15), "only the one that does not listen gives way")
    busy = (0..<28).map { P(peer: "10.0.1.\($0)", since: 0, heard: 1) }
    check(APIRules.tcpSeat(busy, peer: "10.0.0.5", now: 60) == .refuse, "the last 4 places are not for others")
    check(APIRules.tcpSeat(busy, peer: "127.0.0.1", now: 60) == .free, "the last 4 places are for this Mac")
    var strangers = busy
    strangers[5].signedIn = false
    check(APIRules.tcpSeat(strangers, peer: "10.0.0.5", now: 1) == .replace(5), "not signed in: makes room at once")
    var wait = busy
    wait[20].heard = nil; wait[20].listens = true
    check(APIRules.tcpSeat(wait, peer: "10.0.0.5", now: 60) == .refuse, "a silent one that listens keeps its place")
    busy = (0..<32).map { P(peer: "10.0.1.\($0)", since: 0, heard: 1) }
    check(APIRules.tcpSeat(busy, peer: "10.0.0.5", now: 60) == .refuse, "32 working connections: nobody is thrown out")
    busy[20].heard = nil
    check(APIRules.tcpSeat(busy, peer: "10.0.0.5", now: 9) == .refuse, "silent for less than 10 s: keeps its place")
    check(APIRules.tcpSeat(busy, peer: "10.0.0.5", now: 10) == .replace(20), "silent for 10 s: makes room")
    let mac = (0..<15).map { P(peer: "127.0.0.1", since: Double($0), heard: nil) }
    check(APIRules.tcpSeat(mac, peer: "127.0.0.1", now: 99) == .free, "this Mac has 16")
}
check(!APIRules.liveAllowed(peer: "10.0.0.9", open: Array(repeating: "10.0.0.9", count: 8)), "8 live connections per device")
check(APIRules.liveAllowed(peer: "10.0.0.5", open: Array(repeating: "10.0.0.9", count: 15)), "another device still gets one")
check(APIRules.liveAllowed(peer: "127.0.0.1", open: Array(repeating: "127.0.0.1", count: 12)), "this Mac: only the total counts")

// Host header (DNS rebinding)
for h in ["192.168.1.10:8088", "127.0.0.1:8088", "localhost:8088", "studio-mac.local:8088", "[fe80::1]:8088", "10.0.0.5"] {
    check(APIRules.safeHostHeader(h), "safe host \(h)")
}
for h in ["evil.com:8088", "evil.com", "192.168.1.10.evil.com", "256.1.1.1:8088", "1.2.3:8088", "local:8088", "0.0.0.0:8088", "0.0.0.0"] {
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
