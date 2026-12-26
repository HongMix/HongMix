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
        var opts = LottieDrawOptions()      // memberwise init is private since 3.0.1 (fileprivate budget)
        opts.texts = texts
        LottieRenderer.draw(comp, frame: frame, in: ctx, rect: CGRect(x: 0, y: 0, width: W, height: H), options: opts)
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


func renderDoc(_ doc: TitleDocument, _ clock: TitleClock, media: TitleMediaCache) -> CGContext {
    let W = 960, H = 540
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    TitleRenderer.draw(doc, in: ctx, width: CGFloat(W), height: CGFloat(H), anim: 1, countdown: "05:00", tickerTime: 0,
                       images: TitleImageCache(), time: clock, media: media)
    return ctx
}
func pixel(_ c: CGContext, _ fx: Double, _ fy: Double) -> (Int, Int, Int, Int) {      // fractions, top-left origin
    let W = c.width, H = c.height
    let p = c.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
    let o = (min(H - 1, Int(fy * Double(H))) * W + min(W - 1, Int(fx * Double(W)))) * 4
    return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2]), Int(p[o + 3]))
}
func savePNG(_ c: CGContext, _ n: String) { MediaDummies.writePNG(c.makeImage()!, out.appendingPathComponent(n)) }
func inkCount(_ c: CGContext, _ r: (Double, Double, Double, Double), white: Bool = true) -> Int {
    var n = 0
    for y in stride(from: r.1, to: r.1 + r.3, by: 0.004) { for x in stride(from: r.0, to: r.0 + r.2, by: 0.004) {
        let p = pixel(c, x, y); if white ? (p.0 > 230 && p.1 > 230 && p.2 > 230) : p.3 > 0 { n += 1 } } }
    return n
}

print("Timeline")
do {
    var doc = TitleDocument(template: .blank)
    var f = TitleField(id: "A.Text", text: "A", x: 0.1, y: 0.1, w: 0.3, h: 0.1)
    f.inDelay = 0.5; f.inDuration = 0.4; f.animIn = "slideLeft"; f.outDuration = 0.2
    doc.fields = [f]
    check(TitleTimeline.isTimed(doc), "own timing switches the timed path on")
    check(!TitleTimeline.isTimed(TitleDocument(template: .lowerThird)), "built-in templates stay on the old path")
    check(TitleTimeline.presence(f, doc, TitleClock(t: 0.2, outT: nil, rest: false)).amount == 0, "before delay: hidden")
    check(abs(TitleTimeline.presence(f, doc, TitleClock(t: 0.7, outT: nil, rest: false)).amount - 0.5) < 0.001, "half way in")
    check(TitleTimeline.presence(f, doc, TitleClock(t: 3, outT: 0.1, rest: false)).amount == 0.5, "half way out")
    check(TitleTimeline.presence(f, doc, .resting).amount == 1, "resting = fully shown")
    var v = TitleField(id: "V", kind: .video, x: 0, y: 0, w: 1, h: 1)
    v.mediaInEnd = 0.5; v.mediaOutStart = 1.5
    check(TitleTimeline.mediaTime(v, TitleClock(t: 0.25, outT: nil, rest: false), duration: 2) == 0.25, "media plays the In")
    check(TitleTimeline.mediaTime(v, TitleClock(t: 9, outT: nil, rest: false), duration: 2) == 0.5, "media holds at the In end")
    check(TitleTimeline.mediaTime(v, TitleClock(t: 9, outT: 0.2, rest: false), duration: 2) == 1.7, "Out plays from the Out point")
    check(TitleTimeline.mediaTime(v, TitleClock(t: 9, outT: 0.6, rest: false), duration: 2) == nil, "gone after the media ends")
    check(TitleTimeline.mediaTime(v, .resting, duration: 2) == 0.5, "editor shows the held frame")
    v.mediaInEnd = 0; v.mediaOutStart = 0; v.mediaLoop = true
    check(abs((TitleTimeline.mediaTime(v, TitleClock(t: 4.5, outT: nil, rest: false), duration: 2) ?? 0) - 0.5) < 1e-9, "loop")
    // old documents decode with the new keys at their defaults
    let old = try JSONEncoder().encode(TitleDocument(template: .lowerThird))
    var json = try JSONSerialization.jsonObject(with: old) as! [String: Any]
    var fs = json["fields"] as! [[String: Any]]
    for i in fs.indices { for k in ["mediaLoop", "animIn", "inDelay", "locked", "lottieField"] { fs[i].removeValue(forKey: k) } }
    json["fields"] = fs
    let back = try JSONDecoder().decode(TitleDocument.self, from: JSONSerialization.data(withJSONObject: json))
    check(back == TitleDocument(template: .lowerThird), "pre-3.0.1 title files load unchanged")
} catch { failures += 1; print("  FAIL timeline threw \(error)") }

print("Import: PNG")
do {
    let full = out.appendingPathComponent("dummy-full.png"), logo = out.appendingPathComponent("dummy-logo.png")
    MediaDummies.writePNGArt(full, w: 1920, h: 1080); MediaDummies.writePNGArt(logo, w: 300, h: 200)
    let a = try TitleMediaImport.fields(for: full), b = try TitleMediaImport.fields(for: logo, ids: Set(a.fields.map(\.id)))
    check(a.fields.count == 1 && a.fields[0].w == 1 && a.fields[0].h == 1, "16:9 art → full-frame background")
    check(b.fields[0].kind == .image && abs(b.fields[0].w - 300.0 / 1920) < 0.001, "logo → native size, centred")
    check(a.fields[0].id != b.fields[0].id, "unique field ids")
    check(b.notes.contains { $0.text.contains("알파") }, "alpha noted")
} catch { failures += 1; print("  FAIL png threw \(error)") }

print("Import: PSD")
do {
    let layers = [
        TestPSDLayer(name: "bar", left: 100, top: 800, width: 900, height: 160, rgba: { _, _ in (194, 31, 47, 255) }),
        TestPSDLayer(name: "Name", left: 130, top: 815, width: 400, height: 70, rgba: { _, _ in (255, 255, 255, 255) },
                     text: ("HONG GILDONG", "Helvetica-Bold", 64, (1, 1, 1), 0)),
        TestPSDLayer(name: "Role", left: 130, top: 900, width: 400, height: 40, rgba: { _, _ in (220, 220, 220, 255) },
                     text: ("Anchor", "NoSuchFont-Regular", 34, (0.9, 0.9, 0.9), 0), effects: true),
    ]
    let url = out.appendingPathComponent("dummy-lower.psd")
    try PSDWriter.write(width: 1920, height: 1080, layers: layers).write(to: url)
    let r = try TitleMediaImport.fields(for: url)
    check(r.fields.map(\.kind) == [.image, .text, .text], "bar → image, two type layers → text fields")
    check(r.fields[1].text == "HONG GILDONG" && r.fields[1].fontName == "Helvetica" && r.fields[1].bold, "text, font family, bold")
    check(abs(r.fields[1].fontSize - 64.0 / 1080) < 0.001, "font size kept")
    check(abs(r.fields[0].x - 100.0 / 1920) < 0.001 && abs(r.fields[0].y - 800.0 / 1080) < 0.001, "positions kept")
    check(r.fields[2].originalFont == "NoSuchFont-Regular" && r.notes.contains { $0.level == .changed && $0.text.contains("NoSuchFont") }, "missing font reported")
    check(r.notes.contains { $0.text.contains("효과") }, "effects reported")
    var doc = TitleDocument(template: .blank); doc.fields = r.fields
    let c = renderDoc(doc, .resting, media: TitleMediaCache())
    savePNG(c, "import-psd.png")
    check(pixel(c, 0.4, 0.85).0 > 150, "bar drawn")
    check(inkCount(c, (0.07, 0.76, 0.2, 0.06)) > 30, "editable name text drawn")
} catch { failures += 1; print("  FAIL psd threw \(error)") }

print("Import: AI / PDF")
do {
    let url = out.appendingPathComponent("dummy-event.pdf")
    MediaDummies.writePDF(url)
    let ai = out.appendingPathComponent("dummy-event.ai")
    try? FileManager.default.removeItem(at: ai); try FileManager.default.copyItem(at: url, to: ai)
    let r = try TitleMediaImport.fields(for: ai, extractPDFText: true)
    check(r.fields.first?.kind == .image && r.fields[0].imagePath.hasSuffix(".pdf")
          && FileManager.default.fileExists(atPath: r.fields[0].imagePath), "artboard → vector file (pdf)")
    let vc = TitleImageCache()
    let big = vc.vector(r.fields[0].imagePath, pixelWidth: 3000, pixelHeight: 1688)
    check(big?.width == 3000, "vector rasterised at the drawn size (3000 px wide)")
    let again = vc.vector(r.fields[0].imagePath, pixelWidth: 2990, pixelHeight: 1682)
    check(again === big, "near size → cached image reused (no re-raster)")
    var vd = TitleDocument(template: .blank); vd.fields = [r.fields[0]]
    let vpx = pixel(renderDoc(vd, .resting, media: TitleMediaCache()), 0.55, 0.86)
    check(vpx.2 > 80 && vpx.0 < 40, "vector art drawn (blue box) \(vpx)")
    let texts = r.fields.filter { $0.kind == .text }.map(\.text)
    check(texts.contains("EVENT 2026") && texts.contains("DAY 1"), "text lines → text fields \(texts)")
    let t = r.fields.first { $0.text == "EVENT 2026" }
    check(t.map { abs($0.x - 110.0 / 1280) < 0.02 && $0.y > 0.6 && $0.y < 0.75 } == true, "text placed where it was \(t.map { "\($0.x),\($0.y)" } ?? "")")
    check((try? TitleMediaImport.fields(for: out.appendingPathComponent("dummy-lottie.json"))) != nil, "json routed to Lottie")
} catch { failures += 1; print("  FAIL pdf threw \(error)") }

print("Import: Lottie")
do {
    let url = out.appendingPathComponent("dummy-lottie.json")
    let r = try TitleMediaImport.fields(for: url)
    check(r.fields.first?.kind == .lottie && r.fields.count == 3, "animation + 2 text fields")
    check(abs((r.fields.first?.mediaInEnd ?? 0) - 28.0 / 60) < 0.001 && abs((r.fields.first?.mediaOutStart ?? 0) - 110.0 / 60) < 0.001, "TAKE/OUT from markers")
    check(r.fields[1].lottieLayer == "NAME" && r.fields[1].lottieField == r.fields[0].id, "text field linked to its layer")
    var doc = TitleDocument(template: .blank); doc.fields = r.fields
    let media = TitleMediaCache()
    let held = renderDoc(doc, TitleClock(t: 5, outT: nil, rest: false), media: media)
    doc.fields[1].text = "LEE YOUNGHEE"
    let changed = renderDoc(doc, TitleClock(t: 5, outT: nil, rest: false), media: media)
    savePNG(held, "import-lottie-held.png"); savePNG(changed, "import-lottie-changed.png")
    let a = inkCount(held, (0.09, 0.76, 0.4, 0.06)), b = inkCount(changed, (0.09, 0.76, 0.4, 0.06))
    check(a > 20 && b > 20 && a != b, "edited text drawn inside the animation (\(a) → \(b))")
    doc.fields[1].visible = false
    check(inkCount(renderDoc(doc, TitleClock(t: 5, outT: nil, rest: false), media: media), (0.09, 0.76, 0.4, 0.06)) < a / 4, "hiding the text field hides the layer text")
    check(inkCount(renderDoc(doc, TitleClock(t: 5, outT: 2, rest: false), media: media), (0.05, 0.7, 0.5, 0.2), white: false) == 0, "after Out: gone")
} catch { failures += 1; print("  FAIL lottie threw \(error)") }

print("Import: alpha MOV (ProRes 4444) + PNG sequence")
do {
    let mov = out.appendingPathComponent("dummy-lowerthird-alpha.mov")
    try MediaDummies.writeAlphaMovie(mov)
    let t0 = CFAbsoluteTimeGetCurrent()
    let r = try TitleMediaImport.fields(for: mov, newTitle: true)
    print(String(format: "  info import scan %.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000))
    let v = r.fields[0]
    check(v.kind == .video && r.fields.count == 3, "video layer + name/role text fields")
    check(abs(v.mediaInEnd - 0.5) < 0.12, "In end found from alpha (\(v.mediaInEnd))")
    check(abs(v.mediaOutStart - 1.5) < 0.15, "Out start found from alpha (\(v.mediaOutStart))")
    let name = r.fields[1]
    check(name.x > 0.05 && name.x < 0.12 && name.y > 0.72 && name.y < 0.8, "name placed on the bar (\(name.x), \(name.y))")
    var doc = TitleDocument(template: .blank); doc.fields = r.fields
    doc.fields[1].text = "HONG"
    let media = TitleMediaCache()
    let mid = renderDoc(doc, TitleClock(t: 1.0, outT: nil, rest: false), media: media)
    savePNG(mid, "import-mov-held.png")
    check(pixel(mid, 0.3, 0.83).0 > 150 && pixel(mid, 0.3, 0.83).3 > 200, "movie frame drawn with alpha")
    check(pixel(mid, 0.8, 0.3).3 == 0, "transparent outside the graphic")
    check(inkCount(mid, (name.x, name.y, name.w, name.h)) > 20, "name text on top")
    let early = renderDoc(doc, TitleClock(t: 0.05, outT: nil, rest: false), media: media)
    check(inkCount(early, (name.x, name.y, name.w, name.h)) == 0, "text waits for the graphic")
    let leaving = renderDoc(doc, TitleClock(t: 3, outT: 0.3, rest: false), media: media)
    savePNG(leaving, "import-mov-out.png")
    check(inkCount(leaving, (name.x, name.y, name.w, name.h)) == 0, "text gone during Out")
    check(pixel(renderDoc(doc, TitleClock(t: 3, outT: 0.8, rest: false), media: media), 0.3, 0.83).3 == 0, "gone after Out")
    // backwards seek (re-take) works
    _ = renderDoc(doc, TitleClock(t: 0.2, outT: nil, rest: false), media: media)
    check(pixel(renderDoc(doc, TitleClock(t: 1.0, outT: nil, rest: false), media: media), 0.3, 0.83).3 > 200, "re-take seeks back")
    // decode cost while playing
    let t1 = CFAbsoluteTimeGetCurrent()
    for i in 0..<60 { _ = renderDoc(doc, TitleClock(t: Double(i) / 30, outT: nil, rest: false), media: media) }
    print(String(format: "  info movie layer frame (960×540 render + decode) avg %.2f ms", (CFAbsoluteTimeGetCurrent() - t1) / 60 * 1000))
    let seq = out.appendingPathComponent("dummy-sequence")
    MediaDummies.writeSequence(seq)
    let s = try TitleMediaImport.fields(for: seq, newTitle: true)      // sequences play at 30 fps unless set
    check(s.fields[0].kind == .video && s.fields[0].mediaInEnd > 0, "PNG sequence folder → video layer with In/Out")
    var sd = TitleDocument(template: .blank); sd.fields = s.fields
    check(pixel(renderDoc(sd, TitleClock(t: 1.0, outT: nil, rest: false), media: TitleMediaCache()), 0.3, 0.83).3 > 200, "sequence frame drawn")
    check((try? TitleMediaImport.fields(for: out.appendingPathComponent("nope.mov"))) == nil, "missing movie → error, no crash")
} catch { failures += 1; print("  FAIL movie threw \(error)") }

print("Timeline: loop + when the data changes")
do {
    var f = TitleField(id: "Name", kind: .text, text: "NEW", x: 0.1, y: 0.7, w: 0.5, h: 0.1)
    f.animChange = TitleAnimation.fade.rawValue; f.inDuration = 0.4
    var doc = TitleDocument(template: .blank); doc.fields = [f]
    check(f.hasOwnTiming && TitleTimeline.isTimed(doc), "change/loop make the field timed")
    var c = TitleClock(t: 5, outT: nil, rest: false)
    check(TitleTimeline.changePasses(f, doc, c).count == 1 && TitleTimeline.changePasses(f, doc, c)[0].1 == nil, "no change → one normal pass")
    c.changes["Name"] = TitleChange(t: 0.1, old: "OLD")
    let p1 = TitleTimeline.changePasses(f, doc, c)
    check(p1.count == 1 && p1[0].0.text == "OLD" && abs((p1[0].1 ?? 0) - 0.5) < 0.01, "first half: old text going out")
    c.changes["Name"] = TitleChange(t: 0.3, old: "OLD")
    let p2 = TitleTimeline.changePasses(f, doc, c)
    check(p2.count == 1 && p2[0].0.text == "NEW" && abs((p2[0].1 ?? 0) - 0.5) < 0.01, "second half: new text coming in")
    check(TitleTimeline.isMoving(doc, c, durations: { _ in 0 }), "running change keeps the title redrawing")
    c.changes["Name"] = TitleChange(t: 0.5, old: "OLD")
    check(!TitleTimeline.isMoving(doc, c, durations: { _ in 0 }), "finished change → still again")
    f.animChange = "cross"; doc.fields = [f]
    c.changes["Name"] = TitleChange(t: 0.2, old: "OLD")
    check(TitleTimeline.changePasses(f, doc, c).count == 2, "crossfade draws both texts")
    var g = f; g.animChange = ""; g.animLoop = "pulse"; doc.fields = [g]
    check(TitleTimeline.isMoving(doc, TitleClock(t: 9, outT: nil, rest: false), durations: { _ in 0 }), "loop keeps moving while in")
    check(!TitleTimeline.isMoving(doc, TitleClock(t: 9, outT: 5, rest: false), durations: { _ in 0 }), "loop stops after Out")
    let m = TitleMediaCache()
    let a = renderDoc(doc, TitleClock(t: 0.4, outT: nil, rest: false), media: m), b = renderDoc(doc, TitleClock(t: 0.8, outT: nil, rest: false), media: m)
    check(inkCount(a, (0.1, 0.7, 0.5, 0.1)) != inkCount(b, (0.1, 0.7, 0.5, 0.1)), "pulse changes the drawing over time")
} 

print("Text glow")
do {
    var f = TitleField(id: "G", kind: .text, text: "GLOW", x: 0.3, y: 0.4, w: 0.4, h: 0.15)
    f.fontSize = 0.1
    var d = TitleDocument(template: .blank); d.fields = [f]
    let plain = renderDoc(d, .resting, media: TitleMediaCache())
    let p0 = pixel(plain, 0.295, 0.475)
    d.fields[0].glowColor = "#00FF00"; d.fields[0].glowSize = 0.4
    let glow = renderDoc(d, .resting, media: TitleMediaCache())
    let p1 = pixel(glow, 0.295, 0.475)
    check(p1.1 > p0.1 + 20, "glow lights the area around the letters \(p0) → \(p1)")
}

print("Import: .htitle (H Title Exporter package)")
do {
    let pkg = out.appendingPathComponent("lower.htitle")
    try? FileManager.default.removeItem(at: pkg)
    try FileManager.default.createDirectory(at: pkg.appendingPathComponent("files"), withIntermediateDirectories: true)
    MediaDummies.writeSequence(pkg.appendingPathComponent("graphics"))
    let logo = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    logo.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); logo.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    MediaDummies.writePNG(logo.makeImage()!, pkg.appendingPathComponent("files/logo.png"))
    let json = """
    {"format":"htitle","version":1,"name":"Lower","width":1920,"height":1080,"fps":30,"duration":2,
     "markers":{"in":0.5,"out":1.5},"background":{"file":"graphics"},
     "layers":[
      {"name":"Logo","type":"image","file":"files/logo.png","position":[1700,200],"anchor":[32,32],"scale":[200,200]},
      {"name":"Name","type":"text","text":"HONG GILDONG","font":"Helvetica-Bold","size":64,"color":[1,1,1],"justify":"left",
       "position":[[0,-600,920],[0.5,200,920]],"opacity":[[0,0],[0.4,100]],"inPoint":0,"outPoint":2},
      {"name":"Role","type":"text","text":"Reporter","font":"Helvetica","size":36,"color":[1,1,0.6],"position":[200,980]},
      {"name":"Glow","type":"shape"}
     ],
     "warnings":["Effect 'Glow' rendered into the background"]}
    """
    try json.data(using: .utf8)!.write(to: pkg.appendingPathComponent("title.json"))
    check(TitleMediaImport.kind(of: pkg) == .htitle, ".htitle folder recognised")
    let r = try TitleMediaImport.fields(for: pkg, newTitle: true)
    let v = r.fields.first { $0.kind == .video }, a = r.fields.first { $0.kind == .lottie }
    check(v != nil && v!.mediaInEnd == 0.5 && v!.mediaOutStart == 1.5 && v!.mediaRate == 30, "background render → video layer, markers → hold/out")
    check(a != nil && a!.mediaInEnd > 0.49 && a!.mediaInEnd < 0.51, "editable layers → Lottie with TAKE marker")
    let slots = r.fields.filter { $0.isLottieText }.map(\.lottieLayer)
    check(slots.contains("Name") && slots.contains("Role"), "AE text layers → editable fields \(slots)")
    check(r.notes.contains { $0.level == .missing && $0.text.contains("Glow") }, "unknown layer reported honestly")
    var d = TitleDocument(template: .blank); d.fields = r.fields
    if let i = d.fields.firstIndex(where: { $0.lottieLayer == "Name" }) { d.fields[i].text = "LEE YOUNGHEE" }
    let m = TitleMediaCache()
    let c = renderDoc(d, TitleClock(t: 1.0, outT: nil, rest: false), media: m)
    savePNG(c, "htitle-hold.png")
    check(inkCount(c, (0.10, 0.80, 0.3, 0.07)) > 30, "replaced name drawn at its keyframed hold position")
    check(pixel(c, 0.885, 0.185).1 > 200, "image layer (logo) drawn with its transform")
    let c0 = renderDoc(d, TitleClock(t: 0.02, outT: nil, rest: false), media: m)
    check(inkCount(c0, (0.10, 0.80, 0.3, 0.07)) < 10, "name not there yet at the start of In (keyframes play)")
} catch { failures += 1; print("  FAIL htitle threw \(error)") }

print("Import: MOGRT / EPS")
do {
    let dir = out.appendingPathComponent("mogrt-src")
    try? FileManager.default.removeItem(at: dir)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let def = """
    {"capsuleID":"x","clientControls":[
      {"type":6,"uiName":{"strDB":[{"localeString":"en_US","str":"Name"}]},"value":{"strDB":[{"localeString":"en_US","str":"John Smith"}]}},
      {"type":6,"uiName":{"strDB":[{"localeString":"en_US","str":"Title"}]},"value":{"strDB":[{"localeString":"en_US","str":"Reporter"}]}},
      {"type":2,"uiName":{"strDB":[{"localeString":"en_US","str":"Bar Color"}]},"value":[1,0.8,0.1,0.1]},
      {"type":4,"uiName":{"strDB":[{"localeString":"en_US","str":"Position"}]},"value":{"x":1}}]}
    """
    try def.data(using: .utf8)!.write(to: dir.appendingPathComponent("definition.json"))
    let poster = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    poster.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)); poster.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    MediaDummies.writePNG(poster.makeImage()!, dir.appendingPathComponent("thumb.png"))
    let zipURL = out.appendingPathComponent("dummy.mogrt")
    try? FileManager.default.removeItem(at: zipURL)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.currentDirectoryURL = dir
    p.arguments = ["-q", "-r", zipURL.path, "."]; try p.run(); p.waitUntilExit()
    let r = try TitleMediaImport.fields(for: zipURL)
    let texts = r.fields.filter { $0.kind == .text }.map(\.text)
    check(texts == ["John Smith", "Reporter"], "Essential Graphics text → fields with defaults \(texts)")
    check(r.fields.contains { $0.id.hasPrefix("Bar_Color") || $0.id.hasPrefix("Bar Color") } && r.fields.contains { $0.kind == .image }, "color control + poster background")
    check(r.notes.contains { $0.level == .missing && $0.text.contains("Position") }, "unsupported control listed")
    let eps = out.appendingPathComponent("x.eps"); try "%!PS".data(using: .utf8)!.write(to: eps)
    do { _ = try TitleMediaImport.fields(for: eps); check(false, "eps refused") } catch { check(error.localizedDescription.contains("PDF"), "EPS refused with a PDF hint") }
    check(TitleMediaImport.kind(of: URL(fileURLWithPath: "/a/b.gtzip")) == .gt, "GT routed through the same import")
} catch { failures += 1; print("  FAIL mogrt threw \(error)") }

print("Hostile files (3.0.1 review): no crash, no runaway work")
do {
    // Lottie: 1e300 / 1e19 numbers (Int traps before), a self-referencing precomp, a star with 1e9 points
    let json = """
    {"v":"5.7.0","fr":30,"ip":0,"op":10,"w":100,"h":100,
     "assets":[{"id":"p","layers":[{"ty":0,"refId":"p","ip":0,"op":10,"st":0,"ks":{}}]}],
     "layers":[{"ty":0,"refId":"p","ind":1e19,"parent":-1e300,"tt":1e300,"bm":1e300,"ip":0,"op":10,"st":0,"ks":{}},
               {"ty":4,"ip":0,"op":10,"st":0,"ks":{},"shapes":[
                 {"ty":"sr","sy":1,"p":{"k":[50,50]},"pt":{"k":1e9},"or":{"k":40},"ir":{"k":20},"r":{"k":0},"os":{"k":0},"is":{"k":0}},
                 {"ty":"fl","c":{"k":[1,0,0,1]},"o":{"k":100}}]}]}
    """
    let comp = try LottieComposition(data: Data(json.utf8), baseURL: nil)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let t0 = Date()
    LottieRenderer.draw(comp, frame: 1, in: ctx, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
    check(Date().timeIntervalSince(t0) < 2, "huge numbers, precomp loop, 1e9-point star: drawn in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
    // PSD: every truncation of a real file is refused or read, never a crash
    let psd = try Data(contentsOf: out.appendingPathComponent("dummy-lower.psd"))
    var survived = 0
    for cut in stride(from: 0, to: psd.count, by: max(1, psd.count / 400)) {
        _ = try? PSDReader.read(data: psd.prefix(cut)); survived += 1
    }
    // and with one length byte at a time set to 0xFF (lengths, bounds, sizes)
    for k in stride(from: 26, to: min(psd.count, 4000), by: 3) {
        var d = psd; d[k] = 0xFF
        _ = try? PSDReader.read(data: d); survived += 1
    }
    check(survived > 400, "PSD truncated / corrupted \(survived) ways: no crash")
} catch { failures += 1; print("  FAIL hostile threw \(error)") }

print("Hold while on air (3.0.1)")
do {
    var f = TitleField(id: "G.Video", kind: .video, x: 0, y: 0, w: 1, h: 1)
    f.mediaInEnd = 1.2; f.mediaOutStart = 4.0
    let d = 6.0
    func at(_ t: Double, out: Double? = nil) -> Double? { TitleTimeline.mediaTime(f, TitleClock(t: t, outT: out, rest: false), duration: d) }
    check(at(3) == 1.2 && at(30) == 1.2, "freeze (old default): stays on the IN frame")
    f.mediaHoldPlay = true
    check(at(0.5) == 0.5 && at(2.5) == 2.5, "hold-play: plays on past IN (\(at(2.5) ?? -1))")
    check(abs((at(30) ?? 0) - (4.0 - 1.0 / 60)) < 1e-9, "hold-play: longer stay stops one frame before OUT (\(at(30) ?? -1))")
    check(at(30, out: 0.5) == 4.5, "OUT still plays from the OUT marker")
    f.mediaOutStart = 0
    check(at(30) == 1.2, "hold-play without OUT: keeps the IN freeze (the last frame may be faded out)")
    // a title saved before 3.0.1 has no key: it keeps the IN freeze
    let old = try JSONEncoder().encode(TitleField(id: "X.Video", kind: .video, x: 0, y: 0, w: 1, h: 1))
    var json = try JSONSerialization.jsonObject(with: old) as! [String: Any]; json.removeValue(forKey: "mediaHoldPlay")
    let back = try JSONDecoder().decode(TitleField.self, from: JSONSerialization.data(withJSONObject: json))
    check(back.mediaHoldPlay == false, "old saved titles keep the IN freeze")
} catch { failures += 1; print("  FAIL hold \(error)") }

print("Text colour (3.0.1)")
do {
    // #FDE68A text and a #FDE68A box drawn into the same DeviceRGB buffer the program output uses: same pixels
    var doc = TitleDocument(template: .blank)
    var box = TitleField(id: "Box.Fill", text: "", x: 0.05, y: 0.1, w: 0.3, h: 0.5); box.kind = .shape; box.color = "#FDE68A"
    var plain = TitleField(id: "P.Text", text: "\u{2588}\u{2588}", x: 0.4, y: 0.1, w: 0.25, h: 0.5, fontSize: 0.4); plain.color = "#FDE68A"
    var block = plain; block.id = "B.Text"; block.x = 0.7; block.valign = "center"; block.wrap = true
    doc.fields = [box, plain, block]
    let W = 960, H = 540
    for space in [("device", CGColorSpaceCreateDeviceRGB()), ("sRGB", CGColorSpace(name: CGColorSpace.sRGB)!)] {
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                            space: space.1, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        TitleRenderer.draw(doc, in: ctx, width: CGFloat(W), height: CGFloat(H), anim: 1, countdown: "", tickerTime: 0,
                           images: TitleImageCache(), time: TitleClock(), media: TitleMediaCache())
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        func at(_ fx: Double) -> [Int] {
            // brightest pixel along the row through the middle of the field (the glyph's inside, not its edge)
            var best = [0, 0, 0]
            for x in Int(fx * Double(W))..<Int((fx + 0.25) * Double(W)) {
                let o = (H / 2 - 30) * W * 4 + x * 4      // rows are top-down in this buffer
                let c = [Int(px[o]), Int(px[o + 1]), Int(px[o + 2])]
                if c.reduce(0, +) > best.reduce(0, +) { best = c }
            }
            return best
        }
        let b = at(0.05), p = at(0.4), k = at(0.7)
        print("    \(space.0): box \(b) · text \(p) · block text \(k)")
        check(b == [253, 230, 138], "\(space.0): box #FDE68A exact \(b)")
        check(p == b && k == b, "\(space.0): text same as box: \(p) \(k)")
    }
}

print("Files saved again under the same name")
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hm-again-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
    let mov = dir.appendingPathComponent("m.mov"), other = dir.appendingPathComponent("n.mov"), seq = dir.appendingPathComponent("seq"), lot = dir.appendingPathComponent("l.json")
    func date(_ u: URL, _ s: Double) { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + s)], ofItemAtPath: u.path) }
    func lottie(_ frames: Int) -> Data { Data("{\"v\":\"5.7\",\"fr\":30,\"ip\":0,\"op\":\(frames),\"w\":100,\"h\":100,\"layers\":[]}".utf8) }
    try MediaDummies.writeAlphaMovie(mov, w: 320, h: 180, seconds: 1); try MediaDummies.writeAlphaMovie(other, w: 320, h: 180, seconds: 2)
    try lottie(30).write(to: lot); date(mov, 0); date(lot, 0)
    var doc = TitleDocument(template: .blank)
    doc.fields = [TitleField(id: "V", kind: .video, x: 0, y: 0, w: 1, h: 1), TitleField(id: "L", kind: .lottie, x: 0, y: 0, w: 1, h: 1)]
    doc.fields[0].imagePath = mov.path; doc.fields[1].imagePath = lot.path
    let c = TitleMediaCache(background: true); var redraws = 0; let lock = NSLock(); c.onLoad = { lock.lock(); redraws += 1; lock.unlock() }
    func settle(_ until: () -> Bool = { false }) { for _ in 0..<40 where !until() { usleep(50_000) } }
    func lengths() -> [Double] { doc.fields.map { (c.duration($0) * 10).rounded() / 10 } }
    c.warm(doc); settle { lengths() == [1, 1] }
    check(lengths() == [1, 1], "opened: \(lengths())")
    lock.lock(); let n0 = redraws; lock.unlock()
    c.refresh(doc); settle()
    lock.lock(); let n1 = redraws; lock.unlock()
    check(n1 == n0, "nothing saved: nothing drawn again")
    // half copied: the old one stays, never blank
    try Data(contentsOf: other).prefix(4000).write(to: mov); date(mov, 10); try Data("{\"v\":".utf8).write(to: lot); date(lot, 10)
    c.refresh(doc); settle()
    check(lengths() == [1, 1], "half written: the old one stays \(lengths())")
    try Data(contentsOf: other).write(to: mov); date(mov, 20); try lottie(90).write(to: lot); date(lot, 20)
    c.refresh(doc); settle { lengths() == [2, 3] }
    check(lengths() == [2, 3] && c.frame(doc.fields[0], at: 1) != nil, "saved again: the new movie and Lottie file \(lengths())")
    try FileManager.default.createDirectory(at: seq, withIntermediateDirectories: true)
    let png = try Data(contentsOf: URL(fileURLWithPath: { () -> String in
        let u = dir.appendingPathComponent("p.png"), cg = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, cg.makeImage()!, nil); CGImageDestinationFinalize(d); return u.path }()))
    for i in 0..<3 { try png.write(to: seq.appendingPathComponent("f\(i).png")) }
    date(seq, 0); doc.fields = [doc.fields[0]]; doc.fields[0].imagePath = seq.path; doc.fields[0].mediaRate = 1
    settle { lengths() == [3] }          // (opened in the background, as a movie)
    check(lengths() == [3], "PNG folder: \(lengths())")
    for i in 3..<5 { try png.write(to: seq.appendingPathComponent("f\(i).png")) }
    date(seq, 10); c.refresh(doc); settle()
    check(lengths() == [3], "PNG folder still changing: the old one stays \(lengths())")
    try png.write(to: seq.appendingPathComponent("f5.png")); date(seq, 12); c.refresh(doc); settle()
    check(lengths() == [3], "… and again \(lengths())")
    c.refresh(doc); settle { lengths() == [6] }
    check(lengths() == [6], "PNG folder the same at two looks: read again \(lengths())")
    // written over in place: the folder's date does not change
    lock.lock(); let r0 = redraws; lock.unlock()
    func redrawn() -> Int { lock.lock(); defer { lock.unlock() }; return redraws - r0 }
    c.refresh(doc); settle(); c.refresh(doc); settle(); check(redrawn() == 0, "PNG folder not touched: nothing read again")
    date(seq.appendingPathComponent("f5.png"), 30); c.refresh(doc); settle(); c.refresh(doc); settle { redrawn() == 1 }
    check(redrawn() == 1, "only the last picture written over: read again")
    // on air: nothing under a running title changes, whoever asks
    let a = TitleMediaCache(background: true); var onAir = true; a.airs = { $0 == lot.path && onAir }
    var ld = TitleDocument(template: .blank); ld.fields = [TitleField(id: "L", kind: .lottie, x: 0, y: 0, w: 1, h: 1)]; ld.fields[0].imagePath = lot.path
    func len(_ m: TitleMediaCache) -> Double { m.duration(ld.fields[0]) }
    check(len(a) == 3, "a title on air with the Lottie file")
    try lottie(120).write(to: lot); date(lot, 30); c.refresh(ld); settle()
    check(len(a) == 3 && len(TitleMediaCache()) == 3, "Lottie file saved again: another title and the editor leave it while it is on air")
    onAir = false; c.refresh(ld); settle { len(a) == 4 }
    check(len(a) == 4, "… and it comes when that title is off")
    // a disk that hangs while it is looked at
    let gate = DispatchSemaphore(value: 0); var asked = 0
    MediaLook.ask("/hangs", ends: []) { _ in gate.wait() }; usleep(50_000)
    for _ in 0..<5 { MediaLook.ask(mov.path, ends: []) { _ in lock.lock(); asked += 1; lock.unlock() } }
    let h = TitleMediaCache(background: true); var hd = doc; hd.fields[0].imagePath = other.path
    h.warm(hd); settle { h.duration(hd.fields[0]) == 2 }
    check(h.duration(hd.fields[0]) == 2, "a look that hangs: a movie still opens")
    gate.signal(); settle { lock.lock(); defer { lock.unlock() }; return asked == 5 }
    check(asked == 5, "one look answers everyone who asked")
    // the editor's cache: opened again off the caller's thread
    let ed = TitleMediaCache(); var ev = doc; ev.fields[0].imagePath = mov.path
    check(ed.duration(ev.fields[0]) == 2, "editor: movie open")
    try MediaDummies.writeAlphaMovie(dir.appendingPathComponent("o.mov"), w: 320, h: 180, seconds: 3)
    try Data(contentsOf: dir.appendingPathComponent("o.mov")).write(to: mov); date(mov, 40); usleep(5_100_000)
    let t0 = Date(); _ = ed.duration(ev.fields[0]); let took = Date().timeIntervalSince(t0); settle { ed.duration(ev.fields[0]) == 3 }
    check(ed.duration(ev.fields[0]) == 3 && took < 0.005, "editor: the movie saved again, without waiting for it (\(Int(took * 1e6)) µs)")
} catch { failures += 1; print("  FAIL again \(error)") }

print("One queue per disk")
do {
    let dir = URL(fileURLWithPath: realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) }!)      // the kernel's list has no links in it
        .appendingPathComponent("hm-vol-\(ProcessInfo.processInfo.processIdentifier)")
    let net = dir.appendingPathComponent("nas"), net2 = dir.appendingPathComponent("nas2"), here = dir.appendingPathComponent("here")
    for d in [net, net2, here] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(at: dir) }
    // a folder is only listed: it does not wait for a movie that takes long to open; and nine of them stay open together
    do {
        let png = try Data(contentsOf: { let u = dir.appendingPathComponent("p.png"), cg = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, cg.makeImage()!, nil); CGImageDestinationFinalize(d); return u }())
        var many = TitleDocument(template: .blank)
        for i in 0..<9 {
            let u = dir.appendingPathComponent("seq\(i)"); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            for k in 0...i { try png.write(to: u.appendingPathComponent("f\(k).png")) }
            var f = TitleField(id: "S\(i)", kind: .video, x: 0, y: 0, w: 1, h: 1); f.imagePath = u.path; f.mediaRate = 1; many.fields.append(f)
        }
        let slow = DispatchSemaphore(value: 0); VolumeQueues.loads.async(dir.path + "/slow.mov") { slow.wait() }
        let c = TitleMediaCache(background: true), t0 = Date(); c.warm(many)
        var all = false; while !all, Date().timeIntervalSince(t0) < 2 { all = many.fields.enumerated().allSatisfy { c.duration($1) == Double($0 + 1) }; usleep(2000) }
        let ms = Int(Date().timeIntervalSince(t0) * 1000); check(all, "PNG folders open while a movie is still opening (\(ms) ms for 9)"); slow.signal()
        var lost = 0; for _ in 0..<200 { for (i, f) in many.fields.enumerated() where c.duration(f) != Double(i + 1) { lost += 1 } }
        check(lost == 0, "nine folders in one title: none is thrown out for another (\(lost) of 1800 looks)")
    }
    let real = VolumeQueues.mounts
    check(real().contains { $0.path == "/" && $0.local }, "the kernel's list of disks is read (\(real().count))")
    VolumeQueues.mounts = { real() + [(net.path, false), (net2.path, false)] }; defer { VolumeQueues.mounts = real }
    func vol(_ p: String) -> String { VolumeQueues.volume(p.split(separator: "/").map(String.init), [("/", true), ("/Volumes/USB", true), ("/Volumes/NAS", false), ("/Volumes/NAS/inner", true)]) }
    check(vol("/Users/a/x.mov") == "" && vol("/Volumes/USB/x.mov") == "" && vol("/Volumes/NASTY/x.mov") == "", "local disks together")
    check(vol("/Volumes/NAS/x.mov") == "/volumes/nas" && vol("/volumes/nas/a/b.mov") == "/volumes/nas" && vol("/Volumes/NAS/inner/x") == "", "a network disk apart, upper and lower case alike")
    check(vol("/Users/a/Library/CloudStorage/Drive/x.mov") == "/users/a/library/cloudstorage/drive", "a cloud folder apart")
    func json(_ n: Int) -> Data { Data("{\"v\":\"5.7\",\"fr\":30,\"ip\":0,\"op\":\(n),\"w\":100,\"h\":100,\"layers\":[]}".utf8) }
    let hangs = net.appendingPathComponent("l.json"); try json(30).write(to: hangs)
    try json(60).write(to: net.appendingPathComponent("after.json")); try json(90).write(to: net2.appendingPathComponent("l.json"))
    let mov = here.appendingPathComponent("m.mov"); try MediaDummies.writeAlphaMovie(mov, w: 320, h: 180, seconds: 1)
    try json(120).write(to: here.appendingPathComponent("l.json"))
    try FileManager.default.createSymbolicLink(at: here.appendingPathComponent("link"), withDestinationURL: net)
    try json(30).write(to: net.appendingPathComponent("l2.json"))
    let gate = DispatchSemaphore(value: 0); VolumeQueues.loads.async(net.path + "/any") { gate.wait() }       // the disk does not answer
    func field(_ u: URL) -> TitleField { var f = TitleField(id: u.path, kind: u.pathExtension == "json" ? .lottie : .video, x: 0, y: 0, w: 1, h: 1); f.imagePath = u.path; return f }
    func title(_ u: [URL]) -> TitleDocument { var d = TitleDocument(template: .blank); d.fields = u.map(field); return d }
    func wait(_ s: Double = 3, _ until: () -> Bool) { let end = Date() + s; while !until(), Date() < end { usleep(5000) } }
    let a = TitleMediaCache(background: true), b = TitleMediaCache(background: true); var redraws = 0; let lock = NSLock()
    a.onLoad = { lock.withLock { redraws += 1 } }
    let t0 = Date(); a.warm(title([hangs, net.appendingPathComponent("after.json")])); for _ in 0..<50 { a.warm(title([hangs])) }
    check(Date().timeIntervalSince(t0) < 0.05, "asking for a file on it does not wait (\(Int(Date().timeIntervalSince(t0) * 1e6)) µs for 52)")
    b.warm(title([mov, here.appendingPathComponent("l.json"), net2.appendingPathComponent("l.json")]))
    func len(_ c: TitleMediaCache, _ u: URL) -> Double { c.duration(field(u)) }
    wait { len(b, mov) == 1 && len(b, here.appendingPathComponent("l.json")) == 4 && len(b, net2.appendingPathComponent("l.json")) == 3 }
    check(len(b, mov) == 1 && len(b, here.appendingPathComponent("l.json")) == 4, "one disk hangs: files on a local disk open")
    check(len(b, net2.appendingPathComponent("l.json")) == 3, "… and on another network disk")
    check(len(a, hangs) == 0 && len(a, net.appendingPathComponent("after.json")) == 0, "… its own files wait")
    // the same disk through a link on the local one
    let viaLink = here.appendingPathComponent("link/l2.json"), c = TitleMediaCache(background: true); c.warm(title([viaLink])); usleep(100_000)
    let second = here.appendingPathComponent("n.json"); try json(150).write(to: second); b.warm(title([second])); wait { len(b, second) == 5 }
    check(len(b, second) == 5 && len(c, viaLink) == 0, "a link that leads to the disk that hangs waits with it, local files still open")
    gate.signal(); wait { len(a, hangs) == 1 && len(a, net.appendingPathComponent("after.json")) == 2 }
    check(len(a, hangs) == 1 && len(a, net.appendingPathComponent("after.json")) == 2, "it answers: both files are there")
    check(lock.withLock { redraws } == 2, "51 requests while it hung: opened once (\(lock.withLock { redraws }) loads of 2 files)")
    wait { len(c, viaLink) == 1 }; check(len(c, viaLink) == 1, "… through the link too")
    var order: [String: [Int]] = [:]; let g = DispatchGroup()
    for i in 0..<300 { for p in [mov.path, viaLink.path, net2.path + "/x"] { g.enter(); VolumeQueues.loads.async(p) { lock.withLock { order[p, default: []].append(i) }; g.leave() } } }
    g.wait(); check(order.count == 3 && order.values.allSatisfy { $0 == Array(0..<300) }, "work for one file runs in the order it came")
} catch { failures += 1; print("  FAIL volumes \(error)") }

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
