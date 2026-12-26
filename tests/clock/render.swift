// Renders clock looks to PNG files for a visual check: swiftc ClockFace.swift ClockPainter.swift TitleInk.swift render.swift; ./render <folder>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
let t = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 5, second: 42))!
func render(_ name: String, _ s: ClockSettings, elapsed: Double = 0) {
    let w = 1920, h = 1080
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ClockPainter.paint(ctx, s, ClockFace.reading(s, now: t, elapsed: elapsed), w: CGFloat(w), h: CGFloat(h))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
var a = ClockSettings(); a.hour24 = true; render("digital24", a)
var b = a; b.showDate = true; render("digital-date", b)
var c = a; c.hour24 = false; render("ampm", c)
var d = a; d.style = .studio; d.showDate = true; render("studio", d)
var e = ClockSettings(); e.mode = .countdown; e.countdownSeconds = 60; render("overtime", e, elapsed: 75)
print("rendered")
var f = ClockSettings(); f.hour24 = true; f.style = .studio; f.font = ClockSettings.ledFont; render("studio-led", f)
var g = ClockSettings(); g.hour24 = true; g.font = ClockSettings.ledFont; g.showDate = true; render("digital-led", g)
var h = ClockSettings(); h.hour24 = false; h.style = .studio; render("studio-ampm", h)
