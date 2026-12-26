import Foundation
import Accelerate

// How an input's sound gets onto the buses: fader, sends with their own level, ME 2's bus, and the end of a removed input.
// Every change ramps over one block (no clicks). Pure logic, no app types (tests/audiomixer compiles this file alone with MixEffects.swift).

/// Where one input's gains stood in the last block it was really mixed in. Mixing thread.
struct SendMemory {
    var fader: Float = 0
    var own: Float = 0                                  // level of the sends without the fader
    var me2: Float = 0
    var me2Bus = -1                                     // the bus `me2` went to
    var sends = SIMD8<Float>(repeating: 1)              // per bus
    var ownMask: UInt8 = 0                              // buses whose send took its own level
    var mask: UInt8 = 0                                 // buses it was sent to
    var block = -1                                      // that block's number
    var seen = false                                    // this source was in the mixer's list before

    var silent: Bool { fader == 0 && own == 0 && me2 == 0 }

    /// Mixed in the block just before `now`. If not (paused, not primed, waiting for lip sync, off air), its old levels are history:
    /// it was taken off a bus or muted meanwhile, and must not come back there for a block at the level it had.
    func continues(_ now: Int) -> Bool { block == now - 1 }
}

/// Where an input goes in this block.
struct SendTarget {
    var fader: Float                    // channel fader with mute, Audio Auto and ducking
    var own: Float                      // the same without the fader (sends with their own level)
    var me2Bus = -1, me2: Float = 0     // ME 2's bus and this input's gain there
    var mask: UInt8                     // buses it is on
    var ownMask: UInt8 = 0
    var mute: UInt8 = 0                 // muted on these buses only
    var level: [Float]                  // send level per bus (Master: always the fader only)
    var guest = false                   // a remote guest: never in the guests' common return
}

/// The end of what an input put on the buses. One that is removed (or replaced) while it sounds stopped at full level, a click:
/// its sound glides to 0 from here instead, in 5 ms, never louder than it was. Nothing of the removed input is touched for it.
struct SendTail {
    let id: UUID, guest: Bool
    private var last = SIMD16<Float>(repeating: 0), before = SIMD16<Float>(repeating: 0), peak = SIMD16<Float>(repeating: 0)
    private(set) var sounds = false
    init(id: UUID, guest: Bool = false) { self.id = id; self.guest = guest }

    /// `p` = the last two frames, interleaved stereo; `loudest` = the block's peak left and right.
    mutating func note(bus b: Int, _ p: UnsafePointer<Float>, gain: Float, loudest: (Float, Float)) {
        let l = b * 2, r = l + 1
        before[l] += p[0] * gain; before[r] += p[1] * gain
        last[l] += p[2] * gain; last[r] += p[3] * gain
        peak[l] += loudest.0 * abs(gain); peak[r] += loudest.1 * abs(gain)
        sounds = true
    }

    static let frames = 240
    private static let turn: Float = 12                 // samples: how fast the slope dies away
    private static let reach: Float = turn / 2.7182818   // most of t·e^(−t/turn)

    /// Goes on where the sound stopped, at the slope it had, down to 0.
    func end(bus b: Int, into dst: UnsafeMutablePointer<Float>, frames n: Int) {
        for c in 0..<2 {
            let k = b * 2 + c, v = last[k], top = max(peak[k], abs(v))
            // the slope of treble is steep: held so that the glide stays under the block's own peak
            let slope = min((top - v) / Self.reach, max(-(top + v) / Self.reach, v - before[k]))
            if v == 0 && slope == 0 { continue }
            for i in 0..<min(n, Self.frames) {
                let t = Float(i + 1), x = t / Float(Self.frames)
                dst[i * 2 + c] += (v + slope * t * expf(-t / Self.turn)) * (1 - x * x * (3 - 2 * x))
            }
        }
    }
}

/// Fade to black on the buses. Its level comes once per picture (1/30 of the way at 30 fps): set at once it was a staircase,
/// a faint crackle all through the fade. Each block now ramps from the level the last one ended at.
struct BlackFade {
    private var last = SIMD8<Float>(repeating: 1)

    mutating func apply(_ buses: (Int) -> UnsafeMutablePointer<Float>, frames n: Int, gain: (Int) -> Float) {
        guard n > 0 else { return }
        for b in 0..<8 {
            let g0 = last[b], g1 = gain(b)
            if g0 == 1 && g1 == 1 { continue }
            last[b] = g1
            Self.ramp(buses(b), n, g0, g1)
        }
    }

    static func ramp(_ p: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float) {
        let step = (g1 - g0) / Float(n)
        for i in 0..<n {
            let g = i == n - 1 ? g1 : g0 + step * Float(i + 1)
            p[i * 2] *= g; p[i * 2 + 1] *= g
        }
    }
}

/// Fade to black on what goes to audio devices (option `ftbAudioDevices`): they get their block in the mix, before the fade, so the
/// level is the last block's (one picture later). Mixing thread.
struct DeviceFade {
    static let key = "ftbAudioDevices"
    private var last = SIMD8<Float>(repeating: 1), level = SIMD8<Float>(repeating: 1)

    mutating func set(_ gain: (Int) -> Float) { for b in 0..<8 { level[b] = gain(b) } }

    /// The block of bus `b` as the device gets it; the bus itself is not touched. Every block, also without a device on it.
    mutating func block(_ b: Int, _ src: UnsafeMutablePointer<Float>, frames n: Int, scratch: UnsafeMutablePointer<Float>, on: Bool) -> UnsafeMutablePointer<Float> {
        let g0 = last[b], g1 = on ? level[b] : 1
        last[b] = g1
        if (g0 == 1 && g1 == 1) || n <= 0 { return src }
        scratch.update(from: src, count: n * 2)
        BlackFade.ramp(scratch, n, g0, g1)
        return scratch
    }
}

/// Which aux buses go into the guests' common return (and into each mix-minus) with Master: not one with a guest on it (all guests would hear that voice back, and it
/// cannot be taken out of a bus), nor ME 2's. After its last guest it stays out for 2 s: a reverb on the bus still has the voice. Mixing thread.
struct ReturnBuses {
    static let after: Int32 = 96000
    private var left = SIMD8<Int32>(repeating: 0)
    private var last = SIMD8<Float>(repeating: 0)

    mutating func begin(frames n: Int) { for b in 0..<8 where left[b] > 0 { left[b] -= Int32(min(n, 48000)) } }
    mutating func guest(on mask: UInt8) { for b in 0..<8 where mask & UInt8(1 << b) != 0 { left[b] = Self.after } }

    /// The ramp of bus `b` into the return; `send` = its level in Master now.
    mutating func ramp(_ b: Int, send: Float, me2Bus: Int?) -> (from: Float, to: Float) {
        let to = left[b] > 0 || b == me2Bus ? 0 : send
        defer { last[b] = to }
        return (last[b], to)
    }
}

/// The gain an output's own sound (a Delay) had in the block before, per output. Mixing thread.
struct OutputGains {
    private var last: [UUID: (gain: Float, block: Int)] = [:]
    private var block = 0
    init() { last.reserveCapacity(64) }

    /// Before the outputs of a block.
    mutating func next() { block &+= 1 }

    /// Where the ramp to `g` starts. An output that did not have such a sound in the last block starts at `g`: its old gain is
    /// history (back on a Delay under black it let one block through).
    mutating func start(_ output: UUID, _ g: Float) -> Float {
        let was = last[output]
        last[output] = (g, block)
        guard let was, was.block == block - 1 else { return g }
        return was.gain
    }
}

/// A file's sound put back by `frames` (lip sync): that much exactly. It was judged again on the picture of the next tick: where a clip's
/// pictures come one tick early now and then, that one said "in sync", nothing was moved, and 0.2 s later came the next hole. Mixing thread.
struct SyncWait {
    private var left = 0, over = false
    enum Act: Equatable { case none, wait, skip(Int) }
    mutating func start(_ frames: Int) { left = max(0, frames); over = false }
    mutating func cancel() { left = 0; over = false }
    /// A block that is not primed: wait it out, or go on after leaving out what was waited too long.
    mutating func block(_ n: Int) -> Act {
        if left > 0 { left -= n; over = left <= 0; return .wait }
        guard over else { return .none }
        defer { over = false; left = 0 }
        return .skip(-left)
    }
}

/// What one input puts into a feed of its own (headphone solo, its ISO recording): switched on and off over one block, and when it stops
/// at full level (removed, replaced, paused) it glides out like on the buses (SendTail). Mixing thread, nothing allocated after init.
struct FeedTails {
    private var now: [SendTail] = [], last: [SendTail] = []
    init() { now.reserveCapacity(128); last.reserveCapacity(128) }

    /// Before the inputs of a block.
    mutating func begin() { swap(&now, &last); now.removeAll(keepingCapacity: true) }

    func sounded(_ id: UUID) -> Bool { last.contains { $0.id == id } }

    /// `buf` went in at `gain` at the block's end.
    mutating func note(_ id: UUID, _ buf: UnsafePointer<Float>, frames n: Int, loudest: (Float, Float)) {
        guard n > 1, now.count < now.capacity else { return }
        var t = SendTail(id: id)
        t.note(bus: 0, buf + (n - 2) * 2, gain: 1, loudest: loudest)
        now.append(t)
    }

    /// Solo: `buf` into `dst`, ramped when `on` changed.
    mutating func add(_ id: UUID, _ buf: UnsafePointer<Float>, into dst: UnsafeMutablePointer<Float>, frames n: Int, on: Bool, loudest: (Float, Float)) {
        let was = sounded(id)
        if !on && !was { return }
        AudioSends.addRamped(buf, into: dst, n, was ? 1 : 0, on ? 1 : 0)
        if on { note(id, buf, frames: n, loudest: loudest) } else { ended(id) }
    }
    private mutating func ended(_ id: UUID) { last.removeAll { $0.id == id } }

    /// After the inputs: whoever was in the last block and is not in this one, or gave its place to another source.
    func end(replaced: (UUID) -> Bool, frames n: Int, into dst: (UUID) -> UnsafeMutablePointer<Float>?) {
        for t in last where replaced(t.id) || !now.contains(where: { $0.id == t.id }) {
            if let p = dst(t.id) { t.end(bus: 0, into: p, frames: n) }
        }
    }
}

/// Whether a file's sound was already running (read in full, off air too) up to the block before this one. Mixing thread.
struct SteadySource {
    private var block = -9, generation: UInt64 = 0, frames = 0
    /// So much in a row, or it does not count: what is left of the old sound after a restart is less.
    static let enough = 4800

    mutating func read(_ got: Int, of n: Int, block b: Int, generation g: UInt64) {
        frames = got == n ? (block == b - 1 && generation == g ? min(frames + n, 1 << 20) : n) : 0
        block = got == n ? b : -9
        generation = g
    }

    /// The hold before a cut lets a file that has just been started fill its buffer. One that runs already must not be held: its sound
    /// stood still for a block or more while its picture went on, came on air that much late, and was put back with an audible
    /// jump 0.7 s later. A pause, seek or restart clears the buffer (`generation`): held again.
    /// Kept in step off air (`error`, smoothed, s): goes on at a cut as it is. As far off as it may be on air too: at 24 and 25 fps it is
    /// often 5 to 8 ms, and was put right at the cut, with a hole.
    static func inStep(_ error: Double, frames n: Int) -> Bool { abs(error) <= max(0.005, Double(n) / 96000) }

    func needsNoHold(_ now: Int, generation g: UInt64) -> Bool { block == now - 1 && generation == g && frames >= Self.enough }
}

/// Mixing thread only, nothing allocated after init (`level` arrays come from the input).
final class AudioSends {
    static let busCount = 8
    private let ownBuf: UnsafeMutablePointer<Float>     // an input before its channel fader
    private var tails: [SendTail] = [], lastTails: [SendTail] = []       // this block, the last one
    private var newSources: [UUID] = [], mixed: [UUID] = [], listed: [UUID] = []
    private(set) var block = 0

    init(maxFrames: Int) {
        ownBuf = .allocate(capacity: maxFrames * 2)
        ownBuf.initialize(repeating: 0, count: maxFrames * 2)
        tails.reserveCapacity(256); lastTails.reserveCapacity(256); newSources.reserveCapacity(256); mixed.reserveCapacity(256); listed.reserveCapacity(256)
    }
    deinit { ownBuf.deallocate() }

    /// dst += src × a gain ramped g0 → g1 across the block (interleaved stereo; plain add when both are 1).
    @inline(__always)
    static func addRamped(_ src: UnsafePointer<Float>, into dst: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float) {
        if g0 == 1 && g1 == 1 {
            for i in 0..<(n * 2) { dst[i] += src[i] }
            return
        }
        let st = (g1 - g0) / Float(n)
        for i in 0..<n {
            let g = g0 + st * Float(i)
            dst[i * 2] += src[i * 2] * g
            dst[i * 2 + 1] += src[i * 2 + 1] * g
        }
    }

    /// Another source under an id that sounded before, in this block.
    func isNew(_ id: UUID) -> Bool { newSources.contains(id) }
    /// It is in the mixer's list in this block.
    func isListed(_ id: UUID) -> Bool { listed.contains(id) }

    /// Before the inputs of a block.
    func begin() {
        block &+= 1
        tails.removeAll(keepingCapacity: true)
        newSources.removeAll(keepingCapacity: true)
        mixed.removeAll(keepingCapacity: true)
        listed.removeAll(keepingCapacity: true)
    }

    /// Every input of the list, sounding or not: a source that is new here under an id that sounded before took its place.
    func saw(_ id: UUID, _ m: inout SendMemory) {
        if listed.count < listed.capacity { listed.append(id) }
        if m.seen { return }
        m.seen = true
        if newSources.count < newSources.capacity { newSources.append(id) }
    }

    /// One input: `buf` (its sound before the fader, `loudest` = its peak) goes onto the buses and leaves with the fader on it.
    /// Returns the ramp Master got (the mix-minus feeds follow it) and the peak after the fader.
    func add(_ buf: UnsafeMutablePointer<Float>, frames n: Int, loudest: (Float, Float), id: UUID, memory m: inout SendMemory,
             to s: SendTarget, buses: [UnsafeMutablePointer<Float>]) -> (master: (from: Float, to: Float), peak: (Float, Float)) {
        let goesOn = m.continues(block)
        m.block = block
        if mixed.count < mixed.capacity { mixed.append(id) }
        func start(_ was: Float, _ to: Float) -> Float { goesOn ? was : min(was, to) }
        let own = s.ownMask & s.mask, wasOwn = goesOn ? m.ownMask : own
        let g0 = start(m.fader, s.fader), o0 = start(m.own, s.own)
        let end = (n - 2) * 2
        var tail = SendTail(id: id, guest: s.guest), ownPeak: (Float, Float) = (0, 0)
        // sends with their own level: the signal without the channel fader (mute, Audio Auto, ducking kept)
        if own | wasOwn != 0 {
            let step = (s.own - o0) / Float(n)
            for i in 0..<n {
                let g = o0 + step * Float(i)
                ownBuf[i * 2] = buf[i * 2] * g
                ownBuf[i * 2 + 1] = buf[i * 2 + 1] * g
            }
            vDSP_maxmgv(ownBuf, 2, &ownPeak.0, vDSP_Length(n))
            vDSP_maxmgv(ownBuf + 1, 2, &ownPeak.1, vDSP_Length(n))
        }
        m.own = s.own             // followed without own sends too: one that starts goes on at this level
        // ME 2's bus: this input by ME 2's picture (channel fader, mute, ducking; ramped like the fader)
        let sameBus = m.me2Bus == s.me2Bus
        let plan = ME2BusRamp.plan(lastBus: goesOn || sameBus ? m.me2Bus : -1, lastGain: sameBus ? start(m.me2, s.me2) : m.me2,
                                   bus: s.me2Bus, target: s.me2)
        if let r = plan.fadeOut { Self.addRamped(buf, into: buses[r.bus], n, r.from, r.to) }
        if let r = plan.fadeIn { Self.addRamped(buf, into: buses[r.bus], n, r.from, r.to) }
        m.me2Bus = s.me2Bus
        m.me2 = s.me2
        if s.me2Bus >= 0 && s.me2 != 0 && n > 1 { tail.note(bus: s.me2Bus, buf + end, gain: s.me2, loudest: loudest) }
        // the channel fader
        let step = (s.fader - g0) / Float(n)
        var peakL: Float = 0, peakR: Float = 0
        for i in 0..<n {
            let g = g0 + step * Float(i)
            let l = buf[i * 2] * g
            let r = buf[i * 2 + 1] * g
            buf[i * 2] = l
            buf[i * 2 + 1] = r
            peakL = max(peakL, abs(l))
            peakR = max(peakR, abs(r))
        }
        m.fader = s.fader
        // A send switched on or off, or between its own level and the fader's, ramps over one block like a level: it started and
        // stopped at full level, a click. ME 2's bus carries ME 2's picture instead of the normal send, which goes to 0 there and
        // comes back when ME 2 lets the bus go (turned off, other bus). The Master send is what the mix-minus feeds get.
        var master: (from: Float, to: Float) = (0, 0)
        for b in 0..<Self.busCount {
            let bit = UInt8(1 << b), on = s.mask & bit != 0 && b != s.me2Bus
            // Master: the channel fader only. Aux bus: × its send level
            let s1: Float = on ? (b == 0 ? 1 : s.level[b]) * (s.mute & bit != 0 ? 0 : 1) : 0
            var s0 = start(m.sends[b], s1)
            m.sends[b] = s1
            let wasOnOwn = wasOwn & bit != 0, isOwn = own & bit != 0
            // off, and silent when this block starts (just cut in): nothing to fade out, a bus it left must not get it
            if !on && (wasOnOwn ? o0 : g0) == 0 { s0 = 0 }
            if b == 0 { master = (s0, s1) }
            if s0 == 0 && s1 == 0 { continue }
            let old = wasOnOwn ? ownBuf : buf, now = isOwn ? ownBuf : buf
            if !on {
                Self.addRamped(old, into: buses[b], n, s0, 0)
            } else if wasOnOwn == isOwn || s0 == 0 {
                Self.addRamped(now, into: buses[b], n, s0, s1)
            } else {
                Self.addRamped(old, into: buses[b], n, s0, 0)
                Self.addRamped(now, into: buses[b], n, 0, s1)
            }
            // faded to 0 in this block (cut away): over, though its last sample is not quite 0
            if s1 != 0 && (isOwn ? s.own : s.fader) != 0 && n > 1 { tail.note(bus: b, now + end, gain: s1, loudest: isOwn ? ownPeak : (peakL, peakR)) }
        }
        m.ownMask = own
        m.mask = s.mask
        if tail.sounds && tails.count < tails.capacity { tails.append(tail) }
        return (master, (peakL, peakR))
    }

    /// After the inputs: whoever sounded in the last block and not in this one fades out: removed, its place taken by another
    /// source, paused, restarted or moved (its buffer was emptied: a hard stop, also when a cut away paused or restarted it). `also` gets each one, for the mix-minus feeds it was in.
    func endRemoved(frames n: Int, buses: [UnsafeMutablePointer<Float>], also: (SendTail) -> Void) {
        for t in lastTails where newSources.contains(t.id) || !mixed.contains(t.id) {
            for b in 0..<Self.busCount { t.end(bus: b, into: buses[b], frames: n) }
            also(t)
        }
        swap(&lastTails, &tails)
    }
}
