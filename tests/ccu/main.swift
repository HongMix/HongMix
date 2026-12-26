import Foundation
import Darwin

var passes = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passes += 1 } else { failures += 1; print("FAIL: \(what)") }
}

// MARK: labels from Sony's EVI-H100 VISCA value tables
do {
    check(CCUScale.label(.iris, 0x11) == "F1.6", "iris 11h = F1.6")
    check(CCUScale.label(.iris, 0x0C) == "F4", "iris 0Ch = F4")
    check(CCUScale.label(.iris, 0x00) == "CLOSE", "iris 00h = closed")
    check(CCUScale.label(.gain, 0x00) == "-3 dB" && CCUScale.label(.gain, 0x01) == "0 dB" && CCUScale.label(.gain, 0x0F) == "+28 dB", "gain table")
    check(CCUScale.label(.shutter, 0x06, fifty: true) == "1/50" && CCUScale.label(.shutter, 0x06, fifty: false) == "1/60", "shutter 06h: 1/50 or 1/60")
    check(CCUScale.label(.shutter, 0x13, fifty: true) == "1/3500", "shutter 13h at 50 Hz")
    check(CCUScale.label(.redGain, 0x80) == "0" && CCUScale.label(.redGain, 0x85) == "+5" && CCUScale.label(.blueGain, 0x7D) == "-3",
          "R/B gain shown around the middle (80h = 0)")
    check(CCUScale.label(.iris, 0x03) == "3", "a code outside the table shows the raw step")
    check(CCUScale.next(.iris, from: 0x05, up: true) == 0x06 && CCUScale.next(.iris, from: 0x00, up: true) == 0x05,
          "iris steps over the gap between CLOSE and F14")
    check(CCUScale.next(.iris, from: 0x11, up: true) == 0x11, "iris stops at the widest")
    check(CCUScale.next(.gain, from: 0x00, up: false) == 0x00, "gain stops at -3 dB")
}

// MARK: VISCA messages (EVI-H100 command list)
do {
    check(CCUVISCA.direct(.iris, 0x0C, address: 1) == [0x81, 0x01, 0x04, 0x4B, 0x00, 0x00, 0x00, 0x0C, 0xFF], "iris direct")
    check(CCUVISCA.direct(.gain, 0x05, address: 2) == [0x82, 0x01, 0x04, 0x4C, 0x00, 0x00, 0x00, 0x05, 0xFF], "gain direct, address 2")
    check(CCUVISCA.direct(.redGain, 0xA7, address: 1) == [0x81, 0x01, 0x04, 0x43, 0x00, 0x00, 0x0A, 0x07, 0xFF], "R gain 2 nibbles")
    check(CCUVISCA.direct(.shutter, 0x06, address: 1)[3] == 0x4A && CCUVISCA.direct(.blueGain, 1, address: 1)[3] == 0x44, "shutter / B gain codes")
    check(CCUVISCA.exposure(.manual, address: 1) == [0x81, 0x01, 0x04, 0x39, 0x03, 0xFF], "AE manual")
    check(CCUVISCA.whiteBalance(.manual, address: 1) == [0x81, 0x01, 0x04, 0x35, 0x05, 0xFF], "WB manual")
    check(CCUVISCA.onePushTrigger(address: 1) == [0x81, 0x01, 0x04, 0x10, 0x05, 0xFF], "one push WB trigger")
    check(CCUVISCA.inquiry(.value(.iris), address: 1) == [0x81, 0x09, 0x04, 0x4B, 0xFF], "iris inquiry")
    check(CCUVISCA.inquiry(.exposure, address: 1) == [0x81, 0x09, 0x04, 0x39, 0xFF] &&
          CCUVISCA.inquiry(.whiteBalance, address: 1) == [0x81, 0x09, 0x04, 0x35, 0xFF], "mode inquiries")
    // replies: data between "y0 50" and FF
    var s = CCUState()
    check(s.apply(.value(.iris), data: [0x00, 0x00, 0x00, 0x0C]) && s.values[.iris] == 0x0C, "iris reply read")
    check(s.apply(.value(.redGain), data: [0x00, 0x00, 0x0A, 0x07]) && s.values[.redGain] == 0xA7, "R gain reply read")
    check(s.apply(.exposure, data: [0x03]) && s.exposure == .manual, "AE mode reply")
    check(s.apply(.whiteBalance, data: [0x00]) && s.whiteBalance == .auto, "WB mode reply")
    check(!s.apply(.value(.gain), data: [0x01]), "a short reply is ignored")
    check(!s.apply(.exposure, data: [0x42]), "an unknown mode is ignored")
    check(s.supports(.iris) && !s.supports(.shutter), "a value the camera answered is supported; one it never answered isn't")
}

// MARK: what changing a value needs first
do {
    var s = CCUState(); s.exposure = .auto; s.whiteBalance = .auto
    check(CCUVISCA.needsMode(.iris, s) == .exposure(.manual), "iris while auto exposure: manual exposure first")
    s.exposure = .irisPriority
    check(CCUVISCA.needsMode(.iris, s) == nil, "iris priority lets iris be set")
    check(CCUVISCA.needsMode(.gain, s) == .exposure(.manual), "gain needs manual")
    check(CCUVISCA.needsMode(.redGain, s) == .whiteBalance(.manual), "R gain while auto WB: manual WB first")
    s.whiteBalance = .manual
    check(CCUVISCA.needsMode(.blueGain, s) == nil, "manual WB: no change")
}

// MARK: 2.9.6 CAM keys (which input each key controls)
do {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    var o = CCUCameraOrder()
    let all: Set<UUID> = [a, b, c, d]
    check(o.keys(cameras: [a, b, c], existing: all) == [a, b, c], "no assignment: camera inputs in input order")
    o.set(0, to: d, current: [a, b, c])
    check(o.keys(cameras: [a, b, c], existing: all) == [d, b, c, a], "key 1 = a non-camera input; the old key-1 camera moves on")
    o.set(2, to: d, current: o.keys(cameras: [a, b, c], existing: all))
    check(o.keys(cameras: [a, b, c], existing: all) == [c, b, d, a], "an input already on a key swaps (never on two keys)")
    check(o.keys(cameras: [a, b, c], existing: [a, b, c]) == [c, b, a], "a removed input leaves its key")
    let back = try! JSONDecoder().decode(CCUCameraOrder.self, from: try! JSONEncoder().encode(o))
    check(back == o, "the key order saves and loads")
}

// MARK: the camera's make per input
do {
    check(CameraBrand.effective(chosen: nil, ptzSpeaksVISCA: true) == .visca, "a VISCA PTZ camera needs no choice")
    check(CameraBrand.effective(chosen: nil, ptzSpeaksVISCA: false) == .none, "no PTZ, no choice: picture only")
    check(CameraBrand.effective(chosen: .blackmagic, ptzSpeaksVISCA: true) == .blackmagic, "the chosen make wins")
}

// MARK: Sony values
do {
    check(SonyParam.iris.label(280) == "f2.8" && SonyParam.iris.label(400) == "f4" && SonyParam.iris.label(0xFFFE) == "--", "Sony f-number")
    check(SonyParam.iso.label(800) == "ISO 800" && SonyParam.iso.label(0xFFFFFF) == "ISO AUTO", "Sony ISO and auto")
    check(SonyParam.iso.label(0x1000_0C80) == "ISO 3200", "Sony ISO ignores the flag bits")
    check(SonyParam.shutter.label(0x0001_0032) == "1/50" && SonyParam.shutter.label(0x0002_0001) == "2\"", "Sony shutter")
    check(SonyParam.shutter.label(0x000D_000A) == "1.3\"" && SonyParam.shutter.label(0) == "Bulb", "Sony long shutter, bulb")
    check(SonyParam.whiteBalance.label(0x100) == "K" && SonyParam.kelvin.label(5600) == "5600K", "Sony WB")
    check(SonyParam.tint.label(-3) == "-3" && SonyParam.tint.label(4) == "+4", "Sony tint signed")
    check(SonyParam.exposureMode.label(0x8053) == "M", "Sony movie M = M")
    let l: [Int64] = [100, 200, 400, 800]
    check(SonyParam.step(l, from: 200, up: true) == 400 && SonyParam.step(l, from: 200, up: false) == 100, "Sony step up / down")
    check(SonyParam.step(l, from: 800, up: true) == 800, "Sony step stays at the top")
    check(SonyParam.step(l, from: 300, up: true) == 200 || SonyParam.step(l, from: 300, up: true) == 400, "Sony step from a value not in the list")
    check(SonyParam.step([], from: 1, up: true) == nil, "Sony step with no list")
}

// MARK: 2.9.6 review: a mock VISCA camera (no network) answers what the CCU sends
do {
    /// Keeps the values a direct command sets and answers inquiries like a camera: "90 50 00 00 0p 0q FF",
    /// syntax error "90 60 02 FF" for what it doesn't know.
    final class MockCamera {
        var values: [UInt8: Int] = [:]
        let knows: Set<UInt8>
        init(knows: Set<UInt8>) { self.knows = knows }
        func receive(_ m: [UInt8]) -> [UInt8] {
            guard m.count >= 5, m.first! & 0xF0 == 0x80, m.last == 0xFF, m[2] == 0x04, knows.contains(m[3]) else {
                return [0x90, 0x60, 0x02, 0xFF]
            }
            if m[1] == 0x01, m.count == 9 { values[m[3]] = Int(m[6]) << 4 | Int(m[7]); return [0x90, 0x51, 0xFF] }
            if m[1] == 0x09 { let v = values[m[3]] ?? 0; return [0x90, 0x50, 0x00, 0x00, UInt8(v >> 4), UInt8(v & 0x0F), 0xFF] }
            return [0x90, 0x60, 0x02, 0xFF]
        }
    }
    let cam = MockCamera(knows: [0x4B, 0x4C, 0x4A, 0x43])   // no B gain
    var s = CCUState()
    for p in CCUParam.allCases {
        _ = cam.receive(CCUVISCA.direct(p, p == .redGain ? 0x9C : 0x07, address: 1))
        let r = cam.receive(CCUVISCA.inquiry(.value(p), address: 1))
        if r[1] == 0x50 { check(s.apply(.value(p), data: Array(r[2..<(r.count - 1)])), "mock reply for \(p) read") }
        else { check(CCUVISCA.meansNotSupported(errorCode: r[2]), "mock syntax error = not supported (\(p))") }
    }
    check(s.values[.iris] == 0x07 && s.values[.redGain] == 0x9C && !s.supports(.blueGain), "set → read back through the mock camera")
    check(!CCUVISCA.meansNotSupported(errorCode: 0x03), "command buffer full is not 'not supported'")
    check(CCUVISCA.direct(.gain, 5, address: 9)[0] == 0x87 && CCUVISCA.direct(.gain, 5, address: 0)[0] == 0x81, "address clamped to 1…7")
    check(CCUVISCA.direct(.redGain, 300, address: 1)[6...7] == [0x0F, 0x0F] && CCUVISCA.direct(.iris, -4, address: 1)[6...7] == [0, 0],
          "value clamped to one byte")
    check(CCUVISCA.direct(.iris, 0x0C, address: 1).allSatisfy { $0 != 0xFF } == false &&
          CCUVISCA.direct(.redGain, 0xFF, address: 1).dropLast().allSatisfy { $0 != 0xFF }, "no FF inside a message")
    check(CCUScale.next(.iris, from: 0x14, up: false) == 0x11 && CCUScale.next(.iris, from: 0x14, up: true) == 0x11,
          "iris from an unknown wide code goes to the widest, never to CLOSE")
    check(CCUScale.next(.iris, from: 0x03, up: true) == 0x05 && CCUScale.next(.iris, from: 0x03, up: false) == 0x00, "iris between CLOSE and F14")
}

// MARK: 2.9.6 RCP: coalescing, quick keys, Sony ordering, scene files
do {
    var c = CCUCoalescer()
    c.push(.iris, 5); c.push(.iris, 6); c.push(.iris, 7)
    c.push(.exposure, 3)
    check(c.pending.count == 2 && c.pending[0].kind == .exposure, "drag values coalesce; a mode goes first")
    check(c.next(now: 0)?.kind == .exposure, "first change goes at once")
    check(c.next(now: 0.03) == nil && abs((c.wait(now: 0.03) ?? 0) - 0.045) < 1e-9, "the next waits for the interval")
    let n = c.next(now: 0.08)
    check(n?.kind == .iris && n?.value == 7, "only the latest iris value is sent")
    check(c.next(now: 1) == nil && c.wait(now: 1) == nil, "nothing left")
    // at most one command per 75 ms: a 1 s drag of 200 moves sends ≤ 14
    var d = CCUCoalescer(); var sent = 0
    for t in 0..<200 { d.push(.iris, Int64(t)); if d.next(now: Double(t) * 0.005) != nil { sent += 1 } }
    check(sent <= 14 && sent >= 12, "a fast drag is held to about 13 commands / s (\(sent))")

    let gain = CCUScale.codes(.gain).map(Int64.init)
    let q = RCPQuick.pick(gain, label: { CCUScale.label(.gain, Int($0)) }, prefer: ["0 dB", "+6 dB", "+12 dB", "+3 dB"])
    check(q == [1, 4, 7], "quick keys: only labels the camera has, in order")
    check(RCPQuick.sonyIrisOrder([280, 0xFFFE, 400, 1600, 0]) == [1600, 400, 280], "Sony iris closed → open, no-value codes dropped")
    check(RCPQuick.sonyShutterOrder([0x0001_0064, 0, 0x0001_0032, 0x0002_0001]) == [0, 0x0002_0001, 0x0001_0032, 0x0001_0064],
          "Sony shutter slow → fast, bulb first")
    let iris = CCUScale.codes(.iris).map(Int64.init)
    check(RCPQuick.position(iris.last!, in: iris) == 1 && RCPQuick.position(iris.first!, in: iris) == 0, "fader: widest at the top")
    check(RCPQuick.value(at: 1.4, in: iris) == iris.last && RCPQuick.value(at: -1, in: iris) == iris.first, "fader clamps")
    check(RCPQuick.position(99, in: iris) == nil, "a value outside the list has no fader position")

    let cam = UUID()
    var book = CCUSceneBook()
    book.store(2, camera: cam, CCUScene(savedAt: Date(timeIntervalSince1970: 0),
                                        values: ["iris": 0x0C, "exposure": 3, "wb": 5, "whiteR": 0x90, "nd": 1, "bogus": 9]))
    book.store(7, camera: cam, CCUScene(savedAt: Date(), values: ["iris": 1]))
    check(book.scene(7, camera: cam) == nil && book.scene(2, camera: cam) != nil, "scenes 1–6 only")
    let order = book.scene(2, camera: cam)!.recallOrder.map(\.0)
    check(order == [.exposure, .wb, .iris, .nd, .whiteR], "recall: modes first; unknown controls left out")
    let back = try! JSONDecoder().decode(CCUSceneBook.self, from: try! JSONEncoder().encode(book))
    check(back == book, "scene files save and load")
}

// MARK: 2.9.6 v7 layout: picture 2/3, panel 1/3 (never under its minimum)
do {
    let small = RCPLayout.plan(width: RCPLayout.minWindow.width)
    check(small.panel >= RCPLayout.panelMin && abs(small.left + small.panel + RCPLayout.gap + 2 * RCPLayout.pad - RCPLayout.minWindow.width) < 0.5,
          "min window: panel at least its minimum, columns fill the width")
    let big = RCPLayout.plan(width: 1500)
    check(abs(big.panel - (1500 - 2 * RCPLayout.pad - RCPLayout.gap) / 3) < 0.5, "1500 pt: panel is a third")
    check(RCPLayout.plan(width: 3000).panel == RCPLayout.panelMax, "very wide: the panel stops growing")
    // 5 displays (GAIN SHUTTER WB TINT ND) at ≥ 64 pt + gaps fit the panel's minimum inside its padding
    check(5 * 64 + 4 * 6 + 24 <= RCPLayout.panelMin, "displays fit panelMin")
}

// MARK: 2.9.6 v7 protocols: the exact messages (sources in CCUProtocols.swift)
do {
    func http(_ w: [CCUWire]) -> [String] { w.compactMap { if case .http(let m, let p, let b) = $0 { return "\(m) \(p) \(b ?? "")" }; return nil } }
    // Blackmagic Camera Control REST API
    check(http(CCUNet.wires(.blackmagic, .iris, 28)) == ["PUT /control/api/v1/lens/iris {\"apertureStop\":2.8}"], "BMD iris")
    check(http(CCUNet.wires(.blackmagic, .gain, 6)) == ["PUT /control/api/v1/video/gain {\"gain\":6}"], "BMD gain")
    check(http(CCUNet.wires(.blackmagic, .shutter, 50)) == ["PUT /control/api/v1/video/shutter {\"shutterSpeed\":50}"], "BMD shutter")
    check(http(CCUNet.wires(.blackmagic, .nd, 2)) == ["PUT /control/api/v1/video/ndFilter {\"stop\":2}"], "BMD ND")
    check(http(CCUNet.wires(.blackmagic, .kelvin, 5600)) == ["PUT /control/api/v1/video/whiteBalance {\"whiteBalance\":5600}"], "BMD WB")
    check(http(CCUNet.wires(.blackmagic, .whiteR, 12)) == ["PUT /control/api/v1/colorCorrection/gain {\"red\":1.12}"], "BMD white R = gain red")
    check(http(CCUNet.wires(.blackmagic, .masterBlack, -5)) == ["PUT /control/api/v1/colorCorrection/lift {\"luma\":-0.05}"], "BMD master black = lift luma")
    check(http(CCUNet.wires(.blackmagic, .saturation, 0)) == ["PUT /control/api/v1/colorCorrection/color {\"saturation\":1}"], "BMD sat")
    check(http(CCUNet.wires(.blackmagic, .bars, 1)) == ["PUT /control/api/v1/camera/colorBars {\"enabled\":true}"], "BMD bars")
    check(CCUNet.spec(.blackmagic, .knee) == nil && !CCUNet.has(.blackmagic, .abb) && CCUNet.has(.blackmagic, .awb), "BMD: no knee, no ABB")
    check(CCUNet.bmdParse("/colorCorrection/lift", ["red": 0.1, "luma": -0.02])[.masterBlack] == -2, "BMD lift read back")
    check(CCUNet.firstNumberList(["supportedGains": [-12, 0, 12]]) == [-12, 0, 12], "BMD supported list")
    // Sony FR7 VISCA v1.10
    func visca(_ w: [CCUWire]) -> [[UInt8]] { w.compactMap { if case .visca(let b) = $0 { return b }; return nil } }
    check(visca(CCUNet.wires(.sonyVISCA, .masterBlack, 0)) == [[0x81, 0x01, 0x05, 0x48, 0x00, 0x03, 0x0D, 0x0E, 0xFF]], "FR7 master black 0 = 03DE")
    check(visca(CCUNet.wires(.sonyVISCA, .blackR, 99)) == [[0x81, 0x01, 0x7E, 0x04, 0x43, 0x00, 0x07, 0x0B, 0x0C, 0xFF]], "FR7 R black +99 = 07BC")
    check(visca(CCUNet.wires(.sonyVISCA, .tint, 0)) == [[0x81, 0x01, 0x05, 0x44, 0x02, 0x00, 0x00, 0x06, 0x03, 0xFF]], "FR7 tint 0 = 63")
    check(visca(CCUNet.wires(.sonyVISCA, .bars, 1, address: 2)) == [[0x82, 0x01, 0x04, 0x7D, 0x02, 0xFF]], "FR7 colour bar on")
    check(visca(CCUNet.wires(.sonyVISCA, .autoIris, 0)) == [[0x81, 0x01, 0x05, 0x34, 0x03, 0xFF]], "FR7 auto iris off")
    // Panasonic AW
    check(http(CCUNet.wires(.panasonicPTZ, .gain, 0)) == ["GET /cgi-bin/aw_cam?cmd=OGU:08&res=1 "], "AW gain 0 dB = 08h")
    check(http(CCUNet.wires(.panasonicPTZ, .whiteR, 0)) == ["GET /cgi-bin/aw_cam?cmd=OSG:39:800&res=1 "], "AW R gain centre 800h")
    check(http(CCUNet.action(.panasonicPTZ, .abb, address: 1)) == ["GET /cgi-bin/aw_cam?cmd=OAS&res=1 "], "AW ABB")
    // ATEM CCmd: 8.0 lift, 4 × fixed16
    let m = CCUATEM.ccmd(source: 1, category: 8, parameter: 0, type: 0x80, values: [0.5, 0, 0, -0.5])
    check(Array(m[4..<8]) == Array("CCmd".utf8) && m[8] == 1 && m[9] == 8 && m[12] == 0x80 && m[17] == 4, "ATEM CCmd header")
    check(Array(m[24..<26]) == [0x04, 0x00] && Array(m[30..<32]) == [0xFC, 0x00] && m.count % 4 == 0, "ATEM fixed16 5.11")
    // API numbers
    check(CCUNet.number("F2.8") == 2.8 && CCUNet.number("+6 dB") == 6 && CCUNet.number("1/50") == 50 && CCUNet.number("CLEAR") == nil, "label numbers")
    check(CCUNet.nearest(2.7, in: CCUNet.irisValues, label: CCUNet.irisLabel) == 28, "API iris 2.7 → F2.8")
}

// MARK: ATEM link: a switcher that restarts is noticed and connected again (fake switcher on 127.0.0.1)
final class FakeATEM {
    private let fd = socket(AF_INET, SOCK_DGRAM, 0)
    private(set) var port = 0
    private let lock = NSLock()
    private var _on = true, _hellos = 0, _commands = 0
    var on: Bool { get { lock.lock(); defer { lock.unlock() }; return _on } set { lock.lock(); _on = newValue; lock.unlock() } }
    var hellos: Int { lock.lock(); defer { lock.unlock() }; return _hellos }
    var commands: Int { lock.lock(); defer { lock.unlock() }; return _commands }

    init() {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        port = Int(UInt16(bigEndian: a.sin_port))
        var tv = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        var peer = sockaddr_in()
        var talking = false
        var buf = [UInt8](repeating: 0, count: 1500)
        while true {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            if !on { talking = false; continue }      // switched off: says nothing, forgets the session
            if n >= 12 {
                let flags = buf[0] >> 3
                if flags & CCUATEM.flagHello != 0 {
                    lock.lock(); _hellos += 1; lock.unlock()
                    peer = from; talking = true
                    reply(CCUATEM.packet(flags: CCUATEM.flagHello, session: 0x53AB, payload: [UInt8](repeating: 0, count: 8)), to: peer)
                } else if talking, n > 12, flags & CCUATEM.flagAckRequest != 0 {
                    lock.lock(); _commands += 1; lock.unlock()
                }
            }
            if talking { reply(CCUATEM.packet(flags: CCUATEM.flagAckRequest, session: 0x8001, id: 1), to: peer) }   // ≈10 / s
        }
    }

    private func reply(_ b: [UInt8], to a: sockaddr_in) {
        var a = a
        _ = withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, b, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }
}

do {
    func wait(_ t: Double, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(t)
        while Date() < end { if cond() { return true }; usleep(10_000) }
        return cond()
    }
    let fake = FakeATEM()
    let a = ATEMClient(host: "127.0.0.1", port: fake.port, silence: 0.6)
    let cmd = CCUATEM.ccmd(source: 1, category: 8, parameter: 0, type: 0x80, values: [0])
    check(a.send(cmd) && a.isReady && wait(1) { fake.commands == 1 }, "ATEM: connected, command arrives")
    usleep(1_200_000)
    check(a.isReady && fake.hellos == 1, "ATEM: a talking switcher stays connected")
    fake.on = false
    check(wait(2) { !a.isReady }, "ATEM: silence = link lost")
    let t0 = Date()
    check(!a.send(cmd) && Date().timeIntervalSince(t0) < 0.2, "ATEM: while off a command is refused at once")
    fake.on = true
    check(wait(12) { a.isReady }, "ATEM: connects again by itself")
    check(a.send(cmd) && wait(1) { fake.commands == 2 }, "ATEM: commands arrive after the restart")
    a.close()
}

// MARK: one read at a time per camera (a camera that is off takes seconds to fail)
do {
    let link = CCUNetLink.shared, cam = UUID()
    let silent = socket(AF_INET, SOCK_STREAM, 0)       // accepts the connection, never answers
    var a = sockaddr_in()
    a.sin_family = sa_family_t(AF_INET)
    a.sin_addr.s_addr = inet_addr("127.0.0.1")
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(silent, $0, len) } }
    _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(silent, $0, &len) } }
    listen(silent, 4)
    check(!link.isReading(cam), "nothing asked: not reading")
    link.read("/video/iso", from: CCUNetLink.Target(brand: .blackmagic, host: "127.0.0.1", port: Int(UInt16(bigEndian: a.sin_port)), cameraID: 1),
              camera: cam) { _ in }
    check(link.isReading(cam), "read waiting for its answer: no second one")
    let end = Date().addingTimeInterval(6)
    while link.isReading(cam), Date() < end { usleep(50_000) }
    check(!link.isReading(cam), "timed out: the next read may go")
    close(silent)
}

print("ccu: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
