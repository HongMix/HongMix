import AppKit
import SwiftUI

/// 3.0.2: quitting finishes the files on other threads while the main thread waits. It waits here in short steps, so
/// "Finishing your recordings" is drawn and the pointer does not turn into the beach ball.
/// Between the steps only events are taken (and thrown away), in a run loop mode of our own: no timer, no main-queue block, no
/// API command runs, so nothing can start again while the files close. What is closed, and in which order, is not decided here.
enum QuitScreen {
    private static let mode = RunLoop.Mode("HongMixQuit")
    private static var began: CFTimeInterval = 0
    private static var panel: NSPanel?
    private static var longest: CFTimeInterval = 0
    private static var told: CFTimeInterval = 0
    static var says = false         // recordings are being finished (not only a stream or the replay buffer)
    /// Everything together: the files 12 s (longer while they are still written, or the disk sleeps: EncoderLoss.wait), then the replay
    /// buffer with what is left (at least 3 s).
    static let limit = 15.0
    static var left: Double { began == 0 ? limit : max(0, limit - (CACurrentMediaTime() - began)) }

    /// `work` ends by itself (it knows its deadline); the extra second is only for one that does not.
    static func wait(_ what: String, atMost seconds: Double, _ work: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0), start = CACurrentMediaTime()
        if began == 0 { began = start }
        DispatchQueue.global(qos: .userInitiated).async { work(); done.signal() }
        guard Thread.isMainThread else { _ = done.wait(timeout: .now() + seconds + 1); return }
        var last = start
        while done.wait(timeout: .now() + 0.03) == .timedOut {
            let now = CACurrentMediaTime()
            longest = max(longest, now - last); last = now
            if now - start > seconds + 1 { AppLog.error("Quit: \(what) did not end in \(Int(seconds)) s, not waiting"); break }
            if says, now - began > 0.3 { MainActor.assumeIsolated { show() } }
            if panel != nil, now - began > 3, now - told > 0.5 {
                told = now
                var stalled: Int32 = 0
                let left = mc_output_finishing(nil, &stalled)
                let text = stalled >= 5000 ? L("디스크가 응답하지 않습니다. 최대 1분쯤 기다립니다.")
                                           : Lf("%@ 남음. 디스크에 쓰는 동안 최대 10분 기다립니다.", OutputConfig.bytesText(left))
                if left > 0 || stalled >= 5000 { MainActor.assumeIsolated { (panel?.contentView as? QuitPanelView)?.say(text) } }
            }
            while NSApp.nextEvent(matching: .any, until: .distantPast, inMode: mode, dequeue: true) != nil {}
            CATransaction.flush()
        }
        AppLog.info(String(format: "Quit: %@ took %.0f ms (since the start %.0f ms), panel %@, longest pause %.0f ms", what, (CACurrentMediaTime() - start) * 1000,
                           (CACurrentMediaTime() - began) * 1000, panel != nil ? "shown" : "not shown", longest * 1000))
    }

    @MainActor private static func show() {
        guard panel == nil, !NSApp.isHidden else { return }
        let v = QuitPanelView()
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: QuitPanelView.size), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.isReleasedWhenClosed = false
        p.level = .modalPanel
        p.contentView = v
        if let f = (SwitcherCloseButton.switcher?.screen ?? NSScreen.main)?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.midX - QuitPanelView.size.width / 2, y: f.midY))
        }
        panel = p
        p.orderFrontRegardless()
        p.displayIfNeeded()
        CATransaction.flush()
    }
}

/// Plain AppKit and a layer animation: it turns in the window server, whatever the app is busy with.
final class QuitPanelView: NSView {
    nonisolated static let size = NSSize(width: 340, height: 92)
    private let s = NSTextField(wrappingLabelWithString: L("잠시만 기다려 주세요. 최대 15초쯤 걸립니다."))
    func say(_ text: String) { s.stringValue = text; displayIfNeeded() }
    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let ring = CAShapeLayer(), r = NSRect(x: 22, y: 32, width: 28, height: 28)
        ring.frame = r
        ring.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 24, height: 24), transform: nil)
        ring.fillColor = nil; ring.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        ring.lineWidth = 3; ring.lineCap = .round; ring.strokeEnd = 0.7
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0; turn.toValue = -2 * Double.pi; turn.duration = 1; turn.repeatCount = .infinity
        ring.add(turn, forKey: "turn")
        layer?.addSublayer(ring)
        let t = NSTextField(labelWithString: L("녹화를 마무리하고 있습니다"))
        t.font = .systemFont(ofSize: 14, weight: .semibold); t.textColor = .white
        s.font = .systemFont(ofSize: 12); s.textColor = NSColor(white: 0.78, alpha: 1); s.isSelectable = false
        t.frame = NSRect(x: 66, y: 50, width: 260, height: 20); s.frame = NSRect(x: 66, y: 14, width: 260, height: 34)
        addSubview(t); addSubview(s)
    }
    required init?(coder: NSCoder) { nil }
}

struct QuitPanelPicture: NSViewRepresentable {      // API SnapshotView
    func makeNSView(context: Context) -> QuitPanelView { QuitPanelView() }
    func updateNSView(_ v: QuitPanelView, context: Context) {}
}
