import CryptoKit
import Foundation

// Phone intercom: the rules without any I/O (INTERCOM-PROTOCOL.md). Tested by tests/intercom/run.sh.

enum IntercomTally: String {
    case program = "p", preview = "n", idle = "i", unknown = "u"
}

/// Where the tally of a number comes from.
enum IntercomSource: Equatable, Hashable {
    case input(UUID)        // a HongMix input
    case atem(Int)          // source ID on the ATEM
    case tsl(Int)           // address / index in TSL messages
    case manual             // Companion or by hand
}

/// The invitation a phone came with. Its rights follow from this, never from what the phone says.
enum IntercomLink: Hashable {
    case crew               // one for all cameras; each takes a free number without director rights
    case director           // straight to the director page; several directors can use it
    case seat(UUID)         // one number, chosen already

    var code: String {
        switch self {
        case .crew: return "open"
        case .director: return "dir"
        case .seat(let id): return id.uuidString
        }
    }
    init?(code: String) {
        switch code {
        case "open": self = .crew
        case "dir": self = .director
        default: guard let id = UUID(uuidString: code) else { return nil }; self = .seat(id)
        }
    }
}

struct IntercomSeat: Codable, Equatable, Identifiable {
    var id = UUID()
    var number: Int?                    // 1…999, nil = no number (the role is shown large)
    var role = ""
    var name = ""
    var director = false
    var secret = IntercomDoc.random(24)
    var source: IntercomSource = .manual

    var title: String { !name.isEmpty ? name : !role.isEmpty ? role : number.map(String.init) ?? "" }

    init(number: Int?, role: String, name: String = "", director: Bool = false, source: IntercomSource = .manual) {
        self.number = number; self.role = role; self.name = name; self.director = director; self.source = source
    }

    private enum CodingKeys: String, CodingKey { case id, number, role, name, director, secret, source, input, ref }
    /// Never fails on odd content: a broken seat must not keep a project from opening.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        number = (try? c.decode(Int.self, forKey: .number)).flatMap { IntercomDoc.validNumber($0) ? $0 : nil }
        role = IntercomDoc.clean((try? c.decode(String.self, forKey: .role)) ?? "")
        name = IntercomDoc.clean((try? c.decode(String.self, forKey: .name)) ?? "")
        director = (try? c.decode(Bool.self, forKey: .director)) ?? false
        if let s = try? c.decode(String.self, forKey: .secret), s.count >= 16 { secret = s }
        let ref = try? c.decode(Int.self, forKey: .ref)
        switch try? c.decode(String.self, forKey: .source) {
        case "input": source = (try? c.decode(UUID.self, forKey: .input)).map { .input($0) } ?? .manual
        case "atem": source = ref.map { .atem($0) } ?? .manual
        case "tsl": source = ref.map { .tsl($0) } ?? .manual
        default: source = .manual
        }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(number, forKey: .number)
        try c.encode(role, forKey: .role)
        try c.encode(name, forKey: .name)
        try c.encode(director, forKey: .director)
        try c.encode(secret, forKey: .secret)
        switch source {
        case .input(let i): try c.encode("input", forKey: .source); try c.encode(i, forKey: .input)
        case .atem(let n): try c.encode("atem", forKey: .source); try c.encode(n, forKey: .ref)
        case .tsl(let n): try c.encode("tsl", forKey: .source); try c.encode(n, forKey: .ref)
        case .manual: try c.encode("manual", forKey: .source)
        }
    }
}

/// What the project keeps (nil in the project = never used).
struct IntercomDoc: Codable, Equatable {
    var room = IntercomDoc.random(24)
    var key = IntercomDoc.random(24)
    var openSecret = IntercomDoc.random(24)
    var directorSecret = IntercomDoc.random(24)
    var page = IntercomDoc.random(16)   // where the phone page is on this Mac's temporary address
    var phoneEdit = true                // phones may change number, role and name
    var seats: [IntercomSeat] = []

    init() {}
    private enum CodingKeys: String, CodingKey { case room, key, openSecret, directorSecret, page, phoneEdit, seats }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func secret(_ k: CodingKeys) -> String? { (try? c.decode(String.self, forKey: k)).flatMap { $0.count >= 16 ? $0 : nil } }
        if let s = secret(.room) { room = s }
        if let s = secret(.key) { key = s }
        if let s = secret(.openSecret) { openSecret = s }
        if let s = secret(.directorSecret) { directorSecret = s }
        if let s = secret(.page), s.count <= 64, s.utf8.allSatisfy({ ($0 | 32) >= 97 && ($0 | 32) <= 122 || $0 >= 48 && $0 <= 57 }) { page = s }
        phoneEdit = (try? c.decode(Bool.self, forKey: .phoneEdit)) ?? true
        seats = (try? c.decode([IntercomSeat].self, forKey: .seats)) ?? []
    }

    static func validNumber(_ n: Int) -> Bool { (1...999).contains(n) }

    /// Letters and digits that survive a link and a QR code.
    static func random(_ n: Int) -> String {
        let a = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var g = SystemRandomNumberGenerator()
        return String((0..<n).map { _ in a[Int.random(in: 0..<a.count, using: &g)] })
    }

    /// A name or role from outside: one line, no control or invisible characters, at most 16 characters.
    static func clean(_ s: String, max: Int = 16) -> String {
        var u = String.UnicodeScalarView()
        for c in s.unicodeScalars.prefix(400) {
            switch c.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: u.append(" ")
            case .format where c.value != 0x200D: continue          // direction marks; the joiner in emoji stays
            default: u.append(c)
            }
        }
        let t = String(u).trimmingCharacters(in: .whitespaces)
        return String(String(t.prefix(max)).unicodeScalars.prefix(max * 4)).trimmingCharacters(in: .whitespaces)
    }

    static func proof(_ secret: String, _ text: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(secret.utf8)))
            .map { String(format: "%02x", $0) }.joined()
    }
    static func proofOK(_ hex: String, _ secret: String, _ text: String) -> Bool {
        let h = Array(hex.utf8)             // bytes: a character from outside can be longer than one
        guard h.count == 64 else { return false }
        func digit(_ c: UInt8) -> UInt8? { c >= 48 && c <= 57 ? c - 48 : c >= 97 && c <= 102 ? c - 87 : nil }
        var bytes = [UInt8]()
        for i in stride(from: 0, to: 64, by: 2) {
            guard let a = digit(h[i]), let b = digit(h[i + 1]) else { return false }
            bytes.append(a << 4 | b)
        }
        return HMAC<SHA256>.isValidAuthenticationCode(bytes, authenticating: Data(text.utf8),
                                                      using: SymmetricKey(data: Data(secret.utf8)))
    }
}

/// Who is in the room, what they may do and who hears whom. Main thread.
struct IntercomRoom {
    static let version = 1
    static let maxPeople = 16, crowded = 10, directorPlaces = 2     // the last places are only for directors
    static let maxPending = 40, maxDirectorSeats = 8
    static let helloTime = 5.0, callTime = 60.0, seatTime = 120.0
    /// A phone that says nothing: its microphone closes, then it counts as lost. Its number waits for the same phone.
    static let micTime = 3.0, lostTime = 8.0, holdTime = 30.0
    static let maxMessage = 2048
    static let unity = 75.0         // the volume at which a voice sounds as it was sent
    static let duck: Float = 0.25

    struct Row: Equatable {
        var on = true; var vol = IntercomRoom.unity
        var gain: Float { on ? Float(pow(vol / IntercomRoom.unity, 2)) : 0 }
    }
    struct Call: Equatable { var id: Int; var from: String; var all: Bool; var at: Date }

    /// Calls to the window that came before `mac.call` and still wait.
    private(set) var olderCalls: [Call] = []

    /// One listener and speaker: the HongMix window or a phone.
    struct Ear: Equatable {
        var rows: [String: Row] = [:]
        var talk: Set<String> = []
        var micOff = false
        var soundOff = false
        var call: Call?
        func row(_ k: String) -> Row { rows[k] ?? Row(on: k != "pgm") }
        func level(_ k: String) -> Float { row(k).gain }
    }

    struct Person: Equatable {
        var peer: String
        var dev: String
        var seat: UUID?
        var link = IntercomLink.crew
        var director = false
        var entered = false         // past the sound test
        var ear = Ear()
        var micOK = true
        var micName = ""
        var away = false            // page hidden (screen off)
        var rtt: Int?
        var path = ""               // local, direct, relay
        var gone: Date?             // dropped; its seat waits for it
        var held = false            // just dropped: nobody else gets its seat yet
        var heard = Date.distantPast
        var picture = false         // looks at Program
        var lastCall = Date.distantPast
        var came = Date.distantPast, lastPicture = Date.distantPast
        var wantsPicture: Bool?     // asked again within a second
        var budget = 80.0, budgetAt = Date.distantPast
        var demo = false
    }

    struct Ask: Equatable, Identifiable {
        var id: Int
        var peer: String
        var seat: UUID              // the seat on air
        var name: String
        var from: String, to: String
        var newSeat: UUID?
        var newNumber: Int??        // .some(nil) = no number
        var newRole: String?
    }

    enum Out {
        case send(String, [String: Any])
        case join(String)                   // open its sound connection
        case drop(String)
        case picture(String, Bool)
        case ring(name: String, number: Int?, all: Bool)    // the Mac is called
        case answered(String)                               // someone answered the Mac's call
        case changed                        // project data changed
    }

    var doc: IntercomDoc
    var tallies: [UUID: IntercomTally] = [:]
    var macName = "HongMix"
    var programName = ""        // the bus phones hear as program sound, "" = Master
    var directorRole = "Director"       // role of a seat made for one more director
    var pictureAllowed = true
    var pictureForAll = true            // false = only directors
    private(set) var people: [String: Person] = [:]
    var mac = Ear()
    private(set) var asks: [Ask] = []
    private var pending: [String: (nonce: String, bind: String, since: Date)] = [:]
    /// Phones that were hung up: they stay out until allowed again. Device secret → name.
    var blocked: [String: String] = [:]
    /// Seats whose tally comes from an input that is no camera (graphics, Replay).
    var noCamera: Set<UUID> = []
    private var nextID = 1

    init(doc: IntercomDoc) { self.doc = doc }

    // MARK: Looking things up

    func seat(_ id: UUID?) -> IntercomSeat? { id.flatMap { i in doc.seats.first { $0.id == i } } }
    /// The person on a seat: a connected one before a dropped one.
    func person(on seat: UUID) -> Person? {
        let l = people.values.filter { $0.seat == seat }
        return l.first { $0.gone == nil } ?? l.first
    }
    private func secret(_ l: IntercomLink) -> String? {
        switch l {
        case .crew: return doc.openSecret
        case .director: return doc.directorSecret
        case .seat(let id): return seat(id)?.secret
        }
    }
    func mayWatch(_ p: Person) -> Bool { pictureAllowed && (p.director || pictureForAll) }
    /// Gone a moment ago and expected back; after the holding time the place counts as empty.
    func lost(_ p: Person?) -> Bool { p.map { $0.gone != nil && $0.held } ?? false }
    var connected: [Person] { people.values.filter { $0.gone == nil } }
    func live(_ p: Person) -> Bool { p.gone == nil && p.entered && p.seat != nil }
    func tally(_ seat: UUID) -> IntercomTally { tallies[seat] ?? .unknown }
    private func name(_ node: String) -> String {
        node == "mac" ? macName : seat(people[node]?.seat)?.title ?? ""
    }
    private func ear(_ node: String) -> Ear? { node == "mac" ? mac : people[node]?.ear }
    private func directs(_ node: String) -> Bool { node == "mac" || people[node]?.director == true }

    /// The key under which `listener` has `source` in its list.
    func key(of source: String, for listener: String) -> String {
        if !directs(listener), directs(source) { return "dir" }
        return source == "mac" ? "mac" : people[source]?.seat.map { "s:" + $0.uuidString } ?? "all"
    }

    /// The nodes a talk key or call reaches.
    func reach(_ key: String, from node: String) -> [String] {
        let phones = people.values.filter { live($0) }
        let to: [String]
        switch key {
        case "all": to = ["mac"] + phones.map(\.peer)
        case "dir": to = ["mac"] + phones.filter(\.director).map(\.peer)
        case "mac": to = ["mac"]
        default: to = phones.filter { p in p.seat.map { "s:" + $0.uuidString } == key }.map(\.peer)
        }
        return to.filter { $0 != node }
    }

    func mayReach(_ key: String, _ p: Person) -> Bool {
        if key == "all" || key == "dir" { return true }
        if key == "mac" { return p.director }
        // cameras talk to each other, one to one, but never to one single director
        return doc.seats.contains { "s:" + $0.id.uuidString == key && (p.director || !$0.director) }
    }

    // MARK: Who hears whom

    /// 0 = not heard. Nobody hears themself.
    func gain(from s: String, to l: String) -> Float {
        guard s != l, let se = ear(s), let le = ear(l), !se.micOff, !se.talk.isEmpty, !le.soundOff else { return 0 }
        for n in [s, l] where n != "mac" { guard let p = people[n], live(p) else { return 0 } }
        var g: Float = 0
        if se.talk.contains("all") { g = le.level("all") }
        let mine = l == "mac" ? "mac" : people[l]?.seat.map { "s:" + $0.uuidString } ?? ""
        if (se.talk.contains("dir") && directs(l)) || se.talk.contains(mine) {
            g = max(g, le.level(key(of: s, for: l)))
        }
        return g
    }

    /// Everything one listener hears: source → gain, without silent ones. "pgm" = Program sound.
    func mix(for l: String) -> [String: Float] {
        var m: [String: Float] = [:]
        for s in ["mac"] + people.keys { let g = gain(from: s, to: l); if g > 0 { m[s] = g } }
        if l != "mac", let p = people[l], live(p), !p.ear.soundOff {
            let g = p.ear.level("pgm")
            if g > 0 { m["pgm"] = m.isEmpty ? g : g * Self.duck }
        }
        return m
    }

    /// Who is speaking to this listener now, whether they listen or not.
    func speaking(to l: String, only: (String) -> Bool = { _ in true }) -> [String] {
        (["mac"] + people.keys).filter { s in
            guard s != l, only(s), let e = ear(s), !e.micOff else { return false }
            if s != "mac" { guard let p = people[s], live(p) else { return false } }
            return e.talk.contains { reach($0, from: s).contains(l) }
        }.map(name).filter { !$0.isEmpty }.sorted()
    }

    // MARK: Phones coming and going

    /// `bind` = the certificates of both ends of this connection as the Mac sees them: part of both proofs, so nobody
    /// can sit in the middle and pass the greeting on.
    mutating func opened(_ peer: String, bind: String, now: Date) -> [Out] {
        guard people[peer] == nil, pending[peer] == nil, bind.utf8.count >= 32, bind.utf8.count <= 600 else { return [.drop(peer)] }
        var out: [Out] = []
        // the waiting room is full: the one that has waited longest leaves. A real phone answers within a moment
        if pending.count >= Self.maxPending, let old = pending.min(by: { $0.value.since < $1.value.since })?.key { pending[old] = nil; out.append(.drop(old)) }
        let n = IntercomDoc.random(24)
        pending[peer] = (n, bind, now)
        return out + [.send(peer, ["t": "hi", "v": Self.version, "n": n])]
    }
    /// Has this connection anything to say? Before the greeting only the greeting.
    func knows(_ peer: String, _ type: String) -> Bool { type == "hello" ? pending[peer] != nil : people[peer].map { $0.gone == nil } ?? false }

    mutating func closed(_ peer: String, now: Date) {
        pending[peer] = nil
        guard var p = people[peer], p.gone == nil else { return }
        guard p.entered, p.seat != nil else { people[peer] = nil; return }
        p.gone = now; p.held = true
        p.ear.talk = []             // an open key must not come back by itself
        p.picture = false
        people[peer] = p
    }

    /// Once a second.
    mutating func tick(now: Date) -> [Out] {
        var out: [Out] = []
        for (k, v) in pending where now.timeIntervalSince(v.since) > Self.helloTime { pending[k] = nil; out.append(.drop(k)) }
        keepMacCalls { now.timeIntervalSince($0.at) <= Self.callTime }
        for (k, p) in people {
            if let c = p.ear.call, now.timeIntervalSince(c.at) > Self.callTime { people[k]?.ear.call = nil }
            if let g = p.gone { if p.held, now.timeIntervalSince(g) > Self.holdTime { people[k]?.held = false }; continue }
            guard !p.demo else { continue }
            if let on = p.wantsPicture { out += show(k, on, now: now) }
            if p.seat == nil, now.timeIntervalSince(p.came) > Self.seatTime { out += kick(k, "idle"); continue }
            // out of its network without a word: nothing closes, the answers just stop
            let quiet = now.timeIntervalSince(p.heard)
            if quiet > Self.micTime, !p.ear.talk.isEmpty { people[k]?.ear.talk = [] }
            if quiet > Self.lostTime, !p.away { closed(k, now: now); out.append(.drop(k)) }
        }
        let here = people
        asks.removeAll { a in here[a.peer].map { $0.gone != nil } ?? true }
        return out
    }

    /// The intercom stops: everyone is told.
    mutating func end() -> [Out] {
        let out = connected.flatMap { [Out.send($0.peer, ["t": "no", "why": "end"]), .drop($0.peer)] }
        people = [:]; pending = [:]; asks = []
        mac.talk = []; mac.call = nil; olderCalls = []
        return out
    }

    private mutating func kick(_ peer: String, _ why: String) -> [Out] {
        people[peer] = nil
        asks.removeAll { $0.peer == peer }
        return [.send(peer, ["t": "no", "why": why]), .drop(peer)]
    }

    /// The block is only as good as the name the phone's browser gave itself: `renew` closes the link it came by as well.
    mutating func hangUp(_ peer: String, renew: Bool = false) -> [Out] {
        guard let p = people[peer] else { return [] }
        if !p.demo { blocked[p.dev] = name(peer) }
        var out: [Out] = []
        if p.gone != nil { people[peer] = nil } else { out = kick(peer, "out") }
        return renew && !p.demo ? out + renewLink(p.link) + [.changed] : out
    }

    // MARK: Messages from phones

    private static func int(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, n.doubleValue.isFinite, abs(n.doubleValue) < 1e9 else { return nil }
        return n.intValue
    }
    private static func string(_ v: Any?, max: Int = 200) -> String? {
        guard let s = v as? String, s.utf8.count <= max else { return nil }
        return s
    }

    /// The hub page's words, read away from the main thread. Too long for a phone's message, or not JSON: nothing.
    static func parse(_ data: Data) -> [String: Any]? {
        guard data.count <= 65536, let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let op = m["op"] as? String,
              op != "from" || data.count <= maxMessage + 200 else { return nil }
        return m
    }

    mutating func receive(_ peer: String, _ data: Data, now: Date) -> [Out] {
        guard data.count <= Self.maxMessage, let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return receive(peer, m, now: now)
    }
    /// `m` came from a phone: anything can be in it.
    mutating func receive(_ peer: String, _ m: [String: Any], now: Date) -> [Out] {
        guard let t = m["t"] as? String else { return [] }
        if t == "hello" { return hello(peer, m, now: now) }
        guard var p = people[peer], p.gone == nil else { return [] }
        // 30 messages a second on average, 80 at once; the hub page lets fewer through and closes who goes on
        p.budget = min(80, p.budget + max(0, now.timeIntervalSince(p.budgetAt)) * 30)
        p.budgetAt = now
        guard p.budget >= 1 else { people[peer] = p; return [] }
        p.budget -= 1
        p.heard = now
        people[peer] = p
        switch t {
        case "enter":
            guard p.seat != nil else { return [] }
            people[peer]?.entered = true
        case "ping":
            if m["to"] != nil { setTalk(peer, m["to"]) }
        case "talk": setTalk(peer, m["to"])
        case "row":
            guard let k = Self.string(m["k"]), k == "pgm" || mayReach(k, p) else { return [] }
            var r = p.ear.row(k)
            if let on = m["on"] as? Bool { r.on = on }
            if let v = Self.int(m["vol"]) { r.vol = Double(max(0, min(100, v))) }
            people[peer]?.ear.rows[k] = r
        case "mute":
            if let b = m["mic"] as? Bool { people[peer]?.ear.micOff = b }
            if let b = m["snd"] as? Bool { people[peer]?.ear.soundOff = b }
        case "st":
            if let b = m["mic"] as? Bool { people[peer]?.micOK = b }
            if let b = m["away"] as? Bool { people[peer]?.away = b }
            if let s = Self.string(m["dev"], max: 400) { people[peer]?.micName = IntercomDoc.clean(s, max: 40) }
        case "call":
            guard let k = Self.string(m["to"]), mayReach(k, p), live(p), now.timeIntervalSince(p.lastCall) >= 0.5 else { return [] }
            people[peer]?.lastCall = now
            return call(k, from: peer, now: now)
        case "answer":
            guard let c = p.ear.call, Self.int(m["id"]) == c.id else { return [] }
            people[peer]?.ear.call = nil
            return answered(c, by: peer)
        case "me": return edit(peer, m)
        case "decide":
            guard p.director, let id = Self.int(m["id"]), let ok = m["ok"] as? Bool else { return [] }
            return decide(id, ok)
        case "pic":
            guard let on = m["on"] as? Bool else { return [] }
            return show(peer, on, now: now)
        case "bye":
            people[peer] = nil
            asks.removeAll { $0.peer == peer }
            return [.drop(peer)]
        default: break
        }
        return []
    }

    /// How a phone is connected, as the hub page measures it; what the phone says about itself does not count.
    mutating func measured(_ peer: String, path: String?, rtt: Int?) {
        guard people[peer]?.gone == nil else { return }
        if let path, ["local", "direct", "relay"].contains(path) { people[peer]?.path = path }
        if let rtt, (0...60000).contains(rtt) { people[peer]?.rtt = rtt }
    }

    /// At most one change a second: each one opens or closes a connection. The last wish counts.
    private mutating func show(_ peer: String, _ on: Bool, now: Date) -> [Out] {
        guard let p = people[peer] else { return [] }
        guard now.timeIntervalSince(p.lastPicture) >= 1 else { people[peer]?.wantsPicture = on; return [] }
        people[peer]?.wantsPicture = nil
        guard on != p.picture else { return [] }
        if on, !mayWatch(p) || !live(p) { return [.send(peer, ["t": "err", "c": "nopic"])] }
        people[peer]?.picture = on; people[peer]?.lastPicture = now
        return [.picture(peer, on)]
    }

    /// The Mac turns one phone's picture off: slow (its line), busy (this Mac), nopic (switched off).
    mutating func pictureOff(_ peer: String, _ why: String) -> [Out] {
        guard let p = people[peer], p.picture else { return [] }
        people[peer]?.picture = false; people[peer]?.wantsPicture = nil
        return [.picture(peer, false), .send(peer, ["t": "err", "c": why])]
    }

    private mutating func setTalk(_ peer: String, _ v: Any?) {
        guard let p = people[peer], let l = v as? [Any] else { return }
        let keys = Set(l.prefix(40).compactMap { Self.string($0) }.filter { mayReach($0, p) })
        if keys != p.ear.talk { people[peer]?.ear.talk = keys }
    }

    private mutating func hello(_ peer: String, _ m: [String: Any], now: Date) -> [Out] {
        guard let q = pending.removeValue(forKey: peer) else { return [] }
        func no(_ why: String) -> [Out] { [.send(peer, ["t": "no", "why": why]), .drop(peer)] }
        guard Self.int(m["v"]) == Self.version else { return no("ver") }
        guard let link = Self.string(m["as"]).flatMap(IntercomLink.init(code:)), let secret = self.secret(link), let dev = Self.string(m["dev"], max: 64), dev.count >= 8,
              let n = Self.string(m["n"], max: 64), n.count >= 16, let proof = Self.string(m["p"]) else { return no("link") }
        guard IntercomDoc.proofOK(proof, secret, "p|\(q.nonce)|\(n)|\(dev)|\(q.bind)") else { return no("link") }
        var own: IntercomSeat?
        if case .seat(let id) = link { own = seat(id) }
        // `dev` is this phone's own secret: it is never sent to anyone else, so only the same phone gets its place back
        let old = people.values.first { $0.dev == dev && $0.link == link && !$0.demo }
        guard blocked[dev] == nil else { return no("out") }
        var out: [Out] = []
        let leads = link == .director || own?.director == true
        if old == nil, connected.count >= (leads ? Self.maxPeople : Self.maxPeople - Self.directorPlaces) {
            // whoever still has no place makes room for the next one
            guard let idle = people.values.filter({ $0.seat == nil && $0.gone == nil && now.timeIntervalSince($0.came) > 5 }).min(by: { $0.came < $1.came }) else { return no("full") }
            out += kick(idle.peer, "full")
        }
        var p = Person(peer: peer, dev: dev, link: link)
        p.director = link == .director || own?.director == true
        p.budgetAt = now; p.heard = now; p.came = now
        if let o = old {            // the same phone again: its seat, volumes and mutes, never an open talk key
            p.ear = o.ear; p.ear.talk = []
            p.seat = o.seat; p.entered = o.entered; p.lastCall = o.lastCall; p.lastPicture = o.lastPicture; p.came = o.came
            if o.gone == nil { out += [.send(o.peer, ["t": "no", "why": "moved"]), .drop(o.peer)] }       // its old connection, or a second window
            people[o.peer] = nil
            for i in asks.indices where asks[i].peer == o.peer { asks[i].peer = peer }
        }
        if p.seat == nil, let want = Self.string(m["seat"]).flatMap(UUID.init(uuidString:)), free(want, for: p) { p.seat = want }
        if p.seat == nil, let o = own {
            if people.values.contains(where: { $0.seat == o.id && $0.gone == nil }) { return out + no("used") }     // on another phone now
            p.seat = o.id
        }
        if p.seat == nil, link == .director {
            guard let s = directorSeat(for: p, now: now) else { return out + no("full") }
            if s.new { out.append(.changed) }
            p.seat = s.id
        }
        if let s = p.seat { release(s, except: peer) }
        people[peer] = p
        if let nm = Self.string(m["name"]).map({ IntercomDoc.clean($0) }), !nm.isEmpty, !looksLikeDirector(nm, p),
           doc.phoneEdit || p.director || seat(p.seat)?.name.isEmpty == true, setName(p.seat, nm) { out.append(.changed) }
        out.append(.send(peer, ["t": "welcome", "p": IntercomDoc.proof(secret, "m|\(n)|\(q.nonce)|\(q.bind)")]))
        out.append(.join(peer))
        return out
    }

    /// A place without a number for one more director's phone; a new one when all are in use.
    private mutating func directorSeat(for p: Person, now: Date) -> (id: UUID, new: Bool)? {
        let l = doc.seats.filter { $0.director && $0.number == nil }
        func empty(_ s: IntercomSeat, _ time: Double) -> Bool {
            people.values.allSatisfy { x in x.seat != s.id || x.gone.map { now.timeIntervalSince($0) >= time } == true }
        }
        if let s = l.first(where: { s in !people.values.contains { $0.seat == s.id } }) ?? l.first(where: { empty($0, 60) }) { return (s.id, false) }
        guard l.count < Self.maxDirectorSeats else { return l.first { free($0.id, for: p) }.map { ($0.id, false) } }
        let taken = Set(doc.seats.map(\.role))
        let role = taken.contains(directorRole) ? (2...99).map { "\(directorRole) \($0)" }.first { !taken.contains($0) } ?? directorRole : directorRole
        let s = IntercomSeat(number: nil, role: role, director: true)
        doc.seats.append(s)
        return (s.id, true)
    }

    /// May this person sit here: nobody on it (or lost just now), and director seats only for directors.
    func free(_ id: UUID, for p: Person) -> Bool {
        guard let s = seat(id), !s.director || p.director else { return false }
        return !people.values.contains { $0.seat == id && $0.peer != p.peer && ($0.gone == nil || $0.held && $0.dev != p.dev) }
    }
    /// A dropped person whose seat is taken picks another one when they return.
    private mutating func release(_ id: UUID, except peer: String) {
        for x in people.values where x.seat == id && x.peer != peer && x.gone != nil { people[x.peer] = nil }
    }
    private mutating func setName(_ id: UUID?, _ name: String) -> Bool {
        guard let i = doc.seats.firstIndex(where: { $0.id == id }), doc.seats[i].name != name else { return false }
        doc.seats[i].name = name
        return true
    }

    /// Nobody but a director carries a director's name. What people see as the director comes from the Mac's own
    /// marks (`dir`, `lead`), never from a name.
    private func looksLikeDirector(_ s: String, _ p: Person) -> Bool {
        let plain = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter }
        return !p.director && ["감독", "감독님", "director", "hongmix", directorRole.lowercased(), macName.lowercased()].contains(plain)
    }

    // MARK: Calls

    private mutating func call(_ k: String, from node: String, now: Date) -> [Out] {
        var out: [Out] = []
        let all = k == "all", num = seat(people[node]?.seat)?.number
        for to in reach(k, from: node) {
            let c = Call(id: nextID, from: node, all: all, at: now)
            nextID += 1
            if to == "mac" {
                olderCalls = macCalls.filter { $0.from != node }
                mac.call = c
                out.append(.ring(name: name(node), number: num, all: all))
                continue
            }
            people[to]?.ear.call = c
            out.append(.send(to, ["t": "called", "name": name(node), "num": num ?? NSNull(), "all": all, "dir": directs(node)]))
        }
        return out
    }
    private func answered(_ c: Call, by node: String) -> [Out] {
        c.from == "mac" ? [.answered(name(node))]
            : people[c.from] == nil ? [] : [.send(c.from, ["t": "answered", "name": name(node), "dir": directs(node)])]
    }
    /// The talk key that answers a call.
    func answerKey(_ c: Call, for node: String) -> String { key(of: c.from, for: node) }

    // MARK: Changing number, role, name

    static func label(_ s: IntercomSeat) -> String { s.number.map(String.init) ?? s.role }

    private mutating func edit(_ peer: String, _ m: [String: Any]) -> [Out] {
        guard let p = people[peer] else { return [] }
        let locked = !doc.phoneEdit && !p.director       // coming in is always possible: a place and a name
        func err(_ c: String) -> [Out] { [.send(peer, ["t": "err", "c": c])] }
        var out: [Out] = []
        let nm = Self.string(m["name"]).map { IntercomDoc.clean($0) }
        if let nm, looksLikeDirector(nm, p) { return err("dir") }
        let cur = seat(p.seat)
        if locked, p.entered, cur != nil { return err("locked") }
        var newSeat: UUID?, newNumber: Int??, newRole: String?
        if let s = Self.string(m["seat"]) {
            guard let id = UUID(uuidString: s), seat(id) != nil else { return err("taken") }
            if id != p.seat { guard free(id, for: p) else { return err("taken") }; newSeat = id }
        } else if let c = cur, !locked {
            if let v = m["num"] {
                let n = v is NSNull ? nil : Self.int(v)
                if !(v is NSNull) { guard let n, IntercomDoc.validNumber(n) else { return err("num") } }
                if n != c.number {
                    if let n, doc.seats.contains(where: { $0.number == n }) { return err("dup") }
                    newNumber = .some(n)
                }
            }
            if let r = Self.string(m["role"]).map({ IntercomDoc.clean($0) }), !r.isEmpty, r != c.role {
                if looksLikeDirector(r, p) { return err("dir") }       // nobody else can look like one
                newRole = r
            }
        }
        if let c = cur, newSeat != nil || newNumber != nil || newRole != nil, tally(c.id) == .program {
            if let nm, setName(c.id, nm) { out.append(.changed) }
            asks.removeAll { $0.peer == peer }
            let to = newSeat.flatMap { seat($0) }.map(Self.label) ?? newNumber.map { $0.map(String.init) ?? "–" } ?? newRole ?? ""
            asks.append(Ask(id: nextID, peer: peer, seat: c.id, name: nm.flatMap { $0.isEmpty ? nil : $0 } ?? c.title,
                            from: newRole != nil && newSeat == nil && newNumber == nil ? c.role : Self.label(c), to: to,
                            newSeat: newSeat, newNumber: newNumber, newRole: newRole))
            nextID += 1
            return out
        }
        out += apply(peer, newSeat, newNumber, newRole)
        if let nm, setName(people[peer]?.seat, nm) { out.append(.changed) }
        return out
    }

    private mutating func apply(_ peer: String, _ newSeat: UUID?, _ newNumber: Int??, _ newRole: String?) -> [Out] {
        guard let p = people[peer] else { return [] }
        var out: [Out] = []
        if let to = newSeat {
            guard free(to, for: p) else { return [.send(peer, ["t": "err", "c": "taken"])] }
            release(to, except: peer)
            let nm = seat(p.seat)?.name ?? ""
            _ = setName(p.seat, "")
            people[peer]?.seat = to
            if !nm.isEmpty { _ = setName(to, nm) }
            out.append(.changed)
        }
        guard let i = doc.seats.firstIndex(where: { $0.id == people[peer]?.seat }) else { return out }
        if let n = newNumber {
            if let v = n, doc.seats.contains(where: { $0.number == v }) { return out + [.send(peer, ["t": "err", "c": "dup"])] }
            doc.seats[i].number = n
            out.append(.changed)
        }
        if let r = newRole { doc.seats[i].role = r; out.append(.changed) }
        return out
    }

    /// The first answer counts, from the window or a director's phone.
    mutating func decide(_ id: Int, _ ok: Bool) -> [Out] {
        guard let i = asks.firstIndex(where: { $0.id == id }) else { return [] }
        let a = asks.remove(at: i)
        guard ok else { return [.send(a.peer, ["t": "err", "c": "kept"])] }
        return apply(a.peer, a.newSeat, a.newNumber, a.newRole)
    }

    // MARK: The HongMix window

    enum EditError: Error { case number, duplicate }

    mutating func addSeat(_ s: IntercomSeat) throws {
        if let n = s.number {
            guard IntercomDoc.validNumber(n) else { throw EditError.number }
            guard !doc.seats.contains(where: { $0.number == n }) else { throw EditError.duplicate }
        }
        doc.seats.append(s)
        sortSeats()
    }
    mutating func updateSeat(_ s: IntercomSeat) throws {
        guard let i = doc.seats.firstIndex(where: { $0.id == s.id }) else { return }
        if let n = s.number {
            guard IntercomDoc.validNumber(n) else { throw EditError.number }
            guard !doc.seats.contains(where: { $0.number == n && $0.id != s.id }) else { throw EditError.duplicate }
        }
        let was = doc.seats[i]
        doc.seats[i] = s
        if was.director != s.director {
            for k in people.keys where people[k]?.link == .seat(s.id) { people[k]?.director = s.director; people[k]?.ear.talk = [] }
            // nobody without the rights stays on a director's seat
            for (k, p) in people where !p.director && seat(p.seat)?.director == true { unseat(k) }
        }
        sortSeats()
    }
    private mutating func unseat(_ peer: String) { people[peer]?.seat = nil; people[peer]?.entered = false; people[peer]?.ear.talk = [] }
    /// The person on it stays connected and picks another seat.
    mutating func removeSeat(_ id: UUID) -> [Out] {
        doc.seats.removeAll { $0.id == id }
        tallies[id] = nil
        var out: [Out] = []
        for p in people.values where p.link == .seat(id) { out += p.gone == nil ? kick(p.peer, "link") : []; people[p.peer] = nil }
        for k in people.keys where people[k]?.seat == id {
            if people[k]?.gone != nil { people[k] = nil } else { unseat(k) }
        }
        asks.removeAll { $0.seat == id || $0.newSeat == id }
        return out
    }
    /// A new link: the old one is dead and whoever used it is disconnected. The other links go on working.
    mutating func renewLink(_ link: IntercomLink) -> [Out] {
        switch link {
        case .crew: doc.openSecret = IntercomDoc.random(24)
        case .director: doc.directorSecret = IntercomDoc.random(24)
        case .seat(let id):
            guard let i = doc.seats.firstIndex(where: { $0.id == id }) else { return [] }
            doc.seats[i].secret = IntercomDoc.random(24)
        }
        var out: [Out] = []
        for p in people.values where p.link == link && !p.demo { out += p.gone == nil ? kick(p.peer, "link") : []; people[p.peer] = nil }
        return out
    }
    /// Every link dead at once, the way to this Mac too: whoever has an old link does not even find the door.
    mutating func renewAll() -> [Out] {
        doc.room = IntercomDoc.random(24); doc.key = IntercomDoc.random(24); doc.page = IntercomDoc.random(16)
        doc.openSecret = IntercomDoc.random(24); doc.directorSecret = IntercomDoc.random(24)
        for i in doc.seats.indices { doc.seats[i].secret = IntercomDoc.random(24) }
        var out: [Out] = pending.keys.map { .drop($0) }
        pending = [:]
        for p in people.values where !p.demo { out += p.gone == nil ? kick(p.peer, "link") : []; people[p.peer] = nil }
        return out
    }
    /// By number; seats without one last.
    mutating func sortSeats() {
        doc.seats = doc.seats.enumerated().sorted { a, b in
            let x = a.element.number ?? Int.max, y = b.element.number ?? Int.max
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    mutating func macCall(_ key: String, now: Date) -> [Out] { call(key, from: "mac", now: now) }
    /// Answers the waiting call; returns the talk key to open.
    /// `key` = the caller to answer, nil = the newest call.
    mutating func macAnswer(_ key: String? = nil) -> (key: String, out: [Out])? {
        guard let c = macCalls.last(where: { key == nil || answerKey($0, for: "mac") == key }) else { return nil }
        keepMacCalls { $0.id != c.id }
        return (answerKey(c, for: "mac"), answered(c, by: "mac"))
    }
    /// Takes a call away without an answer. nil = every call.
    mutating func macClear(_ key: String? = nil) {
        let gone = macCalls.filter { key == nil || answerKey($0, for: "mac") == key }.map(\.id)
        keepMacCalls { !gone.contains($0.id) }
    }
    /// Calls waiting for the window, oldest first. `mac.call` is the newest.
    var macCalls: [Call] { olderCalls + (mac.call.map { [$0] } ?? []) }
    private mutating func keepMacCalls(_ keep: (Call) -> Bool) {
        olderCalls = macCalls.filter { keep($0) && people[$0.from] != nil }
        mac.call = olderCalls.popLast()
    }

    // MARK: What a phone shows

    func state(for peer: String) -> [String: Any]? {
        guard let p = people[peer], p.gone == nil else { return nil }
        let own = seat(p.seat)
        var me: [String: Any] = ["dir": p.director, "wait": asks.contains { $0.peer == peer }]
        if let s = own {
            me["seat"] = s.id.uuidString; me["num"] = s.number ?? NSNull(); me["role"] = s.role; me["name"] = s.name
            me["tally"] = tally(s.id).rawValue
        }
        let seats = doc.seats.filter { !$0.director || p.director }.map { s -> [String: Any] in
            let who = person(on: s.id)
            var d: [String: Any] = ["id": s.id.uuidString, "num": s.number ?? NSNull(), "role": s.role, "name": s.name,
                                    "free": free(s.id, for: p)]
            d["on"] = who.map { live($0) } ?? false
            d["lost"] = lost(who)
            if noCamera.contains(s.id) { d["cam"] = false }
            // a camera learns only who talks to it, not who talks to whom
            d["talk"] = who.map { w in live(w) && !w.ear.micOff && (p.director ? !w.ear.talk.isEmpty : w.ear.talk.contains { reach($0, from: w.peer).contains(peer) }) } ?? false
            if p.director {
                d["tally"] = tally(s.id).rawValue
                d["dir"] = who?.director ?? s.director
            }
            return d
        }
        var rows: [String: Any] = [:]
        for k in Set(p.ear.rows.keys).union(["dir", "all", "pgm"]) { let r = p.ear.row(k); rows[k] = ["on": r.on, "vol": Int(r.vol)] }
        var d: [String: Any] = ["t": "state", "me": me, "seats": seats, "rows": rows, "mic": p.ear.micOff, "snd": p.ear.soundOff,
                                "who": speaking(to: peer), "lead": speaking(to: peer, only: { $0 == "mac" || !p.director && directs($0) }), "macName": macName, "pic": mayWatch(p),
                                "edit": doc.phoneEdit || p.director]
        if !programName.isEmpty { d["pgm"] = programName }
        if let c = p.ear.call {
            d["call"] = ["id": c.id, "k": answerKey(c, for: peer), "name": name(c.from),
                         "num": seat(people[c.from]?.seat)?.number ?? NSNull(), "all": c.all, "dir": directs(c.from)] as [String: Any]
        }
        if p.director { d["ask"] = asks.map { ["id": $0.id, "name": $0.name, "from": $0.from, "to": $0.to] as [String: Any] } }
        return d
    }

    // MARK: Demo crew (no phones, no network)

    mutating func demoTalk(_ peer: String, _ keys: Set<String>) {
        guard people[peer]?.demo == true else { return }
        people[peer]?.ear.talk = keys
    }
    mutating func demoCall(_ peer: String, now: Date) -> [Out] {
        people[peer]?.demo == true ? call("dir", from: peer, now: now) : []
    }
    /// Demo people with a call waiting for `after` seconds answer it. Returns who did.
    mutating func demoAnswers(now: Date, after: Double) -> [(peer: String, name: String)] {
        people.values.filter { p in p.demo && p.ear.call.map { now.timeIntervalSince($0.at) >= after } == true }
            .sorted { $0.peer < $1.peer }.map { p in
                people[p.peer]?.ear.call = nil
                return (p.peer, name(p.peer))
            }
    }

    static func demo(_ l: [(number: Int, role: String, name: String, input: UUID)]) -> IntercomRoom {
        var r = IntercomRoom(doc: IntercomDoc())
        for (i, x) in l.enumerated() {
            let s = IntercomSeat(number: x.number, role: x.role, name: x.name, source: .input(x.input))
            guard (try? r.addSeat(s)) != nil else { continue }
            var p = Person(peer: "demo-\(i)", dev: "demo-\(i)", seat: s.id)
            p.entered = true; p.demo = true; p.path = "local"
            r.people[p.peer] = p
        }
        return r
    }
}

/// Talk keys held from outside (Companion, IntercomTalkHold): each stays open only while it is renewed, so a lost
/// release, a crashed Companion or a dead network closes the microphone by itself.
struct IntercomHolds {
    static let time = 3.0
    private var until: [String: Double] = [:]
    var isEmpty: Bool { until.isEmpty }
    mutating func renew(_ key: String, now: Double) { until[key] = now + Self.time }
    mutating func drop(_ key: String) { until[key] = nil }
    mutating func clear() { until = [:] }
    /// Keys not renewed in time; they are forgotten here.
    mutating func expired(now: Double) -> [String] {
        let old = until.filter { now >= $0.value }.keys.sorted()
        old.forEach { until[$0] = nil }
        return old
    }
}

/// Size and data rate of the phone picture. They go together: a large picture at a low rate breaks up, a small one stays
/// recognizable (measured with basketball and news at 15 pictures a second).
struct IntercomPictureRules: Equatable {
    struct Step: Equatable { var width: Int, height: Int, kbps: Int }
    static let steps = [Step(width: 1280, height: 720, kbps: 600), Step(width: 960, height: 540, kbps: 400), Step(width: 640, height: 360, kbps: 250)]
    static let heights = steps.map(\.height), rates = [250, 400, 600, 900]
    /// What all phones outside this network may take together from the venue's upload (Auto).
    static let uploadKbps = 3000
    /// 0 = Auto.
    var height = 0, kbps = 0
    private var level = 0
    private var changed = -1e9, late = -1e9, wait = 30.0
    private var hiccups: [String: [Double]] = [:]           // phone -> when its line did not keep up, the last 15 s

    init(height: Int = 0, kbps: Int = 0) {
        self.height = Self.heights.contains(height) ? height : 0
        self.kbps = Self.rates.contains(kbps) ? kbps : 0
    }

    func now(outside: Int) -> Step {
        if height == 0 && kbps == 0 {
            let l = Self.steps.indices.first { $0 >= level && Self.steps[$0].kbps * outside <= Self.uploadKbps } ?? Self.steps.count - 1
            return Self.steps[l]
        }
        var s = height == 0 ? Self.steps.first { $0.kbps <= kbps } ?? Self.steps[Self.steps.count - 1] : Self.steps.first { $0.height == height } ?? Self.steps[0]
        if kbps > 0 { s.kbps = kbps }
        return s
    }
    /// Chosen by hand and too little data for this size.
    var tooLittle: Bool { height > 0 && kbps > 0 && Self.steps.contains { $0.height == height && $0.kbps > kbps } }

    /// A phone's line did not keep up. Once is a hiccup, twice within 15 s is a slow line. Auto goes down only when most of those who
    /// look have one (a single slow phone among others just gets fewer pictures), and up again after a while, longer each time it was too early.
    mutating func behind(_ t: Double, _ peer: String = "", viewers: Int = 1) {
        hiccups[peer, default: []].append(t)
        hiccups = hiccups.mapValues { $0.filter { t - $0 < 15 }.suffix(2) }.filter { !$0.value.isEmpty }
        guard hiccups.count * 2 > viewers else { return }
        late = t
        guard hiccups.values.filter({ $0.count > 1 }).count * 2 > viewers, height == 0, kbps == 0, t - changed > 3, level < Self.steps.count - 1 else { return }
        if t - changed < 60, changed > 0 { wait = min(300, wait * 2) }
        level += 1; changed = t; hiccups = [:]
    }
    mutating func tick(_ t: Double) {
        guard level > 0, t - late > wait, t - changed > wait else { return }
        level -= 1; changed = t
    }
}
