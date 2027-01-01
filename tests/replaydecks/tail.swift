final class ReplayEngine {
    nonisolated(unsafe) static let shared = ReplayEngine()
    static let cams = ReplaySettings.maxCameras
    private static let audioStream = Int32(4)
    private static func camAudioStream(_ k: Int) -> Int32 { Int32(5 + k) }
    struct Format { var width = 16, height = 16 }
    final class Stress { var lastMessage = ""; func programStressed(within: Double) -> Bool { false } }
    private let engine: Stress? = nil
    private let lock = NSLock()
    private var ch = [ChannelState(), ChannelState()]
    private var inputsByChannel: [Int: [ReplayInput]] = [:]
    private var store: OpaquePointer?
    private var outs = [OpaquePointer?](repeating: nil, count: 4)
    private var recCodec = "h264"
    private var liveFrames = [CVPixelBuffer?](repeating: nil, count: 4)
    private var head: Int64 = -1
    private var recordingGap: (from: Int64, to: Int64)?         // up to 3.0.4
    private var recordingGaps: [(from: Int64, to: Int64)] = [], camGaps = [[(from: Int64, to: Int64)]](repeating: [], count: 4), camFed = [Int64](repeating: -1, count: 4)
    private var aiIndex: [AIClipRef] = []
    private var playerSmooth = true, playerAI = false, playerAudioFollow = true
    private var fps = 59.94, programFps = 59.94
    private var format = Format()
    let deckSlots = [VideoSlot(), VideoSlot()]
    func attach(_ i: ReplayInput, channel: Int) { lock.lock(); inputsByChannel[channel, default: []].append(i); lock.unlock() }
    func detach(_ i: ReplayInput) {}
    private func publishUI() {}
    private func eventFinished(channels: [Int]) {}
    private static func decodeHW(_ dec: OpaquePointer, _ data: UnsafeMutablePointer<UInt8>, _ n: Int32, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        guard let pb = PixelBufferFactory.makeBuffer(pool: picturePool) else { return nil }
        usleep(2000)
        CVPixelBufferLockBaseAddress(pb, []); defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        memcpy(CVPixelBufferGetBaseAddress(pb)!, data, 16)
        return pb
    }
    // ENGINE

    // MARK: the test
    struct Tick { var a: Int64 = -1, b: Int64 = -1, sound: Int64 = -1 }
    private var ticks: [Tick] = []
    private var tick: Int64 = -1
    private let a = ReplayInput(), b = ReplayInput()
    static let segment: Int64 = 120, delay: Int64 = 300
    private var nextDue = 0.0
    private var wave: [Float] = []              // A's sound as the mixer gets it, left channel; a gap is silence
    private var lose = false                    // the encoder loses CAM 1's picture of this tick

    /// What the render thread does in a tick: takes the pictures and the sound, records, wakes the player.
    private func render() {
        VideoSlot.renderTickID += 1
        var t = Tick()
        a.showUpcomingIfDue(); b.showUpcomingIfDue()
        t.a = number(a.video.latest())?.frame ?? -1
        t.b = number(b.video.latest())?.frame ?? -1
        let s = a.audio.read(800); _ = b.audio.read(800)
        t.sound = s.count == 1600 ? Int64(s[1500].rounded()) : -1        // behind the 5 ms fade
        for k in 0..<800 { wave.append(k * 2 < s.count ? s[k * 2] : 0) }
        ticks.append(t)
        tick += 1
        var pic = [UInt8](repeating: 7, count: 20_000)
        var live = [CVPixelBuffer?](repeating: nil, count: 4)
        for cam in 0..<3 {
            live[cam] = PixelBufferFactory.makeBuffer(pool: picturePool)
            if let pb = live[cam] {
                CVPixelBufferLockBaseAddress(pb, [])
                let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: Int64.self); p[0] = tick; p[1] = Int64(cam)
                CVPixelBufferUnlockBaseAddress(pb, [])
            }
            if cam == 0, lose { continue }
            pic.withUnsafeMutableBytes { $0.storeBytes(of: tick, as: Int64.self); $0.storeBytes(of: Int64(cam), toByteOffset: 8, as: Int64.self) }
            mc_replay_store_write(store, Int32(cam), tick, pic, Int32(pic.count))
        }
        let sound = [Float](repeating: Float(tick), count: 1600)
        sound.withUnsafeBytes { p in for st in [Int32(4), 5, 6, 7] { mc_replay_store_write(store, st, tick, p.baseAddress!.assumingMemoryBound(to: UInt8.self), 6400) } }
        lock.lock()
        if head >= 0, tick - head > 2 { recordingGaps.append((head + 1, tick)); recordingGap = (head + 1, tick) }
        for k in 0..<3 {
            if camFed[k] >= 0, tick - camFed[k] > 2 { camGaps[k].append((camFed[k] + 1, tick)) }
            camFed[k] = tick
        }
        liveFrames = live
        head = tick; lastHook = CACurrentMediaTime(); hookTickID = VideoSlot.renderTickID
        let k = kick
        lock.unlock()
        k?.add(data: 1)
    }
    private func run(_ n: Int, _ each: (Int) -> Void = { _ in }) -> ArraySlice<Tick> {
        let from = ticks.count
        for i in 0..<n {
            nextDue += 1 / 59.94
            let wait = nextDue - CACurrentMediaTime()
            if wait > 0 { usleep(UInt32(wait * 1e6)) } else if wait < -0.1 { nextDue = CACurrentMediaTime() }
            each(i); render()
        }
        return ticks[from...]
    }
#if NEW
    private func lateReads2() -> [ReplayLate] { lateReads }
#else
    private func lateReads2() -> [Int] { [] }
#endif
    private func setB(_ f: (inout ChannelState) -> Void) { lock.lock(); f(&ch[1]); ch[1].gen += 1; lock.unlock() }
    private var fails = 0
    private func check(_ ok: Bool, _ what: String) { print((ok ? "PASS  " : "FAIL  ") + what); if !ok { fails += 1 } }
    /// Extra ticks a picture stayed, and ticks whose sound was not the one after the last.
    private func held(_ t: ArraySlice<Tick>, _ k: KeyPath<Tick, Int64>) -> Int { zip(t, t.dropFirst()).filter { $1[keyPath: k] <= $0[keyPath: k] }.count }
    private func skipped(_ t: ArraySlice<Tick>, _ k: KeyPath<Tick, Int64>) -> Int { zip(t, t.dropFirst()).filter { $1[keyPath: k] > $0[keyPath: k] + 1 }.count }
    private func good(_ t: ArraySlice<Tick>, _ what: String) {
        let h = held(t, \.a), s = skipped(t, \.a), g = held(t, \.sound) + skipped(t, \.sound), off = Set(t.map { $0.sound - $0.a })
        check(h == 0 && s == 0 && g == 0, "\(what): Delay A held \(h), skipped \(s), sound breaks \(g) of \(t.count) ticks (sound - picture \(off.sorted().prefix(4)))")
    }
    /// B as an operator uses it: jumps to other footage, backwards, 2x.
    private func busyB(_ i: Int) {
        guard i % 25 == 0 else { return }
        let h = Double(tick)
        setB { s in
            s.live = false; s.playing = true; s.camera = (i / 25) % 3; s.stopFrame = nil
            s.pos = max(10, h - [500, 200, 380, 150, 640][(i / 25) % 5]); s.reverse = (i / 25) % 4 == 2; s.speed = (i / 25) % 4 == 3 ? 2 : 1
        }
    }

    func test(_ dir: String) -> Int {
        store = mc_replay_store_open2(dir, 9, Int32(Self.segment), 64 << 20, 0)
        for k in 0..<3 { outs[k] = OpaquePointer(bitPattern: 1) }
        b.config.replayChannel = 1
        attach(a, channel: 0); attach(b, channel: 1)
        let k = DispatchSource.makeUserDataAddSource(queue: queue)
        k.setEventHandler { [weak self, unowned k] in self?.playerTick(steps: max(1, min(10, Int(k.data)))) }
        k.resume()
#if NEW
        for d in decks { d.kick.setEventHandler { [weak self, unowned d] in self?.deckTick(d) }; d.kick.activate() }
#endif
        kick = k
        lock.lock(); ch[0].live = false; ch[0].delay = true; ch[0].target = Self.delay; ch[0].building = true; ch[0].gen += 1; lock.unlock()
        nextDue = CACurrentMediaTime()
        _ = run(Int(Self.delay) + 60)

        // no trouble with the disk: everything still does what it did
        good(run(60), "quiet disk")
        // LIVE and back, as LIVE and Set do it
        func change(_ f: (inout ChannelState) -> Void) { lock.lock(); f(&ch[0]); ch[0].gen += 1; lock.unlock() }
        func click(_ from: Int) -> Float { zip(wave[from...], wave[from...].dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
        func smooth(_ from: Int, _ what: String) {
            let c = click(from), most = Float(tick) / 240 * 2 + 2           // the 5 ms fade of the whole level, twice; a hard cut is `tick`
            check(c <= most, "\(what): no click, largest step \(c) of \(tick) (at most \(most))")
        }
        for round in 1...2 {
            var w = wave.count
            change { $0.held = false; $0.target = 0; $0.building = false; $0.shown = -1 }
            _ = run(10)
            var l = run(120)
            good(l, "LIVE \(round)")
            check(l.allSatisfy { abs($0.sound - $0.a) <= 1 }, "LIVE \(round): the sound is there, at most a frame from its picture")
            smooth(w, "to LIVE \(round)")
            if round == 2 {                      // Hold at LIVE, then on from there
                let was = lateReads2()
                change { $0.held = true }
                l = run(60)
                check(l.suffix(50).allSatisfy { $0.sound <= 0 } && Set(l.suffix(40).map(\.a)).count == 1, "Hold at LIVE: one picture, no sound")
                lock.lock(); ch[0].held = false; ch[0].target = max(0, head - Int64(ch[0].pos)); ch[0].building = false; ch[0].gen += 1; let grown = ch[0].target; lock.unlock()
                _ = run(20)
                good(run(60), "Hold at LIVE released, \(grown) frames late")
                check(lateReads2() == was, "Hold at LIVE counts nothing")
            }
            w = wave.count
            let at = tick
            change { $0.target = Self.delay; $0.pos = Double(at - Self.delay); $0.shown = -1 }
            l = run(60)
            let newer = l.enumerated().dropFirst(2).filter { $1.sound > at + Int64($0) - Self.delay + 4 }.count
            let seen = l.dropFirst(2).filter { $0.a > at + 1 }.count
            check(newer == 0 && seen == 0, "delayed again \(round): \(newer) ticks of live sound, \(seen) newer live pictures; first delayed picture after \(l.firstIndex { $0.a < at - 200 }.map { $0 - l.startIndex } ?? -1) ticks")
            smooth(w, "delayed again \(round)")
            good(run(60), "delayed again \(round), then")
        }
        setB { $0.live = false; $0.playing = true; $0.camera = 1; $0.pos = 40 }
        var t = run(60)
        let first = t.firstIndex { $0.b >= 41 && $0.b < 100 }.map { $0 - t.startIndex } ?? 99
        check(first <= 6 && held(t.suffix(45), \.b) == 0 && skipped(t.suffix(45), \.b) == 0, "B: a jump shows after \(first) ticks and plays on")
        setB { $0.reverse = true; $0.pos = 300 }
        t = run(60)
        let back = zip(t.suffix(45), t.suffix(45).dropFirst()).filter { $1.b != $0.b - 1 }.count
        check(back == 0, "B: backwards, \(back) wrong steps")
        setB { $0.reverse = false; $0.speed = 2; $0.pos = 30 }
        t = run(60)
        let fast = zip(t.suffix(45), t.suffix(45).dropFirst()).filter { $1.b != $0.b + 2 }.count
        check(fast == 0, "B: 2x, \(fast) wrong steps")
        setB { $0.speed = 0.5; $0.pos = 60 }
        t = run(60)
        let slow = zip(t.suffix(44), t.suffix(44).dropFirst(2)).filter { $1.b != $0.b + 1 }.count
        check(slow == 0, "B: half speed, \(slow) wrong steps")

        // the disk stands still at every file change, as an exFAT SSD does
        func stall(_ ms: Int32) { if (tick + 1) % Self.segment == 0 { test_block(ms) } }
        setB { $0.live = true }
        good(run(480) { _ in stall(600) }, "0.6 s stall at each file change, B on LIVE")
        good(run(600) { i in stall(600); self.busyB(i) }, "0.6 s stalls, B jumps, backwards, 2x")
#if NEW
        mc_replay_debug_slow_opens(200)
        good(run(360) { i in self.busyB(i) }, "every file opens 0.2 s late, B jumps, backwards, 2x")
        mc_replay_debug_slow_opens(0)
#endif
        mc_replay_debug_slow_reads(200, 40)
        good(run(360) { i in self.busyB(i) }, "every 40th read (pictures and sound) 0.2 s late, B jumps")
        mc_replay_debug_slow_reads(0, 1)
        _ = run(120)
        good(run(300) { i in if i == 10 { test_block(2000) }; self.busyB(i) }, "2 s stall, B jumps")
        // two tables
        setB { $0.live = false; $0.delay = true; $0.playing = false; $0.reverse = false; $0.speed = 1; $0.camera = 1; $0.target = 420; $0.pos = Double(tick - 420); $0.shown = -1; $0.held = false; $0.building = false }
        _ = run(150)
        t = run(480) { i in if i == 200 { test_block(2000) } else if i < 100 || i > 340 { stall(600) } }
        good(t, "two Delays, 0.6 s and 2 s stalls")
        check(held(t, \.b) == 0 && skipped(t, \.b) == 0, "two Delays: B held \(held(t, \.b)), skipped \(skipped(t, \.b))")
#if NEW
        check(!lateReads.contains { $0.any }, "nothing counted as late so far \(lateReads.map { [$0.pictures, $0.longest, $0.sound] })")
        // longer than the reserve: it has to be late, and the count has to be the truth
        _ = run(120)
        t = run(420) { i in if i == 10 { test_block(4000) } }
        let l = lateReads[0], really = held(t, \.a)
        check(really > 0 && abs(l.pictures - really) <= 1 && l.longest > 0 && l.sound > 0, "4 s stall: A held \(really) on air, counted \(l.pictures), longest \(l.longest), sound \(l.sound)")
        good(run(60), "and it goes on afterwards")
        reportLate()
        // Hold, a new value and a new angle are the operator's doing: not late
        let before = lateReads[0]
        for f in [{ $0.held = true }, { $0.held = false; $0.target = 500; $0.pos -= 160; $0.shown = -1 }, { $0.camera = 2 }] as [(inout ChannelState) -> Void] {
            lock.lock(); f(&ch[0]); ch[0].gen += 1; lock.unlock()
            _ = run(40)
        }
        check(lateReads[0] == before, "Hold, a new delay, a new angle count nothing")
        check(number(a.video.latest())?.cam == 2, "the new angle is on air")
        // the first picture of a change does not come: that is late too, after half a second
        var was = lateReads[0]
        t = run(300) { i in if i == 10 { test_block(3000); lock.lock(); ch[0].camera = 0; ch[0].gen += 1; lock.unlock() } }
        var n = lateReads[0].pictures - was.pictures
        let stood = held(t, \.a)
        check(stood > 60 && abs(n - (stood - 29)) <= 3 && lateReads[0].sound > was.sound, "new angle on a disk that stands still: A stood \(stood) ticks, counted \(n), sound \(lateReads[0].sound - was.sound)")
        good(run(60), "and then")
        // lost while recording: the picture before it is on air twice
        was = lateReads[0]
        lock.lock(); var gone = gapCount; let target = Int(ch[0].target); lock.unlock()
        t = run(target + 60) { i in self.lose = i == 10 || i == 20 || i == 30 }
        lock.lock(); gone = gapCount - gone; lock.unlock()
        n = lateReads[0].pictures - was.pictures
        check(held(t, \.a) == 3 && n == 3 && gone == 3, "3 pictures lost while recording: held \(held(t, \.a)), counted \(n), missing \(gone)")
        // Replay's recording was stopped twice, both pauses still in the footage; the camera's first picture comes 5 frames after the sound
        was = lateReads[0]
        lock.lock(); gone = gapCount; lock.unlock()
        var pauses: [(Int64, Int64)] = []
        t = run(target + 500) { i in
            if i == 30 || i == 150 { pauses.append((self.tick + 1, self.tick + 100)); self.tick += 100 }
            self.lose = (30..<35).contains(i) || (150..<155).contains(i)
        }
        lose = false
        lock.lock(); gone = gapCount - gone; lock.unlock()
        let inside = t.filter { x in pauses.contains { x.a >= $0.0 && x.a <= $0.1 || x.sound >= $0.0 && x.sound <= $0.1 } }.count
        let stands = pauses.map { p in t.filter { $0.a == p.0 - 1 }.count }
        check(lateReads[0] == was && gone == 0 && inside == 0, "two pauses of the recording: counted late \(lateReads[0].pictures - was.pictures), missing \(gone), ticks inside a pause \(inside)")
        check(stands.allSatisfy { abs($0 - 106) <= 3 }, "the picture before each pause stands for \(stands) ticks (100 and the 5 before the camera's first)")
        good(run(60), "after the pauses")
        // Replay → Delay off air: a picture that waits for its tick must not come back
        queue.sync {}; decks[0].queue.sync {}
        if let pb = PixelBufferFactory.makeBuffer(pool: picturePool) {
            a.setUpcoming([(pb, VideoSlot.renderTickID &+ 1, 1)])
            a.dropPictures()
            VideoSlot.renderTickID += 1
            a.showUpcomingIfDue()
            check(a.video.latest() == nil, "dropped pictures stay away")
        }
#endif
        let bytes = mc_replay_store_ahead_bytes(store)
        check(bytes > 0 && bytes < 200 << 20, "read-ahead holds \(bytes >> 10) KB")
        lock.lock(); let st = store; store = nil; lock.unlock()
        queue.sync {}
#if NEW
        closeDecoders()
#endif
        mc_replay_store_close(st, 1)
        return fails
    }
}
let dir = NSTemporaryDirectory() + "hm-decks-\(getpid())"
var result = 0
let th = Thread { result = ReplayEngine.shared.test(dir); print(result == 0 ? "ALL PASS" : "\(result) FAILED"); exit(result == 0 ? 0 : 1) }
th.qualityOfService = .userInteractive
th.start()
RunLoop.main.run()
