import CoreVideo
import Foundation

extension KeyedDecodingContainer {   // test shims for the app's helpers
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
}
enum PixelBufferFactory {
    static func makePool(width: Int, height: Int, minimumCount: Int) -> CVPixelBufferPool? {
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: minimumCount] as CFDictionary, attrs(width, height), &p)
        return p
    }
    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
        return b
    }
    static func attrs(_ w: Int, _ h: Int) -> CFDictionary {
        [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
         kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
    }
}

var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

func picture() -> CVPixelBuffer {
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, PixelBufferFactory.attrs(640, 360), &b)
    CVPixelBufferLockBaseAddress(b!, [])
    memset(CVPixelBufferGetBaseAddress(b!)!, 0x80, CVPixelBufferGetDataSize(b!))
    CVPixelBufferUnlockBaseAddress(b!, [])
    return b!
}
/// Asks every 10 ms, as the render thread does, until `done` (10 s at most: the first run loads the model).
func ask(_ r: BackgroundRemover, _ src: CVPixelBuffer, _ s: BGRemovalSettings, live: Bool = true, raw: inout Int, until done: (CVPixelBuffer) -> Bool) -> CVPixelBuffer? {
    for _ in 0..<1000 {
        if let o = r.frame(for: src, settings: s, live: live) { if done(o) { return o } } else { raw += 1 }
        usleep(10_000)
    }
    return nil
}

let r = BackgroundRemover(), still = picture()
var s = BGRemovalSettings(); s.enabled = true
var raw = 0
guard let first = ask(r, still, s, raw: &raw, until: { _ in true }) else { print("FAIL  no result from Vision on this Mac"); exit(1) }
check(raw > 0, "just switched on: nothing yet (the app shows the source)")
for change in ["softness", "background", "quality"] {
    let before = r.frame(for: still, settings: s) ?? first
    switch change {
    case "softness": s.softness = 0.8
    case "background": s.background = "blur"
    default: s.quality = 1
    }
    raw = 0
    let after = ask(r, still, s, raw: &raw, until: { $0 !== before })
    check(raw == 0, "\(change) changed: never the unprocessed picture (\(raw) times)")
    check(after != nil, "\(change) changed on a still picture: the new result arrives")
}
raw = 0
let old = r.frame(for: still, settings: s)
s.softness = 0.1
check(ask(r, still, s, live: false, raw: &raw, until: { $0 !== old }) != nil && raw == 0, "changed while nobody sees it: arrives too")
if failures > 0 { print("bgremoval: \(failures) FAILED"); exit(1) }
print("bgremoval: all passed")
