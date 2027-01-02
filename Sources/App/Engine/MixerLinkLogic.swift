import Foundation

// Mac link, Audio Mixer: what travels between the two Macs, which values are accepted, and how the sub Mac keeps a fader
// that is being moved from jumping back. Pure logic, no app types (tests/mixerlink compiles this with ParametricEQ and AudioDelay).
//
// Every strip is a target ("in:<uuid>", "bus:0"…"bus:7", "out:<uuid>", "desk") with named values. A command carries only the
// values that changed, so two people on different controls never overwrite each other; on the same control the last one wins.

/// A plugin slot without its settings (they can be megabytes and stay on the main Mac).
struct MixAU: Codable, Equatable, Sendable {
    var id: UUID
    var c: String           // component id
    var n: String
    var m = ""
    var by = false
}

enum MixVal: Equatable, Sendable {
    case b(Bool), n(Double), s(String), eq(ParametricEQ), au([MixAU])
}

/// Named values of one target. Coded by type (no trial decoding: 1000 values, ten times a second).
struct MixFlat: Codable, Equatable, @unchecked Sendable {
    var v: [String: MixVal] = [:]
    init(_ v: [String: MixVal] = [:]) { self.v = v }
    subscript(k: String) -> MixVal? { get { v[k] } set { v[k] = newValue } }

    private enum K: String, CodingKey { case b, n, s, eq, au }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        for (k, x) in try c.decodeIfPresent([String: Bool].self, forKey: .b) ?? [:] { v[k] = .b(x) }
        for (k, x) in try c.decodeIfPresent([String: Double].self, forKey: .n) ?? [:] { v[k] = .n(x) }
        for (k, x) in try c.decodeIfPresent([String: String].self, forKey: .s) ?? [:] { v[k] = .s(x) }
        if let e = try c.decodeIfPresent(ParametricEQ.self, forKey: .eq) { v[MixerRules.eqKey] = .eq(e) }
        if let a = try c.decodeIfPresent([MixAU].self, forKey: .au) { v[MixerRules.auKey] = .au(a) }
    }
    func encode(to encoder: Encoder) throws {
        var b: [String: Bool] = [:], n: [String: Double] = [:], s: [String: String] = [:]
        var c = encoder.container(keyedBy: K.self)
        for (k, x) in v {
            switch x {
            case .b(let x): b[k] = x
            case .n(let x): n[k] = x.isFinite ? x : 0       // JSON has no NaN: one bad value must not stop the whole state
            case .s(let x): s[k] = x
            case .eq(let e): try c.encode(e, forKey: .eq)
            case .au(let a): try c.encode(a, forKey: .au)
            }
        }
        if !b.isEmpty { try c.encode(b, forKey: .b) }
        if !n.isEmpty { try c.encode(n, forKey: .n) }
        if !s.isEmpty { try c.encode(s, forKey: .s) }
    }
}

/// One command: these values of this target.
struct MixSet: Codable, Equatable, Sendable {
    var who: String         // the sub Mac's mirror (new at every launch)
    var seq: Int
    var t: String
    var v: MixFlat
}

/// What may be set, and its range. Used by the main Mac for commands and by the sub Mac for the state.
enum MixerRules {
    static let eqKey = "fx.eq", auKey = "fx.au"
    static let letters = ["M", "A", "B", "C", "D", "E", "F", "G"]
    static let maxAU = 8, maxName = 200, maxInputs = 1000

    /// The value as it may be used, nil = unknown name, wrong type or not a number.
    static func clean(_ target: String, _ key: String, _ val: MixVal) -> MixVal? {
        if target.hasPrefix("in:") { return UUID(uuidString: String(target.dropFirst(3))) == nil ? nil : input(key, val) }
        if target.hasPrefix("bus:") { return bus(target) == nil ? nil : busValue(key, val) }
        if target.hasPrefix("out:") { return UUID(uuidString: String(target.dropFirst(4))) == nil ? nil : output(key, val) }
        return target == "desk" ? desk(key, val) : nil
    }
    static func bus(_ target: String) -> Int? {
        guard target.hasPrefix("bus:"), let b = Int(target.dropFirst(4)), (0..<8).contains(b) else { return nil }
        return b
    }

    private static func num(_ v: MixVal, _ r: ClosedRange<Double>) -> MixVal? {
        guard case .n(let x) = v, x.isFinite else { return nil }
        return .n(min(r.upperBound, max(r.lowerBound, x)))
    }
    private static func int(_ v: MixVal, _ r: ClosedRange<Int>) -> MixVal? {
        num(v, Double(r.lowerBound)...Double(r.upperBound)).flatMap { if case .n(let x) = $0 { return .n(x.rounded()) } else { return nil } }
    }
    private static func bool(_ v: MixVal) -> MixVal? { if case .b = v { return v } else { return nil } }
    private static func text(_ v: MixVal, max: Int = maxName) -> MixVal? {
        guard case .s(let s) = v else { return nil }
        // one line, no control characters: it is shown in lists, sent to Companion and written into the project
        let t = String(String.UnicodeScalarView(s.unicodeScalars.prefix(max * 4).filter { !CharacterSet.controlCharacters.contains($0) }))
        return .s(String(t.prefix(max)))
    }
    /// "lvl.A" → "A"; `master`: M is one too.
    private static func letter(_ key: String, _ prefix: String, master: Bool) -> Bool {
        key.hasPrefix(prefix) && letters.dropFirst(master ? 0 : 1).contains(String(key.dropFirst(prefix.count)))
    }

    private static func input(_ k: String, _ v: MixVal) -> MixVal? {
        switch k {
        case "name": return text(v)
        case "vol", "ch1", "ch2": return num(v, 0...1)
        case "mute", "afv", "solo", "hid", "fx.vis", "fx.dt", "fx.dd": return bool(v)
        case "gain": return num(v, 0...24)
        case "bal": return num(v, -1...1)
        case "fx.mode": return int(v, 0...3)
        case "fx.delay": return int(v, -AudioDelay.maxAdvanceMs...AudioDelay.maxDelayMs)
        default:
            if letter(k, "on.", master: true) || letter(k, "bm.", master: true) || letter(k, "post.", master: false) { return bool(v) }
            if letter(k, "lvl.", master: false) { return num(v, 0...1) }
            return plugin(k, v)
        }
    }
    private static func busValue(_ k: String, _ v: MixVal) -> MixVal? {
        switch k {
        case "vol": return num(v, 0...1)
        case "mute", "toM", "solo", "en": return bool(v)
        case "name": return text(v)
        case "color":
            guard case .s(let s) = v, s.isEmpty || (s.count == 7 && s.hasPrefix("#") && s.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }) else { return nil }
            return v
        default: return plugin(k, v)
        }
    }
    private static func plugin(_ k: String, _ v: MixVal) -> MixVal? {
        switch k {
        case "fx.nrOn", "fx.gateOn", "fx.eqOn", "fx.compOn": return bool(v)
        case "fx.nr": return num(v, 3...24)
        case "fx.gate": return num(v, -90...0)
        case "fx.comp": return num(v, -60...0)
        case "fx.ratio": return num(v, 1...20)
        case eqKey:
            guard case .eq(var e) = v else { return nil }
            for i in 0..<4 { e[i] = e[i].clamped }
            func hz(_ f: Float, _ d: Float) -> Float { f.isFinite ? EQBand.clamp(f, ParametricEQ.passFreqRange) : d }
            e.hpFreq = hz(e.hpFreq, 80); e.lpFreq = hz(e.lpFreq, 16000)
            e.hpSlope = e.hpSlope >= 24 ? 24 : 12; e.lpSlope = e.lpSlope >= 24 ? 24 : 12
            return .eq(e)
        case auKey:
            guard case .au(let a) = v, a.count <= maxAU, Set(a.map(\.id)).count == a.count else { return nil }
            return .au(a.map { MixAU(id: $0.id, c: String($0.c.prefix(64)), n: String($0.n.prefix(maxName)), m: String($0.m.prefix(maxName)), by: $0.by) })
        default: return nil
        }
    }
    private static func output(_ k: String, _ v: MixVal) -> MixVal? {
        guard case .s(let s) = v else { return nil }
        switch k {
        case "bus": return letters.contains(s) ? v : nil
        case "minus": return s.isEmpty || UUID(uuidString: s) != nil ? v : nil
        default: return nil
        }
    }
    private static func desk(_ k: String, _ v: MixVal) -> MixVal? {
        switch k {
        case "hp": return num(v, 0...1)
        case "mon", "duck.on": return bool(v)
        case "duck.amt": return num(v, -40...(-3))
        case "duck.thr": return num(v, -60...(-10))
        case "duck.rel": return num(v, 100...3000)
        default:
            let p = k.split(separator: ".", omittingEmptySubsequences: false)      // route.<0…8>.on / dev / ch
            guard p.count == 3, p[0] == "route", let i = Int(p[1]), (0..<9).contains(i), String(i) == p[1] else { return nil }
            switch p[2] {
            case "on": return bool(v)
            case "dev": if case .s(let s) = v, s.count <= 500 { return v } else { return nil }
            case "ch": return int(v, 0...1022).flatMap { if case .n(let x) = $0 { return .n(x - x.truncatingRemainder(dividingBy: 2)) } else { return nil } }
            default: return nil
            }
        }
    }
}

/// Sub Mac: brings three things together: what the views show, what the main Mac says, and what was changed here and is on its way.
/// - A value changed here is held: the main Mac's older value does not pull it back. Until the main Mac has answered that very
///   change, and as long as the mouse button is down.
/// - After that the main Mac is right again: whoever moved it last wins.
/// - At most 30 changes a second per strip, and the last value always goes out.
struct MixerSync {
    static let interval = 1.0 / 30
    /// A change the main Mac never answers is given up after this (then its value is shown again).
    static let giveUp = 2.0

    private struct Hold { var seq: Int; var value: MixVal; var at: Double }
    let who: String
    private(set) var shown: [String: MixFlat] = [:]
    private(set) var truth: [String: MixFlat] = [:]
    private var pending: [String: MixFlat] = [:]
    private var held: [String: [String: Hold]] = [:]
    private var lastSent: [String: Double] = [:]
    private var seq = 0, ack = 0

    init(who: String) { self.who = who }

    /// Something waits to be sent or answered: keep calling `due` and `settle`.
    var busy: Bool { !pending.isEmpty || !held.isEmpty }

    /// The views' values of a strip now: what differs from the last look was changed here.
    @discardableResult mutating func edited(_ t: String, _ now: MixFlat) -> Set<String> {
        guard let was = shown[t], was != now else { return [] }
        var keys: Set<String> = []
        for (k, v) in now.v where was[k] != v { pending[t, default: MixFlat()][k] = v; keys.insert(k) }
        shown[t] = now
        return keys
    }

    /// What goes out now. Call again at least every `interval` while `busy`.
    mutating func due(_ at: Double) -> [MixSet] {
        var out: [MixSet] = []
        for (t, v) in pending {
            if let l = lastSent[t], at - l < Self.interval - 0.0005, at >= l { continue }
            seq += 1
            lastSent[t] = at
            for (k, x) in v.v { held[t, default: [:]][k] = Hold(seq: seq, value: x, at: at) }
            out.append(MixSet(who: who, seq: seq, t: t, v: v))
        }
        for s in out { pending[s.t] = nil }
        return out
    }

    /// The main Mac's state. `ack`: the last command of this mirror it has seen. Returns the strips whose shown values changed.
    mutating func incoming(_ state: [String: MixFlat], ack a: Int, pressed: Bool, at: Double) -> [String: MixFlat] {
        truth = state
        ack = a
        for t in Set(shown.keys).union(pending.keys).union(held.keys) where state[t] == nil { forget(t) }
        return settle(pressed: pressed, at: at)
    }

    /// Lets go of what has been answered (or given up) and shows the main Mac's value there.
    mutating func settle(pressed: Bool, at: Double) -> [String: MixFlat] {
        for (t, keys) in held {
            let left = keys.filter { $0.value.seq > ack ? at - $0.value.at < Self.giveUp : pressed }
            held[t] = left.isEmpty ? nil : left
        }
        var changed: [String: MixFlat] = [:]
        for (t, now) in truth {
            var want = now
            if let h = held[t] { for (k, x) in h where want[k] != nil { want[k] = x.value } }
            if let p = pending[t] { for (k, x) in p.v where want[k] != nil { want[k] = x } }
            if shown[t] != want { shown[t] = want; changed[t] = want }
        }
        return changed
    }

    /// What the views really hold after they were given new values (a value they refuse is not a change made here).
    mutating func took(_ t: String, _ real: MixFlat) { if shown[t] != nil { shown[t] = real } }

    /// Connection lost: nothing is queued; back to the last thing the main Mac said.
    mutating func dropped(at: Double) -> [String: MixFlat] {
        pending = [:]; held = [:]
        return settle(pressed: false, at: at)
    }
    private mutating func forget(_ t: String) { shown[t] = nil; pending[t] = nil; held[t] = nil; lastSent[t] = nil }
}

/// Main Mac: the last command seen from each sub Mac (goes back with the state).
struct MixerAcks {
    private(set) var last: [String: Int] = [:]
    private var order: [String] = []
    mutating func saw(_ who: String, _ seq: Int) {
        guard who.count <= 40, seq > 0 else { return }
        if last[who] == nil {
            order.append(who)
            if order.count > 8 { last[order.removeFirst()] = nil }
        }
        last[who] = max(last[who] ?? 0, seq)
    }
}

/// Meters as one byte per bar: −60…0 dB like the meters are drawn, 0 = silent.
enum MeterBytes {
    static func pack(_ level: Float) -> UInt8 {
        guard level.isFinite, level > 0 else { return 0 }
        let db = 20 * log10(Double(level))
        return UInt8(max(0, min(255, ((db + 60) / 60 * 255).rounded())))
    }
    static func level(_ q: Double) -> Float { q <= 0 ? 0 : Float(pow(10, (min(255, q) / 255 * 60 - 60) / 20)) }
    /// Spectrum: −96…0 dBFS.
    static func packDB(_ db: Float) -> UInt8 { db.isFinite ? UInt8(max(0, min(255, ((db + 96) / 96 * 255).rounded()))) : 0 }
    static func db(_ q: UInt8) -> Float { Float(q) / 255 * 96 - 96 }
}

/// Twenty meter values a second drawn at thirty: each bar moves in a straight line (in dB) from where it is to the new value.
/// The rise and fall themselves are the main Mac's.
struct MeterGlide {
    static let step = 0.05
    private var from: [Double] = [], to: [UInt8] = [], start = 0.0

    mutating func set(_ new: [UInt8], at: Double) {
        if new.count == to.count { from = to.indices.map { value($0, at: at) } } else { from = new.map(Double.init) }
        to = new
        start = at
    }
    mutating func clear() { from = []; to = [] }
    func value(_ i: Int, at: Double) -> Double {
        guard to.indices.contains(i) else { return 0 }
        let p = max(0, min(1, (at - start) / Self.step))
        return from[i] + (Double(to[i]) - from[i]) * p
    }
    func raw(_ i: Int) -> UInt8 { to.indices.contains(i) ? to[i] : 0 }
}

/// Ten times a second at most, sent only when something changed.
struct MixerState: Codable, Sendable {
    struct Row: Codable, Equatable, Sendable { var id: UUID; var kind: String; var audio: Bool }
    struct Out: Codable, Equatable, Sendable { var id: UUID; var name: String; var kind: String }
    struct AUInfo: Codable, Equatable, Sendable { var err: String?; var load = 0, dry = 0, bad = 0, late = 0 }     // %, %, blocks/s, ms
    var gen = 0                         // changes with the list of inputs (the meters are in its order)
    var rows: [Row] = []
    var outs: [Out] = []
    var t: [String: MixFlat] = [:]
    var ack: [String: Int] = [:]
    var pgm: UUID?, pvw: UUID?
    var over: [UUID] = []               // on air as an overlay
    var buses: [Int] = []               // A…G shown in the mixer
    var muteOnly = false, au = false
    var fps = 0.0
    var auInfo: [String: AUInfo] = [:]
    /// Changes with the list of plugins. nil = a main Mac on 3.0.8: no plugin settings and no plugin manager from a sub Mac.
    var lib: Int?
}

/// Twenty times a second: 8 buses × 2 bars, then per input 2 bars and "reaches Master"; the EQ window's spectrum when it is open.
struct MixerFast: Codable, Equatable, Sendable {
    var g: Int
    var m: Data
    var s: Data?
}

struct MixerAsk: Codable, Sendable { var strip = ""; var pre = false }
struct MixerDevice: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var channels: Int }
struct MixerPlugin: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var manufacturer: String }
