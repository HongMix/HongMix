import CoreGraphics
import Foundation
import ImageIO

/// The pictures on the demo cards: the show's own titles and boxes over stills of its own clips (Resources/demo, small
/// JPEGs in the app), so a card shows the real show in either language before anything is downloaded.
enum DemoCardArt {
    /// Where the stills are; tests/demo points it at the repository.
    nonisolated(unsafe) static var folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("demo", isDirectory: true)

    static func still(_ c: DemoClip) -> CGImage? {
        guard let url = folder?.appendingPathComponent(c.still), let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    static func image(_ show: DemoShow, width: Int = 480, height: Int = 270) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        cg.interpolationQuality = .high
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let images = TitleImageCache()
        func title(_ d: TitleDocument) {
            TitleRenderer.draw(d, in: cg, width: full.width, height: full.height, anim: 1,
                               countdown: TitleInput.formatCountdown(d.countdownSeconds), tickerTime: 5, images: images)
        }
        /// `r`: top-left origin, 0…1 of the picture.
        func rect(_ r: MLRect) -> CGRect {
            CGRect(x: r.x * full.width, y: (1 - r.y - r.h) * full.height, width: r.w * full.width, height: r.h * full.height)
        }
        cg.setFillColor(HexColor.cgColor("#101216")); cg.fill(full)
        if let program = show.input(show.program) {
            switch program.kind {
            case .layout(let l):
                if let b = l.background.inputID, let d = show.input(b)?.document { title(d) }
                if l.scenes.indices.contains(l.scene) {
                    for (k, b) in l.scenes[l.scene].boxes.enumerated() where b.visible {
                        guard let id = l.boxes[k].inputID, let i = show.input(id) else { continue }
                        if let d = i.document { title(d); continue }        // a graphic over the boxes, full frame
                        let r = rect(b.rect), px = full.height / 1080
                        let corner = min(l.boxes[k].radius * px, r.width / 2, r.height / 2)
                        let shape = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
                        cg.saveGState()
                        cg.addPath(shape); cg.clip()
                        picture(i, l.boxes[k], in: r, cg)
                        cg.restoreGState()
                        if l.boxes[k].border > 0 {
                            cg.setStrokeColor(HexColor.cgColor(l.boxes[k].borderColor))
                            cg.setLineWidth(max(1, l.boxes[k].border * px))
                            cg.addPath(shape); cg.strokePath()
                        }
                    }
                }
            case .title(let d): title(d)
            default: picture(program, MLBox(), in: full, cg)
            }
        }
        for o in show.overlays { if let d = show.input(o.input)?.document { title(d) } }
        return cg.makeImage()
    }

    /// The input's still in `r`, framed like the MultiLayout box does it (zoom, pan, fill). No still: a dark box.
    private static func picture(_ i: DemoInput, _ b: MLBox, in r: CGRect, _ cg: CGContext) {
        guard case .clip(let c) = i.kind, let s = still(c) else {
            cg.setFillColor(HexColor.cgColor("#1A1D23")); cg.fill(r)
            return
        }
        let z = max(1, b.zoom), W = Double(s.width), H = Double(s.height), box = Double(r.width / max(1, r.height))
        var w = W / z, h = H / z
        var x = (W - w) / 2 * (1 + b.panX), y = (H - h) / 2 * (1 + b.panY)
        if w / h > box { x += (w - h * box) / 2 * (1 + b.panX); w = h * box } else { y += (h - w / box) / 2 * (1 + b.panY); h = w / box }
        if let part = s.cropping(to: CGRect(x: x, y: y, width: w, height: h)) { cg.draw(part, in: r) }
    }
}
