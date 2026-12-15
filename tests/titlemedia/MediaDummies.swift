import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import ImageIO

/// Dummy media written by the test itself (nothing third-party): an After-Effects-style lower-third movie with alpha
/// (ProRes 4444: bar slides in, holds, slides out, no text), the same as a PNG sequence, a PDF (stand-in for .ai),
/// and PNG art.
enum MediaDummies {
    /// Bar x-offset (fraction of width) at time t for a 2 s clip: in 0–0.5 s, hold, out 1.5–2.0 s.
    static func barOffset(_ t: Double) -> Double {
        if t < 0.5 { return -(1 - t / 0.5) * 0.7 }
        if t < 1.5 { return 0 }
        return -((t - 1.5) / 0.5) * 0.7
    }

    static func drawBar(_ ctx: CGContext, w: Int, h: Int, t: Double) {
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        let x = (0.06 + barOffset(t)) * Double(w)
        // CG y-up: lower third sits near the bottom
        ctx.setFillColor(CGColor(srgbRed: 0.76, green: 0.12, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(x: x, y: Double(h) * 0.12, width: Double(w) * 0.5, height: Double(h) * 0.15))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: x, y: Double(h) * 0.12, width: Double(w) * 0.008, height: Double(h) * 0.15))
    }

    static func writeAlphaMovie(_ url: URL, w: Int = 960, h: Int = 540, fps: Int32 = 30, seconds: Double = 2) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: w, AVVideoHeightKey: h])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * Double(fps))
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { usleep(1000) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            guard let pb else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            drawBar(ctx, w: w, h: h, t: Double(i) / Double(fps))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    static func writePNG(_ img: CGImage, _ url: URL) {
        let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }

    static func writeSequence(_ dir: URL, w: Int = 480, h: Int = 270, fps: Int = 10, seconds: Double = 2) {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<Int(seconds * Double(fps)) {
            drawBar(ctx, w: w, h: h, t: Double(i) / Double(fps))
            writePNG(ctx.makeImage()!, dir.appendingPathComponent(String(format: "lt_%05d.png", i)))
        }
    }

    static func writePNGArt(_ url: URL, w: Int, h: Int) {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 0.8))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: w, height: h))
        writePNG(ctx.makeImage()!, url)
    }

    /// A one-page PDF (what an .ai file carries inside): a box and two lines of real text.
    static func writePDF(_ url: URL) {
        var box = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.15, blue: 0.4, alpha: 1))
        ctx.fill(CGRect(x: 80, y: 80, width: 700, height: 140))
        for (i, s) in ["EVENT 2026", "DAY 1"].enumerated() {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, i == 0 ? 64 : 36, nil)
            let attr = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)])
            ctx.textPosition = CGPoint(x: 110, y: i == 0 ? 150 : 100)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }
}
