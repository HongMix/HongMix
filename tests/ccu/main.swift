import Foundation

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

// MARK: the camera wall
do {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    var w = CCUWall(slots: [])
    w.fill(count: 4, cameras: [a, b, c, d])
    check(w.slots == [a, b, c, d], "an empty wall fills in camera order")
    w.swap(1, 3)
    check(w.slots == [a, d, c, b], "two slots swap: CAM 2 and CAM 4 side by side")
    w.set(0, to: c)
    check(w.slots == [c, d, a, b], "putting a camera that's shown elsewhere swaps it there (never twice on the wall)")
    w.fill(count: 2, cameras: [a, b, c, d])
    check(w.slots == [c, d], "fewer tiles keeps the first ones")
    w.fill(count: 4, cameras: [a, b, c, d])
    check(w.slots == [c, d, a, b], "more tiles adds the cameras not shown yet")
    w.fill(count: 4, cameras: [a, c, d])
    check(!w.slots.contains(b) && w.slots.count == 3, "a removed camera leaves the wall")
    let back = try! JSONDecoder().decode(CCUWall.self, from: try! JSONEncoder().encode(w))
    check(back == w, "the wall saves and loads")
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

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
