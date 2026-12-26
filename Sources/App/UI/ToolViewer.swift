import SwiftUI
import AppKit

/// Window "ToolViewer": a MultiView for tool windows, meant for the operator's second screen. Up to four tools
/// side by side (1 = full, 2 = side by side, 3 = one large + two, 4 = 2×2), each fully operable. Double-click a
/// tool's title bar to show it large, with the other tools in a strip below and a 2×2 key to go back.
/// The choice is kept on this Mac (it belongs to the workstation, not to a project).
enum ToolKind: String, CaseIterable, Identifiable {
    case videoCue, talentCue, audioMixer, videoCall, multiLayouts, replay, scopes, ptz, rundown, prompter, macros
    var id: String { rawValue }
    /// The tools to pick from: Remote Guests only with its option on (Settings › General).
    static var offered: [ToolKind] {
        allCases.filter { $0 != .videoCall || UserDefaults.standard.bool(forKey: GuestCallEngine.enabledKey) }
    }

    var title: String {
        switch self {
        case .videoCue: return "Video Cue"
        case .talentCue: return "Talent Cue"
        case .audioMixer: return "Audio Mixer"
        case .videoCall: return "Remote Guests"
        case .multiLayouts: return "MultiLayouts"
        case .replay: return "Replay"
        case .scopes: return "Scopes"
        case .ptz: return "PTZ"
        case .rundown: return "Rundown"
        case .prompter: return "Teleprompter"
        case .macros: return "Macro Panel"
        }
    }

    var symbol: String {
        switch self {
        case .videoCue: return "play.rectangle.on.rectangle"
        case .talentCue: return "timer"
        case .audioMixer: return "slider.vertical.3"
        case .videoCall: return "phone.connection"
        case .multiLayouts: return "rectangle.3.group"
        case .replay: return "gobackward"
        case .scopes: return "waveform.path.ecg"
        case .ptz: return "camera.metering.center.weighted"
        case .rundown: return "list.bullet.rectangle"
        case .prompter: return "text.alignleft"
        case .macros: return "square.grid.3x3.fill"
        }
    }

    /// The size the tool is designed for; a smaller tile shows it scaled down (still fully operable).
    var designSize: CGSize {
        switch self {
        case .videoCue: return CGSize(width: 1300, height: 640)
        case .talentCue: return CGSize(width: 980, height: 640)
        case .audioMixer: return CGSize(width: 520, height: 460)
        case .videoCall: return CGSize(width: 1000, height: 600)
        case .multiLayouts: return CGSize(width: 1280, height: 720)
        case .replay: return CGSize(width: 1200, height: 820)
        case .scopes: return CGSize(width: 900, height: 460)
        case .ptz: return CGSize(width: 680, height: 560)
        case .rundown: return CGSize(width: 920, height: 520)
        case .prompter: return CGSize(width: 1200, height: 760)
        case .macros: return CGSize(width: 900, height: 560)
        }
    }

    @ViewBuilder func view(_ engine: SwitcherEngine) -> some View {
        switch self {
        case .videoCue: VideoCueWindow()
        case .talentCue: TalentCueWindow()
        case .audioMixer: ToolAudioMixer()
        case .videoCall: GuestCallWindow()
        case .multiLayouts: MultiLayoutWindow()
        case .replay: ReplayView()
        case .scopes: ScopesView(extra: true)
        case .ptz: PTZControlWindow()
        case .rundown: RundownView(rundown: engine.rundown)
        case .prompter: PrompterWindow()
        case .macros: MacroPanelWindow()
        }
    }
}

/// API (Companion / Stream Deck): the ToolViewer… functions. The open ToolViewer window listens via `remote`.
enum ToolViewerAPI {
    static let toolsKey = "toolViewerTools"
    enum Command { case large(ToolKind?), fullScreen }
    static var remote: ((Command) -> Void)?

    /// "videoCue", "Video Cue", "videocue" → .videoCue
    static func tool(_ s: String) -> ToolKind? {
        let k = s.replacingOccurrences(of: " ", with: "").lowercased()
        return ToolKind.allCases.first { $0.rawValue.lowercased() == k || $0.title.replacingOccurrences(of: " ", with: "").lowercased() == k }
    }

    static func api(_ fn: String, _ value: String) -> String? {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { api(fn, value) } }
        let v = value.trimmingCharacters(in: .whitespaces)
        switch fn {
        case "toolviewertools":         // Value = up to four tools, e.g. videoCue,audioMixer,videoCall,talentCue
            let names = v.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var tools: [ToolKind] = []
            for n in names {
                guard let t = tool(n) else { return "Unknown tool: \(n) (\(ToolKind.allCases.map(\.rawValue).joined(separator: ", ")))" }
                if !tools.contains(t) { tools.append(t) }
            }
            guard tools.count <= 4 else { return "At most 4 tools" }
            UserDefaults.standard.set(tools.map(\.rawValue).joined(separator: ","), forKey: toolsKey)
        case "toolviewerlarge":         // Value = tool name or place 1…4 (empty = back to the grid)
            guard let r = remote else { return "ToolViewer not open (OpenWindow Value=toolviewer)" }
            if v.isEmpty { r(.large(nil)); return nil }
            let shown = (UserDefaults.standard.string(forKey: toolsKey) ?? "").split(separator: ",").compactMap { ToolKind(rawValue: String($0)) }
                .filter(ToolKind.offered.contains)
            guard let t = apiInt(v).flatMap({ shown.indices.contains($0 - 1) ? shown[$0 - 1] : nil }) ?? tool(v), shown.contains(t) else {
                return "Tool not in the ToolViewer: \(v)"
            }
            r(.large(t))
        case "toolviewergrid":
            guard let r = remote else { return "ToolViewer not open (OpenWindow Value=toolviewer)" }
            r(.large(nil))
        case "toolviewerfullscreen":    // toggles full screen
            guard let r = remote else { return "ToolViewer not open (OpenWindow Value=toolviewer)" }
            r(.fullScreen)
        default: return "Unknown function"
        }
        return nil
    }
}

struct ToolViewer: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(ToolViewerAPI.toolsKey) private var stored = "videoCue,talentCue,audioMixer,videoCall"
    @ViewState private var focus: ToolKind? = nil
    @ObservedObject private var keys = ToolKeys.shared
    /// Tiles built so far on first open: one heavy tool per main-thread turn instead of all four in one ~1 s block.
    @ViewState private var staged: Int
    /// `staged: 4` builds every tile at once (offscreen snapshots, where no task runs).
    init(staged: Int = 0) { _staged = ViewState(wrappedValue: staged) }

    /// Remote Guests only with its option on (the default list has it: off, the other tools fill the screen).
    private var tools: [ToolKind] {
        let offered = ToolKind.offered
        return Array(stored.split(separator: ",").compactMap { ToolKind(rawValue: String($0)) }.filter(offered.contains).prefix(4))
    }
    private func save(_ t: [ToolKind]) { stored = t.map(\.rawValue).joined(separator: ",") }

    var body: some View {
        VStack(spacing: 0) {
            if tools.isEmpty {
                VStack(spacing: 12) {
                    Text(L("ToolViewer에 보여줄 도구를 고르세요 (최대 4개).")).foregroundColor(.secondary)
                    addMenu
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let f = focus, tools.contains(f) {
                tile(f)
                strip(f)
            } else {
                grid
            }
        }
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
        .background(WindowAccessor { w in
            // full screen on a second display: its own space, also from the green button
            w.collectionBehavior.insert(.fullScreenPrimary)
            window = w
        })
        .task {
            while staged < 4 {
                staged += 1
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
        .onAppear {
            ToolViewerAPI.remote = { [focus = $focus, window = $window] cmd in
                switch cmd {
                case .large(let t): focus.wrappedValue = t
                case .fullScreen: window.wrappedValue?.toggleFullScreen(nil)
                }
            }
        }
        .onChange(of: tools, initial: true) { _, t in keys.update(shown: t, large: focus) }
        .onChange(of: focus) { _, f in keys.update(shown: tools, large: f) }
        .onDisappear { ToolViewerAPI.remote = nil; keys.update(shown: [], large: nil) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { window?.toggleFullScreen(nil) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right.rectangle")
                }
                .keyboardShortcut("f", modifiers: [.command, .control])
                .help(L("전체 화면 (⌃⌘F)"))
            }
        }
        .frame(minWidth: 800, minHeight: 500)
    }
    @ViewState private var window: NSWindow? = nil

    // MARK: Layouts

    @ViewBuilder private var grid: some View {
        let t = tools
        switch t.count {
        case 1: tile(t[0])
        case 2: HStack(spacing: 2) { tile(t[0]); tile(t[1]) }
        case 3:
            VStack(spacing: 2) {
                tile(t[0])
                HStack(spacing: 2) { tile(t[1]); tile(t[2]) }
            }
        default:
            VStack(spacing: 2) {
                HStack(spacing: 2) { tile(t[0]); tile(t[1]) }
                HStack(spacing: 2) { tile(t[2]); tile(t[3]) }
            }
        }
    }

    /// Large view: the other tools as keys below, and back to the grid.
    private func strip(_ f: ToolKind) -> some View {
        HStack(spacing: 6) {
            ForEach(tools.filter { $0 != f }) { t in
                Button { focus = t } label: { Label(t.title, systemImage: t.symbol).frame(minWidth: 130) }
                    .cueKey()
                    .help(L("이 도구를 크게"))
            }
            Spacer()
            Button { focus = nil } label: { Label(gridName, systemImage: "square.grid.2x2") }
                .cueKey(Theme.accent, prominent: true)
                .keyboardShortcut(.escape, modifiers: [.command])
        }
        .padding(8)
        .background(Color.black.opacity(0.35))
    }

    private var gridName: String {
        switch tools.count { case 1: return "1"; case 2: return "1×2"; case 3: return "1+2"; default: return "2×2" }
    }

    // MARK: One tool

    private func tile(_ t: ToolKind) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: t.symbol)
                Text(t.title).font(.system(size: 12, weight: .bold))
                if tools.count > 1 && keys.owner == t {
                    // which tool Space, the digits and the arrows go to
                    Label(L("키 입력"), systemImage: "keyboard").font(.system(size: 10, weight: .bold))
                        .foregroundColor(Theme.accent).fixedSize()
                        .help(L("Space, 숫자, 화살표 키는 마지막으로 누른 도구가 받습니다"))
                }
                Spacer()
                Menu {
                    Section(L("이 자리에 보여줄 도구")) {
                        ForEach(ToolKind.offered.filter { $0 == t || !tools.contains($0) }) { k in
                            Button(k.title) { replace(t, with: k) }
                        }
                    }
                    Divider()
                    if tools.count < 4 { addMenuItems }
                    Button(L("이 도구 빼기"), role: .destructive) { remove(t) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                if focus == t {
                    Button { focus = nil } label: { Image(systemName: "square.grid.2x2") }.buttonStyle(.borderless)
                        .help(L("격자로 돌아가기"))
                } else if tools.count > 1 {
                    Button { focus = t } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.borderless)
                        .help(L("크게 (제목 막대 더블클릭)"))
                }
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(Color.black.opacity(0.4))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if tools.count > 1 { focus = focus == t ? nil : t } }
            if (tools.firstIndex(of: t) ?? 0) < staged {
                // 2.9.6 (246): each tool in its own hosting view. In one view graph, building the next tool and every
                // meter tick laid out all the tools again: opening the ToolViewer held the main thread 450–650 ms
                // under load (UI stall gate 500 ms). Isolated, a stage costs only its own tool.
                IsolatedHost(id: t) { ScaledTool(kind: t).environment(engine).environment(\.viewerTool, t) }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 3)
            .stroke(tools.count > 1 && keys.owner == t ? Theme.accent : Color.white.opacity(0.12), lineWidth: 1))
        .background(ToolClickProbe(tool: t))
    }

    @ViewBuilder private var addMenuItems: some View {
        Menu(L("도구 추가")) {
            ForEach(ToolKind.offered.filter { !tools.contains($0) }) { k in
                Button(k.title) { save(tools + [k]) }
            }
        }
    }

    private var addMenu: some View {
        Menu { ForEach(ToolKind.offered.filter { !tools.contains($0) }) { k in Button(k.title) { save(tools + [k]) } } }
            label: { Label(L("도구 추가"), systemImage: "plus") }
            .fixedSize()
    }

    private func replace(_ old: ToolKind, with new: ToolKind) {
        save(tools.map { $0 == old ? new : $0 })
        if focus == old { focus = new }
    }

    private func remove(_ t: ToolKind) {
        save(tools.filter { $0 != t })
        if focus == t { focus = nil }
    }
}

/// A tool laid out at (at least) its design size and scaled down to fit the tile, so nothing is cut off and
/// every control still works.
private struct ScaledTool: View {
    @Environment(SwitcherEngine.self) var engine
    let kind: ToolKind

    var body: some View {
        GeometryReader { geo in
            let d = kind.designSize
            let s = min(1, geo.size.width / d.width, geo.size.height / d.height)
            let w = geo.size.width / s, h = geo.size.height / s
            kind.view(engine)
                .frame(width: w, height: h)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
        }
    }
}

/// Hands the hosting NSWindow to SwiftUI code (full screen for the ToolViewer).
private struct WindowAccessor: NSViewRepresentable {
    let found: (NSWindow) -> Void
    init(_ found: @escaping (NSWindow) -> Void) { self.found = found }
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { found(w) } }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// The mixer inside the ToolViewer: the same panel as the Audio Mixer window, but it leaves the mixer docked in
/// the main window (the separate window undocks it).
private struct ToolAudioMixer: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var sheet: SheetRequest? = nil
    @AppStorage("audioInputStripsCollapsed") private var collapsed = false
    var body: some View {
        AudioMixerPanel(sheet: $sheet, inputStripsCollapsed: $collapsed)
            .sheet(item: $sheet) { req in SheetRequestView(req: req, sheet: $sheet).environment(engine) }
    }
}
