import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ m: String) { checks += 1; if !ok { failures += 1; print("FAIL: \(m)") } }
let enc = JSONEncoder(), dec = JSONDecoder()
func json(_ s: String) -> Data { s.data(using: .utf8)! }

// MARK: State round trip
do {
    var s = ReplayMacState()
    s.settings.cameraIDs = [UUID().uuidString, "", UUID().uuidString, ""]
    s.settings.codec = "prores_lt"; s.settings.inTransition = .stinger2; s.settings.delayMode = [true, false]; s.settings.preRoll = 2.5
    s.recording = true; s.started = 1_798_700_000.25; s.number = 7
    for n in 1...3 {
        s.clips.append(ReplayMacClip(event: ReplayEvent(number: n, inFrame: Int64(n * 1000), outFrame: Int64(n * 1000 + 300), camera: n - 1),
                                     ai: nil, export: n == 2 ? 0.4 : nil, inTime: 1000.5, outTime: 1005.5))
    }
    s.clips[0].event.name = "첫 골 \"3쿼터\" 🏀"
    s.questions = [.tooBig(seconds: 7200, needed: 1 << 40, usable: 5, max: 60), .mode(delay: true)]
    s.air = ["PGM", nil]
    s.recSlots = [UUID(), nil, nil, nil]; s.footage = [true, false, true, false]
    s.clock.marks = [.init(frame: 0, time: 1), .init(frame: 600, time: 12)]
    s.room = Array(repeating: .init(perHour: 5, hours: 2, free: 9), count: 4)
    s.place.sources = [ReplaySource(id: UUID(), number: 1, name: "CAM", hasAudio: true, soundOnly: false, size: "1920×1080")]
    let d = try! enc.encode(s), back = try! dec.decode(ReplayMacState.self, from: d)
    check(back == s, "state comes back the same"); check(back.whole, "state is whole")
    check(back.clips.map(\.event.id) == s.clips.map(\.event.id), "clips keep their ids")
    var ui = [ReplayChannelUI(), ReplayChannelUI()]
    ui[1].delay = true; ui[1].position = 123_456_789; ui[1].late.sound = 3
    let f = ReplayMacFast(channels: ui, status: ReplayStatus(), first: 3, head: 99, cams: Array(repeating: [0.1, 0.2], count: 4), ins: [[0, 0], [1, 1]], outs: [[0, 0], [0, 0]])
    let fb = try! dec.decode(ReplayMacFast.self, from: enc.encode(f))
    check(fb == f && fb.whole, "fast part comes back")
    var bad = f; bad.channels.removeLast(); check(!bad.whole, "one deck missing")
    bad = f; bad.cams[2] = [0]; check(!bad.whole, "one level missing")
    bad = f; bad.channels[0].camera = 9; check(!bad.whole, "camera 10")
    // a clip file of the other Mac on a deck
    var g = f; g.channels[0].clip = ReplayDeckClip(name: "Goal", mac: "Sub", number: 4, camera: 1, inText: "23:59:59:58", count: 540, rate: 60000.0 / 1001)
    let gb = try! dec.decode(ReplayMacFast.self, from: enc.encode(g))
    check(gb == g && gb.whole && gb.channels[0].clip?.title == "Goal" && fb.channels[0].clip == nil, "a deck's clip comes back")
    check(g.channels[0].clip!.dayTime(0) == "23:59:59:58" && g.channels[0].clip!.dayTime(3) == "00:00:00:01", "its time of day, over midnight")
    bad = g; bad.channels[0].clip!.rate = 0; check(!bad.whole, "a clip of 0 fps")
    bad = g; bad.channels[0].clip!.count = 0; check(!bad.whole, "a clip without pictures")
    var b2 = s; b2.air = []; check(!b2.whole, "state without decks")
    b2 = s; b2.clock.fps = 0; check(!b2.whole, "0 fps")
}

// MARK: Commands
do {
    let c = ReplayCmd(deck: 1, decks: [0, 1], camera: 3, clip: UUID(), frame: 5, shown: [-1, 77], number: 65535, pressed: 1_798_700_000.5, value: 0.25, on: true, text: "이름", yes: [.lock, .load])
    check(ReplayCmd.read(try! enc.encode(c)) == c, "a command comes back")
    check(ReplayCmd.read(json("{}")) == ReplayCmd(), "an empty one")
    for (s, why) in [(#"{"deck":2}"#, "deck C"), (#"{"deck":-1}"#, "deck −1"), (#"{"decks":[]}"#, "no decks"), (#"{"decks":[0,1,0]}"#, "3 decks"), (#"{"decks":[7]}"#, "deck 7"),
                     (#"{"camera":4}"#, "CAM 5"), (#"{"camera":9223372036854775807}"#, "CAM max"), (#"{"frame":-1}"#, "frame −1"), (#"{"frame":1099511627776}"#, "frame 2^40"),
                     (#"{"frame2":9223372036854775807}"#, "frame max"), (#"{"frame":1e300}"#, "frame 1e300"), (#"{"shown":[1]}"#, "one shown frame"), (#"{"shown":[1,-2]}"#, "shown −2"),
                     (#"{"number":65536}"#, "number"), (#"{"pressed":1e300}"#, "pressed 1e300"), (#"{"value":1e999}"#, "infinite"), (#"{"value":1e30}"#, "1e30"), (#"{"value":NaN}"#, "NaN"),
                     (#"{"value":"5"}"#, "text for a number"), (#"{"count":2147483648}"#, "count"), (#"{"clip":"nobody"}"#, "clip id"), (#"{"yes":["everything"]}"#, "unknown answer"),
                     (#"{"text":"a\u0000b"}"#, "NUL"), ("[1,2]", "a list"), ("", "nothing"), ("{", "half a command")] {
        check(ReplayCmd.read(json(s)) == nil, "refused: \(why)")
    }
    check(ReplayCmd.read(json("{\"text\":\"" + String(repeating: "x", count: 2001) + "\"}")) == nil, "long text")
    check(ReplayCmd.read(json("{\"text\":\"" + String(repeating: "x", count: 100_000) + "\"}")) == nil, "huge command")
    check(ReplayCmd.read(try! enc.encode(ReplayCmd(clips: (0..<1001).map { _ in UUID() }))) == nil, "1001 clips")
    check(ReplayCmd.read(try! enc.encode(ReplayCmd(clips: (0..<1000).map { _ in UUID() }))) != nil, "1000 clips fit")
    check(ReplayVerb(rawValue: "cut") == nil && ReplayVerb(rawValue: "stream") == nil, "no cut, no stream")
    for p in ["/Volumes/SSD/Replay", "~/Movies/HongMix", "~"] { check(ReplayCmd.isFolder(p), "folder \(p)") }
    for p in ["", "Movies", "/a/../etc", "~root/x", "/a\0b", "/" + String(repeating: "a", count: 1001)] { check(!ReplayCmd.isFolder(p), "no folder: \(p.prefix(12))") }
}

// MARK: Settings and export options
do {
    let now = ReplaySettings()
    func patch(_ f: (inout ReplaySettings) -> Void) -> Data? { var n = now; f(&n); return ReplayPatch.diff(try! enc.encode(now), try! enc.encode(n)) }
    func use(_ d: Data?) -> ReplaySettings? { d.flatMap { ReplayRemote.settings(now, patch: $0, players: 8) } }
    check(patch { _ in } == nil, "no change = nothing to send")
    let p = patch { $0.preRoll = 1.5 }!
    check(ReplayPatch.keys(p) == ["preRoll"], "only what changed is sent")
    var other = now; other.keepGB = 50
    let both = ReplayRemote.settings(other, patch: p, players: 8)
    check(both?.keepGB == 50 && both?.preRoll == 1.5, "the main Mac's own change stays")
    check(use(patch { $0.codec = "h264"; $0.quality = 60_000 })?.quality == 60_000, "H.264 60")
    check(use(patch { $0.folder = "~/Movies/R" })?.folder == "~/Movies/R", "folder")
    check(use(patch { $0.outTransition = .stinger4 })?.outTransition == .stinger4, "stinger")
    for (d, why) in [(#"{"codec":"av1"}"#, "codec"), (#"{"quality":0}"#, "quality 0"), (#"{"quality":2147483647}"#, "quality max"), (#"{"hevcQuality":1000}"#, "HEVC quality"),
                     (#"{"maxGB":-5}"#, "−5 GB"), (#"{"maxGB":1e300}"#, "1e300 GB"), (#"{"keepGB":3}"#, "keep 3 GB"), (#"{"preRoll":99}"#, "pre-roll 99"), (#"{"videoCuePlayer":9}"#, "player 9"),
                     (#"{"videoCuePlayer":0}"#, "player 0"), (#"{"inDurationMs":-1}"#, "−1 ms"), (#"{"inTransition":"boom"}"#, "transition"), (#"{"folder":"../x"}"#, "folder"),
                     (#"{"autoDelete":"yes"}"#, "text for yes / no"), (#"{"cameraIDs":["x"]}"#, "cameras have their own command"), (#"{"delayMode":[true,true]}"#, "delay has its own"),
                     (#"{"newThing":1}"#, "unknown field"), ("{}", "empty"), ("[]", "a list")] {
        check(use(json(d)) == nil, "settings refused: \(why)")
    }
    var o = ReplayExportOptions(); o.folder = "~/Movies/X"; o.aspect = 1
    check(ReplayRemote.export(try! enc.encode(o))?.folder == NSHomeDirectory() + "/Movies/X", "export folder in full")
    for f in [{ $0.aspect = 9 }, { $0.cropX = 2 }, { $0.speed = -1 }, { $0.pad = 500 }, { $0.codec = "x" }, { $0.folder = "x" }] as [(inout ReplayExportOptions) -> Void] {
        var b = o; f(&b); check(ReplayRemote.export(try! enc.encode(b)) == nil, "export refused")
    }
    check(ReplayRemote.export(nil) == nil && ReplayRemote.export(json("{}")) == nil, "no export options")
}

// MARK: The press → the frame
do {
    check(ReplayPress.late(pressed: 100, now: 100.2) > 0.199 && ReplayPress.late(pressed: 100, now: 100.2) < 0.201, "200 ms late")
    check(ReplayPress.late(pressed: nil, now: 5) == 0, "no offset: arrival")
    check(ReplayPress.late(pressed: 90, now: 100) == 1, "at most 1 s")
    check(ReplayPress.late(pressed: 101, now: 100) == 0, "never ahead")
    check(ReplayPress.late(pressed: .nan, now: 100) == 0, "NaN")
    func f(_ at: Double, _ speed: Double, _ late: Double) -> Int64 { ReplayPress.frame(at: at, speed: speed, late: late, fps: 60, first: 1000, head: 9000) }
    check(f(9000, 1, 0.2) == 8988, "LIVE goes back 12 frames")
    check(f(5000, 0.5, 0.2) == 4994, "50 %: 6 frames")
    check(f(5000, -1, 0.2) == 5012, "backwards: ahead")
    check(f(5000, 0, 1) == 5000, "a deck that stands")
    check(f(1005, 2, 1) == 1000 && f(8999, -2, 1) == 9000, "stays in the recording")
    check(f(.nan, 1, 0) == 1000, "NaN place")
    check(ReplayPress.shown(5000, number: 3, now: 65539, first: 1000, head: 9000) == 5000, "shown frame, 16 bit number")
    check(ReplayPress.shown(5000, number: 2, now: 3, first: 1000, head: 9000) == nil, "another recording")
    check(ReplayPress.shown(999, number: 3, now: 3, first: 1000, head: 9000) == nil && ReplayPress.shown(9001, number: 3, now: 3, first: 1000, head: 9000) == nil
          && ReplayPress.shown(-1, number: 3, now: 3, first: 1000, head: 9000) == nil, "gone or not there yet")
}

// MARK: Clock
do {
    // 3 h at 59.94, a mark a second, the recorder 25 ppm off and one 5 s stop: the few marks sent say every time to 1.5 frames
    let fps = 60000.0 / 1001
    var all: [ReplayClock.Mark] = [], few: [ReplayClock.Mark] = []
    var t = 1_798_700_000.0, n: Int64 = 100
    for i in 0..<10_800 { all.append(.init(frame: n, time: t)); ReplayClock.add(all.last!, to: &few, fps: fps); n += 60; t += 60 / fps * 1.000025; if i == 5000 { t += 5 } }
    var c = ReplayClock(); c.fps = fps; c.first = 100; c.head = n; c.marks = few; c.zone = 9 * 3600
    let worst = all.map { abs(c.time($0.frame)! - $0.time) }.max()!
    check(worst <= 1.5 / fps, "clock off by \(worst * fps) frames"); check(few.count < 100, "\(few.count) marks sent for 10800")
    c.exact = [.init(frame: 160, time: 5), .init(frame: 7000, time: 6)]
    check(c.time(160) == 5 && c.time(7000) == 6 && c.time(7001) != 6, "clips exactly as the main Mac shows them")
    c.exact = []
    check(ReplayClock().dayTime(5) == "--:--:--:--", "no clock yet")
    let at = all[4000].frame, text = c.dayTime(at)
    check(c.typed(text, now: at + 500).map { abs($0 - at) <= 2 } ?? false, "time typed back: \(text)")
    check(c.typed("+2", now: at) == at + 120 && c.typed("rubbish", now: at) == nil, "+2 s, rubbish")
    ReplayClock.trim(&few, first: 400_000)
    check(few.count >= 1 && few[0].frame <= 400_000, "old marks go, the one that covers the oldest frame stays")
    check(ReplayClock.elapsed(60, fps: fps) == "00:00:01:01" || ReplayClock.elapsed(60, fps: fps) == "00:00:01:00", "1 s")
}

// MARK: The code in the picture
struct Noise { var s: UInt64 = 42; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(UInt32.max >> 1) - 0.5 } }
do {
    var rnd = Noise()
    let code = ReplayFrameCode(number: 0x1ABCD, head: 36_000_123, decks: [-1, 1_099_511_627_770])
    check(ReplayFrameCode(bits: code.bits) == code && code.number == 0xABCD, "bits")
    var good = 0
    for i in 0..<160 { var b = code.bits; b[i].toggle(); if ReplayFrameCode(bits: b) != nil { good += 1 } }
    check(good == 0, "one wrong bit is noticed (\(good) not)")
    /// As the mixer draws it: a 960 × 8 strip scaled up into a W × H picture (luma), the rest a noisy scene.
    func picture(_ W: Int, _ H: Int, _ c: ReplayFrameCode?) -> [Double] {
        var p = (0..<W * H).map { _ in 120 + rnd.next() * 160 }
        guard let c else { return p }
        var strip = [UInt32](repeating: 0, count: 960 * 8)
        strip.withUnsafeMutableBytes { c.paint($0.baseAddress!, width: 960, height: 8, rowBytes: 960 * 4) }
        let r = ReplayFrameCode.rect(width: CGFloat(W), height: CGFloat(H))
        for y in Int(r.minY)..<min(H, Int(r.maxY.rounded(.up))) { for x in 0..<W {
            let sy = min(7, max(0, Int((Double(y) + 0.5 - Double(r.minY)) / Double(r.height) * 8)))
            p[y * W + x] = strip[sy * 960 + min(959, x * 960 / W)] & 0xff > 0 ? 235 : 16
        } }
        return p
    }
    /// 8 × 8 blocks through a DCT with coarse steps: what hard video compression does to it.
    func squeeze(_ p: [Double], _ W: Int, _ H: Int, step: Double) -> [Double] {
        var o = p
        let k = (0..<8).map { u in (0..<8).map { x in cos((2 * Double(x) + 1) * Double(u) * .pi / 16) * (u == 0 ? sqrt(0.125) : 0.5) } }
        for by in stride(from: H * 31 / 32 / 8 * 8, to: H - 7, by: 8) { for bx in stride(from: 0, to: W - 7, by: 8) {
            var t = [Double](repeating: 0, count: 64), q = t
            for u in 0..<8 { for y in 0..<8 { for x in 0..<8 { t[y * 8 + u] += p[(by + y) * W + bx + x] * k[u][x] } } }
            for v in 0..<8 { for u in 0..<8 { for y in 0..<8 { q[v * 8 + u] += t[y * 8 + u] * k[v][y] } } }
            for i in 0..<64 { q[i] = (q[i] / step).rounded() * step }
            t = [Double](repeating: 0, count: 64)
            for y in 0..<8 { for u in 0..<8 { for v in 0..<8 { t[y * 8 + u] += q[v * 8 + u] * k[v][y] } } }
            for y in 0..<8 { for x in 0..<8 { var s = 0.0; for u in 0..<8 { s += t[y * 8 + u] * k[u][x] }; o[(by + y) * W + bx + x] = s } }
        } }
        return o
    }
    func half(_ p: [Double], _ W: Int, _ H: Int, to w: Int, _ h: Int) -> [Double] {        // bilinear
        (0..<w * h).map { i in
            let x = (Double(i % w) + 0.5) * Double(W) / Double(w) - 0.5, y = (Double(i / w) + 0.5) * Double(H) / Double(h) - 0.5
            let x0 = max(0, min(W - 2, Int(x))), y0 = max(0, min(H - 2, Int(y))), fx = min(1, max(0, x - Double(x0))), fy = min(1, max(0, y - Double(y0)))
            return (p[y0 * W + x0] * (1 - fx) + p[y0 * W + x0 + 1] * fx) * (1 - fy) + (p[(y0 + 1) * W + x0] * (1 - fx) + p[(y0 + 1) * W + x0 + 1] * fx) * fy
        }
    }
    func read(_ p: [Double], _ W: Int, _ H: Int, noise: Double = 0) -> ReplayFrameCode? {
        let q = p.map { Int(min(255, max(0, $0 + rnd.next() * 2 * noise))) }
        return ReplayFrameCode.read(width: W, height: H) { q[$1 * W + $0] }
    }
    for (W, H) in [(1920, 1080), (1280, 720), (3840, 2160)] {
        let p = picture(W, H, code)
        check(read(p, W, H) == code, "\(W)×\(H) clean")
        check(read(p, W, H, noise: 60) == code, "\(W)×\(H) noise ±60")
    }
    let p = picture(1920, 1080, code)
    for step in [20.0, 60, 120] { check(read(squeeze(p, 1920, 1080, step: step), 1920, 1080, noise: 20) == code, "compressed, step \(Int(step)), noise ±20") }
    check(read(half(p, 1920, 1080, to: 1280, 720), 1280, 720, noise: 30) == code, "1080 → 720, noise ±30")
    check(read(half(p, 1920, 1080, to: 960, 540), 960, 540, noise: 30) == code, "1080 → 540, noise ±30")
    check(read(p.map { 60 + ($0 - 16) * 0.45 }, 1920, 1080, noise: 15) == code, "grey instead of black and white")
    var wrong = 0
    for _ in 0..<20 { if read(picture(1280, 720, nil), 1280, 720) != nil { wrong += 1 } }
    check(wrong == 0, "no code in a picture without one")
    check(read([Double](repeating: 16, count: 1280 * 720), 1280, 720) == nil, "a black picture")
    check(ReplayFrameCode.read(width: 10, height: 10) { _, _ in 0 } == nil, "tiny")
}

// MARK: The choices of the settings page
do {
    var s = ReplayMacSetup(); s.watch = .combined; s.receive[2] = .ndi; s.back = .folder; s.folder = "/Volumes/NAS"
    check(try! dec.decode(ReplayMacSetup.self, from: enc.encode(s)) == s, "setup comes back")
    let cam = UUID(), cam2 = UUID()
    var f = ReplayMacSetup(); f.choose(1, .ndi, cam)
    check(f.way(cam) == .ndi && f.way(cam2) == nil && f.from[1] == cam, "a CAM takes a camera of the main Mac")
    f.placed[1] = cam; f.choose(1, .omt, cam); check(f.placed[1] == cam && f.way(cam) == .omt, "another way, same camera: its source stays")
    f.choose(3, .ndi, cam); check(f.from == [nil, nil, nil, cam] && f.placed[1] == nil, "one camera, one CAM")
    f.choose(3, .card, cam); check(f.from == [nil, nil, nil, nil], "a capture card takes none")
    let b = try! dec.decode(ReplayMacSetup.self, from: json(#"{"watch":"later","receive":["omt"],"back":3}"#))
    check(b.watch == .monitor && b.receive.count == 4 && b.back == .live, "unknown choices = the defaults")
}

print(failures == 0 ? "replaylink: all \(checks) checks passed" : "replaylink: \(failures) of \(checks) failed")
exit(failures == 0 ? 0 : 1)
