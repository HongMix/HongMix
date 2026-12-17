// 3.0.2 (#143): CEA-608 encoder — character sets, parity, roll-up 2 structure, wrapping, timing.
import Foundation
var fails = 0
func check(_ c: Bool, _ m: String) { if !c { fails += 1; print("FAIL:", m) } }
func odd(_ b: UInt8) -> Bool { b.nonzeroBitCount % 2 == 1 }

// parity: every byte has odd parity
for line in ["Hello, world!", "¿Qué tal? Ça va — Übermäßig *wow*", "Ñandú ½ ♪ «salut»"] {
    for p in CEA608.encodeLine(line, start: true) { check(odd(UInt8(p >> 8)) && odd(UInt8(p & 0xFF)), "parity \(line)") }
}
// languages
check(CEA608.supports(language: "en-US") && CEA608.supports(language: "es") && CEA608.supports(language: "pt_BR"), "latin langs")
check(!CEA608.supports(language: "ko-KR") && !CEA608.supports(language: "ja") && !CEA608.supports(language: "zh-Hans") && !CEA608.supports(language: "ru"), "non-latin langs")
// wrap
let w = CEA608.wrap("WELCOME BACK TO THE SECOND HALF OF TONIGHT'S CONCERT.")
check(w == ["WELCOME BACK TO THE SECOND HALF", "OF TONIGHT'S CONCERT."], "wrap \(w)")
check(w.allSatisfy { $0.count <= 32 }, "wrap width")
check(CEA608.wrap(String(repeating: "x", count: 70)).map(\.count) == [32, 32, 6], "hard split")
// clean
check(CEA608.clean("안녕 Hello 😀  there…") == "Hello there...", "clean: \(CEA608.clean("안녕 Hello 😀  there…"))")
check(CEA608.clean("Łódź") == "Lódz", "clean fold: \(CEA608.clean("Łódź"))")
// structure: RU2 x2, CR x2, PAC x2, then "HI" as one pair
let p = CEA608.encodeLine("HI", start: true)
let ru = CEA608.pair(0x14, 0x25), cr = CEA608.pair(0x14, 0x2D), pac = CEA608.pair(0x14, 0x60)
check(p == [ru, ru, cr, cr, pac, pac, CEA608.pair(0x48, 0x49)], "structure \(p.map { String($0, radix: 16) })")
check(CEA608.encodeLine("A", start: false) == [cr, cr, pac, pac, CEA608.pair(0x41, 0x00)], "odd char padded")
// basic exception and extended with fallback
check(CEA608.code("é") == .basic(0x5C), "é basic")
check(CEA608.code("*") == .extended(0x12, 0x28, fallback: 0x20), "* extended")
check(CEA608.code("Ü") == .extended(0x12, 0x24, fallback: 0x55), "Ü fallback U")
check(CEA608.code("ä") == .extended(0x13, 0x31, fallback: 0x61), "ä fallback a")
check(CEA608.code("가") == nil, "hangul nil")
check(CEA608.encodeLine("", start: true).isEmpty && CEA608.encodeLine("한국어", start: true).isEmpty, "empty")
// clear
check(CEA608.clearPairs() == [CEA608.pair(0x14, 0x2C), CEA608.pair(0x14, 0x2C)], "EDM")
// timing: a 32-character row is about 0.6 s of 608 data; the 6-second backlog is ~180 pairs
let row = CEA608.encodeLine(String(repeating: "A", count: 32), start: true)
check(row.count == 2 + 4 + 16, "row pairs \(row.count)")
check(abs(CEA608.seconds(pairs: row.count) - 0.734) < 0.01, "row seconds \(CEA608.seconds(pairs: row.count))")
check(abs(CEA608.seconds(pairs: 180) - 6.006) < 0.01, "backlog seconds")
// every line restates roll-up 2 (a viewer who tunes in mid-show still gets the mode)
check(CEA608.encodeLine("X", start: true).prefix(2) == [ru, ru], "RU2 first")
print(fails == 0 ? "cea608: OK" : "cea608: \(fails) failed")
exit(fails == 0 ? 0 : 1)
