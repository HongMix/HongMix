import Foundation
// Phone intercom: who may what, who hears whom, broken and hostile messages, ATEM and TSL bytes.
var fails = 0, count = 0
func check(_ ok: Bool, _ what: String) { count += 1; if !ok { fails += 1; print("FAIL:", what) } }
let t0 = Date(timeIntervalSince1970: 1_000_000)
func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

/// A phone: does the greeting as the page does.
final class Phone {
    let peer: String, dev: String
    var inbox: [[String: Any]] = []
    var dropped = false
    init(_ p: String, dev: String? = nil) { peer = p; self.dev = dev ?? "device-" + p + "-0000" }
}
let bind = "sha-256 aa:bb:cc:dd:ee:ff|sha-256 11:22:33:44:55:66"      // both certificates of a connection
final class World {
    var room: IntercomRoom
    var phones: [String: Phone] = [:]
    var rings = 0, macAnswered = 0, changed = 0, pictures: [String: Bool] = [:]
    init(_ d: IntercomDoc) { room = IntercomRoom(doc: d) }
    func run(_ out: [IntercomRoom.Out]) {
        for o in out {
            switch o {
            case .send(let p, let m): check(JSONSerialization.isValidJSONObject(m), "message can be sent as JSON"); phones[p]?.inbox.append(m)
            case .drop(let p): phones[p]?.dropped = true
            case .picture(let p, let f): pictures[p] = f
            case .ring: rings += 1
            case .answered: macAnswered += 1
            case .changed: changed += 1
            case .join: break
            }
        }
    }
    func say(_ p: Phone, _ m: [String: Any], at: Date = t0) { run(room.receive(p.peer, json(m), now: at)) }
    @discardableResult func join(_ p: Phone, _ seat: IntercomSeat?, director: Bool = false, secret: String? = nil, extra: [String: Any] = [:], enter: Bool = true, at: Date = t0) -> Bool {
        phones[p.peer] = p
        run(room.opened(p.peer, bind: bind, now: at))
        guard let hi = p.inbox.last, hi["t"] as? String == "hi", let n = hi["n"] as? String else { return false }
        let mine = "phone-nonce-123456", s = secret ?? seat?.secret ?? (director ? room.doc.directorSecret : room.doc.openSecret)
        var m: [String: Any] = ["t": "hello", "v": 1, "as": seat?.id.uuidString ?? (director ? "dir" : "open"), "dev": p.dev, "n": mine,
                                "p": IntercomDoc.proof(s, "p|\(n)|\(mine)|\(p.dev)|\(bind)")]
        m.merge(extra) { $1 }
        say(p, m, at: at)
        guard let w = p.inbox.last(where: { $0["t"] as? String == "welcome" }) else { return false }
        check(w["p"] as? String == IntercomDoc.proof(s, "m|\(mine)|\(n)|\(bind)"), "the Mac proves itself")
        if enter { say(p, ["t": "enter"], at: at) }
        return true
    }
}
func last(_ p: Phone) -> String { (p.inbox.last?["c"] ?? p.inbox.last?["why"] ?? p.inbox.last?["t"]) as? String ?? "" }

var doc = IntercomDoc()
let inputID = UUID()
let dirSeat = IntercomSeat(number: nil, role: "Director", name: "Dir", director: true)
let one = IntercomSeat(number: 1, role: "Camera 1", name: "One", source: .input(inputID))
let two = IntercomSeat(number: 2, role: "Camera 2", name: "Two", source: .atem(5))
let three = IntercomSeat(number: 3, role: "Camera 3", source: .tsl(7))
doc.seats = [one, two, three, dirSeat]
func k(_ s: IntercomSeat) -> String { "s:" + s.id.uuidString }

// Project data: there and back, broken, from a later version
do {
    let back = try! JSONDecoder().decode(IntercomDoc.self, from: JSONEncoder().encode(doc))
    check(back == doc, "the project keeps seats, sources and secrets")
    let odd = #"{"room":"x","seats":[{"number":"two","role":5,"source":"moon"},{"number":4000,"role":"A\u0000B\nC"}],"later":1}"#
    let d = try? JSONDecoder().decode(IntercomDoc.self, from: Data(odd.utf8))
    check(d?.seats.count == 2 && d?.seats.allSatisfy { $0.number == nil && $0.source == .manual } == true, "odd data opens, without the odd parts")
    check((d?.room.count ?? 0) >= 16, "a short room name is replaced")
    check(d?.seats[1].role == "A B C", "control characters leave a role")
    check(IntercomDoc.clean(String(repeating: "가", count: 50)).count == 16, "names end at 16 characters")
    check(IntercomDoc.clean("a\u{202E}b") == "ab", "direction marks leave a name")
}

// Coming in
do {
    let w = World(doc), a = Phone("a")
    check(w.join(a, one), "the seat's link gets in")
    check(w.room.person(on: one.id)?.peer == "a", "on its seat")
    check(w.room.people["a"]?.director == false, "a camera link gives no director rights")
    let b = Phone("b")
    check(!w.join(b, two, secret: "wrongwrongwrongwrong") && last(b) == "link" && b.dropped, "a wrong secret stays out")
    let c = Phone("c")
    check(!w.join(c, two, extra: ["v": 2]) && last(c) == "ver", "another version is told to reload")
    let e = Phone("e")
    check(!w.join(e, two, extra: ["as": UUID().uuidString]) && last(e) == "link", "an unknown seat stays out")
    let o = Phone("o")
    check(w.join(o, nil, enter: false), "the anyone link gets in")
    check(w.room.people["o"]?.seat == nil && w.room.people["o"]?.director == false, "without a seat, without rights")
    w.say(o, ["t": "me", "seat": dirSeat.id.uuidString, "name": "x"])
    check(last(o) == "taken" && w.room.people["o"]?.seat == nil, "the anyone link cannot take the director's seat")
    w.say(o, ["t": "me", "seat": one.id.uuidString]); check(last(o) == "taken", "a seat in use is taken")
    w.say(o, ["t": "me", "seat": three.id.uuidString, "name": "New\u{0007}"])
    check(w.room.people["o"]?.seat == three.id && w.room.seat(three.id)?.name == "New", "a free seat and a clean name")
    let a2 = Phone("a2")
    check(!w.join(a2, one) && last(a2) == "used" && a2.dropped && !a.dropped, "a number in use cannot be taken by a second phone")
    // no proof in time
    let s = Phone("s"); w.phones["s"] = s
    w.run(w.room.opened("s", bind: bind, now: t0)); w.run(w.room.tick(now: t0 + 11)); check(s.dropped, "silent after the greeting: dropped")
    for i in 0..<60 { let p = Phone("f\(i)"); w.phones[p.peer] = p; w.run(w.room.opened(p.peer, bind: bind, now: t0)) }
    check(w.phones.values.filter { $0.peer.hasPrefix("f") && $0.dropped }.count == 20, "at most 40 wait at the door")
    let r = Phone("r"); w.phones["r"] = r
    w.say(r, ["t": "talk", "to": ["all"]]); w.say(r, ["t": "me", "num": 9]); w.say(r, ["t": "enter"])
    check(w.room.people["r"] == nil && r.inbox.isEmpty, "nothing works before the greeting")
}
do {        // full
    var big = IntercomDoc(); big.seats = (1...20).map { IntercomSeat(number: $0, role: "C\($0)") }
    let w = World(big); var inn = 0
    for (i, s) in big.seats.enumerated() where w.join(Phone("p\(i)"), s) { inn += 1 }
    check(inn == IntercomRoom.maxPeople - IntercomRoom.directorPlaces, "14 cameras, no more")
    let d = Phone("dd"); check(w.join(d, nil, director: true), "a director still gets in")
    // the same phone from another network, while everything is full
    let back = Phone("p0-new", dev: w.phones["p0"]!.dev); check(w.join(back, big.seats[0], at: t0 + 3) && w.room.people["p0-new"]?.seat == big.seats[0].id, "a phone that comes back gets in when full")
}

// Who hears whom
do {
    let w = World(doc), a = Phone("a"), b = Phone("b"), d = Phone("d")
    w.join(a, one); w.join(b, two); w.join(d, dirSeat)
    check(w.room.people["d"]?.director == true, "the director's link gives the rights")
    check(w.room.mix(for: "mac").isEmpty && w.room.mix(for: "a").isEmpty, "quiet at first")
    w.say(a, ["t": "talk", "to": ["dir"]])
    check(w.room.gain(from: "a", to: "mac") == 1 && w.room.gain(from: "a", to: "d") == 1, "to the director: the Mac and the director's phone")
    check(w.room.gain(from: "a", to: "b") == 0 && w.room.gain(from: "a", to: "a") == 0, "not to other cameras, not to oneself")
    check(w.room.speaking(to: "mac") == ["One"], "the window says who")
    w.say(a, ["t": "talk", "to": ["mac", k(dirSeat), "s:nobody"]])
    check(w.room.people["a"]?.ear.talk == [], "a camera reaches directors only together")
    w.say(a, ["t": "talk", "to": ["all"]]); check(w.room.gain(from: "a", to: "b") == 1, "everyone reaches cameras")
    w.say(a, ["t": "talk", "to": []])
    w.say(d, ["t": "talk", "to": [k(two)]])
    check(w.room.gain(from: "d", to: "b") == 1 && w.room.gain(from: "d", to: "a") == 0 && w.room.gain(from: "d", to: "mac") == 0, "a director talks to one number")
    w.room.mac.talk = [k(one)]; check(w.room.gain(from: "mac", to: "a") == 1 && w.room.gain(from: "mac", to: "b") == 0, "the window talks to one number")
    w.room.mac.micOff = true; check(w.room.gain(from: "mac", to: "a") == 0, "microphone off"); w.room.mac.micOff = false
    w.say(a, ["t": "row", "k": "dir", "vol": 0]); check(w.room.gain(from: "mac", to: "a") == 0, "volume 0 is silent")
    w.say(a, ["t": "row", "k": "dir", "vol": 100]); check(w.room.gain(from: "mac", to: "a") > 1, "louder than sent")
    w.say(a, ["t": "row", "k": "dir", "vol": 100_000]); check(w.room.people["a"]?.ear.row("dir").vol == 100, "volume ends at 100")
    w.say(a, ["t": "row", "k": "dir", "on": false]); check(w.room.gain(from: "mac", to: "a") == 0, "listening off")
    w.say(a, ["t": "row", "k": "dir", "on": true, "vol": 75])
    w.say(a, ["t": "mute", "snd": true]); check(w.room.mix(for: "a").isEmpty, "all sound off")
    w.say(a, ["t": "mute", "snd": false])
    w.say(a, ["t": "row", "k": "pgm", "on": true, "vol": 75])
    check(abs((w.room.mix(for: "a")["pgm"] ?? 0) - IntercomRoom.duck) < 0.001, "program sound is lower while someone speaks")
    w.room.mac.talk = []; check(w.room.mix(for: "a")["pgm"] == 1, "and comes back")
    check(w.room.mix(for: "mac")["pgm"] == nil, "the window has no program sound")
    check(w.room.state(for: "a")?["pgm"] == nil, "Master: phones use their own word for it")
    w.room.programName = "Bus A"; check(w.room.state(for: "a")?["pgm"] as? String == "Bus A", "a bus: phones show its name"); w.room.programName = ""
    // dropped with an open key
    w.say(a, ["t": "talk", "to": ["dir"]]); w.room.closed("a", now: t0)
    check(w.room.gain(from: "a", to: "mac") == 0 && w.room.person(on: one.id)?.gone != nil, "dropped: silent, shown as lost")
    let back = Phone("a9", dev: a.dev); check(w.join(back, one, enter: false), "the same phone returns")
    let p = w.room.people["a9"]
    check(p?.entered == true && p?.seat == one.id && p?.ear.row("pgm").on == true && p?.ear.talk == [], "with its seat and volumes, never with an open key")
}

// Calls
do {
    let w = World(doc), a = Phone("a"), b = Phone("b"), d = Phone("d")
    w.join(a, one); w.join(b, two); w.join(d, dirSeat)
    w.say(a, ["t": "call", "to": "dir"])
    check(w.rings == 1 && w.room.mac.call != nil && last(d) == "called" && last(b) != "called", "a call to the director rings at the Mac and the director's phone")
    let r = w.room.macAnswer(); check(r?.key == k(one), "answering opens the caller's key"); w.run(r?.out ?? [])
    check(last(a) == "answered" && w.room.mac.call == nil, "the caller hears it")
    w.say(a, ["t": "call", "to": "dir"], at: t0 + 0.1); check(w.rings == 1, "not faster than two a second")
    w.run(w.room.macCall("all", now: t0)); check(last(a) == "called" && last(b) == "called", "call everyone")
    let id = w.room.people["b"]?.ear.call?.id ?? -1
    w.say(b, ["t": "answer", "id": id + 100]); check(w.macAnswered == 0, "an answer to another call does nothing")
    w.say(b, ["t": "answer", "id": id]); check(w.macAnswered == 1, "the Mac hears the answer")
    for p in [a, b, d] { w.say(p, ["t": "ping"], at: t0 + 60) }
    w.run(w.room.tick(now: t0 + 61)); check(w.room.people["a"] != nil && w.room.people["a"]?.ear.call == nil, "a call ends after a minute")
    // two callers at once: neither is lost
    w.say(a, ["t": "call", "to": "dir"], at: t0 + 70); w.say(b, ["t": "call", "to": "dir"], at: t0 + 71)
    check(w.room.macCalls.count == 2 && w.room.macAnswer("s:nobody") == nil, "two callers wait")
    let first = w.room.macAnswer(k(one)); check(first?.key == k(one) && w.room.macCalls.count == 1, "the first caller can be answered by number"); w.run(first?.out ?? [])
    check(w.room.mac.call.map { w.room.answerKey($0, for: "mac") } == k(two), "the other one still waits")
    w.room.macClear(k(one)); check(w.room.macCalls.count == 1, "clearing someone else changes nothing")
    let quiet = b.inbox.count; w.room.macClear(k(two)); check(w.room.macCalls.isEmpty && b.inbox.count == quiet, "cleared without an answer")
    w.say(a, ["t": "call", "to": "dir"], at: t0 + 80); w.say(a, ["t": "call", "to": "dir"], at: t0 + 82); check(w.room.macCalls.count == 1, "one person is one call")
    for p in [a, b, d] { w.say(p, ["t": "ping"], at: t0 + 149) }
    w.run(w.room.tick(now: t0 + 150)); check(w.room.people["a"] != nil && w.room.macCalls.isEmpty, "calls to the window end after a minute")
    w.say(a, ["t": "call", "to": k(two)], at: t0 + 151); check(w.room.people["b"]?.ear.call.map { w.room.answerKey($0, for: "b") } == k(one) && w.room.macCalls.isEmpty, "a camera calls one other camera, and only that one")
}

// Talk keys held from Companion: a lost release closes them
do {
    var h = IntercomHolds()
    h.renew("a", now: 0); h.renew("b", now: 0); h.renew("a", now: 2)
    check(h.expired(now: 2.9).isEmpty, "held keys stay open")
    check(h.expired(now: 3) == ["b"] && h.expired(now: 4.9).isEmpty, "a key that is not renewed closes after 3 s")
    h.drop("a"); check(h.expired(now: 100).isEmpty && h.isEmpty, "a released key is forgotten")
    h.renew("a", now: 0); h.clear(); check(h.isEmpty, "mute and end forget every key")
}

// Numbers
do {
    let w = World(doc), a = Phone("a"), d = Phone("d")
    w.join(a, one); w.join(d, dirSeat)
    w.say(a, ["t": "me", "num": 2]); check(last(a) == "dup", "a number that exists")
    for bad: Any in [0, -1, 1000, "7", 1.5e30, true] as [Any] { w.say(a, ["t": "me", "num": bad]); if !(bad is Bool) { check(last(a) == "num", "not a number: \(bad)") } }
    w.say(a, ["t": "me", "num": 7, "role": "Jib"]); check(w.room.seat(one.id)?.number == 7 && w.room.seat(one.id)?.role == "Jib", "number and role from the phone")
    w.room.tallies[one.id] = .program
    w.say(a, ["t": "me", "num": 8]); check(w.room.seat(one.id)?.number == 7 && w.room.asks.count == 1, "on air: asked first")
    let id = w.room.asks.first?.id ?? -1
    w.say(a, ["t": "decide", "id": id, "ok": true]); check(w.room.seat(one.id)?.number == 7, "a camera cannot say yes to itself")
    w.say(d, ["t": "decide", "id": id, "ok": false]); check(last(a) == "kept" && w.room.seat(one.id)?.number == 7, "the director keeps it")
    w.say(a, ["t": "me", "num": 8]); w.run(w.room.decide(w.room.asks.first?.id ?? -1, true)); check(w.room.seat(one.id)?.number == 8, "the window allows it")
    do { try w.room.addSeat(IntercomSeat(number: 2, role: "x")); check(false, "double number") } catch { check(error as? IntercomRoom.EditError == .duplicate, "double number refused") }
    w.run(w.room.removeSeat(one.id)); check(last(a) == "link" && w.room.people["a"] == nil, "a deleted seat's link is dead")
    w.run(w.room.renewLink(.seat(dirSeat.id))); check(last(d) == "link", "a new link ends the old one")
}

// What phones are told
do {
    let w = World(doc), a = Phone("a"), d = Phone("d")
    w.join(a, one); w.join(d, dirSeat)
    w.room.tallies = [one.id: .program, two.id: .preview, three.id: .unknown]
    let cam = w.room.state(for: "a")!, dir = w.room.state(for: "d")!
    check((cam["me"] as? [String: Any])?["tally"] as? String == "p", "own tally")
    let seats = cam["seats"] as? [[String: Any]] ?? []
    check(!seats.isEmpty && seats.allSatisfy { $0["tally"] == nil } && cam["ask"] == nil && cam["pic"] as? Bool == true, "a camera gets no other tally and no questions")
    let ds = dir["seats"] as? [[String: Any]] ?? []
    check(ds.first { $0["num"] as? Int == 2 }?["tally"] as? String == "n", "a director sees all tallies")
    let text = String(decoding: json(dir) + json(cam), as: UTF8.self)
    check(![doc.key, doc.openSecret, one.secret, dirSeat.secret].contains { text.contains($0) }, "no secret in a state")
    w.room.pictureForAll = false
    check(w.room.state(for: "a")!["pic"] as? Bool == false && w.room.state(for: "d")!["pic"] as? Bool == true, "directors only: the camera is told")
    w.say(a, ["t": "pic", "on": true]); check(w.pictures["a"] == nil && last(a) == "nopic", "directors only: refused for a camera")
    w.say(d, ["t": "pic", "on": true]); check(w.pictures["d"] == true, "a picture for the director")
    w.room.pictureForAll = true
    w.say(a, ["t": "pic", "on": true]); check(w.pictures["a"] == true && w.room.people["d"]?.picture == true, "everyone: both watch")
    w.say(d, ["t": "pic", "f": "n"]); w.say(d, ["t": "pic", "on": "yes"]); check(w.room.people["d"]?.picture == true, "there is no other picture to ask for")
    w.run(w.room.pictureOff("d", "slow")); check(last(d) == "slow" && w.pictures["d"] == false && w.room.people["d"]?.picture == false && w.room.people["a"]?.picture == true, "slow line: only that phone's picture goes")
    w.room.pictureAllowed = false; w.say(d, ["t": "pic", "on": true], at: t0 + 2); check(last(d) == "nopic", "switched off in HongMix: for nobody")
    w.run(w.room.end()); check(last(a) == "end" && a.dropped && w.room.people.isEmpty, "the end is told to everyone")
}

// Three kinds of links: what each may do is decided by its secret, whatever the phone says
do {
    let w = World(doc), a = Phone("a"), b = Phone("b"), d1 = Phone("d1"), d2 = Phone("d2")
    w.join(a, nil, enter: false)
    let l = w.room.state(for: "a")!
    check((l["seats"] as? [[String: Any]])?.count == 3 && !String(decoding: json(l), as: UTF8.self).contains(dirSeat.id.uuidString), "the shared link does not even list a director's place")
    w.say(a, ["t": "me", "seat": dirSeat.id.uuidString]); check(last(a) == "taken" && w.room.people["a"]?.seat == nil, "shared link: no director's place")
    w.say(a, ["t": "me", "seat": one.id.uuidString, "director": true, "dir": true]); w.say(a, ["t": "enter"])
    check(w.room.people["a"]?.seat == one.id && w.room.people["a"]?.director == false, "saying so gives no rights")
    for r in ["감독", "Director", "DIRECTOR ", "\u{200B}director"] { w.say(a, ["t": "me", "role": r]); check(last(a) == "dir" && w.room.seat(one.id)?.role == "Camera 1", "nobody can call themselves director: \(r)") }
    w.say(a, ["t": "me", "role": "카메라 감독"]); check(w.room.seat(one.id)?.role == "카메라 감독", "camera director is a role like any other")
    let x = Phone("x"); check(!w.join(x, nil, extra: ["as": "dir"]) && last(x) == "link", "shared secret as a director link: refused")
    let y = Phone("y"); check(!w.join(y, nil, extra: ["as": dirSeat.id.uuidString]) && last(y) == "link", "shared secret as a number's link: refused")
    // two phones tap the same number at the same moment
    w.join(b, nil, enter: false); let c = Phone("c"); w.join(c, nil, enter: false)
    w.say(b, ["t": "me", "seat": two.id.uuidString]); w.say(c, ["t": "me", "seat": two.id.uuidString])
    check(w.room.people["b"]?.seat == two.id && last(c) == "taken" && w.room.people["c"]?.seat == nil, "one wins, the other is told at once")
    check((w.room.state(for: "c")!["seats"] as? [[String: Any]])?.first { $0["num"] as? Int == 2 }?["free"] as? Bool == false, "and sees it is taken")
    // directors
    check(w.join(d1, nil, director: true) && w.join(d2, nil, director: true), "several directors")
    let s1 = w.room.people["d1"]?.seat, s2 = w.room.people["d2"]?.seat
    check(s1 == dirSeat.id && s2 != nil && s1 != s2 && w.room.people["d2"]?.director == true && w.room.seat(s2)?.role == "Director 2", "each with a place of its own")
    w.say(d2, ["t": "talk", "to": [k(one)]]); check(w.room.gain(from: "d2", to: "a") == 1 && w.room.gain(from: "d2", to: "b") == 0, "the second director talks to one number")
    // renewing one kind leaves the others
    w.run(w.room.renewLink(.director)); check(last(d1) == "link" && last(d2) == "link" && !a.dropped && !b.dropped, "new director link: only directors leave")
    let old = Phone("d3"); check(!w.join(old, nil, secret: doc.directorSecret, extra: ["as": "dir"]) && last(old) == "link", "the old one is worthless")
    let d4 = Phone("d4"); w.join(d4, nil, director: true); w.run(w.room.renewLink(.crew)); check(a.dropped && b.dropped && !d4.dropped, "new shared link: only cameras leave")
    // a seat becomes a director's place while a camera sits on it
    let e = Phone("e"); w.join(e, nil, enter: false, at: t0); w.say(e, ["t": "me", "seat": three.id.uuidString]); w.say(e, ["t": "enter"])
    var s = w.room.seat(three.id)!; s.director = true; try! w.room.updateSeat(s)
    check(w.room.people["e"]?.seat == nil && w.room.people["e"]?.director == false && w.room.people["e"]?.entered == false, "a camera does not become director with its seat")
    // nobody changes numbers on phones
    w.room.doc.phoneEdit = false
    let f = Phone("f"); w.join(f, nil, enter: false); w.say(f, ["t": "me", "seat": one.id.uuidString, "name": "F"]); w.say(f, ["t": "enter"])
    check(w.room.people["f"]?.seat == one.id && w.room.seat(one.id)?.name == "F", "locked: coming in still works")
    w.say(f, ["t": "me", "num": 77]); check(last(f) == "locked" && w.room.seat(one.id)?.number == 1, "locked: no other number")
    w.say(f, ["t": "me", "seat": two.id.uuidString]); check(last(f) == "locked" && w.room.people["f"]?.seat == one.id, "locked: no other place")
    w.say(d4, ["t": "me", "role": "Show caller"]); check(w.room.seat(w.room.people["d4"]?.seat)?.role == "Show caller", "a director still can")
}

// Camera to camera: only the two of them
do {
    let w = World(doc), a = Phone("a"), b = Phone("b"), c = Phone("c"), d = Phone("d")
    w.join(a, one); w.join(b, two); w.join(c, three); w.join(d, dirSeat)
    func heard(by l: String) -> [String] { w.room.mix(for: l).keys.sorted() }
    w.say(a, ["t": "talk", "to": [k(three)]])
    check(heard(by: "c") == ["a"] && heard(by: "b").isEmpty && heard(by: "d").isEmpty && heard(by: "mac").isEmpty && heard(by: "a").isEmpty, "1 to 3: heard by 3 only")
    check(w.room.speaking(to: "c") == ["One"] && w.room.speaking(to: "b").isEmpty && w.room.speaking(to: "mac").isEmpty, "and shown to 3 only")
    func talks(_ l: String) -> Bool { (w.room.state(for: l)!["seats"] as? [[String: Any]])?.first { $0["num"] as? Int == 1 }?["talk"] as? Bool == true }
    check(talks("c") && !talks("b"), "2 does not learn that 1 talks to someone else")
    w.say(c, ["t": "talk", "to": [k(one)]]); check(heard(by: "a") == ["c"] && heard(by: "c") == ["a"] && heard(by: "b").isEmpty && heard(by: "mac").isEmpty, "both at once")
    w.say(c, ["t": "row", "k": k(one), "on": false]); check(heard(by: "c").isEmpty, "3 stops listening to 1"); w.say(c, ["t": "row", "k": k(one), "on": true, "vol": 0]); check(heard(by: "c").isEmpty, "or turns 1 down")
    w.say(c, ["t": "row", "k": k(one), "vol": 75]); w.say(a, ["t": "talk", "to": [k(three), "dir"]]); check(heard(by: "c") == ["a"] && heard(by: "mac") == ["a"] && heard(by: "b").isEmpty, "to 3 and the director together")
    w.say(a, ["t": "talk", "to": []]); w.say(a, ["t": "call", "to": k(three)])
    check(w.rings == 0 && last(c) == "called" && last(b) != "called" && last(d) != "called", "1 calls 3: only 3 rings")
    let call = w.room.state(for: "c")!["call"] as? [String: Any]; check(call?["k"] as? String == k(one) && call?["num"] as? Int == 1, "the answer bar opens the key to 1")
    w.say(c, ["t": "answer", "id": call?["id"] ?? -1]); check(last(a) == "answered", "1 hears that 3 answered")
    w.say(a, ["t": "call", "to": k(dirSeat)], at: t0 + 2); check(last(d) != "called", "no way around to one single director")
    w.run(w.room.removeSeat(three.id)); check(w.room.gain(from: "a", to: "c") == 0 && w.room.people["c"] == nil, "3 is deleted: silent")
}

// From one network to the other: the old connection dies without a word
do {
    let w = World(doc), a = Phone("a"), b = Phone("b")
    w.join(a, nil, enter: false); w.say(a, ["t": "me", "seat": two.id.uuidString]); w.say(a, ["t": "enter"]); w.join(b, one)
    w.say(a, ["t": "talk", "to": ["all"]]); w.say(a, ["t": "row", "k": "dir", "vol": 33]); w.say(a, ["t": "pic", "on": true])
    check(w.room.gain(from: "a", to: "b") == 1, "2 talks to everyone")
    for t in 1...3 { w.say(b, ["t": "ping", "i": t], at: t0 + Double(t)); w.run(w.room.tick(now: t0 + Double(t))) }
    check(w.room.gain(from: "a", to: "b") == 1, "a hiccup of 3 s closes nothing")
    w.say(b, ["t": "ping", "i": 4], at: t0 + 4); w.run(w.room.tick(now: t0 + 4)); check(w.room.gain(from: "a", to: "b") == 0 && w.room.speaking(to: "mac").isEmpty, "nothing heard from 2 for 4 s: HongMix closes its microphone")
    // the same phone is back before the old connection is known to be dead
    let again = Phone("a'", dev: a.dev); check(w.join(again, nil, extra: ["seat": two.id.uuidString], enter: false, at: t0 + 5), "the phone is back")
    let p = w.room.people["a'"]
    check(p?.seat == two.id && p?.entered == true && p?.ear.talk == [] && p?.ear.row("dir").vol == 33 && a.dropped && w.room.people["a"] == nil, "same number, same volumes, talk off, no ghost")
    check(w.room.people.values.filter { $0.seat == two.id }.count == 1 && w.room.speaking(to: "b").isEmpty, "no second voice")
    w.say(a, ["t": "talk", "to": ["all"]], at: t0 + 5); check(w.room.people["a"] == nil && w.room.gain(from: "a", to: "b") == 0, "late words of the old connection do nothing")
    w.room.tallies[two.id] = .preview; check((w.room.state(for: "a'")!["me"] as? [String: Any])?["tally"] as? String == "n", "the tally of now")
    // lost, and a stranger with the shared link
    w.say(b, ["t": "ping", "i": 5], at: t0 + 13); w.run(w.room.tick(now: t0 + 14)); check(again.dropped && w.room.person(on: two.id)?.gone != nil, "silent for 9 s: lost")
    let thief = Phone("z"); w.join(thief, nil, extra: ["seat": two.id.uuidString], enter: false, at: t0 + 15); w.say(thief, ["t": "me", "seat": two.id.uuidString], at: t0 + 15)
    check(last(thief) == "taken" && w.room.people["z"]?.seat == nil, "a stranger cannot slip onto the number meanwhile")
    let late = Phone("a''", dev: a.dev); w.join(late, nil, enter: false, at: t0 + 20); check(w.room.people["a''"]?.seat == two.id, "its own phone can")
    w.room.closed("a''", now: t0 + 21); for t in 22...60 { w.say(b, ["t": "ping", "i": t], at: t0 + Double(t)); w.say(thief, ["t": "ping", "i": t], at: t0 + Double(t)); w.run(w.room.tick(now: t0 + Double(t))) }
    w.say(thief, ["t": "me", "seat": two.id.uuidString], at: t0 + 60); check(w.room.people["z"]?.seat == two.id, "after half a minute the number is free for a spare phone")
    w.say(b, ["t": "st", "away": true], at: t0 + 60); w.run(w.room.tick(now: t0 + 100)); check(!b.dropped, "a locked screen is not a lost phone")
    // 200 changes of network in a row
    var peer = b.dev; peer = "b"
    for i in 0..<200 {
        let n = Phone("b\(i)", dev: b.dev), t = t0 + 200 + Double(i) * 5
        w.join(n, one, enter: false, at: t); w.say(n, ["t": "talk", "to": ["all"]], at: t); peer = n.peer
        if i % 3 == 0 { w.room.closed(n.peer, now: t + 1) }
    }
    check(w.room.people.values.filter { $0.seat == one.id }.count == 1 && w.room.people[peer] != nil, "200 changes of network: still one phone, one number")
}

// Rubbish and floods
do {
    let w = World(doc), a = Phone("a"); w.join(a, one)
    let before = w.room.doc
    for s in ["", "null", "[]", "{", #"{"t":5}"#, #"{"t":"talk"}"#, #"{"t":"talk","to":"dir"}"#, #"{"t":"talk","to":[1,null,{}]}"#, #"{"t":"row","k":7}"#,
              #"{"t":"row","k":"dir","vol":"loud"}"#, #"{"t":"mute","mic":"yes"}"#, #"{"t":"me","seat":"nope"}"#, #"{"t":"decide","id":1,"ok":true}"#,
              #"{"t":"pic","f":"x"}"#, #"{"t":"pic","on":7}"#, #"{"t":"welcome","p":"x"}"#, #"{"t":"state","me":{"dir":true}}"#, #"{"t":"no","why":"end"}"#, #"{"t":"me","num":1e999}"#, #"{"t":"talk","to":["__proto__","s:","S:1"]}"#, #"{"t":"cut"}"#, #"{"t":"hello","v":1}"#, #"{"t":"st","dev":9}"#, "\u{0}\u{1}\u{2}"] {
        w.run(w.room.receive("a", Data(s.utf8), now: t0))
    }
    w.run(w.room.receive("a", json(["t": "me", "role": String(repeating: "x", count: 9000)]), now: t0))
    w.run(w.room.receive("nobody", json(["t": "talk", "to": ["all"]]), now: t0))
    var g = SystemRandomNumberGenerator()
    for _ in 0..<5000 { w.run(w.room.receive("a", Data((0..<Int.random(in: 0...80, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }), now: t0)) }
    check(w.room.doc == before && w.room.people["a"]?.ear.talk == [], "rubbish changes nothing")
    for i in 0..<500 { w.say(a, ["t": "row", "k": "dir", "vol": i % 2], at: t0 + 5) }
    w.say(a, ["t": "row", "k": "dir", "vol": 42], at: t0 + 5); check(w.room.people["a"]?.ear.row("dir").vol != 42, "a flood is cut off")
    w.say(a, ["t": "row", "k": "dir", "vol": 42], at: t0 + 8); check(w.room.people["a"]?.ear.row("dir").vol == 42, "and heard again afterwards")
}

// Names that want to be something else: kept as short plain text
do {
    let w = World(doc), a = Phone("a"); w.join(a, one)
    for (s, want) in [("<img src=x onerror=alert(1)>", "<img src=x onerr"), ("a\u{0}b\u{1b}[31m", "a b [31m"), ("\u{202E}kcatta", "kcatta"), ("line\nbreak", "line break"), (String(repeating: "e\u{301}\u{302}", count: 300), nil as String?)] as [(String, String?)] {
        w.say(a, ["t": "me", "name": s]); let n = w.room.seat(one.id)?.name ?? ""
        check(n.count <= 16 && n.unicodeScalars.count <= 64 && (want == nil || n == want), "name \(want ?? "of 900 marks")")
    }
    w.say(a, ["t": "st", "dev": String(repeating: "m", count: 399)]); check((w.room.people["a"]?.micName.count ?? 99) <= 40, "a microphone's name is short")
}

// Demo crew
do {
    var r = IntercomRoom.demo([(1, "Camera 1", "A", UUID()), (2, "Camera 2", "B", UUID())])
    check(r.connected.count == 2 && r.connected.allSatisfy { $0.demo && r.live($0) }, "the demo crew is in")
    _ = r.macCall("all", now: t0); check(r.demoAnswers(now: t0 + 1, after: 1.5).isEmpty && r.demoAnswers(now: t0 + 2, after: 1.5).count == 2, "and answers after a moment")
    r.demoTalk("demo-0", ["dir"]); check(r.speaking(to: "mac") == ["A"], "and speaks")
}

// ATEM
func be(_ n: Int) -> [UInt8] { [UInt8(n >> 8 & 255), UInt8(n & 255)] }
func atem(_ flag: UInt8, _ id: Int, _ body: [UInt8] = [], session: Int = 0x8001) -> [UInt8] {
    let n = 12 + body.count
    return [flag << 3 | UInt8(n >> 8)] + [UInt8(n & 255)] + be(session) + [0, 0, 0, 0, 0, 0] + be(id) + body
}
func cmd(_ name: String, _ b: [UInt8]) -> [UInt8] { be(b.count + 8) + [0, 0] + Array(name.utf8) + b }
func pad(_ s: String, _ n: Int) -> [UInt8] { Array(s.utf8.prefix(n)) + [UInt8](repeating: 0, count: max(0, n - s.utf8.count)) }
do {
    var s = ATEMSession(session: 0x1234)
    check(s.greeting.count == 20 && s.greeting[0] >> 3 == 2, "the greeting")
    check(s.tally(5, me: 0) == .unknown, "unknown before a connection")
    check(s.receive(atem(2, 0, [2, 0, 0, 0, 0, 0, 0, 0])).first.map { $0[0] >> 3 } == 16, "the hello is acknowledged")
    let names = cmd("_top", [2, 0, 0, 0]) + cmd("InPr", be(5) + pad("Jib", 20) + pad("JIB", 4)) + cmd("InPr", be(1) + pad("Cam 1", 20) + pad("C1", 4))
    check(s.receive(atem(1, 1, names)).first.map { [$0[4], $0[5]] } == be(1), "each packet is acknowledged with its number")
    check(s.tally(5, me: 0) == .unknown, "still unknown while loading")
    _ = s.receive(atem(1, 2, cmd("TlSr", be(2) + be(5) + [1] + be(1) + [2]) + cmd("PrgI", [1, 0] + be(1)) + cmd("PrvI", [1, 0] + be(5)) + cmd("InCm", [0, 0, 0, 0])))
    check(s.phase == .ready && s.names[5] == "Jib" && s.mixEffects == 2 && s.inputs.map(\.id) == [1, 5], "names and mix effects")
    check(s.tally(5, me: 0) == .program && s.tally(1, me: 0) == .preview && s.tally(9, me: 0) == .unknown, "tally as reported")
    check(s.tally(1, me: 2) == .program && s.tally(5, me: 2) == .preview && s.tally(3, me: 2) == .idle && s.tally(1, me: 1) == .unknown, "tally of one M/E")
    let both = s.receive(atem(1, 4, cmd("TlSr", be(1) + be(1) + [1])))
    check(both.isEmpty && s.tally(1, me: 0) == .preview, "a gap is not acknowledged and not used")
    _ = s.receive(atem(1, 3)); _ = s.receive(atem(1, 4, cmd("TlSr", be(1) + be(1) + [1]))); check(s.tally(1, me: 0) == .program, "sent again in order: used")
    let c = s.changes; check(s.receive(atem(5, 4, cmd("TlSr", be(1) + be(1) + [0]))).count == 1 && s.changes == c, "a repeated packet is acknowledged, not used twice")
    for bad: [UInt8] in [[], [8], Array(atem(1, 5).dropLast()), atem(1, 5) + [0], atem(1, 5, [0, 2, 0, 0]), atem(1, 6, [255, 255, 0, 0, 84, 108, 83, 114])] { _ = s.receive(bad) }
    _ = s.receive(atem(1, 7, cmd("TlSr", be(9999) + [1]) + cmd("InPr", [0]) + cmd("PrgI", [0]))); check(s.phase == .ready, "broken packets do no harm")
    var f = ATEMSession(); _ = f.receive(atem(2, 0, [3, 0, 0, 0, 0, 0, 0, 0])); check(f.phase == .full, "no free connection")
    var old = ATEMSession(); _ = old.receive(atem(2, 0, [2, 0, 0, 0, 0, 0, 0, 0])); _ = old.receive(atem(1, 1, cmd("TlIn", be(3) + [0, 1, 2]) + cmd("InCm", [0, 0, 0, 0])))
    check(old.tally(2, me: 0) == .program && old.tally(3, me: 0) == .preview && old.tally(1, me: 0) == .idle, "older switchers: by index")
    check(old.tally(.min, me: 0) == .unknown, "an odd number does not end the app")
    var g = SystemRandomNumberGenerator()
    for _ in 0..<20000 { _ = s.receive((0..<Int.random(in: 0...60, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }) }
    for i in 0..<5000 { var p = atem(1, i & 0x7FFF, cmd("TlSr", be(2) + be(5) + [1] + be(1) + [2])); p[Int.random(in: 12..<p.count, using: &g)] = UInt8.random(in: 0...255, using: &g); _ = s.receive(p) }
    var wrap = ATEMSession(); _ = wrap.receive(atem(2, 0, [2, 0, 0, 0, 0, 0, 0, 0]))
    for i in 1...0x8005 { _ = wrap.receive(atem(1, i & 0x7FFF)) }
    check(wrap.receive(atem(1, 6)).count == 1, "packet numbers go round")
}

// TSL
func le(_ n: Int) -> [UInt8] { [UInt8(n & 255), UInt8(n >> 8 & 255)] }
func v31(_ a: Int, _ c: UInt8, _ t: String) -> [UInt8] { [UInt8(0x80 + a), c] + Array(t.utf8.prefix(16)) + [UInt8](repeating: 32, count: max(0, 16 - t.utf8.count)) }
func v5(_ l: [(Int, Int, String)]) -> [UInt8] {
    let b: [UInt8] = [0, 0] + le(0) + l.flatMap { le($0.0) + le($0.1) + le($0.2.utf8.count) + Array($0.2.utf8) }
    return le(b.count) + b
}
func dle(_ m: [UInt8]) -> [UInt8] { [0xFE, 2] + m.flatMap { $0 == 0xFE ? [0xFE, 0xFE] : [$0] } }
do {
    check(TSLParser.datagram(v31(7, 0x31, "CAM 7")) == [TSLTally(address: 7, tally: .program, text: "CAM 7")], "3.1: on air and name")
    check(TSLParser.datagram(v31(7, 0x32, "")).first?.tally == .preview && TSLParser.datagram(v31(7, 0x30, "")).first?.tally == .idle, "3.1: next and idle")
    check(TSLParser.datagram(v31(7, 0x32, ""), redIsFirst: false).first?.tally == .program, "3.1: the other way round")
    check(TSLParser.datagram(v31(1, 1, "A") + v31(2, 2, "B")).map(\.address) == [1, 2], "3.1: two in one packet")
    let m = v5([(3, 1, "Three"), (254, 2 << 2, "X"), (5, 0, "")])
    check(TSLParser.datagram(m).map(\.tally) == [.program, .preview, .idle] && TSLParser.datagram(m).map(\.address) == [3, 254, 5], "5: several")
    var s = TSLStream(), got: [TSLTally] = []
    for b in [9, 9] + dle(m) + v31(4, 1, "FOUR") + [0xFE, 0x03] + dle(v5([(9, 3, "")])) { got += s.feed([b]) }
    check(got.map(\.address) == [3, 254, 5, 4, 9] && got.last?.tally == .program, "a stream cut into single bytes, with rubbish between")
    var g = SystemRandomNumberGenerator()
    for _ in 0..<20000 { let r = (0..<Int.random(in: 0...60, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }; _ = TSLParser.datagram(r); _ = s.feed(r) }
    var clean = TSLStream(); _ = clean.feed([UInt8](repeating: 0xFF, count: 20000)); check(clean.feed(v31(4, 1, "FOUR")).last?.address == 4, "rubbish does not block what follows")
}
// Who is silent and who is gone: ten minutes on air for every kind of sender, with the switch "unknown after 30 s" off and on
do {
    enum What { case say([UInt8]), open, close, cut }
    typealias Ev = (at: Double, host: String, conn: Int?, what: What)
    /// Address 1 at every asked second.
    func play(_ ev: [Ev], strict: Bool, _ ask: [Double], address: Int = 1) -> [IntercomTally?] {
        var w = TSLWatch(), now: [Int: IntercomTally] = [:], out: [IntercomTally?] = [], streams: [Int: TSLStream] = [:], i = 0, k = 0
        w.strict = strict; let ev = ev.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        for n in 0...Int(ask.max()! * 10) { let t = Double(n) / 10
            while i < ev.count, ev[i].at <= t { let e = ev[i]; i += 1
                switch e.what {
                case .open: w.opened(e.conn!, e.host, now: e.at)
                case .close: w.closed(e.conn!, clean: true, now: e.at)
                case .cut: w.closed(e.conn!, clean: false, now: e.at)
                case .say(let p): for (a, v) in w.hear(e.host, e.conn, e.conn.map { streams[$0, default: TSLStream()].feed(p) } ?? TSLParser.datagram(p), now: e.at) { now[a] = v.tally }
                } }
            if n % 10 == 0 { for (a, v) in w.tick(t) { now[a] = v.tally } }
            while k < ask.count, ask[k] <= t { out.append(now[address]); k += 1 }
        }
        return out
    }
    let v4 = { (a: Int, c: UInt8, t: String) in v31(a, c, t) + [0, 2, 0, 0] }, all = stride(from: 5.0, through: 600, by: 5).map { $0 }
    let kinds: [(String, (Int, Int) -> [UInt8])] = [("3.1", { v31($0, UInt8($1), "CAM") }), ("4", { v4($0, UInt8($1), "CAM") }), ("5", { v5([($0, $1, "CAM")]) })]
    for (name, m) in kinds {
        func u(_ at: Double, _ c: Int, _ host: String = "A") -> Ev { (at, host, nil, .say(m(1, c))) }
        func tcp(_ at: Double, _ id: Int, _ c: Int) -> Ev { (at, "A", id, .say(name == "5" ? dle(m(1, c)) : m(1, c))) }
        func t(_ at: Double, _ id: Int, _ w: What) -> Ev { (at, "A", id, w) }
        /// `off`, `on`: on air from the 5th second on for this long with the switch in that position (600 = all the time).
        func row(_ what: String, _ ev: [Ev], off: Double, on: Double) {
            for (strict, until) in [(false, off), (true, on)] {
                let r = play(ev, strict: strict, all), good = zip(all, r).allSatisfy { $0 <= until - 5 ? $1 == .program : $0 >= until + 5 ? $1 == .unknown : true }
                check(good, "\(name), switch \(strict ? "on" : "off"): \(what)")
            }
        }
        row("changes only (red, off, red)", [u(0, 1), u(1, 0), u(2, 1)], off: 600, on: 32)
        row("changes only, everything twice", [u(0, 1), u(0.02, 1), u(1, 0), u(1.02, 0), u(2, 1), u(2.02, 1)], off: 600, on: 32)
        row("every camera again on each change, last cut at 100 s", (0...25).map { u(Double($0) * 4, 1) }, off: 600, on: 130)
        row("says it every second", (0..<600).map { u(Double($0), 1) }, off: 600, on: 600)
        row("every 10 s", (0..<60).map { u(Double($0) * 10, 1) }, off: 600, on: 600)
        row("every second, cable out at 300 s", (0..<300).map { u(Double($0), 1) }, off: 600, on: 329)
        row("every second, started again on another machine at 300 s", (0..<600).map { u(Double($0), 1, $0 < 300 ? "A" : "B") }, off: 600, on: 600)
        let hold = [t(0, 1, .open), tcp(0, 1, 1), tcp(1, 1, 0), tcp(2, 1, 1)]
        row("TCP, changes only, stays connected", hold, off: 600, on: 32)
        row("TCP, changes only, closed properly after 10 idle s", hold + [t(12, 1, .close)], off: 600, on: 32)
        row("TCP, a connection for every change", [t(0, 1, .open), tcp(0, 1, 0), t(0.1, 1, .close), t(2, 2, .open), tcp(2, 2, 1), t(2.1, 2, .close)], off: 600, on: 32)
        let every: [Ev] = [t(0, 1, .open)] + (0..<300).map { (i: Int) -> Ev in tcp(Double(i), 1, 1) }, after: [Ev] = (303..<600).map { (i: Int) -> Ev in tcp(Double(i), 2, 1) }
        row("TCP, every second, cut at 300 s, never back", every + [t(300, 1, .cut)], off: 305, on: 305)
        row("TCP, every second, cut at 300 s, back in 3 s", every + [t(300, 1, .cut), t(303, 2, .open)] + after, off: 600, on: 600)
        row("TCP, cut at 300 s, back in 3 s without a word", every + [t(300, 1, .cut), t(303, 2, .open)], off: 600, on: 329)
        row("TCP, back in 3 s without a word, then cut for good at 320 s", every + [t(300, 1, .cut), t(303, 2, .open), t(320, 2, .cut)], off: 325, on: 325)
        row("TCP, in again before the old cut is noticed", every + [t(310, 2, .open), t(325, 1, .cut)], off: 600, on: 329)
        row("TCP, two connections of one host from the start, one cut", [t(0, 2, .open)] + every + [t(300, 1, .cut)], off: 305, on: 305)
    }
    let two: [Ev] = (0..<300).map { (i: Int) -> Ev in (Double(i), "A", nil, .say(v5([(1, 1, "One"), (2, i / 20 % 2, "Two")]))) }
    for a in [1, 2] { check(play(two, strict: false, [600], address: a)[0] == (a == 1 ? .program : .idle) && play(two, strict: true, [335], address: a)[0] == .unknown, "5, two in one packet, display \(a)") }
    // the switch turned while it runs; what counts as a signal; memory
    var w = TSLWatch(); let red = [TSLTally(address: 1, tally: .program, text: "")]
    _ = w.hear("x", nil, [], now: 1); check(w.last == nil, "something else than TSL is no signal"); _ = w.hear("A", nil, red, now: 2); _ = w.hear("A", nil, [], now: 9); check(w.last == 9, "any packet of a TSL sender is")
    check(w.tick(500).isEmpty, "off: nothing after 8 min"); w.strict = true; check(w.tick(501)[1]?.tally == .unknown && w.tick(502).isEmpty, "switched on: unknown, told once"); check(w.hear("A", nil, red, now: 503)[1]?.tally == .program, "and back with the next word")
    w = TSLWatch(); for i in 0..<20000 { _ = w.hear("h\(i)", nil, [TSLTally(address: i % 5000, tally: .idle, text: "")], now: Double(i)); w.opened(i, "h", now: Double(i)); w.closed(i, clean: i % 2 == 0, now: Double(i)); if i % 10 == 0 { _ = w.tick(Double(i)) } }
    check(w.size <= 4001, "20000 hosts and connections: \(w.size) remembered at most")
}
// Where the page is: random, saved with the project, new with all links; rubbish in a project never becomes a path
do {
    let d = IntercomDoc(), back = try! JSONDecoder().decode(IntercomDoc.self, from: JSONEncoder().encode(d))
    check(d.page.count == 16 && back.page == d.page && IntercomDoc().page != d.page, "the page's path is random and saved")
    var r = IntercomRoom(doc: d); r.renewAll(); check(r.doc.page != d.page && r.doc.page.count == 16, "new with all links")
    for x in ["", "short", "../../../../etc/passwd", "abcdefghijklmnop?x=1#", "abcdefgh ijklmnop\r\nX", String(repeating: "a", count: 65)] {
        let o = try! JSONSerialization.data(withJSONObject: ["page": x]), p = (try? JSONDecoder().decode(IntercomDoc.self, from: o))?.page
        check(p != x && p?.count == 16, "a project with a wrong path gets a new one")
    }
}
// Hostile: what the security review found
do {
    let sec = "0123456789abcdef", good = IntercomDoc.proof(sec, "x")
    check(IntercomDoc.proofOK(good, sec, "x"), "the right proof")
    let long = "é", three = "가", four = "\u{1F600}"
    for bad in [String(good.prefix(62)) + long, long + String(good.prefix(62)), String(good.prefix(61)) + three, String(good.prefix(60)) + four, String(repeating: long, count: 32),
                String(good.prefix(60)) + "e\u{0301}1", good.uppercased(), "+" + good.dropFirst(), String(repeating: "\r\n", count: 32), String(repeating: "\0", count: 64), "", good + "0", String(good.dropLast())] {
        check(!IntercomDoc.proofOK(bad, sec, "x"), "a broken proof is refused, whatever its characters: \(bad.utf8.count) bytes")
    }
    let w = World(doc)
    for (i, p) in [String(repeating: "a", count: 62) + "é", String(repeating: "é", count: 32), "👨‍👩‍👧‍👦"].enumerated() {
        let x = Phone("x\(i)"); check(!w.join(x, one, extra: ["p": p]) && x.dropped, "an odd proof in a greeting: out")
    }
    // every text of a phone in odd characters
    let a = Phone("a"); w.join(a, one)
    for t in ["é", "👨‍👩‍👧‍👦", "\u{202E}x", "\r\n", "\0", String(repeating: "\u{0301}", count: 180), "\u{E000}"] {
        for f in ["name", "role", "seat", "num"] { w.say(a, ["t": "me", f: t], at: t0 + 1) }
        w.say(a, ["t": "row", "k": t, "on": true]); w.say(a, ["t": "talk", "to": [t]]); w.say(a, ["t": "call", "to": t]); w.say(a, ["t": "st", "dev": t]); w.say(a, ["t": t])
    }
    check(w.room.people["a"] != nil && w.room.people["a"]?.ear.talk == [], "odd characters open nothing")
    // someone in the middle: the proof made for another connection
    let m = Phone("m"); w.phones["m"] = m; w.run(w.room.opened("m", bind: bind.replacingOccurrences(of: "aa", with: "ee"), now: t0))
    let n = m.inbox.last?["n"] as? String ?? ""
    w.say(m, ["t": "hello", "v": 1, "as": "open", "dev": "device-m-0000", "n": "phone-nonce-123456", "p": IntercomDoc.proof(doc.openSecret, "p|\(n)|phone-nonce-123456|device-m-0000|\(bind)")])
    check(last(m) == "link" && m.dropped, "a greeting passed on by someone in the middle is refused")
    for b in ["", "|", String(repeating: "x", count: 700)] { let q = Phone("q"); w.phones["q"] = q; w.run(w.room.opened("q", bind: b, now: t0)); check(q.dropped, "no certificates, no connection") }
    check(!w.room.knows("nobody", "talk") && !w.room.knows("nobody", "hello"), "an unknown connection has nothing to say")
}
do {        // the door
    let w = World(doc)
    for i in 0..<500 { let p = Phone("f\(i)"); w.phones[p.peer] = p; w.run(w.room.opened(p.peer, bind: bind, now: t0 + Double(i) / 1000)) }
    let a = Phone("a"); check(w.join(a, one, at: t0 + 1), "a crowd at the door keeps nobody out")
    // one link, many devices
    var many = 0
    for i in 0..<100 { if w.join(Phone("c\(i)"), nil, enter: false, at: t0 + 1 + Double(i) / 10) { many += 1 } }
    check(w.room.connected.count <= IntercomRoom.maxPeople - IntercomRoom.directorPlaces, "many devices with one link: 14 at most")
    let d = Phone("d"); check(w.join(d, nil, director: true, at: t0 + 12), "the director gets in all the same")
    let b = Phone("b"); check(w.join(b, two, at: t0 + 30), "whoever has no number makes room")
    for p in [a, b, d] { w.say(p, ["t": "ping"], at: t0 + 131) }
    for i in 0..<100 { w.say(w.phones["c\(i)"]!, ["t": "ping"], at: t0 + 131) }
    w.run(w.room.tick(now: t0 + 132)); check(w.room.connected.allSatisfy { $0.seat != nil }, "without a number for two minutes: out")
    check(w.room.people["a"] != nil && w.room.people["b"] != nil, "the others stay")
}
do {        // links, hang up, names, picture
    let w = World(doc), a = Phone("a"), b = Phone("b"), d = Phone("d")
    w.join(a, one); w.join(b, two); w.join(d, nil, director: true)
    let was = w.room.doc
    w.run(w.room.renewAll())
    check(a.dropped && b.dropped && d.dropped && w.room.people.isEmpty, "all links new: everybody out")
    let now = w.room.doc
    check(now.room != was.room && now.key != was.key && now.openSecret != was.openSecret && now.directorSecret != was.directorSecret && zip(now.seats, was.seats).allSatisfy { $0.secret != $1.secret }, "nothing of the old links is left")
    let old = Phone("old"); check(!w.join(old, one, secret: was.seats[0].secret) && last(old) == "link", "an old link opens nothing")

    let c = Phone("c"); w.join(c, w.room.doc.seats[0]); w.run(w.room.hangUp("c")); check(last(c) == "out" && c.dropped, "hung up")
    let c2 = Phone("c2", dev: c.dev); check(!w.join(c2, w.room.doc.seats[0]) && last(c2) == "out", "and stays out")
    w.room.blocked = [:]; let c3 = Phone("c3", dev: c.dev); check(w.join(c3, w.room.doc.seats[0]), "until allowed again")

    for n in ["감독", " 감독 ", "감 독", "Director", "DIRECTOR", "Dïrector", "HongMix", "감독님", "director!"] {
        w.say(c3, ["t": "me", "name": n], at: t0 + 2); check(last(c3) == "dir", "a camera cannot be called \(n)")
        w.say(c3, ["t": "me", "role": n], at: t0 + 2); check(last(c3) == "dir", "nor have the role \(n)")
    }
    let e = Phone("e"), dd = Phone("dd"); w.join(e, w.room.doc.seats[1]); w.join(dd, nil, director: true)
    w.say(c3, ["t": "me", "name": w.room.seat(w.room.people["dd"]!.seat)!.name + "x"], at: t0 + 3)
    w.say(c3, ["t": "talk", "to": ["all"]], at: t0 + 3); w.say(c3, ["t": "call", "to": "all"], at: t0 + 3)
    let s = w.room.state(for: "e")!
    check((s["who"] as? [String])?.isEmpty == false && (s["lead"] as? [String])?.isEmpty == true, "a camera speaks: never marked as the director")
    check((s["call"] as? [String: Any])?["dir"] as? Bool == false && e.inbox.last { $0["t"] as? String == "called" }?["dir"] as? Bool == false, "nor its call")
    w.say(dd, ["t": "talk", "to": ["all"]], at: t0 + 3); check((w.room.state(for: "e")!["lead"] as? [String])?.count == 1, "the real one is")

    var switched = 0
    for i in 0..<200 { let was = w.pictures["e"]; w.say(e, ["t": "pic", "on": i % 2 == 0], at: t0 + 5 + Double(i) / 200); if w.pictures["e"] != was { switched += 1 } }
    check(switched <= 2, "picture on and off at most once a second (\(switched) in 1 s)")
    w.say(e, ["t": "pic", "on": true], at: t0 + 6.001); w.run(w.room.tick(now: t0 + 8)); check(w.pictures["e"] == true, "the last wish counts")
}
do {        // a phone gone for good: orange only while its place is held, then empty; numbers of graphics are marked
    var r = IntercomRoom.demo([(number: 1, role: "Cam 1", name: "", input: UUID()), (number: 9, role: "Score", name: "", input: UUID())])
    r.noCamera = [r.doc.seats[1].id]
    let t = Date(), a = r.person(on: r.doc.seats[0].id)!
    r.closed(a.peer, now: t)
    check(r.lost(r.person(on: r.doc.seats[0].id)), "just gone: disconnected")
    _ = r.tick(now: t.addingTimeInterval(IntercomRoom.holdTime - 1)); check(r.lost(r.person(on: r.doc.seats[0].id)), "still held")
    _ = r.tick(now: t.addingTimeInterval(IntercomRoom.holdTime + 1)); check(!r.lost(r.person(on: r.doc.seats[0].id)), "after the holding time: not in")
    let s = r.state(for: r.people.values.first { $0.gone == nil }!.peer)!["seats"] as! [[String: Any]]
    check(s[0]["lost"] as? Bool == false && s[0]["on"] as? Bool == false && s[0]["cam"] == nil && s[1]["cam"] as? Bool == false, "phones learn it")
}
do {        // size and data of the phone picture go together
    var r = IntercomPictureRules()
    check(r.now(outside: 1) == .init(width: 1280, height: 720, kbps: 600), "Auto starts at 720p, 0.6 Mbps")
    check(r.now(outside: 6).height == 540 && r.now(outside: 16).height == 360, "many phones outside: smaller for all")
    r.behind(98); check(r.now(outside: 1).height == 720, "one hiccup changes nothing"); r.behind(100); check(r.now(outside: 1) == .init(width: 960, height: 540, kbps: 400), "a slow line: 540p, 0.4")
    r.behind(101); check(r.now(outside: 1).height == 540, "not two steps at once")
    r.behind(105); r.behind(190); r.behind(200); check(r.now(outside: 1) == .init(width: 640, height: 360, kbps: 250), "then 360p, 0.25, and no lower")
    r.tick(220); check(r.now(outside: 1).height == 360, "up again only after a while"); r.tick(400); check(r.now(outside: 1).height == 540, "one step up"); r.tick(410); check(r.now(outside: 1).height == 540, "slowly")
    r.tick(900); check(r.now(outside: 1).height == 720, "and back at the top")
    // judged phone by phone
    r = IntercomPictureRules(); for t in stride(from: 100.0, to: 160, by: 4) { r.behind(t, "slow", viewers: 4) }
    check(r.now(outside: 1).height == 720, "one slow phone among four does not make the picture smaller for the others")
    for p in ["b", "c"] { r.behind(161, p, viewers: 4) }; check(r.now(outside: 1).height == 720, "a hiccup of two more: neither")
    for p in ["b", "c"] { r.behind(165, p, viewers: 4) }; check(r.now(outside: 1).height == 540, "three of four are slow: smaller for all")
    for t in stride(from: 170.0, to: 240, by: 4) { r.behind(t, "slow", viewers: 4) }; r.tick(240); check(r.now(outside: 1).height == 720, "up again although the slow one goes on")
    r = IntercomPictureRules(); r.behind(100, "a"); r.behind(104, "a"); check(r.now(outside: 1).height == 540, "alone it decides")
    check(IntercomPictureRules(height: 720, kbps: 250).tooLittle && !IntercomPictureRules(height: 720, kbps: 600).tooLittle && !IntercomPictureRules(height: 360, kbps: 250).tooLittle && !IntercomPictureRules(kbps: 250).tooLittle, "says when data does not fit the size")
    check(IntercomPictureRules(kbps: 250).now(outside: 1).height == 360 && IntercomPictureRules(kbps: 900).now(outside: 1) == .init(width: 1280, height: 720, kbps: 900) && IntercomPictureRules(height: 540).now(outside: 9).kbps == 400, "one by hand, the other follows")
    check(IntercomPictureRules(height: 5, kbps: -1) == IntercomPictureRules(), "odd settings are Auto")
}
do {        // what a phone says about its own way does not count; long messages; a link renewed with the hang-up
    let w = World(doc), a = Phone("a"), b = Phone("b"), c = Phone("c"); w.join(a, one); w.join(b, two); w.join(c, nil)
    w.say(a, ["t": "ping", "rtt": 1, "path": "local"]); check(w.room.people["a"]!.path == "" && w.room.people["a"]!.rtt == nil, "a phone cannot say how it is connected")
    w.room.measured("a", path: "relay", rtt: 420); check(w.room.people["a"]!.path == "relay" && w.room.people["a"]!.rtt == 420, "the hub page measures it")
    w.room.measured("a", path: "x", rtt: -5); check(w.room.people["a"]!.path == "relay" && w.room.people["a"]!.rtt == 420, "nonsense changes nothing")
    let long = json(["op": "from", "p": "a", "m": ["t": "talk", "x": String(repeating: "x", count: 2300)]]), fine = json(["op": "from", "p": "a", "m": ["t": "talk", "to": (0..<16).map { _ in "s:" + UUID().uuidString }]])
    check(IntercomRoom.parse(long) == nil && IntercomRoom.parse(fine) != nil && IntercomRoom.parse(Data("[1]".utf8)) == nil && IntercomRoom.parse(json(["op": "open", "p": "a", "f": bind])) != nil, "2 KB for a phone's message")
    let was = w.room.doc.openSecret, own = w.room.doc.seats[1].secret
    w.run(w.room.hangUp("c", renew: true)); check(c.dropped && w.room.doc.openSecret != was && w.room.doc.seats[1].secret == own && w.room.people["b"] != nil, "hung up and its link renewed; other links go on")
    check(!w.join(Phone("c-other-browser"), nil, secret: was), "the old link is dead, also with another browser")
    let n = Phone("late"); w.phones["late"] = n; w.run(w.room.opened("late", bind: bind, now: t0))
    for i in 0..<39 { w.run(w.room.opened("crowd\(i)", bind: bind, now: t0 + Double(i) / 100)) }
    check(w.room.knows("late", "hello") && !n.dropped, "39 others knocking right after it do not push a newcomer out")
}
do {        // pictures that a decoder shows at once
    func hex(_ s: String) -> [UInt8] { stride(from: 0, to: s.count, by: 2).map { i in UInt8(s.dropFirst(i).prefix(2), radix: 16)! } }
    let was = hex("274d401fa9180a00b7602d4080808c2b5ef7c040"), now = hex("274d401fa9180a00b7602d4080808c2b5ef7c0f08846e0")      // macOS software encoder, 720p; checked with Chrome's decoder: 345 -> 4 ms
    check(IntercomH264.sps(was) == now, "no reordering is said")
    check(IntercomH264.sps(now) == nil, "said already: left alone")
    let rest: [UInt8] = [0, 0, 0, 1, 40, 254, 9, 200, 0, 0, 0, 1, 101] + [UInt8](repeating: 7, count: 900)
    check(IntercomH264.lowDelay(Data([0, 0, 0, 1] + was + rest)) == Data([0, 0, 0, 1] + now + rest), "inside a picture, nothing else changes")
    let cut = Data([9, 9] + [0, 0, 0, 1] + was + rest).dropFirst(2); check(IntercomH264.lowDelay(cut) == Data([0, 0, 0, 1] + now + rest), "also in a part of something larger")
    check(IntercomH264.lowDelay(Data(rest)) == Data(rest) && IntercomH264.lowDelay(Data()) == Data(), "without parameters: as it was")
    var g = SystemRandomNumberGenerator()
    for i in 0..<20000 { var x = was; for _ in 0...(i % 4) { x[Int.random(in: 1..<x.count, using: &g)] = UInt8.random(in: 0...255, using: &g) }; _ = IntercomH264.sps(x); _ = IntercomH264.lowDelay(Data([0, 0, 1] + x.prefix(Int.random(in: 0...x.count, using: &g)))) }
}
print(fails == 0 ? "PASS: intercom rules (\(count) checks)" : "\(fails) of \(count) failed"); exit(fails == 0 ? 0 : 1)
