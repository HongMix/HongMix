// Standalone check of output orientation (bash tests/orientation/run.sh): a red pixel in the top-left corner of a
// 8×4 frame must land where a clockwise turn / mirror puts it.
import Foundation
import CoreVideo

enum PixelBufferFactory {        // the app's helper, minimal
    static func makePool(width: Int, height: Int, minimumCount: Int = 3) -> CVPixelBufferPool? {
        var p: CVPixelBufferPool?
        let a: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
                                kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &p); return p
    }
    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? { var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); return b }
}

var failures = 0
func check(_ ok: Bool, _ m: String) { if !ok { failures += 1; print("FAIL: \(m)") } }

func frame() -> CVPixelBuffer {
    let pb = PixelBufferFactory.makeBuffer(pool: PixelBufferFactory.makePool(width: 8, height: 4)!)!
    CVPixelBufferLockBaseAddress(pb, []); let b = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    let st = CVPixelBufferGetBytesPerRow(pb)
    for y in 0..<4 { for x in 0..<8 { let p = b + y * st + x * 4; p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 255 } }
    b[2] = 255   // (0,0) red
    CVPixelBufferUnlockBaseAddress(pb, []); return pb
}
func redAt(_ pb: CVPixelBuffer) -> (Int, Int, Int, Int)? {   // (x, y, w, h)
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), st = CVPixelBufferGetBytesPerRow(pb)
    let b = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h { for x in 0..<w where b[y * st + x * 4 + 2] > 128 { return (x, y, w, h) } }
    return nil
}
func turned(_ o: OutputOrientation) -> (Int, Int, Int, Int)? { FrameRotator(o).apply(frame()).flatMap(redAt) }

check(turned(OutputOrientation())! == (0, 0, 8, 4), "0°: stays top left")
check(turned(OutputOrientation(rotation: 90))! == (3, 0, 4, 8), "90° clockwise: top left → top right, portrait (\(String(describing: turned(OutputOrientation(rotation: 90)))))")
check(turned(OutputOrientation(rotation: 180))! == (7, 3, 8, 4), "180°: bottom right")
check(turned(OutputOrientation(rotation: 270))! == (0, 7, 4, 8), "270°: bottom left, portrait (\(String(describing: turned(OutputOrientation(rotation: 270)))))")
check(turned(OutputOrientation(flipH: true))! == (7, 0, 8, 4), "mirror horizontal: top right")
check(turned(OutputOrientation(flipV: true))! == (0, 3, 8, 4), "mirror vertical: bottom left")
check(OutputOrientation(rotation: 45).rotation == 0, "only 0/90/180/270")
let back = try! JSONDecoder().decode(OutputOrientation.self, from: JSONEncoder().encode(OutputOrientation(rotation: 270, flipH: true)))
check(back == OutputOrientation(rotation: 270, flipH: true), "round trip")
check((try! JSONDecoder().decode(OutputOrientation.self, from: "{}".data(using: .utf8)!)).isIdentity, "missing = unturned")

if failures > 0 { print("orientation: \(failures) failed"); exit(1) }
print("orientation: all checks passed")
