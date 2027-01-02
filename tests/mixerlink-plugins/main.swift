import AVFoundation
import AudioToolbox
import Foundation

func L(_ s: String) -> String { s }
extension KeyedDecodingContainer {      // from InputModel.swift
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
}
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL \(what)") } }
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func until(_ s: Double = 5, _ f: () -> Bool) { let e = Date().addingTimeInterval(s); while !f() && Date() < e { spin(0.005) } }

final class Unit: AURemoteUnit {
    var run = UUID().uuidString
    let au: AUAudioUnit?
    let tree: AUParameterTree?
    let calls = DispatchQueue(label: "calls")
    var dead = false, stateDirty = false
    init(_ au: AUAudioUnit) { self.au = au; tree = au.parameterTree }
    init(_ t: AUParameterTree?) { au = nil; tree = t }
}
func apple(_ sub: String) -> Unit? {
    var out: AUAudioUnit?, done = false
    AUAudioUnit.instantiate(with: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: sub.utf8.reduce(0) { $0 << 8 | OSType($1) },
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), options: .loadOutOfProcess) { a, _ in DispatchQueue.main.async { out = a; done = true } }
    until(15) { done }
    return out.map(Unit.init)
}

@MainActor func test() {
    var units: [UUID: Unit] = [:], trouble: [UUID: String] = [:], closed: [UUID] = []
    let host = AUParamHost(unit: { units[$0] }, trouble: { trouble[$0] }, closed: { closed.append($0) })
    /// As over the link: only bytes and a text come back. One answer each.
    func raw(_ name: String, _ json: Data) -> (Data?, String?) {
        var r: (Data?, String?)?, n = 0
        host.command(name, json) { r = ($0, $1); n += 1 }
        until { n > 0 }
        check(n == 1, "\(name): \(n) answers")
        return r ?? (nil, "no answer")
    }
    func ask(_ name: String, _ q: AUParamAsk) -> (Data?, String?) { raw(name, try! JSONEncoder().encode(q)) }
    func list(_ id: UUID) -> AUParamList? { ask("au.list", AUParamAsk(slot: id)).0.flatMap { try? JSONDecoder().decode(AUParamList.self, from: $0) } }

    // a real plugin, out of process as in the app
    guard let dyn = apple("dcmp"), let eq = apple("nbeq") else { check(false, "Apple Audio Units load"); return }
    let id = UUID(), eqID = UUID()
    units[id] = dyn; units[eqID] = eq
    let tree = dyn.tree!
    guard let l = list(id) else { check(false, "list"); return }
    check(l.p.count == tree.allParameters.count && l.p.count >= 6 && l.left == 0 && l.run == dyn.run && l.v.count == l.p.count, "every parameter with its value (\(l.p.count))")
    for p in tree.allParameters {
        let x = l.p.first { $0.a == p.address }
        check(x?.n == p.displayName && x?.lo == p.minValue && x?.hi == p.maxValue && x?.u == p.unit.rawValue, "parameter \(p.displayName)")
        check(l.v.first { $0.a == p.address }.map { Float($0.v) } == p.value, "value of \(p.displayName)")
    }
    let th = tree.parameter(withAddress: 0)!       // threshold, −100…20 dB

    // desk → host → plugin → desk
    var desk = AUParamDesk()
    desk.set(l)
    check(desk.params.count == l.p.count && desk.shown[0]?.v == Double(th.value), "the window's copy")
    func send() -> String? { ask("au.set", AUParamAsk(slot: id, run: desk.run, v: desk.due())).1 }
    func read(_ sight: [UInt64] = []) -> Bool {
        let (no, a) = desk.nextRead(sight)
        guard let d = ask("au.read", AUParamAsk(slot: id, run: desk.run, a: a)).0, let r = try? JSONDecoder().decode(AUParamRead.self, from: d) else { return false }
        return desk.took(r, no)
    }
    desk.edit(0, -42.5)
    check(send() == nil && th.value == -42.5 && dyn.stateDirty && !desk.busy, "a slider sets the plugin, and the project hears of it")
    check((dyn.au?.fullState?["data"] as? Data) != nil, "the plugin has settings to save")
    check(read() && desk.shown[0]?.v == -42.5, "read back")
    th.value = -10                                  // in the plugin's own window on the main Mac
    check(read() && desk.shown[0]?.v == -10, "a change on the main Mac shows")

    // a slider being moved is not pulled back by an older read
    let (no, _) = desk.nextRead([])
    desk.edit(0, -60)
    check(desk.took(AUParamRead(run: desk.run, v: [AUVal(a: 0, v: -10)]), no) && desk.shown[0]?.v == -60, "older read before sending")
    let (no2, _) = desk.nextRead([])
    _ = desk.due()
    check(desk.took(AUParamRead(run: desk.run, v: [AUVal(a: 0, v: -10)]), no2) && desk.shown[0]?.v == -60, "older read after sending")
    desk.grabbed = 0
    let (no3, _) = desk.nextRead([])
    check(desk.took(AUParamRead(run: desk.run, v: [AUVal(a: 0, v: -9)]), no3) && desk.shown[0]?.v == -60, "under the mouse")
    desk.grabbed = nil
    desk.edit(0, 5); desk.edit(0, 6); desk.edit(0, 7)
    check(desk.due() == [AUVal(a: 0, v: 7)], "only the newest value goes out")
    desk.edit(0, 3); desk.dropped()
    check(!desk.busy && desk.shown[0]?.v == -9, "connection lost: not queued, the main Mac's value")
    desk.edit(0, .nan); desk.edit(0, .infinity); desk.edit(999_999, 1)
    check(!desk.busy, "no number, no parameter")
    desk.edit(0, 1e9)
    check(desk.due() == [AUVal(a: 0, v: 20)], "kept in the range")
    check(!desk.took(AUParamRead(run: "other", v: []), 99), "loaded again: new list")

    // hostile commands
    th.value = -30
    let run = dyn.run, slot = id.uuidString
    func set(_ v: String, run r: String? = nil, slot s: String? = nil) -> String { "{\"slot\":\"\(s ?? slot)\",\"run\":\"\(r ?? run)\",\"v\":[\(v)]}" }
    let bad: [(String, String, String)] = [
        ("bad address", "au.set", set("{\"a\":4242,\"v\":1}")), ("negative address", "au.set", set("{\"a\":-1,\"v\":1}")),
        ("NaN", "au.set", set("{\"a\":0,\"v\":NaN}")), ("infinite", "au.set", set("{\"a\":0,\"v\":1e999}")), ("text", "au.set", set("{\"a\":0,\"v\":\"1\"}")),
        ("too high", "au.set", set("{\"a\":0,\"v\":20.5}")), ("too low", "au.set", set("{\"a\":0,\"v\":-1e30}")), ("one good, one bad", "au.set", set("{\"a\":0,\"v\":1},{\"a\":4242,\"v\":1}")),
        ("nothing", "au.set", set("")), ("another copy", "au.set", set("{\"a\":0,\"v\":1}", run: "x")), ("gone slot", "au.set", set("{\"a\":0,\"v\":1}", slot: UUID().uuidString)),
        ("no slot id", "au.set", set("{\"a\":0,\"v\":1}", slot: "x")), ("too many", "au.set", set((0...32).map { _ in "{\"a\":0,\"v\":1}" }.joined(separator: ","))),
        ("too many reads", "au.read", "{\"slot\":\"\(slot)\",\"a\":[\((0...64).map(String.init).joined(separator: ","))]}"), ("no addresses", "au.read", "{\"slot\":\"\(slot)\"}"),
        ("gone slot", "au.list", "{\"slot\":\"\(UUID().uuidString)\"}"), ("empty", "au.list", ""), ("unknown command", "au.erase", "{\"slot\":\"\(slot)\"}")]
    for (what, n, j) in bad { let r = raw(n, Data(j.utf8)); check(r.0 == nil && r.1 != nil, "refused: \(what)") }
    check(AUParamRules.check(tree, AUVal(a: 0, v: .nan)) == nil && AUParamRules.check(tree, AUVal(a: 0, v: -.infinity)) == nil, "NaN and infinity past JSON")
    spin(0.05)
    check(th.value == -30, "nothing changed")

    // names of values, switches
    let el = list(eqID)!
    let type = el.p.first { $0.o != nil }!, sw = el.p.first { $0.isSwitch }!
    check(AUParamText.options(type).count == 11 && type.steps && AUParamText.options(type)[3].value == 3, "popup")
    _ = raw("au.set", Data("{\"slot\":\"\(eqID.uuidString)\",\"run\":\"\(eq.run)\",\"v\":[{\"a\":\(type.a),\"v\":4.4},{\"a\":\(sw.a),\"v\":0}]}".utf8))
    check(eq.tree!.parameter(withAddress: type.a)!.value == 4 && eq.tree!.parameter(withAddress: sw.a)!.value == 0, "whole steps")
    var ed = AUParamDesk(); ed.set(el)
    check(Set(ed.params.map(ed.title)).count == ed.params.count, "parameters with the same name can be told apart (\(ed.title(type)))")
    check(ed.found(type.n).count == 8 && ed.found("").count == el.p.count && ed.found("zzzz").isEmpty, "search")

    // made up: read-only, no range, many, odd addresses and names
    func p(_ k: Int, _ n: String, _ a: UInt64, lo: Float = 0, hi: Float = 1, _ f: AudioUnitParameterOptions = [.flag_IsReadable, .flag_IsWritable]) -> AUParameter {
        AUParameterTree.createParameter(withIdentifier: "p\(k)", name: n, address: a, min: lo, max: hi, unit: .generic, unitName: nil, flags: f, valueStrings: nil, dependentParameters: nil)
    }
    let odd = UUID()
    units[odd] = Unit(AUParameterTree.createTree(withChildren: [p(0, "meter", 1, [.flag_IsReadable]), p(1, "flat", 2, lo: 1, hi: 1), p(2, "big", .max), p(3, String(repeating: "가", count: 5000) + "\n", 3)]))
    let ol = list(odd)!
    check(ol.p[0].fixed && ol.p[1].fixed && !ol.p[2].fixed && ol.p[2].a == .max && ol.p[3].n.count == 100, "read-only, no range, address, long name")
    check(raw("au.set", Data("{\"slot\":\"\(odd.uuidString)\",\"run\":\"\(units[odd]!.run)\",\"v\":[{\"a\":1,\"v\":1}]}".utf8)).1 != nil, "read-only is refused")
    check(raw("au.set", Data("{\"slot\":\"\(odd.uuidString)\",\"run\":\"\(units[odd]!.run)\",\"v\":[{\"a\":\(UInt64.max),\"v\":0.5}]}".utf8)).1 == nil, "largest address")
    var od = AUParamDesk(); od.set(ol); od.edit(1, 1)
    check(!od.busy, "read-only is not sent")

    let many = UUID()
    units[many] = Unit(AUParameterTree.createTree(withChildren: (0..<6000).map { p($0, "parameter \($0)", UInt64($0)) }))
    let md = ask("au.list", AUParamAsk(slot: many)).0!, ml = try! JSONDecoder().decode(AUParamList.self, from: md)
    check(ml.p.count == AUParamRules.maxParams && ml.left == 4000 && md.count < 1_000_000, "6000 parameters: \(ml.p.count) sent, \(md.count) bytes")
    let small = AUParamRules.list(units[many]!.tree!, run: "", maxBytes: 20_000)
    check(small.p.count + small.left == 6000 && (try! JSONEncoder().encode(small)).count < 20_000, "limit in bytes (\(small.p.count) parameters)")
    var m = AUParamDesk(); m.set(ml)
    var seen: Set<UInt64> = []
    for _ in 0..<40 { let (_, a) = m.nextRead([1990, 1991, 7777]); check(a.count <= 64 && a.prefix(2) == [1990, 1991] && Set(a).count == a.count, "those in sight first"); seen.formUnion(a) }
    check(seen.count == 2000, "the others in turns (\(seen.count))")
    var eight = AUParamDesk(); eight.set(AUParamList(run: "", p: Array(ml.p.prefix(8)), v: []))
    check(eight.nextRead([]).a.count == 8, "a small plugin: all every time")

    // a plugin that hangs: this thread goes on, every question is answered, the late change is dropped
    AUParamHost.patience = 0.3
    let gate = DispatchSemaphore(value: 0)
    dyn.calls.async { gate.wait() }
    let t0 = Date(); var answers = 0, errors = 0, slowest = 0.0
    for _ in 0..<10 { let s = Date(); host.command("au.set", Data(set("{\"a\":0,\"v\":11}").utf8)) { _, e in answers += 1; if e != nil { errors += 1 } }; slowest = max(slowest, Date().timeIntervalSince(s)) }
    check(answers == 6, "at most \(AUParamHost.maxWaiting) wait")
    until { answers == 10 }
    check(errors == 10 && Date().timeIntervalSince(t0) < 1 && slowest < 0.05, String(format: "hung plugin: 10 errors, longest hold of the main thread %.2f ms", slowest * 1000))
    gate.signal(); dyn.calls.sync {}; spin(0.05)
    check(th.value == -30, "the late change is dropped")
    AUParamHost.patience = 3
    check(list(id) != nil, "it answers again")

    // crashed, failed to load, closed
    dyn.dead = true; check(ask("au.list", AUParamAsk(slot: id)).1 != nil, "crashed"); dyn.dead = false
    trouble[id] = "not installed"; check(ask("au.list", AUParamAsk(slot: id)).1 == "not installed", "says what is wrong"); trouble = [:]
    check(ask("au.close", AUParamAsk(slot: id)).1 == nil && closed == [id], "closing reads the settings")

    let bare = UUID(); units[bare] = Unit(nil)
    check(list(bare)?.p.isEmpty == true && ask("au.read", AUParamAsk(slot: bare, a: [0])).1 != nil, "a plugin without parameters")

    // texts and slider positions
    func t(_ v: Double, _ u: AudioUnitParameterUnit, _ un: String? = nil) -> String { AUParamText.text(AUVal(a: 0, v: v), AUParam(a: 0, n: "", u: u.rawValue, un: un)) }
    check([t(-20, .decibels), t(-0.01, .decibels), t(0.001, .seconds), t(0.05, .seconds), t(3, .seconds), t(21609, .hertz), t(40, .hertz), t(50, .percent), t(1.5, .customUnit, "x")]
          == ["−20.0 dB", "0.0 dB", "1.0 ms", "50 ms", "3.00 s", "21.61 kHz", "40.0 Hz", "50 %", "1.50 x"], "texts")
    check(AUParamText.text(nil, l.p[0]) == "—" && AUParamText.text(AUVal(a: 0, v: 1, s: "Warm"), l.p[0]) == "Warm", "no value, the plugin's own text")
    for x in l.p + el.p { for v in [x.lo, x.hi, (x.lo + x.hi) / 2] {
        check(abs(AUParamText.value(AUParamText.position(Double(v), x), x) - Double(v)) <= Double(x.hi - x.lo) * 1e-6, "slider of \(x.n)")
    } }

    // the other Mac on 3.0.8
    var s = MixerState(); s.au = true; s.lib = 3
    var o = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
    o["lib"] = nil
    check((try? JSONDecoder().decode(MixerState.self, from: JSONSerialization.data(withJSONObject: o)))?.lib == nil && o["au"] != nil, "state of a 3.0.8 main Mac: read, no plugin settings")
    check((try? JSONDecoder().decode(State308.self, from: JSONEncoder().encode(s)))?.au == true, "a 3.0.8 sub Mac reads the new state")
}
/// MixerState as 3.0.8 has it.
struct State308: Codable {
    struct Row: Codable { var id: UUID; var kind: String; var audio: Bool }
    struct Out: Codable { var id: UUID; var name: String; var kind: String }
    struct AUInfo: Codable { var err: String?; var load = 0, dry = 0, bad = 0, late = 0 }
    var gen = 0, rows: [Row] = [], outs: [Out] = [], t: [String: MixFlat] = [:], ack: [String: Int] = [:], pgm: UUID?, pvw: UUID?, over: [UUID] = [], buses: [Int] = []
    var muteOnly = false, au = false, fps = 0.0, auInfo: [String: AUInfo] = [:]
}
MainActor.assumeIsolated { test() }
print(failed == 0 ? "mixerlink plugins: all \(passed) checks passed" : "mixerlink plugins: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
