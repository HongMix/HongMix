import SwiftUI

/// 2.9.4 v2: the four tool windows (AUX video matrix, audio matrix, camera colour match, Stinger settings), each its
/// own window, toggled from the Tools menus with ✓ while open.
@MainActor
final class ToolWindows: ObservableObject {
    static let shared = ToolWindows()
    @Published private(set) var open: Set<String> = []

    struct Item: Identifiable {
        let id: String
        let title: String
        let key: KeyEquivalent
    }
    static var items: [Item] {
        [Item(id: "auxmatrix", title: L("AUX 영상 매트릭스"), key: "a"),
         Item(id: "audiomatrix", title: L("오디오 매트릭스"), key: "u"),
         Item(id: "colormatch", title: L("카메라 색 맞춤"), key: "c"),
         Item(id: "stingers", title: L("Stinger 설정"), key: "s")]
    }
    static let ids: Set<String> = ["auxmatrix", "audiomatrix", "colormatch", "stingers"]

    // counted: a language / skin change rebuilds the content (new onAppear may come before the old onDisappear)
    private var counts: [String: Int] = [:]

    func appeared(_ id: String) {
        counts[id, default: 0] += 1
        open.insert(id)
        if id == "auxmatrix" { UserDefaults.standard.set(true, forKey: AuxMatrixWindow.shownKey) }
    }
    func disappeared(_ id: String) {
        counts[id] = max(0, (counts[id] ?? 0) - 1)
        guard counts[id] == 0 else { return }
        open.remove(id)
        if id == "auxmatrix" { UserDefaults.standard.set(false, forKey: AuxMatrixWindow.shownKey) }
    }
}

private struct ToolSnapshotKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Offscreen snapshots (UISnapshots): tool windows are not counted as open.
    var toolSnapshot: Bool {
        get { self[ToolSnapshotKey.self] }
        set { self[ToolSnapshotKey.self] = newValue }
    }
}

private struct ToolWindowMarker: ViewModifier {
    let id: String
    @Environment(\.toolSnapshot) private var snapshot
    func body(content: Content) -> some View {
        content
            .onAppear { if !snapshot { ToolWindows.shared.appeared(id) } }
            .onDisappear { if !snapshot { ToolWindows.shared.disappeared(id) } }
    }
}

extension View {
    /// Marks a tool window's content: the menus show ✓ while it is open.
    func toolWindow(_ id: String) -> some View { modifier(ToolWindowMarker(id: id)) }
}

/// The four toggles (✓ = open; again = close). `shortcuts` only in the menu bar (one place per key).
struct ToolWindowToggles: View {
    @ObservedObject private var state = ToolWindows.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    var shortcuts = false

    var body: some View {
        ForEach(ToolWindows.items) { item in
            let t = Toggle(item.title, isOn: Binding(
                get: { state.open.contains(item.id) },
                set: { on in if on { openWindow(id: item.id) } else { dismissWindow(id: item.id) } }))
            if shortcuts { t.keyboardShortcut(item.key, modifiers: [.command, .option]) } else { t }
        }
    }
}

// MARK: window size fitted to the content

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A tool window's content in a vertical scroll view whose window is sized to the content's ideal height
/// (so nothing is hidden at the default size), never smaller than that (minimum size), and clamped to the visible
/// screen (then it scrolls). A saved frame is kept unless it is smaller than the minimum. Width: `width` is the
/// default content width, `minWidth` the narrowest that keeps every label whole.
private struct FittedToolWindow<Content: View>: View {
    let width: CGFloat
    let minWidth: CGFloat
    let content: Content
    @Environment(\.toolSnapshot) private var snapshot
    @ViewState private var window: NSWindow?
    @ViewState private var contentHeight: CGFloat = 0
    @ViewState private var minHeight: CGFloat = 0
    @ViewState private var sizedOnce = false

    var body: some View {
        if snapshot {
            content.fixedSize(horizontal: false, vertical: true)
        } else {
            ScrollView(.vertical) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { g in Color.clear.preference(key: ContentHeightKey.self, value: g.size.height) })
            }
            // 2.9.6 (R3): the content's height (clamped to the screen) is the window's minimum through SwiftUI itself.
            // An NSWindow contentMinSize set by hand was replaced by SwiftUI's own (from this frame), so a window
            // could open shorter than its content with the bottom row cut off.
            .frame(minWidth: minWidth, idealWidth: width, maxWidth: .infinity,
                   minHeight: minHeight > 0 ? minHeight : nil, maxHeight: .infinity)
            .onPreferenceChange(ContentHeightKey.self) { h in
                guard abs(h - contentHeight) > 0.5 else { return }
                contentHeight = h
                DispatchQueue.main.async { fit() }
            }
            // 2.9.6 (R3): told when the view is really in its window (WindowGrabber looked once, a run loop turn
            // after creation, and often found no window yet: then nothing fitted it and the restored frame stayed).
            .background(FittedWindowTracker { w in
                window = w
                // SwiftUI applies the scene's default / restored (autosaved) size around the first show: fit again
                // after it, so the content's height wins
                for t in [0.0, 0.15, 0.4, 1.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + t) { fit(initial: true) }
                }
            })
        }
    }

    private func fit(initial: Bool = false) {
        guard let w = window, contentHeight > 0 else { return }
        let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let chrome = max(0, w.frame.height - w.contentLayoutRect.height)
        let maxContentH = max(200, visible.height - chrome)
        let wantH = min(ceil(contentHeight), maxContentH)
        if abs(minHeight - wantH) > 0.5 { minHeight = wantH }
        let wantMinW = min(minWidth, visible.width)
        let cur = w.contentLayoutRect.size
        var size = NSSize(width: max(cur.width, wantMinW), height: max(cur.height, wantH))
        if !sizedOnce && cur.width < width { size.width = min(width, visible.width) }   // first show: the default width
        // opening (first show, and once more after SwiftUI's own default / restored size): exactly the content's
        // height, no empty band. Later the user may make it taller; never shorter than the content.
        if initial || !sizedOnce { size.height = wantH }
        size.height = min(size.height, maxContentH)
        size.width = min(size.width, visible.width)
        sizedOnce = true
        guard abs(size.width - cur.width) > 0.5 || abs(size.height - cur.height) > 0.5
                || !visible.contains(w.frame) else { return }
        var f = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        // keep the top-left corner, then pull the frame onto the visible screen
        f.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - f.height)
        if f.maxX > visible.maxX { f.origin.x = visible.maxX - f.width }
        if f.minX < visible.minX { f.origin.x = visible.minX }
        if f.minY < visible.minY { f.origin.y = visible.minY }
        if f.maxY > visible.maxY { f.origin.y = visible.maxY - f.height }
        w.setFrame(f, display: true, animate: false)
    }
}

/// Calls back each time the view lands in a window (and the window is shown again: SwiftUI keeps the window of a
/// closed `Window` scene, so reopening must fit again).
private struct FittedWindowTracker: NSViewRepresentable {
    let found: (NSWindow) -> Void
    final class Tracker: NSView {
        var found: ((NSWindow) -> Void)?
        private var seen: NSWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let w = window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(shown), name: NSWindow.didBecomeKeyNotification, object: w)
            NotificationCenter.default.addObserver(self, selector: #selector(shown), name: NSWindow.didChangeOcclusionStateNotification, object: w)
            NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: w)
            seen = nil
            report(w)
        }
        @objc private func closed(_ n: Notification) { seen = nil }
        @objc private func shown(_ n: Notification) {
            guard let w = window, w.isVisible else { return }
            if seen !== w { report(w) }
        }
        private func report(_ w: NSWindow) {
            guard w.isVisible || seen == nil else { return }
            if w.isVisible { seen = w }
            found?(w)
        }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
    func makeNSView(context: Context) -> Tracker { let v = Tracker(); v.found = found; return v }
    func updateNSView(_ v: Tracker, context: Context) { v.found = found }
}

extension View {
    /// Wraps a tool window's content: window sized to fit it (see FittedToolWindow).
    func fittedToolWindow(width: CGFloat, minWidth: CGFloat) -> some View {
        FittedToolWindow(width: width, minWidth: minWidth, content: self)
    }
}
