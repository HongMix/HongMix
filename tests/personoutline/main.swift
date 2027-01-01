import CoreGraphics
import CoreImage
import Foundation
// synthetic: a dark person before a white, green and dark wall with a small, too wide mask. 
var bad = 0; func check(_ ok: Bool, _ t: String) { print((ok ? "PASS " : "FAIL ") + t); if !ok { bad += 1 } }
let ctx = CIContext(), ext = CGRect(x: 0, y: 0, width: 1920, height: 1080)
func c(_ r: Double, _ g: Double, _ b: Double) -> CIImage { CIImage(color: CIColor(red: r, green: g, blue: b)) }
/// macOS cancels GPU work of a busy Mac now and then ("Impacting Interactivity"); the picture then stays empty. That is not the
/// outline's doing, so a cancelled picture is drawn again (at most 5 times), and said.
func pixels(_ i: CIImage) -> [UInt8] {
    var d = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
    for n in 1...5 {
        let e: Error? = d.withUnsafeMutableBytes { b in
            let t = CIRenderDestination(bitmapData: b.baseAddress!, width: 1920, height: 1080, bytesPerRow: 7680, format: .RGBA8)
            t.colorSpace = nil
            do { _ = try ctx.startTask(toRender: i, from: ext, to: t, at: .zero).waitUntilCompleted(); return nil } catch { return error }
        }
        guard let e else { return d }
        print("macOS cancelled the drawing (\(n)): \(e.localizedDescription)")
    }
    fatalError("drawing was cancelled 5 times")
}
let body = CGRect(x: 700, y: 0, width: 500, height: 800), arm = CGRect(x: 1190, y: 400, width: 300, height: 90)
func mask(_ grow: CGFloat) -> CIImage {
    let m = c(0.6, 0.6, 0.6).cropped(to: arm).composited(over: c(1, 1, 1).cropped(to: body.insetBy(dx: -grow, dy: -grow))).composited(over: c(0, 0, 0)).cropped(to: ext)
    return CIImage(cgImage: ctx.createCGImage(m.transformed(by: CGAffineTransform(scaleX: 512 / 1920, y: 384 / 1080)), from: CGRect(x: 0, y: 0, width: 512, height: 384))!)
}
for (name, wall) in [("white", (1.0, 1.0, 1.0)), ("green", (0.1, 0.8, 0.2)), ("dark", (0.02, 0.02, 0.02))] {
    let person = wall.0 < 0.05 ? (0.7, 0.55, 0.45) : (0.15, 0.12, 0.1)
    let pic = c(person.0, person.1, person.2).cropped(to: body.union(CGRect(x: 1100, y: 400, width: 390, height: 90)).intersection(body)).composited(over: c(person.0, person.1, person.2).cropped(to: arm)).composited(over: c(wall.0, wall.1, wall.2)).cropped(to: ext)
    let m = mask(6), k = CGAffineTransform(scaleX: 1920 / 512, y: 1080 / 384)
    let old = m.transformed(by: k).clampedToExtent().applyingGaussianBlur(sigma: 2.4).cropped(to: ext)      // 3.0.6 and before
    let o = PersonOutline.make(pic, mask: m, softness: 0.4)
    /// Sum over a row across the outline: how much of the old background is seen; alpha on the arm, the wall, the body.
    func measure(_ picture: CIImage, _ alpha: CIImage) -> (rim: Double, arm: Int, wall: Int, body: Int) {
        let a = pixels(alpha), p = pixels(picture), pure = pixels(c(person.0, person.1, person.2).cropped(to: ext))
        func at(_ x: Int, _ y: Int) -> Int { Int(a[(1079 - y) * 7680 + x * 4]) }
        var sum = 0.0
        for x in 640..<760 {
            let i = (1079 - 200) * 7680 + x * 4
            var far = 0.0
            for q in 0..<3 { far = max(far, abs(Double(p[i + q]) - Double(pure[i + q])) / 255) }
            sum += far * Double(a[i]) / 255
        }
        return (sum, at(1350, 445), at(300, 900), at(950, 300))
    }
    let was = measure(pic, old), new = measure(o.picture, o.alpha)
    check(new.rim < was.rim / 3, "\(name) wall: rim of the old background " + String(format: "%.1f -> %.1f px (at most a third)", was.rim, new.rim))
    check(new.arm >= was.arm, "\(name) wall: a half sure arm is kept at least as well, \(was.arm) -> \(new.arm) of 255")
    check(new.wall == 0, "\(name) wall: empty wall is gone")
    check(new.body == 255, "\(name) wall: the body is solid")
}
let e = PersonOutline.make(c(0.5, 0.5, 0.5).cropped(to: ext), mask: CIImage(cgImage: ctx.createCGImage(c(0, 0, 0).cropped(to: CGRect(x: 0, y: 0, width: 512, height: 384)), from: CGRect(x: 0, y: 0, width: 512, height: 384))!), softness: 0.4)
check(pixels(e.alpha).enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 }, "nobody in the picture: nothing stays")
print(bad == 0 ? "person outline: all passed" : "person outline: \(bad) FAILED"); exit(bad == 0 ? 0 : 1)
