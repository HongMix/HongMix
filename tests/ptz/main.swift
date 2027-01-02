// Standalone test of the PTZ engine (VISCA encoder, Sony framing, transports, throttle, dead-man) against
// tests/ptz/fake_visca_camera.py. Built together with Sources/App/Engine/PTZ.swift with -D PTZ_STANDALONE.
// Run: bash tests/ptz/run.sh
import Foundation

// Localisation stubs (the app's L/Lf live in Localization.swift).
enum AppLanguage: CaseIterable { case ko, en; func text(_ k: String) -> String { self == .en && k == "프리셋 %@" ? "Preset %@" : k } }
func L(_ s: String) -> String { s }
func Lf(_ t: String, _ args: String...) -> String {
    var out = t
    for a in args { if let r = out.range(of: "%@") { out.replaceSubrange(r, with: a) } }
    return out
}

var failures = 0
var passes = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    if ok { passes += 1; print("PASS  \(what)") } else { failures += 1; print("FAIL  \(what) \(detail())") }
}
func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
func wait(_ timeout: Double, _ cond: () -> Bool) -> Bool {
    let end = now() + timeout
    while now() < end { if cond() { return true }; usleep(5_000) }
    return cond()
}

// MARK: fake camera

let logPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "ptz_fake.log"
let script = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "tests/ptz/fake_visca_camera.py"
try? FileManager.default.removeItem(atPath: logPath)
let cam = Process()
cam.executableURL = URL(fileURLWithPath: "/usr/bin/env")
cam.arguments = ["python3", "-u", script, logPath]
try cam.run()
defer { cam.terminate() }

func logLines() -> [(String, String)] {
    guard let s = try? String(contentsOfFile: logPath, encoding: .utf8) else { return [] }
    return s.split(separator: "\n").map { l in
        let p = l.split(separator: " ", maxSplits: 1).map(String.init)
        return (p[0], p.count > 1 ? p[1] : "")
    }
}
var logMark = 0
/// Waits for `expected` (proto, hex) to be the next new matching-proto lines after the mark.
func expectNext(_ proto: String, _ expected: [String], _ what: String, timeout: Double = 2) {
    var got: [String] = []
    _ = wait(timeout) {
        got = logLines().dropFirst(logMark).filter { $0.0 == proto }.map { $0.1 }
        return got.count >= expected.count
    }
    let ok = Array(got.prefix(expected.count)) == expected
    check(ok, what, "\n      expected \(expected)\n      got      \(got)")
    if ok {   // advance the mark past the consumed lines
        var seen = 0, idx = logMark
        let all = logLines()
        while idx < all.count && seen < expected.count { if all[idx].0 == proto { seen += 1 }; idx += 1 }
        logMark = idx
    }
}
_ = wait(3) { logLines().contains { $0.0 == "READY" } }
check(logLines().contains { $0.0 == "READY" }, "fake camera started")

// MARK: 1. pure encoder / parser

check(hex(VISCA.panTilt(address: 1, pan: 24, tilt: 0)) == "81 01 06 01 18 01 02 03 ff", "encode pan right max")
check(hex(VISCA.panTilt(address: 1, pan: -12, tilt: -20)) == "81 01 06 01 0c 14 01 02 ff", "encode pan left/tilt down")
check(hex(VISCA.stop(address: 1)) == "81 01 06 01 01 01 03 03 ff", "encode stop")
check(hex(VISCA.home(address: 3)) == "83 01 06 04 ff", "encode home addr 3")
check(hex(VISCA.zoom(address: 1, speed: 8)) == "81 01 04 07 27 ff", "encode zoom tele p7")
check(hex(VISCA.zoom(address: 1, speed: -1)) == "81 01 04 07 30 ff", "encode zoom wide p0")
check(hex(VISCA.zoom(address: 1, speed: 0)) == "81 01 04 07 00 ff", "encode zoom stop")
check(hex(VISCA.focus(address: 1, speed: 3)) == "81 01 04 08 22 ff", "encode focus far p2")
check(hex(VISCA.focus(address: 1, speed: -3)) == "81 01 04 08 32 ff", "encode focus near p2")
check(hex(VISCA.focusAuto(address: 1)) == "81 01 04 38 02 ff", "encode focus auto")
check(hex(VISCA.focusManual(address: 1)) == "81 01 04 38 03 ff", "encode focus manual")
check(hex(VISCA.presetRecall(address: 1, preset: 2)) == "81 01 04 3f 02 02 ff", "encode preset recall 2")
check(hex(VISCA.presetStore(address: 1, preset: 3)) == "81 01 04 3f 01 03 ff", "encode preset store 3")
check(hex(VISCA.absolutePanTilt(address: 1, pan: -1, tilt: 0x123, panSpeed: 0x10, tiltSpeed: 0x10))
      == "81 01 06 02 10 10 0f 0f 0f 0f 00 01 02 03 ff", "encode absolute pan/tilt")
check(hex(VISCAIPFrame.resetSequence()) == "02 00 00 01 00 00 00 00 01", "Sony reset sequence frame")
check(hex(VISCAIPFrame.wrap(VISCAIPFrame.command, [0x81, 0x01, 0x06, 0x04, 0xFF], seq: 0x01020304))
      == "01 00 00 05 01 02 03 04 81 01 06 04 ff", "Sony command header")
check(VISCAReply.parse([0x90, 0x41, 0xFF]) == .ack(socket: 1), "parse ACK")
check(VISCAReply.parse([0x90, 0x52, 0xFF]) == .completion(socket: 2, data: []), "parse completion")
check(VISCAReply.parse([0x90, 0x60, 0x02, 0xFF]) == .error(socket: 0, code: 2), "parse syntax error")
check(VISCAReply.parse([0x90, 0x61, 0x41, 0xFF]) == .error(socket: 1, code: 0x41), "parse not executable")
var sbuf: [UInt8] = [0x90, 0x41, 0xFF, 0x90, 0x51, 0xFF, 0x90]
let parts = VISCAReply.split(&sbuf)
check(parts.count == 2 && sbuf == [0x90], "split stream keeps partial tail")
check(PTZVelocity(pan: 1, tilt: 0, scale: 0.5) == PTZVelocity(pan: 12, tilt: 0), "speed slider scales joystick")
check(PTZVelocity(pan: 0.02, tilt: -0.01, scale: 1) == .zero, "joystick dead zone")
check(PTZVelocity(pan: 0.06, tilt: 0.06, scale: 0.05) == PTZVelocity(pan: 1, tilt: 1), "minimum speed 1")
var zc = PTZCameraConfig(); zc.presetZeroBased = true
check(zc.wireNumber(1) == 0 && PTZCameraConfig().wireNumber(1) == 1, "preset numbering (Sony zero-based vs 1-based)")
let old = try JSONDecoder().decode(PTZCameraConfig.self, from: Data(#"{"transport":"viscaTCP","host":"10.0.0.9"}"#.utf8))
check(old.port == 5678 && old.address == 1 && old.presets.isEmpty && !old.recallOnPreview, "tolerant config decoding")
var cfg = PTZCameraConfig(transport: .viscaIP, host: "1.2.3.4")
cfg.presets = [PTZPreset(number: 1, name: "Wide"), PTZPreset(number: 2, name: "Host")]
cfg.recallOnPreview = true
let rt = try JSONDecoder().decode(PTZCameraConfig.self, from: JSONEncoder().encode(cfg))
check(rt == cfg && rt.nextPresetNumber == 3 && rt.effectivePreviewPreset == 1, "config round trip / next preset / preview preset")

// MARK: 2. Sony VISCA over IP (UDP 52381)

final class Box<T> { var v: T; init(_ v: T) { self.v = v } }
let states = Box<[PTZLinkState]>([])
let camErr = Box<[String?]>([])
let repliesSeen = Box<[VISCAReply]>([])
let lock = NSLock()
func hook(_ c: VISCAClient) {
    c.onState = { s in lock.lock(); states.v.append(s); lock.unlock() }
    c.onCameraError = { e in lock.lock(); camErr.v.append(e); lock.unlock() }
    c.onReply = { r in lock.lock(); repliesSeen.v.append(r); lock.unlock() }
}
func lastState() -> PTZLinkState? { lock.lock(); defer { lock.unlock() }; return states.v.last }

let sony = VISCAClient(host: "127.0.0.1", port: 52381, framing: .sonyIP, address: 1)
hook(sony)
sony.start()
expectNext("SONY", ["02 00 00 01 00 00 00 00 01"], "Sony: RESET sent on connect")
check(wait(2) { lastState() == .connected }, "Sony: connected after camera reply", "\(states.v)")

sony.send(.presetRecall(2))
expectNext("SONY", ["01 00 00 07 00 00 00 01 81 01 04 3f 02 02 ff"], "Sony: preset recall 2 (seq 1)")
sony.send(.presetStore(3))
expectNext("SONY", ["01 00 00 07 00 00 00 02 81 01 04 3f 01 03 ff"], "Sony: preset store 3 (seq 2)")
sony.send(.zoom(4)); sony.send(.zoom(0)); sony.send(.zoom(-8))
expectNext("SONY", ["01 00 00 06 00 00 00 03 81 01 04 07 23 ff",
                    "01 00 00 06 00 00 00 04 81 01 04 07 00 ff",
                    "01 00 00 06 00 00 00 05 81 01 04 07 37 ff"], "Sony: zoom tele 4 / stop / wide 8")
sony.send(.home)
expectNext("SONY", ["01 00 00 05 00 00 00 06 81 01 06 04 ff"], "Sony: home")
sony.send(.focusAuto); sony.send(.focusManual); sony.send(.focus(2)); sony.send(.focus(-1)); sony.send(.focus(0))
expectNext("SONY", ["01 00 00 06 00 00 00 07 81 01 04 38 02 ff",
                    "01 00 00 06 00 00 00 08 81 01 04 38 03 ff",
                    "01 00 00 06 00 00 00 09 81 01 04 08 21 ff",
                    "01 00 00 06 00 00 00 0a 81 01 04 08 30 ff",
                    "01 00 00 06 00 00 00 0b 81 01 04 08 00 ff"], "Sony: focus auto / manual / far / near / stop")
sony.sendRaw(VISCA.powerInquiry(address: 1))
expectNext("SONY", ["01 10 00 05 00 00 00 0c 81 09 04 00 ff"], "Sony: inquiry uses payload type 0x0110")
_ = wait(1) { lock.lock(); defer { lock.unlock() }; return repliesSeen.v.contains(.completion(socket: 0, data: [0x02])) }
lock.lock()
let acks = repliesSeen.v.filter { if case .ack = $0 { return true }; return false }.count
let dones = repliesSeen.v.filter { if case .completion = $0 { return true }; return false }.count
lock.unlock()
check(acks >= 11 && dones >= 12, "Sony: ACK + completion replies parsed", "acks \(acks) completions \(dones)")

sony.send(.presetRecall(0x7E))   // fake camera answers 90 61 41 FF
expectNext("SONY", ["01 00 00 07 00 00 00 0d 81 01 04 3f 02 7e ff"], "Sony: preset 0x7E sent")
check(wait(1) { lock.lock(); defer { lock.unlock() }; return camErr.v.last == .some("VISCA 오류: 지금 실행할 수 없는 명령") },
      "Sony: camera error 90 61 41 FF surfaced", "\(camErr.v)")
sony.send(.home)
check(wait(1) { lock.lock(); defer { lock.unlock() }; return camErr.v.last == .some(nil) }, "Sony: error cleared by next completion")
expectNext("SONY", ["01 00 00 05 00 00 00 0e 81 01 06 04 ff"], "Sony: home after error")

// MARK: 3. Joystick driver: throttle, latest-wins, repeats, dead-man (on the Sony client)

let emits = Box<[(Double, PTZVelocity)]>([])
let joy = PTZAxisDriver<PTZVelocity>(zero: .zero) { v in
    lock.lock(); emits.v.append((now(), v)); lock.unlock()
    sony.send(.panTilt(pan: v.pan, tilt: v.tilt))
}
func emitted() -> [(Double, PTZVelocity)] { lock.lock(); defer { lock.unlock() }; return emits.v }

joy.set(PTZVelocity(pan: 1, tilt: 0, scale: 1))
expectNext("SONY", ["01 00 00 09 00 00 00 0f 81 01 06 01 18 01 02 03 ff"], "joystick: full right → 81 01 06 01 18 01 02 03 FF")

// 40 distinct updates 5 ms apart → throttled to ≤ 20/s
usleep(60_000)
let t0 = now()
var lastV = PTZVelocity.zero
for i in 0..<40 {
    lastV = PTZVelocity(pan: 0.2 + Double(i) * 0.02, tilt: 0.5, scale: 1)
    joy.set(lastV)
    usleep(5_000)
}
let tEnd = now()
usleep(80_000)
let burst = emitted().filter { $0.0 >= t0 }
let gaps = zip(burst.dropFirst(), burst).map { $0.0 - $1.0 }
let rate = Double(burst.count) / (tEnd - t0 + 0.05)
print(String(format: "      burst: 40 updates in %.0f ms → %d sent, min gap %.1f ms, rate %.1f msg/s",
             (tEnd - t0) * 1000, burst.count, (gaps.min() ?? 0) * 1000, rate))
// at most one message per 50 ms of the burst's real length (a slow machine stretches the 5 ms sleeps)
let maxSent = Int((tEnd - t0 + 0.08) / 0.045) + 1
check(burst.count >= 3 && burst.count <= maxSent, "throttle: 40 updates at 5 ms intervals send 3…\(maxSent) messages", "\(burst.count)")
check((gaps.min() ?? 1) >= 0.045, "throttle: ≥ 50 ms between messages (max ~20/s)")
check(burst.last?.1 == lastV, "throttle: latest value wins", "\(String(describing: burst.last?.1)) vs \(lastV)")
let lastBurstHex = hex(VISCA.panTilt(address: 1, pan: VISCA.whole(lastV.pan), tilt: VISCA.whole(lastV.tilt)))
_ = wait(1) { logLines().dropFirst(logMark).filter { $0.0 == "SONY" }.count >= burst.count }
let sonyNew = logLines().dropFirst(logMark).filter { $0.0 == "SONY" }.map { $0.1 }
check(sonyNew.count == burst.count && sonyNew.last?.hasSuffix(lastBurstHex) == true,
      "throttle: camera received exactly the throttled messages", "\(sonyNew.count) vs \(burst.count), last \(sonyNew.last ?? "-")")
logMark = logLines().count

// repeats are not re-sent
let before = emitted().count
for _ in 0..<10 { joy.set(lastV); usleep(10_000) }
check(emitted().count == before, "repeated identical value is not re-sent")

// dead-man: no updates for 500 ms → stop
let tLast = now()
joy.set(lastV)
check(wait(1.2) { emitted().last?.1 == .zero }, "dead-man: stop sent without any UI event")
let dmDelay = (emitted().last!.0 - tLast) * 1000
print(String(format: "      dead-man stop after %.0f ms", dmDelay))
check(dmDelay >= 480 && dmDelay <= 650, "dead-man fires ~500 ms after the last update", String(format: "%.0f ms", dmDelay))
expectNext("SONY", ["01 00 00 09 00 00 00 \(String(format: "%02x", 0x0f + burst.count + 1)) 81 01 06 01 01 01 03 03 ff"],
           "dead-man: camera received stop 81 01 06 01 01 01 03 03 FF")

// heartbeat keeps it moving; explicit stop is immediate
let hb = PTZVelocity(pan: -0.5, tilt: -1, scale: 1)
let tHB = now()
joy.set(hb)
for _ in 0..<6 { usleep(200_000); joy.set(hb) }   // 1.2 s held still with 200 ms keep-alives
let hbEmits = emitted().filter { $0.0 >= tHB }
check(hbEmits.count == 1 && hbEmits[0].1 == PTZVelocity(pan: -12, tilt: -20), "heartbeat: held joystick sends once, no dead-man stop",
      "\(hbEmits.map { $0.1 })")
let tStop = now()
joy.stop()
check(wait(0.2) { emitted().last?.1 == .zero }, "explicit stop sent")
let stopLatency = (emitted().last!.0 - tStop) * 1000
check(stopLatency < 20, "explicit stop bypasses throttle", String(format: "%.1f ms", stopLatency))
let seqHB = 0x0f + burst.count + 2
expectNext("SONY", ["01 00 00 09 00 00 00 \(String(format: "%02x", seqHB)) 81 01 06 01 0c 14 01 02 ff",
                    "01 00 00 09 00 00 00 \(String(format: "%02x", seqHB + 1)) 81 01 06 01 01 01 03 03 ff"],
           "camera received left-down 0C/14 then stop")

// identical whole VISCA steps are sent once (a ramp's fine speeds often round to the same step); stops always go
// out; anything else sent (home, preset) clears it
func sonyMsg(_ seq: Int, _ p: [UInt8]) -> String {
    "01 00 00 \(String(format: "%02x", p.count)) 00 00 00 \(String(format: "%02x", seq)) " + hex(p)
}
let p3 = VISCA.panTilt(address: 1, pan: 3, tilt: 0), p4 = VISCA.panTilt(address: 1, pan: 4, tilt: 0)
let stopP = VISCA.stop(address: 1), homeP = VISCA.home(address: 1)
sony.send(.panTilt(pan: 3.2, tilt: 0)); sony.send(.panTilt(pan: 3.4, tilt: 0)); sony.send(.panTilt(pan: 2.6, tilt: 0))
sony.send(.panTilt(pan: 4, tilt: 0))
sony.send(.stop); sony.send(.stop)
sony.send(.panTilt(pan: 4, tilt: 0)); sony.send(.home); sony.send(.panTilt(pan: 4, tilt: 0)); sony.send(.panTilt(pan: 4.1, tilt: 0))
sony.send(.zoom(2.2)); sony.send(.zoom(1.8)); sony.send(.zoom(0))
let z2 = VISCA.zoom(address: 1, speed: 2), z0 = VISCA.zoom(address: 1, speed: 0)
let s0 = seqHB + 2
expectNext("SONY", [sonyMsg(s0, p3), sonyMsg(s0 + 1, p4), sonyMsg(s0 + 2, stopP), sonyMsg(s0 + 3, stopP),
                    sonyMsg(s0 + 4, p4), sonyMsg(s0 + 5, homeP), sonyMsg(s0 + 6, p4), sonyMsg(s0 + 7, z2), sonyMsg(s0 + 8, z0)],
           "VISCA: the same whole step is sent once; stops always; home clears it")
sony.stop()

// MARK: key gate (a held key let go must stop the camera wherever the focus is)
do {
    typealias G = PTZKeyGate
    func g(up: Bool = false, held: Bool = false, flags: Bool = false, mod: Bool = false, typing: Bool = false) -> G {
        G.of(keyUp: up, held: held, flagsChanged: flags, modified: mod, typing: typing)
    }
    check(g(up: true, held: true, typing: true) == .release, "held key let go in a text field: released")
    check(g(up: true, held: true, mod: true) == .release, "held key let go with Command down: released")
    check(g(flags: true, mod: true) == .stop && g(flags: true, mod: true, typing: true) == .stop, "Command / Control / Option down: stop")
    check(g(mod: true) == .pass && g(typing: true) == .pass && g(up: true, typing: true) == .pass, "shortcuts and typing stay theirs")
    check(g() == .handle && g(flags: true) == .handle && g(up: true) == .handle, "plain keys: handled")
}

// MARK: 4. Raw VISCA over TCP (5678) incl. reconnect

states.v.removeAll()
let tcpC = VISCAClient(host: "127.0.0.1", port: 5678, framing: .rawTCP, address: 1)
hook(tcpC)
tcpC.start()
check(wait(3) { lastState() == .connected }, "TCP: connected", "\(states.v)")
tcpC.send(.presetRecall(1))
tcpC.send(.panTilt(pan: -24, tilt: 20))
tcpC.send(.stop)
expectNext("TCP", ["81 01 04 3f 02 01 ff", "81 01 06 01 18 14 01 01 ff", "81 01 06 01 01 01 03 03 ff"],
           "TCP: raw preset recall 1 / up-left max / stop")
tcpC.send(.presetRecall(0x7D))   // fake camera drops the connection after this
check(wait(3) { logLines().contains { $0.0 == "TCPDROP" } }, "TCP: camera dropped the connection")
check(wait(3) { lock.lock(); defer { lock.unlock() }; return states.v.contains { if case .error = $0 { return true }; return false } },
      "TCP: drop reported as error", "\(states.v)")
check(wait(6) { lastState() == .connected && logLines().filter { $0.0 == "TCPCONNECT" }.count >= 2 }, "TCP: reconnected", "\(states.v)")
print("      TCP states: \(states.v.map { $0.text })")
logMark = logLines().count
tcpC.send(.home)
expectNext("TCP", ["81 01 06 04 ff"], "TCP: command after reconnect")
// the link breaks while the camera moves: one pan/tilt stop and one zoom stop after the reconnect
let panStop = "81 01 06 01 01 01 03 03 ff", zoomStop = hex(VISCA.zoom(address: 1, speed: 0))
let drop = VISCA.presetRecall(address: 1, preset: 0x7D)
func drops() -> Int { logLines().filter { $0.0 == "TCPDROP" }.count }
func connects() -> Int { logLines().filter { $0.0 == "TCPCONNECT" }.count }
var seenDrops = drops(), seenConnects = connects()
tcpC.send(.panTilt(pan: -24, tilt: 20))
tcpC.send(.zoom(3))
tcpC.sendRaw(drop)
check(wait(3) { drops() > seenDrops }, "TCP: dropped while moving")
expectNext("TCP", [hex(VISCA.panTilt(address: 1, pan: -24, tilt: 20)), hex(VISCA.zoom(address: 1, speed: 3)), hex(drop), panStop, zoomStop],
           "TCP: moving when the link broke → stopped after the reconnect", timeout: 8)
check(wait(6) { connects() > seenConnects && lastState() == .connected }, "TCP: reconnected", "\(states.v)")
// stopped (and answered) before the break: nothing is sent after the reconnect
seenDrops = drops(); seenConnects = connects()
tcpC.send(.panTilt(pan: -24, tilt: 20))
tcpC.send(.stop)
usleep(200_000)
tcpC.sendRaw(drop)
check(wait(3) { drops() > seenDrops }, "TCP: dropped while still")
expectNext("TCP", [hex(VISCA.panTilt(address: 1, pan: -24, tilt: 20)), panStop, hex(drop)], "TCP: move / stop / drop")
check(wait(6) { connects() > seenConnects }, "TCP: reconnected again")
usleep(500_000)
check(logLines().dropFirst(logMark).filter { $0.0 == "TCP" }.isEmpty, "TCP: no extra stop when the camera was still")
tcpC.stop()

// MARK: 5. Raw VISCA over UDP (1259), camera address 2

states.v.removeAll()
let rawU = VISCAClient(host: "127.0.0.1", port: 1259, framing: .rawUDP, address: 2)
hook(rawU)
rawU.start()
rawU.send(.presetRecall(5))     // non-motion: queued until the socket is ready
expectNext("RAWUDP", ["82 01 04 3f 02 05 ff"], "raw UDP: preset recall 5 at address 2")
check(wait(2) { lastState() == .connected }, "raw UDP: connected after reply")
rawU.stop()

// MARK: 6. Unreachable camera

states.v.removeAll()
let dead = VISCAClient(host: "127.0.0.1", port: 5699, framing: .rawTCP)
hook(dead)
dead.start()
check(wait(4) { if case .error = lastState() { return true }; return false }, "TCP: unreachable camera → error", "\(states.v)")
print("      unreachable status: \(lastState()?.text ?? "-")")
dead.stop()
let deadU = VISCAClient(host: "127.0.0.1", port: 52399, framing: .sonyIP)
deadU.replyTimeout = 0.5
states.v.removeAll()
hook(deadU)
deadU.start()
usleep(100_000)
deadU.send(.home)
check(wait(3) { if case .error = lastState() { return true }; return false }, "UDP: silent camera → error", "\(states.v)")
print("      silent UDP status: \(lastState()?.text ?? "-")")
deadU.stop()

// MARK: smooth start / stop (PTZRamp)
do {
    func run(_ from: Double, _ to: Double, time: Double = 0.5, max m: Double = 24, ticks: Int = 40) -> [Double] {
        var c = from, out: [Double] = []
        for _ in 0..<ticks { c = PTZRamp.next(current: c, target: to, dt: 0.05, time: time, max: m); out.append(c) }
        return out
    }
    let up = run(0, 24)
    check(up[0] == 1, "ramp starts at the slowest step", "\(up.prefix(3))")
    check(zip(up, up.dropFirst()).allSatisfy { $1 >= $0 }, "ramp up never slows")
    let steps = zip(up, up.dropFirst()).map { $1 - $0 }.prefix(8)
    check(zip(steps, steps.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 }, "ramp up builds up exponentially (growing increments)", "\(Array(steps))")
    let reach = (up.firstIndex(of: 24) ?? 99) + 1
    check(reach >= 9 && reach <= 12, "full speed after about the ramp time (0.5 s = 10 ticks)", "\(reach)")
    let down = run(24, 0)
    check(down.contains(0) && zip(down, down.dropFirst()).allSatisfy { $1 <= $0 }, "ramp down eases to a stop", "\(down.prefix(12))")
    let dz = (down.firstIndex(of: 0) ?? 99) + 1
    check(dz >= 9 && dz <= 12, "stops after about the ramp time", "\(dz)")
    let rev = run(10, -10)
    let firstNeg = rev.firstIndex { $0 < 0 } ?? 99
    check(rev[..<firstNeg].last == 0 && rev[firstNeg] == -1, "reversing: slows to a stop, then builds up the other way", "\(rev.prefix(12))")
    check(run(5, 12).last == 12 && run(20, 8).last == 8, "settles on a lower or higher target speed")
    check(PTZRamp.next(current: 0, target: 24, dt: 0.05, time: 0, max: 24) == 24
          && PTZRamp.next(current: 24, target: 0, dt: 0.05, time: 0, max: 24) == 0, "ramp time 0: instant (option off)")
}

// MARK: PTZEaser (ramped speeds to the drivers)
do {
    final class Rec { var pt: [(Double, Double)] = []; var z: [Double] = []; var hard = 0 }
    let r = Rec(), lk = NSLock()
    let e = PTZEaser(emitPanTilt: { p, t in lk.lock(); r.pt.append((p, t)); lk.unlock() },
                     emitZoom: { z in lk.lock(); r.z.append(z); lk.unlock() },
                     hardStopPanTilt: { lk.lock(); r.hard += 1; lk.unlock() }, hardStopZoom: {})
    func pans() -> [Double] { lk.lock(); defer { lk.unlock() }; return r.pt.map(\.0) }
    e.setPanTilt(24, 0, time: 0.5, latched: true)
    _ = wait(2) { pans().last == 24 }
    let up = pans()
    check(up.first! < 0.5 && up.last == 24 && zip(up, up.dropFirst()).allSatisfy { $1 >= $0 } && up.count >= 8,
          "easer: latched move builds up from almost nothing to full speed", "\(up.prefix(4))")
    usleep(700_000)
    check(pans().last == 24, "easer: latched move keeps going (no dead-man)")
    e.setPanTilt(0, 0, time: 0.5, latched: false)
    _ = wait(2) { pans().last == 0 }
    let down = Array(pans().drop { $0 != 24 }.dropFirst(0))
    check(down.last == 0 && down.filter { $0 > 1 && $0 < 24 }.count >= 4, "easer: stop eases down to 0", "\(down.suffix(14))")
    let tail = down.filter { $0 > 0 }.suffix(3)
    check(tail.allSatisfy { $0 < 1 }, "easer: the last moments of a stop are finer than VISCA's slowest step (smooth on NDI)", "\(Array(tail))")
    e.sync(); let hardBefore = r.hard
    e.setPanTilt(0, 0, time: 0.5, latched: false); e.sync()
    check(r.hard == hardBefore + 1, "easer: stop while still sends a hard stop (ends moves started elsewhere)")
    // joystick (fed): stops easing down by itself when not refreshed
    e.setPanTilt(-24, 0, time: 0.3, latched: false)
    _ = wait(2) { pans().last == -24 }
    check(wait(2) { pans().last == 0 }, "easer: joystick not refreshed for 500 ms → eases to a stop", "\(pans().suffix(8))")
    // a slow camera (Speed ~11 % → 2.7 of 24): the start passes through many fine speeds, not 1 → 2 → 3
    lk.lock(); r.pt = []; lk.unlock()
    e.setPanTilt(2.7, 0, time: 1, latched: true)
    _ = wait(2) { pans().last == 2.7 }
    let slow = pans()
    check(Set(slow.map { ($0 * 100).rounded() }).count >= 8 && slow.first! < 0.5, "easer: a slow move ramps in fine steps", "\(slow.prefix(10))")
    e.reset()
    // zoom rocker held (fed every 0.2 s), like PTZZoomRocker: builds up, keeps zooming, eases off on release
    lk.lock(); r.z = []; lk.unlock()
    for _ in 0..<10 { e.setZoom(4, time: 0.5, latched: false); usleep(200_000) }
    lk.lock(); let held = r.z; lk.unlock()
    check(held.first! < 0.2 && held.contains(4) && held.last == 4, "easer: zoom rocker held builds up finely and keeps zooming", "\(held.prefix(6))")
    e.setZoom(0, time: 0.5, latched: false)
    _ = wait(2) { lk.lock(); defer { lk.unlock() }; return r.z.last == 0 }
    lk.lock(); let rel = r.z; lk.unlock()
    check(rel.last == 0, "easer: zoom rocker released eases to a stop", "\(rel.suffix(8))")
    e.setZoom(7, time: 0.3, latched: true)
    _ = wait(2) { lk.lock(); defer { lk.unlock() }; return r.z.last == 7 }
    e.reset(); e.sync(); usleep(200_000)
    lk.lock(); let zAfter = r.z.last; lk.unlock()
    check(zAfter == 7, "easer: reset (preset / home) sends nothing further")
    // reset is synchronous: once it returns no tick can still emit (a move must not land after home / a preset)
    for _ in 0..<20 {
        e.setPanTilt(24, 0, time: 0.2, latched: true)
        usleep(UInt32.random(in: 0...120_000))
        e.reset()
        lk.lock(); let n = r.pt.count; lk.unlock()
        usleep(120_000)
        lk.lock(); let m = r.pt.count; lk.unlock()
        if n != m { check(false, "easer: no emit after reset() returns", "\(m - n) late"); break }
    }
    check(true, "easer: reset() returns only after the last tick (20 random runs)")
}

print("\nfake camera log: \(logPath)")
// Track settings from before the zoom switch: "none" = no zooming, a shot = zooming to it
func trackCfg(_ json: String) -> PTZCameraConfig { try! JSONDecoder().decode(PTZCameraConfig.self, from: Data(json.utf8)) }
let tNone = trackCfg(#"{"trackShot":"none"}"#), tClose = trackCfg(#"{"trackShot":"close"}"#)
let tNew = trackCfg(#"{"trackShot":"full","trackZoom":false}"#), tEmpty = trackCfg("{}")
check(tNone.trackShot == "waist" && !tNone.trackZoom, "old 'No zoom': Waist, zoom off")
check(tClose.trackShot == "close" && tClose.trackZoom, "old Close: Close, zooming along")
check(tNew.trackShot == "full" && !tNew.trackZoom, "new settings kept as saved")
check(tEmpty.trackShot == "waist" && !tEmpty.trackZoom && tEmpty.trackTightness.isEmpty, "no Track settings: Waist, zoom off")
check(!tEmpty.trackPanLock && !tEmpty.trackTiltLock, "no lock settings: tracking pans and tilts")
var locked = PTZCameraConfig(); locked.panTiltSpeed = 1
locked.trackTiltLock = true
check(locked.trackVelocity(pan: 1, tilt: 1) == PTZVelocity(pan: 1, tilt: 0, scale: 1), "tilt lock: tracking only pans")
locked.trackTiltLock = false; locked.trackPanLock = true
check(locked.trackVelocity(pan: -1, tilt: 0.5) == PTZVelocity(pan: 0, tilt: 0.5, scale: 1), "pan lock: tracking only tilts")

print("RESULT: \(passes) passed, \(failures) failed")
cam.terminate()
exit(failures == 0 ? 0 : 1)
