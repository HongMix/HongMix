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
