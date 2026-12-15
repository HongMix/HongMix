import Foundation
import CoreGraphics

// Public-sample import check: every file/folder given on the command line goes through the same import the app
// uses ("Create from file"), is drawn at In (0.3 s), held, and at Out, and its report and fields are printed.
//   bash tests/titlemedia/samples/run.sh <outdir> <file>...
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let files = CommandLine.arguments.dropFirst(2).map { URL(fileURLWithPath: $0) }

func render(_ doc: TitleDocument, _ clock: TitleClock, media: TitleMediaCache) -> CGContext {
    let W = 960, H = 540
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    TitleRenderer.draw(doc, in: ctx, width: CGFloat(W), height: CGFloat(H), anim: 1, countdown: "05:00", tickerTime: 0,
                       images: TitleImageCache(), time: clock, media: media)
    return ctx
}
func ink(_ c: CGContext) -> Int {
    let p = c.data!.bindMemory(to: UInt8.self, capacity: c.width * c.height * 4); var n = 0
    for i in stride(from: 0, to: c.width * c.height * 4, by: 16) where abs(Int(p[i]) - 31) > 8 || abs(Int(p[i + 2]) - 46) > 8 { n += 1 }
    return n
}
for u in files {
    let tag = u.lastPathComponent
    print("=== \(tag)")
    do {
        let t0 = CFAbsoluteTimeGetCurrent()
        let r = try TitleMediaImport.fields(for: u, newTitle: true, extractPDFText: true)
        var doc = r.document ?? TitleDocument(template: .blank)
        if r.document == nil { doc.fields = r.fields; doc.inOutEffect = .fade }
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        print(String(format: "  import %.0f ms · %d fields · %d notes", ms, doc.fields.count, r.notes.count))
        for f in doc.fields.prefix(14) {
            let edit = (f.kind == .text && f.mode == .plain) ? "EDIT" : "    "
            print("  \(edit) \(f.kind) \(f.id) \(f.text.prefix(40).replacingOccurrences(of: "\n", with: "⏎")) [\(String(format: "%.2f,%.2f %.2fx%.2f", f.x, f.y, f.w, f.h))] \(f.fontName)")
        }
        if doc.fields.count > 14 { print("  … +\(doc.fields.count - 14)") }
        for n in r.notes { print("  note[\(n.level)] \(n.text)") }
        let media = TitleMediaCache()
        let base = (tag as NSString).deletingPathExtension
        var inks: [Int] = []
        for (i, clk) in [TitleClock(t: 0.6, outT: nil, rest: false), TitleClock(t: 2, outT: nil, rest: false), TitleClock.resting, TitleClock(t: 3, outT: 0.3, rest: false)].enumerated() {
            _ = render(doc, clk, media: media)            // video decoders warm up on the first call
            Thread.sleep(forTimeInterval: 0.15)
            let c = render(doc, clk, media: media)
            inks.append(ink(c))
            MediaDummies.writePNG(c.makeImage()!, out.appendingPathComponent("\(base)-\(["in", "hold", "rest", "out"][i]).png"))
        }
        // SEQ=<folder> : render TAKE → hold → OUT as 30 fps frames (SEQ_EDIT="Field.Text=new text;…" applied first, like UPDATE)
        if let seq = ProcessInfo.processInfo.environment["SEQ"] {
            var d2 = doc
            for pair in (ProcessInfo.processInfo.environment["SEQ_EDIT"] ?? "").split(separator: ";") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2, let k = d2.fields.firstIndex(where: { $0.id == kv[0] }) { d2.fields[k].text = kv[1] }
            }
            let dir = URL(fileURLWithPath: seq); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let inLen = Double(ProcessInfo.processInfo.environment["SEQ_IN"] ?? "2") ?? 2
            var clocks: [TitleClock] = []
            for f in 0..<Int(inLen * 30) { clocks.append(TitleClock(t: Double(f) / 30, outT: nil, rest: false)) }
            for _ in 0..<30 { clocks.append(TitleClock(t: inLen, outT: nil, rest: false)) }
            for f in 0..<60 { clocks.append(TitleClock(t: inLen + 1, outT: Double(f) / 30, rest: false)) }
            for (n, clk) in clocks.enumerated() {
                let c = render(d2, clk, media: media)
                MediaDummies.writePNG(c.makeImage()!, dir.appendingPathComponent(String(format: "f%04d.png", n)))
            }
            print("  seq \(clocks.count) frames → \(seq)")
        }
        // edit the first editable text and check the picture changes
        if let i = doc.fields.firstIndex(where: { $0.kind == .text && $0.mode == .plain }) {
            let before = ink(render(doc, .resting, media: media))
            doc.fields[i].text = "홍길동 HONG 123"
            let c = render(doc, .resting, media: media)
            MediaDummies.writePNG(c.makeImage()!, out.appendingPathComponent("\(base)-edited.png"))
            print("  edit '\(doc.fields[i].id)': ink \(before) → \(ink(c)) \(before == ink(c) ? "UNCHANGED" : "changed")")
        } else { print("  edit: no editable text field") }
        print("  ink in/hold/rest \(inks)")
    } catch { print("  IMPORT ERROR \(error.localizedDescription)") }
}

// LOTTIE_PCT=50 : also draw each Lottie JSON straight from the renderer at that % of its length (to compare with
// lottie-ios reference pictures).
if let pct = ProcessInfo.processInfo.environment["LOTTIE_PCT"].flatMap(Double.init) {
    for u in files where u.pathExtension.lowercased() == "json" {
        guard let d = try? Data(contentsOf: u), let comp = try? LottieComposition(data: d, baseURL: u.deletingLastPathComponent()) else { continue }
        let W = Int(comp.width), H = Int(comp.height)
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        let f = comp.inPoint + (comp.outPoint - comp.inPoint) * pct / 100
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)      // top-left origin, as the title renderer
        LottieRenderer.draw(comp, frame: f, in: ctx, rect: CGRect(x: 0, y: 0, width: W, height: H))
        MediaDummies.writePNG(ctx.makeImage()!, out.appendingPathComponent("L-\(u.deletingPathExtension().lastPathComponent)-\(Int(pct)).png"))
    }
}
