// Standalone check of the Mackie Control (Behringer X-Touch) protocol logic (bash tests/mackie/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// Incoming: faders are pitch bend per channel (ch 1–8 strips, ch 9 master), 14 bit
check(Mackie.parse(status: 0xE0, 0x7F, 0x7F) == .fader(strip: 0, value: 1), "strip 1 fader top")
check(Mackie.parse(status: 0xE8, 0x00, 0x00) == .fader(strip: 8, value: 0), "master fader bottom")
if case .fader(3, let v)? = Mackie.parse(status: 0xE3, 0x00, 0x40) { check(abs(v - 8192.0 / 16383) < 1e-9, "half way") } else { check(false, "strip 4 fader") }
// Touch notes 104–112 (strips, master): 127 = touched
check(Mackie.parse(status: 0x90, 104, 127) == .touch(strip: 0, on: true), "touch strip 1")
check(Mackie.parse(status: 0x90, 112, 0) == .touch(strip: 8, on: false), "release master")
// Buttons: REC 0–7, SOLO 8–15, MUTE 16–23, SELECT 24–31, V-Pot push 32–39; bank / channel 46–49
check(Mackie.parse(status: 0x90, 16 + 2, 127) == .button(.mute(2), down: true), "mute strip 3")
check(Mackie.parse(status: 0x90, 8, 127) == .button(.solo(0), down: true), "solo strip 1")
check(Mackie.parse(status: 0x90, 31, 127) == .button(.select(7), down: true), "select strip 8")
check(Mackie.parse(status: 0x90, 0, 0) == .button(.rec(0), down: false), "rec released")
check(Mackie.parse(status: 0x90, 33, 127) == .button(.vpotPush(1), down: true), "v-pot push 2")
check(Mackie.parse(status: 0x90, 46, 127) == .button(.bankLeft, down: true), "bank left")
check(Mackie.parse(status: 0x90, 49, 127) == .button(.channelRight, down: true), "channel right")
check(Mackie.parse(status: 0x80, 16, 64) == .button(.mute(0), down: false), "note off = release")
check(Mackie.parse(status: 0x90, 90, 127) == nil, "other buttons ignored")
// V-Pots: CC 16–23, relative: 1…15 clockwise, 65…79 counter-clockwise
check(Mackie.parse(status: 0xB0, 16, 1) == .vpot(strip: 0, delta: 1), "v-pot 1 one tick right")
check(Mackie.parse(status: 0xB0, 23, 0x43) == .vpot(strip: 7, delta: -3), "v-pot 8 three ticks left")
check(Mackie.parse(status: 0xB0, 40, 1) == nil, "other CCs ignored")

// Outgoing
check(Mackie.fader(strip: 0, 1) == [0xE0, 0x7F, 0x7F], "move fader 1 to the top")
check(Mackie.fader(strip: 8, 0) == [0xE8, 0, 0], "master to the bottom")
check(Mackie.fader(strip: 2, 2) == [0xE2, 0x7F, 0x7F], "clamped")
check(Mackie.led(.mute(1), .on) == [0x90, 17, 127] && Mackie.led(.select(0), .blink) == [0x90, 24, 1]
      && Mackie.led(.solo(7), .off) == [0x90, 15, 0], "button LEDs")
check(Mackie.ring(strip: 0, pan: 0) == [0xB0, 0x30, 0x16], "pan centre: one LED in the middle (mode 1, position 6)")
check(Mackie.ring(strip: 1, pan: -1) == [0xB0, 0x31, 0x11] && Mackie.ring(strip: 1, pan: 1) == [0xB0, 0x31, 0x1B], "pan ends")
check(Mackie.meter(strip: 3, level: 12) == [0xD0, 0x3C] && Mackie.meter(strip: 0, level: 0) == [0xD0, 0x00], "meters (channel pressure)")
check(Mackie.meterLevel(peak: 1) == 12 && Mackie.meterLevel(peak: 0) == 0 && Mackie.meterLevel(peak: 0.001) == 0, "meter level from the peak (\(Mackie.meterLevel(peak: 1)))")
let lcd = Mackie.lcd(strip: 1, row: 0, "Pastor microphone")
check(lcd.prefix(7) == [0xF0, 0, 0, 0x66, 0x14, 0x12, 7] && lcd.last == 0xF7 && lcd.count == 7 + 7 + 1, "top row, strip 2, 7 characters (\(lcd))")
check(String(decoding: lcd[7..<14], as: UTF8.self) == "Pastor ", "cut to 7 characters, the last one a space between strips")
let low = Mackie.lcd(strip: 0, row: 1, "Één")
check(low[6] == 56 && String(decoding: low[7..<14], as: UTF8.self) == "Een    ", "bottom row, accents become plain letters (\(String(decoding: low[7..<14], as: UTF8.self)))")
check(Mackie.colors([.red, .green, .white, .off, .off, .off, .off, .off]) == [0xF0, 0, 0, 0x66, 0x14, 0x72, 1, 2, 7, 0, 0, 0, 0, 0, 0xF7], "scribble strip colours")

// SysEx in UMP (MIDI 2.0 packets, 6 bytes each): complete / start / continue / end
check(Mackie.umpSysEx([0xF0, 1, 2, 3, 0xF7]) == [0x3003_0102, 0x0300_0000], "one packet")
let u = Mackie.umpSysEx([0xF0] + Array(1...13) + [0xF7])
check(u == [0x3016_0102, 0x0304_0506, 0x3026_0708, 0x090A_0B0C, 0x3031_0D00, 0], "start, continue, end (\(u.map { String($0, radix: 16) }))")

// Banks: 8 strips over the mixer's channels
check(Mackie.bank(0, by: 8, channels: 20) == 8 && Mackie.bank(8, by: 8, channels: 20) == 12, "bank right stops when the last channel is on strip 8")
check(Mackie.bank(8, by: -8, channels: 20) == 0 && Mackie.bank(0, by: -1, channels: 20) == 0, "bank left stops at 0")
check(Mackie.bank(3, by: 1, channels: 20) == 4 && Mackie.bank(12, by: 1, channels: 20) == 12, "channel steps (last start 12)")
check(Mackie.bank(5, by: 0, channels: 4) == 0, "fewer than 8 channels: always 0")

// 2.8.3: only MIDI channel 1 is Mackie for buttons / V-Pots (another controller's notes on other channels are left alone)
check(Mackie.parse(status: 0x91, 16, 127) == nil, "note on channel 2 is not a Mackie button")
check(Mackie.parse(status: 0xB1, 16, 1) == nil, "CC on channel 2 is not a V-Pot")
check(Mackie.parse(status: 0x80, 16, 0) == .button(.mute(0), down: false), "note off on channel 1 still a release")
check(Mackie.Button.allLEDs.count == 32 && Set(Mackie.Button.allLEDs.map(\.note)).count == 32, "32 strip LEDs, all different")
check(Mackie.ringOff(strip: 7) == [0xB0, 0x37, 0], "ring off")

print(failures == 0 ? "mackie: all checks passed" : "mackie: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
