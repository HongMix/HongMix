import SwiftUI

/// 3.0.8 Mac link: the main Mac's combined Replay picture (MultiView layout "replay") on the sub Mac.
@MainActor final class ReplayRemotePicture: ObservableObject {
    static let shared = ReplayRemotePicture()
    /// Set by the part that receives it; nil = none comes in.
    @Published var picture: VideoSlot?
    /// Chosen in the settings; without it the operator watches the main Mac's monitor.
    @Published var combined = ReplayMacHooks.setup.watch == .combined

    enum Cell: Equatable { case deck(Int), cam(Int) }
    enum Mode { case mainMonitor, combined(VideoSlot) }
    var mode: Mode { combined ? picture.map { .combined($0) } ?? .mainMonitor : .mainMonitor }

    /// The names and the time are in the main Mac's picture already: this window's own text would lie on top of them.
    var hasLabels: Bool { if case .combined = mode { return true }; return false }

    /// Where a cell is in the whole picture, 0–1.
    static func rect(_ cell: Cell) -> CGRect {
        let r = MultiViewLayoutKind.replay.rects(width: 1, height: 1)
        switch cell {
        case .deck(let c): return r[max(0, min(1, c))]
        case .cam(let k): return r[2 + max(0, min(3, k))]
        }
    }

    /// The picture placed so that only this cell shows in a 16:9 view.
    static func placement(_ cell: Cell) -> VideoAdjust {
        let r = rect(cell), z = Float(1 / r.width)
        var a = VideoAdjust()
        a.zoom = z
        a.panX = (0.5 - Float(r.midX)) * 2 * z
        a.panY = (Float(r.midY) - 0.5) * 2 * z
        a.cropL = Float(r.minX); a.cropR = 1 - Float(r.maxX)
        a.cropT = Float(r.minY); a.cropB = 1 - Float(r.maxY)
        return a
    }

    /// The frame numbers in the picture that is on screen now; nil = none is, or it carries none.
    func shownFrames() -> ReplayFrameCode? {
        guard case .combined(let slot) = mode, let pb = slot.latest() else { return nil }
        return Self.read(pb)
    }

    static func read(_ pb: CVPixelBuffer) -> ReplayFrameCode? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), planar = CVPixelBufferIsPlanar(pb)
        guard let p = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb) else { return nil }
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb), b = p.assumingMemoryBound(to: UInt8.self)
        switch CVPixelBufferGetPixelFormatType(pb) {
        case kCVPixelFormatType_32BGRA: return ReplayFrameCode.read(width: w, height: h) { Int(b[$1 * row + $0 * 4 + 1]) }
        case kCVPixelFormatType_422YpCbCr8: return ReplayFrameCode.read(width: w, height: h) { Int(b[$1 * row + $0 * 2 + 1]) }
        case kCVPixelFormatType_422YpCbCr8_yuvs: return ReplayFrameCode.read(width: w, height: h) { Int(b[$1 * row + $0 * 2]) }
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange:
            return ReplayFrameCode.read(width: w, height: h) { Int(b[$1 * row + $0]) }
        default: return nil
        }
    }
}

/// A picture of the main Mac's Replay in this window: its cell of the combined picture, or where to look for it.
struct ReplayRemoteCell: View {
    @ObservedObject private var remote = ReplayRemotePicture.shared
    let cell: ReplayRemotePicture.Cell
    let fps: Int
    var body: some View {
        if case .combined(let slot) = remote.mode {
            let at = ReplayRemotePicture.placement(cell)
            MonitorView(fps: fps, placement: { at }) { slot.latest() }
        } else {
            VStack(spacing: 6) {
                Image(systemName: remote.combined ? "hourglass" : "display").font(.system(size: 20))
                Text(remote.combined ? L("메인 맥의 화면을 기다리는 중") : L("메인 맥의 모니터를 보세요")).font(.system(size: 12, weight: .semibold))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            }
            .foregroundColor(Color(white: 0.55)).padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Text over a Replay picture, gone while the picture of the main Mac brings its own.
struct ReplayOwnLabel<Content: View>: View {
    @ObservedObject private var remote = ReplayRemotePicture.shared
    let inRemote: Bool
    @ViewBuilder let content: () -> Content
    var body: some View { content().opacity(inRemote && remote.hasLabels ? 0 : 1) }
}

// MARK: - Clips of the other Mac in the CLIP BIN

/// A clip the other Mac recorded, as this Mac's CLIP BIN shows it. The part that copies the files keeps the list.
struct ReplayExtraClip: Identifiable, Equatable {
    enum File: Equatable {
        case coming(Double)             // 0–1
        case here(String)               // "49 MB · HEVC"
        case broken(String)             // why, and what happens next
    }
    enum Action: Equatable { case play(deck: Int), videoCue, delete }
    var id = UUID()
    var name: String, number: Int, camera: Int
    var picture: CGImage?
    var inText: String, outText: String     // time of day, HH:MM:SS:FF
    var seconds: Double
    var made: Date                          // OUT; the list is sorted by it
    var file: File
    var playable: Bool { if case .here = file { return true } else { return false } }
}

@MainActor final class ReplayExtraClips: ObservableObject {
    static let shared = ReplayExtraClips()
    @Published var rows: [ReplayExtraClip] = []
    /// The other Mac's name on the filter and the rows.
    @Published var macName = ""
    var act: ((UUID, ReplayExtraClip.Action) -> Void)?
}
