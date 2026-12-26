import Foundation
// Two tables, each sent 30-60 minutes late to its own card: no way of wrapping a Delay may let live sound or Program out.
extension KeyedDecodingContainer {      // the app's (InputModel.swift)
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
}
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }

let a = UUID(), a2 = UUID(), b = UUID(), cam = UUID(), cam2 = UUID(), w = UUID(), w2 = UUID(), v = UUID(), dead = UUID(), out = UUID(), other = UUID()
let base: [UUID: DelayNode] = [a: DelayNode(channel: 0), a2: DelayNode(channel: 0), b: DelayNode(channel: 1), cam: DelayNode(), cam2: DelayNode()]
func map(_ more: [UUID: DelayNode], program: DelayProgram = DelayProgram(), preview: UUID? = nil, me2: (base: UUID?, over: [UUID])? = nil, had: Set<UUID> = [], ever: Set<UUID> = [], mixes: Bool = true) -> DelayMap {
    DelayMap(DelayGraph(nodes: base.merging(more) { $1 }, ever: ever), mixes: mixes, program: program, preview: preview, me2: me2, outputs: had)
}

// one input as the source of an output
let rows: [(String, [UUID: DelayNode], DelaySound?)] = [
    ("the Delay itself", [w: DelayNode(channel: 0)], .one(w)),
    ("camera", [w: DelayNode()], nil),
    ("camera with a camera layer", [w: DelayNode(layers: [cam])], nil),
    ("virtual copy of the Delay", [w: DelayNode(original: a)], .one(a)),
    ("Delay as a layer", [w: DelayNode(layers: [cam, a])], .one(a)),
    ("layer in a layer", [w: DelayNode(layers: [w2]), w2: DelayNode(layers: [cam, b])], .one(b)),
    ("layer in a layer in a virtual copy", [w: DelayNode(layers: [v]), v: DelayNode(original: b)], .one(b)),
    ("key from the Delay", [w: DelayNode(key: a)], .one(a)),
    ("key from a virtual copy of it", [w: DelayNode(key: v), v: DelayNode(original: a)], .one(a)),
    ("own layers of a virtual copy", [w: DelayNode(original: cam, layers: [a])], .one(a)),
    ("both Delays", [w: DelayNode(layers: [a, b])], .two),
    ("both, one deeper", [w: DelayNode(layers: [a, w2]), w2: DelayNode(original: b)], .two),
    ("the same Delay twice", [w: DelayNode(layers: [a, v]), v: DelayNode(original: a)], .one(a)),
    // a virtual copy shows the original's own picture, not what lies on it: no Delay in it, so nothing changes
    ("virtual copy of a camera with a Delay on it", [w: DelayNode(original: w2), w2: DelayNode(layers: [a])], nil),
    ("key from a camera with a Delay on it", [w: DelayNode(key: w2), w2: DelayNode(layers: [a])], nil),
    ("inside itself", [w: DelayNode(layers: [w])], nil),
    ("loop without a Delay", [w: DelayNode(layers: [w2]), w2: DelayNode(layers: [w])], nil),
    ("loop with a Delay", [w: DelayNode(layers: [w2]), w2: DelayNode(layers: [w, a])], .one(a)),
    ("virtual copy loop", [w: DelayNode(original: w2), w2: DelayNode(original: w)], nil),
]
for (name, nodes, want) in rows {
    let m = map(nodes)
    // "shows a Delay" (the question before a running output leaves it) goes by the picture, not by the sound option
    for mixes in [true, false] {
        let s = map(nodes, program: DelayProgram(under: [w]), preview: w, me2: (w, []), mixes: mixes)
        let shown: [DelayPicture] = [.input(w), .preview, .me2, .program(0), .clean]
        check(shown.allSatisfy { s.shows($0) == (want != nil) } && !s.shows(.other), "\(name): shows it, option \(mixes)")
    }
    let got = m.sound(.input(w), output: out)
    check(got == want, "\(name): \(String(describing: got)), wanted \(String(describing: want))")
    check(m.sound(.input(w), output: w) == want, "\(name): its own MultiCorder recording")
    check(m.containing.contains(w) == (want != nil), "\(name): the close guard")
    let p = map(nodes, preview: w), e = map(nodes, me2: (w, []))
    check(p.sound(.preview, output: out) == want, "\(name), through Preview")
    check(e.sound(.me2, output: out) == want, "\(name), through ME 2")
    check(map(nodes, me2: (cam, [w])).sound(.me2, output: out) == want, "\(name), over ME 2's Program")
    check(p.sound(.program(0), output: out) == nil, "\(name), only in Preview: an output on Program keeps Master")
    let under = map(nodes, program: DelayProgram(under: [w])), over = map(nodes, program: DelayProgram(under: [cam], overlays: [nil, w]))
    let top = map(nodes, program: DelayProgram(under: [cam], master: [w])), sting = map(nodes, program: DelayProgram(under: [cam], stinger: w))
    check(under.sound(.program(0), output: out) == want && under.sound(.clean, output: out) == want, "\(name), on Program")
    check(under.sound(.overlays, output: out) == nil, "\(name), on Program: not in the overlays' own picture")
    check(over.sound(.program(0), output: out) == want && over.sound(.overlays, output: out) == want, "\(name), Overlay 2")
    check(over.sound(.program(1), output: out) == want, "\(name), Overlay 2, an output without Overlay 1")
    check(over.sound(.program(2), output: out) == nil && over.sound(.clean, output: out) == nil, "\(name), Overlay 2, an output without it")
    check(top.sound(.program(255), output: out) == want && top.sound(.overlays, output: out) == want, "\(name), Master Overlay: every output on Program has it")
    check(top.sound(.clean, output: out) == nil, "\(name), Master Overlay: not on Clean")
    check(sting.sound(.program(255), output: out) == want && sting.sound(.clean, output: out) == nil, "\(name), stinger")
}

// the option (rows above: on). Off, the default: every mix keeps Master as in 3.0.4; an output on an input still sends the Delay's sound
check(!DelayOption.mixesDefault, "the option is off until someone turns it on")
let mixPictures: [DelayPicture] = [.program(0), .program(1), .clean, .overlays, .me2, .preview]
check(mixPictures.allSatisfy(\.isMix) && !DelayPicture.input(a).isMix && !DelayPicture.other.isMix, "what the option is about")
for (name, nodes, want) in rows {
    let all = DelayProgram(under: [w], overlays: [nil, w], stinger: w, master: [w])
    let off = map(nodes, program: all, preview: w, me2: (w, [w]), had: [out], mixes: false)
    for p in mixPictures { check(off.sound(p, output: out) == nil, "\(name), option off, \(p): Master") }
    check(off.sound(.input(w), output: out) == want, "\(name), option off: an output on this input")
    check(off.containing.contains(w) == (want != nil), "\(name), option off: the close guard")
}
let empty = map([:], had: [out], ever: [dead], mixes: false)
check(mixPictures.allSatisfy { empty.sound($0, output: out) == nil }, "option off: an empty Preview or ME 2 off silences nothing")
check(empty.sound(.input(dead), output: out) == .gone, "option off: a removed Delay input is still black and silent")
check(map([w: DelayNode(layers: [a, a2])]).sound(.input(w), output: out).map { $0 == .one(a) || $0 == .one(a2) } ?? false, "two inputs of one channel are one Delay")

// what closing is refused for: everything on the way from the output to the Delay
let g = DelayGraph(nodes: base.merging([w: DelayNode(layers: [v, cam]), v: DelayNode(original: a)]) { $1 })
check(g.find([w]).seen == [w, v, cam, a], "all of a picture's inputs")
check(!g.find([cam]).seen.contains(a), "not the other way round")

// the source goes: silent for an output that showed a Delay, nothing new for the others
let gone: [(String, DelayMap, DelayPicture)] = [
    ("wrapper removed", map([:], had: [out], ever: [dead]), .input(dead)),
    ("camera removed that came after the Delay", map([:], had: [out]), .input(dead)),
    ("original removed", map([w: DelayNode(original: dead)], had: [out], ever: [w, dead]), .input(w)),
    ("Delay layer removed", map([w: DelayNode(layers: [cam, dead])], had: [out], ever: [w, dead]), .input(w)),
    ("Preview empty", map([:], had: [out]), .preview),
    ("Preview's input removed", map([:], preview: dead, had: [out]), .preview),
    ("ME 2 off", map([:], had: [out]), .me2),
    ("ME 2 without a Program, logo still on", map([:], me2: (nil, [cam]), had: [out]), .me2),
]
for (name, m, p) in gone {
    check(m.sound(p, output: out) == .gone, "\(name): silent")
    if name != "wrapper removed" { check(m.sound(p, output: other) == nil, "\(name): an output that never had a Delay stays as it is") }
}
check(map([w: DelayNode(layers: [cam, dead])], had: [out], ever: [w]).sound(.input(w), output: out) == nil, "a removed plain camera in a layer silences nothing")
check(map([:], had: [out]).sound(.input(cam), output: out) == nil, "the operator chose a camera: Master again")
check(map([w: DelayNode(layers: [a, dead])], had: [out], ever: [w, dead]).sound(.input(w), output: out) == .one(a), "one of two Delays removed: the other's sound")
check(map([:]).delayInputs == [a, a2, b], "every Delay is mixed on its own")

// ME 2: what meLayers draws
var me = MEState(), master = MasterState()
me.programID = cam; me.previewID = a
check(me.drawnOver(master: master).isEmpty, "Preview is not in the picture")
me.transitionActive = true
check(me.drawnOver(master: master) == [a], "it is during a transition")
me.transitionActive = false
me.overlays[2].id = b; me.overlays[2].target = 1
check(me.drawnOver(master: master).isEmpty, "an overlay not there yet")
me.overlays[2].alpha = 0.01
master.overlays[1].id = a; master.overlays[1].alpha = 1
me.stinger = StingerState(slot: 1, id: cam2, start: 0, cutMs: 500)
check(Set(me.drawnOver(master: master)) == [a, b, cam2], "overlay, Master Overlay and stinger")

// ME 1: the moment any of a Delay is in the picture its sound goes out, up to the last frame of it
var pgm = MEState(); master = MasterState()
pgm.programID = cam; pgm.previewID = a
let settings = [OverlaySettings](repeating: OverlaySettings(), count: pgm.overlays.count)      // 0.5 s fade
func now(_ p: DelayPicture = .program(0), had: Set<UUID> = []) -> DelaySound? { map([:], program: pgm.drawnParts(master: master), had: had).sound(p, output: out) }
check(now() == nil, "a camera on Program, the Delay in Preview: Master")
pgm.transitionActive = true
check(now() == .one(a) && now(.clean) == .one(a), "transition to the Delay: from its first frame")
pgm.programID = a; pgm.previewID = cam
check(now() == .one(a), "transition away from it: to its last frame")
pgm.transitionActive = false
check(now() == .one(a), "the Delay on Program")
pgm.programID = cam; pgm.previewID = nil
check(now(had: [out]) == nil, "off Program again: Master, never silence")
check(map([:], program: DelayProgram(under: [dead]), had: [out], ever: [dead]).sound(.program(0), output: out) == nil, "a removed Delay on Program silences nothing")
func fades(_ what: String, _ o: WritableKeyPath<MEState, OverlayState>?) {       // nil = Master Overlay 1
    func edit(_ f: (inout OverlayState) -> Void) { if let o { f(&pgm[keyPath: o]) } else { f(&master.overlays[0]) } }
    func alpha() -> Float { o.map { pgm[keyPath: $0].alpha } ?? master.overlays[0].alpha }
    func step() {
        if o != nil { OverlayState.fade(&pgm.overlays, settings, frameDuration: 1.0 / 30) }
        else { OverlayState.fade(&master.overlays, settings, frameDuration: 1.0 / 30) }
        check((now() == .one(a)) == (alpha() > 0), "\(what): its sound exactly while it shows (alpha \(alpha()))")
    }
    edit { $0.id = a; $0.target = 1 }
    check(now() == nil, "\(what): not there yet")
    for _ in 0..<20 { step() }
    check(alpha() == 1, "\(what): in")
    edit { $0.leave(out: (0.5, true), frameDuration: 1.0 / 30) }          // waits for a title's own Out, then goes at once
    for _ in 0..<10 { step() }
    check(alpha() == 1, "\(what): still there while it waits")
    for _ in 0..<20 { step() }
    check(alpha() == 0 && now() == nil, "\(what): out, Master again")
    edit { $0.target = 1; $0.alpha = 1 }
    edit { $0.leave(out: (0, false), frameDuration: 1.0 / 30) }
    for _ in 0..<20 { step() }
    check(alpha() == 0 && now() == nil, "\(what): faded out, Master again")
}
fades("Overlay 3", \.overlays[2])
fades("Master Overlay", nil)
pgm.programID = b; pgm.overlays[0].id = a; pgm.overlays[0].alpha = 1
check(now() == .two && now(.program(1)) == .one(b) && now(.clean) == .one(b), "one Delay over the other: no sound; without that overlay: the other's")

// cost: 60 inputs, eight wrappers, every tick
var many = base
for _ in 0..<50 { many[UUID()] = DelayNode() }
for _ in 0..<8 { many[UUID()] = DelayNode(layers: Array(many.keys.prefix(8)) + [a]) }
let t0 = Date()
for _ in 0..<1000 { _ = DelayMap(DelayGraph(nodes: many), mixes: true, program: DelayProgram(under: [cam, a], overlays: [b, nil, cam], master: [a]), preview: a, me2: (cam, [b]), outputs: []) }
let us = Date().timeIntervalSince(t0) * 1000
print(String(format: "delay map: %.0f µs per tick (60 inputs)", us))
check(us < 1000, "under 1 ms a tick")

print(bad == 0 ? "delayrules: all checks passed" : "delayrules: \(bad) FAILED")
exit(bad == 0 ? 0 : 1)
