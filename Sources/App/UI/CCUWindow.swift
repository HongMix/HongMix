import SwiftUI
import AppKit

/// CCU (camera control), 2.9.6 v7: one camera at a time — CAM keys on top, the picture and four scopes on the left
/// two thirds, the panel (paint, exposure, joystick) on the right third. The multi-camera wall is gone (2.9.6):
/// every camera has its key, and the PTZ window keeps pan / tilt / zoom. While the window can't be seen (minimized,
/// hidden, covered, another Space) nothing draws and no camera is polled.
struct CCUWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var ccu = CCUEngine.shared
    /// The window can be seen (not minimized, hidden or fully covered): the picture draws and cameras are polled.
    @ViewState private var windowShown = true
    static let maxTileFPS = 15

    var body: some View {
        CCURCPView(windowShown: windowShown, selectCamera: selectCamera)
            .frame(minWidth: RCPLayout.minWindow.width, minHeight: RCPLayout.minWindow.height)
            .background(CCUKeys(window: self))
            .background(CCUOcclusion { shown in
                guard shown != windowShown else { return }
                windowShown = shown
                if shown { ccu.start(engine) } else { ccu.stop() }
            })
            .onAppear { ccu.start(engine) }
            .onDisappear { ccu.stop() }
            .onChange(of: engine.inputs.map(\.id)) { ccu.refreshCameras(engine) }
    }

    func selectCamera(_ n: Int) {
        let cams = ccu.cameras(engine)
        guard cams.indices.contains(n) else { return }
        ccu.select(cams[n].id)
    }

    func stepCamera(_ d: Int) {
        let cams = ccu.cameras(engine)
        guard !cams.isEmpty else { return }
        let i = ccu.selected.flatMap { s in cams.firstIndex { $0.id == s } } ?? 0
        selectCamera((i + d + cams.count) % cams.count)
    }

    func toggleLock() { ccu.locked.toggle() }
}

/// The camera being controlled: orange in the hardware look (red / green are tally), white otherwise.
private var ccuAccent: Color { AppSkin.isMono ? Color(red: 1.0, green: 0.55, blue: 0.12) : .white }

func ccuSection(_ title: String, reset: (() -> Void)? = nil, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 10) {
        HStack {
            Circle().fill(ccuAccent).frame(width: 5, height: 5)
            Text(title.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(1)
            Spacer()
            if let reset { Button(L("초기화"), action: reset).controlSize(.small) }
        }
        Divider()
        content()
    }
    .padding(10)
    .frame(width: 350, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
}

func ccuReadout(_ t: String) -> some View {
    Text(t).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(ccuAccent)
        .frame(minWidth: 62).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.06), lineWidth: 1))
}

/// A stepped value on the PTZ window's knob: drag up / down (or scroll) moves through the camera's codes.
struct CCUStepKnob: View {
    let codes: [Int]
    let value: Int
    var pixelsPerStep: CGFloat = 12
    let set: (Int) -> Void
    @ViewState private var start: Int?

    var body: some View {
        let i = codes.firstIndex(of: value) ?? 0
        PTZKnobFace(turn: Double(i) / Double(max(1, codes.count - 1)) * 2 - 1)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { v in
                    let s = start ?? i
                    if start == nil { start = i }
                    let n = max(0, min(codes.count - 1, s - Int(v.translation.height / pixelsPerStep)))
                    if codes[n] != value { set(codes[n]) }
                }
                .onEnded { _ in start = nil })
    }
}

/// Keys: 1–9 camera, ←/→ previous / next, L PANEL ACTIVE / LOCKED. Ignored while typing.
private struct CCUKeys: NSViewRepresentable {
    let window: CCUWindow

    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.owner = window; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.owner = window }

    final class KeyView: NSView {
        var owner: CCUWindow?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow, let o = self.owner else { return ev }
                if w.firstResponder is NSText { return ev }
                if !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty { return ev }
                if ShortcutManager.shared.claim(ev) != nil { return ev }     // the operator's shortcut
                if let ch = ev.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) { o.selectCamera(n - 1); return nil }
                switch ev.keyCode {
                case 123: o.stepCamera(-1)
                case 124: o.stepCamera(1)
                case 37: o.toggleLock()       // L: PANEL ACTIVE / LOCKED
                default: return ev
                }
                return nil
            }
        }

        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}

/// Tells the CCU window whether it can be seen: NSWindow occlusion covers minimized, hidden (⌘H), another Space
/// and fully covered. Main thread.
/// Screenshot hook "ccu-shown:on" (UISnapshots): draw even when covered. Test only; off at every launch.
enum CCUSnapshot { nonisolated(unsafe) static var forceShown = false }   // set and read on the main thread

private struct CCUOcclusion: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> WatchView { let v = WatchView(); v.changed = changed; return v }
    func updateNSView(_ v: WatchView, context: Context) { v.changed = changed }

    final class WatchView: NSView {
        var changed: ((Bool) -> Void)?
        private weak var watched: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = watched { NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: w) }
            watched = window
            guard let w = window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(occlusion), name: NSWindow.didChangeOcclusionStateNotification, object: w)
            occlusion()
        }

        @objc private func occlusion() {
            guard let w = watched else { return }
            let shown = (w.occlusionState.contains(.visible) || CCUSnapshot.forceShown) && !w.isMiniaturized
            DispatchQueue.main.async { [weak self] in self?.changed?(shown) }   // not during a SwiftUI update
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
