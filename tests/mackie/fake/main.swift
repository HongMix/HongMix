// Fake X-Touch: a virtual MIDI port pair named "X-Touch INT". Prints what HongMix sends
// (LCD text, faders, LEDs), then presses MUTE 1 and moves fader 1, and checks the echo.
//   swiftc -o /tmp/fake_xtouch tests/mackie/fake/main.swift && /tmp/fake_xtouch
import CoreMIDI
import Foundation

var client = MIDIClientRef(), src = MIDIEndpointRef(), dst = MIDIEndpointRef()
var lcd = [UInt8](repeating: 32, count: 112)
var faders = [Int: Int](), leds = [Int: Int](), sysexBuf: [UInt8] = [], colors: [UInt8] = []
let lock = NSLock()

MIDIClientCreateWithBlock("fake-xtouch" as CFString, &client, nil)
MIDISourceCreateWithProtocol(client, (ProcessInfo.processInfo.environment["PORT"] ?? "X-Touch INT") as CFString, ._1_0, &src)
func take(_ b: [UInt8]) {
    var i = 0
    while i < b.count {
        let st = b[i]
        if st == 0xF0 {
            let end = b[i...].firstIndex(of: 0xF7) ?? b.count - 1; let m = Array(b[i...end]); i = end + 1
            if m.count > 7, m[5] == 0x12 { for (k, c) in m[7..<(m.count - 1)].enumerated() { lcd[Int(m[6]) + k] = c } }
            if m.count > 7, m[5] == 0x72 { colors = Array(m[6..<14]) }
            if ProcessInfo.processInfo.environment["DBG"] != nil { print("sysex", m.count, m.prefix(8).map { String($0, radix: 16) }) }
            continue
        }
        switch st & 0xF0 {
        case 0xE0: faders[Int(st & 0xF)] = Int(b[i+1]) | Int(b[i+2]) << 7; i += 3
        case 0x90: leds[Int(b[i+1])] = Int(b[i+2]); i += 3
        case 0xB0: i += 3
        case 0xD0: i += 2
        default: i += 1
        }
    }
}
// UMP in: type 2 = MIDI 1.0 channel voice, type 3 = SysEx (6 bytes per packet)
MIDIDestinationCreateWithProtocol(client, (ProcessInfo.processInfo.environment["PORT"] ?? "X-Touch INT") as CFString, ._1_0, &dst) { list, _ in
    lock.lock(); defer { lock.unlock() }
    for pp in list.unsafeSequence() {
        let words = Array(MIDIEventPacket.WordCollection(pp))
        var w = 0
        while w < words.count {
            let x = words[w], type = x >> 28
            if type == 2 { take([UInt8(x >> 16 & 0xFF), UInt8(x >> 8 & 0x7F), UInt8(x & 0x7F)]); w += 1 }
            else if type == 3, w + 1 < words.count {
                let st = x >> 20 & 0xF, n = Int(x >> 16 & 0xF), y = words[w + 1]
                let d = [UInt8(x >> 8 & 0xFF), UInt8(x & 0xFF), UInt8(y >> 24), UInt8(y >> 16 & 0xFF), UInt8(y >> 8 & 0xFF), UInt8(y & 0xFF)].prefix(n)
                if st == 0 || st == 1 { sysexBuf = [0xF0] }
                sysexBuf += d
                if st == 0 || st == 3 { take(sysexBuf + [0xF7]) }
                w += 2
            } else { w += type >= 3 ? 2 : 1 }
        }
    }
}
func send(_ bytes: [UInt8]) {
    var pl = MIDIPacketList(); let pkt = MIDIPacketListInit(&pl)
    _ = MIDIPacketListAdd(&pl, 1024, pkt, 0, bytes.count, bytes)
    MIDIReceived(src, &pl)
}
func report(_ title: String) {
    lock.lock(); defer { lock.unlock() }
    print("== \(title)")
    print("top:    |\(String(decoding: lcd[0..<56], as: UTF8.self))|")
    print("bottom: |\(String(decoding: lcd[56..<112], as: UTF8.self))|")
    print("faders:", (0...8).map { faders[$0].map { String(format: "%.2f", Double($0) / 16383) } ?? "-" }.joined(separator: " "))
    print("mute LEDs:", (16...23).map { leds[$0] ?? -1 }, "select:", (24...31).map { leds[$0] ?? -1 }, "colours:", colors)
}
RunLoop.main.run(until: Date().addingTimeInterval(4)); report("after connect")
lock.lock(); let muteBefore = leds[16] ?? 0, faderBefore = faders[0] ?? 0; lock.unlock()
if let v = ProcessInfo.processInfo.environment["SET_FADER1"].flatMap(Double.init) {   // restore a level by hand
    let n = Int(v * 16383); send([0x90, 104, 127]); send([0xE0, UInt8(n & 0x7F), UInt8(n >> 7)]); send([0x90, 104, 0])
    RunLoop.main.run(until: Date().addingTimeInterval(0.5)); exit(0)
}
send([0x90, 16, 127]); send([0x90, 16, 0])                  // MUTE 1
send([0x90, 104, 127]); send([0xE0, 0x00, 0x20]); send([0x90, 104, 0])   // touch, fader 1 → 0.25, release
RunLoop.main.run(until: Date().addingTimeInterval(1)); report("after MUTE 1 + fader 1 → 0.25")
lock.lock(); let muteAfter = leds[16] ?? 0; let f = Double(faders[0] ?? 0) / 16383; lock.unlock()
send([0x90, 16, 127]); send([0x90, 16, 0])                  // MUTE 1 back
send([0x90, 104, 127]); send([0xE0, UInt8(faderBefore & 0x7F), UInt8(faderBefore >> 7)]); send([0x90, 104, 0])   // fader 1 back
RunLoop.main.run(until: Date().addingTimeInterval(0.5))
let ok = muteAfter != muteBefore && abs(f - 0.25) < 0.01
print(ok ? "fake x-touch: round trip OK" : "fake x-touch: FAILED (mute \(muteBefore)→\(muteAfter), fader \(f))")
exit(ok ? 0 : 1)
