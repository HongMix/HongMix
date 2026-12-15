import Foundation
import CoreGraphics

var failures = 0
func check(_ ok: Bool, _ what: String) { if ok { print("  ok  \(what)") } else { failures += 1; print("  FAIL \(what)") } }
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "titlemedia")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

print("PSD reader")
do {
    let red: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8) = { _, _ in (220, 30, 40, 255) }
    let layers = [
        TestPSDLayer(name: "배경", left: 0, top: 0, width: 192, height: 108, rgba: { x, _ in (UInt8(x), 20, 60, 255) }, rle: false),
        TestPSDLayer(name: "</Group>", left: 0, top: 0, width: 0, height: 0, rgba: red, section: 3),
        TestPSDLayer(name: "빨간 띠", left: 10, top: 70, width: 120, height: 20, rgba: { x, _ in (220, 30, 40, x < 60 ? 255 : 128) }, opacity: 204, effects: true),
        TestPSDLayer(name: "로고 묶음", left: 0, top: 0, width: 0, height: 0, rgba: red, hidden: true, section: 1),
        TestPSDLayer(name: "숨김", left: 5, top: 5, width: 10, height: 10, rgba: red, hidden: true),
        TestPSDLayer(name: "이름", left: 14, top: 72, width: 60, height: 14, rgba: { _, _ in (255, 255, 255, 255) },
                     text: ("홍길동\r", "Pretendard-ExtraBold", 24, (1, 0.5, 0), 2)),
    ]
    let data = PSDWriter.write(width: 192, height: 108, layers: layers)
    try data.write(to: out.appendingPathComponent("dummy.psd"))
    let doc = try PSDReader.read(data: data)
    check(doc.width == 192 && doc.height == 108, "size 192×108")
    check(doc.layers.count == 4, "4 content layers (group markers dropped) → \(doc.layers.count)")
    check(doc.layers.first?.name == "배경", "bottom layer first, unicode name")
    check(doc.layers.first?.image?.width == 192, "raw channel decoded")
    let band = doc.layers.first { $0.name == "빨간 띠" }
    check(band?.image != nil && band?.rect == CGRect(x: 10, y: 70, width: 120, height: 20), "RLE layer + bounds")
    check(abs((band?.opacity ?? 0) - 0.8) < 0.01, "opacity 80%")
    check(band?.groupPath == ["로고 묶음"] && band?.groupHidden == true, "group path + hidden group")
    check(band?.hasEffects == true, "effects flagged")
    check(doc.layers.first { $0.name == "숨김" }?.hidden == true, "hidden layer")
    let t = doc.layers.last?.text
    check(t?.text == "홍길동", "type layer text → \(t?.text ?? "nil")")
    check(t?.fontName == "Pretendard-ExtraBold", "font name → \(t?.fontName ?? "nil")")
    check(t?.fontSize == 24, "font size")
    check(t?.align == "center", "justification")
    check(t.map { $0.color.g == 0.5 && $0.color.r == 1 } == true, "fill colour")
    // malformed input must throw, never crash
    for cut in [10, 40, 200, data.count / 2, data.count - 30] {
        _ = try? PSDReader.read(data: data.prefix(cut))
    }
    check(true, "truncated files do not crash")
    var junk = data; for i in stride(from: 60, to: junk.count, by: 37) { junk[i] ^= 0x5A }
    _ = try? PSDReader.read(data: junk)
    check(true, "corrupted file does not crash")
} catch { failures += 1; print("  FAIL PSD threw \(error)") }

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
