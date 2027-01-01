import Foundation

// Mac link, Audio Mixer: see run.sh.
extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)).flatMap { $0 } ?? fallback }
}
var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL \(what)") } }
let enc = JSONEncoder(), dec = JSONDecoder()
let A = UUID(), B = UUID(), ta = "in:" + A.uuidString

func strip(_ vol: Double = 0.8, _ name: String = "Mic") -> MixFlat {
    var f: [String: MixVal] = ["name": .s(name), "vol": .n(vol), "mute": .b(false), "afv": .b(true), "solo": .b(false), "gain": .n(0), "bal": .n(0),
                               "ch1": .n(1), "ch2": .n(1), "hid": .b(false), "fx.mode": .n(0), "fx.delay": .n(0), "fx.vis": .b(true), "fx.dt": .b(false),
                               "fx.dd": .b(false), "fx.nrOn": .b(false), "fx.nr": .n(12), "fx.gateOn": .b(false), "fx.gate": .n(-50), "fx.eqOn": .b(false),
                               "fx.eq": .eq(ParametricEQ()), "fx.compOn": .b(false), "fx.comp": .n(-18), "fx.ratio": .n(4), "fx.au": .au([])]
    for l in MixerRules.letters { f["on." + l] = .b(l == "M"); f["bm." + l] = .b(false); if l != "M" { f["lvl." + l] = .n(1); f["post." + l] = .b(true) } }
    return MixFlat(f)
}

// 1. state round trip, exact floats
do {
    var s = MixerState()
    s.gen = 3; s.pgm = A; s.over = [B]; s.buses = [1, 3]; s.muteOnly = true; s.ack = ["x": 7]; s.fps = 59.94
    var f = strip(Double(Float(0.1234567)), "진행자 \"1\"")
    var eq = ParametricEQ(); eq.band2.freq = 1234.5; eq.hpOn = true; eq.lpSlope = 24
    f["fx.eq"] = .eq(eq); f["fx.au"] = .au([MixAU(id: B, c: "aufx:lmtr:appl", n: "Limiter", m: "Apple", by: true)])
    s.rows = [.init(id: A, kind: "camera", audio: true)]
    s.t = [ta: f, "desk": MixFlat(["hp": .n(1), "mon": .b(false), "route.8.dev": .s("")])]
    let r = try! dec.decode(MixerState.self, from: try! enc.encode(s))
    check(r.t == s.t && r.rows == s.rows && r.pgm == A && r.over == [B] && r.ack == s.ack && r.fps == 59.94, "round trip")
    for (k, v) in f.v { check(MixerRules.clean(ta, k, v) == v, "own value accepted: \(k)") }
    check(Set(f.v.keys) == Set(r.t[ta]!.v.keys), "all keys")
    var bad = f; bad["vol"] = .n(.nan); bad["gain"] = .n(.infinity)
    check((try? enc.encode(bad)) != nil, "a NaN in the engine does not stop the state")
}

// 2. hostile values
do {
    func no(_ t: String, _ k: String, _ v: MixVal) { check(MixerRules.clean(t, k, v) == nil, "refused \(t) \(k)") }
    func isv(_ t: String, _ k: String, _ v: MixVal, _ w: MixVal) { check(MixerRules.clean(t, k, v) == w, "range \(t) \(k)") }
    for x in [Double.nan, .infinity, -.infinity] { for k in ["vol", "gain", "bal", "fx.delay", "fx.mode", "lvl.A", "fx.ratio"] { no(ta, k, .n(x)) }; no("desk", "hp", .n(x)); no("bus:0", "vol", .n(x)) }
    isv(ta, "vol", .n(1e300), .n(1)); isv(ta, "vol", .n(-5), .n(0)); isv(ta, "gain", .n(900), .n(24)); isv(ta, "bal", .n(-9), .n(-1))
    isv(ta, "fx.delay", .n(1e18), .n(6000)); isv(ta, "fx.delay", .n(-1e18), .n(-1000)); isv(ta, "fx.mode", .n(77), .n(3)); isv(ta, "fx.ratio", .n(0), .n(1))
    isv("desk", "route.2.ch", .n(3), .n(2)); isv("desk", "duck.rel", .n(0), .n(100)); isv(ta, "fx.gate", .n(-90), .n(-90))
    no(ta, "vol", .b(true)); no(ta, "mute", .n(1)); no(ta, "name", .n(1)); no(ta, "nope", .n(1)); no(ta, "on.Z", .b(true)); no(ta, "lvl.M", .n(1)); no(ta, "on.", .b(true))
    no("in:hello", "vol", .n(1)); no("bus:8", "vol", .n(1)); no("bus:-1", "vol", .n(1)); no("bus:x", "vol", .n(1)); no("", "vol", .n(1)); no("file:/etc", "vol", .n(1))
    no("bus:1", "color", .s("red")); no("bus:1", "color", .s("#12345G")); isv("bus:1", "color", .s("#12AB5f"), .s("#12AB5f")); isv("bus:1", "color", .s(""), .s(""))
    no("desk", "route.9.on", .b(true)); no("desk", "route.-1.on", .b(true)); no("desk", "route.01.on", .b(true)); no("desk", "route.1", .b(true)); no("desk", "route.1.dev", .s(String(repeating: "x", count: 501)))
    no("out:" + A.uuidString, "bus", .s("Z")); no("out:" + A.uuidString, "minus", .s("x")); no("out:" + A.uuidString, "running", .b(false))
    if case .s(let s)? = MixerRules.clean(ta, "name", .s(String(repeating: "가", count: 1_000_000))) { check(s.count == 200, "long name \(s.count)") } else { check(false, "long name") }
    isv(ta, "name", .s("a\nb\u{0}c\u{7f}"), .s("abc"))
    let au = MixAU(id: A, c: "x", n: "y")
    no(ta, "fx.au", .au([au, au])); no(ta, "fx.au", .au((0..<9).map { _ in MixAU(id: UUID(), c: "x", n: "y") }))
    var e = ParametricEQ(); e.band1.freq = .nan; e.band2.gain = 1e30; e.band3.q = -4; e.hpFreq = .infinity; e.lpFreq = -3; e.hpSlope = 9999; e.lpSlope = -1
    if case .eq(let c)? = MixerRules.clean(ta, "fx.eq", .eq(e)) {
        check(c.band1.freq == 1000 && c.band2.gain == 18 && c.band3.q == 0.1 && c.hpFreq == 80 && c.lpFreq == 20 && c.hpSlope == 24 && c.lpSlope == 12, "EQ range")
    } else { check(false, "EQ") }
    // broken JSON is refused as a whole, never half read
    for j in ["", "{}", "[]", "null", "{\"who\":\"a\",\"seq\":1,\"t\":\"desk\"}", "{\"who\":\"a\",\"seq\":1,\"t\":\"bus:0\",\"v\":{\"n\":{\"vol\":\"1\"}}}",
              "{\"who\":\"a\",\"seq\":1,\"t\":\"bus:0\",\"v\":{\"n\":{\"vol\":NaN}}}", "{\"who\":\"a\",\"seq\":1e99,\"t\":\"bus:0\",\"v\":{}}"] {
        check((try? dec.decode(MixSet.self, from: Data(j.utf8))) == nil, "broken: \(j)")
    }
    if let big = try? dec.decode(MixSet.self, from: Data("{\"who\":\"a\",\"seq\":1,\"t\":\"bus:0\",\"v\":{\"n\":{\"vol\":1e999}}}".utf8)) { check(big.v["vol"].flatMap { MixerRules.clean("bus:0", "vol", $0) } == nil, "1e999") } else { check(true, "1e999") }
    var a = MixerAcks()
    for i in 0..<100 { a.saw("m\(i)", 5) }
    a.saw(String(repeating: "x", count: 41), 1); a.saw("m99", 3); a.saw("m99", -9)
    check(a.last.count == 8 && a.last["m99"] == 5, "acks stay small, never go back")
}

/// A main Mac for the loop: commands and states go through JSON, each `delay` seconds late.
struct Main {
    var t: [String: MixFlat]
    var acks = MixerAcks()
    var inbox: [(Double, Data)] = [], outbox: [(Double, Data)] = []
    var lastState = Data(), nextState = 0.0
    var commands: [(Double, MixSet)] = []
    let delay: Double
    mutating func step(_ now: Double) {
        while let f = inbox.first, f.0 <= now {
            inbox.removeFirst()
            let c = try! dec.decode(MixSet.self, from: f.1)
            commands.append((now, c))
            for (k, v) in c.v.v { if let ok = MixerRules.clean(c.t, k, v) { t[c.t]?[k] = ok } }
            acks.saw(c.who, c.seq)
        }
        if now >= nextState {
            nextState = now + 0.1
            var s = MixerState(); s.t = t; s.ack = acks.last
            let e = JSONEncoder(); e.outputFormatting = .sortedKeys
            let d = try! e.encode(s)
            if d != lastState { lastState = d; outbox.append((now + delay, d)) }
        }
    }
}
struct Sub {
    var sync = MixerSync(who: "me")
    var model: [String: MixFlat] = [:]
    mutating func set(_ t: String, _ k: String, _ v: MixVal) { model[t]![k] = v; sync.edited(t, model[t]!) }
    mutating func step(_ now: Double, _ m: inout Main, pressed: Bool) {
        while let f = m.outbox.first, f.0 <= now {
            m.outbox.removeFirst()
            let s = try! dec.decode(MixerState.self, from: f.1)
            for (t, v) in sync.incoming(s.t, ack: s.ack["me"] ?? 0, pressed: pressed, at: now) { model[t] = v }
        }
        for c in sync.due(now) { m.inbox.append((now + m.delay, try! enc.encode(c))) }
        for (t, v) in sync.settle(pressed: pressed, at: now) { model[t] = v }
    }
}
func vol(_ f: MixFlat?) -> Double { if case .n(let x)? = f?["vol"] { return x } else { return -1 } }

// 3. a dragged fader with 60 ms each way: never pulled back, ≤ 30/s, the last value arrives, both Macs agree at the end
for delay in [0.002, 0.06, 0.25] {
    var m = Main(t: [ta: strip(), "in:" + B.uuidString: strip()], delay: delay), s = Sub()
    var now = 0.0
    while now < 1 { m.step(now); s.step(now, &m, pressed: false); now += 0.004 }
    check(s.model == m.t, "first state")
    var last = 0.0, jumps = 0
    let t0 = now
    while now < t0 + 1.5 {                              // 125 changes a second, the last one right before the button goes up
        last = 0.2 + 0.7 * abs(sin(now * 5))
        s.set(ta, "vol", .n(last))
        m.step(now); s.step(now, &m, pressed: true)
        if vol(s.model[ta]) != last { jumps += 1 }
        now += 0.008
    }
    let t1 = now
    while now < t1 + 1.5 { m.step(now); s.step(now, &m, pressed: false); if vol(s.model[ta]) != last { jumps += 1 }; now += 0.004 }
    let n = m.commands.count
    check(jumps == 0, "delay \(delay): pulled back \(jumps)×")
    check(vol(m.t[ta]) == last && s.model == m.t, "delay \(delay): last value \(vol(m.t[ta])) = \(last)")
    check(n <= 47 && n >= 35, "delay \(delay): \(n) commands in 1.5 s")
    for w in stride(from: t0, to: t1 + 1, by: 0.05) { let c = m.commands.filter { $0.0 >= w && $0.0 < w + 1 }.count; check(c <= 31, "delay \(delay): \(c) in one second") }
    check(!s.sync.busy, "nothing left waiting")
    check(m.commands.allSatisfy { $0.1.v.v.count == 1 }, "only the moved value travels")
}

// 4. two people: another control is not touched; the same control: whoever was last wins; held while the button is down
do {
    var m = Main(t: [ta: strip()], delay: 0.03), s = Sub(), now = 0.0
    func run(_ d: Double, pressed: Bool) { let e = now + d; while now < e { m.step(now); s.step(now, &m, pressed: pressed); now += 0.005 } }
    run(0.5, pressed: false)
    s.set(ta, "vol", .n(0.3)); run(0.01, pressed: true)
    m.t[ta]!["mute"] = .b(true)
    run(0.4, pressed: true)
    check(m.t[ta]!["mute"] == .b(true) && s.model[ta]!["mute"] == .b(true) && vol(m.t[ta]) == 0.3, "another control goes on")
    m.t[ta]!["vol"] = .n(0.9)                            // moved on the main Mac while the mouse still holds it here
    run(0.4, pressed: true)
    check(vol(s.model[ta]) == 0.3, "held: not pulled away")
    run(0.4, pressed: false)
    check(vol(s.model[ta]) == 0.9 && vol(m.t[ta]) == 0.9, "let go: the main Mac's later value")
    m.t[ta]!["vol"] = .n(0.5); run(0.3, pressed: false)
    s.set(ta, "vol", .n(0.6)); run(0.5, pressed: false)
    check(vol(m.t[ta]) == 0.6 && vol(s.model[ta]) == 0.6, "sub last: sub wins")
    s.set(ta, "gain", .n(99)); run(0.5, pressed: false)
    check(s.model[ta]!["gain"] == .n(24), "the main Mac's corrected value is shown")
}

// 5. connection lost: nothing is queued, the main Mac's last value is shown; a lost command is given up; a removed input
do {
    var m = Main(t: [ta: strip()], delay: 0.01), s = Sub(), now = 0.0
    while now < 0.5 { m.step(now); s.step(now, &m, pressed: false); now += 0.005 }
    s.set(ta, "vol", .n(0.1))
    for (t, v) in s.sync.dropped(at: now) { s.model[t] = v }
    check(vol(s.model[ta]) == 0.8 && s.sync.due(now + 1).isEmpty && !s.sync.busy, "dropped")
    s.set(ta, "vol", .n(0.2))
    check(s.sync.due(now + 2).count == 1, "sent")        // and lost on the way
    _ = s.sync.settle(pressed: false, at: now + 3.9)
    check(vol(s.sync.shown[ta]) == 0.2, "waits for the answer")
    let back = s.sync.settle(pressed: false, at: now + 4.1)
    check(vol(back[ta]) == 0.8 && !s.sync.busy, "given up after 2 s")
    s.set(ta, "vol", .n(0.3))
    _ = s.sync.incoming([:], ack: 0, pressed: false, at: now + 5)
    check(s.sync.due(now + 6).isEmpty && s.sync.shown.isEmpty, "gone input: no command")
}

// 6. meters
do {
    check(MeterBytes.pack(0) == 0 && MeterBytes.pack(.nan) == 0 && MeterBytes.pack(-1) == 0 && MeterBytes.pack(4) == 255 && MeterBytes.pack(.infinity) == 0, "meter limits")
    var worst = 0.0
    for db in stride(from: -59.0, through: 0, by: 0.1) { let l = Float(pow(10, db / 20)); worst = max(worst, abs(20 * log10(Double(MeterBytes.level(Double(MeterBytes.pack(l))))) - db)) }
    check(worst < 0.13, "meter step \(worst) dB")
    var g = MeterGlide()
    g.set([0, 0], at: 0); g.set([200, 100], at: 0.05)
    check(g.value(0, at: 0.05) == 0 && abs(g.value(0, at: 0.075) - 100) < 1e-6 && g.value(1, at: 9) == 100 && g.value(7, at: 0) == 0, "glide")
    g.set([0, 0], at: 0.075)
    check(abs(g.value(0, at: 0.075) - 100) < 1e-6, "no step at a new value")
    g.set([5], at: 1); check(g.value(0, at: 1) == 5, "another input list")
    let f = MixerFast(g: 1, m: Data([1, 2, 3]), s: nil)
    check(try! dec.decode(MixerFast.self, from: enc.encode(f)) == f, "fast round trip")
}

// 7. cost with 40 inputs
do {
    var s = MixerState()
    for _ in 0..<40 { let id = UUID(); s.rows.append(.init(id: id, kind: "camera", audio: true)); s.t["in:" + id.uuidString] = strip() }
    let d = try! enc.encode(s)
    var y = MixerSync(who: "me")
    func ms(_ f: () -> Void) -> Double { let a = DispatchTime.now().uptimeNanoseconds; for _ in 0..<50 { f() }; return Double(DispatchTime.now().uptimeNanoseconds - a) / 50e6 }
    let a = ms { _ = try! dec.decode(MixerState.self, from: d) }, b = ms { _ = y.incoming(s.t, ack: 0, pressed: false, at: 0) }
    print(String(format: "40 inputs: state %d KB, decode %.2f ms, compare %.2f ms", d.count / 1024, a, b))
}
print(failed == 0 ? "mixerlink: all \(passed) checks passed" : "mixerlink: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
