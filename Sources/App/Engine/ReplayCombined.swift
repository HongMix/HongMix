import CoreText
import CoreVideo
import Foundation

/// 3.0.8: Replay cells of a MultiView ("2 large + 4 small": deck A, deck B, CAM 1–4): the names, the running time of day and,
/// for a sub Mac, the coded frame numbers. Render thread.
final class ReplayCombined {
    static let shared = ReplayCombined()

    static func deckLabel(_ c: Int, _ d: ReplayPictureMarks.Deck) -> String {
        let how = d.delay ? (d.held ? "HOLD" : d.live ? "LIVE" : "DELAY") : d.live ? "LIVE" : (d.reverse ? "◀ " : "") + "\(Int((d.speed * 100).rounded())) %" + (d.playing ? "" : " ⏸")
        if let clip = d.clip { return "REPLAY \(c == 0 ? "A" : "B") · \(clip) · \(how)" }
        return "REPLAY \(c == 0 ? "A" : "B") · CAM \(d.camera + 1) · \(how)"
    }

    // A label image is kept per text, so a running clock can't be one. Its digits come in pairs out of one picture, drawn once in the background.
    private struct Digits { let buffer: CVPixelBuffer; let char: CGFloat, height: CGFloat }
    private let lock = NSLock()
    private var digits: [Int: Digits] = [:], drawing: Set<Int> = []

    private func digits(height h: Int) -> Digits? {
        lock.lock(); defer { lock.unlock() }
        if let d = digits[h] { return d }
        if drawing.insert(h).inserted {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self, let d = Self.draw(h) else { return }
                self.lock.lock(); self.digits[h] = d; self.lock.unlock()
            }
        }
        return nil
    }

    /// 00–99 in 10 columns: rows 0–9 with a colon after them, rows 10–19 without.
    private static func draw(_ h: Int) -> Digits? {
        let font = CTFontCreateUIFontForLanguage(.userFixedPitch, CGFloat(h) * 0.78, nil) ?? CTFontCreateWithName("Menlo-Bold" as CFString, CGFloat(h) * 0.78, nil)
        let bold = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, .traitBold, .traitBold) ?? font
        let white = CGColor(red: 1, green: 0.84, blue: 0.04, alpha: 1)
        func line(_ s: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): bold, .init(kCTForegroundColorAttributeName as String): white]))
        }
        let char = CGFloat(CTLineGetTypographicBounds(line("00:"), nil, nil, nil) / 3).rounded(.up), w = Int(char) * 30, tall = h * 20
        guard char > 0, let pool = PixelBufferFactory.makePool(width: w, height: tall, minimumCount: 1), let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        CVPixelBufferLockBaseAddress(pb, []); defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: tall, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0.04, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: tall))
        for n in 0..<200 {
            c.textPosition = CGPoint(x: CGFloat(n % 10) * char * 3, y: CGFloat(tall - (n / 10 + 1) * h) + CGFloat(h) * 0.22)
            CTLineDraw(line(String(format: "%02d", n % 100) + (n < 100 ? ":" : "")), c)
        }
        return Digits(buffer: pb, char: char, height: CGFloat(h))
    }

    /// "HH:MM:SS:FF" in the lower right corner of `cell`.
    func clock(_ text: String, in cell: CGRect, inset: CGFloat) -> [TileSpec] {
        let h = max(12, Int((cell.height * (cell.height > 400 ? 0.06 : 0.1)).rounded()))
        guard let d = digits(height: h) else { return [] }
        let pairs = text.split(separator: ":").compactMap { Int($0) }.filter { (0..<100).contains($0) }
        guard pairs.count == 4 else { return [] }
        var x = (cell.maxX - inset - d.char * 11).rounded(.down)
        let y = (cell.maxY - inset - d.height).rounded(.down)
        return pairs.enumerated().map { i, n in
            let chars: CGFloat = i < 3 ? 3 : 2, k = i < 3 ? n : n + 100
            var p = LayerParams()
            let u0 = CGFloat(k % 10) / 10, uw = chars / 30, v0 = CGFloat(k / 10) / 20
            p.fitMode = 2
            p.zoomX = Float(1 / uw); p.zoomY = 20
            p.panX = Float(0.5 - (u0 + uw / 2)) * 2 * p.zoomX
            p.panY = Float(v0 + 0.025 - 0.5) * 2 * p.zoomY
            defer { x += d.char * chars }
            return TileSpec(buffer: d.buffer, params: p, rect: CGRect(x: x, y: y, width: d.char * chars, height: d.height))
        }
    }

    private var codePool: CVPixelBufferPool?
    /// The frame numbers for the sub Mac, in the black border at the bottom.
    func code(_ m: ReplayPictureMarks, width: Int, height: Int) -> TileSpec? {
        if codePool == nil { codePool = PixelBufferFactory.makePool(width: 960, height: 8) }
        guard let pool = codePool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        if let p = CVPixelBufferGetBaseAddress(pb) {
            ReplayFrameCode(number: m.number, head: m.head, decks: m.decks.map(\.frame)).paint(p, width: 960, height: 8, rowBytes: CVPixelBufferGetBytesPerRow(pb))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        var p = LayerParams()
        p.fitMode = 2
        return TileSpec(buffer: pb, params: p, rect: ReplayFrameCode.rect(width: CGFloat(width), height: CGFloat(height)))
    }
}
