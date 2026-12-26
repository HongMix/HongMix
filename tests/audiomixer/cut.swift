import Foundation
import QuartzCore

// A cut to a file and what its sound does, in real time: whenIncomingAudioIsReady, the mixer's hold, restart() and openAgain() come
// from the app's own files (run.sh); decoder and mixer threads are small stand-ins (1024-frame chunks 100 ms ahead; 800 frames a tick).
func L(_ s: String) -> String { s }
struct AP { var followsVideo = true }
final class Ring {
    private let l = NSLock(); private var n = 0, g: UInt64 = 0, old = 0
    var available: Int { l.withLock { n } }
    var mixSnapshot: (available: Int, generation: UInt64) { l.withLock { (n, g) } }
    func write(_ k: Int, old o: Bool) { l.withLock { n += k; if o { old = n } } }
    func markOld() { l.withLock { old = n } }
    func clear() { l.withLock { n = 0; old = 0; g += 1 } }
    func read(_ k: Int) -> (got: Int, old: Bool, generation: UInt64) { l.withLock { let m = min(k, n), o = old > 0; n -= m; old = max(0, old - m); return (m, o && m > 0, g) } }
}
class Source {
    let id = UUID(), audio = Ring(), lock = NSLock(), handleLock = NSLock(), listQueue = DispatchQueue(label: "list")
    var supportsTransport = true, autoPlay = true, hasAudio = true, audioParams = AP(), steady = SteadySource()
    var isList = false, queuedListIndex: Int?, queuedEndAt: Double?, listAdvanceHoldUntil = 0.0, restartGraceUntil = 0.0, restartedAt = 0.0, failureSeen = false
    var pendingSeekUs: Int64?, stops = 0, handle: Int? = 1, position = 0.0, markIn = -1.0, duration = 10.0, looping = false, playing = false
    private var held = false, no = 0
    var audioMixHeld: Bool { audioMixHold != nil }
    var audioMixHold: Int? { lock.withLock { held ? no : nil } }
    func setAudioMixHeld(_ h: Bool) { lock.withLock { held = h; if h { no += 1 } } }
    func releaseAudioMixHold(_ n: Int) { lock.withLock { if n == no { held = false } } }
    // decoder: `from` = when the sound of this start is due first; `asked` = a restart it has not seen yet
    let dl = NSLock(); var from = 0.0, sent = 0, asked = 0.0, isOld = false, run = false, restarts = 0, stop = false
    func withHandle(_ f: (Source) -> Void) -> Bool { f(self); return handle != nil }
    func begin(after s: Double) { dl.withLock { from = CACurrentMediaTime() + s; sent = 0; run = true; isOld = false } }
    func restart() {}
    func seek(seconds: Double) {}
    func start() { handle = 1; begin(after: 0.05) }
    func decode() {
        while !stop {
            let now = CACurrentMediaTime()
            dl.withLock {
                if asked > 0, now > asked { asked = 0; from = now + 0.03; sent = 0; isOld = false; run = true }
                if run, asked == 0, now >= from - 0.02 { while Double(sent) / 48000 < now - from + 0.1 { audio.write(1024, old: isOld); sent += 1024 } }
            }
            usleep(1500)
        }
    }
}
// a last old piece goes out just before the request; after it the decoder hands on none (audio_release_thread, mc_input.c)
var seeking: Source?
func mc_input_seek(_ h: Int, _ us: Int64) { if let s = seeking { mc_input_restart(s) } }
func mc_input_restart(_ s: Source) { s.audio.write(1024, old: true); s.dl.withLock { s.restarts += 1; s.isOld = true; s.asked = CACurrentMediaTime() + 0.012 } }      // seen a little later
var closing: Source?
func mc_input_close(_ h: Int) { usleep(15000); if let s = closing { s.dl.withLock { s.run = false } } }      // the old file sounds until then
final class Eng {
    var pendingSwitchToken = UUID(), audioWaitToken: UUID?, audioWaitInput: UUID?, source: Source
    init(_ s: Source) { source = s }
    func input(withID id: UUID?) -> Source? { id == source.id ? source : nil }
    func goLive(_ id: UUID, triggers: Bool) {      // startTransportIfAuto
        if source.duration > 0 && source.position >= source.duration - 0.1 && !source.looping { source.restart() }
        if !source.playing { source.playing = true; source.begin(after: 0.05) }
    }
}

func cutChecks() {
    do {
        let s = FileSource(); s.audio.write(4800, old: true); s.handle = 1
        let g = s.audio.mixSnapshot.generation
        s.restart(); check(s.audio.available == 0 && s.audio.mixSnapshot.generation != g, "restart: no old sound left, a new generation")
        s.audio.write(4800, old: true); seeking = s
        s.seek(seconds: 3); check(s.audio.available == 0, "seek: no old sound left")
    }
    /// Cuts at `cuts` s; returns ms until on air, blocks on air without full sound in the first 0.4 s, blocks with old sound, restarts.
    func take(running: Bool, cuts: [Double], before: @escaping (FileSource) -> Void = { _ in }) -> (ms: Double, holes: Int, old: Int, restarts: Int) {
        let s = FileSource(), e = Eng(s); let l = NSLock()
        var air = 0.0, first = 0.0, holes = 0, old = 0, stop = false
        if running { s.playing = true; s.begin(after: -0.3); s.dl.withLock { s.sent = 14400 } }
        let d = Thread { s.decode() }; d.qualityOfService = .userInteractive; d.start()
        let m = Thread {
            var next = CACurrentMediaTime(), block = 0
            while !stop {
                next += 800.0 / 48000; block += 1
                let on = l.withLock { air }
                let held = e.hold(s, block: block)
                if !held || on > 0 {
                    let r = s.audio.read(800); s.steady.read(r.got, of: 800, block: block, generation: r.generation)
                    if on > 0, CACurrentMediaTime() - on < 0.4 { if r.got < 800 { holes += 1 }; if r.old { old += 1 } }
                }
                let w = next - CACurrentMediaTime(); if w > 0 { usleep(UInt32(w * 1e6)) }
            }
        }
        m.qualityOfService = .userInteractive; m.start()
        for (k, c) in cuts.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + c) {
                if k == 0 { before(s); first = CACurrentMediaTime() }
                e.whenIncomingAudioIsReady(s.id) {
                    e.goLive(s.id, triggers: true)
                    l.withLock { if air == 0 { air = CACurrentMediaTime() } }
                }
            }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))
        stop = true; s.stop = true; usleep(30000)
        return ((air - first) * 1000, holes, old, s.restarts)
    }
    func ck(_ what: String, _ r: (ms: Double, holes: Int, old: Int, restarts: Int), most: Double, restarts: Int = 0) {
        check(r.holes == 0 && r.old == 0 && r.ms > 0 && r.ms < most && r.restarts == restarts,
              "\(what): on air after \(Int(r.ms)) ms (< \(Int(most))), \(r.holes) blocks without sound, \(r.old) with old sound, \(r.restarts) restarts")
    }
    for _ in 0..<3 {
        ck("cut to a running file", take(running: true, cuts: [0]), most: 60)
        ck("cut to a file it starts", take(running: false, cuts: [0]), most: 300)
        ck("a second CUT while the first waits", take(running: false, cuts: [0, 0.03]), most: 340)
        ck("three CUTs", take(running: false, cuts: [0, 0.02, 0.05]), most: 360)
        ck("restart, then cut", take(running: true, cuts: [0]) { $0.restart() }, most: 300, restarts: 1)
        ck("cut to a file at its end", take(running: true, cuts: [0]) { $0.position = 10 }, most: 300, restarts: 1)
        ck("List item chosen, then cut", take(running: true, cuts: [0]) { s in closing = s; s.audio.markOld(); s.dl.withLock { s.isOld = true }; s.openAgain(at: nil) }, most: 340)
    }
}
