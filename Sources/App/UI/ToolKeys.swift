import SwiftUI
import AppKit

/// ToolViewer: two tools used the same plain keys (Space, 1–4, arrows). Only the tool clicked last gets them.
/// A tool in its own window (no `viewerTool`) is not affected.
final class ToolKeys: ObservableObject {
    static let shared = ToolKeys()
    @Published private(set) var owner: ToolKind?
    private var shown: [ToolKind] = [], large: ToolKind?, last: ToolKind?

    func update(shown: [ToolKind], large: ToolKind?) {
        self.shown = shown; self.large = large
        apply()
    }

    func clicked(_ t: ToolKind) {
        guard WindowKeys.toolWindow[t.rawValue] != nil else { return }     // a tool without keys doesn't take them
        last = t
        apply()
    }

    func allows(_ tool: ToolKind?) -> Bool { tool == nil || owner == nil || tool == owner }

    private func apply() {
        let o = WindowKeys.owner(shown: shown.map(\.rawValue), clicked: last?.rawValue, large: large?.rawValue)
            .flatMap(ToolKind.init(rawValue:))
        if o != owner { owner = o }
    }
}

private struct ViewerToolKey: EnvironmentKey { static let defaultValue: ToolKind? = nil }
extension EnvironmentValues {
    /// Set on a tool inside the ToolViewer.
    var viewerTool: ToolKind? {
        get { self[ViewerToolKey.self] }
        set { self[ViewerToolKey.self] = newValue }
    }
}

private struct ToolShortcut: ViewModifier {
    @Environment(\.viewerTool) private var tool
    @ObservedObject private var keys = ToolKeys.shared
    let shortcut: KeyboardShortcut
    func body(content: Content) -> some View { content.keyboardShortcut(keys.allows(tool) ? shortcut : nil) }
}

extension View {
    /// `keyboardShortcut` for a tool that can sit in the ToolViewer next to another one with the same key.
    func toolShortcut(_ shortcut: KeyboardShortcut) -> some View { modifier(ToolShortcut(shortcut: shortcut)) }
    func toolShortcut(_ key: KeyEquivalent) -> some View { toolShortcut(KeyboardShortcut(key, modifiers: [])) }
}

/// Notes a click anywhere on a ToolViewer tile (it never takes the click).
struct ToolClickProbe: NSViewRepresentable {
    let tool: ToolKind

    func makeNSView(context: Context) -> Probe { let v = Probe(); v.tool = tool; return v }
    func sizeThatFits(_ p: ProposedViewSize, nsView: Probe, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: Probe, context: Context) { v.tool = tool }

    final class Probe: NSView {
        var tool: ToolKind?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] ev in
                if let self, let t = self.tool, ev.window === self.window,
                   self.bounds.contains(self.convert(ev.locationInWindow, from: nil)) { ToolKeys.shared.clicked(t) }
                return ev
            }
        }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}
