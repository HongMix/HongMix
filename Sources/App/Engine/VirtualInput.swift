import Foundation
import CoreVideo

/// vMix "Virtual Input": a second input showing the same picture as another input — no second file
/// open, no second decoder. Every frame the original stores is handed to this input's slot as the very
/// same CVPixelBuffer (`VideoSlot.addMirror`), so it costs no decoding or copying.
///
/// It has its own position, crop, colour, key, layers and name, so one camera / clip can appear twice
/// with different framing (e.g. full shot in Program and a cropped close-up as a layer).
/// Playback and sound belong to the original: going on air with a virtual input plays the original's
/// media like a layer does (SwitcherEngine.layerSources), and the virtual input has no audio of its own.
final class VirtualInput: InputSource {
    private(set) weak var source: InputSource?
    /// The original's id — fixed at creation, safe to read from the render thread.
    let originalID: UUID?
    var sourceID: UUID? { originalID }

    /// 3.0.0 Virtual PTZ (VirtualPTZ.swift): the moving box; nil = a plain virtual input. Fixed at creation.
    let ptz: VirtualPTZLive?
    /// Virtual PTZ settings (saved with the input). Main thread.
    @Published var vptz: VirtualPTZConfig? = nil {
        didSet { if vptz != oldValue { VirtualPTZEngine.shared.settingsChanged(self) } }
    }
    /// Auto-follow keeps this box size (set when following starts or the box is resized while following).
    var followWidth: Double?
    /// The last preset recalled or saved (Companion).
    var lastPreset: Int?

    override init(config: InputConfig) {
        originalID = UUID(uuidString: config.virtualOf)
        ptz = config.vptz.map { VirtualPTZLive($0) }
        _vptz = Published(initialValue: config.vptz)
        followWidth = config.vptz?.startFollowWidth
        super.init(config: config)
    }

    override var alphaPremultiplied: Bool { source?.alphaPremultiplied ?? false }

    /// A still screen or NDI source sends nothing new and is still there: so is its virtual input.
    override var linkAlive: Bool { source.map { $0.linkAlive && $0.state != Int32(MC_STATE_ERROR) } ?? false }

    // Virtual PTZ: the box decides zoom and pan wherever the input is drawn (Program, Preview, MultiView, tiles,
    // outputs). A value copy and one short lock: safe on the render thread.
    override var videoAdjust: VideoAdjust {
        guard let p = ptz else { return super.videoAdjust }
        var a = super.videoAdjust
        p.apply(&a)
        return a
    }
    override var airAdjust: VideoAdjust {
        guard let p = ptz else { return super.airAdjust }
        var a = super.airAdjust
        p.apply(&a)
        return a
    }

    override func currentConfig() -> InputConfig {
        var c = super.currentConfig()
        if var v = vptz, let p = ptz {
            v.box = p.peek.resting
            v.followWidth = v.following ? followWidth : nil
            c.vptz = v
        }
        return c
    }

    /// Called by the engine whenever the original may have changed (added, replaced, removed).
    func link(_ s: InputSource?) {
        guard s !== source else { return }
        if let old = source { old.video.removeMirror(video) }
        source = s
        if let s {
            s.video.addMirror(video)
            postStatus(Int32(MC_STATE_RUNNING), Lf("가상 입력 · 원본: %@", s.name))
        } else {
            video.clear()
            postStatus(Int32(MC_STATE_ERROR), L("가상 입력 · 원본 입력이 없습니다"))
        }
    }

    override func stop() { link(nil) }
}
