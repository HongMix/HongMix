import Foundation
var passes = 0, failures = 0
func check(_ ok: Bool, _ msg: String) { if ok { passes += 1 } else { failures += 1; print("FAIL: \(msg)") } }
typealias Cam = CameraMatch.Camera
// location + vendor 2ca3 + product 0023; the last one is another model
let p1 = "0x1000002ca30023", p2 = "0x11000002ca30023", p3 = "0x21000002ca30023", other = "0x310000029350010"
func find(_ s: Cam, _ others: [Cam], _ present: [Cam]) -> CameraMatch.Found { CameraMatch.find(s, others: others, opened: [], strangers: [], present: present) }
func find(_ s: Cam, opened: Set<String> = [], strangers: Set<String> = [], _ present: [Cam]) -> CameraMatch.Found {
    CameraMatch.find(s, others: [], opened: opened, strangers: strangers, present: present)
}

check(CameraMatch.model(p1) == "2ca30023" && CameraMatch.sameModel(p1, p2) && !CameraMatch.sameModel(p1, other), "model of a USB id")
check(CameraMatch.model("83DCC3EF-757C-4C2B-A18C-FA1023F2FAB8") == nil && CameraMatch.model("0x1234") == nil, "no USB id, no model")
for s in ["", "123456789ABCDEF", "0123456789abcdef", "0000", "123456789"] { check(CameraMatch.realSerial(s) == "", "placeholder '\(s)'") }
check(CameraMatch.realSerial(" A7F00312\n") == "A7F00312", "a real serial number")

// without serial numbers
check(find(Cam(id: p1), [Cam(id: p1), Cam(id: p2)]) == .at(p1), "at its port")
check(find(Cam(id: p1), [Cam(id: p3)]) == .likely(p3), "the only one of its model, at another port")
check(find(Cam(id: p1), [Cam(id: p2), Cam(id: p3)]) == .several, "two may be it: none is chosen")
check(find(Cam(id: p1), [Cam(id: p2)], [Cam(id: p2)]) == .missing, "the other one belongs to another input")
check(find(Cam(id: p1), [Cam(id: p2)], [Cam(id: p3)]) == .several, "two inputs wait for this model")
check(find(Cam(id: p1), opened: [p3], [Cam(id: p3)]) == .missing, "open in an input without a chosen camera")
check(find(Cam(id: p1), strangers: [p3], [Cam(id: p3)]) == .missing, "a spare that was there all along never goes on air")
check(find(Cam(id: p1), [Cam(id: other)]) == .missing, "another model is never taken")
check(find(Cam(id: "FaceTime"), [Cam(id: "FaceTime")]) == .at("FaceTime"), "built in")
// with serial numbers
check(find(Cam(id: p1, serial: "A7"), [Cam(id: p2, serial: "B8")], [Cam(id: p1, serial: "B8"), Cam(id: p2, serial: "A7")]) == .moved(p2), "swapped cables")
check(find(Cam(id: p1, serial: "A7"), [Cam(id: p1, serial: "C9")]) == .other(p1), "a spare at its port")
check(find(Cam(id: p1, serial: "A7"), [Cam(id: p2, serial: "B8")], [Cam(id: p1, serial: "B8")]) == .taken, "another input's camera at its port")
check(find(Cam(id: p1, serial: "A7"), [Cam(id: p3, serial: "C9")]) == .missing, "another serial number elsewhere is not it")
check(find(Cam(id: p1, serial: "A7"), [Cam(id: p1, serial: "A7"), Cam(id: p2, serial: "A7")]) == .at(p1), "two cameras with one number: by port")
check(find(Cam(id: p1), [Cam(id: p1, serial: "A7")]) == .at(p1), "an old project, no number saved")
check(CameraMatch.audioID("AppleUSBAudioEngine:DJI:Action:1100000:3", from: p2, to: p3) == "AppleUSBAudioEngine:DJI:Action:2100000:3", "its sound device moves with it")
check(CameraMatch.audioID("BuiltInMicrophoneDevice", from: p2, to: p3) == "BuiltInMicrophoneDevice", "another sound device stays")

// who takes over which running camera
let a = CameraUse(device: p1, mode: CameraUse.mode(format: "", fps: 29.97), audio: "")
let b = CameraUse(device: p2, mode: CameraUse.mode(format: "", fps: 29.97), audio: "")
check(CameraUse.take(b, kept: [a, b]).use == 1 && CameraUse.take(b, kept: [a, b]).close.isEmpty, "its own camera, the other one is left alone")
check(CameraUse.take(a, kept: [a, a]).use == 0, "one input used it twice: one is taken")
var hd = a; hd.mode = CameraUse.mode(format: "1280x720@30", fps: 29.97)
check(CameraUse.take(hd, kept: [b, a]).use == nil && CameraUse.take(hd, kept: [b, a]).close == [1], "another format: closed first")
var mic = a; mic.audio = "mic"
check(CameraUse.take(mic, kept: [a]).close == [0], "another sound device: closed first")
check(CameraUse.mode(format: "", fps: 59.94) != a.mode, "automatic at another program rate")

// when to start
var p = CameraPace()
check(p.next(now: 100, retry: false, othersRun: true) == .now, "never used: at once")
p.closing = 1
check(p.next(now: 100, retry: false, othersRun: true) == .wait(0.05), "its stop is under way")
check(p.next(now: 100, retry: false, othersRun: true, anyway: true) == .now, "a stop that never ends")
p.closing = 0; p.closedAt = 100
check(p.next(now: 100.25, retry: false, othersRun: true) == .wait(0.25) && p.next(now: 100.5, retry: false, othersRun: true) == .now, "a pause after the stop")
var t = 200.0, waits: [Double] = []
for _ in 0..<6 {
    p.failed(at: t, openSeconds: 0.1); p.failed(at: t + 0.1, openSeconds: 0.1)       // two inputs report it
    if case .wait(let w) = p.next(now: t + 0.1, retry: true, othersRun: true) { waits.append(w.rounded()); t += w + 1.1 }
}
check(waits == [1, 3, 10, 30, 60, 60], "growing pauses \(waits)")
check(p.next(now: t, retry: false, othersRun: true) == .now, "a new input tries at once after quick errors")
p.failed(at: 1000, openSeconds: 10)
check(p.hung && p.failures == 1, "it hung; old failures are forgotten")
check(p.next(now: 1001, retry: true, othersRun: true) == .giveUp, "it would hold up the other cameras: not by itself")
check(p.next(now: 1001, retry: false, othersRun: true) == .giveUp && p.next(now: 1040, retry: false, othersRun: true) == .now, "a new input: once, 30 s later")
check(p.next(now: 1001, retry: true, othersRun: false) == .wait(9), "alone: again after 10 s")
p.delivers()
check(!p.hung, "pictures: all is well")
var q = CameraPace()
for k in 0..<5 { q.failed(at: Double(k) * 120, openSeconds: 0, delivered: 118) }
check(q.failures == 1 && !q.hung, "a short error every 2 minutes with good pictures between: the pause stays short")
q.failed(at: 600.2, openSeconds: 0); q.failed(at: 603, openSeconds: 0, delivered: 2)
check(q.failures == 3, "pictures for 2 s only: the pauses go on growing (\(q.failures))")

print("cameramatch: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
