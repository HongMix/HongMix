import Foundation
import CoreGraphics
import CoreText

/// Lays a teleprompter script out for one view (width, text size) and draws a frame of it: CoreText and TitleInk only, so
/// tests/prompter compiles it. The view puts the synced place in the text (PrompterPos) on its reading line;
/// inside a line the place moves on evenly, so scrolling is smooth even though it follows characters.
struct PrompterLayout {
    struct Line {
        let line: CTLine
        let block: Int          // index in the script
        let start: Int          // first character (UTF-16) in its block
        let len: Int
        let y: CGFloat          // top, from the top of the text, downwards
        let header: Bool        // the block's name (operator preview only)
    }
    private(set) var lines: [Line] = []
    private(set) var height: CGFloat = 0
    let advance: CGFloat
    let ascent: CGFloat
    let script: PrompterScript

    /// `fontPx` text size in pixels, `width` text column width, `names` = show each block's name above it.
    init(_ script: PrompterScript, width: CGFloat, fontPx: CGFloat, lineSpacing: Double, color: CGColor, names: Bool,
         cue: CGColor = CGColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)) {
        self.script = script
        let font = CTFontCreateUIFontForLanguage(.system, fontPx, nil) ?? CTFontCreateWithName("Helvetica" as CFString, fontPx, nil)
        let bold = CTFontCreateCopyWithSymbolicTraits(font, fontPx, nil, .traitBold, .traitBold) ?? font
        let small = CTFontCreateCopyWithAttributes(font, fontPx * 0.45, nil, nil)
        advance = fontPx * CGFloat(max(0.8, lineSpacing))
        ascent = CTFontGetAscent(bold)
        var y: CGFloat = 0
        let dim = color.copy(alpha: 0.5) ?? color
        for (bi, b) in script.blocks.enumerated() {
            if bi > 0 { y += advance * 0.6 }        // a gap between blocks
            if names {
                let a = NSAttributedString(string: b.name.uppercased(), attributes: [kCTFontAttributeName as NSAttributedString.Key: small,
                                                                                    kCTForegroundColorAttributeName as NSAttributedString.Key: dim])
                lines.append(Line(line: CTLineCreateWithAttributedString(a), block: bi, start: 0, len: 0, y: y, header: true))
                y += fontPx * 0.7
            }
            let text = b.text as NSString
            let attr = NSMutableAttributedString(string: PrompterCue.display(b.text), attributes: [kCTFontAttributeName as NSAttributedString.Key: bold,
                                                                       kCTForegroundColorAttributeName as NSAttributedString.Key: color])
            for r in PrompterCue.ranges(b.text) {
                attr.addAttribute(kCTForegroundColorAttributeName as NSAttributedString.Key, value: cue, range: NSRange(location: r.lowerBound, length: r.count))
            }
            let ts = CTTypesetterCreateWithAttributedString(attr)
            var start = 0
            if text.length == 0 {
                lines.append(Line(line: CTLineCreateWithAttributedString(attr), block: bi, start: 0, len: 0, y: y, header: false))
                y += advance
            }
            while start < text.length {
                let n = max(1, CTTypesetterSuggestLineBreak(ts, start, Double(max(10, width))))
                let line = CTTypesetterCreateLine(ts, CFRange(location: start, length: n))
                lines.append(Line(line: line, block: bi, start: start, len: n, y: y, header: false))
                y += advance
                start += n
            }
        }
        height = y
    }

    /// The text lines of block `bi` (not its header).
    private func range(of bi: Int) -> Range<Int>? {
        guard let lo = lines.firstIndex(where: { $0.block == bi && !$0.header }) else { return nil }
        let hi = lines[lo...].firstIndex { $0.block != bi } ?? lines.count
        return lo..<hi
    }

    /// Where a place in the text is (from the top of the text).
    func y(_ p: PrompterPos) -> CGFloat {
        guard let bi = script.index(of: p.block), let r = range(of: bi) else { return 0 }
        let c = max(0, p.char)
        let l = lines[r].last { Double($0.start) <= c } ?? lines[r.lowerBound]
        let f = l.len == 0 ? 0 : min(1, (c - Double(l.start)) / Double(l.len))
        return l.y + CGFloat(f) * advance
    }

    /// The place at a height in the text (manual scrolling by pixels); headers and gaps → the next line.
    func pos(atY y: CGFloat) -> PrompterPos? {
        let text = lines.filter { !$0.header }
        guard let first = text.first else { return nil }
        if y <= first.y { return PrompterPos(block: script.blocks[first.block].id, char: 0) }
        for l in text where y < l.y + advance {
            let f = y <= l.y ? 0 : Double((y - l.y) / advance)
            return PrompterPos(block: script.blocks[l.block].id, char: Double(l.start) + f * Double(l.len))
        }
        let last = text[text.count - 1]
        return PrompterPos(block: script.blocks[last.block].id, char: Double(last.start + last.len))
    }

    /// Characters on the line at a place (for "one line back").
    func lineChars(at p: PrompterPos) -> Double {
        guard let bi = script.index(of: p.block), let r = range(of: bi) else { return 40 }
        let l = lines[r].last { Double($0.start) <= p.char } ?? lines[r.lowerBound]
        return Double(max(1, l.len))
    }
}

enum PrompterPainter {
    static func color(_ hex: String, _ fallback: CGColor) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return fallback }
        return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    /// The layout a profile needs for a picture of W×H (the caller caches it per script version and size).
    static func layout(_ s: PrompterScript, _ p: PrompterProfile, W: CGFloat, H: CGFloat, names: Bool) -> PrompterLayout {
        PrompterLayout(s, width: W * CGFloat(min(1, max(0.2, p.width))), fontPx: H * CGFloat(min(0.4, max(0.02, p.fontSize))),
                       lineSpacing: p.lineSpacing, color: color(p.fg, CGColor(gray: 1, alpha: 1)), names: names,
                       cue: color(p.cueColor, CGColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)))
    }

    /// Draws one frame into a bitmap context (origin bottom-left, W×H). `black` empties the picture unless
    /// `operatorView` (the operator keeps seeing the place).
    static func paint(_ ctx: CGContext, W: CGFloat, H: CGFloat, profile p: PrompterProfile, layout: PrompterLayout?,
                      at pos: PrompterPos?, black: Bool, operatorView: Bool = false, labels: (left: String, right: String) = ("LEFT", "RIGHT")) {
        let fg = color(p.fg, CGColor(gray: 1, alpha: 1))
        // Black is black on the glass too (as in the browser views), whatever the profile's background
        ctx.setFillColor(black && !operatorView ? CGColor(gray: 0, alpha: 1) : color(p.bg, CGColor(gray: 0, alpha: 1)))
        TitleInk.paint { ctx.fill(CGRect(x: 0, y: 0, width: W, height: H)) }
        if black && !operatorView { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // y downwards from the top, then the profile's place, rotation, scale and mirroring around the centre
        ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: W / 2 + CGFloat(p.x) * W, y: H / 2 + CGFloat(p.y) * H)
        ctx.rotate(by: CGFloat(p.rotation) * .pi / 180)
        let k = CGFloat(min(4, max(0.1, p.scale)))
        ctx.scaleBy(x: k * (p.mirrorH ? -1 : 1), y: k * (p.mirrorV ? -1 : 1))
        ctx.translateBy(x: -W / 2, y: -H / 2)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        if p.testPattern { return testPattern(ctx, W: W, H: H, fg: fg, labels: labels) }

        let top = H * CGFloat(min(0.45, max(0, p.margin)))
        let readY = H * CGFloat(min(0.95, max(0.05, p.readLine)))
        if let layout, let pos {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: top, width: W, height: H - 2 * top))
            let x0 = W * (1 - CGFloat(min(1, max(0.2, p.width)))) / 2
            let off = readY - layout.y(pos)
            for l in layout.lines {
                let y = l.y + off
                if y > H { break }
                if y + layout.advance < 0 { continue }
                ctx.textPosition = CGPoint(x: x0, y: y + (l.header ? layout.ascent * 0.45 : layout.ascent))
                TitleInk.line(l.line, ctx)
            }
            ctx.restoreGState()
        }
        let mark = fg.copy(alpha: 0.55) ?? fg
        if p.showLine {
            ctx.setFillColor(fg.copy(alpha: 0.25) ?? fg)
            TitleInk.paint { ctx.fill(CGRect(x: 0, y: readY - 1.5, width: W, height: 3)) }
        }
        if p.showMarks {
            // a triangle on each side, pointing at the reading line
            let s = H * 0.03, mid = readY + H * CGFloat(p.fontSize) * 0.5
            ctx.setFillColor(mark)
            for (x, d) in [(CGFloat(4), CGFloat(1)), (W - 4, CGFloat(-1))] {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x, y: mid - s)); ctx.addLine(to: CGPoint(x: x + d * s * 1.4, y: mid)); ctx.addLine(to: CGPoint(x: x, y: mid + s))
                ctx.closePath(); TitleInk.paint { ctx.fillPath() }
            }
        }
        if black {      // operator view while black: the place stays visible, dimmed
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
            TitleInk.paint { ctx.fill(CGRect(x: -W, y: -H, width: 3 * W, height: 3 * H)) }
        }
    }

    /// LEFT / RIGHT with arrows and a centre cross: shows at a glance whether the glass reads the right way round.
    private static func testPattern(_ ctx: CGContext, W: CGFloat, H: CGFloat, fg: CGColor, labels: (left: String, right: String)) {
        ctx.setStrokeColor(fg); ctx.setLineWidth(4)
        TitleInk.paint { ctx.stroke(CGRect(x: 8, y: 8, width: W - 16, height: H - 16)) }
        ctx.move(to: CGPoint(x: W / 2, y: H * 0.4)); ctx.addLine(to: CGPoint(x: W / 2, y: H * 0.6))
        ctx.move(to: CGPoint(x: W * 0.45, y: H / 2)); ctx.addLine(to: CGPoint(x: W * 0.55, y: H / 2)); TitleInk.paint { ctx.strokePath() }
        let font = CTFontCreateUIFontForLanguage(.system, H * 0.12, nil) ?? CTFontCreateWithName("Helvetica" as CFString, H * 0.12, nil)
        for (text, right) in [("← " + labels.left, false), (labels.right + " →", true)] {
            let a = NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key: fg])
            let line = CTLineCreateWithAttributedString(a)
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: right ? W * 0.95 - CGFloat(w) : W * 0.05, y: H / 2 + H * 0.04)
            TitleInk.line(line, ctx)
        }
    }
}
