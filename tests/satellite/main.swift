import Foundation
import CryptoKit

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "  FAIL \(what)"); if !ok { failed += 1 } }

let now = Date()
typealias Key = Curve25519.KeyAgreement.PrivateKey

/// What the satellite sends to pair, and the key it ends up with.
func pair(_ host: Key, _ code: String, _ nonces: String, name: String = "Clips") -> (SatMessage, String) {
    let me = Key()
    let k = SatAuth.key(mine: me, theirs: host.publicKey.rawRepresentation.base64EncodedString(), code: code, nonces: nonces)!
    return (SatMessage(t: "pair", name: name, pub: me.publicKey.rawRepresentation.base64EncodedString(), mac: SatAuth.proof(k, "pair" + nonces)), k)
}

// pairing
var book = SatBook()
let host = Key()
var (m, key) = pair(host, "482917", "n1")
check(book.answer(m, mine: host, nonces: "n1", now: now) == .no(.expired), "no code on screen: refused")
book.code = SatPairCode(code: "482917", expires: now.addingTimeInterval(600))
check(book.code!.shown == "482 917", "code shown in two groups")
check(book.answer(pair(host, "000000", "n1").0, mine: host, nonces: "n1", now: now) == .no(.code), "wrong code")
check(book.answer(m, mine: host, nonces: "n2", now: now) == .no(.code), "a recorded sign-in doesn't work on another connection")
guard case .yes(let sat, let ok) = book.answer(m, mine: host, nonces: "n1", now: now) else { print("  FAIL right code"); exit(1) }
check(sat.key == key && sat.name == "Clips", "right code: paired, both sides have the same key")
check(SatAuth.check(ok.mac, key, "okn1") && !SatAuth.check(ok.mac, key, "okn2"), "the host proves itself too")
check(book.answer(m, mine: host, nonces: "n1", now: now) == .no(.expired), "a code works once")
(m, key) = pair(host, "48 29-17", "n1")
book.code = SatPairCode(code: "482917", expires: now.addingTimeInterval(600))
if case .yes = book.answer(m, mine: host, nonces: "n1", now: now) { check(true, "typed with spaces: same code") } else { check(false, "typed with spaces: same code") }

book.code = SatPairCode(code: "111111", expires: now.addingTimeInterval(600))
for _ in 0..<4 { _ = book.answer(pair(host, "000000", "n").0, mine: host, nonces: "n", now: now) }
check(book.answer(pair(host, "000000", "n").0, mine: host, nonces: "n", now: now) == .no(.expired), "5th wrong try ends the code")
check(book.answer(pair(host, "111111", "n").0, mine: host, nonces: "n", now: now) == .no(.expired), "then the right one doesn't work either")
book.code = SatPairCode(code: "111111", expires: now)
check(book.answer(pair(host, "111111", "n").0, mine: host, nonces: "n", now: now) == .no(.expired), "code over its time")
for i in 0..<3 {
    book.code = SatPairCode(code: "222222", expires: now.addingTimeInterval(600))
    let a = book.answer(pair(host, "222222", "n", name: "S\(i)").0, mine: host, nonces: "n", now: now)
    if i < 2 { if case .yes = a {} else { check(false, "satellite \(i + 3)") } } else { check(a == .no(.full), "the 5th satellite: full") }
}
let c = SatPairCode.new(now: now)
check(c.code.count == 6 && c.valid(now) && !c.valid(now.addingTimeInterval(601)), "new code: 6 digits, 10 minutes")

// coming back
func auth(_ s: Satellite, _ n: String, name: String? = nil) -> SatMessage { SatMessage(t: "auth", name: name, id: s.id, mac: SatAuth.proof(s.key, "auth" + n)) }
if case .yes(let s, _) = book.answer(auth(sat, "x", name: "  Clips Niels\n"), mine: host, nonces: "x", now: now) { check(s.name == "Clips Niels", "back with its key, new name") } else { check(false, "back with its key") }
check(book.answer(auth(sat, "x"), mine: host, nonces: "y", now: now) == .no(.unknown), "recorded auth refused")

// tools and rights
check(sat.can == [.clip] && !sat.operates, "paired before there was a choice: Clip Studio only, looking only")
let old = try! JSONDecoder().decode(Satellite.self, from: Data(#"{"id":"1","name":"A","key":"k","paused":false}"#.utf8))
check(old.can == [.clip], "a list saved by the version before")
var r = sat
check(!r.may("/mixer") && !r.may("/mixer.json"), "a tool it doesn't have")
r.set(.mixer, true); r.set(.stats, true); r.set(.talent, true); r.set(.videocue, true)
check(r.can == [.clip, .stats, .talent, .mixer], "at most 4 tools")
check(r.may("/mixer") && r.may("/mixer.json") && !r.may("/mixer/cmd"), "looking only: no commands")
r.operate = true
check(r.may("/mixer/cmd") && r.may("/talent/cmd") && !r.may("/videocue/cmd"), "operating: only its own tools")
r.paused = true
check(r.may("/mixer.json") && !r.may("/mixer/cmd"), "paused: looking only")
r.paused = false; r.set(.mixer, false)
check(!r.may("/mixer.json"), "a tool taken away")
r.tools = SatTool.allCases.map(\.rawValue)
for p in ["/", "/api", "/api/", "/remote.json", "/companion.json", "/api/state", "/videocue/upload", "/videocue/inbox", "/prompter/pair", "/prompter/view/x",
          "/thumb", "/stream.mjpg", "/events", "/tally", "/mixer/", "/mixer/cmd/", ""] { check(!r.may(p), "never: \(p)") }
check(SatTool.allCases.compactMap(\.page).allSatisfy(r.may), "every tool's page is let in")
let wk = SatAuth.webKey(sat.key, "x")
check(wk.count == 64 && wk == SatAuth.webKey(sat.key, "x") && wk != SatAuth.webKey(sat.key, "y"), "page key: one per connection")

// items
let item = ClipItemFile(item: "Interview", startOnAir: true, clips: [.init(file: "a.mov", name: "A", note: "n")])
let signed = item.signed(id: sat.id, key: sat.key)
let read = ClipItemFile.read(try! JSONEncoder().encode(signed))!
check(book.decide(read, receiveOn: false) == .take, "signed item, through a file: taken with receiving off")
var other = read; other.clips[0].file = "b.mov"
check(book.decide(other, receiveOn: true) == .refuse, "changed item: refused")
check(book.decide(item, receiveOn: true) == .take && book.decide(item, receiveOn: false) == .wait, "unsigned item: the receive key decides, as before")
book.list[0].tools = ["mixer"]
check(book.decide(read, receiveOn: true) == .refuse, "without Clip Studio: its items are refused")
book.list[0].tools = nil
book.list[0].paused = true
check(book.decide(read, receiveOn: true) == .wait, "paused satellite: its items wait")
book.list.removeFirst()
check(book.decide(read, receiveOn: true) == .refuse, "removed satellite: refused, also with receiving on")
check(book.answer(auth(sat, "x"), mine: host, nonces: "x", now: now) == .no(.unknown), "removed satellite can't sign in")

// messages
var state = SatHostState(); state.recording = 12.5; state.items = ["1.hongmixitem": true]
let two = SatMessage(t: "state", state: state).line + SatMessage(t: "ping").line
var buf = Data(two.dropLast(5))
check(SatMessage.take(&buf)?.map(\.t) == ["state"], "half a line waits")
buf.append(two.suffix(5))
check(SatMessage.take(&buf)?.map(\.t) == ["ping"] && buf.isEmpty, "then the rest")
buf = Data("GET / HTTP/1.1\r\n".utf8)
check(SatMessage.take(&buf) == nil, "something else than a satellite")
buf = Data(repeating: 65, count: SatelliteLink.maxLine + 1)
check(SatMessage.take(&buf) == nil, "endless line")

// the host's Program among the NDI sources
let list = ["STUDIO-B (HongMix Satellite 0A11)", "MINI.LOCALDOMAIN (HongMix Satellite 9F3C)", "CAM (1)"]
check(SatelliteLink.programSource(list, name: "HongMix Satellite 9F3C") == list[1], "NDI: our host's picture of two")
check(SatelliteLink.programSource(list, name: "HongMix Satellite 1234") == nil, "NDI: ours isn't there yet")
check(SatelliteLink.newProgramName().count == 22, "NDI: a host's own name")

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
