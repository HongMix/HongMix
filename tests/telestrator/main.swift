import Foundation
import AVFoundation
import CoreVideo

// Telestrator: clock, what a page may send, and (with a video file as second argument) the fragment files.
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) < e }

let A = UUID(), B = UUID()
let clips: (UUID) -> TeleTransport.Clip? = { $0 == A ? .init(fps: 50, end: 10) : $0 == B ? .init(fps: 25, end: 4) : nil }
func pane(_ id: UUID, _ t: Double) -> TeleMessage.Pane { .init(id: id, t: t) }

do {
    var c = TeleTransport()
    _ = c.apply([pane(A, 2)], playing: true, rate: 0.25, clips: clips)
    var seen: [Double] = []
    for _ in 0..<8 { c.advance(0.02, clips: clips); seen.append(c.panes[0].pos) }
    check(zip(seen, seen.dropFirst()).allSatisfy { near($1 - $0, 0.005) }, "quarter speed: equal steps on every program frame")
    _ = c.apply([pane(A, 2.01)], playing: true, rate: 0.25, clips: clips)
    check(near(c.panes[0].pos, 2.04), "playing: a late position from the page does not move the picture")
    check(c.apply([pane(A, 2.1)], playing: false, rate: 0.25, clips: clips) && near(c.panes[0].pos, 2.04), "stop: stays on the frame on air, page follows")
    _ = c.apply([pane(A, 2.1)], playing: false, rate: 1, clips: clips); c.advance(0.02, clips: clips)
    check(near(c.panes[0].pos, 2.04), "the same number again: no jump")
    _ = c.apply([pane(A, 2.5)], playing: false, rate: 1, clips: clips); c.advance(0.02, clips: clips)
    check(c.panes[0].pos > 2.04 && c.panes[0].pos < 2.5, "scrub glides")
    for _ in 0..<8 { c.advance(0.02, clips: clips) }
    check(near(c.panes[0].pos, 2.5), "and ends exactly where the finger is")
    _ = c.apply([pane(A, 9)], playing: false, rate: 1, clips: clips)
    check(near(c.panes[0].pos, 9), "a far jump is a cut")
    _ = c.apply([pane(A, 9.9)], playing: true, rate: 9, clips: clips)
    check(c.rate == 2, "speed capped"); for _ in 0..<20 { c.advance(0.02, clips: clips) }
    check(!c.playing && near(c.panes[0].pos, 10), "stops at the end")
    _ = c.apply([pane(A, 1), pane(B, 99), pane(A, 3)], playing: true, rate: 1, clips: clips)
    check(c.panes.count == 2 && near(c.panes[1].pos, 4), "two pictures at most, positions inside the clip")
    _ = c.apply([pane(UUID(), 1)], playing: true, rate: .nan, clips: clips)
    check(c.panes.isEmpty && !c.playing, "an unknown fragment shows nothing")
    check(near(TeleTransport.snap(2.047, 50), 2.04) && near(TeleTransport.snap(2.04, 50), 2.04), "snap to a source frame")
}
do {
    let s = TeleStroke(tool: .pen, color: "x\"<", pts: [[0.5, 0.5], [9, -9], [1], [.infinity, 0]]).clean!
    check(s.pts == [[0.5, 0.5], [1.2, -0.2]] && s.color == "yellow", "points and color from a page are cleaned")
    check(TeleStroke(tool: .pen, color: "red", pts: [[.nan, 0]]).clean == nil, "a stroke without points is dropped")
    let many = Array(repeating: TeleStroke(tool: .pen, color: "red", pts: Array(repeating: [0, 0], count: 9999)), count: 200)
    check(TeleStroke.clean(many).count == TeleStroke.maxStrokes && TeleStroke.clean(many)[0].pts.count == TeleStroke.maxPoints, "amount capped")
    check(TeleMessage.read(Data("{\"op\":\"play\",\"panes\":[{\"id\":\"\(A)\",\"t\":1.5}],\"playing\":true}".utf8))?.panes == [pane(A, 1.5)], "message read")
    check(TeleMessage.read(Data("{\"op\":".utf8)) == nil && TeleMessage.read(Data(count: TeleMessage.limit + 1)) == nil, "broken or huge message refused")
    check(TeleMessage.read(Data(#"{"op":"ink","strokes":[{"tool":"bomb","color":"red","pts":[]}]}"#.utf8)) == nil, "unknown tool refused")
    var f = TeleFragment(name: "x", source: "/x"); f.duration = 8
    f.trim(2, 5); check(f.trimIn == 2 && f.last == 5, "trim"); f.trim(5, 5.1); check(f.last == 5, "a trim to nothing is refused"); f.trim(-4, 99); check(f.trimIn == 0 && f.last == 8, "trim stays inside")
    check(TeleMath.moment(now: 4, back: 10, after: 3) == 0...7 && TeleMath.moment(now: 100, back: 9999, after: 3) == 0...103, "moment range")
    check(TeleMath.moment(now: 40, back: 10, after: 0) == 30...40, "moment in a pause: ends where the pause began")
    check(!TeleMath.ready(end: 40, duration: 40, growing: true, paused: 1) && TeleMath.ready(end: 43, duration: 40, growing: true, paused: 5)
          && !TeleMath.ready(end: 43, duration: 40, growing: true), "paused recording: what is in the file is taken, no waiting for more")
    check(TeleMath.waits(load: 1.01, limit: 1, lost: 0) && TeleMath.waits(load: 0.2, limit: 1, lost: 1) && TeleMath.waits(load: nil, limit: 1, lost: 1)
          && !TeleMath.waits(load: 1, limit: 1, lost: 0) && !TeleMath.waits(load: nil, limit: 1, lost: 0), "encoding waits: load above the limit or pictures lost")
    var t = (0..<60).map { Double($0) / 30 }; t.removeSubrange(10..<14)
    check(TeleMath.rate(t) == 30 && TeleMath.rate((0..<60).map { (Double($0) * 1001 / 60000 * 90000).rounded() / 90000 }) == 60000.0 / 1001 && TeleMath.rate([1]) == nil, "frame rate, also with a gap")
    check(TeleMath.index([0, 0.02, 0.04], at: 0.0399) == 2 && TeleMath.index([0, 0.02, 0.04], at: 0.03) == 1 && TeleMath.index([0, 1], at: -1) == 0 && TeleMath.index([], at: 0) == nil, "frame at a time")
    var tail: [(p: [Double], at: Double)] = [([0, 0], 1), ([0.1, 0], 1.3), ([0.2, 0], 1.4)]
    TeleMath.fade(&tail, now: 1.5, held: true); check(tail.map(\.at) == [1.3, 1.4], "pointer: the tail fades")
    TeleMath.fade(&tail, now: 9, held: true); check(tail.map(\.at) == [1.4], "pointer held still: stays")
    TeleMath.fade(&tail, now: 9, held: false); check(tail.isEmpty, "pointer let go: gone")
    check(TeleMath.fit(3840, 2160, in: 1920, 1080) == (1920, 1080) && TeleMath.fit(1080, 1920, in: 1920, 1080) == (608, 1080) && TeleMath.fit(640, 360, in: 1920, 1080) == (640, 360), "working size")
}
do {
    var a = TeleFragment(name: "a", source: "/a"), b = a; b.id = UUID(); a.ready = true
    check(TeleFragment.toSmooth([a], making: false, smoothing: false, skip: [])?.id == a.id, "AI frames: when everything is ready")
    check(TeleFragment.toSmooth([a, b], making: false, smoothing: false, skip: []) == nil && TeleFragment.toSmooth([a], making: true, smoothing: false, skip: []) == nil
          && TeleFragment.toSmooth([a], making: false, smoothing: true, skip: []) == nil, "AI frames: not while a clip waits or is being made (no start-and-cancel loop)")
    b.error = "x"; check(TeleFragment.toSmooth([b, a], making: false, smoothing: false, skip: [])?.id == a.id && TeleFragment.toSmooth([a], making: false, smoothing: false, skip: [a.id]) == nil, "AI frames: a failed clip does not block, a clip that can't is skipped")
    let r = Int64(30_000_000_000)
    check(TeleMath.refusal(since: 9, pending: 1, free: r + 1, reserve: r) == nil && TeleMath.refusal(since: 9, pending: 0, free: nil, reserve: r) == nil, "save moment: allowed, one may wait")
    check(TeleMath.refusal(since: 2.9, pending: 0, free: r, reserve: r) == .soon && TeleMath.refusal(since: 9, pending: 2, free: r, reserve: r) == .queue
          && TeleMath.refusal(since: 9, pending: 0, free: r - 1, reserve: r) == .disk, "save moment: 3 s apart, queue of one, disk reserve")
    check(near(TeleMath.pause(spent: 0.001, fps: 50), 0.009) && near(TeleMath.pause(spent: 0.04, fps: 50), 0.02) && near(TeleMath.pause(spent: 9, fps: 50), 0.25), "encoding is paced")
    func rg(_ h: String?) -> [Int] { TeleMath.range(h, size: 100).map { [$0.from, $0.count, $0.partial ? 1 : 0] } ?? [] }
    check(rg(nil) == [0, 100, 0] && rg("bytes=40-") == [40, 60, 1] && rg("bytes=10-19") == [10, 10, 1] && rg("bytes=-30") == [70, 30, 1] && rg("bytes=90-500") == [90, 10, 1]
          && rg("bytes=100-") == [] && rg("bytes=5-2") == [] && rg("items=1") == [0, 100, 0] && rg("bytes=0-1,4-5") == [0, 100, 0], "download ranges")
}
do {
    let gone = DispatchSemaphore(value: 0), none = URL(fileURLWithPath: "/nowhere/HongMix_1.mov")
    Task {
        for (end, text) in [(5.0, "녹화 파일이 없습니다"), (nil, "원본 파일이 없습니다")] as [(Double?, String)] {
            do { _ = try await TeleMaker.make(none, from: 0, to: end, size: (1920, 1080), files: TeleFiles(dir: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("none"))); check(false, "missing file") }
            catch { check(error.localizedDescription.hasPrefix(text), "missing file: says so (\(error.localizedDescription))") }
        }
        gone.signal()
    }
    gone.wait()
}
if CommandLine.arguments.count > 2 {
    let src = URL(fileURLWithPath: CommandLine.arguments[2]), files = TeleFiles(dir: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("frag"))
    let done = DispatchSemaphore(value: 0)
    Task {
        defer { done.signal() }
        do {
            var t0 = Date()
            let r = try await TeleMaker.make(src, from: 0.5, to: 2.0, size: (1920, 1080), files: files)
            print("  made: \(r.duration) s, \(r.fps) fps in \(String(format: "%.1f", -t0.timeIntervalSinceNow)) s")
            for u in [files.work, files.tablet, files.audio, files.thumb] { print("   ", u.lastPathComponent, (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int).flatMap { $0 }.map { "\($0 / 1000) kB" } ?? "-") }
            check(near(r.duration, 1.5, 0.05), "length")
            let rd = try await TeleReader.open(files.work)
            check(near(rd.times[0], 0) && zip(rd.times, rd.times.dropFirst()).allSatisfy { $0 < $1 }, "frames in order, first at 0")
            var ms: [Double] = []
            for _ in 0..<60 { let i = Int.random(in: 0..<rd.times.count); t0 = Date(); if rd.frame(i) == nil { check(false, "frame \(i)") }; ms.append(-t0.timeIntervalSinceNow * 1000) }
            ms.sort(); print("  random frame: median \(String(format: "%.1f", ms[30])) ms, worst \(String(format: "%.1f", ms[59])) ms, size \(rd.width)×\(rd.height)")
            check(ms[30] < 10, "any frame opens fast enough for 60 fps")
            if ReplayCaps.aiSupported, let ai = AIInterpolator(width: rd.width, height: rd.height) {
                t0 = Date(); let ok = try await TeleMaker.smooth(files, model: ai, wait: { true }, progress: { _ in })
                let sm = try await TeleReader.open(files.smooth)
                print("  AI frames: \(sm.times.count) of \(rd.times.count) in \(String(format: "%.1f", -t0.timeIntervalSinceNow)) s")
                check(ok && sm.times.count == (rd.times.count - 1) * 4 + 1, "three frames between each two")
                check(rd.times.enumerated().allSatisfy { near(sm.times[$0.offset * 4], $0.element, 0.0005) }, "the real frames keep their time")
            } else { print("  (no AI on this Mac)") }
        } catch { check(false, "fragment: \(error)") }
    }
    done.wait()
}
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
