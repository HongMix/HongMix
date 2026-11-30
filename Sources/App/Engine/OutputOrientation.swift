import Foundation
import CoreVideo
import VideoToolbox

/// How an output turns its picture: rotated 0 / 90 / 180 / 270° (clockwise) and mirrored. For a monitor that hangs
/// on its side, a portrait stream or a mirrored teleprompter screen. 90° and 270° make the picture portrait.
struct OutputOrientation: Codable, Equatable, Hashable {
    var rotation = 0           // 0, 90, 180, 270
    var flipH = false          // mirror left ↔ right
    var flipV = false          // mirror top ↕ bottom

    static let rotations = [0, 90, 180, 270]

    var isIdentity: Bool { rotation % 360 == 0 && !flipH && !flipV }
    /// Portrait (width and height swap).
    var swapsSize: Bool { rotation == 90 || rotation == 270 }

    func size(_ w: Int, _ h: Int) -> (Int, Int) { swapsSize ? (h, w) : (w, h) }

    var label: String {
        var parts = rotation == 0 ? [] : ["\(rotation)°"]
        if flipH { parts.append("↔") }
        if flipV { parts.append("↕") }
        return parts.isEmpty ? "0°" : parts.joined(separator: " ")
    }

    init(rotation: Int = 0, flipH: Bool = false, flipV: Bool = false) {
        self.rotation = OutputOrientation.rotations.contains(rotation) ? rotation : 0
        self.flipH = flipH; self.flipV = flipV
    }

    private enum K: String, CodingKey { case rotation, flipH, flipV }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let r = (try? c.decode(Int.self, forKey: .rotation)) ?? 0
        rotation = OutputOrientation.rotations.contains(r) ? r : 0
        flipH = (try? c.decode(Bool.self, forKey: .flipH)) ?? false
        flipV = (try? c.decode(Bool.self, forKey: .flipV)) ?? false
    }
}

/// Turns frames on the GPU (VTPixelRotationSession): one per output, used from the render thread.
final class FrameRotator {
    private(set) var orientation: OutputOrientation
    private var session: VTPixelRotationSession?
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)

    init(_ o: OutputOrientation) {
        orientation = o
        VTPixelRotationSessionCreate(nil, &session)
        guard let s = session else { return }
        let angle: CFString = {
            switch o.rotation {
            case 90: return kVTRotation_CW90
            case 180: return kVTRotation_180
            case 270: return kVTRotation_CCW90
            default: return kVTRotation_0
            }
        }()
        VTSessionSetProperty(s, key: kVTPixelRotationPropertyKey_Rotation, value: angle)
        VTSessionSetProperty(s, key: kVTPixelRotationPropertyKey_FlipHorizontalOrientation, value: o.flipH as CFBoolean)
        VTSessionSetProperty(s, key: kVTPixelRotationPropertyKey_FlipVerticalOrientation, value: o.flipV as CFBoolean)
    }
    deinit { if let s = session { VTPixelRotationSessionInvalidate(s) } }

    /// The turned frame (nil when it failed: the caller skips the frame rather than showing it unturned).
    func apply(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        guard let s = session else { return nil }
        let (w, h) = orientation.size(CVPixelBufferGetWidth(src), CVPixelBufferGetHeight(src))
        if pool == nil || poolSize != (w, h) {
            pool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 6)
            poolSize = (w, h)
        }
        guard let pool, let dst = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        return VTPixelRotationSessionRotateImage(s, src, dst) == noErr ? dst : nil
    }
}
