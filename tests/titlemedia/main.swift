import Foundation
import CoreGraphics
import ImageIO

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


print("Lottie renderer")
do {
    let comp = try LottieComposition(data: Data(LottieDummy.json.utf8), baseURL: nil)
    try Data(LottieDummy.json.utf8).write(to: out.appendingPathComponent("dummy-lottie.json"))
    check(comp.width == 1920 && comp.frameRate == 60 && comp.outPoint == 150, "header")
    check(comp.textLayers.map(\.name) == ["NAME", "PLACE"], "text layers listed")
    check(comp.markers.map(\.name) == ["in", "out"] && comp.markers[0].frame == 28, "markers")
    check(comp.warnings.isEmpty, "no warnings for supported subset → \(comp.warnings)")
    let W = 1920, H = 1080
    func render(_ frame: Double, _ texts: [String: String] = [:]) -> CGContext {
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
        LottieRenderer.draw(comp, frame: frame, in: ctx, rect: CGRect(x: 0, y: 0, width: W, height: H),
                            options: LottieDrawOptions(texts: texts))
        return ctx
    }
    func px(_ c: CGContext, _ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
        let p = c.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
        let o = (y * W + x) * 4          // top-left origin (row 0 = top since the context data is top-down)
        return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2]), Int(p[o + 3]))
    }
    func save(_ c: CGContext, _ n: String) {
        let img = c.makeImage()!
        let d = CGImageDestinationCreateWithURL(out.appendingPathComponent(n) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }
    let f0 = render(0), f60 = render(60), f60b = render(60, ["NAME": "LEE YOUNGHEE"])
    save(f60, "lottie-f60.png"); save(f60b, "lottie-f60-replaced.png"); save(render(14), "lottie-f14.png")
    check(px(f0, 900, 880).3 == 0, "frame 0: bar hidden by matte (slid out)")
    let bar = px(f60, 900, 880)
    check(bar.3 > 200 && bar.2 > bar.0, "frame 60: blue gradient bar visible → \(bar)")
    check(px(f60, 1050, 880).3 == 0, "matte clips outside the reveal box")
    let line = px(f60, 600, 930)
    check(line.0 > 200 && line.1 > 150 && line.2 < 100, "precomp trimmed stroke drawn → \(line)")
    check(px(render(2), 1000, 930).3 == 0 || px(render(2), 1000, 930).2 > 100, "trim: line not yet at the end at frame 2")
    // text present (white pixels in the name area), replaced text differs
    func whiteCount(_ c: CGContext) -> Int { var n = 0; for y in 820...870 { for x in 190...900 where px(c, x, y).0 > 240 && px(c, x, y).2 > 240 { n += 1 } }; return n }
    let a = whiteCount(f60), b = whiteCount(f60b)
    check(a > 500, "text drawn (\(a) px)")
    check(b > 500 && b != a, "text replaced live (\(b) px)")
    check(whiteCount(render(0)) == 0, "text opacity keyframe: hidden at frame 0")
    // performance: full 1080p frames
    let t0 = CFAbsoluteTimeGetCurrent()
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
    for f in 0..<150 {
        ctx.clear(CGRect(x: 0, y: -H, width: W, height: 2 * H))
        LottieRenderer.draw(comp, frame: Double(f), in: ctx, rect: CGRect(x: 0, y: 0, width: W, height: H))
    }
    let ms = (CFAbsoluteTimeGetCurrent() - t0) / 150 * 1000
    print(String(format: "  info 1080p frame avg %.2f ms (150 frames, track matte on)", ms))
    check(ms < 12, "fast enough for 60 fps on the title thread")
    // broken / foreign JSON
    check((try? LottieComposition(data: Data("{\"a\":1}".utf8), baseURL: nil)) == nil, "non-Lottie JSON rejected")
    var junk = Array(LottieDummy.json.utf8); for i in stride(from: 50, to: junk.count, by: 41) { junk[i] = 0x7B }
    _ = try? LottieComposition(data: Data(junk), baseURL: nil)
    check(true, "corrupted JSON does not crash")
} catch { failures += 1; print("  FAIL Lottie threw \(error)") }

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
