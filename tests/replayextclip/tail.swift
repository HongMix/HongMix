struct TestSettings { var delayMode = [false, false], delaySeconds = [600.0, 600.0], preRoll = 0.0 }
final class TestLive { var channels = [ReplayChannelUI(), ReplayChannelUI()] }

final class ReplayEngine {
    nonisolated(unsafe) static let shared = ReplayEngine()
    static let cams = ReplaySettings.maxCameras
    private static let audioStream = Int32(4)
    private static func camAudioStream(_ k: Int) -> Int32 { Int32(5 + k) }
    struct Format { var width = 16, height = 16 }
    final class App { var lastMessage = "" { didSet { print("   says: " + lastMessage) } }; var inputs: [InputSource] = []; func programStressed(within: Double) -> Bool { false } }
    private let engine: App? = App()
    private let lock = NSLock()
    private var ch = [ChannelState(), ChannelState()]
    private var inputsByChannel: [Int: [ReplayInput]] = [:]
    private var store: OpaquePointer?
    private var outs = [OpaquePointer?](repeating: nil, count: 4)
    private var recCodec = "h264"
    private var liveFrames = [CVPixelBuffer?](repeating: nil, count: 4)
    private var head: Int64 = -1
    private var recordingGaps: [(from: Int64, to: Int64)] = [], camGaps = [[(from: Int64, to: Int64)]](repeating: [], count: 4), camFed = [Int64](repeating: -1, count: 4)
    private var aiIndex: [AIClipRef] = [], aiEpoch = 0, aiClips: [UUID: Int] = [:]
    private var playerSmooth = false, playerAI = false, playerAudioFollow = true
    private var fps = 59.94, programFps = 59.94
    private var format = Format()
    let deckSlots = [VideoSlot(), VideoSlot()]
    var settings = TestSettings(), selected: Set<Int> = [0], live = TestLive(), events: [ReplayEvent] = []
    var channelsUI: [ReplayChannelUI] { live.channels }
    private var recCameras = [UUID?](repeating: nil, count: 4), clockAnchors: [Int] = [], openFolder: String?, storeDir = "", closingDirs: Set<String> = [], abandonedStores: Set<OpaquePointer> = []
    private let closeQueue = DispatchQueue(label: "c"), aiQueue = DispatchQueue(label: "a"), exportQueue = DispatchQueue(label: "e"), pictureQueue = DispatchQueue(label: "p"), storeCloses = DispatchGroup(), encoderCloses = DispatchGroup()
    func attach(_ i: ReplayInput, channel: Int) { lock.lock(); inputsByChannel[channel, default: []].append(i); lock.unlock() }
    func detach(_ i: ReplayInput) {}
    private func startPlayer() {}
    private func rememberDelayCameras() {}
    func isDelay(_ c: Int) -> Bool { settings.delayMode[c] }
    var clipChannel: Int? { 0 }
    var onAir = true
    func delayOnAir(_ c: Int) -> Bool { onAir }
    func recordedRange() -> (Int64, Int64) { lock.lock(); let st = store, h = head; lock.unlock(); return (st.map { firstFrame($0) } ?? -1, h) }
    private var finishes = [0, 0]
    private func eventFinished(channels: [Int]) { for c in channels { finishes[c] += 1 } }
    private static func decodeHW(_ dec: OpaquePointer, _ data: UnsafeMutablePointer<UInt8>, _ n: Int32, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        guard let pb = PixelBufferFactory.makeBuffer(pool: picturePool) else { return nil }
        CVPixelBufferLockBaseAddress(pb, []); defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        memcpy(CVPixelBufferGetBaseAddress(pb)!, data, 16)
        return pb
    }
    // ENGINE

    // MARK: the test
    static let own: Int64 = 1_000_000                                       // own pictures count from here
    /// What went out in a tick: picture (own ones + `own`; -1 none, -2 a mix), the sample the mixer read first (-1 = silence).
    struct Tick { var a: Int64 = -1, b: Int64 = -1, sound: Double = -1, last: Double = -1 }
    private var ticks: [Tick] = [], tick: Int64 = -1, records = false
    private let a = ReplayInput(), b = ReplayInput()
    private var nextDue = 0.0, sampleRest = 0.0, slowest = 0.0, step = 0.0, spents: [Double] = [], idle: [Double] = []         // slowest: what the render thread spent in the decks' code
    private func seen(_ i: ReplayInput) -> Int64 {
        guard let pb = i.video.latest() else { return -1 }
        if CVPixelBufferGetWidth(pb) == 16 { return Self.own + (number(pb)?.frame ?? 0) }
        return Movies.number(pb) ?? -2
    }
    private func render() {
        VideoSlot.renderTickID += 1; tick += 1
        var t = Tick()
        var t0 = CACurrentMediaTime()
        a.showUpcomingIfDue(); b.showUpcomingIfDue()
        var spent = CACurrentMediaTime() - t0
        t.a = seen(a); t.b = seen(b)
        sampleRest += 48_000 / programFps
        let n = Int(sampleRest); sampleRest -= Double(n)
        let s = a.audio.read(n); _ = b.audio.read(n)
        if s.count == n * 2 { t.sound = Double(s[600]) * 1_048_576 - 300; t.last = Double(s[(n - 1) * 2]) * 1_048_576 }
        ticks.append(t)
        if records {
            var pic = [UInt8](repeating: 7, count: 2000)
            pic.withUnsafeMutableBytes { $0.storeBytes(of: tick, as: Int64.self); $0.storeBytes(of: 0, toByteOffset: 8, as: Int64.self) }
            mc_replay_store_write(store, 0, tick, pic, Int32(pic.count))
            let sound = [Float](repeating: 0.5, count: 1602)
            sound.withUnsafeBytes { p in for st in [Int32(4), 5] { mc_replay_store_write(store, st, tick, p.baseAddress!.assumingMemoryBound(to: UInt8.self), 6400) } }
            let live = PixelBufferFactory.makeBuffer(pool: picturePool)!
            CVPixelBufferLockBaseAddress(live, []); CVPixelBufferGetBaseAddress(live)!.assumingMemoryBound(to: Int64.self)[0] = tick; CVPixelBufferUnlockBaseAddress(live, [])
            lock.lock(); liveFrames[0] = live; camFed[0] = tick; head = tick; lastHook = CACurrentMediaTime(); hookTickID = VideoSlot.renderTickID; let k = kick; lock.unlock()
            k?.add(data: 1)
        } else {
            t0 = CACurrentMediaTime(); fileHook(); spent += CACurrentMediaTime() - t0
            queue.async { self.timerTick() }        // the app's own timer
        }
        slowest = max(slowest, spent); spents.append(spent * 1000)
        // the same thread doing only arithmetic for 0.05 ms: how long macOS itself keeps it off the processor
        t0 = CACurrentMediaTime(); var z = 0.0; while CACurrentMediaTime() - t0 < 0.00005 { z += 1 }; idle.append((CACurrentMediaTime() - t0) * 1000)
    }
    @discardableResult private func run(_ n: Int, until: ((Tick) -> Bool)? = nil) -> ArraySlice<Tick> {
        let from = ticks.count
        for _ in 0..<n {
            nextDue += 1 / programFps
            let wait = nextDue - CACurrentMediaTime()
            if wait > 0 { usleep(UInt32(wait * 1e6)) } else if wait < -0.1 { nextDue = CACurrentMediaTime() }
            render()
            if let until, until(ticks.last!) { break }
        }
        return ticks[from...]
    }
    private var fails = 0
    private func check(_ ok: Bool, _ what: String) { print((ok ? "PASS  " : "FAIL  ") + what); if !ok { fails += 1 } }
    private func main<T>(_ f: @escaping () -> T) -> T { DispatchQueue.main.sync(execute: f) }
    private var dir = ""
    private func clip(_ n: String) -> ReplayDeckClip { ReplayDeckClip(name: n, mac: "Sub", number: 7, camera: 2, inText: "10:00:59:30") }
    @discardableResult private func load(_ n: String, on c: Int = 0) -> UUID { let x = clip(n); main { _ = self.playFile(x, path: self.dir + "/" + n, on: c) }; return x.id }
    private func runs(_ t: ArraySlice<Tick>) -> [(Int64, Int)] { var o: [(Int64, Int)] = []; for x in t { if o.last?.0 == x.a { o[o.count - 1].1 += 1 } else { o.append((x.a, 1)) } }; return o }
    private func ui(_ c: Int = 0) -> ReplayChannelUI { main { self.publishUI(); return self.channelsUI[c] } }

    /// Plays a file to its end: from the tick its first picture is on.
    private func whole(_ n: String, count: Int64, rate: Double, each: ClosedRange<Int>, sound: Bool = true) {
        let was = seen(a), f = finishes[0]
        load(n)
        let w = run(120) { $0.a != was || was == 0 }
        check(w.last!.a == 0 && w.dropLast().allSatisfy { $0.a == was }, "\(n): the first new picture is its IN, after \(w.count - 1) ticks; until then the deck keeps its picture")
        let t = ticks[(ticks.count - 1)...] + run(Int(Double(count) / rate * programFps) + 30)
        let r = runs(t), body = r.dropLast()
        let order = each.contains(0) ? r.first!.0 == 0 && zip(r, r.dropFirst()).allSatisfy { (1...2).contains($1.0 - $0.0) }      // more pictures than ticks
            : r.map(\.0) == Array(0..<count)
        check(order && body.allSatisfy { each.contains($0.1) }, "\(n): \(r.count) of \(count) pictures in order \(order), each on for \(body.map(\.1).min() ?? 0)–\(body.map(\.1).max() ?? 0) ticks")
        let took = body.reduce(0) { $0 + $1.1 }, should = Double(count - 1) / rate * programFps
        check(abs(Double(took) - should) <= 1.5, "\(n): takes \(took) ticks to its last picture (\(String(format: "%.1f", should)))")
        main {}
        check(finishes[0] == f + 1 && !ui().playing && r.last!.0 == count - 1, "\(n): stops on its last picture, end reported \(finishes[0] - f)×")
        if sound {
            var late: [Double] = [], jumps = 0, silent = 0, before: Double?
            for (k, x) in t.enumerated() where k >= 1 && k < took {
                if x.sound < 0 { silent += 1; before = nil; continue }
                late.append((x.sound - Double(k) * 48_000 / programFps) / 48)
                if let b = before, abs(x.sound - b - 1) > 1.5 { jumps += 1 }
                before = x.last
            }
            check(silent == 0 && jumps == 0 && (late.map(abs).max() ?? 99) < 17, "\(n): sound \(String(format: "%.1f…%.1f", late.min() ?? 0, late.max() ?? 0)) ms from its picture, \(jumps) jumps, \(silent) silent ticks")
        }
    }
    private func wrong(_ t: ArraySlice<Tick>, _ d: Int64) -> Int { zip(t, t.dropFirst()).filter { $1.a - $0.a != d }.count }

    func test(_ out: String) -> Int {
        dir = out
        Movies.write(dir + "/hevc.mov", codec: .hevc, w: 1920, h: 1080, num: 60000, den: 1001, count: 300, gop: 60)
        Movies.write(dir + "/h264.mov", codec: .h264, w: 1280, h: 720, num: 30000, den: 1001, count: 150, gop: 90)
        Movies.write(dir + "/prores.mov", codec: .proRes422LT, w: 720, h: 576, num: 25, den: 1, count: 100, gop: 1)
        Movies.write(dir + "/lost.mov", codec: .hevc, w: 1280, h: 720, num: 60000, den: 1001, count: 200, gop: 1, lost: Set([50, 51, 52, 120]).union(196..<200))
        Movies.write(dir + "/silent4k.mov", codec: .hevc, w: 3840, h: 2160, num: 60000, den: 1001, count: 240, gop: 30, sound: false)
        Movies.write(dir + "/large.mov", codec: .proRes422HQ, w: 1920, h: 1080, num: 60000, den: 1001, count: 400, gop: 1)
        a.config.replayChannel = 0; b.config.replayChannel = 1
        attach(a, channel: 0); attach(b, channel: 1); engine!.inputs = [a, b]
        let k = DispatchSource.makeUserDataAddSource(queue: queue)
        k.setEventHandler { [unowned k, self] in let n = max(1, min(10, Int(k.data))); playerTick(steps: n, ticks: n) }
        k.resume(); kick = k
        for d in decks { d.kick.setEventHandler { [unowned d, self] in deckTick(d) }; d.kick.activate() }
        nextDue = CACurrentMediaTime()

        print("— Replay is off and has no footage")
        whole("hevc.mov", count: 300, rate: 60000.0 / 1001, each: 1...1)
        whole("h264.mov", count: 150, rate: 30000.0 / 1001, each: 2...2)
        whole("prores.mov", count: 100, rate: 25, each: 2...3)
        whole("silent4k.mov", count: 240, rate: 60000.0 / 1001, each: 1...1, sound: false)
        programFps = 50
        whole("hevc.mov", count: 300, rate: 60000.0 / 1001, each: 0...1)
        programFps = 59.94
        let u = ui()
        check(u.clip?.name == "hevc.mov" && u.clip?.count == 300 && u.position == 299 && u.clip?.dayTime(u.position) == "10:01:04:29" && u.behindLive == 0,
              "the window gets name, length and time: \(u.clip?.name ?? "-") \(u.position) of \(u.clip?.count ?? 0), \(u.clip?.dayTime(u.position) ?? "-")")

        print("— play, stop, speed, backwards, steps")
        main { self.playPause() }
        var t = run(60) { $0.a != 299 }
        check(t.last!.a == 0 && wrong(run(30), 1) == 0, "Play at the end starts at IN again, after \(t.count) ticks")
        main { self.playPause() }; run(3)
        t = run(20)
        check(Set(t.map(\.a)).count == 1 && t.suffix(10).allSatisfy { $0.sound <= 0 }, "pause: picture \(t.last!.a) stands, no sound")
        for d in [1, 1, -1, -1, -1, -1, 5, -30] as [Int] {
            let p = seen(a); main { self.jump(frames: d) }
            t = run(20) { $0.a != p }
            if t.last!.a != max(0, p + Int64(d)) { check(false, "step \(d) from \(p) gave \(t.last!.a)") }
        }
        check(true, "8 steps to and fro")
        var worst = 0, bad = 0, all = 0
        var seed: UInt64 = 42
        for _ in 0..<40 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let f = Int64(seed >> 33) % 300, p = seen(a)
            main { self.seekTimeline(Double(f), channel: 0) }
            t = run(60) { $0.a == f }
            if t.last!.a != f || t.dropLast().contains(where: { $0.a != p && $0.a != f }) { bad += 1 }
            worst = max(worst, t.count); all += t.count
        }
        check(bad == 0, "40 places on the slider: \(bad) wrong pictures, slowest \(worst) ticks, on average \(all / 40)")
        func at(_ f: Int64, _ go: @escaping () -> Void) { main { self.seekTimeline(Double(f), channel: 0) }; run(60) { $0.a == f }; run(12); main(go) }
        at(250) { self.setReverse(true); self.playPause() }
        t = run(300) { $0.a == 0 }
        check(wrong(t.dropFirst(2), -1) == 0 && t.last!.a == 0, "backwards from 250, long GOP: \(wrong(t.dropFirst(2), -1)) wrong steps")
        run(3); check(!ui().playing, "it stops at IN"); main { self.setReverse(false) }
        for (v, d) in [(2.0, Int64(2)), (4.0, 4)] {
            at(0) { self.setSpeed(v); self.playPause() }
            t = run(60); let w = wrong(t.dropFirst(3), d)
            check(w == 0, "\(Int(v))x: \(w) wrong steps")
            main { self.playPause() }; run(2)
        }
        at(0) { self.setSpeed(0.5); self.playPause() }
        t = run(120)
        check(runs(t.dropFirst(3)).dropFirst().dropLast().allSatisfy { $0.1 == 2 }, "50 %: every picture twice"); main { self.playPause() }; run(2)
        playerSmooth = true
        at(10) { self.playPause() }
        t = run(80).dropFirst(4)
        let clean = t.filter { $0.a >= 0 }.map(\.a)
        let mixed = t.filter { $0.a == -2 }.count
        check(mixed > 30 && mixed + clean.count == t.count, "50 % with blending: \(mixed) mixed pictures of \(t.count), none black")
        check(clean.count > 30 && zip(clean, clean.dropFirst()).allSatisfy { $1 - $0 == 1 }, "\(clean.count) clean ones between them, in order"); playerSmooth = false
        main { self.playPause(); self.setSpeed(1) }; run(2)
        at(100) { self.playPause() }; run(20); main { self.seekTimeline(0, channel: 0); self.playPause() }
        t = run(60)
        let s = t.last!
        check(wrong(t.suffix(40), 1) == 0 && abs(s.sound / 48_000 * 59.94 - Double(s.a)) < 1.1, "back to IN while it plays: goes on in order, sound \(String(format: "%.2f", s.sound / 48_000 * 59.94 - Double(s.a))) pictures away")
        // just behind the sound that is already in memory (about 2 s of it)
        /// The most the sound is away from its picture, from the first sound after picture `f` on; 99 = none, or a hole in it.
        func off(_ t: ArraySlice<Tick>, _ f: Int64) -> Double {
            let h = t.drop { $0.a <= f || $0.sound < 0 }
            return h.count < 40 || h.contains { $0.sound < 0 } ? 99 : h.map { abs($0.sound / 48_000 * 59.94 - Double($0.a)) }.max()!
        }
        var far: [Double] = []
        for f in [150, 156, 162, 168, 174, 180, 186] as [Int64] {
            load("hevc.mov"); run(120) { $0.a == 30 }
            main { self.seekTimeline(Double(f), channel: 0); self.playPause() }
            far.append(off(run(70), f))
        }
        check(far.allSatisfy { $0 < 1.1 }, "2 to 2.6 s ahead: sound at most \(far.map { String(format: "%.1f", $0) }) pictures away")
        far = []
        for f in [151, 157, 163, 169] as [Int64] {
            load("hevc.mov"); run(120) { $0.a == 30 }
            main { self.setSpeed(0.5) }; run(500) { $0.a == f }; main { self.setSpeed(1) }
            far.append(off(run(70), f))
        }
        check(far.allSatisfy { $0 < 1.1 }, "100 % → 50 % → 100 %: sound at most \(far.map { String(format: "%.1f", $0) }) pictures away")
        load("hevc.mov"); t = run(60)
        check(t.contains { $0.a == 0 } && wrong(t.suffix(30), 1) == 0, "A on the same clip again: from IN")

        print("— pictures the recording lost")
        whole2("lost.mov")
        print("— files that don't answer")
        var name = ""; let quiet = seen(a)
        load("nothing.mov"); run(30); main { name = self.engine!.lastMessage }
        check(seen(a) == quiet && name.contains("nothing.mov") && ch[0].coming == nil, "no such file: the deck stays, says so")
        try? "no movie".write(toFile: dir + "/text.mov", atomically: true, encoding: .utf8)
        load("text.mov"); run(30); main { name = self.engine!.lastMessage }
        check(seen(a) == quiet && name.contains("text.mov"), "no movie: the deck stays, says so")
        unlink(dir + "/hang.mov"); mkfifo(dir + "/hang.mov", 0o600)
        slowest = 0; spents = []; idle = []
        load("hevc.mov"); run(40)
        load("hang.mov"); t = run(100)
        check(wrong(t, 1) == 0, "a file that hangs: what plays goes on (\(wrong(t, 1)) wrong steps)")
        run(110); main { name = self.engine!.lastMessage }
        check(name.contains("hang.mov") && ch[0].coming == nil && ui().clip?.name == "hevc.mov", "given up after 3 s, says so")
        // the file loses its content while it plays (a share that went away), and is back later
        let copy = dir + "/gone.mov", data = try! Data(contentsOf: URL(fileURLWithPath: dir + "/large.mov"))
        try! data.write(to: URL(fileURLWithPath: copy))
        load("gone.mov"); run(60) { $0.a == 20 }
        truncate(copy, 0)
        t = run(330)
        let stood = t.last!.a
        check(stood >= 20 && stood < 340 && ui().clip?.lost == true && ui().playing, "its content is gone at picture 20: the last one, \(stood), stands; the window says so")
        check(zip(t, t.dropFirst()).allSatisfy { $1.a == $0.a || $1.a == $0.a + 1 }, "nothing else was on air")
        try! data.write(to: URL(fileURLWithPath: copy))
        t = run(240) { $0.a == stood + 30 }
        check(t.last!.a == stood + 30 && ui().clip?.lost == false && zip(t, t.dropFirst()).allSatisfy { $1.a == $0.a || $1.a == $0.a + 1 }, "it is back: goes on from there after \(t.count - 30) ticks")
        let top = { (v: [Double]) in v.sorted(by: >).prefix(5).map { String(format: "%.2f", $0) }.joined(separator: " ") }
        print("  \(spents.count) ticks, slowest in the decks: \(top(spents)) ms; the same thread with nothing to wait for: \(top(idle)) ms")
        check(slowest < 0.002, "the render thread never waited: at most \(String(format: "%.3f", slowest * 1000)) ms in the decks")

        print("— with this Mac's own recording")
        main { self.playPause() }; run(3)
        let kept0 = seen(a); main { self.goLive([0]) }; run(10)
        check(ui().clip == nil && seen(a) == kept0, "LIVE without a recording: an output keeps the last picture")
        onAir = false; load("hevc.mov"); run(30); main { self.goLive([0]) }; run(3)
        check(seen(a) == -1, "off air it is cleared")
        onAir = true
        store = mc_replay_store_open2(dir + "/session", 9, 600, 64 << 20, 0); outs[0] = OpaquePointer(bitPattern: 1); records = true
        run(200)
        let e = ReplayEvent(number: 1, inFrame: tick - 150, outFrame: tick - 30, camera: 0)
        events = [e]
        main { self.playEvent(e, channels: [0, 1]) }; run(30)
        load("h264.mov")
        t = run(90)
        let first = t.firstIndex { $0.a < Self.own }.map { $0 - t.startIndex } ?? -1
        check(first >= 0 && t.prefix(first).allSatisfy { $0.a >= Self.own } && wrong(t.prefix(first), 1) == 0 && t[t.startIndex + first].a == 0, "own clip → file: the own one plays on for \(first) ticks, then the file's IN")
        let bs = zip(t.prefix(80), t.prefix(80).dropFirst()).filter { $1.b != $0.b + 1 }.count
        check(bs == 0, "deck B plays its own clip through it: \(bs) wrong steps")
        let kept = main { self.setCamera(1, channels: [0]) }
        check(kept == [0] && ch[0].camera == 0, "another camera: refused")
        let r0 = runs(t.dropFirst(first)).dropFirst().dropLast()
        check(r0.allSatisfy { $0.1 == 2 }, "with the recording running the file keeps time")
        main { self.playEvent(e, channels: [0]) }
        t = run(60)
        check(t.last!.a >= Self.own && ui().clip == nil && wrong(t.suffix(40), 1) == 0, "file → own clip: \(wrong(t.suffix(40), 1)) wrong steps")
        load("h264.mov"); run(40); main { self.goLive([0]) }
        t = run(20)
        check(t.suffix(10).allSatisfy { $0.a == Self.own + tick || $0.a >= Self.own + tick - 20 } && wrong(t.suffix(10), 1) == 0, "file → LIVE: the camera as it comes in")
        load("hang.mov"); run(10); main { self.playEvent(e, channels: [0]) }; run(20)
        check(ui().clip == nil && ch[0].coming == nil, "an own clip pressed meanwhile: the file does not come any more")
        load("hevc.mov"); run(60)
        records = false; outs[0] = nil
        main { self.closeStore() }
        t = run(60)
        check(zip(t, t.dropFirst()).allSatisfy { (0...2).contains($1.a - $0.a) } && t.last!.a - t.first!.a >= 57, "the recording is deleted meanwhile: the file plays on (\(t.last!.a - t.first!.a) pictures in 59 ticks)")
        settings.delayMode[0] = true
        check(main { self.playFile(self.clip("hevc.mov"), path: self.dir + "/hevc.mov", on: 0) } != nil && ch[0].coming == nil, "a deck in Delay takes none")
        settings.delayMode[0] = false
        weak var x = ch[0].file
        main { self.goLive([0]) }; run(60)
        check(x == nil, "off the deck: the file is let go")
        return fails
    }
    private func whole2(_ n: String) {
        let lost: Set<Int64> = Set([50, 51, 52, 120]).union(196..<200)
        load(n); run(60) { $0.a == 0 }
        let t = ticks[(ticks.count - 1)...] + run(230)
        let want = (0..<Int64(200)).map { f in (0...f).reversed().first { !lost.contains($0) }! }
        let got = t.prefix(200).map(\.a)
        check(got == want, "the picture before stands for them: \(zip(got, want).filter { $0 != $1 }.count) of 200 wrong")
        for (f, w) in [(Int64(52), Int64(49)), (121, 121), (120, 119), (198, 195), (53, 53)] {
            main { self.seekTimeline(10, channel: 0) }; run(30); main { self.seekTimeline(Double(f), channel: 0) }
            let t = run(40)
            if t.last!.a != w { check(false, "place \(f): \(t.last!.a), should be \(w)") }
        }
        check(true, "5 places in and next to them")
    }
}
setvbuf(stdout, nil, _IOLBF, 0)
var result = 0
/// The app's render thread has a real-time priority (SwitcherEngine); without it macOS takes this one off the processor
/// for 1 to 9 ms now and then, wherever it is, which measures macOS and not the decks.
func asRenderThread() {
    var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
    let ms = 1_000_000 * Double(tb.denom) / Double(tb.numer)
    var p = thread_time_constraint_policy_data_t(period: UInt32(16.7 * ms), computation: UInt32(8 * ms), constraint: UInt32(15 * ms), preemptible: 1)
    let n = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &p) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
        thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, n) } }
}
let th = Thread { asRenderThread(); result = ReplayEngine.shared.test(CommandLine.arguments[1]); print(result == 0 ? "ALL PASS" : "\(result) FAILED"); exit(result == 0 ? 0 : 1) }
th.qualityOfService = .userInteractive
th.start()
RunLoop.main.run()
