import Foundation
import AppKit
import SwiftUI
import Compression
import ImageIO
import UniformTypeIdentifiers

// Standalone tests for the vMix GT import. Run with: bash tests/gtimport/run.sh
// All fixtures are written here, from the documented file structure (ZIP + document.xml + resources.xml + images).

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0
func check(_ ok: Bool, _ msg: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(msg)") }
}
func near(_ a: Double, _ b: Double, _ tol: Double = 0.002) -> Bool { abs(a - b) <= tol }

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()
let enJSON = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
let imgDir = URL(fileURLWithPath: outDir).appendingPathComponent("images", isDirectory: true)
try? FileManager.default.removeItem(at: imgDir)

// MARK: - ZIP writer (store / deflate), CRC-32

let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
    var c = UInt32(i)
    for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    return c
}
func crc32(_ d: Data) -> UInt32 {
    var c: UInt32 = 0xFFFF_FFFF
    for b in d { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
    return c ^ 0xFFFF_FFFF
}
func deflate(_ d: Data) -> Data {
    var out = Data(count: d.count + 1024)
    let n = out.withUnsafeMutableBytes { dst in
        d.withUnsafeBytes { src in
            compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, dst.count,
                                      src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        }
    }
    return out.prefix(n)
}
func makeZip(_ files: [(name: String, data: Data, deflated: Bool)]) -> Data {
    var out = Data(), central = Data()
    func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
    func le32(_ v: UInt32) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
    for f in files {
        let body = f.deflated ? deflate(f.data) : f.data
        let method = f.deflated ? 8 : 0
        let nm = Data(f.name.utf8)
        let offset = UInt32(out.count)
        out += le32(0x0403_4B50) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0x21)
        out += le32(crc32(f.data)) + le32(UInt32(body.count)) + le32(UInt32(f.data.count)) + le16(nm.count) + le16(0) + nm + body
        central += le32(0x0201_4B50) + le16(20) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0x21)
        central += le32(crc32(f.data)) + le32(UInt32(body.count)) + le32(UInt32(f.data.count)) + le16(nm.count)
        central += le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset) + nm
    }
    let cdOffset = UInt32(out.count)
    out += central
    out += le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count) + le32(UInt32(central.count)) + le32(cdOffset) + le16(0)
    return out
}

func png(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

// MARK: - Rendering helpers

struct Pixels {
    let w: Int, h: Int
    var data: [UInt8]
    /// (r, g, b, a) 0…255, premultiplied, image coordinates (top-left origin)
    func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let i = (y * w + x) * 4
        return (Int(data[i + 2]), Int(data[i + 1]), Int(data[i]), Int(data[i + 3]))
    }
    func inkRows(x0: Int, x1: Int, y0: Int, y1: Int, minAlpha: Int = 40) -> [Int] {
        (y0..<y1).filter { y in (x0..<x1).contains { at($0, y).a >= minAlpha } }
    }
    func inkCount(x0: Int, x1: Int, y0: Int, y1: Int, minAlpha: Int = 40) -> Int {
        var n = 0
        for y in y0..<y1 { for x in x0..<x1 where at(x, y).a >= minAlpha { n += 1 } }
        return n
    }
}

func render(_ doc: TitleDocument, anim: Double = 1, time: TitleClock? = nil) -> Pixels {
    let W = 1920, H = 1080
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)!
    let images = TitleImageCache()
    images.waitForWeb = true
    TitleRenderer.draw(doc, in: cg, width: CGFloat(W), height: CGFloat(H), anim: anim, countdown: "05:00", tickerTime: 0, images: images, time: time)
    let p = cg.data!.assumingMemoryBound(to: UInt8.self)
    return Pixels(w: W, h: H, data: Array(UnsafeBufferPointer(start: p, count: W * H * 4)))
}

func writePNG(_ cg: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
}

func field(_ doc: TitleDocument, _ id: String) -> TitleField? { doc.fields.first { $0.id == id } }

// the fonts "installed" for the tests (so the substitution result doesn't depend on this Mac)
let installed: Set<String> = ["Helvetica Neue", "Arial", "Menlo"]
func fontExists(_ n: String) -> Bool { installed.contains(n) }

func convert(_ xml: String, images: [String: Data] = [:], resources: String? = nil, name: String = "T") throws -> GTImportResult {
    let doc = try GTParser.parse(documentXML: Data(xml.utf8), resourcesXML: resources.map { Data($0.utf8) })
    let pkg = GTPackage(document: doc, images: images, thumbnail: nil, title: name)
    return try GTImporter.convert(pkg, imageFolder: imgDir, fontExists: fontExists)
}

// MARK: - Fixture: a lower third with a gradient bar, two text boxes, an ellipse, a rotated and a faded box

let lowerThirdXML = """
<?xml version="1.0" encoding="utf-16"?>
<Composition Width="1920" Height="1080">
  <Layer Name="Group A" Dimensions="1100,190,0" Location="120,760,0" Locked="False">
    <Layer.Composition><Composition Width="1100" Height="190">
      <Rectangle Name="Bar" Dimensions="1100,190,0">
        <Rectangle.Fill><Brush Type="LinearGradient" StartPoint="0,0" EndPoint="1,0" Color="#FF000000">
          <Brush.Stops><GradientStop Color="#FF0B1F3A"/><GradientStop Position="0.6" Color="#FF1E5AA8"/><GradientStop Position="1" Color="#00FFFFFF"/></Brush.Stops>
        </Brush></Rectangle.Fill>
      </Rectangle>
      <Rectangle Name="Accent" Dimensions="14,190,0"><Rectangle.Fill><Brush Color="#FFE8862A"/></Rectangle.Fill></Rectangle>
      <TextBlock Name="Name" Dimensions="980,96,0" Location="50,10,0" Text="Han Seo-jun" FontFamily="Source Sans 3" FontSize="72" FontWeight="Bold" VerticalAlign="Center" TextWordWrapping="NoWrap">
        <TextBlock.Fill><Brush Color="#FFFFFFFF"/></TextBlock.Fill>
      </TextBlock>
      <TextBlock Name="Title" Dimensions="980,76,0" Location="50,106,0" Text="Lead commentator&#xD;&#xA;World Poker Series" FontFamily="Helvetica Neue" FontSize="30" FontWeight="Light" LineSpacing="1.1" VerticalAlign="Top">
        <TextBlock.Fill><Brush Color="#FFD7E3F4"/></TextBlock.Fill>
        <TextBlock.Effects><Shadow/></TextBlock.Effects>
      </TextBlock>
    </Composition></Layer.Composition>
  </Layer>
  <Ellipse Name="Live Dot" Dimensions="100,100,0" Location="1700,60,0" StrokeThickness="6">
    <Ellipse.Fill><Brush Color="#FFE5372E"/></Ellipse.Fill>
    <Ellipse.Stroke><Brush Color="#FFFFFFFF"/></Ellipse.Stroke>
  </Ellipse>
  <Rectangle Name="Spot" Dimensions="400,300,0" Location="1400,400,0">
    <Rectangle.Fill><Brush Type="RadialGradient" Color="#FFFFFFFF"><Brush.Stops><GradientStop Color="#FFFF0000"/><GradientStop Position="1" Color="#FF0000FF"/></Brush.Stops></Brush></Rectangle.Fill>
    <Rectangle.Mask><Mask Object="Name"/></Rectangle.Mask>
  </Rectangle>
  <Rectangle Name="Tilt" Dimensions="768,54,0" Location="576,513,0" Opacity="0.5" Rotation="1.5707963267948966">
    <Rectangle.Fill><Brush Color="#FFFFFFFF"/></Rectangle.Fill>
  </Rectangle>
  <Wobble Name="Mystery" Dimensions="10,10,0"/>
  <Storyboard><Storyboard.Animations>
    <Fade Object="Group A" Duration="0.5"/><Expand Object="Bar" Delay="0.2" Duration="0.6" Direction="Left"/>
  </Storyboard.Animations></Storyboard>
  <Storyboard Type="TransitionOut"><Storyboard.Animations><Fade Object="Group A"/></Storyboard.Animations></Storyboard>
  <Storyboard Type="Page1"><Storyboard.Animations><Zoom Object="Live Dot"/></Storyboard.Animations></Storyboard>
  <Storyboard Type="Continuous"><Storyboard.Animations><Blink Object="Live Dot" Speed="0.5"/></Storyboard.Animations></Storyboard>
  <Storyboard Type="DataChanged"><Storyboard.Animations><Fly Object="Name" Direction="Bottom" Duration="0.4"/></Storyboard.Animations></Storyboard>
</Composition>
"""

// ---------------------------------------------------------------- 1. XML text decoding

do {
    let utf8WithLyingHeader = Data(lowerThirdXML.utf8)
    check(GTXML.decode(utf8WithLyingHeader)?.contains("Composition") == true, "UTF-8 file with an utf-16 header decodes")
    let s = "<?xml version=\"1.0\" encoding=\"utf-16\"?><Composition Width=\"1920\" Height=\"1080\"/>"
    var le = Data([0xFF, 0xFE]); le.append(s.data(using: .utf16LittleEndian)!)
    check(GTXML.decode(le) == s, "UTF-16 LE with BOM")
    let be = s.data(using: .utf16BigEndian)!
    check(GTXML.decode(be) == s, "UTF-16 BE without BOM")
    var bomUTF8 = Data([0xEF, 0xBB, 0xBF]); bomUTF8.append(Data(s.utf8))
    check(GTXML.decode(bomUTF8) == s, "UTF-8 with BOM")
    check((try? GTXML.parse(le))?.name == "Composition", "UTF-16 document parses")
    check((try? GTXML.parse(bomUTF8))?.name == "Composition", "UTF-8 BOM document parses")
}

// ---------------------------------------------------------------- 2. colours, numbers

do {
    check(GTColor("#80FFFFFF")?.hex == "#FFFFFF80", "alpha moves to the end: \(GTColor("#80FFFFFF")?.hex ?? "nil")")
    check(GTColor("#FF102030")?.hex == "#102030", "opaque colour has no alpha suffix")
    check(GTColor("#102030")?.hex == "#102030", "6-digit colour")
    check(GTColor("#00FFFFFF")?.a == 0, "fully transparent")
    check(GTColor("Transparent")?.a == 0, "named transparent")
    check(GTColor("nonsense") == nil, "bad colour")
    check(GTParser.numbers("135.5002,843,0") == [135.5002, 843, 0], "numbers with a decimal point")
    check(GTParser.numbers("NaN,100") == [0, 100] && GTParser.numbers("10,,50") == [10, 0, 50], "a bad part keeps its place")
}

check(GTImporter.fontInstalled("Helvetica Neue") && GTImporter.fontInstalled("Helvetica") && !GTImporter.fontInstalled("Nonexistent Font Zq"), "fontInstalled")

// ---------------------------------------------------------------- 3. parser: structure, nesting, storyboards

do {
    let gt = try GTParser.parse(documentXML: Data(lowerThirdXML.utf8))
    check(gt.width == 1920 && gt.height == 1080, "composition size")
    check(gt.layers == 1, "one layer, got \(gt.layers)")
    check(gt.elements.map(\.name) == ["Bar", "Accent", "Name", "Title", "Live Dot", "Spot", "Tilt"],
          "document order = back to front: \(gt.elements.map(\.name))")
    let name = gt.elements[2]
    check(near(name.x, 170) && near(name.y, 770), "layer offset added: \(name.x),\(name.y)")
    check(gt.unknownElements["Wobble"] == 1, "unknown element counted")
    check(gt.elements[1].fill?.color?.hex == "#E8862A", "solid fill")
    check(gt.elements[0].fill?.stops.count == 3, "three gradient stops")
    check(gt.elements[5].unsupported == ["Mask"], "Mask noted: \(gt.elements[5].unsupported)")
    check(gt.elements[3].shadow, "shadow flag")
    check(gt.animations.count == 6, "six animations, got \(gt.animations.count)")
    check(gt.animations.contains { $0.storyboard == "TransitionIn" && $0.kind == "Expand" && near($0.delay, 0.2) }, "Expand in the default storyboard")
    check(gt.animations.contains { $0.storyboard == "Continuous" && $0.kind == "Blink" }, "Continuous Blink")
    // nested layers add up
    let nested = """
    <Composition Width="1920" Height="1080"><Layer Name="A" Location="100,50,0" Dimensions="800,400,0"><Layer.Composition><Composition Width="800" Height="400">
      <Layer Name="B" Location="10,20,0" Dimensions="400,200,0" Visible="False" Opacity="0.5"><Layer.Composition><Composition Width="400" Height="200">
        <Rectangle Name="R" Location="5,5,0" Dimensions="50,40,0"/></Composition></Layer.Composition></Layer>
    </Composition></Layer.Composition></Layer></Composition>
    """
    let n = try GTParser.parse(documentXML: Data(nested.utf8))
    check(n.elements.count == 1 && near(n.elements[0].x, 115) && near(n.elements[0].y, 75), "nested layer offsets")
    check(!n.elements[0].visible && near(n.elements[0].opacity, 0.5), "hidden / faded layer passes down")
    check(n.elements[0].layerPath == ["A", "B"], "layer path")
}

// ---------------------------------------------------------------- 4. archive: store + deflate, resources, safety

do {
    let docData = Data(lowerThirdXML.utf8)
    let z1 = makeZip([("document.xml", docData, false), ("resources.xml", Data("<resources />".utf8), false)])
    let z2 = makeZip([("document.xml", docData, true), ("resources.xml", Data("<resources />".utf8), true)])
    check((try? GTArchive.read(z1))?.document.elements.count == 7, "stored zip reads")
    check((try? GTArchive.read(z2))?.document.elements.count == 7, "deflated zip reads")

    func err(_ d: Data) -> GTImportError? { do { _ = try GTArchive.read(d); return nil } catch { return error as? GTImportError } }
    check(err(Data("not a zip at all".utf8)) == .notAnArchive, "not a zip")
    check(err(makeZip([("resources.xml", Data("<resources />".utf8), false)])) == .noDocument, "no document.xml")
    if case .unsafe? = err(makeZip([("document.xml", docData, false), ("../evil.txt", Data("x".utf8), false)])) {} else { check(false, "path escape refused") }
    if case .unsafe? = err(makeZip([("document.xml", docData, false), ("/abs/evil.txt", Data("x".utf8), false)])) {} else { check(false, "absolute path refused") }
    let doctype = "<?xml version=\"1.0\"?><!DOCTYPE c [<!ENTITY x \"boom\">]><Composition Width=\"1920\" Height=\"1080\"/>"
    if case .unsafe? = err(makeZip([("document.xml", Data(doctype.utf8), false)])) {} else { check(false, "DOCTYPE / entities refused") }
    if case .badXML? = err(makeZip([("document.xml", Data("<Composition><Layer></Composition>".utf8), false)])) {} else { check(false, "broken XML reported") }
    check(err(makeZip([("document.xml", Data("<Other/>".utf8), false)])) != nil, "not a Composition")
    do { _ = try convert("<Composition Width=\"1920\" Height=\"1080\"/>"); check(false, "empty composition refused") }
    catch { check((error as? GTImportError) == .empty, "empty composition -> .empty") }
    check(GTArchive.isUnsafe("a/../b") && GTArchive.isUnsafe("..\\x") && !GTArchive.isUnsafe("7ebc54ff-1986-4394"), "isUnsafe")
}

// ---------------------------------------------------------------- 5. images and resources.xml

do {
    let pic = png(width: 64, height: 32, r: 200, g: 30, b: 40)
    let guid = "7ebc54ff-1986-4394-a5d1-000000000001"
    let res = "<resources><resource filename=\"pack\\logo.png\"><source guid=\"\(guid)\">pack\\logo.png</source></resource></resources>"
    let xml = """
    <Composition Width="1920" Height="1080">
      <Image Name="Logo" Dimensions="320,160,0" Location="100,100,0" SizeMode="Stretch"><Image.Bitmap><Bitmap Source="pack\\logo.png" Position="0,0"/></Image.Bitmap></Image>
      <Image Name="Gone" Dimensions="100,100,0" Location="500,100,0"><Image.Bitmap><Bitmap Source="pack\\nothere.png"/></Image.Bitmap></Image>
    </Composition>
    """
    let zip = makeZip([("document.xml", Data(xml.utf8), true), ("resources.xml", Data(res.utf8), false),
                       (guid, pic, false), ("thumbnail.png", pic, false)])
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("logo-test.gtzip")
    try zip.write(to: url)
    let r = try GTImporter.load(url: url, imageFolder: imgDir, fontExists: fontExists)
    let logo = field(r.document, "Logo.Source")
    check(logo != nil && logo!.kind == .image && logo!.stretch, "image field, stretch")
    check(logo.map { FileManager.default.fileExists(atPath: $0.imagePath) } == true, "image written to the folder")
    check(r.imageFiles.count == 1, "one image file written")
    check(r.thumbnail != nil, "thumbnail.png kept")
    check(field(r.document, "Gone.Source")?.imagePath == "", "missing image leaves the field empty")
    check(r.report.items(.missing).contains { $0.text.contains("Gone") }, "missing image reported")
    check(r.document.name == "logo-test", "title named after the file")
    // drawn
    let px = render(r.document)
    let c = px.at(260, 180)      // inside the 320x160 box at (100,100)
    check(c.a == 255 && c.r > 150 && c.g < 80, "image drawn, stretched to the box: \(c)")
    check(px.at(90, 90).a == 0, "outside the image box stays clear")
    // an image sequence: first frame only, reported
    let res2 = "<resources><resource filename=\"s\\a.png\"><source guid=\"\(guid)\">s\\a.png</source><source guid=\"\(guid)\">s\\b.png</source></resource></resources>"
    let xml2 = "<Composition Width=\"1920\" Height=\"1080\"><Image Name=\"Seq\" Dimensions=\"100,100,0\"><Image.Bitmap><Bitmap Source=\"s\\a.png\"/></Image.Bitmap></Image></Composition>"
    let r2 = try convert(xml2, images: [guid: pic], resources: res2)
    check(r2.report.items(.exact).contains { $0.text.contains("Seq") }, "sequence reported (3.0.1: as a video layer)")
    check(field(r2.document, "Seq.Source")?.kind == .video && field(r2.document, "Seq.Source")?.mediaLoop == true, "sequence → looping video layer")
    check(!(field(r2.document, "Seq.Source")?.imagePath.isEmpty ?? true), "sequence frames written")
    // garbage / oversized images are not written
    check(GTImporter.normalizedPNG(Data("junk".utf8)) == nil, "junk image refused")
    let big = png(width: 3000, height: 1500, r: 1, g: 2, b: 3)
    if let n = GTImporter.normalizedPNG(big), let src = CGImageSourceCreateWithData(n as CFData, nil),
       let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
        check((p[kCGImagePropertyPixelWidth] as? Int) == 2560, "large image shrunk to 2560 wide")
    } else { check(false, "large image re-encoded") }
}

// ---------------------------------------------------------------- 6. mapping

let lower: GTImportResult
do { lower = try convert(lowerThirdXML, name: "Lower third") } catch { print("FAIL convert lower third: \(error)"); exit(1) }
do {
    let d = lower.document
    check(d.fields.map(\.id) == ["Bar.Fill", "Accent.Fill", "Name.Text", "Title.Text", "Live Dot.Fill", "Spot.Fill", "Tilt.Fill"],
          "field ids keep the GT names: \(d.fields.map(\.id))")
    let name = field(d, "Name.Text")!
    check(near(name.x, 170.0 / 1920) && near(name.y, 770.0 / 1080) && near(name.w, 980.0 / 1920) && near(name.h, 96.0 / 1080), "name box normalised")
    check(near(name.fontSize, 72.0 / 1080), "font size px/1080")
    check(name.fontName == "Helvetica Neue" && name.originalFont == "Source Sans 3", "missing font replaced, original kept")
    check(name.weight == "bold" && name.bold, "bold weight")
    check(name.valign == "center" && !name.wrap, "valign center, no wrap")
    check(name.color == "#FFFFFF", "text colour")
    let title = field(d, "Title.Text")!
    check(title.text == "Lead commentator\nWorld Poker Series", "multi-line text: \(title.text.debugDescription)")
    check(title.weight == "light" && !title.bold, "light is not bold")
    check(near(title.lineSpacing, 1.1) && title.shadow && title.wrap && title.valign == "top", "line spacing, shadow, wrap, top")
    check(title.fontName == "Helvetica Neue" && title.originalFont.isEmpty, "installed font kept")
    let bar = field(d, "Bar.Fill")!
    check(bar.gradient.count == 3 && bar.gradient[1].pos == 0.6 && bar.gradient[1].color == "#1E5AA8" && bar.gradient[2].color == "#FFFFFF00",
          "gradient stops incl. alpha: \(bar.gradient)")
    check(near(bar.gradX1, 1) && near(bar.gradY1, 0), "gradient direction")
    let dot = field(d, "Live Dot.Fill")!
    check(dot.animLoop == "blink", "GT Continuous Blink → field loop 'blink'")
    check(field(d, "Name.Text")?.animChange == TitleAnimation.slideUp.rawValue, "GT DataChanged Fly → 'when the data changes' slide up")
    check(dot.ellipse && near(dot.borderWidth, 6.0 / 1080) && dot.borderColor == "#FFFFFF", "ellipse with outline")
    let tilt = field(d, "Tilt.Fill")!
    check(near(tilt.opacity, 0.5) && near(tilt.rotation, 90, 0.01), "opacity, rotation in degrees: \(tilt.rotation)")
    let spot = field(d, "Spot.Fill")!
    check(spot.gradient.isEmpty && spot.color != "#00000000", "radial gradient becomes a flat colour: \(spot.color)")
    check(d.inOutEffect == .wipe && near(d.animateSeconds, 0.8), "Expand -> wipe, 0.2+0.6 s: \(d.inOutEffect) \(d.animateSeconds)")
    // 3.0.1: the delayed element keeps its own In; the rest of Group A gets the group's Fade (as in GT)
    let animated = d.fields.filter { $0.animIn != "none" && !$0.animIn.isEmpty }
    let barIn = field(d, "Bar.Fill")!
    check(barIn.animIn == "wipe" && near(barIn.inDelay, 0.2) && near(barIn.inDuration, 0.6)
          && animated.filter { $0.id != "Bar.Fill" }.allSatisfy { $0.animIn == "fade" && near($0.inDuration, 0.5) }
          && animated.count > 1,
          "per-element In kept, group Fade on the rest: \(animated.map { "\($0.id) \($0.animIn) \($0.inDelay)" })")
    // report
    let rep = lower.report
    func has(_ l: GTReportItem.Level, _ s: String) -> Bool { rep.items(l).contains { $0.text.contains(s) } }
    check(has(.exact, "2"), "exact: counts")
    check(has(.approx, "Source Sans 3"), "approx: font")
    check(has(.approx, "Spot"), "approx: radial gradient")
    check(has(.approx, "Title"), "approx: shadow / line spacing")
    check(has(.approx, "wipe") || has(.approx, "와이프") || has(.exact, "요소별") || has(.exact, "per element"), "transition (3.0.1: per element when delayed)")
    check(has(.approx, "1") , "approx: group flattened")
    check(has(.missing, "Mask"), "missing: Mask")
    check(has(.missing, "Wobble"), "missing: unknown element")
    check(has(.missing, "Zoom") && !has(.missing, "Blink"), "missing: page animation only (Continuous is mapped now)")
    check(has(.approx, "Continuous") && has(.approx, "DataChang") && !has(.exact, "DataChang"), "report: Continuous → loop, DataChanged → change animation (not claimed exact)")
    check(rep.fidelity > 40 && rep.fidelity < 100, "fidelity is a plausible number: \(rep.fidelity)")
    // the title round-trips through JSON (.bmtitle) with the new fields
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
    let back = try JSONDecoder().decode(TitleDocument.self, from: enc.encode(d))
    check(back == d, "imported title survives JSON")
    // an old file (no new keys) still decodes with the old behaviour
    let oldJSON = "{\"template\":\"lowerThird\",\"fields\":[{\"id\":\"A.Text\",\"x\":0.1,\"y\":0.1,\"w\":0.5,\"h\":0.1,\"text\":\"hi\"}]}"
    let old = try JSONDecoder().decode(TitleDocument.self, from: Data(oldJSON.utf8))
    let f0 = old.fields[0]
    check(!f0.wrap && f0.valign.isEmpty && f0.weight.isEmpty && f0.gradient.isEmpty && f0.opacity == 1 && f0.rotation == 0 && !f0.ellipse && !f0.uppercase,
          "old title JSON keeps the old defaults")
    // animation mapping
    func tr(_ s: String) -> TitleAnimation? {
        GTImporter.transition([GTAnimation(storyboard: "TransitionIn", kind: s, object: "x", direction: s == "Fly" ? "Bottom" : "")]).0
    }
    check(tr("Fade") == .fade && tr("Fly") == .slideUp && tr("Expand") == .wipe && tr("Reveal") == .wipe && tr("Zoom") == .pop && tr("ZoomFade") == .pop,
          "kinds map to document effects")
    check(GTImporter.transition([]).0 == nil, "no animation -> keep the default")
}

// ---------------------------------------------------------------- 7. drawing (the renderer additions)

do {
    let d = lower.document
    let px = render(d)
    // gradient bar: opaque dark blue on the left, clear on the right (alpha stop 0 at the end)
    let l = px.at(300, 800), r = px.at(1210, 800)
    check(l.a == 255 && l.b > l.r, "gradient left end opaque blue: \(l)")
    check(r.a < 40, "gradient right end fades out: \(r)")
    let mid = px.at(120 + 660, 850)
    check(mid.a > 200 && abs(mid.b - 0xA8) < 40, "gradient middle stop colour: \(mid)")
    // text: name box (centre aligned vertically), two lines in the title box
    check(px.inkCount(x0: 170, x1: 1150, y0: 770, y1: 866) > 500, "name text has ink")
    check(px.inkCount(x0: 170, x1: 1150, y0: 866, y1: 942) > 300, "title text has ink")
    // two lines of capitals without descenders = exactly two bands of rows
    func dd(_ f: TitleField) -> TitleDocument { var x = TitleDocument(template: .lowerThird); x.fields = [f]; x.inOutEffect = .fade; return x }
    let two = render(dd(TitleField(id: "A.Text", text: "HHH\nHHH", x: 0.1, y: 0.1, w: 0.3, h: 0.3, fontSize: 0.06).with { $0.valign = "top"; $0.lineSpacing = 1.5 }))
    var bands = 0, prev = -10
    for y in two.inkRows(x0: 190, x1: 800, y0: 100, y1: 450) { if y - prev > 1 { bands += 1 }; prev = y }
    check(bands == 2, "two lines draw as two separate bands: \(bands)")
    // ellipse
    check(px.at(1750, 110).r > 200 && px.at(1750, 110).g < 90, "ellipse centre is red")
    check(px.at(1702, 62).a == 0, "ellipse corner is clear")
    check(px.at(1700 + 50, 60 + 1).a > 100 || px.at(1750, 62).a > 100, "ellipse outline on the top edge")
    // rotation (90°) + opacity 0.5 white
    let top = px.at(960, 540 - 300), side = px.at(960 + 300, 540)
    check(top.a > 100 && top.a < 160, "rotated box reaches up, at half opacity: \(top)")
    check(side.a == 0, "rotated box no longer reaches sideways: \(side)")

    // legacy fields draw as before: a plain text / shape / gradient field has the old output
    func doc(_ f: TitleField) -> TitleDocument { var x = TitleDocument(template: .lowerThird); x.fields = [f]; x.inOutEffect = .fade; return x }
    let plain = render(doc(TitleField(id: "A.Text", text: "Hello", color: "#FFFFFF", x: 0.1, y: 0.1, w: 0.3, h: 0.1, fontSize: 0.06)))
    check(plain.inkCount(x0: 190, x1: 800, y0: 100, y1: 230) > 200, "old single-line path still draws")
    // uppercase draws the same as typing capitals
    let up = render(doc(TitleField(id: "A.Text", text: "abc", x: 0.1, y: 0.1, w: 0.3, h: 0.1, fontSize: 0.06).with { $0.uppercase = true }))
    let caps = render(doc(TitleField(id: "A.Text", text: "ABC", x: 0.1, y: 0.1, w: 0.3, h: 0.1, fontSize: 0.06)))
    check(up.data == caps.data, "uppercase = capitals, stored text unchanged")
    // weights differ
    let light = render(doc(TitleField(id: "A.Text", text: "Weight", x: 0.1, y: 0.1, w: 0.4, h: 0.12, fontSize: 0.08).with { $0.weight = "light"; $0.valign = "center" }))
    let black = render(doc(TitleField(id: "A.Text", text: "Weight", x: 0.1, y: 0.1, w: 0.4, h: 0.12, fontSize: 0.08).with { $0.weight = "black"; $0.valign = "center" }))
    check(black.inkCount(x0: 190, x1: 1000, y0: 100, y1: 240) > light.inkCount(x0: 190, x1: 1000, y0: 100, y1: 240), "black is heavier than light")
    // wrapping: a long text in a narrow box makes several lines, and stays inside the box (shrinks if needed)
    let longText = "The quick brown fox jumps over the lazy dog and keeps running far away"
    let wrapped = render(doc(TitleField(id: "A.Text", text: longText, x: 0.1, y: 0.1, w: 0.2, h: 0.3, fontSize: 0.04).with { $0.wrap = true; $0.valign = "top" }))
    let rows = wrapped.inkRows(x0: 150, x1: 700, y0: 100, y1: 600)
    check((rows.last ?? 0) - (rows.first ?? 0) > 100, "wrapped text uses several lines")
    check(wrapped.inkCount(x0: 600, x1: 900, y0: 100, y1: 600) == 0, "wrapped text stays in its box width")
    check(wrapped.inkCount(x0: 150, x1: 700, y0: 440, y1: 600) == 0, "wrapped text stays in its box height (box ends at y=432)")
    // vertical alignment
    let vb = render(doc(TitleField(id: "A.Text", text: "Low", x: 0.1, y: 0.1, w: 0.3, h: 0.3, fontSize: 0.05).with { $0.valign = "bottom" }))
    let vr = vb.inkRows(x0: 190, x1: 700, y0: 100, y1: 500)
    check((vr.first ?? 0) > 300, "bottom alignment sits low in the box: first ink row \(vr.first ?? -1)")
    // shape outline on a plain rectangle
    let bx = render(doc(TitleField(id: "B.Fill", kind: .shape, color: "#00000000", x: 0.2, y: 0.2, w: 0.3, h: 0.3).with { $0.borderColor = "#FF0000"; $0.borderWidth = 0.01 }))
    check(bx.at(384, 300).a > 200 && bx.at(384, 300).r > 200, "outline drawn on the left edge")
    check(bx.at(500, 330).a == 0, "no fill inside")
    // opacity 1 / rotation 0: same bytes as without the wrapper
    let o = render(doc(TitleField(id: "S.Fill", kind: .shape, color: "#336699", x: 0.2, y: 0.2, w: 0.3, h: 0.3)))
    let o2 = render(doc(TitleField(id: "S.Fill", kind: .shape, color: "#336699", x: 0.2, y: 0.2, w: 0.3, h: 0.3).with { $0.opacity = 1; $0.rotation = 0 }))
    check(o.data == o2.data, "default opacity / rotation change nothing")
    // opacity follows the in/out effect: half way through a fade, half opacity multiplies
    let half = render(doc(TitleField(id: "S.Fill", kind: .shape, color: "#FFFFFF", x: 0.2, y: 0.2, w: 0.3, h: 0.3).with { $0.opacity = 0.5 }), anim: 0.5)
    let full = render(doc(TitleField(id: "S.Fill", kind: .shape, color: "#FFFFFF", x: 0.2, y: 0.2, w: 0.3, h: 0.3)), anim: 0.5)
    check(half.at(500, 330).a * 2 > full.at(500, 330).a - 6 && half.at(500, 330).a * 2 < full.at(500, 330).a + 6, "opacity multiplies the effect's alpha: \(half.at(500, 330).a) vs \(full.at(500, 330).a)")

    // every built-in template still renders something (smoke test of the shared drawing code)
    var empty = 0
    for t in TitleTemplate.allCases where t != .liveCaptions && t != .logo && t != .blank {   // (logo = an empty image slot)
        let p = render(TitleDocument(template: t))
        if p.inkCount(x0: 0, x1: 1920, y0: 0, y1: 1080) == 0 { empty += 1; print("  template draws nothing: \(t)") }
    }
    check(empty == 0, "all built-in templates draw")
}

// ---------------------------------------------------------------- 8. snapshots

if let cg = TitleRenderer.thumbnail(lower.document, width: 1280, height: 720, images: TitleImageCache()) {
    writePNG(cg, "title-lowerthird.png")
}

func sheetSnapshot(_ name: String, english: Bool) {
    AppLanguage.english = english
    guard let r = GTImportSample.result() else { check(false, "sample result"); return }
    if english { for it in r.report.items { check(it.text.range(of: "[가-힣]", options: .regularExpression) == nil, "English report has no Korean: \(it.text)") } }
    let size = NSSize(width: 800, height: 700)
    let host = NSHostingView(rootView: GTImportSheet(result: r, save: { _ in }, cancel: {})
        .preferredColorScheme(.dark).background(Color(nsColor: NSColor(white: 0.12, alpha: 1))))
    let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua)
    w.isReleasedWhenClosed = false
    w.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    w.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(1.2))
    host.layoutSubtreeIfNeeded()
    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    } else { check(false, "snapshot rep") }
    w.orderOut(nil)
    AppLanguage.english = false
}

_ = NSApplication.shared
// 3.0.1: In / Out put on a GT Layer (group) reach every field inside it; an element's own effect wins over its group's
do {
    var fs = ["LT1", "LT2", "Score", "Logo"].map { TitleField(id: $0 + ".Text", text: $0, x: 0.1, y: 0.1, w: 0.3, h: 0.1, fontSize: 0.06) }
    let t = GTImporter.AnimTargets(element: ["lt1": 0, "lt2": 1, "score": 2, "logo": 3],
                                   group: ["scorebug": (0, [2, 3]), "inner": (1, [3])])
    let anims = [
        GTAnimation(storyboard: "TransitionIn", kind: "Fly", object: "ScoreBug", delay: 0.2, duration: 0.5, direction: "Bottom"),
        GTAnimation(storyboard: "TransitionIn", kind: "Fade", object: "Logo", delay: 0.4, duration: 0.3),
        GTAnimation(storyboard: "TransitionOut", kind: "Fade", object: "LT1"),
        GTAnimation(storyboard: "TransitionOut", kind: "Fade", object: "LT2", delay: 0.1),
        GTAnimation(storyboard: "TransitionOut", kind: "Fly", object: "ScoreBug", direction: "Bottom"),
        GTAnimation(storyboard: "Continuous", kind: "Blink", object: "Inner"),
    ]
    let n = GTImporter.applyElementAnimations(anims, to: &fs, targets: t)
    let (loops, _) = GTImporter.applyStoryboardExtras(anims, to: &fs, targets: t)
    check(n == 5, "group animations count as applied (\(n))")
    check(fs[2].animIn == TitleAnimation.slideUp.rawValue && abs(fs[2].inDelay - 0.2) < 1e-9, "group In reaches its child: \(fs[2].animIn) \(fs[2].inDelay)")
    check(fs[3].animIn == TitleAnimation.fade.rawValue && abs(fs[3].inDelay - 0.4) < 1e-9, "element's own In wins over its group: \(fs[3].animIn)")
    check(fs[2].animOut == TitleAnimation.slideUp.rawValue && fs[3].animOut == TitleAnimation.slideUp.rawValue, "group Out reaches both children")
    check(fs[0].animOut == TitleAnimation.fade.rawValue && fs[1].animOut == TitleAnimation.fade.rawValue, "LT1 / LT2 Out kept")
    check(loops == 1 && fs[3].animLoop == "blink" && fs[2].animLoop != "blink", "Continuous on an inner group → only its fields loop")
}

// GT Expand / Reveal Direction: the edge the bar grows from, in both render paths, In and Out
do {
    func fx(_ kind: String, _ dir: String) -> String {
        GTImporter.effect(for: GTAnimation(storyboard: "TransitionIn", kind: kind, object: "Bar", direction: dir))
    }
    check(["", "Left", "Right", "Bottom", "Top", "Odd"].map { fx("Expand", $0) }
          == ["wipe", "wipe", "wipeFromRight", "wipeFromBottom", "wipeFromTop", "wipe"], "Expand directions")
    check(fx("Reveal", "right") == "wipeFromRight", "Reveal direction, any case")

    // the original wipe's rectangle is frozen: old projects must look the same
    let box = CGRect(x: 400, y: 300, width: 800, height: 200)
    for e in [0.0, 0.25, 0.5, 1.0] as [CGFloat] {
        check(TitleAnimation.wipe.wipeClip(box, shown: e, H: 1080) == CGRect(x: 400, y: 300 - 1080, width: 800 * e, height: 200 + 2160), "old wipe clip at \(e)")
    }
    // box 400…1200 × 300…500; points near the left, right, top and bottom edges
    func sides(_ p: Pixels) -> [Bool] { [p.at(440, 400), p.at(1160, 400), p.at(800, 320), p.at(800, 480)].map { $0.a > 128 } }
    let expected: [(TitleAnimation, [Bool])] = [      // quarter in (eased 0.156): only the starting edge shows
        (.wipe, [true, false, false, false]), (.wipeFromRight, [false, true, false, false]),
        (.wipeFromTop, [false, false, true, false]), (.wipeFromBottom, [false, false, false, true])]
    for (a, want) in expected {
        var d = TitleDocument(template: .titleCard)
        d.fields = [TitleField(id: "Bar.Fill", kind: .shape, color: "#FFFFFF", x: 400.0 / 1920, y: 300.0 / 1080, w: 800.0 / 1920, h: 200.0 / 1080)]
        d.inOutEffect = a
        check(sides(render(d, anim: 0.25)) == want, "document \(a.rawValue) at 25 %")
        check(sides(render(d, anim: 1)) == [true, true, true, true], "document \(a.rawValue) fully in")
        d.fields[0].animIn = a.rawValue; d.fields[0].animOut = a.rawValue
        d.fields[0].inDuration = 1; d.fields[0].outDuration = 1
        check(sides(render(d, time: TitleClock(t: 0.25, rest: false))) == want, "field \(a.rawValue) In at 25 %")
        check(sides(render(d, time: TitleClock(t: 5, outT: 0.75, rest: false))) == want, "field \(a.rawValue) Out leaves towards its edge")
        let back = try? JSONDecoder().decode(TitleDocument.self, from: JSONEncoder().encode(d))
        check(back == d, "\(a.rawValue) survives JSON")
    }

    // a whole file, right-hand lower third: directions, Out, report
    let xml = """
    <Composition Width="1920" Height="1080">
      <Rectangle Name="Bar" Dimensions="600,70,0" Location="1100,840,0"><Rectangle.Fill><Brush Color="#FFFFFFFF"/></Rectangle.Fill></Rectangle>
      <Rectangle Name="Gate" Dimensions="16,140,0" Location="1700,840,0"><Rectangle.Fill><Brush Color="#FFCC3333"/></Rectangle.Fill></Rectangle>
      <Storyboard><Storyboard.Animations>
        <Expand Object="Gate" Direction="Bottom" Interpolation="CubicEasingIn"/>
        <Expand Object="Bar" Delay="1" Duration="2" Direction="Right"/>
      </Storyboard.Animations></Storyboard>
      <Storyboard Type="TransitionOut"><Storyboard.Animations>
        <Expand Object="Bar" Duration="2" Direction="Right"/><Fly Object="Gate" Delay="2" Direction="TopLeft"/>
      </Storyboard.Animations></Storyboard>
    </Composition>
    """
    if let r = try? GTImporter.convert(GTArchive.readXML(Data(xml.utf8), title: "RL"),
                                       imageFolder: URL(fileURLWithPath: outDir).appendingPathComponent("rl-images")),
       let bar = r.document.fields.first(where: { $0.id == "Bar.Fill" }), let gate = r.document.fields.first(where: { $0.id == "Gate.Fill" }) {
        check(bar.animIn == "wipeFromRight" && bar.animOut == "wipeFromRight" && gate.animIn == "wipeFromBottom", "file directions kept")
        let approx = r.report.items(.approx).map(\.text)
        check(approx.contains { $0.contains("방향") && $0.contains("Gate") && !$0.contains("Bar") }, "only the diagonal Fly is reported as turned")
        check(approx.contains { $0.contains("Interpolation") }, "easing reported")
    } else { check(false, "right-hand lower third imports") }

    // Out unlike In: no longer folded into one document-wide effect
    var fs = [TitleField(id: "Bar.Fill", kind: .shape, x: 0.1, y: 0.1, w: 0.3, h: 0.1)]
    let n = GTImporter.applyElementAnimations([GTAnimation(storyboard: "TransitionIn", kind: "Expand", object: "Bar", direction: "Left"),
                                               GTAnimation(storyboard: "TransitionOut", kind: "Expand", object: "Bar", direction: "Right")],
                                              to: &fs, targets: GTImporter.AnimTargets(element: ["bar": 0]))
    check(n == 2 && fs[0].animIn == "wipe" && fs[0].animOut == "wipeFromRight", "In left, Out right")

    // `Hidden` after another TransitionIn of the same object: the In stays; Outs of different lengths stay different
    var hs = [TitleField(id: "A.Fill", kind: .shape, x: 0.1, y: 0.1, w: 0.3, h: 0.1), TitleField(id: "B.Fill", kind: .shape, x: 0.1, y: 0.3, w: 0.3, h: 0.1)]
    _ = GTImporter.applyElementAnimations([GTAnimation(storyboard: "TransitionIn", kind: "Fade", object: "A", delay: 0.5),
                                           GTAnimation(storyboard: "TransitionIn", kind: "Hidden", object: "A"),
                                           GTAnimation(storyboard: "TransitionOut", kind: "Fade", object: "A", duration: 0.4),
                                           GTAnimation(storyboard: "TransitionOut", kind: "Fade", object: "B", duration: 2)],
                                          to: &hs, targets: GTImporter.AnimTargets(element: ["a": 0, "b": 1]))
    check(hs[0].animIn == "fade" && near(hs[0].inDelay, 0.5), "Hidden beside a Fade: the Fade stays, whatever the order")
    check(near(hs[0].outDuration, 0.4) && near(hs[1].outDuration, 2), "Out lengths kept per element")
}

// Fly comes in from the side the file names, in the document-wide and the per-field path
do {
    func fx(_ dir: String) -> String {
        GTImporter.effect(for: GTAnimation(storyboard: "TransitionIn", kind: "Fly", object: "Bar", direction: dir))
    }
    check(["", "Left", "Right", "Bottom", "Top"].map(fx) == ["slideLeft", "slideLeft", "slideRight", "slideUp", "slideDown"], "Fly directions")
    check(GTImporter.transition([GTAnimation(storyboard: "TransitionIn", kind: "Fly", object: "x", direction: "Right")]).0 == .slideRight
          && GTImporter.transition([GTAnimation(storyboard: "TransitionIn", kind: "Fly", object: "x", direction: "Top")]).0 == .slideDown,
          "Fly directions, document-wide")
    // box 800…1200 × 400…600: a quarter in it is still far out on the side it comes from
    for (a, x, y) in [(TitleAnimation.slideRight, 1850, 500), (.slideDown, 1000, 40)] {
        var d = TitleDocument(template: .titleCard)
        d.fields = [TitleField(id: "Bar.Fill", kind: .shape, color: "#FFFFFF", x: 800.0 / 1920, y: 400.0 / 1080, w: 400.0 / 1920, h: 200.0 / 1080)]
        d.inOutEffect = a
        check(render(d, anim: 0.25).at(x, y).a > 0 && render(d, anim: 0.25).at(1000, 500).a == 0, "document \(a.rawValue) on its way")
        check(render(d, anim: 1).at(1000, 500).a > 200 && render(d, anim: 1).at(x, y).a == 0, "document \(a.rawValue) in place")
        d.fields[0].animIn = a.rawValue; d.fields[0].inDuration = 1
        let p = render(d, time: TitleClock(t: 0.25, rest: false))
        check(p.at(x, y).a > 0 && p.at(1000, 500).a == 0, "field \(a.rawValue) on its way")
    }
}

// TransitionIn `Hidden`: the groups GT does not show at first come in hidden, and the report names them
do {
    let xml = """
    <Composition Width="1920" Height="1080">
      <Layer Name="Hint-Group" Dimensions="1920,1080,0"><Layer.Composition><Composition Width="1920" Height="1080">
        <Rectangle Name="Hint-BG" Dimensions="100,100,0"><Rectangle.Fill><Brush Color="#FFFF0000"/></Rectangle.Fill></Rectangle>
      </Composition></Layer.Composition></Layer>
      <Rectangle Name="Always" Dimensions="100,100,0"><Rectangle.Fill><Brush Color="#FF00FF00"/></Rectangle.Fill></Rectangle>
      <Rectangle Name="Later" Dimensions="100,100,0"><Rectangle.Fill><Brush Color="#FF0000FF"/></Rectangle.Fill></Rectangle>
      <Storyboard><Storyboard.Animations><Hidden Object="Hint-Group"/><Hidden Object="Later"/><Fade Object="Later" Delay="1"/></Storyboard.Animations></Storyboard>
      <Storyboard Type="Page1"><Storyboard.Animations><Zoom Object="Hint-Group"/></Storyboard.Animations></Storyboard>
    </Composition>
    """
    if let r = try? convert(xml) {
        check(field(r.document, "Hint-BG.Fill")?.visible == false, "group hidden at first → hidden")
        check(field(r.document, "Always.Fill")?.visible == true && field(r.document, "Later.Fill")?.visible == true,
              "untouched and later-faded elements stay visible")
        check(r.report.items(.approx).contains { $0.text.contains("Hint-Group") && !$0.text.contains("Later") }, "hidden group named")
    } else { check(false, "hidden groups import") }
}

// what cannot be kept is said, one line per kind
do {
    let xml = """
    <Composition Width="1920" Height="1080">
      <Layer Name="Turned" Dimensions="600,200,0" Rotation="0.3"><Layer.Effects><Blur/></Layer.Effects><Layer.Composition><Composition Width="600" Height="200">
        <TextBlock Name="Slant" Dimensions="300,60,0" Text="a" FontStyle="Italic" FontWeight="Wavy" StrokeThickness="2">
          <TextBlock.Stroke><Brush Type="LinearGradient"><Brush.Stops><GradientStop Color="#FFFF0000"/><GradientStop Position="1" Color="#FF0000FF"/></Brush.Stops></Brush></TextBlock.Stroke>
        </TextBlock>
      </Composition></Layer.Composition></Layer>
      <Rectangle Name="Casts" Dimensions="100,100,0"><Rectangle.Fill><Brush Color="#FF00FF00"/></Rectangle.Fill><Rectangle.Effects><Shadow/></Rectangle.Effects></Rectangle>
      <Storyboard><Storyboard.Animations><Fade Object="Casts"/><Expand Object="Casts"/><Fade Object="Ghost"/></Storyboard.Animations></Storyboard>
      <Storyboard Type="DataChanged"><Storyboard.Animations><Fade Object="Casts"/></Storyboard.Animations></Storyboard>
    </Composition>
    """
    if let r = try? convert(xml) {
        func says(_ key: String, _ name: String) -> Bool { r.report.items.contains { $0.level != .exact && $0.text.contains(key) && $0.text.contains(name) } }
        check(says("Italic", "Slant"), "italic reported")
        check(says("도형·이미지 그림자", "Casts"), "shape shadow reported")
        check(says("그룹 회전", "1"), "layer rotation reported")
        check(says("그룹 효과", "Blur"), "layer effect reported")
        check(says("글꼴 굵기", "Wavy"), "unknown weight reported")
        check(says("외곽선 그라디언트", "Slant"), "gradient stroke reported")
        check(says("대상 요소", "Ghost"), "unmatched animation reported")
        check(says("여러 개", "Casts"), "stacked animations reported")
        check(says("글자에만", "Casts"), "data animation on a shape reported")
    } else { check(false, "leftovers import") }
}

NSApp.setActivationPolicy(.prohibited)
if let data = try? Data(contentsOf: URL(fileURLWithPath: enJSON)), let t = try? JSONDecoder().decode([String: String].self, from: data) {
    AppLanguage.table = t
    sheetSnapshot("sheet-ko.png", english: false)
    sheetSnapshot("sheet-en.png", english: true)
    // the sample's English report really is English (every key is translated)
    AppLanguage.english = true
    check(L("실험적").lowercased() == "experimental" && L("그대로 가져옴") == "Imported as is", "en.json has the sheet strings")
    AppLanguage.english = false
} else {
    print("note: en.json not given, English snapshot skipped")
}

print("gtimport: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
