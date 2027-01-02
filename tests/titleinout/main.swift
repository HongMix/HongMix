import Foundation
import CoreGraphics
import CoreText
import os

var failures = 0
func check(_ ok: Bool, _ what: String) { if ok { print("  ok  \(what)") } else { failures += 1; print("  FAIL \(what)") } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) <= e }

func field(_ id: String, _ edit: (inout TitleField) -> Void = { _ in }) -> TitleField {
    var f = TitleField(id: id, text: id, x: 0, y: 0, w: 0.5, h: 0.1)
    edit(&f)
    return f
}
func title(_ fields: [TitleField], seconds: Double = 0.5) -> TitleDocument {
    var d = TitleDocument(template: .lowerThird)
    d.fields = fields
    d.animateSeconds = seconds
    return d
}
let noMedia: (TitleField) -> Double = { _ in 0 }

for fps in [60000.0 / 1001, 50, 25] {
    let f = 1 / fps, tag = String(format: "%.2f", fps)
    print("Fields at \(tag)")
    let plain = field("plain") { $0.inDuration = 0.4 }
    let late = field("late") { $0.inDelay = 1; $0.inDuration = 0.4; $0.outDelay = 0.3 }
    let auto = field("auto") { $0.showUntil = 2; $0.outDuration = 0.4 }
    let own = field("own") { $0.animIn = "slideLeft"; $0.animOut = "wipe"; $0.outDelay = 0.2; $0.outDuration = 0.6 }
    let doc = title([plain, late, auto, own])

    // OUT pressed at every frame of the first 3 s: no field may come (back) in, and none may jump
    var jumps: [String] = [], returns: [String] = [], left: [String] = [], grows: [String] = []
    for p in stride(from: 0.0, to: 3, by: f) {
        let end = TitleTimeline.outLeft(doc, TitleClock(t: p, outT: 0, rest: false), durations: noMedia)
        for x in doc.fields {
            var before = TitleTimeline.presence(x, doc, TitleClock(t: p, outT: nil, rest: false)).amount
            let limit = f / 0.4 + 1e-6              // the shortest In / Out here is 0.4 s
            for o in stride(from: 0.0, through: 2, by: f) {
                let a = TitleTimeline.presence(x, doc, TitleClock(t: p + o, outT: o, rest: false)).amount
                if abs(a - before) > limit { jumps.append("\(x.id) out@\(p) +\(o): \(before) -> \(a)") }
                if a > before + 1e-9 { grows.append("\(x.id) out@\(p) +\(o): \(before) -> \(a)") }
                if p < x.inDelay && a > 0 { returns.append("\(x.id) out@\(p) +\(o): \(a)") }
                if o >= end.seconds + 1e-6 && a > 0.001 { left.append("\(x.id) out@\(p) +\(o): \(a)") }
                before = a
            }
        }
    }
    check(jumps.isEmpty, "no field jumps, whenever OUT is pressed \(jumps.first ?? "")")
    check(returns.isEmpty, "a field that was not in yet stays out \(returns.first ?? "")")
    check(grows.isEmpty, "no field goes on coming in after OUT \(grows.first ?? "")")
    check(left.isEmpty, "nothing is left when the overlay goes (outLeft) \(left.first ?? "")")
    let gone = TitleTimeline.presence(auto, doc, TitleClock(t: 5.1, outT: 0.1, rest: false)).amount
    check(gone == 0, "a field that left by itself does not come back at OUT")

    // the whole title: In, OUT halfway, IN again halfway, OUT twice
    var life = TitleLife(), last = 0.0, biggest = 0.0
    let s = 0.5, half = (0.25 / f).rounded() * f
    func step(_ now: Double) {
        let a = life.amount(now, seconds: s)
        biggest = max(biggest, abs(a - last)); last = a
    }
    life.take(100)
    check(life.amount(100, seconds: s) == 0, "the first frame of an In is empty")
    var now = 100.0
    while now < 100 + half { now += f; step(now) }
    life.out(now, seconds: s, settled: 0.5); step(now)
    let atOut = last
    for _ in 0..<3 { now += f; step(now) }
    life.out(now, seconds: s, settled: 0.5); step(now)          // a second OUT changes nothing
    check(last < atOut && life.leaving, "OUT during In goes back from there")
    life.turnRound(now, seconds: s); step(now)
    check(!life.leaving, "IN during OUT turns it round")
    while !life.arrived(now, seconds: s) { now += f; step(now) }
    check(near(last, 1), "… and it is fully in")
    check(biggest <= f / s + 1e-6, "no step bigger than one frame's (\(biggest))")

    // the same for the clock of the fields
    life = TitleLife(); life.take(100)
    life.out(103, seconds: s, settled: 1.4)
    var c = life.clock(103 + 5 * f)
    check(near(c.outT ?? -1, 5 * f, 1e-9) && near(c.t, 3 + 5 * f, 1e-9), "OUT: the field clock runs on")
    life.turnRound(103 + 5 * f, seconds: s)
    c = life.clock(103 + 7 * f)
    check(near(c.outT ?? -1, 3 * f, 1e-9), "turned round: the Out runs backwards")
    c = life.clock(103 + 12 * f)
    check(c.outT == nil && near(c.t, 3 + 2 * f, 1e-9), "… then the title goes on from where OUT was pressed")
}

print("OUT 1.5 s into a GT lower third (name bar: In 1-3 s, Out 1-3 s)")
do {
    let bar = field("bar") { $0.animIn = "wipe"; $0.animOut = "wipe"; $0.inDelay = 1; $0.inDuration = 2; $0.outDelay = 1; $0.outDuration = 2 }
    func at(_ press: Double, _ o: Double) -> Double { TitleTimeline.presence(bar, title([bar]), TitleClock(t: press + o, outT: o, rest: false)).amount }
    check(near(at(1.5, 0), 0.25) && near(at(1.5, 1), 0.125) && near(at(1.5, 2), 0), "half in: it turns back at once (\(at(1.5, 1)) after 1 s)")
    check(near(at(5, 0.9), 1) && near(at(5, 2), 0.5) && near(at(5, 3), 0), "fully in: it waits for its own Out delay")
}

print("OUT before anything is in")
let slow = title([field("a") { $0.inDelay = 1 }, field("b") { $0.inDelay = 2 }])
check(TitleTimeline.showsNothing(slow, TitleClock(t: 0.5, outT: 0, rest: false), durations: noMedia), "nothing shows yet: the In stops")
check(!TitleTimeline.showsNothing(slow, TitleClock(t: 1.5, outT: 0, rest: false), durations: noMedia), "one field is in: a normal Out")
check(!TitleTimeline.showsNothing(title([field("a") { $0.animOut = "none"; $0.animIn = "fade" }]), TitleClock(t: 3, outT: 0, rest: false), durations: noMedia),
      "a field without an Out still shows (the channel's effect takes it out)")

print("Written while it goes out")
do {
    func names(_ a: String, _ b: String) -> TitleDocument { title([field("Name") { $0.text = a }, field("Town") { $0.text = b }]) }
    var p = TitlePicture(names("Emma", "Utrecht"))
    p.write(names("Tom", "Utrecht"), hold: true)
    check(p.shown == names("Emma", "Utrecht"), "the next name does not show on the way out")
    p.write(names("Tom", "Delft"), hold: true)
    check(p.shown == names("Emma", "Utrecht") && p.waiting == names("Tom", "Delft"), "later writes add up, never two names mixed")
    p.run("Town", "00:12")
    check(p.shown == names("Emma", "00:12"), "a running clock goes on")
    check(p.release() && p.shown == names("Tom", "Delft") && p.waiting == nil, "gone: all of it goes in")
    check(!p.release(), "… once")
    p.write(names("Ann", "Delft"), hold: false)
    check(p.shown == names("Ann", "Delft"), "not leaving: at once")
    p.write(names("Bo", "Delft"), hold: true); p.write(names("Ann", "Delft"), hold: true)
    check(p.waiting == nil, "written back to what it shows: nothing waits")
    p.write(names("Bo", "Delft"), hold: true); p.write(names("Cas", "Delft"), hold: false)
    check(p.shown == names("Cas", "Delft") && !p.release(), "an older text can't come after a newer one")
    p.run("Town", "00:13"); p.write(names("Cas", "00:13"), hold: true)
    check(p.waiting == nil, "only the clock moved: nothing waits")
}

print("Steps on the program's frames")
var seed: UInt64 = 7
func jitter(_ most: Double) -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) * most }
for fps in [24000.0 / 1001, 25, 30000.0 / 1001, 30, 50, 60000.0 / 1001, 60] {
    let f = 1 / fps, t0 = 5000.0
    var old = 0, new = 0, last = (-1, -1), shownOld = -1, shownNew = -1
    var frames = TitleFrames(); frames.follow(tickAt: t0, fps: fps)
    // until 304/first fix: a timer every max(8, 500/fps) ms, steps counted from a moment of its own
    let poll = Double(max(8, Int(500 / fps))) / 1000, own = t0 - 0.37 * f
    var pollAt = t0 + 0.001, wake = frames.next(after: t0) + 0.0001
    for k in 1...600 {
        let sample = t0 + Double(k) * f + jitter(0.12 * f)          // the mixer takes the picture
        while pollAt + 0.002 < sample { shownOld = Int((pollAt - own) * fps); pollAt += poll }
        while true {
            let run = wake + jitter(0.15 * f), done = run + 0.35 * f
            if done >= sample { break }
            frames.follow(tickAt: t0 + (((run - t0) * fps).rounded(.down)) * f, fps: fps)
            shownNew = frames.step(run); wake = frames.next(after: run) + 0.0001
        }
        if k > 2 { if shownOld - last.0 != 1 { old += 1 }; if shownNew - last.1 != 1 { new += 1 } }
        last = (shownOld, shownNew)
    }
    print(String(format: "      %.3f: uneven steps in 600 frames: %d before, %d now", fps, old, new))
    check(new == 0, String(format: "%.2f: every frame its own step", fps))
}
do {
    var g = TitleFrames(); g.follow(tickAt: 100, fps: 50)
    let s = g.step(103.001)
    g.follow(tickAt: 103.02 + 0.004, fps: 50)          // after a stall the ticks lie 4 ms later
    check(abs(g.step(103.001 + 0.02) - s - 1) <= 1, "a moved render tick: no leap")
    check(g.next(after: 103.05) > 103.05 && g.next(after: 103.05) <= 103.07 + 1e-6, "next frame lies ahead")
}

print("First frame of an In")
check(TitleTimeline.startsEmpty(title([field("a")])), "whole-title animation: empty")
check(!TitleTimeline.startsEmpty(title([field("a") { $0.animIn = "none" }])), "a field without In: not empty")
check(TitleTimeline.startsEmpty(title([field("a") { $0.animIn = "none"; $0.inDelay = 1 }])), "… but empty with a delay")

print("Out length")
check(TitleTimeline.outLeft(title([field("a") { $0.animOut = "none"; $0.animIn = "fade" }]), TitleClock(t: 3, outT: 0, rest: false),
                            durations: noMedia).seconds == 0, "Out \"none\": nothing to wait for")
let movie = field("m") { $0.kind = .video; $0.mediaInEnd = 1; $0.mediaOutStart = 3 }
var l = TitleTimeline.outLeft(title([movie]), TitleClock(t: 5, outT: 0, rest: false), durations: { _ in 4 })
check(near(l.seconds, 1) && l.clears, "a movie's Out part: from its Out point to its end")
let still = field("m") { $0.kind = .video; $0.mediaLoop = true }
l = TitleTimeline.outLeft(title([still]), TitleClock(t: 5, outT: 0, rest: false), durations: { _ in 4 })
check(!l.clears, "a movie without an Out: not gone by itself, the overlay's own effect takes it out")

print("Countdown")
var cd = TitleCountdown(); cd.reset(to: 10); cd.start(100, set: 10)
check(near(cd.left(104), 6) && !cd.completes(104), "runs")
check(cd.completes(110) && !cd.completes(111), "completed: once")
cd.adjust(30, 120)
check(near(cd.left(121), 29), "+30 s after zero counts from now")
check(cd.completes(150), "… and completes again")
cd.start(200, set: 10)
check(near(cd.left(201), 9), "Start after zero: from the set time")
cd.pause(202); cd.resume(300)
check(near(cd.left(301), 7), "pause and go on")

print("Out with the overlay: setting")
check(title([]).outWithOverlay, "new titles: on")
var data = try JSONEncoder().encode(title([field("a")]))
check(try JSONDecoder().decode(TitleDocument.self, from: data).outWithOverlay, "saved and read back")
var o = try JSONSerialization.jsonObject(with: data) as! [String: Any]
o["outWithOverlay"] = nil
data = try JSONSerialization.data(withJSONObject: o)
check(!(try JSONDecoder().decode(TitleDocument.self, from: data).outWithOverlay), "a project from before: off")
check(TitleDocument.template(data)?.outWithOverlay == true, "a template file from before makes a new title: on")

print("Undo and live content")
let old = title([field("Score") { $0.text = "1" }, field("Name") { $0.text = "A" }])
var live = old; live.fields[0].text = "2"; live.fields[1].x = 0.3
let back = old.keepingLive(["Score"], from: live)
check(back.fields[0].text == "2" && back.fields[1].x == 0 && back.fields[1].text == "A", "undo keeps the live score, takes back the edit")
check(old.keepingLive([], from: live) == old, "nothing live: undo as before")

print("One-line fields and caption clear")
check(field("a") { $0.text = "a\nb" }.losesLineBreaks, "line break in a one-line field: noted")
check(!field("a") { $0.text = "a\nb"; $0.wrap = true }.losesLineBreaks, "wrapped field: fine")
check(CaptionEngine.dropping("one two three", nonSpace: 6) == "three", "cleared words stay away")
check(CaptionEngine.dropping("one", nonSpace: 6) == "" && CaptionEngine.dropping(" one", nonSpace: 0) == "one", "all or nothing cleared")

print("Titles drawn at the same moment do not colour each other")
do {
    func shape(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: String, round: Double = 0) -> TitleField {
        field(id) { $0.kind = .shape; $0.x = x; $0.y = y; $0.w = w; $0.h = h; $0.color = c; $0.cornerRadius = round }
    }
    func text(_ id: String, _ x: Double, _ y: Double, _ size: Double, _ c: String = "#FFFFFF", shadow: Bool = false) -> TitleField {
        field(id) { $0.text = id; $0.x = x; $0.y = y; $0.w = 0.48; $0.h = size * 1.4; $0.fontSize = size; $0.color = c; $0.shadow = shadow }
    }
    func with(_ e: TitleAnimation, _ f: [TitleField]) -> TitleDocument { var d = title(f); d.inOutEffect = e; return d }
    let big = with(.pop, [shape("Back", 0.04, 0.08, 0.92, 0.6, "#101830E0", round: 0.03), text("FULL SCREEN", 0.08, 0.12, 0.14, shadow: true), text("body text", 0.08, 0.35, 0.05)])
    let low = with(.fade, [shape("Bar", 0.06, 0.74, 0.52, 0.16, "#0B1F3AD9"), shape("Edge", 0.06, 0.74, 0.008, 0.16, "#E3B02A"), text("HEADLINE", 0.085, 0.755, 0.055), text("Description", 0.085, 0.83, 0.036, "#D0D8E8")])
    let table = with(.fade, [field("Table") { $0.kind = .table; $0.x = 0.1; $0.y = 0.1; $0.w = 0.5; $0.h = 0.5; $0.fontSize = 0.03
        $0.text = "#,Name,Pts\n" + (0..<12).map { "\($0),Player \($0),\($0 * 7)" }.joined(separator: "\n") }])
    let slide = with(.slideLeft, low.fields), rows = with(.fade, (0..<5).map { text("Row \($0)", 0.5, 0.1 + 0.08 * Double($0), 0.05) })
    let glow = with(.pop, [text("GLOW", 0.1, 0.2, 0.12), text("outline", 0.1, 0.5, 0.08, shadow: true)].enumerated().map { i, f in
        var f = f; if i == 0 { f.glowColor = "#FFAA00"; f.glowSize = 0.3 } else { f.strokeColor = "#C00020"; f.strokeWidth = 4 }; return f })
    let docs = [big, table, low, rows, low, slide, table, glow], W = 1920, H = 1080
    func picture(_ i: Int, _ step: Int) -> Data {
        var data = Data(count: W * H * 4)
        data.withUnsafeMutableBytes { p in
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let cg = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return }
            TitleRenderer.draw(docs[i], in: cg, width: CGFloat(W), height: CGFloat(H), anim: Double(step) / 18, countdown: "", tickerTime: 0, images: TitleImageCache())
        }
        return data
    }
    let steps = Array(3...18), alone = docs.indices.map { i in steps.map { picture(i, $0) } }
    let wrong = OSAllocatedUnfairLock(initialState: 0)
    for _ in 0..<8 {
        for (k, s) in steps.enumerated() {
            DispatchQueue.concurrentPerform(iterations: docs.count) { i in
                if picture(i, s) != alone[i][k] { wrong.withLock { $0 += 1 } }
            }
        }
    }
    // clock inputs beside them (every colour a title does not have)
    func clock(_ i: Int) -> Data {
        var c = ClockSettings(); c.style = .studio; c.showDate = true; c.color = ["#00FF00", "#FF00FF", "#00FFFF", "#FFFF00"][i]
        let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ClockPainter.paint(cg, c, ClockFace.reading(c, now: Date(timeIntervalSince1970: 1_790_000_042), elapsed: 0), w: CGFloat(W), h: CGFloat(H))
        return Data(bytes: cg.data!, count: W * H * 4)
    }
    let clocks = (0..<4).map(clock), mixed = OSAllocatedUnfairLock(initialState: 0)
    for _ in 0..<4 {
        for (k, s) in steps.enumerated() {
            DispatchQueue.concurrentPerform(iterations: 8) { i in
                if i < 4 ? clock(i) != clocks[i] : picture(i - 4, s) != alone[i - 4][k] { mixed.withLock { $0 += 1 } }
            }
        }
    }
    check(mixed.withLock { $0 } == 0, "512 pictures of titles and clocks at the same moment (\(mixed.withLock { $0 }) differ)")
    let n = wrong.withLock { $0 }
    check(n == 0, "\(8 * steps.count * docs.count) pictures drawn eight at a time = the same drawn alone (\(n) differ)")
}

print("Shadow and glow: blurred outside the lock, the same bytes as CoreText's own")
do {
    let W = 900, H = 300, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    func key(_ k: CFString) -> NSAttributedString.Key { NSAttributedString.Key(k as String) }
    func styled(_ t: String, _ size: CGFloat, outline: Bool) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [key(kCTFontAttributeName): CTFontCreateWithName("Helvetica Neue" as CFString, size, nil),
                                                key(kCTForegroundColorAttributeName): CGColor(srgbRed: 1, green: 0.9, blue: 0.8, alpha: 1)]
        if outline { a[key(kCTStrokeColorAttributeName)] = CGColor(srgbRed: 0.8, green: 0, blue: 0.1, alpha: 1); a[key(kCTStrokeWidthAttributeName)] = 10 }
        return NSAttributedString(string: t, attributes: a)
    }
    func picture(_ alpha: CGFloat, _ clip: CGRect, _ turn: CGFloat, _ scale: CGFloat, _ ink: (CGContext) -> Void) -> [UInt8] {
        let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)!
        cg.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.6, alpha: 0.5)); cg.fill(CGRect(x: 0, y: 0, width: 500, height: H))
        cg.setAlpha(alpha); cg.clip(to: clip); cg.translateBy(x: 60.31, y: 110.7); cg.rotate(by: turn); cg.scaleBy(x: scale, y: scale); cg.textPosition = .zero
        ink(cg)
        return Array(UnsafeRawBufferPointer(start: cg.data!, count: W * H * 4))
    }
    var fills = 0, wrongFills = 0, step = 0
    let all = CGRect(x: 0, y: 0, width: W, height: H), soft = CGRect(x: 80.4, y: 90.3, width: 300.3, height: 90.5)
    for text in ["FULL gjy", "AB 가나다", "A🎉B"] { for outline in [false, true] { for blur in [2, 12, 40, 110] as [CGFloat] { for alpha in [1, 0.37] as [CGFloat] {
        for (clip, turn, scale) in [(all, 0, 1), (soft, 0, 1), (all, 0.2, 1), (all, 0, 0.83), (soft, 0.2, 1.06)] as [(CGRect, CGFloat, CGFloat)] {
            let s = TitleInk.Shadow(offset: CGSize(width: blur * 0.2, height: -blur * 0.3), blur: blur, color: CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 0.8))
            let str = styled(text, 80, outline: outline), l = CTLineCreateWithAttributedString(str), times = outline ? 1 : 2
            let f = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(str), CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 5, y: -40, width: 800, height: 130), transform: nil), nil)
            let pairs = [(picture(alpha, clip, turn, scale) { cg in cg.setShadow(offset: s.offset, blur: s.blur, color: s.color); for _ in 0..<times { cg.textPosition = .zero; CTLineDraw(l, cg) } },
                          picture(alpha, clip, turn, scale) { TitleInk.line(l, $0, shadow: s, outline: outline, times: times) }),
                         (picture(alpha, clip, turn, scale) { cg in cg.setShadow(offset: s.offset, blur: s.blur, color: s.color); CTFrameDraw(f, cg) },
                          picture(alpha, clip, turn, scale) { TitleInk.frame(f, $0, shadow: s, outline: outline) })]
            for (a, b) in pairs {
                if outline { step = max(step, zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }) } else { fills += 1; if a != b { wrongFills += 1 } }
            }
        }
    } } } }
    check(wrongFills == 0, "\(fills) pictures of filled letters: same bytes (\(wrongFills) differ)")
    check(step == 0, "outlined letters: same bytes (\(step))")

    // what another title waits while a big glow is drawn (the blur alone takes many times this)
    let l = CTLineCreateWithAttributedString(styled("FULL SCREEN", 320, outline: false)), glow = TitleInk.Shadow(offset: .zero, blur: 200, color: CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
    let cg = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 1920 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)!
    cg.translateBy(x: 60, y: 400)
    func draw() { cg.textPosition = .zero; TitleInk.line(l, cg, shadow: glow, outline: false, times: 2) }
    draw()
    let running = OSAllocatedUnfairLock(initialState: true), waits = OSAllocatedUnfairLock(initialState: [Double]()), done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        while running.withLock({ $0 }) {
            let t = DispatchTime.now().uptimeNanoseconds; TitleInk.paint {}
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
            waits.withLock { $0.append(ms) }; usleep(100)
        }
        done.signal()
    }
    let t = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<20 { draw() }
    let each = Double(DispatchTime.now().uptimeNanoseconds - t) / 2e7
    running.withLock { $0 = false }; done.wait()
    let held = waits.withLock { $0.reduce(0, +) } / (each * 20), longest = waits.withLock { $0.sorted().suffix(4).first ?? 0 }
    // a long outline with a shadow gives way between its letters (one after the other they take some 5 ms)
    let edge = CTLineCreateWithAttributedString(styled(String(repeating: "OUTLINE ", count: 10), 50, outline: true)), s2 = TitleInk.Shadow(offset: CGSize(width: 2, height: -3), blur: 9, color: CGColor(gray: 0, alpha: 0.75))
    let on2 = OSAllocatedUnfairLock(initialState: true), w2 = OSAllocatedUnfairLock(initialState: [Double]())
    Thread.detachNewThread {
        while on2.withLock({ $0 }) { let t = DispatchTime.now().uptimeNanoseconds; TitleInk.paint {}; let ms = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6; w2.withLock { $0.append(ms) }; usleep(200) }
        done.signal()
    }
    let t2 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<40 { cg.textPosition = .zero; TitleInk.line(edge, cg, shadow: s2, outline: true) }
    let line2 = Double(DispatchTime.now().uptimeNanoseconds - t2) / 4e7
    on2.withLock { $0 = false }; done.wait()
    let sorted2 = w2.withLock { $0.sorted() }, wait2 = sorted2[sorted2.count * 95 / 100]
    check(wait2 < line2 / 4, String(format: "80 outlined letters take %.1f ms, others wait %.2f ms (95 %%)", line2, wait2))
    check(longest < 2 && held < 0.2, String(format: "a 200 px glow takes %.1f ms, others wait %.2f ms at most, %.1f %% of the time", each, longest, held * 100))
}

print("Ticker: a new text on air joins behind the running one")
do {
    let W: CGFloat = 1000, gap: CGFloat = 60
    func wide(_ s: String) -> CGFloat { CGFloat(s.count) * 20 }
    // where every letter of a text stands on the screen, 60 frames a second; `change`: frame → new text
    func run(_ frames: Int, live: Bool = true, atOnce: Bool = false, from: Double = 1234.5, speed: (Int) -> Double = { _ in 0.12 }, _ text: (Int) -> String) -> [[(text: String, moved: CGFloat)]] {
        let t = TitleTickers(); t.onAir(live, takes: 1); t.atOnce = atOnce
        return (0..<frames).map { t.pieces("T", text($0), time: from + Double($0) / 60, speed: speed($0), width: W, gap: gap, measure: wide) }
    }
    func classic(_ i: Int, _ s: String, _ from: Double = 1234.5) -> CGFloat { (CGFloat((from + Double(i) / 60) * 0.12) * W).truncatingRemainder(dividingBy: W + wide(s)) }
    let A = String(repeating: "a", count: 40), B = String(repeating: "b", count: 65), C = "cc"
    let still = run(4000) { _ in A }
    check(still.indices.allSatisfy { still[$0].count == 1 && still[$0][0].moved == classic($0, A) }, "text never changed: exactly where it always was")
    let off = run(2000, live: false) { $0 < 900 ? A : B }
    check(off.indices.allSatisfy { off[$0].count == 1 && off[$0][0].moved == classic($0, $0 < 900 ? A : B) }, "off air: at once, as before")
    let once = run(2000, atOnce: true) { $0 < 900 ? A : B }
    check(once.indices.allSatisfy { once[$0].count == 1 && once[$0][0].moved == classic($0, $0 < 900 ? A : B) }, "\"at once\": as before")
    // steps of everything that is on the screen: 2 px a frame, nothing appears inside the field, nothing covers another text
    func judge(_ r: [[(text: String, moved: CGFloat)]], _ what: String, step: CGFloat = 2, ends: String) {
        var jumps = 0, inside = 0, over = 0
        for i in 1..<r.count {
            for p in r[i] where p.moved > 0 && p.moved < W + wide(p.text) {
                if let q = r[i - 1].first(where: { $0.text == p.text }) {
                    let d = p.moved - q.moved
                    if abs(d - step) > 0.01 && abs(d - step + W + wide(p.text)) > 0.01 { jumps += 1 }
                } else if p.moved > step + 0.01 { inside += 1 }
            }
            for q in r[i - 1] where q.moved > 0 && q.moved < W + wide(q.text) - step - 0.01 && !r[i].contains(where: { $0.text == q.text }) { inside += 1 }
            let s = r[i].sorted { $0.moved > $1.moved }
            for (a, b) in zip(s, s.dropFirst()) where a.moved - wide(a.text) < b.moved { over += 1 }
        }
        check(jumps == 0 && inside == 0 && over == 0 && r.last!.map(\.text) == [ends], "\(what): \(jumps) jumps, \(inside) appear or vanish on screen, \(over) overlap")
    }
    for at in [3, 200, 450, 700, 899] { judge(run(4000) { $0 < at ? A : B }, "changed in frame \(at)", ends: B) }
    judge(run(6000) { $0 < 300 ? A : $0 < 310 ? B : C }, "changed twice before it came in", ends: C)
    judge(run(6000) { $0 < 300 ? A : $0 < 310 ? B : A }, "changed and back", ends: A)
    judge(run(9000) { [A, B, C, A + "x", B + "y"][min(4, $0 / 700)] }, "a new text every 12 s", ends: B + "y")
    let fast = run(3000, speed: { $0 < 500 ? 0.12 : 0.24 }) { _ in A }
    check((1..<3000).allSatisfy { let d = fast[$0][0].moved - fast[$0 - 1][0].moved, s: CGFloat = $0 < 500 ? 2 : 4; return $0 == 500 || abs(d - s) < 0.01 || abs(d - s + W + wide(A)) < 0.01 } && abs(fast[500][0].moved - fast[499][0].moved) < 4.01, "speed changed on air: no jump")
    for s in [0.0, -0.1] {
        let stop = run(400, speed: { _ in s }) { $0 < 200 ? A : B }
        check(stop[199].map(\.text) == [A] && stop[200].map(\.text) == [B] && stop[399].map(\.text) == [B], "speed \(s): the new text at once, the old one would never leave")
    }
    let clear = run(1200) { $0 < 300 ? A : $0 < 600 ? "" : B }
    check(clear[300..<600].allSatisfy(\.isEmpty) && clear[600].first?.moved == 0 && clear[700].first.map { abs($0.moved - 200) < 0.01 } == true, "cleared: gone at once; the next one comes in from the edge")
    let t = TitleTickers(); t.onAir(false, takes: 0); _ = t.pieces("T", A, time: 10, speed: 0.12, width: W, gap: gap, measure: wide)
    t.onAir(true, takes: 1)
    check(t.pieces("T", B, time: 10.02, speed: 0.12, width: W, gap: gap, measure: wide).map(\.text) == [B], "an In starts with the new text alone")

    // the same through the renderer: the picture of a ticker that never changed, and one that did
    let doc = title([field("T") { $0.text = "BREAKING"; $0.mode = .ticker; $0.x = 0.1; $0.w = 0.8; $0.h = 0.2; $0.fontSize = 0.1 }])
    func picture(_ d: TitleDocument, _ time: Double, _ k: TitleTickers?) -> Data {
        let cg = CGContext(data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 3840, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        TitleRenderer.draw(d, in: cg, width: 960, height: 540, anim: 1, countdown: "", tickerTime: time, images: TitleImageCache(), tickers: k)
        return Data(bytes: cg.data!, count: 3840 * 540)
    }
    let k = TitleTickers(); k.onAir(true, takes: 1)
    check((0..<40).allSatisfy { picture(doc, 100 + Double($0) * 0.4, nil) == picture(doc, 100 + Double($0) * 0.4, k) }, "drawn unchanged: same bytes")
    // the line is laid out once: every setting it depends on must still be seen at once
    let looks: [(inout TitleField) -> Void] = [{ _ in }, { $0.color = "#FF0000" }, { $0.fontSize = 0.07 }, { $0.bold.toggle() }, { $0.strokeColor = "#00FF00"; $0.strokeWidth = 3 },
                                               { $0.strokeWidth = 6 }, { $0.strokeColor = "#0000FF" }, { $0.uppercase.toggle(); $0.text = "news" }, { $0.w = 0.5 }]
    let k1 = TitleTickers(); k1.onAir(false, takes: 0); var d1 = doc; var stale = 0
    for l in looks + looks.reversed() { l(&d1.fields[0]); if picture(d1, 102.5, k1) != picture(d1, 102.5, nil) { stale += 1 } }
    check(stale == 0, "colour, size, weight, outline, text changed: the kept line is never an old one")
    let long = String(repeating: "속보 방송 중인 자막입니다 ", count: 350), k3 = TitleTickers(); k3.onAir(true, takes: 1)
    var made = 0; for i in 0..<100 { _ = k3.line(long, .init(font: CTFontCreateWithName("Helvetica" as CFString, 40, nil), color: "", stroke: nil, strokeWidth: 0)) { made += 1; return CTLineCreateWithAttributedString(NSAttributedString(string: "\(i)")) } }
    check(made == 1, "a line is laid out once in 100 pictures")
    var next = doc; next.fields[0].text = "SOMETHING LONGER THAN BEFORE"
    let k2 = TitleTickers(); k2.onAir(true, takes: 1)
    _ = picture(doc, 102, k2)
    check(picture(next, 102, k2) == picture(doc, 102, nil) && picture(next, 102, nil) != picture(doc, 102, nil), "the frame of the change shows the old line where it was")
    let old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as! [String: Any]
    var bare = old; bare.removeValue(forKey: "tickerAtOnce")
    check((try! JSONDecoder().decode(TitleDocument.self, from: JSONSerialization.data(withJSONObject: bare))).tickerAtOnce == false, "a project without the setting opens")
}

print("Captions: the last sentence reaches the file")
do {
    let dir = NSTemporaryDirectory() + "hm-caption-\(ProcessInfo.processInfo.processIdentifier)"
    defer { try? FileManager.default.removeItem(atPath: dir) }
    func read(_ n: String) -> String { (try? String(contentsOfFile: dir + "/\(n).srt", encoding: .utf8)) ?? "?" }
    let a = CaptionFile(folder: dir, name: "a")!
    a.hears("first", start: 1, end: 2); a.write("First.", start: 1, end: 2.5)
    a.hears("the last words", start: 3, end: 4); a.close()
    check(read("a") == "1\n00:00:01,000 --> 00:00:02,500\nFirst.\n\n2\n00:00:03,000 --> 00:00:04,000\nthe last words\n\n", "no final came: as heard last, with its times")
    let b = CaptionFile(folder: dir, name: "b")!
    b.hears("the last wor", start: 3, end: 4); b.write("The last words.", start: 3, end: 4.4); b.close(); b.write("late", start: 5, end: 6); b.close()
    check(read("b") == "1\n00:00:03,000 --> 00:00:04,400\nThe last words.\n\n", "the final came: once, not twice")
    let c = CaptionFile(folder: dir, name: "a")!; c.write("x", start: 0, end: 0); c.close()
    check(read("a_2") == "1\n00:00:00,000 --> 00:00:00,500\nx\n\n" && read("a").contains("First."), "started again in the same second: a file of its own")
}

print("CUT: complete at once, or over the picture before")
do {
    var d = TitleDocument(template: .lowerThird)
    d.fields = [TitleField(id: "Bg", x: 0, y: 0, w: 1, h: 1), TitleField(id: "T", x: 0.1, y: 0.1, w: 0.5, h: 0.1)]
    d.fields[0].kind = .shape; d.animateSeconds = 0.6
    check(d.cutIn == .over, "a new title comes in over the picture before")
    var o = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as! [String: Any]
    o.removeValue(forKey: "cutIn")
    check(try! JSONDecoder().decode(TitleDocument.self, from: JSONSerialization.data(withJSONObject: o)).cutIn == .over, "a project without the setting: no black on a CUT")
    o["cutIn"] = "later"; check(try! JSONDecoder().decode(TitleDocument.self, from: JSONSerialization.data(withJSONObject: o)).cutIn == .over, "an unknown value: no black")
    d.cutIn = .play; check(try! JSONDecoder().decode(TitleDocument.self, from: JSONEncoder().encode(d)).cutIn == .play, "the setting is saved")
    var l = TitleLife(); l.takeComplete(100, settled: TitleTimeline.settled(d))
    check(l.amount(100, seconds: 0.6) == 1 && l.taken && !l.leaving && !l.clock(100).rest, "complete: all in on the first frame, and on air")
    l.out(103, seconds: 0.6, settled: TitleTimeline.settled(d)); check(l.leaving && abs(l.amount(103.3, seconds: 0.6) - 0.5) < 1e-6, "... its Out is the normal one")
    check(abs(TitleTimeline.covers(d) - 0.6) < 1e-9, "covers: after the whole-title In")
    d.fields[1].inDelay = 4; d.fields[1].inDuration = 1; d.fields[0].inDuration = 0.5
    check(abs(TitleTimeline.covers(d) - 0.5) < 1e-9 && TitleTimeline.settled(d) >= 5, "covers: when the full-frame field is in, not the last text")
    l = TitleLife(); l.takeComplete(100, settled: TitleTimeline.settled(d))
    check(d.fields.allSatisfy { TitleTimeline.presence($0, d, l.clock(100)).amount == 1 }, "fields with their own delay are in at once")
    d.fields[0].animIn = "none"; check(TitleTimeline.covers(d) == 0, "covers: a full-frame field that cuts in covers at once")
    var v = TitleField(id: "V", x: 0, y: 0, w: 1, h: 1); v.kind = .video; v.inDelay = 0
    check(abs((TitleTimeline.mediaTime(v, l.clock(100), duration: 10) ?? -1)) < 1e-6 && abs((TitleTimeline.mediaTime(v, l.clock(102), duration: 10) ?? -1) - 2) < 1e-6, "a movie in it starts at its beginning")
    v.inDelay = 2; check(abs((TitleTimeline.mediaTime(v, l.clock(100.5), duration: 10) ?? -1) - 0.5) < 1e-6, "... also one with a delay")
    v.inDelay = 0; v.mediaInEnd = 1; check(abs((TitleTimeline.mediaTime(v, l.clock(100), duration: 10) ?? -1) - 1) < 1e-6, "... one with an In part stands at its end")
}

print("... what covers, and the auto-out")
do {
    func doc(_ f: TitleField, _ edit: (inout TitleField) -> Void) -> TitleDocument {
        var f = f; f.inDuration = 0.5; edit(&f); var t = TitleField(id: "T", x: 0.1, y: 0.1, w: 0.5, h: 0.1); t.inDelay = 2; t.inDuration = 1
        var d = TitleDocument(template: .blank); d.fields = [f, t]; return d
    }
    let bg = TitleField(id: "B", kind: .shape, color: "#101010", x: 0, y: 0, w: 1, h: 1)
    check(TitleTimeline.covers(doc(bg) { _ in }) == 0.5, "an opaque background covers when it is in")
    for (n, e) in [("half transparent", { $0.color = "#10101080" }), ("transparent end colour", { $0.color2 = "#FFFFFF00" }), ("opacity", { $0.opacity = 0.9 }), ("round corners", { $0.cornerRadius = 0.1 }),
                   ("a movie", { $0.kind = .video }), ("a Lottie", { $0.kind = .lottie; $0.mediaInEnd = 1.5 }), ("an image", { $0.kind = .image })] as [(String, (inout TitleField) -> Void)] {
        check(TitleTimeline.covers(doc(bg, e)) == 3, "\(n): until all is in")
    }
    var ae = TitleDocument(template: .blank); var l = TitleField(id: "L", kind: .lottie, x: 0, y: 0, w: 1, h: 1); l.mediaInEnd = 1.8; ae.fields = [l]
    check(TitleTimeline.covers(ae) == 1.8, "an After Effects title: until its In marker")
    let d = doc(bg) { $0.showUntil = 1 }; var k = TitleLife(); k.takeComplete(100, settled: TitleTimeline.settled(d))
    check(TitleTimeline.presence(d.fields[0], d, k.clock(100.9)).amount == 1, "complete: an auto-out after 1 s is still seen for 1 s")
    check(TitleTimeline.presence(d.fields[0], d, k.clock(102)).amount == 0, "... and goes then")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
