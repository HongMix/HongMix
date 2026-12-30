import SwiftUI
import AppKit

/// Main window, bottom row: inputs | module columns (the audio mixer is one of them), with draggable dividers.
/// Widths come from BottomRowWidths (ModuleLayout.swift): the inputs take the rest, then the modules shrink,
/// then the audio mixer, then the row scrolls sideways.
struct BottomRow: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @Binding var sheet: SheetRequest?
    @Binding var audioInputStripsCollapsed: Bool
    /// The mixer's automatic width (just wide enough for its strips).
    let autoMixerWidth: CGFloat
    let inputDockLeft: Bool
    @ViewState private var dragStart: Double? = nil
    /// The column being dragged and its width: kept here until the drag ends, so a drag redraws only this row,
    /// not every view that reads the engine's layout (the whole main window).
    @ViewState private var dragging: (id: UUID, width: Double)? = nil

    /// Inputs never get narrower than about two tiles (plus the category bar).
    static let inputsMin = 380.0
    static let dockedInputs = 290.0

    private var mixerMin: Double { audioInputStripsCollapsed ? 250 : 340 }

    private func column(_ m: ModuleConfig, maxSide: Double) -> BottomRowWidths.Column {
        var m = m
        if let d = dragging, d.id == m.id { m.width = d.width; m.auto = false }
        if m.kind == .audioMixer {
            let want = m.auto ? Double(autoMixerWidth) : m.width
            return .init(want: min(maxSide, max(mixerMin, want)), min: mixerMin, last: true)
        }
        return .init(want: min(m.width, maxSide), min: m.kind.minWidth)
    }

    var body: some View {
        GeometryReader { geo in
            let total = Double(geo.size.width)
            let layout = engine.bottomLayout
            let maxSide = max(mixerMin, total * 0.6)
            let w = BottomRowWidths.solve(total: total, inputsMin: inputDockLeft ? Self.dockedInputs : Self.inputsMin,
                                          modules: layout.modules.map { column($0, maxSide: maxSide) },
                                          inputsFixed: inputDockLeft ? Self.dockedInputs : nil)
            let row = HStack(spacing: 0) {
                InputGrid(sheet: $sheet)
                    .frame(width: CGFloat(w.inputs))
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                if inputDockLeft { Spacer(minLength: 0) }
                ForEach(Array(layout.modules.enumerated()), id: \.element.id) { i, m in
                    ColumnDivider(
                        help: m.kind == .audioMixer ? L("드래그해서 오디오 믹서 너비 조절 · 더블클릭 = 자동 · 우클릭 = 메뉴")
                                                     : L("드래그해서 모듈 너비 조절 · 더블클릭 = 기본 너비 · 우클릭 = 메뉴"),
                        changed: { dx in
                            if dragStart == nil { dragStart = w.modules[i] }
                            let v = min(maxSide, max(column(m, maxSide: maxSide).min, (dragStart ?? m.width) - dx))
                            dragging = (m.id, v)
                        },
                        ended: {
                            if let d = dragging { engine.bottomLayout.update(d.id) { $0.width = d.width; $0.auto = false } }
                            dragStart = nil; dragging = nil
                        },
                        reset: {
                            engine.bottomLayout.update(m.id) { if $0.kind == .audioMixer { $0.auto = true } else { $0.width = $0.kind.defaultWidth } }
                        },
                        menu: ModuleMenuBuilder(module: m, index: i, count: layout.modules.count, engine: engine))
                        .zIndex(1)      // above a neighbour that is wider than its column (the mixer), which would take its clicks
                    Group {
                        if m.kind == .audioMixer {
                            AudioMixerPanel(sheet: $sheet, inputStripsCollapsed: $audioInputStripsCollapsed,
                                            onPopOut: { openWindow(id: "audiomixer") },
                                            module: ModuleMenuBuilder(module: m, index: i, count: layout.modules.count, engine: engine))
                                .background(Color.black.opacity(0.12))
                        } else {
                            ModuleColumn(module: m, index: i, count: layout.modules.count)
                        }
                    }
                    .frame(width: CGFloat(w.modules[i]))
                    .frame(maxHeight: .infinity)
                    .clipped()
                }
            }
            if w.contentWidth > total + 0.5 {
                ScrollView(.horizontal) { row.frame(width: CGFloat(w.contentWidth), height: geo.size.height) }
            } else {
                row.frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .clipped()
    }
}

/// The items of a column's menu (its header's ⋯ and a right-click on the divider to its left).
struct ModuleMenuBuilder {
    let module: ModuleConfig
    let index: Int
    let count: Int
    let engine: SwitcherEngine

    func items() -> [(title: String, enabled: Bool, action: () -> Void)] {
        let id = module.id, e = engine
        var out: [(String, Bool, () -> Void)] = [
            (L("왼쪽으로"), index > 0, { e.bottomLayout.move(id, by: -1) }),
            (L("오른쪽으로"), index < count - 1, { e.bottomLayout.move(id, by: 1) }),
        ]
        if module.kind == .audioMixer {
            out.append((L("오디오 믹서 너비 자동"), !module.auto, { e.bottomLayout.update(id) { $0.auto = true } }))
            out.append((L("오디오 믹서 숨기기"), true, { e.bottomLayout.remove(id) }))
        } else {
            out.append((L("모듈 닫기"), true, { e.bottomLayout.remove(id) }))
        }
        return out
    }
}

/// A 7-point wide divider between columns, as an AppKit view: drag sideways, double-click to reset, right-click for
/// the column's menu. (A SwiftUI drag gesture here did not get the mouse reliably.)
struct ColumnDivider: NSViewRepresentable {
    let help: String
    let changed: (Double) -> Void
    let ended: () -> Void
    let reset: () -> Void
    let menu: ModuleMenuBuilder

    func makeNSView(context: Context) -> DividerView { DividerView() }

    func updateNSView(_ v: DividerView, context: Context) {
        v.changed = changed; v.ended = ended; v.reset = reset; v.menuItems = menu.items
        v.toolTip = help
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DividerView, context: Context) -> CGSize? {
        CGSize(width: BottomRowWidths.divider, height: proposal.height ?? 100)
    }

    final class DividerView: NSView {
        var changed: (Double) -> Void = { _ in }
        var ended: () -> Void = {}
        var reset: () -> Void = {}
        var menuItems: () -> [(title: String, enabled: Bool, action: () -> Void)] = { [] }
        private var startX: CGFloat?
        private var actions: [() -> Void] = []

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // drag right away, also in an inactive window
        // the resize cursor via a tracking area: a cursor rect alone was overruled by the SwiftUI host view
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved,
                                                                   .activeAlways, .inVisibleRect], owner: self))
        }
        override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
        override func mouseEntered(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
        override func mouseMoved(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
        override func mouseExited(with event: NSEvent) { if startX == nil { NSCursor.arrow.set() } }

        override func draw(_ dirty: NSRect) {
            NSColor.black.setFill()
            NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
            NSColor.white.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 1.5, y: bounds.midY - 20, width: 3, height: 40), xRadius: 1.5, yRadius: 1.5).fill()
        }

        override func mouseDown(with e: NSEvent) {
            if e.clickCount >= 2 { startX = nil; reset(); return }
            startX = e.locationInWindow.x
        }
        override func mouseDragged(with e: NSEvent) {
            NSCursor.resizeLeftRight.set()
            guard let s = startX else { return }
            // window points → this view's points (Window › Zoom scales the frame, not the bounds)
            let k = bounds.width > 0 ? max(0.1, convert(bounds, to: nil).width / bounds.width) : 1
            changed(Double((e.locationInWindow.x - s) / k))
        }
        override func mouseUp(with e: NSEvent) {
            if startX != nil { ended() }
            startX = nil
            // mouseExited is ignored while dragging: let go off the bar → back to the arrow
            if !bounds.contains(convert(e.locationInWindow, from: nil)) { NSCursor.arrow.set() }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let m = NSMenu()
            actions = []
            for item in menuItems() {
                let mi = NSMenuItem(title: item.title, action: item.enabled ? #selector(run(_:)) : nil, keyEquivalent: "")
                mi.target = self
                mi.tag = actions.count
                mi.isEnabled = item.enabled
                actions.append(item.action)
                m.addItem(mi)
            }
            m.autoenablesItems = false
            return m
        }
        @objc private func run(_ sender: NSMenuItem) { if actions.indices.contains(sender.tag) { actions[sender.tag]() } }
    }
}

/// One module column: a header (name, move, open as window, close) and the module's controls.
struct ModuleColumn: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    let module: ModuleConfig
    let index: Int
    let count: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: module.kind.symbol).font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                Text(module.kind.title).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Menu {
                    ForEach(Array(ModuleMenuBuilder(module: module, index: index, count: count, engine: engine).items().enumerated()), id: \.offset) { _, item in
                        Button(item.title, action: item.action).disabled(!item.enabled)
                    }
                    Divider()
                    Button(L("창으로 열기")) { openWindowForModule() }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 11))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L("모듈 메뉴"))
                Button { openWindowForModule() } label: {
                    Image(systemName: "macwindow").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help(L("창으로 열기 (설정 · 편집)"))
                Button { engine.bottomLayout.remove(module.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.borderless)
                .help(L("모듈 닫기"))
            }
            .padding(.horizontal, 8).frame(height: 26)
            .contentShape(Rectangle())
            .contextMenu {      // right-click on the title: move / close
                ForEach(Array(ModuleMenuBuilder(module: module, index: index, count: count, engine: engine).items().enumerated()), id: \.offset) { _, item in
                    Button(item.title, action: item.action).disabled(!item.enabled)
                }
            }
            Divider().overlay(Color.black.opacity(0.35))
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.black.opacity(0.12))
    }

    @ViewBuilder private var content: some View {
        switch module.kind {
        case .videoCue: VideoCueModule()
        case .talentCue: TalentCueModule()
        case .scoreboard: ScoreboardModule(module: module)
        case .replay: ReplayModule()
        case .ptz: PTZModule(module: module)
        case .prompter: PrompterModule()
        case .audioPlayer: AudioPlayerModule()
        case .macros: MacroPanelModule(module: module)
        default:
            Text(L("곧 제공됩니다")).font(.caption).foregroundColor(.secondary).padding()
        }
    }

    private func openWindowForModule() {
        switch module.kind {
        case .videoCue: openWindow(id: "videocue")
        case .talentCue: openWindow(id: "talentcue")
        case .replay: openWindow(id: "replay")
        case .ptz: openWindow(id: "ptz")
        case .prompter: openWindow(id: "prompter")
        case .audioPlayer: openWindow(id: "audioplayer")
        case .macros: openWindow(id: "macros")
        case .scoreboard, .audioMixer: break
        }
    }
}

/// "+ Module" items: the input row's header and View › Modules.
struct ModuleMenuItems: View {
    let engine: SwitcherEngine

    var body: some View {
        ForEach(ModuleKind.allCases.filter(\.available)) { k in
            if k.allowsSeveral {
                Button { engine.bottomLayout.add(k) } label: { Label(k.title, systemImage: k.symbol) }
            } else {
                // once-only modules: a checkmark, choosing it again closes it
                Toggle(isOn: Binding(get: { !engine.bottomLayout.canAdd(k) }, set: { _ in engine.bottomLayout.toggle(k) })) {
                    Label(k.title, systemImage: k.symbol)
                }
            }
        }
        Divider()
        Button(L("이 배치를 새 프로젝트의 기본으로")) { engine.bottomLayout.saveAsDefault() }
    }
}

// MARK: - Video Cue module

/// Compact Video Cue control: playlist tabs, now / remaining / next, big cue rows with play-pause, GO, ◀ ▶, STOP.
/// Adding, grouping, reordering and settings stay in the Video Cue window (nothing moves by accident live).
struct VideoCueModule: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var player = 1

    var body: some View {
        let n = min(player, CuePlayerPicker.count(engine))
        VStack(spacing: 0) {
            CuePlayerPicker(player: $player).padding(.horizontal, 6).padding(.top, 6)
            VideoCueModuleBody(cue: VideoCueEngine.player(n)).id(n)
        }
    }
}

private struct VideoCueModuleBody: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var cue: VideoCueEngine

    var body: some View {
        VStack(spacing: 6) {
            if cue.allLists.count > 1 { tabs }
            nowNext
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(cue.list.cues.enumerated()), id: \.element.id) { i, c in
                            if let g = groupStart(i) { groupHeader(g) }
                            row(i, c).id(c.id)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .onChange(of: cue.selected) { _, s in
                    if cue.list.cues.indices.contains(s) { withAnimation { proxy.scrollTo(cue.list.cues[s].id, anchor: .center) } }
                }
            }
            keys
        }
        .padding(.vertical, 6)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(0..<cue.allLists.count, id: \.self) { k in
                    Button { cue.showList(k) } label: {
                        Text(cue.listName(k)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 8).frame(height: 22)
                            .replayKey(k == cue.shown ? Theme.accent : ReplayKey.neutral, radius: Theme.radius)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var nowNext: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(cue.liveCue?.displayName ?? "—").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Ticker(every: cue.liveCue == nil ? 3600 : 0.1) { _ in   // still when nothing plays
                    Text(cue.remaining.map { "−" + VideoCuePlayerWindow.clock($0) } ?? VideoCuePlayerWindow.clock(0))
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                        .foregroundColor(cue.remaining.map { $0 < 10 ? Theme.live : .white } ?? Color.white.opacity(0.18))
                }
            }
            HStack(spacing: 6) {
                Text(L("다음")).textCase(.uppercase).font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                Text(cue.list.cues.indices.contains(cue.selected) ? cue.list.cues[cue.selected].displayName : "—")
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.preview).lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
    }

    /// The group that starts at cue `i` (a header row above it).
    private func groupStart(_ i: Int) -> CueGroup? {
        guard let g = cue.list.cues[i].group, i == 0 || cue.list.cues[i - 1].group != g else { return nil }
        return cue.list.groups?.first { $0.id == g }
    }

    private func groupHeader(_ g: CueGroup) -> some View {
        HStack(spacing: 6) {
            Button { cue.goGroup(g.id) } label: {
                Image(systemName: "play.fill").font(.system(size: 9)).foregroundColor(.white).frame(width: 22, height: 18)
                    .replayKey(HexColor.parse(g.color).map { Color(red: $0.0, green: $0.1, blue: $0.2) } ?? ReplayKey.neutral, radius: 3)
            }
            .buttonStyle(.plain)
            .help(L("그룹 재생"))
            Text(g.name).font(.system(size: 11, weight: .bold)).lineLimit(1)
            Spacer()
        }
        .padding(.top, 4)
    }

    private func row(_ i: Int, _ c: VideoCue) -> some View {
        let live = cue.liveIndex == i
        let next = cue.selected == i
        let pausable = live && c.kind != .still && cue.liveRunning
        return HStack(spacing: 6) {
            Button {
                if pausable { cue.togglePause() } else { cue.select(i); cue.go() }
            } label: {
                Image(systemName: pausable ? (cue.livePaused ? "play.fill" : "pause.fill") : "play.fill")
                    .font(.system(size: 13)).foregroundColor(live ? .white : Color(red: 0.80, green: 0.83, blue: 1.0))
                    .frame(width: 34, height: 28)
                    .replayKey(live && cue.livePaused ? Theme.accent : ReplayKey.neutral, radius: Theme.radius)
            }
            .buttonStyle(.plain)
            CueThumb(path: c.path, symbol: c.kind == .video ? "film" : c.kind == .still ? "photo" : "music.note", height: 28)
            Text("\(i + 1)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundColor(.secondary)
                .frame(width: 22, alignment: .trailing)
            Text(c.displayName).font(.system(size: 12, weight: live ? .bold : .regular)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(live ? Theme.live.opacity(0.55) : (next ? Theme.preview.opacity(0.22) : Color.white.opacity(0.04))))
        .contentShape(Rectangle())
        .onTapGesture { engine.readyVideoCue(cue, i) }
    }

    private var keys: some View {
        HStack(spacing: 6) {
            Button { cue.go() } label: {
                Text("GO").font(.system(size: 18, weight: .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .replayKey(Theme.quickPlay, radius: Theme.radius)
            }
            .buttonStyle(.plain)
            .disabled(!cue.list.cues.indices.contains(cue.selected))
            small("chevron.up", L("이전 큐 선택")) { cue.previous() }
            small("chevron.down", L("다음 큐 선택")) { cue.next() }
            Button { cue.stop() } label: {
                Text("STOP").font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                    .frame(width: 54, height: 36).replayKey(ReplayKey.neutral, radius: Theme.radius)
            }
            .buttonStyle(.plain)
            .help(L("현재 큐를 페이드아웃"))
        }
        .padding(.horizontal, 6)
    }

    private func small(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                .frame(width: 34, height: 36).replayKey(ReplayKey.neutral, radius: Theme.radius)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Shared bits

extension Color {
    /// "#RRGGBB" / "#RRGGBBAA" (nil when not a colour).
    init?(moduleHex s: String) {
        guard let c = HexColor.parse(s) else { return nil }
        self.init(.sRGB, red: Double(c.0), green: Double(c.1), blue: Double(c.2), opacity: Double(c.3))
    }
}

/// A module key: dark rounded button with white text (as GO / STOP in the Video Cue module).
private struct ModuleKey: View {
    let title: String
    var fill: Color = ReplayKey.neutral
    var height: CGFloat = 30
    var size: CGFloat = 12
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: size, weight: .heavy)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: height).replayKey(fill, radius: Theme.radius)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Talent Cue module

/// Compact Talent Cue control: preview, quick message (Enter = show), prepared messages (click = show, again =
/// hide), the timer in its phase colour with start/pause, reset, ±1 min and presets, blackout. Typing messages
/// ahead, the look and the moderator link stay in the Talent Cue window.
struct TalentCueModule: View {
    @ObservedObject private var cue = TalentCue.shared
    @ViewState private var quick = ""

    var body: some View {
        VStack(spacing: 6) {
            TalentDisplayView(cue: cue)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Color.white.opacity(0.2)))
            timer
            HStack(spacing: 6) {
                TextField("", text: $quick, prompt: Text(L("빠른 메시지 (Enter = 표시)")))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let m = cue.addMessage(quick) { cue.show(m.id); quick = "" }
                    }
                if cue.liveMessageID != nil {
                    Button { cue.hideMessage() } label: { Image(systemName: "eye.slash") }
                        .buttonStyle(.borderless).help(L("메시지 숨기기"))
                }
            }
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(cue.messages) { m in
                        let live = cue.liveMessageID == m.id
                        Button { live ? cue.hideMessage() : cue.show(m.id) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(Color(moduleHex: m.color) ?? .white).frame(width: 8, height: 8)
                                Text(m.text).font(.system(size: 12, weight: live ? .bold : .regular)).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if live { Image(systemName: "eye.fill").font(.system(size: 10)) }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(live ? Theme.live.opacity(0.55) : Color.white.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ModuleKey(title: cue.blackout ? L("블랙아웃 해제") : L("블랙아웃"), fill: cue.blackout ? Theme.live : ReplayKey.neutral) {
                cue.blackout.toggle()
            }
        }
        .padding(8)
    }

    private var timer: some View {
        VStack(spacing: 5) {
            TalentTimerReadout(cue: cue)
            HStack(spacing: 5) {
                ModuleKey(title: cue.timer.running ? L("일시정지") : L("시작"),
                          fill: cue.timer.running ? Theme.accent : Theme.quickPlay) {
                    cue.timer.running ? cue.pauseTimer() : cue.startTimer()
                }
                ModuleKey(title: L("리셋")) { cue.resetTimer() }
                ModuleKey(title: "−1′") { cue.timer.add(seconds: -60) }
                ModuleKey(title: "+1′") { cue.timer.add(seconds: 60) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 4)], spacing: 4) {
                ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { m in
                    ModuleKey(title: "\(m)′", height: 22, size: 11) { cue.setTimer(seconds: Double(m * 60)) }
                }
            }
        }
    }
}

private struct TalentTimerReadout: View {
    @ObservedObject var cue: TalentCue
    var body: some View {
        Ticker(every: cue.timer.running ? 0.25 : 3600) { ctx in   // a stopped timer doesn't change
            let t = cue.timer
            let phase = t.phase(at: ctx.date)
            let c: String = phase == .normal ? cue.settings.colorNormal : phase == .warning ? cue.settings.colorWarning : cue.settings.colorCritical
            Text(TalentTimer.format(t.displaySeconds(at: ctx.date)))
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .foregroundColor(t.running || t.elapsed(at: ctx.date) > 0 ? (Color(moduleHex: c) ?? .white) : Color.white.opacity(0.35))
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Scoreboard module

/// One scoreboard title: team names, scores with − / + (steps per module), period, game clock, reset.
/// Pick the title in the module (titles with ScoreA / ScoreB fields first).
struct ScoreboardModule: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var clocks = ScoreboardClocks.shared
    let module: ModuleConfig
    @ViewState private var clockEntry = ""

    private var titles: [TitleInput] { engine.inputs.compactMap { $0 as? TitleInput } }
    private var scoreTitles: [TitleInput] { titles.filter { t in t.document.fields.contains { $0.id == "ScoreA.Text" } } }
    private var title: TitleInput? {
        titles.first { $0.id == module.target } ?? (module.target == nil ? scoreTitles.first : nil)
    }
    private var steps: [Int] { ScoreMath.steps(module.options["steps"]) }

    var body: some View {
        VStack(spacing: 8) {
            Picker(L("타이틀"), selection: Binding(get: { title?.id }, set: { id in engine.bottomLayout.update(module.id) { $0.target = id } })) {
                if title == nil { Text(L("선택")).tag(UUID?.none) }
                ForEach(scoreTitles.isEmpty ? titles : scoreTitles) { t in Text("\(engine.number(of: t)). \(t.name)").tag(UUID?.some(t.id)) }
            }
            .labelsHidden()
            if let t = title {
                ScoreboardControls(title: t, steps: steps, clockEntry: $clockEntry, moduleID: module.id)
            } else {
                Text(titles.isEmpty ? L("먼저 Add Input → Title → 스코어보드를 추가하세요.") : L("스코어보드 타이틀을 고르세요."))
                    .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
    }
}

private struct ScoreboardControls: View {
    @ViewState private var stepsDraft = ""
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var title: TitleInput
    @ObservedObject private var clocks = ScoreboardClocks.shared
    let steps: [Int]
    @Binding var clockEntry: String
    let moduleID: UUID

    private func commitSteps() {
        let now = steps.map(String.init).joined(separator: ",")
        guard stepsDraft != now else { return }
        engine.bottomLayout.update(moduleID) { $0.options["steps"] = stepsDraft }
        stepsDraft = steps.map(String.init).joined(separator: ",")
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                team("A")
                team("B")
            }
            HStack(spacing: 6) {
                Text(L("피리어드")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                Spacer()
                ModuleKey(title: "−", height: 26) { ScoreboardClocks.add(title, "Period.Text", -1) }.frame(width: 34)
                Text(ScoreboardClocks.field(title, "Period.Text")).font(.system(size: 18, weight: .bold).monospacedDigit())
                    .frame(minWidth: 30)
                ModuleKey(title: "+", height: 26) { ScoreboardClocks.add(title, "Period.Text", 1) }.frame(width: 34)
            }
            clock
            HStack(spacing: 6) {
                // typed text stays a draft: written to the layout on Return / when the row goes (writing it per
                // keystroke re-rendered the main window on every key)
                TextField(L("+ 버튼"), text: $stepsDraft)
                    .textFieldStyle(.roundedBorder).frame(width: 70)
                    .onAppear { stepsDraft = steps.map(String.init).joined(separator: ",") }
                    .onSubmit { commitSteps() }
                    .onDisappear { commitSteps() }
                    .help(L("+ 버튼의 점수 (예: 1 또는 농구 1,2,3)"))
                ModuleKey(title: L("모두 리셋"), height: 24, size: 11) { clocks.resetAll(title) }
            }
        }
    }

    private func team(_ side: String) -> some View {
        let nameID = "Team\(side).Text", scoreID = "Score\(side).Text"
        return VStack(spacing: 5) {
            TextField("", text: Binding(get: { ScoreboardClocks.field(title, nameID) },
                                        set: { ScoreboardClocks.setField(title, nameID, $0) }))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
            Text(ScoreboardClocks.field(title, scoreID)).font(.system(size: 34, weight: .heavy).monospacedDigit())
                .frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                ModuleKey(title: "−1", height: 30) { ScoreboardClocks.add(title, scoreID, -1) }
                ForEach(steps, id: \.self) { s in
                    ModuleKey(title: "+\(s)", fill: Theme.quickPlay, height: 30) {
                        ScoreboardClocks.add(title, scoreID, s)
                    }
                }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.white.opacity(0.05)))
    }

    private var clock: some View {
        let c = clocks.clock(title.id)
        return VStack(spacing: 5) {
            Ticker(every: 0.25) { ctx in
                Text(clocks.text(title.id, at: ctx.date))
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .foregroundColor(c.running ? .white : Color.white.opacity(0.6))
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 5) {
                ModuleKey(title: c.running ? L("정지") : L("시작"),
                          fill: c.running ? Theme.live : Theme.quickPlay) { clocks.startStop(title.id) }
                ModuleKey(title: L("리셋")) { clocks.reset(title.id) }
            }
            HStack(spacing: 6) {
                TextField("", text: $clockEntry, prompt: Text(TalentTimer.format(c.duration)))
                    .textFieldStyle(.roundedBorder).frame(width: 70)
                    .onSubmit { if let s = ScoreMath.seconds(clockEntry) { clocks.set(title.id, seconds: s); clockEntry = "" } }
                    .help(L("경기 시간 (예: 10:00 또는 분 단위 12) — Enter"))
                Toggle(L("올라가기"), isOn: Binding(get: { c.countUp }, set: { clocks.setCountUp(title.id, $0) }))
                    .toggleStyle(.checkbox).controlSize(.small)
                Spacer(minLength: 0)
            }
            if !title.document.fields.contains(where: { $0.id == ScoreboardClocks.fieldID }) {
                Text(L("이 타이틀에는 Clock.Text 필드가 없어 시계가 화면에 나오지 않습니다."))
                    .font(.caption2).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.white.opacity(0.05)))
    }
}

// MARK: - Replay module

/// Compact Instant Replay: recording, deck A / B / both, CAM 1–4, IN / OUT, transport, speeds, recent clips,
/// → Program. Settings, sources and export stay in the Replay window.
struct ReplayModule: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var replay = ReplayEngine.shared
    @ViewState private var message: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ModuleKey(title: replay.recording ? L("녹화 중지") : L("녹화 시작"), fill: replay.recording ? Theme.live : ReplayKey.neutral,
                          height: 26, size: 11) {
                    if replay.recording { ShowLock.run(L("녹화 멈추기")) { if replay.recording { message = replay.clickStopRecording() } } } else { engine.clickStartReplay(at: .replayModule) { message = $0 } }
                }
                .encodeWarning(at: .replayModule, radius: 4)
                ReplayLive { live in
                    Text(replay.recording ? "● " + TalentTimer.format(live.status.bufferedSeconds) : "—")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundColor(replay.recording ? Theme.live : .secondary)
                        .frame(width: 70, alignment: .trailing)
                }
            }
            HStack(spacing: 4) {
                ForEach([("A", Set([0])), ("B", Set([1])), ("A+B", Set([0, 1]))], id: \.0) { name, set in
                    ModuleKey(title: name, fill: replay.selected == set ? Theme.accent : ReplayKey.neutral, height: 24, size: 11) {
                        replay.selected = set
                    }
                }
            }
            ReplayLive { live in
                let ch = live.channels[replay.selected.min() ?? 0]
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                            ModuleKey(title: "CAM \(k + 1)", fill: ch.camera == k ? ReplayColors.cams[k % ReplayColors.cams.count] : ReplayKey.neutral, height: 28, size: 11) {
                                replay.setCamera(k)
                            }
                            .opacity(replay.settings.slots[k] == nil ? 0.4 : 1)
                        }
                    }
                    Text(ch.live ? "LIVE" : String(format: "−%.1f s · %d%%", ch.behindLive, Int((ch.speed * 100).rounded())))
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundColor(ch.live ? Theme.live : .white)
                }
            }
            HStack(spacing: 4) {
                ModuleKey(title: replay.pendingIn == nil ? "IN" : "IN ●", fill: replay.pendingIn == nil ? ReplayKey.neutral : Theme.accent) { replay.markIn() }
                ModuleKey(title: "OUT") { replay.markOut() }
            }
            HStack(spacing: 4) {
                ModuleKey(title: "−2s") { replay.jump(seconds: -2) }
                ModuleKey(title: "▶︎ ❚❚", fill: Theme.quickPlay) { replay.playPause() }
                ModuleKey(title: "+2s") { replay.jump(seconds: 2) }
                ModuleKey(title: "LIVE", fill: Theme.live) { replay.goLive() }
            }
            .disabled(replay.transportOff).opacity(replay.transportOff ? 0.4 : 1)
            HStack(spacing: 4) {
                ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                    ModuleKey(title: "\(Int(v * 100))%", height: 24, size: 11) { replay.setSpeed(v) }
                }
            }
            .disabled(replay.transportOff).opacity(replay.transportOff ? 0.4 : 1)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(replay.events.reversed().prefix(12)) { e in
                        Button { replay.playEvent(e) } label: {
                            HStack(spacing: 6) {
                                Text("#\(e.number)").font(.system(size: 11, weight: .bold).monospacedDigit()).frame(width: 34, alignment: .leading)
                                Text(e.name.isEmpty ? "CAM \(e.camera + 1)" : e.name).font(.system(size: 12)).lineLimit(1)
                                Spacer()
                                Text(TalentTimer.format(Double(e.outFrame - e.inFrame) / max(1, replay.frameRate)))
                                    .font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.white.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ModuleKey(title: L("→ Program"), fill: Theme.quickPlay, height: 32) { message = replay.replayToProgram() }
            if let message { Text(message).font(.caption2).foregroundColor(.orange).lineLimit(2) }
        }
        .padding(8)
    }
}

// MARK: - PTZ module

/// One PTZ camera: picker (follows Preview unless switched off), joystick, zoom, speed, home, presets.
/// Camera address and preset editing stay in the PTZ window / the input's settings.
struct PTZModule: View {
    @Environment(SwitcherEngine.self) var engine
    let module: ModuleConfig
    /// The camera Preview took, while following. View state, not the layout: writing the layout on every Preview
    /// change redrew the whole main window.
    @ViewState private var followed: UUID? = nil

    private var cameras: [InputSource] {
        let live = engine.inputs.filter { $0.isLiveSource }
        return live.filter { $0.config.ptz != nil || $0.kind == .ndi } + live.filter { $0.config.ptz == nil && $0.kind != .ndi }
    }
    private var follow: Bool { module.options["follow"] != "0" }
    /// Overview: every camera with presets, a row of preset keys each (no joystick)
    private var all: Bool { module.options["all"] == "1" }
    private var current: InputSource? {
        cameras.first { $0.id == (follow ? followed ?? module.target : module.target) } ?? cameras.first
    }

    var body: some View {
        VStack(spacing: 6) {
            Picker("", selection: Binding(get: { current?.id }, set: { id in
                followed = nil
                engine.bottomLayout.update(module.id) { $0.target = id }
            })) {
                if cameras.isEmpty { Text(L("PTZ로 쓸 수 있는 입력 없음")).tag(UUID?.none) }
                ForEach(cameras) { i in Text("\(engine.number(of: i)). \(i.name)").tag(UUID?.some(i.id)) }
            }
            .labelsHidden()
            Toggle(L("Preview 따라가기"), isOn: Binding(get: { follow }, set: { v in engine.bottomLayout.update(module.id) { $0.options["follow"] = v ? "1" : "0" } }))
                .toggleStyle(.checkbox).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            Toggle(L("모든 카메라의 프리셋"), isOn: Binding(get: { all }, set: { v in engine.bottomLayout.update(module.id) { $0.options["all"] = v ? "1" : "0" } }))
                .toggleStyle(.checkbox).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            if all {
                let withPresets = cameras.filter { !($0.config.ptz?.presets ?? []).isEmpty }
                if withPresets.isEmpty {
                    Text(L("아직 프리셋이 있는 카메라가 없습니다. PTZ 창에서 위치를 저장하세요."))
                        .font(.caption).foregroundColor(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(withPresets) { i in
                            PTZPresetRow(ptz: PTZManager.shared.controller(for: i), title: "\(engine.number(of: i)). \(i.name)", onAir: engine.tally(of: i) == 1)
                        }
                    }
                }
            } else if let input = current {
                PTZModuleBody(ptz: PTZManager.shared.controller(for: input)).id(input.id)
            } else {
                Text(L("Camera·NDI·SRT·캡처카드 입력을 추가한 뒤, 입력 ⚙ › PTZ에서 카메라를 연결하세요."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .onAppear { PTZManager.shared.attach(engine: engine) }
        .onChange(of: engine.previewID) { _, id in
            guard follow, let id, let i = engine.input(withID: id), i.isLiveSource else { return }
            followed = id
        }
    }
}

/// Overview row: the camera's name and its preset keys (recall moves that camera).
private struct PTZPresetRow: View {
    @ObservedObject var ptz: PTZController
    let title: String
    /// this camera is on Program: a preset here moves the picture on air
    var onAir = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(ptz.isConnected ? Color.green : (ptz.cameraError != nil ? Color.orange : Color.secondary)).frame(width: 7, height: 7)
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                if onAir {
                    Text("ON AIR").font(.system(size: 9, weight: .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1).background(Theme.program)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 4)], spacing: 4) {
                ForEach(ptz.config.presets) { p in
                    ModuleKey(title: p.name.isEmpty ? "\(p.number)" : "\(p.number) \(p.name)",
                              fill: ptz.activePreset == p.number ? Theme.quickPlay : ReplayKey.neutral, height: 26, size: 11) {
                        ptz.recallPreset(p.number)
                    }
                }
            }
        }
        .padding(4)
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.program, lineWidth: onAir ? 2 : 0))
    }
}

private struct PTZModuleBody: View {
    @ObservedObject var ptz: PTZController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(ptz.isConnected ? Color.green : (ptz.cameraError != nil ? Color.orange : Color.secondary)).frame(width: 7, height: 7)
                Text(ptz.statusText).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                Spacer()
            }
            GeometryReader { g in
                PTZJoystick(ptz: ptz).frame(width: min(g.size.width, 160), height: min(g.size.width, 160))
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 160)
            PTZZoomRocker(ptz: ptz).frame(height: 26)
            HStack(spacing: 6) {
                Image(systemName: "tortoise").font(.system(size: 10)).foregroundColor(.secondary)
                Slider(value: $ptz.config.panTiltSpeed, in: 0.05...1).controlSize(.small)
                Image(systemName: "hare").font(.system(size: 10)).foregroundColor(.secondary)
            }
            // Track: lit while following; own joystick / zoom / preset / Home stops it
            // (the controller publishes tracking only when it starts / stops / finds / loses someone: no 10×/s redraw)
            HStack(spacing: 6) {
                let unavailable = ptz.tracking == nil ? ptz.trackUnavailable : nil
                ModuleKey(title: ptz.tracking == nil ? L("추적") : (ptz.tracking?.lost == true ? L("놓침") : L("추적 중")),
                          fill: ptz.tracking == nil ? ReplayKey.neutral : (ptz.tracking?.lost == true ? .orange : Color(red: 0.75, green: 0.55, blue: 0)),   // amber: white text stays readable
                          height: 26, size: 11) {
                    if ptz.tracking != nil { ptz.stopTracking() } else { ptz.startTracking() }
                }
                .disabled(unavailable != nil)
                .opacity(unavailable != nil ? 0.5 : 1)
                .help(unavailable ?? "")
                Picker("", selection: $ptz.config.trackShot) {
                    ForEach(PTZShot.allCases, id: \.rawValue) { Text(PTZTrackButton.name($0)).tag($0.rawValue) }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                Toggle(L("줌"), isOn: $ptz.config.trackZoom).toggleStyle(.checkbox).controlSize(.small)
                    .help(L("켜면 사람이 가까이 오거나 멀어질 때 줌으로 크기를 맞춥니다. 끄면 추적은 줌을 건드리지 않습니다."))
            }
            HStack(spacing: 6) {
                Toggle(L("팬 고정"), isOn: $ptz.config.trackPanLock).toggleStyle(.checkbox).controlSize(.small)
                    .help(L("추적이 좌우로 움직이지 않고 위아래로만 따라갑니다"))
                Toggle(L("틸트 고정"), isOn: $ptz.config.trackTiltLock).toggleStyle(.checkbox).controlSize(.small)
                    .help(L("추적이 위아래로 움직이지 않고 좌우로만 따라갑니다"))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 4)], spacing: 4) {
                ModuleKey(title: L("홈"), height: 26, size: 11) { ptz.home() }
                ForEach(ptz.config.presets) { p in
                    ModuleKey(title: p.name.isEmpty ? "\(p.number)" : "\(p.number) \(p.name)",
                              fill: ptz.activePreset == p.number ? Theme.quickPlay : ReplayKey.neutral, height: 26, size: 11) {
                        ptz.recallPreset(p.number)
                    }
                }
            }
        }
    }
}
