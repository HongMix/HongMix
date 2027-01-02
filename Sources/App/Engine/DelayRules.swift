import Foundation

// After 3.0.4: which Delay (Replay A / B in Delay mode) a picture contains, however it is wrapped, and what an output that
// takes it may send. Two tables, each sent late on its own card: live picture or sound there lets players cheat.
// Plain rules, no engine (tests/delayrules).

/// One input as far as this goes.
struct DelayNode {
    var channel: Int? = nil         // it is Replay A (0) / B (1) in Delay mode
    var original: UUID? = nil       // a virtual input: shows the original's own picture, without the original's layers
    var key: UUID? = nil            // Fill & Key: the input its key comes from (that input's own picture too)
    var layers: [UUID] = []         // visible layers, MultiLayout boxes, Virtual Set parts: with everything in them
}

/// What an output sends as its sound instead of the live Master.
enum DelaySound: Equatable {
    case one(UUID)                  // the sound of this Delay input
    case two                        // both Delays in one picture: which sound is right nobody knows, so none
    case gone                       // what it showed is no more: black and silent, on every bus
}

/// The picture an output takes. `program`: with these overlay channels left off (bit 0 = Overlay 1); `clean`: without all that
/// lies on it; `overlays`: only that, on transparent; `other`: MultiView.
enum DelayPicture: Hashable {
    case input(UUID), preview, me2, program(UInt8), clean, overlays, other
    /// Put together on a switcher, not one input: DelayOption decides.
    var isMix: Bool {
        switch self {
        case .input, .other: return false
        default: return true
        }
    }
    /// Made from ME 1. The sound rule is the same, but nothing is remembered: when the Delay leaves Program, Master is back.
    var fromProgram: Bool {
        switch self {
        case .program, .clean, .overlays: return true
        default: return false
        }
    }
}

/// What ME 1 draws now, in the parts its outputs can leave off.
struct DelayProgram {
    var under: [UUID] = []          // Program, and Preview while a transition runs
    var overlays: [UUID?] = []      // by channel, nil = not in the picture
    var stinger: UUID? = nil
    var master: [UUID] = []         // Master Overlays
}

/// Outputs on Master that show a mix (Program and what is made from it, ME 2, Preview) with a Delay in it: off = Master, the
/// operator's own mix, as in 3.0.4 and before; on = only the Delay's sound. An output set to an input always sends the Delay's.
enum DelayOption {
    static let mixesDefault = false
}

struct DelayGraph {
    var nodes: [UUID: DelayNode]
    /// Inputs that were or contained a Delay since the project was opened, also removed ones.
    var ever: Set<UUID> = []

    struct Found: Equatable {
        var delays: [Int: UUID] = [:]       // channel → the input that shows it
        var lost = false                    // something in it that had a Delay does not exist any more
        var seen: Set<UUID> = []            // every input the picture uses, the roots included
    }

    /// Everything in these pictures. An input inside itself is looked at once.
    func find(_ roots: [UUID]) -> Found {
        var f = Found(), own = Set<UUID>(), whole = Set<UUID>()
        var stack = roots.map { (id: $0, whole: true) }
        while let (id, all) = stack.popLast() {
            f.seen.insert(id)
            guard let n = nodes[id] else { if ever.contains(id) { f.lost = true }; continue }
            if own.insert(id).inserted {
                if let c = n.channel, f.delays[c] == nil { f.delays[c] = id }
                if let o = n.original { stack.append((o, false)) }
            }
            if all, whole.insert(id).inserted {
                if let k = n.key { stack.append((k, false)) }
                for l in n.layers { stack.append((l, true)) }
            }
        }
        return f
    }
}

/// The answers for every picture an output can take, made once per tick (audio clock and outputs only look up).
struct DelayMap {
    private struct Answer { var sound: DelaySound?; var lost: Bool }
    private var answers: [DelayPicture: Answer] = [:]
    /// The Delay of channel A / B in one part of ME 1's picture.
    private struct Part {
        var a: UUID?, b: UUID?
        static func + (l: Part, r: Part) -> Part { Part(a: l.a ?? r.a, b: l.b ?? r.b) }
        var sound: DelaySound? { a != nil && b != nil ? .two : (a ?? b).map { .one($0) } }
    }
    private let under: Part, stinger: Part, master: Part
    private let overlays: [Part]
    private let ever: Set<UUID>
    private let mixes: Bool
    /// Outputs that showed a Delay since the project was opened.
    var outputs: Set<UUID>
    let graph: DelayGraph
    /// Every input that is a Delay (their sound must be mixed on its own).
    let delayInputs: Set<UUID>
    /// Every input that is or contains one now.
    private(set) var containing: Set<UUID> = []

    /// `mixes`: DelayOption. `me2`: nil = ME 2 is off; `base` its Program, `over` all else in its picture.
    init(_ g: DelayGraph, mixes: Bool, program: DelayProgram, preview: UUID?, me2: (base: UUID?, over: [UUID])?, outputs: Set<UUID>) {
        graph = g; ever = g.ever; self.mixes = mixes; self.outputs = outputs
        func part(_ ids: [UUID]) -> Part {
            if ids.isEmpty { return Part() }
            let d = g.find(ids).delays
            return Part(a: d[0], b: d[1])
        }
        under = part(program.under); master = part(program.master)
        stinger = part(program.stinger.map { [$0] } ?? [])
        overlays = program.overlays.map { part($0.map { [$0] } ?? []) }
        delayInputs = Set(g.nodes.filter { $0.value.channel != nil }.keys)
        func answer(_ base: UUID?, _ over: [UUID]) -> Answer {
            let f = g.find((base.map { [$0] } ?? []) + over)
            let sound: DelaySound? = f.delays.count > 1 ? .two : f.delays.values.first.map { .one($0) }
            return Answer(sound: sound, lost: f.lost || base == nil || g.nodes[base!] == nil)
        }
        for (id, n) in g.nodes {
            // most inputs are just a camera: nothing to follow
            let a = n.channel == nil && n.original == nil && n.key == nil && n.layers.isEmpty ? Answer(sound: nil, lost: false) : answer(id, [])
            if a.sound != nil { containing.insert(id) }
            answers[.input(id)] = a
        }
        answers[.preview] = answer(preview, [])
        answers[.me2] = me2.map { answer($0.base, $0.over) } ?? Answer(sound: nil, lost: true)
    }

    /// nil = nothing to do with a Delay: the output works as always.
    func sound(_ p: DelayPicture, output: UUID) -> DelaySound? {
        p.isMix && !mixes ? nil : contained(p, output: output)
    }

    /// A Delay is in this picture now, whatever sound goes with it.
    func shows(_ p: DelayPicture) -> Bool {
        switch contained(p, output: nil) { case .one?, .two?: return true; default: return false }
    }

    private func contained(_ p: DelayPicture, output: UUID?) -> DelaySound? {
        let had = output.map(outputs.contains) ?? false
        switch p {
        case .other: return nil
        case .clean: return under.sound
        case .overlays: return overlays.reduce(master, +).sound
        case .program(let off):
            var all = under + stinger + master
            for (i, o) in overlays.enumerated() where off & (UInt8(1) << UInt8(i)) == 0 { all = all + o }
            return all.sound
        case .input, .preview, .me2: break
        }
        guard let a = answers[p] else {     // an input that does not exist
            if case .input(let id) = p, ever.contains(id) || had { return .gone }
            return nil
        }
        return a.sound ?? (a.lost && had ? .gone : nil)
    }
}

extension MEState {
    /// Everything drawn over this ME's Program now (what SwitcherEngine.meLayers puts together).
    func drawnOver(master: MasterState) -> [UUID] {
        var ids = (overlays + master.overlays).filter { $0.alpha > 0 }.compactMap(\.id)
        if transitionActive, let p = previewID { ids.append(p) }
        if let s = stinger { ids.append(s.id) }
        if let u = under, u.stays { ids.append(u.id) }        // drawn below, but just as visible
        return ids
    }

    /// The same for ME 1, in its parts.
    func drawnParts(master: MasterState) -> DelayProgram {
        DelayProgram(under: [programID, transitionActive ? previewID : nil, under.flatMap { $0.stays ? $0.id : nil }].compactMap { $0 },
                     overlays: overlays.map { $0.alpha > 0 ? $0.id : nil }, stinger: stinger?.id,
                     master: master.overlays.filter { $0.alpha > 0 }.compactMap(\.id))
    }
}
