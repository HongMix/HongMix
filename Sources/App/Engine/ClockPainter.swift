import Foundation
import AppKit

/// Draws a Clock input's picture (ClockInput.swift). AppKit, CoreGraphics and TitleInk only, so tests/clock can render it.
enum ClockPainter {
    /// Draws one frame: background, the studio ring (if chosen), the time and the date.
    static func paint(_ ctx: CGContext, _ s: ClockSettings, _ r: ClockReading, w W: CGFloat, h H: CGFloat) {
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        ctx.clear(full)
        if s.background != "transparent" {
            ctx.setFillColor(color(s.background, fallback: .black).cgColor)
            TitleInk.paint { ctx.fill(full) }
        }
        let ink = color(s.color, fallback: NSColor(red: 1, green: 0.16, blue: 0.12, alpha: 1))
        let gs = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gs
        defer { NSGraphicsContext.restoreGraphicsState() }

        let size = CGFloat(min(1, max(0.2, s.size)))
        var textBox = CGRect(x: W * (1 - size) / 2, y: 0, width: W * size, height: H)
        if s.style == .studio {
            // a ring of 60 dots (lit up to the current second) and 12 hour marks, filling `size` of the height
            let d = H * size
            let c = CGPoint(x: W / 2, y: H / 2)
            let rRing = d / 2 * 0.86, rMarks = d / 2 * 0.76
            let dot = d * 0.022
            for i in 0..<60 {
                let a = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / 60
                let p = CGPoint(x: c.x + cos(a) * rRing, y: c.y + sin(a) * rRing)
                let lit = i <= r.ringSecond
                ctx.setFillColor((lit ? ink : ink.withAlphaComponent(0.28)).cgColor)
                TitleInk.paint { ctx.fillEllipse(in: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)) }
            }
            // a mark at 0, 5, 10 … seconds, inside the ring
            let mark = color(s.markColor, fallback: NSColor(red: 0.36, green: 0.82, blue: 0.18, alpha: 1))
            for i in 0..<12 {
                let a = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / 12
                let p = CGPoint(x: c.x + cos(a) * rMarks, y: c.y + sin(a) * rMarks)
                ctx.setFillColor(mark.cgColor)
                TitleInk.paint { ctx.fillEllipse(in: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)) }
            }
            textBox = CGRect(x: c.x - rMarks * 0.88, y: 0, width: rMarks * 1.76, height: H)
        }
        // the lines: the time (studio clock: hours:minutes, with the seconds smaller below), then the date
        var big = r.main, small: String? = nil
        if s.style == .studio && s.mode == .clock && s.showSeconds, let colon = r.main.lastIndex(of: ":") {
            big = String(r.main[..<colon])
            let rest = String(r.main[r.main.index(after: colon)...])          // "42" or "42 PM"
            small = rest
        }
        let led = s.font == ClockSettings.ledFont
        let font = { (pt: CGFloat) -> NSFont in
            if !s.font.isEmpty, !led, let f = NSFont(name: s.font, size: pt) { return f }
            return NSFont.monospacedDigitSystemFont(ofSize: pt, weight: .semibold)
        }
        let probe = measure(big, pt: 100, led: led, font: font)
        let maxH = H * (s.style == .studio ? (small == nil ? 0.30 : 0.26) : 0.5)
        let pt = min(100 * textBox.width / max(1, probe.width), maxH * 100 / max(1, probe.height))
        let bigSize = measure(big, pt: pt, led: led, font: font)
        let smallPt = pt * 0.5, datePt = max(12, pt * 0.32)
        let smallSize = small.map { measure($0, pt: smallPt, led: led, font: font) } ?? .zero
        let gap = pt * 0.14
        let dateH: CGFloat = r.date == nil ? 0 : datePt * 1.2
        let total = bigSize.height + (small == nil ? 0 : gap + smallSize.height) + (r.date == nil ? 0 : gap + dateH)
        var y = H / 2 + total / 2 - bigSize.height          // top line first (CG: y grows upward)
        draw(big, at: CGPoint(x: W / 2 - bigSize.width / 2, y: y), pt: pt, led: led, font: font, ink: ink, in: ctx)
        if let small {
            y -= gap + smallSize.height
            draw(small, at: CGPoint(x: W / 2 - smallSize.width / 2, y: y), pt: smallPt, led: led, font: font, ink: ink, in: ctx)
        }
        if let date = r.date {
            let dAttrs: [NSAttributedString.Key: Any] = [.font: font(datePt), .foregroundColor: ink.withAlphaComponent(0.85)]
            let ds = (date as NSString).size(withAttributes: dAttrs)
            y -= gap + dateH
            TitleInk.paint { (date as NSString).draw(at: CGPoint(x: W / 2 - ds.width / 2, y: y), withAttributes: dAttrs) }
        }
    }

    // MARK: Text: a font, or LED digits (7 segments) for 0–9 : . + with letters in the system font

    private static func ledWidth(_ ch: Character, pt: CGFloat) -> CGFloat? {
        switch ch {
        case "0"..."9", "+": return pt * 0.6
        case ":": return pt * 0.28
        case ".": return pt * 0.22
        case " ": return pt * 0.3
        default: return nil
        }
    }

    static func measure(_ text: String, pt: CGFloat, led: Bool, font: (CGFloat) -> NSFont) -> CGSize {
        guard led else { return (text as NSString).size(withAttributes: [.font: font(pt)]) }
        var w: CGFloat = 0
        for ch in text {
            if let cw = ledWidth(ch, pt: pt) { w += cw + pt * 0.1 }
            else { w += (String(ch) as NSString).size(withAttributes: [.font: font(pt * 0.8)]).width }
        }
        return CGSize(width: max(0, w - pt * 0.1), height: pt)
    }

    static func draw(_ text: String, at p: CGPoint, pt: CGFloat, led: Bool, font: (CGFloat) -> NSFont, ink: NSColor, in ctx: CGContext) {
        guard led else {
            TitleInk.paint { (text as NSString).draw(at: p, withAttributes: [.font: font(pt), .foregroundColor: ink]) }
            return
        }
        var x = p.x
        ctx.setFillColor(ink.cgColor)
        for ch in text {
            if let cw = ledWidth(ch, pt: pt) {
                drawLED(ch, in: CGRect(x: x, y: p.y, width: cw, height: pt), ctx)
                x += cw + pt * 0.1
            } else {
                let f = font(pt * 0.8)
                let str = String(ch) as NSString
                TitleInk.paint { str.draw(at: CGPoint(x: x, y: p.y), withAttributes: [.font: f, .foregroundColor: ink]) }
                x += str.size(withAttributes: [.font: f]).width
            }
        }
    }

    /// Segments a (top) b (top right) c (bottom right) d (bottom) e (bottom left) f (top left) g (middle).
    private static let segments: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc",
        "8": "abcdefg", "9": "abfgcd",
    ]

    private static func drawLED(_ ch: Character, in r: CGRect, _ ctx: CGContext) {
        let t = r.width * 0.2, g = t * 0.12
        let left = r.minX + t / 2, right = r.maxX - t / 2
        let top = r.maxY - t / 2, mid = r.midY, bottom = r.minY + t / 2
        func hseg(_ x0: CGFloat, _ x1: CGFloat, _ yc: CGFloat) {
            ctx.move(to: CGPoint(x: x0, y: yc)); ctx.addLine(to: CGPoint(x: x0 + t / 2, y: yc + t / 2))
            ctx.addLine(to: CGPoint(x: x1 - t / 2, y: yc + t / 2)); ctx.addLine(to: CGPoint(x: x1, y: yc))
            ctx.addLine(to: CGPoint(x: x1 - t / 2, y: yc - t / 2)); ctx.addLine(to: CGPoint(x: x0 + t / 2, y: yc - t / 2))
            ctx.closePath(); TitleInk.paint { ctx.fillPath() }
        }
        func vseg(_ xc: CGFloat, _ y0: CGFloat, _ y1: CGFloat) {
            ctx.move(to: CGPoint(x: xc, y: y0)); ctx.addLine(to: CGPoint(x: xc + t / 2, y: y0 + t / 2))
            ctx.addLine(to: CGPoint(x: xc + t / 2, y: y1 - t / 2)); ctx.addLine(to: CGPoint(x: xc, y: y1))
            ctx.addLine(to: CGPoint(x: xc - t / 2, y: y1 - t / 2)); ctx.addLine(to: CGPoint(x: xc - t / 2, y: y0 + t / 2))
            ctx.closePath(); TitleInk.paint { ctx.fillPath() }
        }
        switch ch {
        case ":":
            let d = t
            TitleInk.paint { ctx.fill(CGRect(x: r.midX - d / 2, y: r.minY + r.height * 0.28 - d / 2, width: d, height: d)) }
            TitleInk.paint { ctx.fill(CGRect(x: r.midX - d / 2, y: r.minY + r.height * 0.68 - d / 2, width: d, height: d)) }
        case ".":
            TitleInk.paint { ctx.fill(CGRect(x: r.midX - t / 2, y: r.minY, width: t, height: t)) }
        case "+":
            hseg(left + g, right - g, mid)
            vseg(r.midX, mid - (right - left) / 2 + g, mid + (right - left) / 2 - g)
        case " ": break
        default:
            for seg in segments[ch] ?? "" {
                switch seg {
                case "a": hseg(left + g, right - g, top)
                case "g": hseg(left + g, right - g, mid)
                case "d": hseg(left + g, right - g, bottom)
                case "f": vseg(left, mid + g, top - g)
                case "b": vseg(right, mid + g, top - g)
                case "e": vseg(left, bottom + g, mid - g)
                case "c": vseg(right, bottom + g, mid - g)
                default: break
                }
            }
        }
    }

    static func color(_ hex: String, fallback: NSColor) -> NSColor {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return fallback }
        let (r, g, b, a): (UInt64, UInt64, UInt64, UInt64) = h.count == 6
            ? ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF, 255)
            : ((v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
        return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255)
    }
}
