import Foundation
// The real rules (IntercomLogic) behind a pipe: the hub page's messages in, HongMix's out, one JSON per line. For handover.mjs.
var doc = IntercomDoc(), a = CommandLine.arguments
doc.room = a[1]; doc.key = a[2]; doc.openSecret = a[3]; doc.directorSecret = a[4]
doc.seats = (1...(Int(ProcessInfo.processInfo.environment["SEATS"] ?? "") ?? 3)).map { IntercomSeat(number: $0, role: "Cam \($0)") }
var room = IntercomRoom(doc: doc), sent: [String: Data] = [:], mixes: [String: [String: Float]] = [:], n = 0, dirty = true
func out(_ m: [String: Any]) { print(String(decoding: try! JSONSerialization.data(withJSONObject: m), as: UTF8.self)); fflush(stdout) }
func perform(_ l: [IntercomRoom.Out]) {
    for o in l {
        switch o {
        case .send(let p, let m): out(["op": "to", "p": p, "m": m])
        case .join(let p): sent[p] = nil; mixes[p] = nil; out(["op": "join", "p": p])
        case .drop(let p): sent[p] = nil; mixes[p] = nil; out(["op": "drop", "p": p])
        case .picture(let p, let on): out(["op": "pic", "p": p, "on": on])
        default: break
        }
    }
    dirty = true
}
func sync() {
    dirty = false
    for p in room.connected {
        guard let s = room.state(for: p.peer), let j = try? JSONSerialization.data(withJSONObject: s, options: .sortedKeys), j != sent[p.peer] else { continue }
        sent[p.peer] = j; n += 1; var m = s; m["n"] = n; out(["op": "to", "p": p.peer, "m": m])
    }
    for l in ["mac"] + room.connected.map(\.peer) { let g = room.mix(for: l); if g != mixes[l] ?? [:] { mixes[l] = g; out(["op": "mix", "d": l, "g": g.mapValues { Double($0) }]) } }
}
var rules = IntercomPictureRules(), told = IntercomPictureRules().now(outside: 0)
func step() { let s = rules.now(outside: 1); if s != told { told = s; out(["op": "step", "w": s.width, "h": s.height, "kbps": s.kbps]) } }
let t = DispatchSource.makeTimerSource(queue: .main); var ticks = 0
t.schedule(deadline: .now(), repeating: 0.04)
t.setEventHandler { ticks += 1; if ticks % 25 == 0 { perform(room.tick(now: Date())); rules.tick(ProcessInfo.processInfo.systemUptime); step() }; if dirty { sync() } }
t.resume()
Thread.detachNewThread {
    while let l = readLine() { DispatchQueue.main.sync {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any], let op = m["op"] as? String else { return }
        let p = m["p"] as? String ?? ""
        switch op {
        case "open": perform(room.opened(p, bind: m["f"] as? String ?? "", now: Date()))
        case "gone": room.closed(p, now: Date()); dirty = true
        case "from": if let x = m["m"] as? [String: Any], room.knows(p, x["t"] as? String ?? "") { perform(room.receive(p, try! JSONSerialization.data(withJSONObject: x), now: Date())) }
        case "tally": if let s = room.doc.seats.first(where: { $0.number == m["n"] as? Int }), let t = IntercomTally(rawValue: m["v"] as? String ?? "") { room.tallies[s.id] = t; dirty = true }
        case "late": rules.behind(ProcessInfo.processInfo.systemUptime, p, viewers: room.connected.filter(\.picture).count); step()
        case "path": room.measured(p, path: m["v"] as? String, rtt: (m["ms"] as? NSNumber)?.intValue)
        case "ask":
            out(["op": "room", "people": room.people.values.map { ["p": $0.peer, "num": room.seat($0.seat)?.number ?? 0, "gone": $0.gone != nil, "talk": $0.ear.talk.count, "pic": $0.picture] as [String: Any] },
                 "heard": room.mix(for: "mac").count])
        default: break
        }
    } }
    exit(0)
}
RunLoop.main.run()
