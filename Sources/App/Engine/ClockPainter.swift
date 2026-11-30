import Foundation
import AppKit

/// Draws a Clock input's picture (ClockInput.swift). AppKit + CoreGraphics only, so tests/clock can render it.
enum ClockPainter {
    /// Draws one frame: background, the studio ring (if chosen), the time and the date.
    static func paint(_ ctx: CGContext, _ s: ClockSettings, _ r: ClockReading, w W: CGFloat, h H: CGFloat) {
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        ctx.clear(full)
        if s.background != "transparent" {
            ctx.setFillColor(color(s.background, fallback: .black).cgColor)
            ctx.fill(full)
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
            let rRing = d / 2 * 0.86, rHours = d / 2 * 0.97
            let dot = d * 0.022
            for i in 0..<60 {
                let a = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / 60
                let p = CGPoint(x: c.x + cos(a) * rRing, y: c.y + sin(a) * rRing)
                let lit = i <= r.ringSecond
                ctx.setFillColor((lit ? ink : ink.withAlphaComponent(0.28)).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot))
            }
            for i in 0..<12 {
                let a = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / 12
                let p = CGPoint(x: c.x + cos(a) * rHours, y: c.y + sin(a) * rHours)
                let m = dot * 1.2
                ctx.setFillColor(ink.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - m / 2, y: p.y - m / 2, width: m, height: m))
            }
            textBox = CGRect(x: c.x - rRing * 0.8, y: 0, width: rRing * 1.6, height: H)
        }
        // the time, as large as fits the box (width) and a third of the height
        let main = r.main
        let font = { (pt: CGFloat) -> NSFont in
            if !s.font.isEmpty, let f = NSFont(name: s.font, size: pt) { return f }
            return NSFont.monospacedDigitSystemFont(ofSize: pt, weight: .semibold)
        }
        let probe = (main as NSString).size(withAttributes: [.font: font(100)])
        let pt = min(100 * textBox.width / max(1, probe.width), H * (s.style == .studio ? 0.30 : 0.5) * 100 / max(1, probe.height))
        let attrs: [NSAttributedString.Key: Any] = [.font: font(pt), .foregroundColor: ink]
        let ts = (main as NSString).size(withAttributes: attrs)
        let dateH: CGFloat = r.date == nil ? 0 : pt * 0.32
        let y = H / 2 - ts.height / 2 + dateH * 0.6
        (main as NSString).draw(at: CGPoint(x: W / 2 - ts.width / 2, y: y), withAttributes: attrs)
        if let date = r.date {
            let dAttrs: [NSAttributedString.Key: Any] = [.font: font(max(12, dateH)), .foregroundColor: ink.withAlphaComponent(0.85)]
            let ds = (date as NSString).size(withAttributes: dAttrs)
            (date as NSString).draw(at: CGPoint(x: W / 2 - ds.width / 2, y: y - ds.height * 1.15), withAttributes: dAttrs)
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
