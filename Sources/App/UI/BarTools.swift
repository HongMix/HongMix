import SwiftUI

/// Tool buttons on the bottom bar: pinned in Turn On Features (⌘N), or left there by "Show used tools on the bottom bar".
@MainActor
enum BarTools {
    nonisolated static let key = "barTools"         // used tools (3.0.2)
    nonisolated static let onKey = "barToolsOn"     // the option, off by default
    nonisolated static let pinKey = "barPins"

    struct Tool: Identifiable {
        let id: String          // window id
        let title: String
        let symbol: String
        let gate: String?       // Settings key of a feature that is off by default: no button while it is off
    }

    /// The seven of 3.0.2 keep their bar names and symbols.
    private static let known: [String: (String, String)] = [
        "ptz": ("PTZ", "video.circle"), "ccu": ("CCU", "camera.aperture"), "talentcue": ("Talent Cue", "text.bubble"),
        "videocue": ("Video Cue", "play.rectangle"), "titledesk": ("H Title Desk", "textformat"),
        "multilayouts": ("MultiLayouts", "square.grid.2x2"), "videocall": ("Remote Guests", "person.2.wave.2"),
    ]
    private static var cache: (language: String, tools: [String: Tool]) = ("", [:])

    /// Every feature with a window of its own.
    private static var all: [String: Tool] {
        let lang = AppLanguage.current.rawValue
        if cache.language != lang || cache.tools.isEmpty {
            var m: [String: Tool] = [:]
            for f in FeatureCenter.all {
                guard let w = f.window else { continue }
                var gate: String?
                if case .gated(let k) = f.kind { gate = k }
                m[w] = Tool(id: w, title: known[w]?.0 ?? f.title, symbol: known[w]?.1 ?? f.icon, gate: gate)
            }
            cache = (lang, m)
        }
        return cache.tools
    }

    static func tools(pins: String, used: String, usedOn: Bool) -> [Tool] {
        let ids = BarToolsRules.shown(pins: pins, used: used, usedOn: usedOn)
        guard !ids.isEmpty else { return [] }
        let all = Self.all
        return ids.compactMap { all[$0] }.filter { t in t.gate.map { UserDefaults.standard.bool(forKey: $0) } ?? true }
    }

    /// A tool was opened from ⋯ Tools on the bottom bar.
    static func use(_ id: String) {
        let d = UserDefaults.standard
        guard d.bool(forKey: onKey) else { return }
        d.set(BarToolsRules.adding(id, to: d.string(forKey: key) ?? ""), forKey: key)
    }

    static func pin(_ id: String) {
        let d = UserDefaults.standard
        d.set(BarToolsRules.adding(id, to: d.string(forKey: pinKey) ?? ""), forKey: pinKey)
    }

    static func remove(_ id: String) {
        let d = UserDefaults.standard
        for k in [pinKey, key] { d.set(BarToolsRules.removing(id, from: d.string(forKey: k) ?? ""), forKey: k) }
    }
}

/// The buttons themselves: same on the bottom bar and in the preview of Turn On Features.
struct BarToolButtons: View {
    @AppStorage(BarTools.pinKey) private var pins = ""
    let tools: [BarTools.Tool]
    var iconOnly = false

    var body: some View {
        ForEach(tools) { t in
            ToolBarWindowButton(title: t.title, symbol: t.symbol, windowID: t.id, help: t.title, iconOnly: iconOnly,
                                marked: BarToolsRules.ids(pins).contains(t.id))
                .contextMenu {
                    if !BarToolsRules.ids(pins).contains(t.id) { Button(L("바에 고정")) { BarTools.pin(t.id) } }
                    Button(L("바에서 제거")) { BarTools.remove(t.id) }
                }
        }
    }
}

/// Turn On Features, top: what the bottom bar looks like now.
struct BarToolsPreview: View {
    @AppStorage(BarTools.key) private var used = ""
    @AppStorage(BarTools.onKey) private var usedOn = false
    @AppStorage(BarTools.pinKey) private var pins = ""
    @AppStorage(GuestCallEngine.enabledKey) private var guests = false          // redrawn when one of these is turned on or off
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeck = false
    @AppStorage(VideohubEngine.enabledKey) private var videohub = false

    var body: some View {
        let _ = (guests, hyperdeck, videohub)
        let tools = BarTools.tools(pins: pins, used: used, usedOn: usedOn)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L("아래 바")).font(.system(size: 12, weight: .bold)).foregroundColor(.secondary).fixedSize()
            WrapLayout(spacing: 6) {
                ToolBarWindowButton(title: "Replay", symbol: "gobackward", windowID: "replay", help: "Replay")
                ToolBarWindowButton(title: "Scopes", symbol: "waveform.path.ecg", windowID: "scopes", help: "Scopes")
                ToolBarWindowButton(title: "MultiView", symbol: "rectangle.split.3x3", windowID: "multiview", help: "MultiView")
                BarToolButtons(tools: tools)
                if tools.isEmpty {
                    Text(L("[고정]을 누르면 그 도구가 여기에 들어갑니다."))
                        .font(.system(size: 11)).foregroundColor(.secondary).frame(height: 30)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

/// The pin of one row in Turn On Features.
struct BarPinButton: View {
    let windowID: String
    @AppStorage(BarTools.key) private var used = ""
    @AppStorage(BarTools.onKey) private var usedOn = false
    @AppStorage(BarTools.pinKey) private var pins = ""

    var body: some View {
        switch BarToolsRules.place(windowID, pins: pins, used: used, usedOn: usedOn) {
        case .fixed:
            Text(L("늘 바에 있음")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize()
        case .none:
            Button { BarTools.pin(windowID) } label: { Label(L("고정"), systemImage: "pin") }
                .controlSize(.small).fixedSize().help(L("메인 창 아래 바에 이 도구 버튼을 넣습니다"))
        case .used:
            Button { BarTools.pin(windowID) } label: { Label(L("사용함"), systemImage: "pin") }
                .controlSize(.small).fixedSize().tint(.accentColor).foregroundColor(.accentColor)
                .help(L("사용한 도구라 아래 바에 있습니다. 누르면 늘 고정합니다"))
        case .pinned:
            Button { BarTools.remove(windowID) } label: { Label(L("고정됨"), systemImage: "pin.fill") }
                .buttonStyle(.borderedProminent).controlSize(.small).fixedSize().help(L("누르면 아래 바에서 뺍니다"))
        }
    }
}

/// Left to right, next line when the row is full; every item at its own size.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    private func place(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var pts: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0, x + z.width > width { x = 0; y += row + spacing; row = 0 }
            pts.append(CGPoint(x: x, y: y))
            x += z.width + spacing; row = max(row, z.height); widest = max(widest, x - spacing)
        }
        return (pts, CGSize(width: widest, height: y + row))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, place(subviews, width: bounds.width).points) {
            s.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading, proposal: .unspecified)
        }
    }
}
