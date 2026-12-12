import Foundation

/// NDI receive health (read-only snapshot of mc_ndi_recv_get_stats). Pure logic, no UI / C imports,
/// so tests/ndihealth can compile it alone. The NDIInput accessor fills it from the C struct.
struct NDIStats: Equatable {
    var active = false
    var connections = 0
    var width = 0, height = 0
    var fpsNum = 0, fpsDen = 0
    var videoFrames: Int64 = 0, videoDropped: Int64 = 0
    var audioFrames: Int64 = 0, audioDropped: Int64 = 0
    var queueVideo = 0, queueAudio = 0
    /// ms since the last video frame, -1 = none yet
    var frameAgeMs: Int64 = -1
    /// ms since the dropped count last rose, -1 = never
    var dropAgeMs: Int64 = -1

    enum Health: Int { case ok = 0, warning = 1, bad = 2 }

    /// Thresholds: red = no connection, or no video frame yet;
    /// yellow = no frame for > 1 s while connected, a drop in the last 10 s, or the last frame is older than 2 frame durations.
    static let staleMs: Int64 = 1000
    static let dropWindowMs: Int64 = 10_000

    var connected: Bool { active && connections > 0 }
    var fps: Double { fpsDen > 0 && fpsNum > 0 ? Double(fpsNum) / Double(fpsDen) : 0 }
    var dropped: Int64 { videoDropped + audioDropped }
    var queued: Int { queueVideo + queueAudio }
    var recentDrops: Bool { dropAgeMs >= 0 && dropAgeMs < Self.dropWindowMs }

    var health: Health {
        if !connected { return .bad }
        if frameAgeMs < 0 { return .bad }
        // 2.8.10: a connected sender that stopped sending (e.g. a still screen capture) is yellow, not red
        if frameAgeMs > Self.staleMs { return .warning }
        if recentDrops { return .warning }
        if fps > 0, Double(frameAgeMs) > 2 * 1000 / fps { return .warning }
        return .ok
    }

    /// "1920×1080 59.94" (empty before the first frame)
    var formatText: String {
        guard width > 0, height > 0 else { return "" }
        let f = fps
        let fs = f <= 0 ? "" : (abs(f.rounded() - f) < 0.005 ? String(format: " %.0f", f) : String(format: " %.2f", f))
        return "\(width)×\(height)\(fs)"
    }
}
