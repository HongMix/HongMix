import Foundation
import CryptoKit
import Network

setvbuf(stdout, nil, _IOLBF, 0)
var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1; print("PASS: \(what)") } else { failed += 1; print("FAIL: \(what)") } }
func same<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, a == b ? what : "\(what) — got \(a), expected \(b)") }

let mainMe = LinkIdentity(id: UUID().uuidString, name: "Main", app: "3.0.8")
let subMe = LinkIdentity(id: UUID().uuidString, name: "Sub", app: "3.0.8")

/// A main Mac without sockets.
final class Desk {
    var pin = LinkPin(), subs: [String: Data] = [:], now = 1000.0, full = false
    func side() -> LinkHandshake {
        LinkHandshake(main: mainMe, book: .init(key: { self.subs[$0] }, room: { _ in !self.full },
                                                beginPin: { self.pin.begin(now: self.now) }, endPin: { self.pin.finish(ok: $0, now: self.now) }))
    }
}
func why(_ f: () throws -> Void) -> LinkRefusal? { do { try f(); return nil } catch { return error as? LinkRefusal } }

/// Passes frames until nobody has one. `change` may alter a frame (true = to the main Mac).
func talk(_ s: LinkHandshake, _ m: LinkHandshake, change: (Data, Bool, Int) -> Data = { d, _, _ in d }) -> LinkRefusal? {
    var toMain = [s.start()], toSub: [Data] = [], n = 0
    return why {
        while !toMain.isEmpty || !toSub.isEmpty {
            if !toMain.isEmpty { toSub += try m.receive(change(toMain.removeFirst(), true, n)) }
            else { toMain += try s.receive(change(toSub.removeFirst(), false, n)) }
            n += 1
        }
    }
}

// MARK: PIN
do {
    var p = LinkPin()
    check(!p.open(0), "PIN: none until asked for")
    p.show(now: 0, pin: "123456")
    check(p.open(599) && !p.open(600), "PIN: 10 minutes")
    check((try? p.begin(now: 1).get()) == "123456", "PIN: first attempt gets it")
    check(p.begin(now: 1) == .failure(.busy), "PIN: no second attempt beside the first")
    p.finish(ok: true, now: 2)
    check(p.pin == nil && p.begin(now: 3) == .failure(.noPin), "PIN: used once")
    p.show(now: 0, pin: "123456")
    for i in 1...5 {
        let old = p.pin
        _ = p.begin(now: 1); p.finish(ok: false, now: 1)
        if i == 1 { check(p.pin != nil && p.pin != old, "PIN: a failed attempt makes a new one") }
    }
    check(p.pin == nil && p.failures == 5, "PIN: closed after five failures")
    p.show(now: 0); check(p.tick(now: 601) && p.pin == nil, "PIN: gone when it runs out")
    check(LinkPin.digits("123 456") == [1, 2, 3, 4, 5, 6] && LinkPin.digits("12345") == nil && LinkPin.digits("12345a") == nil && LinkPin.digits("１２３４５６") == nil, "PIN: what counts as one")
}

// MARK: pairing
var longKey = Data()
do {
    let d = Desk(); d.pin.show(now: d.now, pin: "482913")
    let s = LinkHandshake(sub: subMe, way: .pair(pin: "482 913"), purpose: .control), m = d.side()
    same(talk(s, m), nil, "pairing: right PIN")
    check(s.done != nil && s.done?.key == m.done?.key && s.done?.key.count == 32, "pairing: both have the same 32-byte key")
    check(s.done?.name == "Main" && m.done?.name == "Sub" && m.done?.id == subMe.id && m.done?.paired == true, "pairing: names and id")
    check(d.pin.pin == nil, "pairing: the PIN is used up")
    longKey = s.done!.key
    d.subs[subMe.id] = longKey

    // sealed frames
    var a = s.done!.seal, b = m.done!.open, back = m.done!.seal, forth = s.done!.open
    let f1 = try! a.seal(Data("one".utf8)), f2 = try! a.seal(Data("two".utf8)), f3 = try! a.seal(Data("three".utf8))
    check((try? b.open(f1)) == Data("one".utf8), "sealed: opens")
    var c = b; check((try? c.open(f1)) == nil, "sealed: a repeated frame is refused")
    c = b; check((try? c.open(f3)) == nil, "sealed: a frame out of order is refused")
    c = b; var bad = f2; bad[0] ^= 1; check((try? c.open(bad)) == nil, "sealed: an altered frame is refused")
    c = b; bad = f2; bad[bad.count - 1] ^= 1; check((try? c.open(bad)) == nil, "sealed: an altered tag is refused")
    check((try? forth.open(f2)) == nil, "sealed: a frame sent back to its sender is refused")
    check((try? b.open(f2)) == Data("two".utf8), "sealed: the right next one opens")
    check((try? forth.open(try! back.seal(Data("x".utf8)))) != nil, "sealed: the other direction")

    // later, with the key
    let s2 = LinkHandshake(sub: subMe, way: .key(longKey), purpose: .file), m2 = d.side()
    same(talk(s2, m2), nil, "sign-in with the key")
    check(m2.done?.purpose == .file && m2.done?.paired == false, "sign-in: purpose arrives")
    var c1 = m2.done!.open; check((try? c1.open(f1)) == nil, "sign-in: frames of an older connection don't open")
    same(talk(LinkHandshake(sub: subMe, way: .key(Data(count: 32)), purpose: .control), d.side()), .proof, "sign-in: wrong key")
    same(talk(LinkHandshake(sub: LinkIdentity(id: UUID().uuidString, name: "?", app: "1"), way: .key(longKey), purpose: .control), d.side()), .unknown, "sign-in: unknown Mac")
    same(talk(LinkHandshake(sub: subMe, way: .key(longKey), purpose: .control), d.side(), change: { f, toMain, n in
        guard toMain, n == 0 else { return f }
        return Data(String(decoding: f, as: UTF8.self).replacingOccurrences(of: "\"control\"", with: "\"file\"").utf8)
    }), .proof, "sign-in: a changed purpose is noticed")
    // a main Mac that does not have the key
    let liar = Desk(); liar.subs[subMe.id] = Data(repeating: 7, count: 32)
    let s3 = LinkHandshake(sub: subMe, way: .key(longKey), purpose: .control)
    check(talk(s3, liar.side()) != nil && s3.done == nil, "sign-in: a false main Mac gets nowhere")
}
do {
    var wrongAt: [Int] = []
    for w in ["082913", "480913", "482910"] {
        let d = Desk(); d.pin.show(now: d.now, pin: "482913")
        let s = LinkHandshake(sub: subMe, way: .pair(pin: w), purpose: .control), m = d.side()
        var frames = 0
        let r = talk(s, m, change: { f, _, n in frames = n; return f })
        check(r == .pin && s.done == nil && m.done == nil && d.pin.pin != nil && d.pin.pin != "482913" && s.pinSpent, "pairing: wrong PIN \(w), a new one is shown")
        wrongAt.append(frames)
    }
    check(wrongAt[0] < wrongAt[1] && wrongAt[1] < wrongAt[2], "pairing: ends at the first wrong digit")
    let d = Desk(); d.pin.show(now: d.now, pin: "482913"); d.now += 601
    same(talk(LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), d.side()), .noPin, "pairing: PIN ran out")
    same(talk(LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), Desk().side()), .noPin, "pairing: no PIN shown")
    let e = Desk(); e.pin.show(now: e.now, pin: "482913")
    _ = talk(LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), e.side())
    same(talk(LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), e.side()), .noPin, "pairing: the same PIN a second time")
    let g = Desk(); g.pin.show(now: g.now, pin: "482913"); g.full = true
    same(talk(LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), g.side()), .full, "pairing: four sub Macs already")
    check(g.pin.pin == "482913", "pairing: a full list does not use the PIN up")
    // left in the middle
    let h = Desk(); h.pin.show(now: h.now, pin: "482913")
    var m: LinkHandshake? = h.side()
    let s = LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control)
    let first = try! s.receive(m!.receive(s.start())[0])
    _ = try! m!.receive(first[0])
    check(h.pin.begin(now: h.now) == .failure(.busy), "pairing: one attempt at a time")
    m = nil
    check(h.pin.pin != nil && h.pin.pin != "482913", "pairing: an attempt that is left makes a new PIN")
    // versions
    let v = Desk(); v.pin.show(now: v.now, pin: "482913")
    func other(_ f: Data) -> Data { Data(String(decoding: f, as: UTF8.self).replacingOccurrences(of: "\"v\":1", with: "\"v\":2").utf8) }
    let s4 = LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), m4 = v.side()
    same(talk(s4, m4, change: { f, _, n in n == 0 ? other(f) : f }), .version, "version: main Mac notices")
    check(m4.other?.app == "3.0.8" && v.pin.pin == "482913", "version: known who it was, the PIN stays")
    let s5 = LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control)
    same(talk(s5, v.side(), change: { f, _, n in n == 1 ? other(f) : f }), .version, "version: sub Mac notices")
    check(!s5.pinSpent, "version: the sub Mac did not use the PIN")
    same(why { _ = try Desk().side().receive(Data(count: 5000)) }, .garbage, "a long first frame is refused")
    same(why { _ = try Desk().side().receive(Data("{}".utf8)) }, .garbage, "nonsense is refused")
}

// MARK: a machine in the middle
do {
    // passes everything on but puts in its own keys: the commitments don't fit
    struct H: Codable { var t: String; var v: Int?; var app: String?; var name: String?; var id: String?; var purpose: String?; var pair: Bool?; var key: Data?; var x: Data? }
    func swapKey(_ f: Data) -> Data {
        guard var h = try? JSONDecoder().decode(H.self, from: f), h.key != nil else { return f }
        h.key = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        return try! JSONEncoder().encode(h)
    }
    let d = Desk(); d.pin.show(now: d.now, pin: "482913")
    let s = LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), m = d.side()
    check(talk(s, m, change: { f, _, _ in swapKey(f) }) == .pin && s.done == nil && m.done == nil, "middle: other keys are noticed at the first digit")
    // one that speaks to both sides itself and guesses; it learns a digit only after it has committed to it
    var got = 0, subOpened = 0
    let rounds = 3000
    for _ in 0..<rounds {
        let pin = LinkPin.random()
        let real = LinkHandshake(sub: subMe, way: .pair(pin: pin), purpose: .control)
        let mid = Desk(); mid.pin.show(now: 0, pin: LinkPin.random()); mid.now = 0
        let r = talk(real, mid.side())
        if r == nil { got += 1 }
        // how many digits the sub Mac opened before it noticed is what the middle has learned
        subOpened += real.done == nil ? 1 : 0
    }
    check(got <= 1 && subOpened >= rounds - 1, "middle: guessing \(rounds) PINs got \(got) through")
    // what was committed can't be tested against the digits: without the nonce every digit fits as badly
    let t = Desk(); t.pin.show(now: t.now, pin: "482913")
    let s6 = LinkHandshake(sub: subMe, way: .pair(pin: "482913"), purpose: .control), m6 = t.side()
    let hello = s6.start(), answer = try! m6.receive(hello)[0], commit = try! s6.receive(answer)[0]
    let c = try! JSONDecoder().decode(H.self, from: commit)
    check(c.x?.count == 32 && !String(decoding: commit, as: UTF8.self).contains("482"), "middle: the first message about the PIN is a commitment only")
    // skipping the main Mac's commitment: the sub Mac does not open its own
    same(why { _ = try s6.receive(Data("{\"t\":\"reveal\",\"x\":\"\(Data(count: 32).base64EncodedString())\"}".utf8)) }, .garbage, "middle: no opening before the other side has committed")
}

// MARK: frames, messages, outbox
do {
    var f = LinkFrames(); f.limit = 100
    let w = LinkFrames.wrap(Data("hello".utf8)) + LinkFrames.wrap(Data("you".utf8))
    var got: [String] = []
    for b in w { f.add(Data([b])); while let x = try! f.next() { got.append(String(decoding: x, as: UTF8.self)) } }
    same(got, ["hello", "you"], "frames: byte by byte")
    f.add(LinkFrames.wrap(Data(count: 101))); check((try? f.next()) == nil && why { _ = try f.next() } == .garbage, "frames: too long is refused before it is read")
    var z = LinkFrames(); z.add(Data(count: 4)); same(why { _ = try z.next() }, .garbage, "frames: empty is refused")
    let m = LinkMessage(kind: .command, head: .init(id: 7, tool: "replay", name: "play"), body: Data("{}".utf8))
    if case .message(let r) = try! LinkMessage.parse(m.data) { check(r.head == m.head && r.body == m.body && r.kind == .command, "message: there and back") } else { check(false, "message") }
    if case .skip = try! LinkMessage.parse(Data([200, 0, 0])) { check(true, "message: an unknown kind is left out") } else { check(false, "unknown kind") }
    same(why { _ = try LinkMessage.parse(Data([1, 0, 9, 1])) }, .garbage, "message: a wrong length is refused")
    var o = LinkOutbox()
    for i in 0..<5 {
        _ = o.put(LinkMessage(kind: .state, head: .init(tool: "a"), body: Data("\(i)".utf8)), unsent: 2 << 20)
        _ = o.put(LinkMessage(kind: .fast, head: .init(tool: "a"), body: Data("\(i)".utf8)), unsent: 2 << 20)
    }
    _ = o.put(LinkMessage(kind: .reply, head: .init(id: 1)), unsent: 2 << 20)
    check(o.next(unsent: 2 << 20)?.kind == .reply && o.next(unsent: 2 << 20) == nil, "outbox: over 1 MB only answers leave")
    let st = o.next(unsent: 0)
    check(st?.kind == .state && st?.body == Data("4".utf8) && o.next(unsent: 0) == nil && o.droppedFast == 5, "outbox: afterwards the newest state, old fast values are gone")
    var ok = true
    for _ in 0..<20 { ok = o.put(LinkMessage(kind: .reply, body: Data(count: 1 << 20)), unsent: 0) }
    check(!ok, "outbox: far too much closes")
    for i in 0..<600 { var p = LinkOutbox(); _ = p.put(LinkMessage(kind: .reply, head: .init(id: UInt64(i))), unsent: 0) }
    var order = LinkOutbox(), seen: [UInt64] = []
    for i in 0..<1000 { _ = order.put(LinkMessage(kind: .reply, head: .init(id: UInt64(i))), unsent: 0); if i % 3 != 0 { seen.append(order.next(unsent: 0)!.head.id!) } }
    while let x = order.next(unsent: 0) { seen.append(x.head.id!) }
    check(seen == (0..<1000).map { UInt64($0) } && order.controlBytes == 0, "outbox: order is kept")
}

// MARK: clock, door, back-off, names, addresses
do {
    var c = LinkClock()
    check(c.offset(steady: 0, wall: 0) == nil, "clock: unknown at first")
    // main is 5 s ahead of a wall clock that is 1000 ahead of the steady one; the way there is slower than back in some samples
    for (i, w) in [0.030, 0.002, 0.050, 0.004].enumerated() {
        let t0 = Double(i), t1 = t0 + w * 0.9 + 1005, t2 = t1 + 0.001, t3 = t0 + w + 0.001
        c.add(t0: t0, t1: t1, t2: t2, t3: t3)
    }
    let o = c.offset(steady: 10, wall: 1010)!
    check(abs(o - 5) < 0.001, "clock: the sample with the shortest way counts (\(String(format: "%.4f", o)))")
    check(abs(c.offset(steady: 10, wall: 1000)! - 15) < 0.001, "clock: setting this Mac's clock is followed at once")
    c.add(t0: 20, t1: 20.001 + 1105, t2: 20.001 + 1105, t3: 20.002)
    check(abs(c.offset(steady: 20, wall: 1020)! - 105) < 0.002, "clock: setting the main Mac's clock too")
    c.add(t0: .nan, t1: 1, t2: 1, t3: 1); check(c.offset(steady: 20, wall: 1020)!.isFinite, "clock: nonsense is left out")

    var d = LinkDoor(), n = 0
    for _ in 0..<50 where d.enter("a", now: 1) { n += 1 }
    check(n == LinkDoor.maxPerPeer, "door: \(n) unsigned connections from one address")
    for i in 0..<50 where d.enter("b\(i)", now: 100) { n += 1 }
    check(n <= LinkDoor.maxOpen && d.count == n, "door: \(n) in all")
    d.leave("a"); check(d.enter("a", now: 200), "door: one leaves, one comes in")
    var q = LinkDoor(), m = 0
    for _ in 0..<1000 where q.enter("x", now: 5) { q.leave("x"); m += 1 }
    check(m == Int(LinkDoor.perSecond), "door: \(m) a second")
    var b = LinkBackoff(); same((0..<6).map { _ in b.next() }, [0.5, 1, 2, 4, 5, 5], "back-off")

    same(LinkFileName.clean("../../etc/passwd"), "passwd", "name: no path")
    same(LinkFileName.clean("a\\..\\b.mov"), "b.mov", "name: no Windows path")
    same(LinkFileName.clean(".hidden"), "hidden", "name: not hidden")
    same(LinkFileName.clean("..") + LinkFileName.clean("") + LinkFileName.clean("/"), "filefilefile", "name: never empty")
    same(LinkFileName.clean("a\0b\n\u{202E}c:d.mov"), "abc-d.mov", "name: no control or direction characters")
    same(LinkFileName.clean("결승 골.mov"), "결승 골.mov", "name: Korean stays")
    let long = LinkFileName.clean(String(repeating: "가", count: 300) + ".mov")
    check(long.hasSuffix(".mov") && LinkFileName.part(LinkFileName.numbered(long, 999), sha: String(repeating: "a", count: 64)).utf8.count <= 255, "name: fits with its endings")
    same(LinkFileName.numbered("a.mov", 2) + LinkFileName.numbered("b", 3), "a 2.movb 3", "name: numbered")
    check(LinkAddress.parse("10.0.0.5")! == ("10.0.0.5", 8097) && LinkAddress.parse(" mac.local:18301 ")! == ("mac.local", 18301) && LinkAddress.parse("fe80::1%en0")! == ("fe80::1%en0", 8097)
          && LinkAddress.parse("[fe80::1]:99")! == ("fe80::1", 99), "address: kinds")
    check(["", "a b", "http://x", "x:0", "x:70000", ":80", "[]"].allSatisfy { LinkAddress.parse($0) == nil }, "address: what is none")
    var s = LinkSub(id: "", name: "", key: Data()); s.denied = ["mixer"]
    check(s.may("replay") && !s.may("mixer"), "rights: allowed unless forbidden")
}

// MARK: - Both sides over 127.0.0.1

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()).appendingPathComponent("files-\(getpid())")
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

final class Box<T>: @unchecked Sendable {
    private let l = NSLock(); private var x: T
    init(_ v: T) { x = v }
    var v: T { get { l.lock(); defer { l.unlock() }; return x } set { l.lock(); x = newValue; l.unlock() } }
    func change(_ f: (inout T) -> Void) { l.lock(); f(&x); l.unlock() }
}
func until(_ s: Double, _ f: () -> Bool) -> Bool {
    let end = MacLinkProto.now + s
    while MacLinkProto.now < end { if f() { return true }; usleep(5000) }
    return f()
}

final class Main {
    let q = DispatchQueue(label: "main link"), h: LinkHost, snap = Box(LinkHost.Snapshot()), commands = Box([(String, Data)]())
    init(_ port: UInt16, subs: [LinkSub] = []) {
        h = LinkHost(mainMe, subs: subs, queue: q)
        h.onChange = { [snap] in snap.v = $0 }
        h.onCommand = { [commands] c in
            commands.change { $0.append((c.name, c.body)) }
            c.ran()
            switch c.name { case "bad": c.reply(nil, "no such clip"); case "never": break; default: c.reply(c.body, nil) }
        }
        q.sync { h.start(port: port, advertise: false, loopback: true) }
    }
    func on(_ f: @escaping (LinkHost) -> Void) { q.sync { f(h) } }
    func stop() { q.sync { h.stop() } }
}
final class Sub {
    let q = DispatchQueue(label: "sub link"), c: LinkClient, snap = Box(LinkClient.Snapshot()), got = Box([(String, Data, Bool)]()), clock = Box(LinkClock())
    init(_ me: LinkIdentity, _ main: LinkMain? = nil) {
        c = LinkClient(me, main: main, queue: q)
        c.onChange = { [snap] in snap.v = $0 }
        c.onUpdate = { [got] t, d, f in got.change { $0.append((t, d, f)) } }
        c.onClock = { [clock] in clock.v = $0 }
        q.sync { c.start(browse: false) }
    }
    func on(_ f: @escaping (LinkClient) -> Void) { q.sync { f(c) } }
    func stop() { q.sync { c.stop() } }
    func last(_ tool: String, fast: Bool) -> Data? { got.v.last { $0.0 == tool && $0.2 == fast }?.1 }
}
func me(_ n: String) -> LinkIdentity { LinkIdentity(id: UUID().uuidString, name: n, app: "3.0.8") }

do {
    // the wanted port is taken
    let block = try! NWListener(using: .tcp, on: 18301)
    block.newConnectionHandler = { $0.cancel() }
    let ready = Box(false)
    block.stateUpdateHandler = { if case .ready = $0 { ready.v = true } }
    block.start(queue: .global())
    _ = until(2) { ready.v }
    let m = Main(18301)
    check(until(3) { m.snap.v.port != nil } && m.snap.v.port != 18301, "loop-back: port taken, a free one instead (\(m.snap.v.port ?? 0))")
    m.stop(); block.cancel()
}

let m = Main(18300)
check(until(3) { m.snap.v.port == 18300 }, "loop-back: listens on the wanted port")
let s = Sub(subMe)
s.on { $0.pair(.typed("127.0.0.1:18300"), pin: "111111") }
check(until(3) { s.snap.v.refusal == .noPin }, "loop-back: no PIN shown")
m.on { $0.showPin("482913") }
s.on { $0.pair(.typed("127.0.0.1:18300"), pin: "482914") }
check(until(3) { s.snap.v.refusal == .pin && !s.snap.v.pairing }, "loop-back: wrong PIN")
check(until(3) { m.snap.v.pin.pin != nil && m.snap.v.pin.pin != "482913" }, "loop-back: the main Mac shows a new PIN")
s.on { $0.pair(.typed("127.0.0.1:18300"), pin: "482914") }
check(s.snap.v.refusal == .usedPin, "loop-back: the sub Mac does not try the same PIN again")
let pin = m.snap.v.pin.pin!
s.on { $0.pair(.typed("127.0.0.1:18300"), pin: pin) }
check(until(3) { s.snap.v.up && m.snap.v.online[subMe.id] != nil }, "loop-back: paired and connected")
check(s.snap.v.main?.key == m.snap.v.subs.first?.key && m.snap.v.pin.pin == nil, "loop-back: same key on both sides, PIN gone")

// tools
m.on { $0.publish("replay", state: Data("early".utf8)) }
s.on { $0.use(["replay"]) }
check(until(2) { m.snap.v.wanted == ["replay"] }, "tools: the main Mac knows what is operated")
m.on { h in for _ in 0..<5 { h.publish("replay", state: Data("A".utf8)); h.publish("mixer", state: Data("secret".utf8)) } }
usleep(200_000)
check(s.got.v.count == 1 && s.last("replay", fast: false) == Data("A".utf8), "tools: sent once when it does not change, and only what is operated")
let reply = Box<[String]>([])
func say(_ x: Sub, _ tool: String, _ name: String, _ d: Data = Data("{}".utf8)) {
    x.on { $0.command(tool, name, d) { d, e, w in reply.change { $0.append(w.map { "why:\($0.rawValue)" } ?? e ?? String(decoding: d ?? Data(), as: UTF8.self)) } } }
}
say(s, "replay", "play", Data("[1]".utf8)); say(s, "replay", "bad"); say(s, "mixer", "mute")
check(until(2) { reply.v.count == 3 } && Set(reply.v) == ["[1]", "no such clip", "why:left"], "commands: answer, error, not allowed \(reply.v)")
reply.v = []
for i in 0..<200 { say(s, "replay", "n", Data("\(i)".utf8)) }
check(until(3) { reply.v.count == 200 } && reply.v == (0..<200).map { "\($0)" }, "commands: 200 in order")
m.on { $0.allow(subMe.id, "replay", false) }
check(until(2) { s.snap.v.denied == ["replay"] && m.snap.v.wanted.isEmpty }, "rights: forbidden, both know")
reply.v = []; say(s, "replay", "play")
check(until(2) { reply.v == ["why:left"] }, "rights: the command is refused")
m.on { $0.allow(subMe.id, "replay", true); $0.publish("replay", state: Data("A".utf8)) }
let n0 = s.got.v.count
check(until(2) { m.snap.v.wanted == ["replay"] }, "rights: allowed again")
m.on { $0.publish("replay", state: Data("A".utf8)) }
check(until(2) { s.got.v.count > n0 - 1 && s.last("replay", fast: false) == Data("A".utf8) }, "rights: the whole state comes again")
// a state that can't be sent: the sub Mac hears it, and gets everything again when it fits
m.on { $0.publish("replay", state: Data(count: LinkMessage.maxBody + 1)) }
check(until(2) { s.snap.v.large == ["replay"] && s.snap.v.up }, "too large: the sub Mac is told, the link stays")
let nLarge = s.got.v.count
m.on { $0.withhold("replay"); $0.publish("replay", state: Data("A".utf8)) }
check(until(2) { s.snap.v.large.isEmpty && s.got.v.count > nLarge && s.last("replay", fast: false) == Data("A".utf8) }, "too large: over, the same state comes once more")
check(until(3) { s.clock.v.way != nil }, "clock: measured")
let off = s.clock.v.offset(steady: MacLinkProto.now, wall: Date().timeIntervalSince1970) ?? 9
check(abs(off) < 0.002, "clock: same Mac, \(String(format: "%.3f", off * 1000)) ms apart")

// reconnecting
reply.v = []; say(s, "replay", "never")
usleep(100_000)
let n1 = s.got.v.count
s.on { $0.cutForTest() }
check(!s.snap.v.up && reply.v == ["why:lost"], "cut: known at once, the waiting command gets an error")
say(s, "replay", "play"); check(reply.v.last == "why:lost", "cut: a command is refused, not kept")
check(until(5) { s.snap.v.up }, "cut: connects again by itself")
check(until(2) { m.snap.v.wanted == ["replay"] }, "cut: the tools are still chosen")
m.on { $0.publish("replay", state: Data("A".utf8)) }
check(until(2) { s.got.v.count > n1 && s.last("replay", fast: false) == Data("A".utf8) }, "cut: the whole state comes again, though it did not change")
check(!m.commands.v.contains { $0.0 == "play" && $0.1 == Data("late".utf8) }, "cut: nothing arrives late")
let saved = m.snap.v.subs
m.stop()
check(until(3) { !s.snap.v.up && s.snap.v.refusal == .off }, "main Mac turned off: the sub Mac is told")
usleep(1_500_000)
let m2 = Main(18300, subs: saved)
check(until(8) { s.snap.v.up }, "main Mac back: connects again")

// a stalled reader beside a good one
m2.on { $0.showPin("222333") }
let id2 = me("Second"), s2 = Sub(id2)
s2.on { $0.pair(.typed("127.0.0.1:18300"), pin: "222333") }
check(until(3) { s2.snap.v.up }, "a second sub Mac")
s.on { $0.use(["replay", "mixer"]) }; s2.on { $0.use(["replay", "mixer"]) }
check(until(2) { m2.snap.v.online.values.filter { $0.tools.count == 2 }.count == 2 }, "both operate two tools")
s2.on { $0.stallForTest() }
var worst = 0.0, most = 0, dropped = 0, closed = 0.0
let t0 = MacLinkProto.now
var k = 0
while MacLinkProto.now - t0 < 8 {
    k += 1
    let a = MacLinkProto.now
    let big = Data(repeating: UInt8(k & 255), count: 400_000), small = Data("\(k)".utf8)
    m2.on { h in
        h.publish("replay", state: big); h.publish("mixer", fast: small)
        if let l = h.load(id2.id) { most = max(most, l.unsent); dropped = l.dropped } else if closed == 0 { closed = MacLinkProto.now - t0 }
    }
    worst = max(worst, MacLinkProto.now - a)
    if closed > 0 && MacLinkProto.now - t0 > closed + 0.5 { break }
    usleep(50_000)
}
check(closed > 0 && closed < 7, "stalled reader: closed after \(String(format: "%.1f", closed)) s")
check(most < 4 << 20 && dropped > 0, "stalled reader: at most \(most / 1024) KB waited, \(dropped) fast values dropped")
check(worst < 0.1, "stalled reader: the main Mac's link never took longer than \(String(format: "%.1f", worst * 1000)) ms")
check(until(2) { s.last("mixer", fast: true) == Data("\(k)".utf8) } && s.snap.v.up, "stalled reader: the other sub Mac got everything newest")
// it reads again after that: a new connection
check(until(8) { s2.snap.v.up }, "stalled reader: comes back with a new connection")

// a large state
let huge = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
m2.on { $0.publish("replay", state: huge) }
check(until(5) { s.last("replay", fast: false) == huge }, "a 6 MB state arrives")
m2.on { $0.publish("replay", state: Data(count: 9 << 20)) }
usleep(300_000)
check(s.snap.v.up, "a state over the limit is not sent and closes nothing")

// strangers
var strangers: [NWConnection] = []
for _ in 0..<40 {
    let c = NWConnection(host: "127.0.0.1", port: 18300, using: .tcp)
    c.start(queue: .global()); c.send(content: Data([0, 0, 0, 5]), completion: .idempotent)
    strangers.append(c)
}
usleep(500_000)
m2.on { $0.publish("mixer", fast: Data("still".utf8)) }
check(until(2) { s.last("mixer", fast: true) == Data("still".utf8) }, "40 strangers: those who are signed in don't notice")
strangers.forEach { $0.cancel() }
let junk = NWConnection(host: "127.0.0.1", port: 18300, using: .tcp), junkGone = Box(false)
usleep(1_200_000)
junk.start(queue: .global()); junk.send(content: Data([0x7F, 0xFF, 0xFF, 0xFF]) + Data(count: 100), completion: .idempotent)
func drain() { junk.receive(minimumIncompleteLength: 1, maximumLength: 9999) { _, _, end, e in if end || e != nil { junkGone.v = true } else { drain() } } }
drain()
check(until(3) { junkGone.v }, "a stranger who announces 2 GB is closed")

// clones
let twin = Sub(subMe, s.snap.v.main)
check(until(3) { twin.snap.v.up && s.snap.v.refusal == .replaced && !s.snap.v.up }, "the same Mac a second time: the first is told and stays away")
usleep(1_500_000); check(twin.snap.v.up && !s.snap.v.up, "… and they don't take turns")
twin.stop(); s.stop()

// MARK: files
let sF = Sub(subMe, s.snap.v.main)
check(until(5) { sF.snap.v.up }, "files: connected")
let inbox = out.appendingPathComponent("in"); try! FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
let received = Box<[URL]>([]), offers = Box<[String]>([])
m2.on { h in
    h.files.reserve = 0
    h.files.onOffer = { kind, name, _, _, answer in offers.change { $0.append(name) }; answer(kind == "clip" ? inbox : nil) }
    h.files.onReceived = { _, u, _ in received.change { $0.append(u) } }
}
func file(_ name: String, _ n: Int, seed: UInt64) -> URL {
    var d = Data(count: n), x = seed
    d.withUnsafeMutableBytes { b in for i in 0..<n / 8 { x = x &* 6364136223846793005 &+ 1442695040888963407; b.storeBytes(of: x, toByteOffset: i * 8, as: UInt64.self) } }
    let u = out.appendingPathComponent(name); try! d.write(to: u); return u
}
func send(_ x: Sub, _ u: URL, _ name: String? = nil, kind: String = "clip", mbit: Double = 4000) -> (LinkFileSender, Box<LinkFileState>) {
    let b = Box(LinkFileState()), snd = LinkFileSender(u, name: name, kind: kind, peer: mainMe.id, megabits: mbit, queue: x.q)
    snd.onState = { b.v = $0 }
    x.on { $0.files.send(snd) }
    return (snd, b)
}
func equal(_ a: URL, _ b: URL?) -> Bool { b.map { (try? Data(contentsOf: a)) == (try? Data(contentsOf: $0)) } ?? false }
func parts() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []).filter { $0.hasSuffix(".part") } }

let small = file("small.mov", 3_000_000, seed: 1)
let (_, a1) = send(sF, small, "../../evil.mov")
check(until(8) { a1.v.step == .done } && received.v.last?.lastPathComponent == "evil.mov" && received.v.last?.deletingLastPathComponent().path == inbox.path && equal(small, received.v.last), "file: arrives, inside the folder")
let (_, a2) = send(sF, small, "evil.mov")
check(until(8) { a2.v.step == .done } && !FileManager.default.fileExists(atPath: inbox.appendingPathComponent("evil 2.mov").path), "file: the same file again is not stored twice")
let other = file("other.mov", 3_000_000, seed: 2)
let (_, a3) = send(sF, other, "evil.mov")
check(until(8) { a3.v.step == .done } && equal(other, inbox.appendingPathComponent("evil 2.mov")) && equal(small, inbox.appendingPathComponent("evil.mov")), "file: another one of the same name gets a number")
let (_, a4) = send(sF, small, kind: "virus")
check(until(8) { a4.v.step == .failed(.refused) }, "file: a kind nobody asked for is refused")
let (_, a5) = send(sF, out.appendingPathComponent("none.mov"))
check(until(8) { a5.v.step == .failed(.gone) }, "file: a missing file")
let (_, a5b) = send(sF, file("empty.mov", 0, seed: 1))
check(until(8) { a5b.v.step == .done }, "file: an empty one")

let large = file("large.mov", 40_000_000, seed: 3)
let started = MacLinkProto.now
let (_, a6) = send(sF, large, mbit: 100)
check(until(10) { a6.v.sent > 10_000_000 }, "file: on its way")
let ping0 = s.got.v.count
_ = ping0
sF.on { $0.cutForTest() }
m2.on { h in h.stop() }
check(until(4) { a6.v.step == .waiting || a6.v.step == .failed(.removed) }, "file: the connection is gone")
let keep = parts().first.flatMap { try? FileManager.default.attributesOfItem(atPath: inbox.appendingPathComponent($0).path)[.size] as? Int } ?? 0
check(keep >= 5_000_000, "file: \(keep / 1_000_000) MB are kept as .part")
let m3 = Main(18300, subs: m2.snap.v.subs), first = Box<Int64>(-1)
m3.on { h in
    h.files.reserve = 0
    h.files.onOffer = { _, _, _, _, answer in answer(inbox) }
    h.files.onReceived = { _, u, _ in received.change { $0.append(u) } }
}
let watch = until(12) { if first.v < 0, a6.v.step == .sending { first.v = a6.v.sent }; return a6.v.step == .done }
check(watch && equal(large, received.v.last) && parts().isEmpty, "file: goes on after the main Mac came back, the hash fits")
check(first.v >= Int64(keep) - 1_500_000 && first.v > 0, "file: went on at \(first.v / 1_000_000) MB, not from the start")
let took = MacLinkProto.now - started
check(took > 40_000_000 * 8 / 100_000_000 * 0.7, "file: 100 Mbit/s limit kept (\(String(format: "%.1f", took)) s)")

// a damaged .part
let four = file("four.mov", 4_000_000, seed: 4)
let sha4 = LinkDisk.text({ var h = SHA256(); h.update(data: try! Data(contentsOf: four)); return h }())
try! Data(repeating: 9, count: 1_000_000).write(to: inbox.appendingPathComponent(LinkFileName.part("four.mov", sha: sha4)))
let (_, a7) = send(sF, four)
check(until(8) { a7.v.step == .failed(.hash) } && parts().isEmpty && !FileManager.default.fileExists(atPath: inbox.appendingPathComponent("four.mov").path), "file: damaged part: refused and removed, never renamed")
let (_, a8) = send(sF, four)
check(until(8) { a8.v.step == .done } && equal(four, inbox.appendingPathComponent("four.mov")), "file: the next try is whole")
// a link in the way must not be followed
let target = out.appendingPathComponent("victim"); try! Data("keep".utf8).write(to: target)
let five = file("five.mov", 1_000_000, seed: 5), sha5 = LinkDisk.text({ var h = SHA256(); h.update(data: try! Data(contentsOf: five)); return h }())
try! FileManager.default.createSymbolicLink(at: inbox.appendingPathComponent(LinkFileName.part("five.mov", sha: sha5)), withDestinationURL: target)
let (_, a9) = send(sF, five)
check(until(8) { a9.v.step == .failed(.disk) } && (try? Data(contentsOf: target)) == Data("keep".utf8), "file: a symbolic link is not written through")
try? FileManager.default.removeItem(at: inbox.appendingPathComponent(LinkFileName.part("five.mov", sha: sha5)))
// cancel
let (c1, b1) = send(sF, file("cancel.mov", 20_000_000, seed: 6), mbit: 50)
_ = until(5) { b1.v.sent > 2_000_000 }
let load0 = s.got.v.count; _ = load0
sF.on { $0.files.cancel(c1.id) }
check(b1.v.step == .cancelled && until(3) { parts().isEmpty }, "file: cancelled, nothing is left over")
// no room
m3.on { $0.files.reserve = 1 << 60 }
let (_, b2) = send(sF, file("room.mov", 1_000_000, seed: 7))
check(until(8) { b2.v.step == .failed(.space) }, "file: no room on the disk")
// from the main Mac to the sub Mac
let box2 = out.appendingPathComponent("sub"); try! FileManager.default.createDirectory(at: box2, withIntermediateDirectories: true)
sF.on { c in c.files.reserve = 0; c.files.onOffer = { _, _, _, _, answer in answer(box2) } }
let back = Box(LinkFileState()), snd = LinkFileSender(small, name: nil, kind: "clip", peer: subMe.id, megabits: 4000, queue: m3.q)
snd.onState = { back.v = $0 }
m3.on { $0.files.send(snd) }
check(until(8) { back.v.step == .done } && equal(small, box2.appendingPathComponent("small.mov")), "file: from the main Mac to the sub Mac")

// removing
m3.on { $0.remove(subMe.id) }
check(until(3) { sF.snap.v.refusal == .removed && !sF.snap.v.up } && sF.snap.v.main != nil, "removed: the sub Mac is told and stays a sub Mac")
sF.stop()
let sG = Sub(subMe, sF.snap.v.main)
check(until(3) { sG.snap.v.refusal == .unknown && !sG.snap.v.up }, "removed: the old key is worth nothing")
m3.on { $0.showPin("909090") }
sG.on { $0.pair(.typed("127.0.0.1:18300"), pin: "909090") }
check(until(3) { sG.snap.v.up }, "removed: paired again with a new PIN")
sG.on { $0.unpair() }
check(until(3) { !m3.snap.v.subs.contains { $0.id == subMe.id } } && sG.snap.v.main == nil, "unpaired by the sub Mac: the main Mac forgets it")
sG.stop(); s2.stop(); m3.stop()

try? FileManager.default.removeItem(at: out)
print(failed == 0 ? "maclink: all \(passed) checks passed" : "maclink: \(failed) of \(passed + failed) FAILED")
exit(failed == 0 ? 0 : 1)
