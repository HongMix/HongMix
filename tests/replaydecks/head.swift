// Stubs: only what the deck code touches.
import Foundation
import CoreVideo
import QuartzCore

let MC_STATE_RUNNING = 2
#if !FILES
struct ReplayReturn {}
#endif
typealias AnyCancellable = AnyObject
final class VideoSlot {
    nonisolated(unsafe) static var renderTickID: UInt64 = 0
    private let lock = NSLock()
    private var pb: CVPixelBuffer?
    func ingest(pixelBuffer: CVPixelBuffer) { lock.lock(); pb = pixelBuffer; lock.unlock() }
    func latest() -> CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return pb }
    func clear() { lock.lock(); pb = nil; lock.unlock() }
}
final class TestRing {
    private let lock = NSLock()
    private var d: [Float] = []
    var available: Int { lock.lock(); defer { lock.unlock() }; return d.count / 2 }
    func write(_ p: UnsafePointer<Float>, frames: Int) { lock.lock(); d.append(contentsOf: UnsafeBufferPointer(start: p, count: frames * 2)); lock.unlock() }
    func clear() { lock.lock(); d = []; lock.unlock() }
    func read(_ n: Int) -> [Float] { lock.lock(); defer { lock.unlock() }; let k = min(n * 2, d.count); let r = Array(d[0..<k]); d.removeFirst(k); return r }
}
class InputSource {
    struct Config { var replayChannel = 0 }
    var config = Config()
    let video = VideoSlot(), audio = TestRing()
    func start() {}
    func stop() {}
    func postStatus(_ a: Int32, _ b: String) {}
    func noteAudioFrame() {}
}
enum AppLog { static func info(_ s: String) { print("   log: " + s) } }
enum EncoderLoss { enum Kind { case delay, delaySound }; static func note(_ k: Kind, key: UInt, name: String, lost: Int64) {} }
enum ReplayTrace {
    enum Kind { case pick, hook, show, camStart, camHook, rescue, showB, rescueB, slowTick, early, earlyB, behind }
    static let on = false
    static func note(_ k: Kind, _ v: Int64) {}
}
struct ReplaySettings { static let maxCameras = 4; static func codecKind(_ c: String) -> Int { 0 } }
final class FrameBlender { func blend(_ a: CVPixelBuffer, _ b: CVPixelBuffer, phase: Double, into: CVPixelBuffer) -> Bool { false } }
func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { a.reduce(s) { $0.replacingOccurrences(of: "%@", with: $1, range: $0.range(of: "%@")) } }
final class AIInterpolator { let width = 0, height = 0; func interpolate(_ a: CVPixelBuffer, _ b: CVPixelBuffer, phases: [Float], bgraPool: CVPixelBufferPool) -> [CVPixelBuffer]? { nil } }
enum PixelBufferFactory {
    static func makePool(width: Int, height: Int, minimumCount: Int) -> CVPixelBufferPool? {
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: minimumCount] as CFDictionary,
                                [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height] as CFDictionary, &p)
        return p
    }
    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? { var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); return b }
}
// "decoding": the packet's first bytes are the frame number and the camera
func mc_replay_dec_open_hw(_ kind: Int32) -> OpaquePointer? { OpaquePointer(bitPattern: 1) }
func mc_replay_dec_close(_ d: OpaquePointer) {}
nonisolated(unsafe) let picturePool = PixelBufferFactory.makePool(width: 16, height: 16, minimumCount: 10)!
func number(_ pb: CVPixelBuffer?) -> (frame: Int64, cam: Int64)? {
    guard let pb else { return nil }
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: Int64.self)
    return (p[0], p[1])
}

