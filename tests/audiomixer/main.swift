import Foundation

// Inputs onto the buses (AudioSends.swift) and plugins switched on air (AudioDSP.swift). The Mixer here does what AudioMixer.mix
// does around them: list, silent inputs, mix-minus feeds.
setvbuf(stdout, nil, _IOLBF, 1 << 16)
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }
var seed: UInt64 = 7
func r(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
typealias Buf = UnsafeMutablePointer<Float>
func buf() -> Buf { let p = Buf.allocate(capacity: 8192); p.initialize(repeating: 0, count: 8192); return p }

final class Input {
    let id: UUID
    var gain: Float = 1, muted = false, follows = false, silent = false
    var mask: UInt8 = 1, own: UInt8 = 0, mute: UInt8 = 0, level = [Float](repeating: 1, count: 8)
    var sends = SendMemory()
    var old = [Float](repeating: 0, count: 8) + [Float](repeating: 1, count: 8), oldME2 = -1      // memory of the 3.0.4 mixer
    init(_ id: UUID = UUID()) { self.id = id }
}

final class Mixer {
    let bus = (0..<8).map { _ in buf() }, tmp = buf(), ret = buf()
    var feeds: [UUID: Buf] = [:]
    let sends = AudioSends(maxFrames: 4096)
    func mix(_ inputs: [Input], air: [UUID: Float] = [:], me2: (bus: Int, air: [UUID: Float])? = nil, _ n: Int = 800, _ gen: (Input, Int) -> Float) {
        for b in bus + [ret] + Array(feeds.values) { b.initialize(repeating: 0, count: n * 2) }
        sends.begin()
        for x in inputs {
            sends.saw(x.id, &x.sends)
            if x.silent { continue }
            var pk: Float = 0
            for i in 0..<n { let v = gen(x, i); tmp[i * 2] = v; tmp[i * 2 + 1] = v; pk = max(pk, abs(v)) }
            let w = x.follows ? air[x.id] ?? 0 : 1, g: Float = x.muted ? 0 : x.gain
            var to = SendTarget(fader: g * w, own: (x.muted ? 0 : 1) * w, mask: x.mask, ownMask: x.own, mute: x.mute, level: x.level)
            if let m = me2, x.follows { to.me2Bus = m.bus; to.me2 = g * (m.air[x.id] ?? 0) }
            let ((m0, m1), _) = sends.add(tmp, frames: n, loudest: (pk, pk), id: x.id, memory: &x.sends, to: to, buses: bus)
            if m0 != 0 || m1 != 0 {
                AudioSends.addRamped(tmp, into: ret, n, m0, m1)
                for (id, p) in feeds where id != x.id { AudioSends.addRamped(tmp, into: p, n, m0, m1) }
            }
        }
        sends.endRemoved(frames: n, buses: bus) { t in
            t.end(bus: 0, into: self.ret, frames: n)
            for (id, p) in self.feeds where id != t.id { t.end(bus: 0, into: p, frames: n) }
        }
    }
    func peak(_ p: Buf, _ n: Int = 800) -> Float { (0..<n * 2).map { abs(p[$0]) }.max()! }
}

/// The mixer of 3.0.4, for the blocks in which no routing changes.
func oldMix(_ inputs: [Input], bus: [Buf], _ n: Int, _ gen: (Input, Int) -> Float) {
    let tmp = Buf.allocate(capacity: n * 2), own = Buf.allocate(capacity: n * 2); defer { tmp.deallocate(); own.deallocate() }
    for b in bus { b.initialize(repeating: 0, count: n * 2) }
    for x in inputs {
        for i in 0..<n { let v = gen(x, i); tmp[i * 2] = v; tmp[i * 2 + 1] = v }
        let target: Float = x.muted ? 0 : x.gain, g0 = x.old[0], step = (target - g0) / Float(n), mine = x.own & x.mask
        if mine != 0 {
            let t2: Float = x.muted ? 0 : 1, o0 = x.old[1], os = (t2 - o0) / Float(n)
            for i in 0..<n { let g = o0 + os * Float(i); own[i * 2] = tmp[i * 2] * g; own[i * 2 + 1] = tmp[i * 2 + 1] * g }
            x.old[1] = t2
        } else { x.old[1] = 0 }
        for i in 0..<n { let g = g0 + step * Float(i); tmp[i * 2] = tmp[i * 2] * g; tmp[i * 2 + 1] = tmp[i * 2 + 1] * g }
        x.old[0] = target
        for b in 0..<8 where x.mask & UInt8(1 << b) != 0 {
            let dst = bus[b], src = mine & UInt8(1 << b) != 0 ? own : tmp
            let s1: Float = (b == 0 ? 1 : x.level[b]) * (x.mute & UInt8(1 << b) != 0 ? 0 : 1), s0 = x.old[8 + b]
            if s0 == 1 && s1 == 1 { for i in 0..<(n * 2) { dst[i] += src[i] } } else {
                let ss = (s1 - s0) / Float(n)
                for i in 0..<n { let g = s0 + ss * Float(i); dst[i * 2] += src[i * 2] * g; dst[i * 2 + 1] += src[i * 2 + 1] * g }
            }
            x.old[8 + b] = s1
        }
    }
}

// 1. same routing: faders, mutes, send levels move, the sound is the one of 3.0.4 bit for bit
do {
    let m = Mixer(), ref = (0..<8).map { _ in buf() }
    let ins = (0..<16).map { k -> Input in
        let x = Input(); x.mask = UInt8(1 | (k * 37) & 0xFE); x.own = UInt8((k * 11) & 0xFE)
        for b in 1..<8 { x.level[b] = Float((b + k) % 5) / 4 }
        return x
    }
    var t = 0, bad = 0
    for k in 0..<600 {
        let n = [800, 801, 480, 1600][k % 4]
        if k % 3 == 0 { let x = ins[r(16)]; x.gain = Float(r(10)) / 9; x.muted = r(4) == 0; x.level[1 + r(7)] = Float(r(5)) / 4; x.mute = UInt8(r(256)) & x.mask }
        let g: (Input, Int) -> Float = { x, i in Float(sin(Double(t + i) * 0.05 + Double(x.mask))) * 0.05 }
        m.mix(ins, n, g); oldMix(ins, bus: ref, n, g); t += n
        if k > 0 { for b in 0..<8 where memcmp(m.bus[b], ref[b], n * 8) != 0 { bad += 1 } }
    }
    check(bad == 0, "same routing: 600 blocks x 8 buses bit for bit as 3.0.4 (\(bad) differ)")
}

// 2. routing, own level, mute, ME 2 changed at random while a tone sounds: no step larger than the tone's own
do {
    let m = Mixer(), x = Input(); x.follows = true
    var t = 0, last = [Float](repeating: 0, count: 9), worst: Float = 0
    for k in 0..<3000 {
        if k % 2 == 0 { x.mask = UInt8(r(256)); x.own = UInt8(r(256)) & 0xFE; x.mute = r(3) == 0 ? UInt8(r(256)) : 0; x.muted = r(8) == 0; x.level[r(8)] = Float(r(5)) / 4 }
        m.mix([x], air: [x.id: r(6) == 0 ? 0 : 1], me2: r(2) == 0 ? nil : (1 + r(3), [x.id: 1])) { _, i in Float(0.5 * sin(Double(t + i) * 2 * .pi * 200 / 48000)) }
        t += 800
        for (b, p) in (m.bus + [m.ret]).enumerated() { for i in 0..<800 { worst = max(worst, abs(p[i * 2] - last[b])); last[b] = p[i * 2] } }
    }
    // 0.0131 = the tone, twice that when ME 2 and the send cross, + the ramps (1/800 per sample)
    check(worst < 0.03, "random routing, own level, mutes, ME 2: largest step \(worst) (< 0.03; a click is up to 0.5)")
}

// 3. silent (paused, not primed) while it was changed: nothing at the old place, not even one block
do {
    func one(_ what: String, _ change: (Input) -> Void, quiet: (Mixer) -> [Buf], heard: (Mixer) -> [Buf] = { _ in [] }, me2 before: Int? = nil, _ after: Int? = nil, own: UInt8 = 0) {
        let m = Mixer(), x = Input(), y = Input(), g: (Input, Int) -> Float = { i, _ in i === x ? 0.5 : 0 }
        m.feeds[y.id] = buf(); x.own = own; x.follows = before != nil; if own != 0 { x.mask = own }
        let me: (Int?) -> (bus: Int, air: [UUID: Float])? = { b in b.map { ($0, [x.id: 1]) } }
        for _ in 0..<3 { m.mix([x, y], air: [x.id: 1], me2: me(before), 800, g) }
        x.silent = true; for _ in 0..<2 { m.mix([x, y], air: [x.id: 1], me2: me(before), 800, g) }
        change(x); m.mix([x, y], air: [x.id: 1], me2: me(after), 800, g)
        x.silent = false; m.mix([x, y], air: [x.id: 1], me2: me(after), 800, g)
        let q = quiet(m).map { m.peak($0) }.max()!, h = heard(m).map { m.peak($0) }.min() ?? 1
        check(q == 0 && h > 0.2, "silent, \(what), sounds again: old place \(q) (0), new place \(h)")
    }
    one("moved from Master to A", { $0.mask = 2 }, quiet: { [$0.bus[0], $0.ret] + Array($0.feeds.values) }, heard: { [$0.bus[1]] })
    one("moved from A to B (own level)", { $0.mask = 4 }, quiet: { [$0.bus[1], $0.bus[0], $0.ret] }, heard: { [$0.bus[2]] }, own: 2)
    one("muted", { $0.muted = true }, quiet: { $0.bus + [$0.ret] + Array($0.feeds.values) })
    one("fader to 0", { $0.gain = 0 }, quiet: { $0.bus + [$0.ret] })
    one("muted on Master only", { $0.mute = 1 }, quiet: { [$0.bus[0], $0.ret] })
    one("ME 2 from bus B to C", { _ in }, quiet: { [$0.bus[2]] }, heard: { [$0.bus[3]] }, me2: 2, 3)
    one("ME 2 off", { _ in }, quiet: { [$0.bus[2]] }, heard: { [$0.bus[0]] }, me2: 2, nil)
}

// 4. removed, or replaced under the same id, while it sounds: glides out below its own peak, in the mix-minus feeds too, and no click
do {
    for replaced in [false, true] {
        var over: Float = 0, step: Float = 0, own: Float = 0, left: Float = 0, at = 0.0
        for hz in [100.0, 330, 797, 1000, 3000, 6000, 10000, 15000, 20000] {
            for ph in 0..<32 {
                let m = Mixer(), x = Input(), y = Input(); y.gain = 0; x.mask = 3; x.own = 2
                m.feeds[y.id] = buf(); m.feeds[x.id] = buf()
                func v(_ i: Int) -> Float { Float(0.5 * sin(Double(i) * 2 * .pi * hz / 48000 + Double(ph) * .pi / 16)) }
                for k in 0..<3 { m.mix([x, y]) { i, f in i === x ? v(k * 800 + f) : 0 } }
                let z = Input(x.id); z.gain = 0; z.mask = 3
                let last = v(2399), slope = v(2399) - v(2398)
                m.mix(replaced ? [z, y] : [y]) { _, _ in 0 }
                for p in [m.bus[0], m.bus[1], m.ret, m.feeds[y.id]!] {
                    let pk = m.peak(p); if pk > over { over = pk; at = hz }
                    if hz < 1100 { step = max(step, abs(p[0] - last - slope) / 0.5) }      // it goes on where it was, at the slope it had
                    left = max(left, (480..<1600).map { abs(p[$0]) }.max()!)
                }
                own = max(own, m.peak(m.feeds[x.id]!))
                m.mix(replaced ? [z, y] : [y]) { _, _ in 0 }; left = max(left, m.peak(m.bus[0]))
            }
        }
        let what = replaced ? "replaced" : "removed"
        check(over <= 0.5001, "\(what), 100 Hz-20 kHz at 0.5: loudest of the glide \(over) (at \(at) Hz)")
        check(step < 0.15, "\(what), up to 1 kHz: largest step off its own course \(step) of the level (a hard end is 1)")
        check(left == 0, "\(what): silent after 5 ms (\(left))")
        check(own == 0, "\(what): nothing in its own mix-minus feed (\(own))")
    }
}

// 5. plugins: steady = every block the same as one long run; switched = no step
do {
    func set(_ k: Int) -> AudioFX {
        var f = AudioFX(); f.eqOn = k & 1 != 0; f.eq.band1.gain = 6; f.compOn = k & 2 != 0; f.compThreshold = -30
        f.gateOn = k & 4 != 0; f.gateThreshold = -35; f.denoiseOn = k & 8 != 0; return f
    }
    let b = buf()
    var worst: Float = 0, tone: Float = 0
    let d = InputDSPState(); var t = 0, prev: [Float] = []
    for k in 0..<600 {
        let f = set(k < 100 ? 0 : k / 5 * 7 % 8)      // noise reduction has its own test
        for i in 0..<800 { let v = Float(0.5 * sin(Double(t) * 2 * .pi * 100 / 48000)); t += 1; b[i * 2] = v; b[i * 2 + 1] = v }
        d.process(f, b, frames: 800)
        for i in 0..<800 {
            prev.append(b[i * 2]); if prev.count > 2 { prev.removeFirst() }
            if prev.count == 2 { if k < 100 { tone = max(tone, abs(prev[1] - prev[0])) } else { worst = max(worst, abs(prev[1] - prev[0])) } }
        }
    }
    check(worst < tone * 3, "EQ, compressor, gate switched 100 times: largest step \(worst), the tone's own \(tone) (EQ +6 dB doubles it)")
    let one = InputDSPState(), many = InputDSPState(), a = buf(), c = buf(); var same = true
    for i in 0..<3200 { let v = Float(r(2000) - 1000) / 2500; a[i] = v; c[i] = v }
    one.process(set(15), a, frames: 1600)
    for k in 0..<4 { many.process(set(15), c + k * 800, frames: 400) }
    for i in 0..<3200 where a[i] != c[i] { same = false }
    check(same, "plugins on, nothing changed: block size makes no difference, bit for bit")
    let p = InputDSPState(); var off = AudioFX(); off.channelMode = 1; var right = AudioFX(); right.channelMode = 2
    for i in 0..<800 { b[i * 2] = 0.5; b[i * 2 + 1] = 0 }; p.process(off, b, frames: 800)
    for i in 0..<800 { b[i * 2] = 0.5; b[i * 2 + 1] = 0 }; p.process(right, b, frames: 800, goesOn: false)
    check((0..<1600).allSatisfy { b[$0] == 0 }, "left -> right channel while silent: nothing of the left channel when it sounds again")
}

// 6. fade to black: the level comes once per picture (1 s at 30 fps), blocks of 10 ms (audio clock) or one picture. No staircase.
do {
    for n in [480, 1600] {
        var f = BlackFade(); let b = buf(), quiet = buf(); var worst: Float = 0, old: Float = 0, before = [Float](repeating: 0, count: 6), ref = before, t = 0, end: Float = 1, back: Float = 0
        // 5th difference: 0.3 x 337 Hz has next to none, a step of the level has
        func d5(_ v: [Float]) -> Float { abs(v[5] - 5 * v[4] + 10 * v[3] - 10 * v[2] + 5 * v[1] - v[0]) }
        for k in 0..<(48000 * 5 / n) {
            let tick = k * n / 1600, level = min(1, max(0, Float(tick < 75 ? tick - 15 : 135 - tick) / 30))
            for i in 0..<n { let v = Float(0.3 * sin(Double(t) * 2 * .pi * 337 / 48000)); t += 1; b[i * 2] = v; b[i * 2 + 1] = v }
            for i in 0..<n { ref.removeFirst(); ref.append(b[i * 2] * (1 - level)); if k > 0 { old = max(old, d5(ref)) } }
            f.apply({ $0 == 0 ? b : quiet }, frames: n) { $0 == 0 ? 1 - level : 1 }
            for i in 0..<n { before.removeFirst(); before.append(b[i * 2]); if k > 0 { worst = max(worst, d5(before)) } }
            if tick == 60 { end = min(end, (0..<n * 2).map { abs(b[$0]) }.max()!) }
            if tick == 145 { back = max(back, (0..<n * 2).map { abs(b[$0]) }.max()!) }
        }
        check(worst < old / 50 && end == 0 && back > 0.299, "fade to black, blocks of \(n): roughness \(worst), as a staircase (3.0.4) \(old); black = \(end), back = \(back)")
    }
}

// 7. a cut to a file that runs already does not stop its sound; one that was just started, paused or restarted waits
do {
    var s = SteadySource()
    check(!s.needsNoHold(0, generation: 0), "never read: held before a cut")
    s.read(480, of: 480, block: -2, generation: 3)
    check(!s.needsNoHold(-1, generation: 3), "one block only (what a restart left over): held")
    for b in -1...7 { s.read(480, of: 480, block: b, generation: 3) }
    check(s.needsNoHold(8, generation: 3), "100 ms read in full: not held")
    check(!s.needsNoHold(8, generation: 4), "restarted, paused or moved since: held")
    check(!s.needsNoHold(9, generation: 3), "not read in the last block: held")
    s.read(100, of: 480, block: 8, generation: 3)
    check(!s.needsNoHold(9, generation: 3), "ran dry: held")
}

// 8. an output that comes back to a Delay under black
do {
    var g = OutputGains(); let o = UUID()
    g.next(); _ = g.start(o, 1); g.next()
    check(g.start(o, 0.5) == 1, "Delay output: the ramp starts at the last block's gain")
    for _ in 0..<5 { g.next() }
    check(g.start(o, 0) == 0, "Delay output back under black: starts at black, no block gets through")
}

// 9. an input that stops at full level (paused, restarted, moved: its buffer is empty) glides out
do {
    let m = Mixer(), x = Input(); var last: Float = 0
    for k in 0..<3 { m.mix([x]) { _, i in Float(0.5 * sin(Double(k * 800 + i) * 2 * .pi * 337 / 48000 + 0.7)) } }
    last = m.bus[0][1598]; x.silent = true; m.mix([x]) { _, _ in 0 }
    check(abs(m.bus[0][0] - last) < 0.03 && m.peak(m.bus[0]) <= 0.5 && abs(m.bus[0][700]) == 0, "stopped while it sounds: goes on from \(last) at \(m.bus[0][0]), silent after 5 ms")
    m.mix([x]) { _, _ in 0 }; check(m.peak(m.bus[0]) == 0, "and stays silent")
}

// 10. a cut away fades out in its own block: nothing after it
do {
    for own in [UInt8(0), 0xFF] {
        let m = Mixer(), x = Input(); x.follows = true; x.own = own
        let g: (Input, Int) -> Float = { _, _ in 0.5 }
        for _ in 0..<3 { m.mix([x], air: [x.id: 1], 800, g) }
        let before = m.peak(m.bus[0])
        m.mix([x], air: [x.id: 0], 800, g); let fade = m.peak(m.bus[0])
        x.silent = true; m.mix([x], air: [x.id: 0], 800, g)
        check(before == 0.5 && fade > 0.4 && m.peak(m.bus[0]) == 0 && m.peak(m.ret) == 0, "cut away\(own == 0 ? "" : ", own sends"): silent after its fade (\(m.peak(m.bus[0])))")
    }
}

cutChecks()

print(failures == 0 ? "audiomixer: all checks passed" : "audiomixer: \(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
