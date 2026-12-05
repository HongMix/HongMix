// Standalone check of the Guest Call logic (bash tests/guestcall/run.sh).
import Foundation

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

// A guest on an input keeps that slot while connected; leaving removes them and frees the slot
call.assign("s1", slot: 3)
call.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna B."}}"#))
check(call.guest("s1")?.stage == .onInput(3) && call.guest("s1")?.label == "Anna B.", "stays on input, name change followed")
call.update(details: details("{}"))
check(call.guests.isEmpty && call.streamID(onSlot: 3) == nil, "guest left: gone, slot free")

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
live.setLive("s1", true)
live.update(details: details(#"{"u1":{"streamID":"s1","label":"Anna"},"u2":{"streamID":"s2","label":"Ben"}}"#))
check(live.guest("s1")?.live == true && live.guest("s2")?.live == false, "live kept across updates, only that guest")
live.assign("s1", slot: 2)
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

if failures == 0 { print("guestcall: all checks passed") } else { print("guestcall: \(failures) failed"); exit(1) }
