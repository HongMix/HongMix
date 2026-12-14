import Foundation

/// Mackie Control Universal protocol (Behringer X-Touch in "MC" mode): pure message parsing and
/// building, no CoreMIDI. Source: Mackie Control Universal protocol as documented by Logic Pro's
/// control surface guide and the Behringer X-Touch manual (MC mode, scribble strip colour SysEx 0x72).
enum Mackie {
    enum Button: Equatable {
        case rec(Int), solo(Int), mute(Int), select(Int), vpotPush(Int)
        case bankLeft, bankRight, channelLeft, channelRight
        /// 2.9.6: F1 = ME 1 / ME 2 layer (only with ME 2 on)
        case f1

        /// Every strip button with an LED (turned off together when the surface is let go).
        static var allLEDs: [Button] { (0..<8).flatMap { [Button.rec($0), .solo($0), .mute($0), .select($0)] } }

        var note: UInt8 {
            switch self {
            case .rec(let s): return UInt8(s)
            case .solo(let s): return UInt8(8 + s)
            case .mute(let s): return UInt8(16 + s)
            case .select(let s): return UInt8(24 + s)
            case .vpotPush(let s): return UInt8(32 + s)
            case .bankLeft: return 46
            case .bankRight: return 47
            case .channelLeft: return 48
            case .channelRight: return 49
            case .f1: return 54
            }
        }
        init?(note n: Int) {
            switch n {
            case 0...7: self = .rec(n)
            case 8...15: self = .solo(n - 8)
            case 16...23: self = .mute(n - 16)
            case 24...31: self = .select(n - 24)
            case 32...39: self = .vpotPush(n - 32)
            case 46: self = .bankLeft
            case 47: self = .bankRight
            case 48: self = .channelLeft
            case 49: self = .channelRight
            case 54: self = .f1
            default: return nil
            }
        }
    }

    enum Event: Equatable {
        case fader(strip: Int, value: Double)    // strip 8 = master; 0…1
        case touch(strip: Int, on: Bool)
        case button(Button, down: Bool)
        case vpot(strip: Int, delta: Int)
    }

    enum LED { case off, on, blink }
    /// X-Touch scribble strip colours (SysEx 0x72).
    enum Color: UInt8 { case off = 0, red, green, yellow, blue, magenta, cyan, white }

    static func parse(status: UInt8, _ d1: UInt8, _ d2: UInt8) -> Event? {
        let ch = Int(status & 0x0F), a = Int(d1 & 0x7F), b = Int(d2 & 0x7F)
        switch status & 0xF0 {
        case 0xE0 where ch <= 8:
            return .fader(strip: ch, value: Double(a | (b << 7)) / 16383)
        case 0x90 where ch == 0, 0x80 where ch == 0:      // Mackie Control: buttons and V-Pots on MIDI channel 1 only
            let down = status & 0xF0 == 0x90 && b > 0
            if (104...112).contains(a) { return .touch(strip: a - 104, on: down) }
            return Button(note: a).map { .button($0, down: down) }
        case 0xB0 where ch == 0 && (16...23).contains(a):
            let n = b & 0x3F
            return n == 0 ? nil : .vpot(strip: a - 16, delta: b & 0x40 != 0 ? -n : n)
        default:
            return nil
        }
    }

    static func fader(strip: Int, _ v: Double) -> [UInt8] {
        let n = Int((min(1, max(0, v)) * 16383).rounded())
        return [0xE0 | UInt8(strip & 0x0F), UInt8(n & 0x7F), UInt8(n >> 7)]
    }

    static func led(_ b: Button, _ s: LED) -> [UInt8] {
        [0x90, b.note, s == .on ? 127 : (s == .blink ? 1 : 0)]
    }

    /// V-Pot LED ring in boost/cut mode (one LED from the centre): pan −1…1.
    static func ring(strip: Int, pan: Double) -> [UInt8] {
        let pos = 1 + Int(((min(1, max(-1, pan)) + 1) * 5).rounded())
        return [0xB0, UInt8(0x30 + strip), UInt8(0x10 | pos)]
    }

    /// V-Pot LED ring dark.
    static func ringOff(strip: Int) -> [UInt8] { [0xB0, UInt8(0x30 + strip), 0] }

    /// Channel meter, level 0…12 (the surface lets it fall by itself).
    static func meter(strip: Int, level: Int) -> [UInt8] { [0xD0, UInt8(strip << 4 | min(12, max(0, level)))] }

    /// −60 dBFS…0 dBFS peak → 0…12 meter segments.
    static func meterLevel(peak: Float) -> Int {
        guard peak > 0 else { return 0 }
        let db = 20 * log10(Double(peak))
        return min(12, max(0, Int(((db + 60) / 5).rounded(.down))))
    }

    /// One strip's 7 characters in the top (row 0) or bottom (row 1) display: 6 letters and a space.
    static func lcd(strip: Int, row: Int, _ text: String) -> [UInt8] {
        let plain = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        var chars = plain.unicodeScalars.prefix(6).map { $0.isASCII && $0.value >= 32 ? UInt8($0.value) : UInt8(ascii: "?") }
        chars += [UInt8](repeating: 32, count: 7 - chars.count)
        return [0xF0, 0, 0, 0x66, 0x14, 0x12, UInt8(row * 56 + strip * 7)] + chars + [0xF7]
    }

    static func colors(_ c: [Color]) -> [UInt8] {
        [0xF0, 0, 0, 0x66, 0x14, 0x72] + (0..<8).map { $0 < c.count ? c[$0].rawValue : 0 } + [0xF7]
    }

    /// A SysEx message (with F0…F7) as Universal MIDI Packet words (type 3, 6 data bytes per packet).
    static func umpSysEx(_ msg: [UInt8]) -> [UInt32] {
        let data = Array(msg.dropFirst().dropLast())
        var words: [UInt32] = []
        var i = 0
        repeat {
            let part = Array(data[i..<min(data.count, i + 6)])
            let first = i == 0, last = i + 6 >= data.count
            let st: UInt32 = first && last ? 0 : (first ? 1 : (last ? 3 : 2))
            var b = part + [UInt8](repeating: 0, count: 6 - part.count)
            b = b.map { $0 & 0x7F }
            words.append(0x3000_0000 | st << 20 | UInt32(part.count) << 16 | UInt32(b[0]) << 8 | UInt32(b[1]))
            words.append(UInt32(b[2]) << 24 | UInt32(b[3]) << 16 | UInt32(b[4]) << 8 | UInt32(b[5]))
            i += 6
        } while i < data.count
        return words
    }

    /// First channel on strip 1 after moving by `by` (bank ±8, channel ±1); the last channel stops on strip 8.
    static func bank(_ start: Int, by: Int, channels: Int) -> Int {
        min(max(0, channels - 8), max(0, start + by))
    }
}
