import Foundation
import CoreVideo

// The app's AudioMixer with its rings and picture slots, tick by tick on the test's clock (stubs.swift).
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }
setvbuf(stdout, nil, _IOLBF, 0)
let dir = CommandLine.arguments[1]
typealias Buf = UnsafeMutablePointer<Float>

final class Desk {
    let mixer = AudioMixer(); var inputs: [InputSource] = [], weights: [UUID: Float] = [:], iso: Set<UUID> = [], me2: (bus: Int, weights: [UUID: Float])?, minus: [UUID: UUID] = [:]
    let tick: Double; private var due: Double, owed = 0.0
    var n = 0
    let own: Bool; private var blockAt: Double           // audioOwnClock: the mix on its own 10 ms clock
    init(fps: Double = 60000.0 / 1001, own: Bool = false, options: [String: Any] = [:]) {
        tick = 1 / fps; due = testNow; VideoSlot.programFPS = fps; self.own = own; blockAt = testNow + 0.0043; mixer.setOwnClockActive(own)
        UserDefaults.standard.register(defaults: ["liveSoundStamps": false, "ftbAudioDevices": false].merging(options) { $1 })
        mixer.refreshUnderflowOptions()
        var m = BusSettings(); m.volume = 1; mixer.setBus(0, m)
    }
    /// One tick: `feed(now)` = what the sources hand over until the mix; then the pictures are chosen, then the sound is mixed.
    func step(feed: (Double) -> Void) {
        due += tick; owed += tick * 48000; n = Int(owed); owed -= Double(n)
        testNow = due; VideoSlot.renderTickID &+= 1; VideoSlot.renderTickAt = due
        feed(due)
        for i in inputs { _ = i.video.latestForRender() }
        mixer.setVideoPick(due, tickSeconds: tick)
        if own {
            n = 0
            while blockAt < due + tick { testNow = blockAt; feed(blockAt); n = 480; mixedAt = blockAt; mixer.mix(inputs: inputs, weights: weights, me2: me2, frames: 480, isoIDs: iso, fromOwnClock: true); blockAt += 0.01 }
            testNow = due; return
        }
        mixer.mix(inputs: inputs, weights: weights, me2: me2, frames: n, isoIDs: iso, minus: minus)
    }
    var now: Double { due }
    var mixedAt = 0.0
}
/// A tone, phase kept from call to call.
final class Tone { let hz: Double, level: Double; var i = 0; let buf = Buf.allocate(capacity: 20000)
    init(_ hz: Double, _ level: Double = 0.5) { self.hz = hz; self.level = level }
    func next(_ n: Int) -> Buf { for k in 0..<n { let v = Float(level * sin(Double(i) * 2 * .pi * hz / 48000 + 0.7)); buf[k * 2] = v; buf[k * 2 + 1] = v; i += 1 }; return buf }
    var step: Float { Float(level * 2 * .pi * hz / 48000) }
}
func largestStep(_ x: [Float]) -> Float { zip(x, x.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
func left(_ p: UnsafePointer<Float>, _ n: Int) -> [Float] { (0..<n).map { p[$0 * 2] } }
func drain(_ r: RealtimeAudioRing) -> [Float] { let b = Buf.allocate(capacity: 300000); defer { b.deallocate() }; return left(b, r.read(into: b, frames: 140000)) }

// 1. Network sound by its time stamps (LiveSoundSync), with arrivals recorded over SRT. Sound and picture carry their own time stamps.
struct Arrival { let video: Bool, t, pts: Double, frames: Int }
func load(_ f: String) -> [Arrival] {
    try! String(contentsOfFile: dir + "/" + f, encoding: .utf8).split(separator: "\n").compactMap { let c = $0.split(separator: ","); guard c.count == 4, let t = Double(c[1]), let p = Double(c[2]), p > 0 else { return nil }
        return Arrival(video: c[0] == "v", t: t / 1e6, pts: p / 1e6, frames: Int(c[3])!) } }
/// From `at` on the sound comes in lumps of `gap` s.
func lumps(_ ev: [Arrival], from at: Double, gap: Double) -> [Arrival] {
    ev.map { !$0.video && $0.t > at ? Arrival(video: false, t: ($0.t / gap).rounded(.up) * gap, pts: $0.pts, frames: $0.frames) : $0 }.enumerated()
        .sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element) }
let pictures: [CVPixelBuffer] = (0..<64).map { _ in var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b); return b! }
var picturePTS = [Double](repeating: -1, count: 64)
struct Sync { var mean = 0.0, near = 0.0, dry = 0, jumps = 0, hold = 0.0, first = 0.0, quiet = 0.0, still = 0, queued = 0.0, grew = 0.0 }
func stream(_ ev: [Arrival], stamps: Bool, quick: Bool = false, own: Bool = false, fps: Double = 60000.0 / 1001, after: Double = 26, knob: (at: Double, ms: Int)? = nil, phase: Double) -> Sync {
    let d = Desk(fps: fps, own: own, options: ["liveSoundStamps": stamps]), x = InputSource(.stream), start = d.now, base = ev.map(\.pts).min()!, end = ev.last!.t - 1
    x.audioParams.followsVideo = false; x.audioParams.quick = quick; d.inputs = [x]
    var i = 0, k = 0, held = 0.0, r = Sync(), sum = 0.0, cnt = 0.0, near = 0.0, dry0 = 0, jumps0 = 0, stood = 0, was = -1.0, dryNow: Int64 = 0, gapAt = -9.0, silent = 0.0
    let b = Buf.allocate(capacity: 20000); defer { b.deallocate() }
    while d.now - start < end {
        var shown = -1.0
        if let knob, d.now - start >= knob.at, x.audioParams.fx.delayMs != knob.ms { x.audioParams.fx.delayMs = knob.ms; x.audio.ensureCapacity(seconds: AudioDelay.ringSeconds(forDelayMs: knob.ms)) }
        d.step { now in
            while i < ev.count, ev[i].t + phase <= now - start {
                let e = ev[i]; i += 1; testNow = start + e.t + phase
                if e.video { k = (k + 1) % 64; picturePTS[k] = e.pts; x.video.ingest(pixelBuffer: pictures[k], ptsUs: Int64((e.pts * 1e6).rounded())) }
                else {
                    for j in 0..<e.frames { let v = Float((e.pts - base + Double(j) / 48000 + 1) / 1000); b[j * 2] = v; b[j * 2 + 1] = v }
                    x.audio.noteStamp(e.pts, pictureOffset: x.video.pictureClockOffset)
                    x.audio.write(b, frames: e.frames)
                }
            }
            testNow = now
        }
        if let p = x.video.latestForRender(), let j = pictures.firstIndex(where: { $0 === p }) { shown = picturePTS[j] }
        let v = Double(d.mixer.bus(0)[(d.n / 2) * 2]), late = d.now - start > after
        if v > 0, r.first == 0 { r.first = d.now - start }
        if !late { dry0 = Int(x.mixAudioDiagnostics.underflows); let s = x.audioSkipDiagnostics; jumps0 = Int(s.skips + s.waits) }
        stood = shown == was ? stood + 1 : 0; was = shown
        if late, stood > 0 { r.still += 1 }
        if d.now - start > 3, r.queued == 0 { r.queued = Double(x.audio.available) / 48 }
        silent = v > 0 || r.first == 0 ? 0 : silent + d.tick; r.quiet = max(r.quiet, silent)        // the longest silence after the first sound
        let a = x.mixAudioDiagnostics      // the blocks around a gap fade: no time to read from them (the gap itself is counted)
        if a.underflows + a.primes != dryNow { dryNow = a.underflows + a.primes; gapAt = d.now }
        if late, v > 0, shown > 0, stood < 3, d.now - gapAt > 0.05 {
            let e = (shown - base - (v * 1000 - 1) + Double(d.n / 2) / 48000 + (own ? d.mixedAt - d.now : 0)) * 1000
            if abs(e) > 10_000 { continue }         // the picture still from before new time stamps, the sound after: nothing to compare
            sum += e; cnt += 1; if abs(e) <= 10 { near += 1 }
        }
        r.hold = max(r.hold, x.video.currentAVDelay)
        if !late { held = x.video.currentAVDelay } else { r.grew = max(r.grew, x.video.currentAVDelay - held) }
    }
    let s = x.audioSkipDiagnostics
    r.mean = sum / max(1, cnt); r.near = 100 * near / max(1, cnt); r.dry = Int(x.mixAudioDiagnostics.underflows) - dry0; r.jumps = Int(s.skips + s.waits) - jumps0
    return r
}
func streamCheck(_ what: String, _ ev: [Arrival], quick: Bool = false, own: Bool = false, fps: Double = 60000.0 / 1001, dry: Int = 0, hold: Double) {
    for ph in [0.002, 0.010] {
        let r = stream(ev, stamps: true, quick: quick, own: own, fps: fps, phase: ph), o = stream(ev, stamps: false, own: own, fps: fps, phase: ph)
        func good(_ r: Sync) -> Bool { abs(r.mean) <= 3 && r.near >= 85 && r.dry <= dry && r.jumps == 0 }
        func t(_ r: Sync) -> String { String(format: "%.1f ms, %.0f %% within 10, dry %d, jumps %d, hold %.0f, first sound %.2f s", r.mean, r.near, r.dry, r.jumps, r.hold * 1000, r.first) }
        check(good(r) && r.hold <= hold + 0.002 && !good(o), "\(what): sound after picture \(t(r)) | fixed cushion: \(t(o))")
    }
}
let even = load("srt-even.csv"), low = load("srt-96kbit.csv")
streamCheck("sent evenly", even, hold: 0.120)
streamCheck("128 ms lumps", lumps(even, from: 0, gap: 0.128), hold: 0.155)
streamCheck("96 kb/s sound, as it came", low, hold: 0.270)
streamCheck("0.3 s lumps from 40 s on, on air", lumps(even, from: 40, gap: 0.3), dry: 5, hold: 0.330)
streamCheck("no pictures for 15 s", even.filter { !$0.video || $0.t < 30 || $0.t > 45 }, hold: 0.120)
streamCheck("time stamps start again", even.map { $0.t < 40 ? Arrival(video: $0.video, t: $0.t, pts: $0.pts + 500, frames: $0.frames) : $0 }, hold: 0.140)
// ... the sound chunk before the first new picture, and stamps from nearly 0
do {
    let t0 = even.first { $0.t >= 40 }!.pts - 0.02
    streamCheck("time stamps start again near 0, sound first", even.compactMap { $0.t < 40 ? $0 : $0.video && $0.t < 40.1 ? nil : Arrival(video: $0.video, t: $0.t, pts: $0.pts - t0, frames: $0.frames) }, dry: 1, hold: 0.140)
}
// Sound that never meets its picture: its stamps too far off. Heard all the same, on the fixed cushion.
for off in [3, -0.6, 1.2, -0.45] { for at in [0.0, 30] {
    let r = stream(even.map { $0.video || $0.t < at ? $0 : Arrival(video: false, t: $0.t, pts: $0.pts + off, frames: $0.frames) }, stamps: true, phase: 0.002)
    check(r.first < 2.5 && r.first > 0 && r.quiet < 0.1, String(format: "sound stamps %+.2f s off %@: first sound %.2f s, longest silence after it %.2f s, hold at most %.0f ms", off, at == 0 ? "from the start" : "on air", r.first, r.quiet, r.hold * 1000))
} }
// the operator's own delay is no such case
for at in [0.0, 20] {
    let r = stream(even, stamps: true, after: 30, knob: (at, 3000), phase: 0.002)
    check(abs(r.mean - 3000) <= 3 && r.near == 0 && r.quiet <= (at == 0 ? 0 : 3.1), String(format: "3 s audio delay set %@: sound %.1f ms after its picture, silent for %.2f s (the delay itself)", at == 0 ? "before the start" : "on air", r.mean, r.quiet))
}
do {
    let r = stream(even.filter { !$0.video }, stamps: true, phase: 0.002)
    let o = stream(even.filter { !$0.video }, stamps: false, phase: 0.002)
    check(r.first < 0.8 && r.quiet == 0 && abs(r.queued - o.queued) < 15, String(format: "a stream without pictures: first sound %.2f s, longest silence %.2f s, %.0f ms late after 3 s (without stamps %.0f)", r.first, r.quiet, r.queued, o.queued))
    // a server that sends what it has kept at the start, all at once
    for back in [0.8, 1.5, 3] {
        let burst = even.map { Arrival(video: $0.video, t: max($0.t, back) - back, pts: $0.pts, frames: $0.frames) }
        let b = stream(burst, stamps: true, after: 26, phase: 0.002), all = stream(burst, stamps: true, after: 0, phase: 0.002)
        check(b.near >= 85 && abs(b.mean) <= 3 && b.dry == 0 && all.first < 1 && all.quiet < 0.1 && all.hold < 0.2, String(format: "%.1f s of backlog at the start: first sound %.2f s, longest silence after it %.2f s, hold at most %.0f ms, then %.1f ms, %.0f %% within 10", back, all.first, all.quiet, all.hold * 1000, b.mean, b.near))
    }
    // stamps that do not fit, then do: no second silence every time the pictures' clock starts anew; found again after a minute
    var sync = LiveSoundSync(), acts = 0, back = -1.0, held = 0.0
    for k in 0..<30000 {
        let t = Double(k) * 0.01, off = t > 100 ? 0.0 : 3.0
        let a = sync.block(now: t, frames: 480, available: 9000, head: t + off - 0.12, lead: 0.03 + off, picture: t.truncatingRemainder(dividingBy: 10) < 1 ? nil : t - 0.12, clock: 0, primed: t > 0.5, onAir: true)
        if a != .old { if t > 4 && t < 100 { acts += 1 } else if t > 100, back < 0 { back = t } }
        held = max(held, sync.hold)
    }
    check(acts == 0 && back > 100 && back < 250 && held == 0.12, String(format: "given up: stays so when the pictures' clock starts anew (%d blocks), tried again without a sound or picture of it, in step from %.0f s on (right again at 100)", acts, back))
    // 119.88 pictures/s: the slot keeps 32
    let first = even.first { $0.video }!, fast = (even.filter { !$0.video && $0.t < 60 } + (0..<7100).map { Arrival(video: true, t: first.t + Double($0) * 1001 / 120000, pts: first.pts + Double($0) * 1001 / 120000, frames: 0) }).sorted { $0.t < $1.t }
    let f = stream(lumps(fast, from: 0, gap: 0.3), stamps: true, phase: 0.002)
    check(f.hold <= 28 * 1001 / 120000.0 + 0.002 && f.still == 0, String(format: "119.88 pictures/s, 0.3 s lumps: held %.0f ms at most, picture stood %d times", f.hold * 1000, f.still))
}
// Six packets of sound at a time, as ffmpeg sends them, each lump a little later than the one before: 6 ms in 15 s, and up to 19 ms the
// recording has itself (12-27: 23 ms in the first minute). The room is there from the start: the pictures' delay does not grow
// on air (each frame it grows by is a picture that stands).
do {
    var ev = even.filter(\.video), group: [Arrival] = [], n = 0.0
    for a in even where !a.video {
        group.append(a)
        if group.count == 6 { ev += group.map { Arrival(video: false, t: a.t + min(0.006, n * 0.00005), pts: $0.pts, frames: $0.frames) }; group = []; n += 1 }
    }
    ev = ev.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
    for ph in [0.002, 0.007, 0.012] {
        let r = stream(ev, stamps: true, after: 3, phase: ph)
        check(r.grew < 0.001 && r.dry == 0 && r.near >= 85 && r.hold < 0.140, String(format: "lumps that come later and later: delay grew %.1f ms on air, dry %d, %.0f %% within 10, hold %.0f ms", r.grew * 1000, r.dry, r.near, r.hold * 1000))
    }
}
streamCheck("shortest delay, sent evenly", even, quick: true, hold: 0.050)
for f in [25, 30000.0 / 1001, 50] { streamCheck(String(format: "128 ms lumps, Program %.2f", f), lumps(even, from: 0, gap: 0.128), fps: f, hold: 0.180) }
streamCheck("audio on its own clock, sent evenly", even, own: true, hold: 0.120)
streamCheck("audio on its own clock, 128 ms lumps", lumps(even, from: 0, gap: 0.128), own: true, hold: 0.145)
streamCheck("nothing for 5 s", even.filter { $0.t < 30 || $0.t > 35 }, dry: 1, hold: 0.140)
do {
    // no sound at all: two pictures in reserve from the first one, no step of the picture 3 s later
    let d = Desk(), x = InputSource(.ndi); x.audioParams.followsVideo = false; d.inputs = [x]; var delays: Set<Int> = []
    for k in 0..<400 { d.step { _ in x.video.ingest(pixelBuffer: pictures[k % 64], ptsUs: Int64(Double(k) * d.tick * 1e6)) }; if k > 0 { delays.insert(Int((x.video.currentAVDelay / d.tick).rounded())) } }
    check(delays == [2], "NDI without sound: held \(delays.sorted()) pictures all along (after 3 s only, before)")
    // DeckLink, camera, screen: one by one
    let u = UserDefaults.standard
    func kinds(_ o: [String: Any]) -> [Bool] { u.register(defaults: ["liveLipSyncCapture": false, "liveLipSyncDeckLink": true, "liveLipSyncCamera": true, "liveLipSyncScreen": true].merging(o) { $1 })
        return [InputKind.decklink, .camera, .screen].map { LiveLipSync.applies(to: $0, network: true, capture: LiveLipSync.captureKinds) } }
    check(kinds([:]) == [false, false, false] && kinds(["liveLipSyncCapture": true]) == [true, true, true]
          && kinds(["liveLipSyncCapture": true, "liveLipSyncCamera": false, "liveLipSyncScreen": false]) == [true, false, false], "capture lip sync: off, all as before, DeckLink alone")
}

// 1b. No click where a live source starts, runs dry, is put right or starts again: the largest step against the tone's own
for stamps in [false, true] { for what in ["runs dry for 0.3 s", "audio delay 0 -> 200 -> 0 ms", "sender starts again", "0.3 s too much at once"] {
    let d = Desk(options: ["liveSoundStamps": stamps]), x = InputSource(.stream), start = d.now, b = Buf.allocate(capacity: 4000); defer { b.deallocate() }
    x.audioParams.followsVideo = false; d.inputs = [x]
    var all: [Float] = [], sent = 0, k = 0, base = 0.0, phase = 0.7, w = 2 * Double.pi * 337 / 48000; w *= 1
    while d.now - start < 24 {
        let at = d.now - start
        if what.hasPrefix("audio delay") { x.audioParams.fx.delayMs = at > 10 && at < 16 ? 200 : 0 }
        d.step { now in
            let t = now - start
            if what.hasPrefix("sender"), base == 0, t > 12 { base = 700; phase = 2.9 }      // other stamps, another place in the tone
            while Double(sent) * 1024 / 48000 < t {
                let s = Double(sent) * 1024 / 48000; sent += 1
                if what.hasPrefix("runs dry"), s > 12, s < 12.3 { continue }
                for _ in 0..<(what.hasPrefix("0.3 s") && s > 12 && s < 12.02 ? 15 : 1) {
                    for i in 0..<1024 { let v = Float(0.5 * sin(phase)); phase += w; b[i * 2] = v; b[i * 2 + 1] = v }
                    x.audio.noteStamp(s + base + 1, pictureOffset: x.video.pictureClockOffset); x.audio.write(b, frames: 1024)
                }
            }
            while Double(k) * d.tick < t { x.video.ingest(pixelBuffer: pictures[k % 64], ptsUs: Int64((Double(k) * d.tick + base + 1) * 1e6)); k += 1 }
        }
        all += left(d.mixer.bus(0), d.n)
    }
    let own = Float(0.5 * w), step = largestStep(all) / own, heard = all.suffix(48000).map(abs).max()!
    // the sender's own jump in its tone is in the sound it sent; at the 5 ms fades nothing is added to it
    let limit: Float = what.hasPrefix("sender") ? 0.5 * 2 / own : 1.15
    check(step < limit && heard > 0.49, "live, stamps \(stamps ? "on" : "off"), \(what): largest step \(step) of the tone's own")
} }

// 2. Fade to black on an audio device
func device(_ option: Bool) -> (Float, Float, Float) {
    let d = Desk(options: ["ftbAudioDevices": option]), x = InputSource(.replay), t = Tone(337); x.audioParams.followsVideo = false; d.inputs = [x]
    d.mixer.routeActive[0] = true
    for _ in 0..<20 { d.step { _ in x.audio.write(t.next(801), frames: 801) } }
    _ = drain(d.mixer.routeRings[0]); var all: [Float] = []
    for k in 0..<60 { d.step { _ in x.audio.write(t.next(801), frames: 801) }; d.mixer.setBlack { _ in max(0, 1 - Float(k) / 30) }; all += drain(d.mixer.routeRings[0]) }
    return (all.prefix(800).map(abs).max()!, all.suffix(8000).map(abs).max()!, largestStep(all) / t.step)
}
do {
    let on = device(true), off = device(false)
    check(on.0 > 0.45 && on.1 == 0 && on.2 < 1.1, "FTB with the option: device \(on.0) -> \(on.1), largest step \(on.2) of the tone's own")
    check(off.1 > 0.45, "FTB without it: the device goes on as before (\(off.1))")
}

// 3. The guests' return: a microphone on bus A, sent to Master
do {
    let d = Desk(), mic = InputSource(.replay), guest = InputSource(.replay), call = InputSource(.videoCall), t = Tone(337), g = Tone(1000)
    for x in [mic, guest, call] { x.audioParams.followsVideo = false }
    mic.audioParams.busMask = 2; guest.audioParams.busMask = 0; var a = BusSettings(); a.sendToMaster = true; d.mixer.setBus(1, a); d.mixer.setReturnAudio(8)
    _ = guest
    d.inputs = [mic, call]; var out: [Float] = []
    func run(_ k: Int) { for _ in 0..<k { d.step { _ in mic.audio.write(t.next(801), frames: 801); call.audio.write(g.next(801), frames: 801) } }; out = drain(d.mixer.returnRing) }
    call.audioParams.busMask = 1; run(40)
    let heard = out.suffix(4000).map(abs).max()!, clean = largestStep(Array(out.suffix(4000)))
    check(heard > 0.45 && heard < 0.51 && clean < t.step * 1.1, "guests hear a microphone on a bus: \(heard), and not themselves (step \(clean / t.step))")
    call.audioParams.busMask = 2; run(40)
    check(out.suffix(4000).allSatisfy { $0 == 0 }, "a guest on that bus: the bus stays out of the return")
    call.audioParams.busMask = 1; run(100); let tail = out.allSatisfy { $0 == 0 }; run(40)
    check(tail && out.suffix(4000).map(abs).max()! > 0.45, "that bus after its last guest: out for 2 s (a reverb still has the voice), then heard again")
    // the mix-minus of one input keeps the same rule
    do {
        let m = Desk(), mic = InputSource(.replay), who = InputSource(.replay), t = Tone(337), u = Tone(1000); mic.audioParams.followsVideo = false; who.audioParams.followsVideo = false
        mic.audioParams.busMask = 2; m.mixer.setBus(1, a); m.inputs = [mic, who]; m.minus = [who.id: who.id]; var got: [Float] = []
        func go(_ k: Int) { got = []; for _ in 0..<k { m.step { _ in mic.audio.write(t.next(801), frames: 801); who.audio.write(u.next(801), frames: 801) }; got += left(m.mixer.minus(who.id)!, m.n) } }
        who.audioParams.busMask = 1; go(40); let before = got.suffix(4000).map(abs).max()!
        who.audioParams.busMask = 2; go(40); let on = got.suffix(4000).map(abs).max()!
        who.audioParams.busMask = 1; go(100); let after = got.suffix(4000).map(abs).max()!; go(40)
        check(before > 0.45 && on == 0 && after == 0 && got.suffix(4000).map(abs).max()! > 0.45 && largestStep(got) < t.step * 1.1, "mix-minus of an input: hears the bus (\(before)), not with itself on it (\(on)), nor 2 s after (\(after)), then again without a click")
    }
    d.me2 = (1, [:]); run(40)
    check(out.suffix(4000).allSatisfy { $0 == 0 }, "ME 2's bus stays out")
}

// 4. Headphones: solo on, off, and its input removed
do {
    let d = Desk(), x = InputSource(.replay), y = InputSource(.replay), t = Tone(337, 0.4), u = Tone(211, 0.3)
    x.audioParams.followsVideo = false; y.audioParams.followsVideo = false; d.inputs = [x, y]; d.mixer.monitoring = true; d.mixer.setHeadphones(volume: 1)
    var all: [Float] = []
    func run(_ k: Int) { for _ in 0..<k { d.step { _ in x.audio.write(t.next(801), frames: 801); y.audio.write(u.next(801), frames: 801) }; all += drain(d.mixer.monitorRing) } }
    run(20); all = []; let own = t.step + u.step
    run(3); x.audioParams.solo = true; run(7); let solo = all.suffix(3000).map(abs).max()!
    x.audioParams.solo = false; run(5); let mix = largestStep(all)
    x.audioParams.solo = true; run(5); all.removeFirst(all.count - 2000); d.inputs = [y]; run(1); let gone = largestStep(all); run(5)
    check(solo > 0.39 && solo < 0.41 && mix < own * 1.2, "headphone solo on and off: largest step \(mix / own) of the tones' own (a click before)")
    check(gone < own * 2, "a soloed input is removed: largest step \(gone / own)")
}

// 5. The recording of an input that is replaced by another one under the same id
do {
    let d = Desk(), x = InputSource(.replay), y = InputSource(.replay, id: x.id), t = Tone(337); d.inputs = [x]; d.iso = [x.id]; x.audioParams.followsVideo = false; y.audioParams.followsVideo = false
    var all: [Float] = []
    for k in 0..<20 { if k == 12 { d.inputs = [y] }; d.step { _ in d.inputs[0].audio.write(t.next(801), frames: k < 12 ? 801 : 0) }; all += left(d.mixer.iso(x.id)!, d.n) }
    check(largestStep(all) < t.step * 2 && all.suffix(2000).allSatisfy { $0 == 0 }, "ISO of a replaced input: largest step \(largestStep(all) / t.step) of the tone's own")
}

// 6. A file that starts again in the middle of a sound; one that starts at silence keeps its first beat
do {
    func again(_ level: Float) -> [Float] {
        let d = Desk(), x = InputSource(.replay), b = Buf.allocate(capacity: 4000); x.audioParams.followsVideo = false; d.inputs = [x]
        for k in 0..<4000 { b[k] = k < 2 ? level : 0.5 }
        for _ in 0..<3 { d.step { _ in x.audio.write(b, frames: 800) } }
        for _ in 0..<3 { d.step { _ in x.audio.clear() } }
        d.step { _ in x.audio.clear(); x.audio.write(b, frames: 1000) }
        return left(d.mixer.bus(0), 300)
    }
    let mid = again(0.5), silent = again(0)
    check(mid[0] < 0.01 && mid[299] == 0.5 && largestStep(mid) < 0.01, "started in the middle of a sound: fades in over 5 ms (first sample \(mid[0]))")
    check(silent[0] == 0 && silent[1] == 0.5, "started at silence: its first beat as it is (\(silent[1]))")
}

// 7. Lip sync of files
do {
    /// `early(k)`: how much earlier the k-th picture came than the sound that belongs to it.
    func file(cut: Int, _ early: (Int) -> Double) -> (waits: Int, holes: Int, avg: Double) {
        let d = Desk(), x = InputSource(.media), t = Tone(337); d.inputs = [x]; d.weights = [x.id: cut == 0 ? 1 : 0]
        let start = d.now + 0.2; var sent = 0, holes = 0, k = 0
        for s in 0..<900 {
            if s == cut { d.weights = [x.id: 1] }
            d.step { now in
                while start + Double(sent) / 48000 < now + 0.1 { x.audio.noteDue(in: start + Double(sent) / 48000 - now); x.audio.write(t.next(1024), frames: 1024); sent += 1024 }
                if now >= start - 0.001 { k += 1; testNow = now - early(k); x.video.ingest(pixelBuffer: pictures[k % 64]); testNow = now }
            }
            if s >= max(cut, 40) { let b = left(d.mixer.bus(0), d.n); if (1..<b.count).contains(where: { b[$0] == 0 && b[$0 - 1] == 0 }) { holes += 1 } }
        }
        return (Int(x.audioSkipDiagnostics.waits), holes, x.mixSyncAvg ?? 9)
    }
    var seed: UInt64 = 7
    let odd = file(cut: 0) { k in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return k < 60 || seed >> 62 == 0 ? 0 : 0.0165 }
    check(odd.waits == 1 && abs(odd.avg) < 0.0084, "pictures one tick early three times out of four: put back once (\(odd.waits) waits, then \(odd.avg * 1000) ms on average)")
    let six = file(cut: 300) { _ in 0.0065 }
    check(six.holes == 0, "first cut to a file 6.5 ms off, as it may be on air: no hole (\(six.holes))")
    /// Files of another rate than Program (59.94): the pictures come when they are due, between the ticks. Blocks with a hole in the 0.2 s after the first cut.
    func other(_ fps: Double, cut: Int, phase: Double, program: Double = 60000.0 / 1001, blocks: Int = 12) -> Int {
        let d = Desk(fps: program), x = InputSource(.media), t = Tone(337); d.inputs = [x]; d.weights = [x.id: 0]
        let start = d.now + 0.2 + phase; var sent = 0, holes = 0, k = 0
        for s in 0..<(cut + blocks) {
            if s == cut { d.weights = [x.id: 1] }
            d.step { now in
                while start + Double(sent) / 48000 < now + 0.1 { x.audio.noteDue(in: start + Double(sent) / 48000 - now); x.audio.write(t.next(1024), frames: 1024); sent += 1024 }
                while start + Double(k) / fps <= now { testNow = start + Double(k) / fps; x.video.ingest(pixelBuffer: pictures[k % 64]); k += 1 }
                testNow = now
            }
            if s >= cut { let b = left(d.mixer.bus(0), d.n); if (1..<b.count).contains(where: { b[$0] == 0 && b[$0 - 1] == 0 }) { holes += 1 } }
        }
        return holes
    }
    for (name, fps) in [("23.976", 24000.0 / 1001), ("24", 24.0), ("25", 25.0), ("29.97", 30000.0 / 1001)] {
        var bad: [String] = []
        // the last three: pictures 1.7, 1.1 and 0.5 ms before their tick. The cuts: every place in the five ticks after which 23.976 repeats, also 7 and 12 s
        // after the start (24 fps drifts through the ticks in 8 s: its sound is put right on the way)
        for (p, phase) in ((0..<8).map { Double($0) * 0.0021 } + [0.0152, 0.0158, 0.0164]).enumerated() {
            for cut in [180, 241, 307, 183, 184] + Array(400..<405) + Array(700..<705) { let h = other(fps, cut: cut, phase: phase); if h > 0 { bad.append("phase \(p), tick \(cut): \(h)") } }
        }
        check(bad.isEmpty, "first cut to a \(name) file that runs, 165 places: holes in the sound \(bad)")
    }
    /// ... and goes on for 10 s without one, also cut to right after its start: it was put right on air some seconds later. Each Program rate.
    for (on, program) in [("59.94", 60000.0 / 1001), ("50", 50.0), ("29.97", 30000.0 / 1001), ("25", 25.0)] {
        for (name, fps) in [("23.976", 24000.0 / 1001), ("24", 24.0), ("25", 25.0), ("29.97", 30000.0 / 1001), ("50", 50.0), ("59.94", 60000.0 / 1001)] {
            var bad: [String] = []
            for p in 0..<10 { for cut in [30, 31, 120, 123] {
                let h = other(fps, cut: cut, phase: Double(p) / 10 / program, program: program, blocks: Int(program * 10)); if h > 0 { bad.append("phase \(p), tick \(cut): \(h)") } } }
            check(bad.isEmpty, "\(name) file on Program \(on), cut to 0.5 to 5 s after its start, 10 s on air, 40 places: holes in the sound \(bad)")
        }
    }
}
// 8. An output that shows a Delay, and its strip in the mixer
do {
    func out(_ option: Bool, _ change: (InputSource) -> Void) -> Float {
        let d = Desk(options: ["delayOutputsFollowStrip": option]), x = InputSource(.replay), t = Tone(337), e = SwitcherEngine(d.mixer), id = UUID(), b = Buf.allocate(capacity: 9600)
        d.inputs = [x]; d.iso = [x.id]; var p = Float(0)
        for k in 0..<8 {
            if k == 4 { change(x) }
            d.step { _ in x.audio.write(t.next(801), frames: 801) }; e.nextBlock()
            let s = e.delayFeed(.one(x.id), .input(x.id), ins: d.inputs, ftb: (0, 0, 0), frames: d.n, scratch: b, output: id)
            p = left(s, d.n).map(abs).max()!
        }
        return p
    }
    let mute = out(true) { $0.audioParams.muted = true }, half = out(true) { $0.audioParams.gain = 0.5 }, plain = out(false) { $0.audioParams.muted = true }
    check(mute == 0 && abs(half - 0.25) < 0.01 && plain > 0.49, "Delay output with the option: muted \(mute), fader at half \(half); without it as before (\(plain))")
}
print(failures == 0 ? "mixerflow: all checks passed" : "mixerflow: \(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
