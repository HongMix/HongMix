import Foundation
import CoreGraphics
import CoreText
import os

/// CoreGraphics keeps the colours it paints with in one place for the whole process (seen on macOS 27.4). Threads that paint many
/// different colours at the same moment, each into its own picture, get edges in each other's colour: fading titles most of all,
/// standing ones too (g4: a light line down both sides of a box until the next redraw). So only one of them puts paint down at a time.
/// Around the paint only: never reading a picture, a movie frame, laying out text or blurring. Not nested.
/// Linear gradients and pictures don't need it. The render thread never waits for it (`paintIfFree`).
enum TitleInk {
    private static let lock = OSAllocatedUnfairLock()
    private static let waiting = OSAllocatedUnfairLock(initialState: 0)
    static func paint(_ body: () -> Void) {
        if !lock.lockIfAvailable() {
            waiting.withLock { $0 += 1 }
            lock.lock()
            waiting.withLock { $0 -= 1 }
        }
        defer { lock.unlock() }
        body()
    }
    /// Between two long paints: the lock is not fair, whoever takes it again at once keeps the others out.
    private static func letOthers() {
        var n = 0
        while n < 20, waiting.withLock({ $0 }) > 0 { usleep(10); n += 1 }
    }
    /// The first emoji of the process takes 10 ms and more: once at launch, not under the lock of a title on air.
    static func warm() {
        guard let cg = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        for size in [40, 90] as [CGFloat] {
            let font = CTFontCreateWithName("Apple Color Emoji" as CFString, size, nil)
            line(CTLineCreateWithAttributedString(NSAttributedString(string: "😀", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), cg)
        }
    }
    /// Never waits: false = somebody else paints right now, nothing was drawn.
    static func paintIfFree(_ body: () -> Void) -> Bool {
        guard lock.lockIfAvailable() else { return false }
        defer { lock.unlock() }
        body()
        return true
    }
    static func line(_ l: CTLine, _ cg: CGContext) { paint { CTLineDraw(l, cg) } }

    struct Shadow { var offset: CGSize; var blur: CGFloat; var color: CGColor }

    /// A line of text at the text position, with a shadow or glow, `times` over each other: the same bytes as CTLineDraw with the
    /// shadow set, but the blur (milliseconds) stays outside the lock. CoreGraphics gives every font run one shadow, and every
    /// letter its own when the line is an outline, so this goes piece by piece in the same order. An outline's letters are small and many:
    /// each is drawn as ever, blur and all, with the lock free in between.
    static func line(_ l: CTLine, _ cg: CGContext, shadow s: Shadow, outline: Bool, times: Int = 1) {
        let m = cg.ctm, start = cg.textPosition
        let far = 2 * s.blur + max(abs(s.offset.width), abs(s.offset.height)) + 4      // the blur reaches no further
        let own = cg.boundingBoxOfClipPath      // in the text's space (a turned field's own box) and in pixels (a wipe)
        cg.saveGState()
        cg.concatenate(m.inverted())
        let clip = cg.boundingBoxOfClipPath
        cg.restoreGState()
        if clip.isNull || clip.isEmpty { return }
        let straight = (m.b == 0 && m.c == 0) || (m.a == 0 && m.d == 0), one = max(0.001, min(hypot(m.a, m.b), hypot(m.c, m.d)))
        var pieces: [Piece] = []
        for run in CTLineGetGlyphRuns(l) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run), over = reach(run, m, outline)
            // a long ticker: letters far outside are passed over by their place alone (3 sizes of the font for whatever stands out of it)
            var places = [CGPoint](), widths = [CGSize](), wide: CGFloat = 0
            if outline, n > 40 {
                places = [CGPoint](repeating: .zero, count: n); widths = [CGSize](repeating: .zero, count: n)
                CTRunGetPositions(run, CFRange(), &places); CTRunGetAdvances(run, CFRange(), &widths)
                wide = 3 * ((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName].map { CTFontGetSize($0 as! CTFont) } ?? 0)
            }
            for i in 0..<(outline ? n : min(n, 1)) {
                if wide > 0 {
                    let spot = CGRect(x: start.x + places[i].x - wide, y: start.y + places[i].y - wide, width: abs(widths[i].width) + 2 * wide, height: 2 * wide)
                    if !spot.applying(m).insetBy(dx: -far - over, dy: -far - over).intersects(clip) { continue }
                }
                let part = CFRange(location: outline ? i : 0, length: outline ? 1 : 0)
                cg.textPosition = start
                let b = CTRunGetImageBounds(run, cg, part)
                if b.isNull || b.isEmpty { continue }
                let box = b.applying(m).insetBy(dx: -over, dy: -over).integral
                if !box.insetBy(dx: -far, dy: -far).intersects(clip) { continue }
                let more = over / one
                pieces.append(Piece(run: run, part: part, box: box, clear: !outline && (straight || own.contains(b.insetBy(dx: -more, dy: -more)))))
            }
        }
        for _ in 0..<times {
            for i in pieces.indices {
                pieces[i].draw(cg, m, start, s, far: far, clip: clip)
                if times == 1 { pieces[i].picture = nil }
            }
        }
        cg.textPosition = start
    }

    /// How far a letter may stand out of its bounds, in pixels (an outline's sharp corners).
    private static func reach(_ run: CTRun, _ m: CGAffineTransform, _ outline: Bool) -> CGFloat {
        guard outline else { return 2 }
        let a = CTRunGetAttributes(run) as NSDictionary
        let width = abs((a[kCTStrokeWidthAttributeName] as? NSNumber)?.doubleValue ?? 0) / 100
        let size = a[kCTFontAttributeName].map { CTFontGetSize($0 as! CTFont) } ?? 0
        return 2 + size * CGFloat(width) * 5 * max(hypot(m.a, m.b), hypot(m.c, m.d))
    }

    private struct Piece {
        let run: CTRun, part: CFRange, box: CGRect, clear: Bool
        var picture: CGImage? = nil

        private func ink(_ cg: CGContext, _ at: CGPoint) { cg.textPosition = at; CTRunDraw(run, cg, part) }

        /// As ever, blur and all in one go.
        private func whole(_ cg: CGContext, _ at: CGPoint, _ s: Shadow) {
            cg.saveGState()
            cg.setShadow(offset: s.offset, blur: s.blur, color: s.color)
            TitleInk.paint { ink(cg, at) }
            cg.restoreGState()
            TitleInk.letOthers()
        }

        mutating func draw(_ cg: CGContext, _ m: CGAffineTransform, _ at: CGPoint, _ s: Shadow, far: CGFloat, clip: CGRect) {
            if picture == nil && clear && TitleInk.plain(run) && !cut(clip) { picture = letters(m, at) }
            guard let picture else { whole(cg, at, s); return }
            // the picture lies far outside, only its shadow falls here; the letters go on top as ever
            let away = (clip.maxX - box.minX + 4 * far + 1000).rounded(.up)
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: s.offset.width - away, height: s.offset.height), blur: s.blur, color: s.color)
            cg.concatenate(m.inverted())
            cg.interpolationQuality = .none
            cg.draw(picture, in: box.offsetBy(dx: away, dy: 0))
            cg.restoreGState()
            TitleInk.paint { ink(cg, at) }
        }

        /// A clip edge inside a pixel cuts shadow and letters together, so letters that reach one go the old way (a ticker, a wipe).
        private func cut(_ c: CGRect) -> Bool {
            func soft(_ v: CGFloat) -> Bool { abs(v - v.rounded()) > 0.001 }
            return (soft(c.minX) && box.minX < c.minX.rounded(.up)) || (soft(c.maxX) && box.maxX > c.maxX.rounded(.down))
                || (soft(c.minY) && box.minY < c.minY.rounded(.up)) || (soft(c.maxY) && box.maxY > c.maxY.rounded(.down))
        }

        /// The letters on the same pixels, in a picture of their own (32 MB at most).
        private func letters(_ m: CGAffineTransform, _ at: CGPoint) -> CGImage? {
            guard box.width * box.height < 8_000_000,
                  let small = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return nil }
            small.translateBy(x: -box.minX, y: -box.minY)
            small.concatenate(m)
            TitleInk.paint { ink(small, at) }
            return small.makeImage()
        }
    }

    /// Colour letters (emoji) and see-through ones round differently: those go the old way.
    private static func plain(_ run: CTRun) -> Bool {
        let a = CTRunGetAttributes(run) as NSDictionary
        guard let f = a[kCTFontAttributeName], !CTFontGetSymbolicTraits(f as! CTFont).contains(.traitColorGlyphs) else { return false }
        for k in [kCTForegroundColorAttributeName, kCTStrokeColorAttributeName] {
            if let c = a[k], (c as! CGColor).alpha < 1 { return false }
        }
        return true
    }

    /// The same for a block of text laid out in a frame.
    static func frame(_ f: CTFrame, _ cg: CGContext, shadow: Shadow, outline: Bool) {
        let lines = CTFrameGetLines(f) as? [CTLine] ?? []
        guard lines.allSatisfy({ (CTLineGetGlyphRuns($0) as? [CTRun] ?? []).allSatisfy(plain) }) else {
            cg.saveGState()
            cg.setShadow(offset: shadow.offset, blur: shadow.blur, color: shadow.color)
            paint { CTFrameDraw(f, cg) }
            cg.restoreGState()
            return
        }
        var at = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(f, CFRange(location: 0, length: 0), &at)
        let o = CTFrameGetPath(f).boundingBox.origin
        for (l, p) in zip(lines, at) {
            cg.textPosition = CGPoint(x: o.x + p.x, y: o.y + p.y)
            line(l, cg, shadow: shadow, outline: outline)
        }
    }
}
