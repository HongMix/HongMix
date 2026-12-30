import Foundation

// Tally from other switchers: bytes in, values out. No sockets here (IntercomTallyLinks.swift). Tested by tests/intercom/run.sh.

/// Reads tally and input names from a Blackmagic ATEM. The only packets it makes are the greeting and
/// acknowledgements: no command is ever sent, so the switcher cannot be changed.
struct ATEMSession {
    struct Flag: OptionSet { let rawValue: UInt8
        static let ackRequest = Flag(rawValue: 1), hello = Flag(rawValue: 2), resend = Flag(rawValue: 4), ack = Flag(rawValue: 16) }
    enum Phase: Equatable { case greeting, loading, ready, full }

    private(set) var phase = Phase.greeting
    private(set) var names: [Int: String] = [:]
    private(set) var mixEffects = 1
    /// The switcher's own tally per source: bit 0 on air, bit 1 next.
    private(set) var bySource: [Int: UInt8] = [:]
    private var byIndex: [UInt8] = []                 // older switchers: inputs 1, 2, 3 …
    private(set) var program: [Int: Int] = [:], preview: [Int: Int] = [:]      // M/E (0 = first) → source
    /// Grows with every command that was understood.
    private(set) var changes = 0
    private var session: UInt16
    private var last: UInt16 = 0                      // last packet taken, in order

    init(session: UInt16 = 0x53AB) { self.session = session }

    private static func packet(_ f: Flag, session: UInt16, ack: UInt16 = 0, _ body: [UInt8] = []) -> [UInt8] {
        let n = 12 + body.count
        return [f.rawValue << 3 | UInt8(n >> 8), UInt8(n & 0xFF), UInt8(session >> 8), UInt8(session & 0xFF),
                UInt8(ack >> 8), UInt8(ack & 0xFF), 0, 0, 0, 0, 0, 0] + body
    }
    var greeting: [UInt8] { Self.packet(.hello, session: session, [1, 0, 0, 0, 0, 0, 0, 0]) }

    /// One UDP packet from the switcher; returns the packets to answer with. Broken ones are ignored.
    mutating func receive(_ d: [UInt8]) -> [[UInt8]] {
        guard d.count >= 12, Int(d[0] & 7) << 8 | Int(d[1]) == d.count else { return [] }
        let f = Flag(rawValue: d[0] >> 3), sid = UInt16(d[2]) << 8 | UInt16(d[3]), id = UInt16(d[10]) << 8 | UInt16(d[11])
        if f.contains(.hello) {
            guard phase == .greeting, d.count >= 13 else { return [] }
            guard d[12] == 2 else { phase = .full; return [] }          // 3 = no free connection
            session = sid
            return [Self.packet(.ack, session: sid)]
        }
        guard phase != .full else { return [] }
        session = sid
        guard f.contains(.ackRequest) else { return [] }
        let next = (last + 1) & 0x7FFF
        if id != next {
            // already taken: acknowledged again. A gap: silence, the switcher sends the missing one again.
            return ((last &- id) & 0x7FFF) < 0x4000 ? [Self.packet(.ack, session: sid, ack: id)] : []
        }
        last = id
        if phase == .greeting { phase = .loading }
        commands(d)
        return [Self.packet(.ack, session: sid, ack: id)]
    }

    private mutating func commands(_ d: [UInt8]) {
        var at = 12
        while at + 8 <= d.count {
            let n = Int(d[at]) << 8 | Int(d[at + 1])
            guard n >= 8, at + n <= d.count else { return }
            command(String(decoding: d[(at + 4)..<(at + 8)], as: UTF8.self), Array(d[(at + 8)..<(at + n)]))
            at += n
        }
    }

    private mutating func command(_ name: String, _ b: [UInt8]) {
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) << 8 | Int(b[i + 1]) : 0 }
        switch name {
        case "_top": if let n = b.first, (1...8).contains(n) { mixEffects = Int(n) }
        case "InPr":
            guard b.count >= 22 else { return }
            let raw = b[2..<22].prefix { $0 != 0 }
            names[u16(0)] = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        case "TlSr":
            let n = u16(0)
            guard b.count >= 2, b.count >= 2 + n * 3 else { return }
            var t: [Int: UInt8] = [:]
            for i in 0..<n { t[u16(2 + i * 3)] = b[4 + i * 3] & 3 }
            bySource = t
        case "TlIn":
            let n = u16(0)
            guard b.count >= 2, b.count >= 2 + n else { return }
            byIndex = b[2..<(2 + n)].map { $0 & 3 }
        case "PrgI": if b.count >= 4 { program[Int(b[0])] = u16(2) }
        case "PrvI": if b.count >= 4 { preview[Int(b[0])] = u16(2) }
        case "InCm": phase = .ready
        default: return
        }
        changes += 1
    }

    /// `me`: 0 = as the switcher reports it (all its mix effects), 1… = only that M/E.
    func tally(_ source: Int, me: Int) -> IntercomTally {
        guard phase == .ready else { return .unknown }
        if me > 0 {
            guard let p = program[me - 1] else { return .unknown }
            return p == source ? .program : preview[me - 1] == source ? .preview : .idle
        }
        let v: UInt8
        if let s = bySource[source] { v = s }
        else if bySource.isEmpty, byIndex.indices.contains(source &- 1) { v = byIndex[source &- 1] }
        else { return .unknown }
        return v & 1 != 0 ? .program : v & 2 != 0 ? .preview : .idle
    }

    /// Camera inputs with their names, for the picker.
    var inputs: [(id: Int, name: String)] { names.filter { (1...999).contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
}

struct TSLTally: Equatable { var address: Int; var tally: IntercomTally; var text: String }

/// TSL UMD tally: v3.1, v4 (its v3.1 part) and v5, told apart by their bytes.
enum TSLParser {
    /// `redIsFirst`: in v3.1, tally 1 = on air and tally 2 = next (usual); false = the other way round.
    static func datagram(_ d: [UInt8], redIsFirst: Bool = true) -> [TSLTally] {
        if let v5 = v5(d) { return v5 }
        guard d.count >= 18, d[0] >= 0x80 else { return [] }
        var out: [TSLTally] = [], at = 0
        while at + 18 <= d.count, d[at] >= 0x80 {
            guard let t = v31(Array(d[at..<(at + 18)]), redIsFirst: redIsFirst) else { break }
            out.append(t); at += 18
            if at < d.count, d[at] < 0x80 { break }           // v4: checksum and colors follow, one message per packet
        }
        return out
    }

    private static func text(_ b: ArraySlice<UInt8>) -> String {
        String(decoding: b.filter { $0 >= 0x20 && $0 < 0x7F }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    static func v31(_ d: [UInt8], redIsFirst: Bool) -> TSLTally? {
        guard d.count == 18, d[0] >= 0x80, d[1] < 0x80 else { return nil }
        let one = d[1] & 1 != 0, two = d[1] & 2 != 0
        let red = redIsFirst ? one : two, green = redIsFirst ? two : one
        return TSLTally(address: Int(d[0] & 0x7F), tally: red ? .program : green ? .preview : .idle, text: text(d[2..<18]))
    }

    /// nil = not v5.
    static func v5(_ d: [UInt8]) -> [TSLTally]? {
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        guard d.count >= 6, u16(0) == d.count - 2 else { return nil }
        if d[3] & 2 != 0 { return [] }                         // screen control data: nothing for us
        var out: [TSLTally] = [], at = 6
        while at + 6 <= d.count {
            let ctl = u16(at + 2), n = u16(at + 4)
            if ctl & 0x8000 != 0 { break }                     // control data instead of text: not defined further
            guard at + 6 + n <= d.count else { break }
            let lamps = [ctl & 3, ctl >> 2 & 3, ctl >> 4 & 3]  // right, text, left: 1 red, 2 green, 3 amber
            let t: IntercomTally = lamps.contains { $0 & 1 != 0 } ? .program : lamps.contains(2) ? .preview : .idle
            let raw = d[(at + 6)..<(at + 6 + n)]
            out.append(TSLTally(address: u16(at), tally: t,
                                text: d[3] & 1 != 0 ? String(decoding: Data(raw), as: UTF8.self).filter { $0 >= " " } : text(raw)))
            at += 6 + n
        }
        return out
    }
}

/// The same from a TCP stream, cut anywhere.
struct TSLStream {
    private var buf: [UInt8] = []
    var redIsFirst = true

    mutating func feed(_ d: [UInt8]) -> [TSLTally] {
        buf += d
        var out: [TSLTally] = []
        while !buf.isEmpty {
            if buf[0] == 0xFE {                                // v5: DLE STX, then the message with every FE doubled
                guard buf.count >= 2 else { break }
                guard buf[1] == 0x02 else { buf.removeFirst(); continue }
                var msg: [UInt8] = [], i = 2, broken = false, want = Int.max
                while i < buf.count, msg.count < want {
                    if buf[i] == 0xFE {
                        guard i + 1 < buf.count else { break }
                        if buf[i + 1] != 0xFE { broken = true; break }
                        i += 1
                    }
                    msg.append(buf[i]); i += 1
                    if msg.count == 2 { want = 2 + (Int(msg[0]) | Int(msg[1]) << 8); if want > 4096 || want < 6 { broken = true; break } }
                }
                if broken { buf.removeFirst(2); continue }
                guard msg.count == want else { break }
                out += TSLParser.v5(msg) ?? []
                buf.removeFirst(i)
            } else if buf[0] >= 0x80 {                         // v3.1: 18 bytes, only the first is ≥ 0x80
                if let bad = buf.dropFirst().prefix(17).firstIndex(where: { $0 >= 0x80 }) { buf.removeFirst(bad); continue }
                guard buf.count >= 18 else { break }
                if let t = TSLParser.v31(Array(buf[0..<18]), redIsFirst: redIsFirst) { out.append(t) }
                buf.removeFirst(18)
            } else { buf.removeFirst() }
        }
        if buf.count > 8192 { buf = [] }
        return out
    }
}

/// Who said what last. TSL has no sign of life and many senders speak only on a change, so silence means nothing: the last color
/// stays, also after a TCP connection was closed properly. Only two things make a tally unknown: a TCP connection that breaks and
/// is not back within 5 s, and, only if the user asks for it, a host that says nothing for 30 s.
/// No clock and no I/O of its own, unit-tested.
struct TSLWatch {
    /// What the functions hand on: the new value of an address.
    typealias Values = [Int: (tally: IntercomTally, text: String)]
    static let silence = 30.0, back = 5.0, addresses = 2000

    /// The user's switch: a silent host's tallies become unknown.
    var strict = false
    /// When the last packet came, from anyone who sends TSL.
    private(set) var last: Double?
    private struct Conn { let host: String; let opened: Double; var heard: Double }
    private var owner: [Int: (host: String, conn: Int?)] = [:]       // who spoke last about an address
    private var hosts: [String: Double] = [:]                        // when each was heard last, whatever its port
    private var conns: [Int: Conn] = [:]                             // TCP, open now
    private var broken: [Int: (host: String, until: Double)] = [:]
    var size: Int { max(owner.count, hosts.count, conns.count, broken.count) }

    /// A TCP connection. One from a host whose connection just broke takes over what that one said.
    mutating func opened(_ id: Int, _ host: String, now: Double) {
        conns[id] = Conn(host: host, opened: now, heard: now)
        for (b, v) in broken where v.host == host { hand(b, to: id); broken[b] = nil }
    }

    /// `conn` nil = UDP.
    mutating func hear(_ host: String, _ conn: Int?, _ l: [TSLTally], now: Double) -> Values {
        guard !l.isEmpty || hosts[host] != nil else { return [:] }         // something else than TSL
        last = now; hosts[host] = now
        if let conn { conns[conn]?.heard = now }
        var out: Values = [:]
        for t in l where owner[t.address] != nil || owner.count < Self.addresses {
            owner[t.address] = (host, conn); out[t.address] = (t.tally, t.text)
        }
        if hosts.count > 2 * Self.addresses { let used = Set(owner.values.map(\.host)); hosts = hosts.filter { used.contains($0.key) } }
        return out
    }

    /// `clean`: closed by one of the two ends, not cut.
    mutating func closed(_ id: Int, clean: Bool, now: Double) {
        guard let c = conns.removeValue(forKey: id) else { return }
        if clean { hand(id, to: nil); return }
        // back before the cut was noticed: a connection opened after the last word on this one
        if let n = conns.first(where: { $0.value.host == c.host && $0.value.opened > c.heard }) { hand(id, to: n.key); return }
        if owner.values.contains(where: { $0.conn == id }) { broken[id] = (c.host, now + Self.back) }
    }

    mutating func tick(_ now: Double) -> Values {
        var gone: [Int] = []
        for (id, b) in broken where now >= b.until { gone += owner.filter { $0.value.conn == id }.keys; broken[id] = nil }
        if strict { gone += owner.filter { now - (hosts[$0.value.host] ?? now) > Self.silence }.keys }
        var out: Values = [:]
        for a in gone { owner[a] = nil; out[a] = (.unknown, "") }
        return out
    }

    private mutating func hand(_ id: Int, to: Int?) { for (a, o) in owner where o.conn == id { owner[a] = (o.host, to) } }
}
