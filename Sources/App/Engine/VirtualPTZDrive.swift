import Foundation
import QuartzCore

/// What the PTZ Control surface (joystick, zoom fader, W A S D · Q E keys, preset keys) drives: a camera
/// (PTZController) or, 3.0.2 (#150, angeloruggieri), a Virtual PTZ input (VirtualPTZDriver). Main thread.
protocol PTZDrive: AnyObject {
    /// −1…1 each; tilt + = up.
    func move(panSpeed: Double, tiltSpeed: Double)
    func stopMove()
    /// −1…1; + = tele (closer).
    func zoom(_ speed: Double)
    func zoomStop()
    func recallPreset(_ number: Int)
}

extension PTZController: PTZDrive {}

/// 3.0.2 (#150): a Virtual PTZ input driven like a camera. The surface's rates are scaled by the input's Speed
/// and eased in and out over its Smooth time, then sent to VirtualPTZEngine.joystick — the control path only;
/// the box is drawn as before. Speed / Smooth are saved with the input (VirtualPTZConfig.driveSpeed /
/// driveSmooth); the defaults (0.6, 0.3 s) move it the way 3.0.1's joystick and zoom buttons did.
final class VirtualPTZDriver: PTZDrive, ObservableObject {
    static let defaultSpeed = VirtualPTZConfig.defaultDriveSpeed, defaultSmooth = VirtualPTZConfig.defaultDriveSmooth

    private(set) weak var input: VirtualInput?
    private var target = (x: 0.0, y: 0.0, z: 0.0)
    private var cur = (x: 0.0, y: 0.0, z: 0.0)
    private var timer: Timer?
    private var last = 0.0

    init(input: VirtualInput) { self.input = input }
    deinit { timer?.invalidate() }

    func move(panSpeed: Double, tiltSpeed: Double) {
        target.x = clamp(panSpeed); target.y = -clamp(tiltSpeed)      // the box: + y = down
        run()
    }
    func stopMove() { target.x = 0; target.y = 0; run() }
    func zoom(_ speed: Double) { target.z = clamp(speed); run() }
    func zoomStop() { target.z = 0; run() }

    func recallPreset(_ number: Int) {
        guard let v = input, let e = SwitcherEngine.main else { return }
        stopAll()       // as home(): a ramp still easing out sends joystick speeds, which cancel the move
        _ = VirtualPTZEngine.shared.recall(v, preset: number, e: e)
    }

    /// Window closed / input changed: stop at once (no ease).
    func stopAll() {
        target = (0, 0, 0)
        cur = (0, 0, 0)
        timer?.invalidate()
        timer = nil
        send()
    }

    /// Whole picture, eased like the Virtual PTZ window's "Full" (the surface's Home).
    func home() {
        guard let v = input, let e = SwitcherEngine.main else { return }
        stopAll()
        VirtualPTZEngine.shared.setBox(v, VPTZBox(cx: 0.5, cy: 0.5, w: 1), animated: true, e: e)
    }

    private func clamp(_ v: Double) -> Double { v.isFinite ? max(-1, min(1, v)) : 0 }

    private func run() {
        if timer == nil {
            last = CACurrentMediaTime()
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        step()
    }

    /// 30× a second while anything moves: rates ramp toward the surface's over the Smooth time; the engine's own
    /// 0.5 s dead-man stops the box if these calls ever stop coming.
    private func step() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0, now - last))
        last = now
        let smooth = input?.vptz?.driveSmooth ?? Self.defaultSmooth
        let k = smooth > 0.01 ? dt / smooth : 1
        func ramp(_ c: Double, _ t: Double) -> Double { abs(t - c) <= k ? t : c + (t > c ? k : -k) }
        cur = (ramp(cur.x, target.x), ramp(cur.y, target.y), ramp(cur.z, target.z))
        send()
        if cur == (0, 0, 0) && target == (0, 0, 0) {
            timer?.invalidate()
            timer = nil
        }
    }

    private func send() {
        guard let v = input, let e = SwitcherEngine.main else { return }
        let s = v.vptz?.driveSpeed ?? Self.defaultSpeed
        // pan / tilt: at the default speed a full push = 3.0.1's full joystick; zoom: a full push = its ± buttons
        VirtualPTZEngine.shared.joystick(v, x: cur.x * s / Self.defaultSpeed, y: cur.y * s / Self.defaultSpeed,
                                         z: cur.z * s, e: e)
    }
}
