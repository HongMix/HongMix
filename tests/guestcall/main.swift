// Standalone check of the Guest Call logic (bash tests/guestcall/run.sh).
import Foundation
import JavaScriptCore

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func query(_ u: URL) -> [String: String] {
    var d = [String: String]()
    for i in URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? [] { d[i.name] = i.value ?? "" }
    return d
}

// Links: one room, one password; guests wait in the queue, can raise a hand and type their name
let room = GuestRoom(server: "https://vdo.ninja/", room: "hmShow42", password: "pw123", moderatorKey: "mod9")
let g = query(room.guestLink)
check(room.guestLink.host == "vdo.ninja", "guest link on the chosen server")
check(g["room"] == "hmShow42" && g["password"] == "pw123", "guest link: room + password (\(g))")
check(g["queue"] != nil && g["hands"] != nil && g["label"] == "", "guest waits in the queue, has a hand button, asks for a name")
check(g["director"] == nil && g["push"] == nil, "guest link is not a director link and lets VDO.Ninja pick the stream id")

let m = query(room.moderatorLink)
check(m["director"] == "hmShow42" && m["codirector"] == "mod9" && m["password"] == "pw123", "moderator = co-director with the key (\(m))")

let d = query(room.directorURL)
check(d["director"] == "hmShow42" && d["codirector"] == "mod9" && d["password"] == "pw123", "HongMix director sets the co-director key (\(d))")
check(d["queue"] == nil, "queue only on the guest link: then the director sees waiting guests with Activate (VDO.Ninja webrtc.js applyQueueStateChange)")

let v = query(room.viewURL(streamID: "aB3xY9"))
check(v["room"] == "hmShow42" && v["view"] == "aB3xY9" && v["password"] == "pw123", "view link: just that guest (\(v))")
check(v["solo"] != nil && v["cleanoutput"] != nil && v["proaudio"] != nil, "view link: clean, viewer only, good audio")

// Own server: links follow it, with or without a trailing slash
let own = GuestRoom(server: "https://ninja.example.com/vdo", room: "r", password: "p", moderatorKey: "k")
check(own.guestLink.absoluteString.hasPrefix("https://ninja.example.com/vdo/?"), "own server keeps its path (\(own.guestLink))")
check(GuestRoom(server: "ninja.example.com", room: "r", password: "p", moderatorKey: "k").guestLink.scheme == "https", "server without https:// gets it")

// A new room: random, VDO.Ninja-safe names (letters and digits), different every time
let a = GuestRoom.make(), b = GuestRoom.make()
let safe = { (s: String) in !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
check(safe(a.room) && safe(a.password) && safe(a.moderatorKey), "random names are alphanumeric")
check(a.password.count <= 49 && a.room.count >= 8, "password fits VDO.Ninja (max 49), room hard to guess")
check(a.room != b.room && a.password != b.password, "every room is new")
check(a.server == "https://vdo.ninja/", "default: the public server")

// Saved rooms from an older/hand-edited project still open
let partial = try! JSONDecoder().decode(GuestRoom.self, from: #"{"room":"x"}"#.data(using: .utf8)!)
check(partial.room == "x" && partial.server == "https://vdo.ninja/" && !partial.password.isEmpty, "missing fields get defaults")

// The guest list follows what the director page reports (getDetailedState: UUID → stream details)
func details(_ json: String) -> Data { json.data(using: .utf8)! }
var call = GuestCall()
call.update(details: details(#"""
{"u1":{"streamID":"s1","label":"Anna","director":false,"muted":false,"others":{"remove-queue":true,"hand-raised":false}},
 "u2":{"streamID":"s2","label":"Ben","director":false,"others":{"remove-queue":false}},
 "u3":{"streamID":"m1","label":"Mod","director":true,"others":{}}}
"""#))
check(call.guests.map(\.streamID) == ["s1", "s2"], "guests listed, moderators (directors) left out (\(call.guests.map(\.streamID)))")
check(call.guest("s1")?.stage == .waiting && call.guest("s2")?.stage == .greenRoom, "queued guest waits, admitted guest is in the green room")
check(call.guest("s1")?.label == "Anna" && call.guest("s1")?.ready == false, "name kept, not ready yet")

check(call.needsAdmit.isEmpty, "a waiting guest is not admitted by itself")
// Put on an input straight from the queue: VDO.Ninja still queues the guest (empty input, no return feed) → admit
var q = call
q.assign("s1", slot: 3)
check(q.needsAdmit == ["s1"], "queued guest on an input needs admitting (\(q.needsAdmit))")
q.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna","others":{"remove-queue":false}},"u2":{"streamID":"s2","label":"Ben"}}"#))
check(q.needsAdmit.isEmpty && q.guest("s1")?.stage == .onInput(3), "out of the queue: nothing to admit, stays on the input")

// Admitted: waiting → green room; a raised hand makes the guest ready, lowering it doesn't undo that
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna","others":{"remove-queue":false,"hand-raised":true}},"u2":{"streamID":"s2","label":"Ben","muted":true}}"#))
check(call.guest("s1")?.stage == .greenRoom && call.guest("s1")?.ready == true, "admitted + hand raised = green room, ready")
check(call.guest("s2")?.muted == true, "mute state follows the page")
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna","others":{"hand-raised":false}},"u2":{"streamID":"s2","label":"Ben"}}"#))
check(call.guest("s1")?.ready == true, "lowering the hand keeps ready (the director dismissing it must not undo it)")

// The moderator sets ready by hand either way
call.setReady("s1", false); check(call.guest("s1")?.ready == false, "moderator: not ready")
call.setReady("s2", true); check(call.guest("s2")?.ready == true, "moderator: ready")

// Guests on inputs: one guest per slot; assigning another guest sends the first back to the green room
call.assign("s1", slot: 1)
check(call.guest("s1")?.stage == .onInput(1) && call.streamID(onSlot: 1) == "s1", "guest on input slot 1")
call.assign("s2", slot: 1)
check(call.guest("s2")?.stage == .onInput(1) && call.guest("s1")?.stage == .greenRoom, "slot taken over, previous guest back in the green room")
call.assign("s2", slot: 2)
check(call.streamID(onSlot: 1) == nil && call.streamID(onSlot: 2) == "s2", "moving a guest frees the old slot")
call.unassign("s2"); check(call.guest("s2")?.stage == .greenRoom, "off the input = green room")
call.assign("s9", slot: 1); check(call.streamID(onSlot: 1) == nil, "an unknown guest can't be assigned")
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna","others":{"remove-queue":true}}}"#))
check(call.guest("s1")?.stage == .greenRoom, "an admitted guest never drops back to waiting")

// A guest on an input keeps that slot while connected; a short drop (network, page reload) keeps them on it
// for the grace time; gone longer, they are removed and the slot is free
let t0 = Date()     // (s2 dropped out above, at the real time: it goes too)
call.assign("s1", slot: 3)
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna B."}}"#), now: t0)
check(call.guest("s1")?.stage == .onInput(3) && call.guest("s1")?.label == "Anna B.", "stays on input, name change followed")
call.update(details: details("{}"), now: t0)
check(call.streamID(onSlot: 3) == "s1" && call.guest("s1")?.goneSince == t0, "dropped out: still on the input, marked gone")
call.update(details: details("{}"), now: t0 + 10)
check(call.streamID(onSlot: 3) == "s1" && call.guest("s1")?.goneSince == t0, "gone time kept from the first miss")
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna B."}}"#), now: t0 + 12)
check(call.streamID(onSlot: 3) == "s1" && call.guest("s1")?.goneSince == nil, "back within the grace time: same input, not gone")
call.update(details: details("{}"), now: t0 + 20)
call.update(details: details("{}"), now: t0 + 20 + GuestCall.reconnectGrace)
check(call.guests.isEmpty && call.streamID(onSlot: 3) == nil, "gone past the grace time: removed, slot free")

// Back under a new stream ID (page reload): the same name takes over the dropped guest's input and LIVE, no double entry
var rj = GuestCall()
rj.update(details: details(#"{"u1":{"streamID":"old","label":"Niels"}}"#), now: t0)
rj.assign("old", slot: 1); rj.setLive("old", true)
rj.update(details: details("{}"), now: t0 + 1)
rj.update(details: details(#"{"u9":{"streamID":"new","label":"Niels"}}"#), now: t0 + 5)
check(rj.guests.count == 1 && rj.guest("new")?.stage == .onInput(1) && rj.liveSlots.isEmpty, "rejoin with a new ID: one entry, keeps the input, LIVE off until the operator turns it on")
check(rj.streamID(onSlot: 1) == nil, "not on the input (picture/sound) until the operator confirms it is the same person")
rj.confirmRejoin("new")
check(rj.streamID(onSlot: 1) == "new", "confirmed: back on the input")
// The guest link has &queue: a rejoin arrives queued; it takes the place back and is admitted again (name case ignored)
var rq = GuestCall()
rq.update(details: details(#"{"u1":{"streamID":"old","label":"Niels"}}"#), now: t0)
rq.assign("old", slot: 2)
rq.update(details: details("{}"), now: t0 + 1)
rq.update(details: details(#"{"u9":{"streamID":"new","label":"niels","others":{"remove-queue":true}}}"#), now: t0 + 5)
check(rq.guests.count == 1 && rq.streamID(onSlot: 2) == nil && rq.needsAdmit.isEmpty && rq.guest("new")?.confirmRejoin == true,
      "rejoin under a new stream ID: keeps the input but waits for the operator (anyone with a guest link could type the name)")
rq.update(details: details(#"{"u9":{"streamID":"new","label":"niels","others":{"remove-queue":true}}}"#), now: t0 + 5.5)
check(rq.needsAdmit.isEmpty, "still waiting for the operator on the next poll")
check(!rq.setLive("new", true) && rq.liveSlots.isEmpty, "no LIVE before the operator confirms the returning guest")
rq.confirmRejoin("new")
check(rq.needsAdmit == ["new"] && rq.streamID(onSlot: 2) == "new" && rq.guest("new")?.confirmRejoin == false, "operator lets the returning guest in: admitted onto the same input")
rq.update(details: details("{}"), now: t0 + 6)
rq.update(details: details("{}"), now: t0 + 6 + GuestCall.reconnectGrace)
rq.update(details: details(#"{"u7":{"streamID":"late","label":"Niels","others":{"remove-queue":true}}}"#), now: t0 + 7 + GuestCall.reconnectGrace)
check(rq.guest("late")?.stage == .waiting && rq.needsAdmit.isEmpty, "after the grace time a same-named newcomer waits in the queue")
rj.update(details: details(#"{"u9":{"streamID":"new","label":"Niels"},"u8":{"streamID":"x","label":"Niels"}}"#), now: t0 + 6)
check(rj.guests.count == 2 && rj.streamID(onSlot: 1) == "new", "a second person with that name while the first is connected: a separate guest")
var rg = GuestCall()
rg.update(details: details(#"{"u1":{"streamID":"g","label":"Ann"}}"#), now: t0)
rg.update(details: details("{}"), now: t0 + 1)
rg.update(details: details(#"{"u2":{"streamID":"g2"}}"#), now: t0 + 2)
check(rg.guests.count == 2, "a newcomer without a name doesn't take anyone's place")

// A named invitation has a fixed stream ID: reopening the link (browser closed) is the same guest
let ir = GuestRoom(room: "hmABCDEFGHJK", password: "p", moderatorKey: "m")
let pushOf = { (u: URL) in URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "push" }?.value }
check(pushOf(ir.guestLink(named: "Niels")) == pushOf(ir.guestLink(named: " niels ")), "same name, same stream ID")
check(pushOf(ir.guestLink(named: "Niels")) != pushOf(ir.guestLink(named: "Anna")), "other name, other stream ID")
check(pushOf(ir.guestLink(named: "Niels"))?.allSatisfy { $0.isLetter || $0.isNumber } == true, "stream ID is alphanumeric")
check(pushOf(ir.guestLink) == nil, "the open guest link has no fixed ID")

// Invite IDs: keyed with the moderator key, so room + name alone don't give the ID
let ir2 = GuestRoom(room: "hmABCDEFGHJK", password: "p", moderatorKey: "other")
check(pushOf(ir.guestLink(named: "Niels")) != pushOf(ir2.guestLink(named: "Niels")), "invite ID depends on the secret moderator key")
check(pushOf(ir.guestLink(named: "Ni\u{0065}\u{0301}ls")) == pushOf(ir.guestLink(named: "Ni\u{00E9}ls")), "composed / decomposed names: same ID")

// Name matching: Unicode, spacing, empty
var rn = GuestCall()
rn.update(details: details(#"{"u1":{"streamID":"o","label":"Ren\u00e9  Lee"}}"#), now: t0)
rn.update(details: details("{}"), now: t0 + 1)
rn.update(details: details(#"{"u2":{"streamID":"n","label":" RENE\u0301 lee "}}"#), now: t0 + 2)
check(rn.guests.count == 1 && rn.guest("n")?.confirmRejoin == true, "same name typed differently (accents, spacing, case) is the same name")
var re = GuestCall()
re.update(details: details(#"{"u1":{"streamID":"o","label":" "}}"#), now: t0)
re.update(details: details("{}"), now: t0 + 1)
re.update(details: details(#"{"u2":{"streamID":"n","label":"  "}}"#), now: t0 + 2)
check(re.guests.count == 2 && re.guest("n")?.confirmRejoin == false, "blank names never take a place")

// Green room takeover also waits for the operator, and is not admitted by itself
var rgr = GuestCall()
rgr.update(details: details(#"{"u1":{"streamID":"o","label":"Ann","others":{"remove-queue":false}}}"#), now: t0)
rgr.setReady("o", true)
rgr.update(details: details("{}"), now: t0 + 1)
rgr.update(details: details(#"{"u2":{"streamID":"n","label":"ann","others":{"remove-queue":true}}}"#), now: t0 + 2)
check(rgr.guest("n")?.confirmRejoin == true && rgr.needsAdmit.isEmpty && rgr.guest("n")?.ready == false, "green room takeover: not admitted, not ready, until confirmed")

// Two dropped guests with one name: ambiguous, nobody takes a place
var rd = GuestCall()
rd.update(details: details(#"{"u1":{"streamID":"a1","label":"Sam"},"u2":{"streamID":"a2","label":"sam"}}"#), now: t0)
rd.update(details: details("{}"), now: t0 + 1)
rd.update(details: details(#"{"u3":{"streamID":"n","label":"Sam"}}"#), now: t0 + 2)
check(rd.guest("n")?.confirmRejoin == false && rd.guests.count == 3, "ambiguous name: no takeover")

// The real guest comes back under the old ID while a claimant holds the place: place goes back to them
var ro = GuestCall()
ro.update(details: details(#"{"u1":{"streamID":"old","label":"Niels"}}"#), now: t0)
ro.assign("old", slot: 1)
ro.update(details: details("{}"), now: t0 + 1)
ro.update(details: details(#"{"u9":{"streamID":"imp","label":"Niels"}}"#), now: t0 + 5)
ro.update(details: details(#"{"u9":{"streamID":"imp","label":"Niels"},"u1":{"streamID":"old","label":"Niels"}}"#), now: t0 + 8)
check(ro.guest("old")?.stage == .onInput(1) && ro.guest("old")?.confirmRejoin == false && ro.guest("imp")?.stage == .greenRoom
      && ro.guest("imp")?.confirmRejoin == false && ro.guests.count == 2, "original guest back: gets the place, claimant goes to the green room")
// grace edges
var rgE = GuestCall()
rgE.update(details: details(#"{"u1":{"streamID":"o","label":"Zed"}}"#), now: t0)
rgE.assign("o", slot: 1)
rgE.update(details: details("{}"), now: t0 + 1)
rgE.update(details: details(#"{"u2":{"streamID":"n","label":"Zed"}}"#), now: t0 + 1 + GuestCall.reconnectGrace - 0.1)
check(rgE.guest("n")?.confirmRejoin == true, "rejoin just inside the grace time: place claimed (needs confirmation)")
var rgL = GuestCall()
rgL.update(details: details(#"{"u1":{"streamID":"o","label":"Zed"}}"#), now: t0)
rgL.assign("o", slot: 1)
rgL.update(details: details("{}"), now: t0 + 1)
rgL.update(details: details(#"{"u2":{"streamID":"n","label":"Zed"}}"#), now: t0 + 1 + GuestCall.reconnectGrace + 0.1)
check(rgL.guest("n")?.confirmRejoin == false && rgL.guest("n")?.stage == .greenRoom && rgL.guests.count == 1, "rejoin just after the grace time: ordinary newcomer")

// LIVE only on an input: refused in the green room
var gl = GuestCall()
gl.update(details: details(#"{"u1":{"streamID":"a","label":"A"}}"#), now: t0)
check(!gl.setLive("a", true) && gl.guest("a")?.live == false, "green room: LIVE refused")
gl.assign("a", slot: 2)
check(gl.setLive("a", true) && gl.liveSlots == [2], "on an input: LIVE allowed")
gl.unassign("a"); check(gl.guest("a")?.live == false, "back to the green room: LIVE off")

// Groups: in the broadcast (on Program or LIVE) = stage (1), everyone else admitted = green room (2);
// follows what the director page reports; waiting guests untouched
var gp = GuestCall()
let tg = { (on: Set<String>, sh: Bool) in gp.groupToggles(onAir: on, standbyHearsStage: sh).map { "\($0.streamID)\($0.group)\($0.join ? "+" : "-")" } }
gp.update(details: details(#"{"u1":{"streamID":"a","label":"A"},"u2":{"streamID":"w","label":"W","others":{"remove-queue":true}}}"#), now: t0)
check(tg([], false) == ["a2+"], "green room guest goes to group 2, waiting guest untouched")
gp.update(details: details(#"{"u1":{"streamID":"a","label":"A","group":["2"]}}"#), now: t0)
check(tg([], false).isEmpty, "reported in group 2: nothing to do")
gp.assign("a", slot: 1)
check(tg([], false).isEmpty, "on an input but not on air: stays with the moderators")
check(tg([], true) == ["a1+", "a2-"], "option: standby guests on an input already hear the stage")
check(tg(["a"], false) == ["a1+", "a2-"], "on Program / LIVE: join the stage, leave the green room")
gp.update(details: details(#"{"u1":{"streamID":"a","label":"A","group":["1"]}}"#), now: t0)
check(tg(["a"], false).isEmpty, "on stage: done")
check(tg([], false) == ["a1-", "a2+"], "off air again: back with the moderators")
check(GuestCommand.group("abc123", "1").message["action"] as? String == "group", "group command")
var grRoom = GuestRoom(room: "r", password: "p", moderatorKey: "m")
check(!grRoom.useGroups, "groups option off by default")
check(query(grRoom.moderatorLink)["group"] == nil && query(grRoom.guestLink)["group"] == nil
      && query(grRoom.viewURL(streamID: "abc123"))["group"] == nil, "option off: no &group= on any link (as before)")
grRoom.useGroups = true
check(query(grRoom.moderatorLink)["group"] == "2", "option on: moderators start in the green room's group")
check(query(grRoom.guestLink)["group"] == nil, "option on: guests start in no group (HongMix places them)")
// saved with the project; old projects (no key) load with the option off
let grData = try! JSONEncoder().encode(grRoom)
check((try? JSONDecoder().decode(GuestRoom.self, from: grData))?.useGroups == true, "option saved with the project")
check((try? JSONDecoder().decode(GuestRoom.self, from: Data(#"{"room":"r","password":"p","moderatorKey":"m"}"#.utf8)))?.useGroups == false,
      "older project: option off")

// GroupSync: a toggle waits for the director page to confirm it; one retry; then given up (no flip-flop)
func sendsOf(_ r: (send: [(streamID: String, group: String)], gaveUp: [String])) -> [String] { r.send.map { $0.streamID + $0.group } }
var gs = GroupSync()
var gsc = GuestCall()
gsc.update(details: details(#"{"u1":{"streamID":"a","label":"A","group":[]}}"#), now: t0)
check(!gsc.groupsUnreported, "group field reported (empty list)")
check(sendsOf(gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0)) == ["a2"], "green room guest: one toggle")
check(sendsOf(gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + 1)).isEmpty, "not confirmed yet: nothing sent again")
check(sendsOf(gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + 5)).isEmpty, "still waiting (old poll every 3 s would resend here)")
let gsRetry = gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + GroupSync.confirmTime)
check(sendsOf(gsRetry) == ["a2"] && gsRetry.gaveUp.isEmpty, "no change reported in time: one retry")
check(sendsOf(gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + GroupSync.confirmTime + 1)).isEmpty, "retry waits too")
let gsGive = gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + 2 * GroupSync.confirmTime)
check(gsGive.send.isEmpty && gsGive.gaveUp == ["a"], "still no change: given up, reported once")
check(sendsOf(gs.step(gsc, onAir: [], standbyHearsStage: false, now: t0 + 60)).isEmpty, "given up: never toggled again")
// confirmed toggles: the next change goes out at once
var gs2 = GroupSync()
var gsc2 = GuestCall()
gsc2.update(details: details(#"{"u1":{"streamID":"b","label":"B","group":[]}}"#), now: t0)
gsc2.assign("b", slot: 1)
check(sendsOf(gs2.step(gsc2, onAir: [], standbyHearsStage: false, now: t0)) == ["b2"], "to the green room")
gsc2.update(details: details(#"{"u1":{"streamID":"b","label":"B","group":["2"]}}"#), now: t0)
check(sendsOf(gs2.step(gsc2, onAir: [], standbyHearsStage: false, now: t0 + 1)).isEmpty, "confirmed: done")
check(sendsOf(gs2.step(gsc2, onAir: ["b"], standbyHearsStage: false, now: t0 + 2)) == ["b1", "b2"], "cut to the guest: join stage, leave green room at once")
check(sendsOf(gs2.step(gsc2, onAir: ["b"], standbyHearsStage: false, now: t0 + 3)).isEmpty, "waits for the report")
// the director page reports no group field (VDO.Ninja changed): flagged, so the engine turns groups off for the call
var gsc3 = GuestCall()
gsc3.update(details: details(#"{"u1":{"streamID":"c","label":"C","group":null}}"#), now: t0)
check(gsc3.groupsUnreported, "group field missing: grouping can't be confirmed")

// The poll that runs on the director page must pass VDO.Ninja's groups on (getDetailedState().group, lib.js):
// without them every guest looks ungrouped and the toggling group action is sent again every 3 s (flip-flop).
let jsc = JSContext()!
jsc.evaluateScript(#"var window = this; function getDetailedState(){ return {u1:{streamID:"a",label:"A",group:["2"]}}; }"#)
let polled = jsc.evaluateScript(GuestCall.pollJS)?.toString() ?? ""
let pd = (try? JSONSerialization.jsonObject(with: Data(polled.utf8))) as? [String: Any]
var gpoll = GuestCall()
gpoll.update(details: (pd?["d"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data(), now: t0)
check(gpoll.guest("a")?.groups == ["2"], "poll reports the guest's groups (\(polled))")
check(gpoll.guest("a") != nil && gpoll.groupToggles(onAir: []).isEmpty, "guest already in group 2 per the director page: no toggle sent again")
check(!gpoll.groupsUnreported, "poll with groups: grouping can run")
// a VDO.Ninja without the group field: the poll passes null, so grouping is switched off instead of toggling blind
let jsc2 = JSContext()!
jsc2.evaluateScript(#"var window = this; function getDetailedState(){ return {u1:{streamID:"a",label:"A"}}; }"#)
let polled2 = jsc2.evaluateScript(GuestCall.pollJS)?.toString() ?? ""
let pd2 = (try? JSONSerialization.jsonObject(with: Data(polled2.utf8))) as? [String: Any]
var gpoll2 = GuestCall()
gpoll2.update(details: (pd2?["d"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data(), now: t0)
check(gpoll2.guest("a") != nil && gpoll2.groupsUnreported, "poll without groups: reported as missing (\(polled2))")

// A waiting guest who leaves is gone at once; a hung-up guest is gone at once and not listed again right away
var hq = GuestCall()
hq.update(details: details(#"{"u1":{"streamID":"w1","label":"W","others":{"remove-queue":true}},"u2":{"streamID":"g1","label":"G"}}"#), now: t0)
hq.update(details: details(#"{"u2":{"streamID":"g1","label":"G"}}"#), now: t0 + 1)
check(hq.guest("w1") == nil, "waiting guest who leaves: gone at once")
hq.assign("g1", slot: 1)
hq.forget("g1", now: t0 + 2)
check(hq.guests.isEmpty && hq.streamID(onSlot: 1) == nil, "hung up: off the list and the input at once")
hq.update(details: details(#"{"u2":{"streamID":"g1","label":"G"}}"#), now: t0 + 3)
check(hq.guest("g1") == nil, "hung up: still reported by VDO.Ninja for a moment, not listed again")
hq.update(details: details(#"{"u2":{"streamID":"g1","label":"G"}}"#), now: t0 + 30)
check(hq.guest("g1")?.stage == .greenRoom, "the same stream id joining again later is a guest again")
// The same stream id twice in the page's list (two UUIDs) is one guest
var dup = GuestCall()
dup.update(details: details(#"{"u1":{"streamID":"d","label":"A"},"u2":{"streamID":"d","label":"A"}}"#))
check(dup.guests.count == 1, "duplicate stream id listed once")

// Junk from the page changes nothing
call.update(details: details(#"{"u1":{"streamID":"s1"}}"#))
call.update(details: details("not json"))
check(call.guests.count == 1, "bad data ignored")

// Messages: from guests (chat events) and to guests
var talk = GuestCall()
talk.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna"}}"#))
talk.received(chat: details(#"{"time":1764300000000,"msg":"Ik ben er","label":"Anna","type":"recv","UUID":"u1","streamID":"s1"}"#))
check(talk.messages.count == 1 && talk.messages[0].text == "Ik ben er" && talk.messages[0].from == "Anna" && !talk.messages[0].outgoing,
      "incoming chat with the guest's name")
talk.received(chat: details(#"{"msg":"","label":"x"}"#))
check(talk.messages.count == 1, "empty chat ignored")
talk.sent("Over 1 minuut live", to: "s1")
check(talk.messages.last?.outgoing == true && talk.messages.last?.to == "s1", "sent messages are kept too")
for i in 0..<600 { talk.sent("\(i)", to: nil) }
check(talk.messages.count == 500, "chat history capped")

// Commands for the director page: the message processMessage() gets, and the JS that calls it
func msg(_ c: GuestCommand) -> [String: String] {
    c.message.mapValues { "\($0)" }
}
check(msg(.admit("s1")) == ["action": "activateQueuedGuest", "target": "s1"], "admit = activate the queued guest")
check(msg(.mute("s1", true)) == ["action": "mic", "target": "s1", "value": "false"], "mute = mic off (\(msg(.mute("s1", true))))")
check(msg(.mute("s1", false)) == ["action": "mic", "target": "s1", "value": "true"], "unmute = mic on")
check(msg(.hangUp("s1")) == ["action": "hangup", "target": "s1"], "hang up")
check(msg(.chat("Hoi", to: "s1")) == ["action": "sendChat", "target": "s1", "value": "Hoi"], "chat to one guest")
check(msg(.chat("Allemaal", to: nil)) == ["action": "sendChat", "value": "Allemaal"], "chat to everyone has no target")
check(msg(.pinned("Over 1 minuut live", to: "s1")) == ["action": "sendPinnedDirectorChat", "target": "s1", "value": "Over 1 minuut live"],
      "pinned message on the guest's screen")
check(GuestCommand.mute("s1", true).message["value"] as? Bool == false, "mic value is a real boolean")
// A numeric stream ID below 100 would be read as a slot number by VDO.Ninja: never send those as target
check(GuestCommand.hangUp("42").message["target"] == nil, "slot-like stream id refused")

// The JS: one processMessage call with the message as JSON, safe for quotes and newlines in chat text
let js = GuestCommand.chat("Zeg \"hoi\"\n</script>", to: "s1").js
check(js.hasPrefix("processMessage(") && js.hasSuffix(");"), "js calls processMessage (\(js))")
let inner = String(js.dropFirst("processMessage(".count).dropLast(2))
let back = (try? JSONSerialization.jsonObject(with: inner.data(using: .utf8)!)) as? [String: Any]
check(back?["value"] as? String == "Zeg \"hoi\"\n</script>", "chat text survives exactly")
check(GuestCommand.hangUp("42").js.isEmpty, "a refused command makes no JS")

// HongMix's name in VDO.Ninja (director + return feed) is the user's choice
var named = GuestRoom(server: "https://vdo.ninja/", room: "hmShow42", password: "pw123", moderatorKey: "mod9")
check(named.name == "HongMix" && query(named.directorURL)["label"] == "HongMix", "default name HongMix")
named.name = "Regie Studio 1"
check(query(named.directorURL)["label"] == "Regie Studio 1", "director shows the chosen name")

// Return feed: what the guests see and hear (default Program + mix-minus, 720p)
check(named.returnVideo == "program" && named.returnAudio == "minus" && named.returnHD == false, "return defaults")
check(named.returnStreamID.allSatisfy { $0.isLetter || $0.isNumber } && named.returnStreamID.contains("Show42"),
      "return stream id: alphanumeric, tied to the room (\(named.returnStreamID))")
named.returnVideo = "input:1234"; named.returnAudio = "bus:2"; named.returnHD = true
let saved = try! JSONDecoder().decode(GuestRoom.self, from: JSONEncoder().encode(named))
check(saved == named, "name and return settings are saved")
check(partial.name == "HongMix" && partial.returnAudio == "minus", "older projects get the defaults")

// The return feed is HongMix itself, never a guest
var withReturn = GuestCall()
withReturn.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna"},"u9":{"streamID":"\#(named.returnStreamID)","label":"Regie"}}"#),
                  ignoring: [named.returnStreamID])
check(withReturn.guests.map(\.streamID) == ["s1"], "return feed left out of the guest list")

// LIVE: the guest's sound stays open whatever the picture shows; it follows the guest, not the slot
var live = GuestCall()
live.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna"},"u2":{"streamID":"s2","label":"Ben"}}"#))
check(live.guest("s1")?.live == false, "not live by default")
live.assign("s1", slot: 2)
live.setLive("s1", true)
live.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna"},"u2":{"streamID":"s2","label":"Ben"}}"#))
check(live.guest("s1")?.live == true && live.guest("s2")?.live == false, "live kept across updates, only that guest")
check(live.liveSlots == [2], "the slot of a live guest is live (\(live.liveSlots))")
live.assign("s1", slot: 1)
check(live.liveSlots == [1], "live moves with the guest")
live.unassign("s1")
check(live.liveSlots.isEmpty && live.guest("s1")?.live == false, "off the inputs: no live slot, LIVE off (back in the green room)")
live.setLive("s1", false)
live.assign("s1", slot: 1)
check(live.liveSlots.isEmpty, "LIVE off")

// LIVE ends when the guest leaves the input (back to the green room, or another guest takes the slot)
var lv = GuestCall()
lv.update(details: details(#"{"u1":{"streamID":"a","label":"A"},"u2":{"streamID":"b","label":"B"}}"#))
lv.assign("a", slot: 1); lv.setLive("a", true)
lv.unassign("a")
check(lv.guest("a")?.live == false && lv.guest("a")?.stage == .greenRoom, "back to the green room: LIVE off")
lv.assign("a", slot: 1); lv.setLive("a", true); lv.assign("b", slot: 1)
check(lv.guest("a")?.live == false, "slot taken over: the guest who leaves is no longer LIVE")

// Invitation: the guest's name is filled in; without a name the guest types it
let inv = URLComponents(url: room.guestLink(named: " Anna de Vries "), resolvingAgainstBaseURL: false)!
check(inv.queryItems?.first { $0.name == "label" }?.value == "Anna de Vries", "invite: name filled in (\(inv))")
check(room.guestLink(named: "") == room.guestLink, "invite without a name = the plain guest link")

// The local return server (GuestReturn.swift): only GET /<token>/<file>; malformed requests never crash it
let tok = "abcdefghijkmnpqrstuvwxyz"
func route(_ s: String) -> GuestReturnRoute { GuestReturnRoute.parse(Data(s.utf8), token: tok) }
check(route("GET /\(tok)/return.html?room=x&password=y HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n") == .page, "page with its query")
check(route("GET /\(tok)/video.mjpg?t=1 HTTP/1.1\r\n") == .video, "video")
check(route("GET /\(tok)/audio.pcm HTTP/1.1\r\n") == .audio, "audio")
check(route("GET /\(tok)/status.json?t=5 HTTP/1.1\r\n") == .status, "status")
check(route("GET /\(tok)/return.html") == .incomplete, "request line not finished: read more")
check(route("") == .incomplete, "nothing yet: read more")
check(route("GET /wrongtoken/return.html HTTP/1.1\r\n") == .notFound, "wrong token")
check(route("GET /return.html HTTP/1.1\r\n") == .notFound, "no token")
check(route("GET /\(tok) HTTP/1.1\r\n") == .notFound, "token without a file")
check(route("GET /\(tok)/../etc/passwd HTTP/1.1\r\n") == .notFound, "path traversal")
check(route("GET /\(tok)/%2e%2e/return.html HTTP/1.1\r\n") == .notFound, "encoded traversal")
check(route("POST /\(tok)/return.html HTTP/1.1\r\n") == .notFound, "only GET")
check(route("GET\r\n") == .notFound, "method only")
check(route("\r\n") == .notFound, "empty request line")
check(route(" \r\n") == .notFound, "blank request line")
check(route("GET  HTTP/1.1\r\n") == .notFound, "empty target")
check(route("GET ? HTTP/1.1\r\n") == .notFound, "target is only ?")
check(route("GET /\(tok)/return.html?\r\n") == .notFound, "no version")
check(route("GET /\(tok)/return.html HTTP/1.1 extra\r\n") == .notFound, "too many parts")
check(GuestReturnRoute.parse(Data([0x47, 0x45, 0x54, 0x20, 0xff, 0xfe, 0x0d, 0x0a]), token: tok) == .notFound, "invalid UTF-8")
check(GuestReturnRoute.parse(Data(repeating: 0x41, count: GuestReturnRoute.maxRequest), token: tok) == .notFound, "no line end in 8 KB: refused")
check(GuestReturnRoute.parse(Data(("GET /" + String(repeating: "a", count: 9000) + " HTTP/1.1\r\n").utf8), token: tok) == .notFound, "huge request line refused")
check(GuestReturnRoute.parse(Data("GET /\(tok)/return.html HTTP/1.1\r\n".utf8).dropFirst(0), token: tok) == .page, "data slice")
let sliced = Data("xxGET /\(tok)/audio.pcm HTTP/1.1\r\n".utf8).dropFirst(2)
check(GuestReturnRoute.parse(sliced, token: tok) == .audio, "a Data slice with a non-zero start index")
check(GuestReturnRoute.parse(Data("GET /x/return.html HTTP/1.1\r\n".utf8), token: "") == .notFound, "empty token never matches")
check(GuestReturnRoute.parse(Data("GET //return.html HTTP/1.1\r\n".utf8), token: "") == .notFound, "empty token: // refused")
// random garbage never crashes
var rng = SystemRandomNumberGenerator()
for _ in 0..<20000 {
    let n = Int.random(in: 0..<64, using: &rng)
    let bytes = (0..<n).map { _ in [UInt8(0x20), 0x0d, 0x0a, 0x2f, 0x3f, 0x47, 0x45, 0x54, 0x61, UInt8.random(in: 0...255, using: &rng)].randomElement(using: &rng)! }
    _ = GuestReturnRoute.parse(Data(bytes), token: tok)
}
check(GuestRoom.random(24).count == 24, "token length")

// a still return picture: encoded once, and again after the server is stopped and started
do {
    final class Picture {}
    let still = Picture()
    var last = GuestReturnLastPicture()
    check(last.isNew(still), "still: first time encoded")
    check(!last.isNew(still), "still: not encoded twice")
    last.forget()                                     // server stopped
    check(last.isNew(still), "still: encoded again after a restart (was black)")
}

if failures == 0 { print("guestcall: all checks passed") } else { print("guestcall: \(failures) failed"); exit(1) }
