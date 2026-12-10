// Standalone check of the Blackmagic HyperDeck protocol logic (bash tests/hyperdeck/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// What a deck sends: the banner, replies (one line, or "NNN name:" + lines + empty line), notifications
var buf = "500 connection info:\r\nprotocol version: 1.11\r\nmodel: HyperDeck Studio Mini\r\n\r\n200 ok\r\n"
var deck = HyperDeckState()
for m in HyperDeckLogic.messages(from: &buf) { deck.apply(m) }
check(buf.isEmpty && deck.model == "HyperDeck Studio Mini", "banner (\(deck.model))")

// A reply arriving in pieces waits for its empty line
var part = "205 clips info:\nclip count: 3\n1: Opening.mov 00:00:00:00 00:00:10:00\n"
check(HyperDeckLogic.messages(from: &part).isEmpty, "half a reply kept")
part += "2: Interview Anna.mov 00:00:10:00 00:02:00:12\n3: Bad line\n\n"
for m in HyperDeckLogic.messages(from: &part) { deck.apply(m) }
check(deck.clips.map(\.id) == [1, 2, 3], "clip ids (\(deck.clips))")
check(deck.clips[1].name == "Interview Anna.mov" && deck.clips[1].duration == "00:02:00:12", "name with spaces + duration")
check(deck.clips[2].name == "Bad line" && deck.clips[2].duration == "", "a line without timecodes keeps its name")

// Transport info (reply 208 and notification 508): status, clip, timecode
var t = "508 transport info:\nstatus: play\nspeed: 100\nslot id: 1\nclip id: 2\ntimecode: 00:00:15:03\n\n"
for m in HyperDeckLogic.messages(from: &t) { deck.apply(m) }
check(deck.status == "play" && deck.clipID == 2 && deck.timecode == "00:00:15:03", "transport (\(deck.status) \(deck.clipID ?? -1) \(deck.timecode))")
var t2 = "508 transport info:\ntimecode: 00:00:16:00\n\n"
for m in HyperDeckLogic.messages(from: &t2) { deck.apply(m) }
check(deck.status == "play" && deck.timecode == "00:00:16:00", "a notification with only some fields keeps the rest")

// Errors come as one line with a code ≥ 100 and < 200; kept as the last error
var e = "120 connection rejected\n"
for m in HyperDeckLogic.messages(from: &e) { deck.apply(m) }
check(deck.lastError == "connection rejected", "error kept (\(deck.lastError))")

// Commands
check(HyperDeckLogic.play == "play\n" && HyperDeckLogic.stop == "stop\n" && HyperDeckLogic.record == "record\n", "transport commands")
check(HyperDeckLogic.goto(clip: 4) == "goto: clip id: 4\n", "cue a clip")
check(HyperDeckLogic.gotoClipStart == "goto: clip: start\n", "back to the start of the clip")
check(HyperDeckLogic.hello.contains("notify: transport: true") && HyperDeckLogic.hello.contains("clips get\n"), "asks for notifications and the clip list")

// Linked to a HongMix input: what goes to the deck when that input goes on / leaves Program
check(HyperDeckLogic.commands(onAir: true, off: .stop) == ["play\n"], "on air: play")
check(HyperDeckLogic.commands(onAir: false, off: .nothing).isEmpty, "off air, keep playing")
check(HyperDeckLogic.commands(onAir: false, off: .stop) == ["stop\n"], "off air: stop (= pause on a HyperDeck)")
check(HyperDeckLogic.commands(onAir: false, off: .rewind) == ["stop\n", "goto: clip: start\n"], "off air: stop, back to the clip start")
check(HyperDeckLogic.OffAction(rawValue: "rewind") == .rewind, "stored by name")

// Program of ME 1 and ME 2: the deck reacts only when its input goes on air on some ME / off every ME
let L = UUID(), X = UUID()
check(HyperDeckLogic.onAirChange(linked: L, from: [X, nil], to: [L, nil]) == true, "on ME 1 Program: play")
check(HyperDeckLogic.onAirChange(linked: L, from: [X, X], to: [X, L]) == true, "on ME 2 Program only: play")
check(HyperDeckLogic.onAirChange(linked: L, from: [L, X], to: [X, L]) == nil, "moves from ME 1 to ME 2: keeps playing")
check(HyperDeckLogic.onAirChange(linked: L, from: [L, L], to: [X, L]) == nil, "still on ME 2: nothing")
check(HyperDeckLogic.onAirChange(linked: L, from: [X, L], to: [X, nil]) == false, "ME 2 off while it played there: off air")
check(HyperDeckLogic.onAirChange(linked: L, from: [X, nil], to: [X, nil]) == nil, "not involved: nothing")

print(failures == 0 ? "hyperdeck: all checks passed" : "hyperdeck: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
