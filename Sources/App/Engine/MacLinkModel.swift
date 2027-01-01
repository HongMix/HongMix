import Foundation
import CryptoKit

// The Mac link without sockets and app types (tests/maclink): pairing, encryption, messages, what is sent first.
// Pairing based on PR #162 by otiumvisuals (PIN lifetime, one-time key agreement); the exchange itself is new.

enum MacLinkProto {
    /// Raised when the messages change: both Macs need the same.
    static let version = 1
    static let port: UInt16 = 8097
    static let service = "_hongmix-link._tcp"
    static let maxFrame = 8 << 20
    /// Before sign-in nobody may send more than this in one frame.
    static let maxHello = 4096
    static let maxSubs = 4

    /// Clock for "how long ago": does not jump, and counts on while the Mac sleeps.
    static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    static func cleanName(_ s: String?, or other: String) -> String {
        let t = String((s ?? "").unicodeScalars.filter { !hidden($0) }).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? other : String(t.prefix(40))
    }
    /// Control characters and the ones that change the writing direction.
    static func hidden(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory { case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate: return true; default: return false }
    }
}

/// Why a link was refused or closed. The texts are in MacLink.swift.
enum LinkRefusal: String, Codable, Error {
    case version, pin, noPin, full, unknown, proof, garbage, usedPin
    case removed, off, left, replaced, busy, lost, silent, slow, unreachable
}

// MARK: - PIN on the main Mac

/// 6 digits, 10 minutes, one use. Any attempt that fails replaces it; after five in a row a person has to ask for a
/// new one, so that a machine on the network can't keep guessing.
struct LinkPin: Equatable {
    static let life = 600.0, maxFailures = 5
    private(set) var pin: String?
    private(set) var ends = 0.0
    private(set) var failures = 0
    private(set) var busy = false

    static func random() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }     // the system's secure generator
    static func digits(_ s: String) -> [UInt8]? {
        let d = s.utf8.filter { $0 != 32 && $0 != 45 }
        return d.count == 6 && d.allSatisfy { (48...57).contains($0) } ? d.map { $0 - 48 } : nil
    }

    mutating func show(now: Double, pin p: String = random()) { pin = p; ends = now + Self.life; failures = 0; busy = false }
    mutating func hide() { self = LinkPin() }
    func open(_ now: Double) -> Bool { pin != nil && now < ends }
    /// One attempt at a time: a second one next to it would get a second guess at the same PIN.
    mutating func begin(now: Double) -> Result<String, LinkRefusal> {
        guard let p = pin, now < ends else { return .failure(.noPin) }
        guard !busy else { return .failure(.busy) }
        busy = true
        return .success(p)
    }
    mutating func finish(ok: Bool, now: Double) {
        guard busy else { return }
        let f = failures + 1
        hide()
        if !ok, f < Self.maxFailures { show(now: now); failures = f } else if !ok { failures = f }
    }
    /// true = it changed (ran out).
    mutating func tick(now: Double) -> Bool {
        guard pin != nil, !busy, now >= ends else { return false }
        hide(); return true
    }
}

// MARK: - Sign-in

/// One message of the sign-in, JSON. Every field is optional so that another version can still be read far enough to say so.
struct LinkHello: Codable {
    var t: String
    var v: Int? = nil
    var app: String? = nil
    var name: String? = nil
    var id: String? = nil
    var purpose: String? = nil
    var pair: Bool? = nil
    var key: Data? = nil
    /// commitment, its nonce, or a proof
    var x: Data? = nil
    var why: String? = nil
}

struct LinkIdentity { var id: String; var name: String; var app: String }
enum LinkPurpose: String { case control, file }

/// Sign-in of one connection, both sides, without the network: feed it frames, send what it returns.
///
/// Every connection makes new Curve25519 keys. T is the hash of both hello messages, so it covers both public keys, names,
/// versions and the purpose.
///
/// Pairing (as Bluetooth passkey entry): for each of the 6 digits both sides first send a commitment
/// HMAC(random 32-byte nonce, role | position | digit | T), then the sub Mac opens its own, the main Mac checks it and only
/// then opens the main Mac's. Why guessing offline fails: a commitment says nothing about the digit until its nonce is
/// shown, and a nonce is shown only after the other side has committed to that digit. A machine in the middle has two
/// different T, so it can't pass commitments on; it must commit to each digit itself, before it can test anything. A wrong
/// digit ends the attempt, the main Mac makes a new PIN and the sub Mac never tries the old one again, so a digit learned
/// from a failed attempt is worth nothing later. All its chances together are about 1 in 18,000 for each PIN a person
/// types. Someone who only listens can work out the PIN afterwards, but it is used up, and the key does not come
/// from it: the long-term key comes from the Curve25519 secret and T.
///
/// Later: both prove that they know the long-term key, mixed with the new Curve25519 secret (old recordings stay closed
/// even if the key gets out).
final class LinkHandshake {
    enum Way { case pair(pin: String), key(Data) }
    struct Done {
        var id: String, name: String, app: String, purpose: LinkPurpose
        var key: Data                       // long-term
        var paired: Bool
        var seal: LinkSeal, open: LinkOpen
    }
    /// What the main Mac's side asks its book.
    struct Book {
        var key: (_ id: String) -> Data?
        var room: (_ id: String) -> Bool
        var beginPin: () -> Result<String, LinkRefusal>
        var endPin: (_ ok: Bool) -> Void
    }

    let isMain: Bool
    private(set) var done: Done?
    /// Sub Mac: this PIN was used in an attempt.
    private(set) var pinSpent = false
    /// The other side's hello arrived (also when it was refused after).
    private(set) var other: LinkHello?
    var otherName: String { MacLinkProto.cleanName(other?.name, or: "Mac") }

    private let me: LinkIdentity, purpose: LinkPurpose
    private let mine = Curve25519.KeyAgreement.PrivateKey()
    private var way: Way?, book: Book?
    private var myHello = Data(), secret = Data(), t = Data(), key = Data()
    private var digits: [UInt8] = [], round = 0
    private var nonce = Data(), theirCommit: Data?
    private var pairing = false, pinOpen = false
    private enum Expect { case hello, commit, reveal, proof, nothing }
    private var expect = Expect.hello

    init(sub me: LinkIdentity, way: Way, purpose: LinkPurpose) { isMain = false; self.me = me; self.way = way; self.purpose = purpose }
    init(main me: LinkIdentity, book: Book) { isMain = true; self.me = me; self.book = book; purpose = .control }
    deinit { fail() }

    /// The attempt is over without success (also: connection gone, too slow).
    func fail() {
        expect = .nothing
        if pinOpen { pinOpen = false; book?.endPin(false) }
    }

    /// Sub Mac: the first frame.
    func start() -> Data {
        var h = LinkHello(t: "hello", v: MacLinkProto.version, app: me.app, name: me.name, id: me.id, purpose: purpose.rawValue, key: mine.publicKey.rawRepresentation)
        if case .pair = way { h.pair = true }
        myHello = Self.data(h)
        return myHello
    }

    /// The answers to a frame. Throws LinkRefusal; `parting` is what to send before closing.
    func receive(_ frame: Data) throws -> [Data] {
        do { return try step(frame) } catch {
            let why = error as? LinkRefusal ?? .garbage
            fail()
            throw why
        }
    }
    static func parting(_ why: LinkRefusal) -> Data { data(LinkHello(t: "no", v: MacLinkProto.version, why: why.rawValue)) }

    private func step(_ frame: Data) throws -> [Data] {
        guard frame.count <= MacLinkProto.maxHello, let m = try? JSONDecoder().decode(LinkHello.self, from: frame) else { throw LinkRefusal.garbage }
        if m.t == "no" { throw LinkRefusal(rawValue: m.why ?? "") ?? .garbage }
        switch (expect, m.t) {
        case (.hello, "hello"): return isMain ? try gotSubHello(m, frame) : try gotMainHello(m, frame)
        case (.commit, "commit"):
            guard let c = m.x, c.count == 32 else { throw LinkRefusal.garbage }
            if isMain, round == 0 {
                switch book!.beginPin() {
                case .failure(let e): throw e
                case .success(let p):
                    pinOpen = true
                    guard let d = LinkPin.digits(p) else { throw LinkRefusal.noPin }
                    digits = d
                }
            }
            theirCommit = c
            expect = .reveal
            return isMain ? [commit()] : [reveal()]
        case (.reveal, "reveal"):
            guard let n = m.x, n.count == 32, let c = theirCommit,
                  HMAC<SHA256>.isValidAuthenticationCode(c, authenticating: text(main: !isMain), using: SymmetricKey(data: n)) else { throw LinkRefusal.pin }
            theirCommit = nil
            let answer = isMain ? [reveal()] : []
            round += 1
            if round < digits.count {
                expect = .commit
                return isMain ? answer : [commit()]
            }
            key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: t, info: Data("hongmix link: long-term key".utf8), outputByteCount: 32).bytes
            expect = .proof
            return isMain ? answer : [proof()]
        case (.proof, "proof"):
            guard let x = m.x, HMAC<SHA256>.isValidAuthenticationCode(x, authenticating: t, using: derived(isMain ? "sub proof" : "main proof")) else {
                throw pairing ? LinkRefusal.pin : .proof
            }
            expect = .nothing
            if pinOpen { pinOpen = false; book?.endPin(true) }
            done = Done(id: other?.id ?? "", name: otherName, app: MacLinkProto.cleanName(other?.app, or: "?"),
                        purpose: isMain ? LinkPurpose(rawValue: other?.purpose ?? "") ?? .control : purpose, key: key, paired: pairing,
                        seal: LinkSeal(derived(isMain ? "main to sub" : "sub to main")), open: LinkOpen(derived(isMain ? "sub to main" : "main to sub")))
            return isMain ? [proof()] : []
        default: throw LinkRefusal.garbage
        }
    }

    private func gotSubHello(_ m: LinkHello, _ frame: Data) throws -> [Data] {
        other = m
        guard m.v == MacLinkProto.version else { throw LinkRefusal.version }
        guard let id = m.id, UUID(uuidString: id) != nil, LinkPurpose(rawValue: m.purpose ?? "") != nil, let book else { throw LinkRefusal.garbage }
        pairing = m.pair == true
        if pairing {
            guard m.purpose == LinkPurpose.control.rawValue else { throw LinkRefusal.garbage }
            guard book.room(id) else { throw LinkRefusal.full }
        } else {
            guard let k = book.key(id), k.count == 32 else { throw LinkRefusal.unknown }
            key = k
        }
        myHello = Self.data(LinkHello(t: "hello", v: MacLinkProto.version, app: me.app, name: me.name, id: me.id, key: mine.publicKey.rawRepresentation))
        try agree(m.key, sub: frame, main: myHello)
        expect = pairing ? .commit : .proof
        return [myHello]
    }

    private func gotMainHello(_ m: LinkHello, _ frame: Data) throws -> [Data] {
        other = m
        guard m.v == MacLinkProto.version else { throw LinkRefusal.version }
        guard let id = m.id, UUID(uuidString: id) != nil else { throw LinkRefusal.garbage }
        try agree(m.key, sub: myHello, main: frame)
        switch way! {
        case .key(let k):
            key = k
            expect = .proof
            return [proof()]
        case .pair(let pin):
            guard let d = LinkPin.digits(pin) else { throw LinkRefusal.pin }
            pairing = true; digits = d; pinSpent = true
            expect = .commit
            return [commit()]
        }
    }

    private func agree(_ theirs: Data?, sub: Data, main: Data) throws {
        guard let theirs, let pub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let s = try? mine.sharedSecretFromKeyAgreement(with: pub) else { throw LinkRefusal.garbage }
        secret = s.withUnsafeBytes { Data($0) }
        var h = SHA256()
        for part in [Data("hongmix link 1".utf8), sub, main] {      // lengths too: nothing can move from one part to the next
            withUnsafeBytes(of: UInt64(part.count).bigEndian) { h.update(bufferPointer: $0) }
            h.update(data: part)
        }
        t = Data(h.finalize())
    }

    private func text(main: Bool) -> Data { Data([main ? 1 : 0, UInt8(round), digits[round]]) + t }
    private func commit() -> Data {
        nonce = SymmetricKey(size: .bits256).bytes
        if !isMain { expect = .commit }
        return Self.data(LinkHello(t: "commit", x: Data(HMAC<SHA256>.authenticationCode(for: text(main: isMain), using: SymmetricKey(data: nonce)))))
    }
    private func reveal() -> Data { Self.data(LinkHello(t: "reveal", x: nonce)) }
    private func proof() -> Data {
        Self.data(LinkHello(t: "proof", x: Data(HMAC<SHA256>.authenticationCode(for: t, using: derived(isMain ? "main proof" : "sub proof")))))
    }
    private func derived(_ what: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret + key), salt: t, info: Data(("hongmix link: " + what).utf8), outputByteCount: 32)
    }
    private static func data(_ h: LinkHello) -> Data { (try? JSONEncoder().encode(h)) ?? Data() }
}

extension SymmetricKey {
    var bytes: Data { withUnsafeBytes { Data($0) } }
}

// MARK: - Sealed frames

/// One direction of a signed-in connection. The nonce is a counter both sides keep and never send: a frame that was
/// changed, left out, repeated or moved can't be opened, and the connection closes.
struct LinkSeal {
    private let key: SymmetricKey
    private var n: UInt64 = 0
    init(_ k: SymmetricKey) { key = k }
    static let extra = 16
    mutating func seal(_ d: Data) throws -> Data {
        let b = try ChaChaPoly.seal(d, using: key, nonce: LinkSeal.nonce(n))
        n += 1
        return Data(b.ciphertext + b.tag)           // indices from 0
    }
    static func nonce(_ n: UInt64) -> ChaChaPoly.Nonce {
        try! ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: n.bigEndian) { Data($0) })      // always 12 bytes
    }
}
struct LinkOpen {
    private let key: SymmetricKey
    private var n: UInt64 = 0
    init(_ k: SymmetricKey) { key = k }
    mutating func open(_ d: Data) throws -> Data {
        guard d.count >= LinkSeal.extra else { throw LinkRefusal.garbage }
        let p = try ChaChaPoly.open(.init(nonce: LinkSeal.nonce(n), ciphertext: d.dropLast(16), tag: d.suffix(16)), using: key)
        n += 1
        return p
    }
}

/// 4 bytes length, then the frame.
struct LinkFrames {
    private var buf = Data()
    private var at = 0
    var limit = MacLinkProto.maxHello
    static func wrap(_ d: Data) -> Data { withUnsafeBytes(of: UInt32(d.count).bigEndian) { Data($0) } + d }
    mutating func add(_ d: Data) {
        if at > 0 { buf.removeSubrange(buf.startIndex..<buf.startIndex + at); at = 0 }
        buf.append(d)
    }
    /// The next complete frame; nil = more is needed. Throws when the other side announces too much.
    mutating func next() throws -> Data? {
        guard buf.count - at >= 4 else { return nil }
        let s = buf.startIndex + at
        let n = buf[s..<s + 4].reduce(0) { $0 << 8 | Int($1) }
        guard n > 0, n <= limit else { throw LinkRefusal.garbage }
        guard buf.count - at >= 4 + n else { return nil }
        at += 4 + n
        return Data(buf[s + 4..<s + 4 + n])
    }
}

// MARK: - Messages

/// Inside a sealed frame: kind, length of the head, head (JSON), body.
struct LinkMessage {
    enum Kind: UInt8 { case ping = 1, pong, command, reply, state, fast, use, info, bye, dial, offer, accept, chunk, got, end, finished }
    struct Head: Codable, Equatable {
        var id: UInt64? = nil
        var tool: String? = nil
        var name: String? = nil
        var err: String? = nil
        var why: String? = nil
        /// use: tools the sub Mac operates now. info: tools it may NOT operate.
        var tools: [String]? = nil
        /// info: tools whose state is too large to be sent.
        var large: [String]? = nil
        var app: String? = nil
        var t0: Double? = nil, t1: Double? = nil, t2: Double? = nil
        /// files
        var size: Int64? = nil, at: Int64? = nil
        var sha: String? = nil, kind: String? = nil, token: String? = nil
        var last: Bool? = nil
    }
    var kind: Kind
    var head = Head()
    var body = Data()

    var data: Data {
        var h = head == Head() ? Data() : (try? JSONEncoder().encode(head)) ?? Data()
        if h.count > 65535 { h = Data() }           // can't happen: every text in it is cut to size before
        return Data([kind.rawValue, UInt8(h.count >> 8 & 255), UInt8(h.count & 255)]) + h + body
    }
    /// Data that can become one sealed frame.
    static let maxBody = MacLinkProto.maxFrame - 70_000

    enum Parsed { case message(LinkMessage), skip }
    static func parse(_ d: Data) throws -> Parsed {
        guard d.count >= 3 else { throw LinkRefusal.garbage }
        let s = d.startIndex, n = Int(d[s + 1]) << 8 | Int(d[s + 2])
        guard d.count >= 3 + n else { throw LinkRefusal.garbage }
        guard let k = Kind(rawValue: d[s]) else { return .skip }           // a later addition
        let head = n == 0 ? Head() : try JSONDecoder().decode(Head.self, from: d[(s + 3)..<(s + 3 + n)])
        return .message(LinkMessage(kind: k, head: head, body: Data(d[(s + 3 + n)...])))
    }
}

/// What waits to be sent. Commands, answers and pings go first and in order. Of a state or a fast value only the newest per
/// tool waits, so a slow sub Mac gets fewer updates, never old ones, and the memory stays small. Sealing happens when a
/// message leaves, not when it is put in.
struct LinkOutbox {
    /// Over this much on its way: no fast values, no states until it is less again.
    static let busy = 1 << 20
    static let full = 16 << 20
    private var control: [LinkMessage] = [], first = 0
    private(set) var controlBytes = 0
    private var state: [String: LinkMessage] = [:], fast: [String: LinkMessage] = [:]
    private(set) var droppedFast = 0, mergedState = 0
    var isEmpty: Bool { first == control.count && state.isEmpty && fast.isEmpty }

    /// false = far too much waits: close.
    mutating func put(_ m: LinkMessage, unsent: Int) -> Bool {
        switch m.kind {
        case .state:
            if state.updateValue(m, forKey: m.head.tool ?? "") != nil { mergedState += 1 }
        case .fast:
            guard unsent < Self.busy else { droppedFast += 1; return true }
            if fast.updateValue(m, forKey: m.head.tool ?? "") != nil { droppedFast += 1 }
        default:
            control.append(m); controlBytes += m.body.count + 64
            return controlBytes <= Self.full
        }
        return true
    }
    mutating func drop(tool: String) { state[tool] = nil; fast[tool] = nil }
    mutating func next(unsent: Int) -> LinkMessage? {
        if first < control.count {
            let m = control[first]
            first += 1; controlBytes -= m.body.count + 64
            if first == control.count { control.removeAll(keepingCapacity: true); first = 0 }
            else if first > 256 { control.removeFirst(first); first = 0 }
            return m
        }
        guard unsent < Self.busy else { return nil }
        if let k = state.keys.sorted().first { return state.removeValue(forKey: k) }
        if let k = fast.keys.sorted().first { return fast.removeValue(forKey: k) }
        return nil
    }
}

// MARK: - Clock of the main Mac

/// How the two clocks differ, from the ping (as NTP): the sample with the shortest way counts. Held against a clock that
/// does not jump, so that setting this Mac's time does not disturb it.
struct LinkClock {
    private struct Sample { var ahead: Double, way: Double }      // main's time of day minus this Mac's steady clock
    private var samples: [Sample] = []
    static let keep = 16
    /// t0 sent here, t1 arrived there, t2 sent back there, t3 arrived here. t0, t3: steady clock; t1, t2: main's time of day.
    mutating func add(t0: Double, t1: Double, t2: Double, t3: Double) {
        let s = Sample(ahead: ((t1 - t0) + (t2 - t3)) / 2, way: (t3 - t0) - (t2 - t1))
        guard s.ahead.isFinite, s.way.isFinite, s.way >= -0.001, s.way < 2 else { return }
        // can't both be right: the main Mac's time was set
        if let b = best, abs(b.ahead - s.ahead) > (b.way + s.way) / 2 + 0.005 { samples.removeAll() }
        samples.append(s)
        if samples.count > Self.keep { samples.removeFirst() }
    }
    private var best: Sample? { samples.min { $0.way < $1.way } }
    var way: Double? { best?.way }
    /// main's time of day minus this Mac's.
    func offset(steady: Double, wall: Double) -> Double? { best.map { $0.ahead + steady - wall } }
}

/// 0.5, 1, 2, 4, then every 5 s.
struct LinkBackoff {
    private var n = 0
    mutating func next() -> Double { defer { n += 1 }; return min(5, 0.5 * pow(2, Double(min(n, 5)))) }
    mutating func reset() { n = 0 }
}

/// New connections nobody has signed in on: few at a time, few from one address, few per second.
struct LinkDoor {
    static let maxOpen = 12, maxPerPeer = 4, perSecond = 10.0
    private var open: [String: Int] = [:]
    private var tokens = perSecond, last = 0.0
    var count: Int { open.values.reduce(0, +) }
    mutating func enter(_ peer: String, now: Double) -> Bool {
        tokens = min(Self.perSecond, tokens + max(0, now - last) * Self.perSecond); last = now
        guard tokens >= 1, count < Self.maxOpen, open[peer, default: 0] < Self.maxPerPeer else { return false }
        tokens -= 1
        open[peer, default: 0] += 1
        return true
    }
    mutating func leave(_ peer: String) {
        guard let n = open[peer] else { return }
        open[peer] = n > 1 ? n - 1 : nil
    }
}

// MARK: - Who is who

/// A sub Mac as the main Mac keeps it. `key` is a secret: not in logs, project files or the API.
struct LinkSub: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var key: Data
    /// Tools it may not operate (so that a tool added later is allowed, as the default is).
    var denied: [String] = []
    func may(_ tool: String) -> Bool { !denied.contains(tool) }
}
/// The main Mac as a sub Mac keeps it.
struct LinkMain: Codable, Equatable {
    var id: String
    var name: String
    var key: Data
    /// Typed address, "" when it was found by itself.
    var typed = ""
    /// Where it was the last time.
    var last = ""
}

/// "host", "host:port", "[IPv6]:port", bare IPv6.
enum LinkAddress {
    static func parse(_ s: String, port: UInt16 = MacLinkProto.port) -> (host: String, port: UInt16)? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 254, !t.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        if t.hasPrefix("[") {
            guard let e = t.firstIndex(of: "]"), e > t.index(after: t.startIndex) else { return nil }
            let h = String(t[t.index(after: t.startIndex)..<e]), rest = t[t.index(after: e)...]
            if rest.isEmpty { return (h, port) }
            guard rest.first == ":", let p = UInt16(rest.dropFirst()), p > 0 else { return nil }
            return (h, p)
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard !parts[0].isEmpty, let p = UInt16(parts[1]), p > 0 else { return nil }
            return (String(parts[0]), p)
        }
        return (t, port)
    }
    static func text(_ host: String, _ port: UInt16) -> String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

// MARK: - Files

enum LinkFileName {
    /// A name from the other Mac made safe: one plain name in the folder, never a path, never hidden.
    static func clean(_ s: String) -> String {
        var t = String(String.UnicodeScalarView(s.unicodeScalars.filter { !MacLinkProto.hidden($0) }))
        t = t.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        t = t.replacingOccurrences(of: ":", with: "-")
        while let f = t.first, f == "." || f.isWhitespace { t.removeFirst() }
        while let l = t.last, l == "." || l.isWhitespace { t.removeLast() }
        if t.isEmpty { return "file" }
        let ext = (t as NSString).pathExtension, tail = ext.isEmpty || ext.utf8.count > 16 ? "" : "." + ext
        var base = tail.isEmpty ? t : (t as NSString).deletingPathExtension
        while base.utf8.count + tail.utf8.count > 180 { base.removeLast() }     // room for " 12" and the .part ending (255 bytes at most)
        return base + tail
    }
    /// While it is being received. The hash in it: another file of the same name never goes on in it.
    static func part(_ name: String, sha: String) -> String { ".\(name).\(sha.prefix(12)).part" }
    static func numbered(_ name: String, _ n: Int) -> String {
        guard n > 1 else { return name }
        let e = (name as NSString).pathExtension
        return e.isEmpty ? "\(name) \(n)" : "\((name as NSString).deletingPathExtension) \(n).\(e)"
    }
    static func isHash(_ s: String) -> Bool { s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
}

/// Spreads a file over time so that it leaves room for pictures on the same network.
struct LinkPace {
    var bytesPerSecond: Double
    private var next = 0.0
    init(megabits: Double) { bytesPerSecond = max(1, megabits) * 125_000 }
    /// Seconds to wait before this piece. Time that was not used is not made up for.
    mutating func wait(_ bytes: Int, now: Double) -> Double {
        next = max(next, now) + Double(bytes) / bytesPerSecond
        return max(0, next - now - Double(bytes) / bytesPerSecond)
    }
}
