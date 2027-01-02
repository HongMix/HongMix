import AudioToolbox
import Foundation

// Mac link, Audio Mixer: an Audio Unit's settings in a window of the sub Mac. What travels, what the main Mac accepts, and how the
// sub Mac keeps a slider that is being moved from jumping back. No app types (tests/mixerlink-plugins compiles this alone).
//
//   sub Mac                                       main Mac
//   window opens ─ "au.list" {slot} ────────────▶ every parameter once, with its value
//   5×/s, only while it is open ─ "au.read" ────▶ the values of at most `maxRead` parameters (those in sight, the rest in turns)
//   a slider ─ "au.set" {slot, run, v} ─────────▶ AUParameter.value on the plugin's own queue, as its own window does
//   window closes ─ "au.close" ─────────────────▶ the settings are read for the project, as when its own window closes
//
// Every call into the plugin runs on the unit's serial queue (AUHostedUnit.calls), never on main or on a render thread.

/// One parameter as the sub Mac shows it.
struct AUParam: Codable, Equatable, Identifiable, Sendable {
    static let readOnly = 1, logarithmic = 2, ownText = 4
    var a: UInt64               // address
    var n: String
    var g: String?              // group, to tell parameters with the same name apart
    var u: UInt32 = 0           // AudioUnitParameterUnit
    var un: String?             // the plugin's own unit name
    var lo: Float = 0, hi: Float = 1
    var f = 0
    var o: [String]?            // names of the values lo, lo + 1, …

    var id: UInt64 { a }
    var fixed: Bool { f & Self.readOnly != 0 }
    var unit: AudioUnitParameterUnit { AudioUnitParameterUnit(rawValue: u) ?? .generic }
    var isSwitch: Bool { unit == .boolean }
    var steps: Bool { unit == .boolean || unit == .indexed || o != nil }
}
struct AUVal: Codable, Equatable, Sendable {
    var a: UInt64
    var v: Double               // wider than the plugin's Float: a value that does not fit is refused, not misread
    var s: String?              // the plugin's own text for it
}
/// `run`: which loaded copy of the plugin this is. After a reload the list is asked for again.
struct AUParamList: Codable, Equatable, Sendable {
    var run: String
    var p: [AUParam]
    var v: [AUVal]
    var left = 0                // parameters that did not fit
}
struct AUParamRead: Codable, Equatable, Sendable { var run: String; var v: [AUVal] }
struct AUParamAsk: Codable, Sendable {
    var slot: UUID
    var run: String?
    var a: [UInt64]?
    var v: [AUVal]?
}

enum AUParamRules {
    static let maxParams = 2000, maxBytes = 700_000, maxRead = 64, maxWrite = 32, maxOptions = 256

    private static func text(_ s: String, _ n: Int) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.prefix(n * 4).filter { !CharacterSet.controlCharacters.contains($0) }).prefix(n))
    }

    /// Everything but the values. Stops at `maxParams` or about `maxBytes` and says how many are left out.
    static func list(_ tree: AUParameterTree, run: String, maxParams: Int = maxParams, maxBytes: Int = maxBytes) -> AUParamList {
        var out = AUParamList(run: run, p: [], v: []), bytes = 0, full = false
        func walk(_ nodes: [AUParameterNode], _ group: String?) {
            for n in nodes {
                if let g = n as? AUParameterGroup {
                    // v2 plugins: their groups come as "global" and "clump_3"
                    var name: String? = text(g.displayName, 60)
                    if name == "global" || name?.isEmpty == true { name = nil }
                    else if name!.hasPrefix("clump_") { name = String(name!.dropFirst(6)) }
                    walk(g.children, name ?? group)
                } else if let p = n as? AUParameter {
                    if full { out.left += 1; continue }
                    let x = param(p, group)
                    bytes += 220 + x.n.utf8.count + (x.g?.utf8.count ?? 0) + (x.o?.reduce(0) { $0 + $1.utf8.count + 3 } ?? 0)
                    if out.p.count >= maxParams || bytes > maxBytes { full = true; out.left += 1; continue }
                    out.p.append(x)
                }
            }
        }
        walk(tree.children, nil)
        out.v = values(tree, out.p.map(\.a))
        return out
    }

    private static func param(_ p: AUParameter, _ group: String?) -> AUParam {
        var x = AUParam(a: p.address, n: text(p.displayName, 100), g: group, u: p.unit.rawValue, un: p.unit == .customUnit ? p.unitName.map { text($0, 16) } : nil)
        if x.n.isEmpty { x.n = text(p.identifier, 100) }
        if usable(p) { x.lo = p.minValue; x.hi = p.maxValue } else { x.f |= AUParam.readOnly }
        if !p.flags.contains(.flag_IsWritable) || p.flags.contains(.flag_MeterReadOnly) { x.f |= AUParam.readOnly }
        if p.flags.contains(.flag_DisplayLogarithmic), x.lo > 0 { x.f |= AUParam.logarithmic }
        if p.flags.contains(.flag_ValuesHaveStrings) { x.f |= AUParam.ownText }
        x.o = options(p)
        return x
    }
    /// A name for every step from min to max; anything else is a slider.
    private static func options(_ p: AUParameter) -> [String]? {
        guard usable(p), let o = p.valueStrings, (2...maxOptions).contains(o.count), abs(Double(p.maxValue) - Double(p.minValue) - Double(o.count - 1)) < 0.5 else { return nil }
        return o.map { text($0, 60) }
    }
    private static func usable(_ p: AUParameter) -> Bool { p.minValue.isFinite && p.maxValue.isFinite && p.minValue < p.maxValue }

    /// The values now; an address that is not there, or a value that is no number, is left out.
    static func values(_ tree: AUParameterTree, _ at: [UInt64]) -> [AUVal] {
        at.compactMap { a in
            guard let p = tree.parameter(withAddress: a), p.flags.contains(.flag_IsReadable) else { return nil }
            let v = p.value
            guard v.isFinite else { return nil }
            var s: String?
            if p.flags.contains(.flag_ValuesHaveStrings), options(p) == nil { s = text(p.string(fromValue: nil), 40) }
            return AUVal(a: a, v: Double(v), s: s)
        }
    }

    /// The parameter and the value it may be given; nil = not there, read-only, not a number or out of its range.
    static func check(_ tree: AUParameterTree, _ x: AUVal) -> (AUParameter, AUValue)? {
        guard let p = tree.parameter(withAddress: x.a), usable(p), p.flags.contains(.flag_IsWritable), !p.flags.contains(.flag_MeterReadOnly),
              x.v.isFinite, x.v >= Double(p.minValue), x.v <= Double(p.maxValue) else { return nil }
        let v = Float(x.v)
        return (p, p.unit == .boolean || p.unit == .indexed ? min(p.maxValue, max(p.minValue, p.minValue + (v - p.minValue).rounded())) : v)
    }
}

// MARK: Main Mac

/// A loaded plugin (AUHostedUnit).
protocol AURemoteUnit: AnyObject {
    var run: String { get }
    var tree: AUParameterTree? { get }
    /// Serial; every call into the plugin runs there.
    var calls: DispatchQueue { get }
    var dead: Bool { get }
    /// The settings changed: the next read puts them into the project.
    var stateDirty: Bool { get set }
}

/// Answers the sub Mac's questions about one plugin. Main thread; the plugin itself is asked on its own queue, and a plugin that does
/// not answer gets an error after `patience`, its late writes are dropped and at most `maxWaiting` questions wait for it.
@MainActor final class AUParamHost {
    static let maxWaiting = 4
    static var patience = 3.0
    private let unit: (UUID) -> AURemoteUnit?
    /// What is wrong with a slot (not installed, crashed, skipped); nil = nothing.
    private let trouble: (UUID) -> String?
    private let closed: (UUID) -> Void
    private var waiting: [UUID: Int] = [:]

    init(unit: @escaping (UUID) -> AURemoteUnit?, trouble: @escaping (UUID) -> String?, closed: @escaping (UUID) -> Void) {
        self.unit = unit; self.trouble = trouble; self.closed = closed
    }

    /// One question to the plugin: done, or given up, once.
    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var state = 0       // 0 waits, 1 runs, 2 over
        func begin() -> Bool { lock.withLock { if state != 0 { return false }; state = 1; return true } }
        func end() -> Bool { lock.withLock { if state == 2 { return false }; state = 2; return true } }
    }

    func command(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        let bad = L("메인 맥이 이 변경을 받지 않았습니다")
        guard let q = try? JSONDecoder().decode(AUParamAsk.self, from: body) else { return reply(nil, bad) }
        if let why = trouble(q.slot) { return reply(nil, why) }
        guard let u = unit(q.slot), !u.dead else { return reply(nil, L("메인 맥에 이 플러그인이 더 이상 없습니다")) }
        let run = u.run
        guard let tree = u.tree else {      // a plugin without parameters
            if name == "au.close" { closed(q.slot); return reply(nil, nil) }
            return name == "au.list" ? reply(try? JSONEncoder().encode(AUParamList(run: run, p: [], v: [])), nil) : reply(nil, bad)
        }
        switch name {
        case "au.list": ask(q.slot, u, reply) { try? JSONEncoder().encode(AUParamRules.list(tree, run: run)) }
        case "au.read":
            guard let a = q.a, a.count <= AUParamRules.maxRead else { return reply(nil, bad) }
            ask(q.slot, u, reply) { try? JSONEncoder().encode(AUParamRead(run: run, v: q.run == run ? AUParamRules.values(tree, a) : [])) }
        case "au.set":
            guard let v = q.v, !v.isEmpty, v.count <= AUParamRules.maxWrite, q.run == run else { return reply(nil, bad) }
            let to = v.compactMap { AUParamRules.check(tree, $0) }
            guard to.count == v.count else { return reply(nil, bad) }       // all of it or nothing
            ask(q.slot, u, reply) {
                for (p, x) in to { p.value = x }
                u.stateDirty = true         // the observer says so too; not every plugin calls it
                return Data()
            }
        case "au.close": closed(q.slot); reply(nil, nil)
        default: reply(nil, bad)
        }
    }

    private func ask(_ slot: UUID, _ u: AURemoteUnit, _ reply: @escaping (Data?, String?) -> Void, _ f: @escaping () -> Data?) {
        let silent = L("플러그인이 응답하지 않습니다")
        guard waiting[slot, default: 0] < Self.maxWaiting else { return reply(nil, silent) }
        waiting[slot, default: 0] += 1
        let job = Job()
        u.calls.async {
            let d = job.begin() ? f() : nil
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.waiting[slot] = self.waiting[slot].flatMap { $0 > 1 ? $0 - 1 : nil }
                if job.end() { if let d { reply(d.isEmpty ? nil : d, nil) } else { reply(nil, silent) } }
            } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { if job.end() { reply(nil, silent) } }
    }
}

// MARK: Sub Mac

/// What the window shows of one plugin, and what goes out next. The main Mac's value is right, except for what was changed here and is
/// not yet answered: a read that was asked for before the change does not pull the slider back.
struct AUParamDesk {
    private(set) var run = ""
    private(set) var params: [AUParam] = []
    private(set) var left = 0
    private(set) var shown: [UInt64: AUVal] = [:]
    /// The slider under the mouse: its value stays what the hand says.
    var grabbed: UInt64?
    private var truth: [UInt64: AUVal] = [:]
    private var pending: [UInt64: Double] = [:]
    private var touched: [UInt64: Int] = [:]
    private var place: [UInt64: Int] = [:]
    private var reads = 0, turn = 0
    private var twins: Set<String> = []

    var isEmpty: Bool { params.isEmpty }
    var busy: Bool { !pending.isEmpty }

    mutating func set(_ l: AUParamList) {
        self = AUParamDesk(grabbed: nil, reads: reads)
        run = l.run; left = max(0, l.left)
        var names: Set<String> = []
        for p in l.p.prefix(AUParamRules.maxParams) where place[p.a] == nil && p.lo.isFinite && p.hi.isFinite && p.lo < p.hi {
            place[p.a] = params.count
            params.append(p)
            if !names.insert(p.n).inserted { twins.insert(p.n) }
        }
        for v in l.v where v.v.isFinite && place[v.a] != nil { truth[v.a] = v }
        shown = truth
    }
    init() {}
    private init(grabbed: UInt64?, reads: Int) { self.grabbed = grabbed; self.reads = reads }

    /// "Frequency (3)" when several parameters have this name.
    func title(_ p: AUParam) -> String { twins.contains(p.n) ? p.g.map { "\(p.n) (\($0))" } ?? p.n : p.n }

    func found(_ search: String) -> [AUParam] {
        let s = search.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? params : params.filter { title($0).localizedCaseInsensitiveContains(s) || $0.g?.localizedCaseInsensitiveContains(s) == true }
    }

    mutating func edit(_ a: UInt64, _ v: Double) {
        guard let i = place[a], !params[i].fixed, v.isFinite else { return }
        let p = params[i], x = min(Double(p.hi), max(Double(p.lo), p.steps ? Double(p.lo) + (v - Double(p.lo)).rounded() : v))
        guard shown[a]?.v != x else { return }
        shown[a] = AUVal(a: a, v: x)
        pending[a] = x
        touched[a] = reads
    }

    /// The changes to send now (the newest value of each).
    mutating func due() -> [AUVal] {
        let out = pending.keys.sorted().prefix(AUParamRules.maxWrite).map { AUVal(a: $0, v: pending[$0]!) }
        for x in out { pending[x.a] = nil; touched[x.a] = reads }
        return Array(out)
    }

    /// Which values to ask for now: those in sight, then the others in turns. The number goes back into `took`.
    mutating func nextRead(_ sight: [UInt64]) -> (no: Int, a: [UInt64]) {
        reads += 1
        var a: [UInt64] = [], have: Set<UInt64> = []
        for x in sight where place[x] != nil && a.count < AUParamRules.maxRead - 8 && have.insert(x).inserted { a.append(x) }
        for _ in 0..<params.count where a.count < min(AUParamRules.maxRead, params.count) {
            let x = params[turn % params.count].a
            turn = (turn + 1) % params.count
            if have.insert(x).inserted { a.append(x) }
        }
        return (reads, a)
    }

    /// false: the plugin was loaded again there, ask for the list.
    mutating func took(_ r: AUParamRead, _ no: Int) -> Bool {
        guard r.run == run else { return false }
        for v in r.v where v.v.isFinite && place[v.a] != nil {
            if let t = touched[v.a], t >= no { continue }
            touched[v.a] = nil
            truth[v.a] = v
            if pending[v.a] == nil, grabbed != v.a, shown[v.a] != v { shown[v.a] = v }
        }
        return true
    }

    /// Connection lost or refused: nothing is queued, back to what the main Mac said last.
    mutating func dropped() {
        pending = [:]; grabbed = nil
        shown = truth
    }
}

enum AUParamText {
    /// Slider position 0…1 ↔ value.
    static func position(_ v: Double, _ p: AUParam) -> Double {
        let lo = Double(p.lo), hi = Double(p.hi), x = min(hi, max(lo, v))
        return p.f & AUParam.logarithmic != 0 && lo > 0 ? log(x / lo) / log(hi / lo) : (x - lo) / (hi - lo)
    }
    static func value(_ t: Double, _ p: AUParam) -> Double {
        let lo = Double(p.lo), hi = Double(p.hi), t = min(1, max(0, t))
        return min(hi, max(lo, p.f & AUParam.logarithmic != 0 && lo > 0 ? lo * pow(hi / lo, t) : lo + (hi - lo) * t))
    }

    /// Which of the named values: 0 … count − 1, whatever the plugin says.
    static func step(_ v: Double, _ p: AUParam) -> Int {
        Int(min(Double(AUParamRules.maxOptions), max(0, (min(Double(p.hi), max(Double(p.lo), v)) - Double(p.lo)).rounded())))
    }

    /// Names of the values, with the value each stands for.
    static func options(_ p: AUParam) -> [(value: Double, name: String)] {
        guard let o = p.o else { return [] }
        return o.enumerated().map { (Double(p.lo) + Double($0), $1) }
    }

    private static func num(_ v: Double, _ digits: Int) -> String {
        let s = String(format: "%.\(digits)f", v)
        return s.hasPrefix("-") ? (Double(s) == 0 ? String(s.dropFirst()) : "−" + s.dropFirst()) : s
    }

    static func text(_ x: AUVal?, _ p: AUParam) -> String {
        guard let x else { return "—" }
        if let s = x.s, !s.isEmpty { return s }
        let v = x.v, a = abs(v)
        switch p.unit {
        case .boolean: return v >= 0.5 ? "1" : "0"
        case .decibels: return num(v, 1) + " dB"
        case .seconds: return a < 1 ? num(v * 1000, a < 0.01 ? 1 : 0) + " ms" : num(v, 2) + " s"
        case .milliseconds: return num(v, a < 10 ? 1 : 0) + " ms"
        case .hertz: return a >= 1000 ? num(v / 1000, 2) + " kHz" : num(v, a < 10 ? 2 : a < 100 ? 1 : 0) + " Hz"
        case .percent, .equalPowerCrossfade: return num(v, 0) + " %"
        case .degrees, .phase: return num(v, 0) + "°"
        case .cents, .absoluteCents: return num(v, 0) + " ct"
        case .relativeSemiTones: return num(v, 1) + " st"
        case .octaves: return num(v, 2) + " oct"
        case .BPM: return num(v, 1) + " BPM"
        case .ratio: return num(v, 1) + " : 1"
        case .meters: return num(v, 1) + " m"
        case .indexed, .sampleFrames, .midiNoteNumber, .midiController, .beats: return num(v, v == v.rounded() ? 0 : 2)
        default:
            let s = num(v, a >= 100 ? 0 : a >= 10 ? 1 : 2)
            return p.un.map { s + " " + $0 } ?? s
        }
    }
}

// MARK: Plugin manager

/// The main Mac's plugins as its plugin manager lists them.
struct MixerLibraryItem: Codable, Equatable, Identifiable, Sendable { var id: String; var n: String; var m: String; var ver: String; var v3: Bool; var on: Bool }
struct MixerLibraryAsk: Codable, Sendable { var id: String; var on: Bool }
