import SwiftUI
import AppKit
import CoreImage

/// Window "Teleprompter": the script in named blocks (edits are applied explicitly), a large straight operator
/// preview with the reading line, the transport, the display profiles (each can be a native input) and the
/// browser links. Keys (when not typing): Space start/pause · ← → slower/faster · ↑ one line back ·
/// ↓ one line on · Page Up/Down block · B black. Esc leaves the text editor.
struct PrompterWindow: View {
    @ObservedObject private var link = MacLink.shared

    var body: some View {
        let remote = link.isRemote(.prompter)
        VStack(spacing: 0) {
            MacLinkBar(tool: .prompter, title: "Teleprompter")
            PrompterContent(pr: remote ? PrompterMirror.shared.engine : .shared)
                .id(remote)
                .disabled(remote && !link.live(.prompter))
                .opacity(remote && !link.live(.prompter) ? 0.5 : 1)
        }
    }
}

/// The window's content, for this Mac's prompter or the copy of the main Mac's.
private struct PrompterContent: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var pr: PrompterEngine
    @ViewState private var applying = false
    @ViewState private var conflicts: [PrompterConflict] = []
    @ViewState private var draft = PrompterScript()
    @ViewState private var base = PrompterScript()
    @ViewState private var selected: UUID? = nil
    @ViewState private var pasting = false
    @ViewState private var pasteText = ""
    @ViewState private var tab = 0
    @ViewState private var owner = 0

    private var dirty: Bool { draft != pr.script }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                blockList.frame(minHeight: 160)
                Divider()
                editor.frame(minHeight: 220)
            }
            .frame(minWidth: 320, idealWidth: 420)
            VStack(spacing: 8) {
              HStack(alignment: .top, spacing: 10) {
               VStack(spacing: 6) {
                PrompterPreview(pr: pr)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if pr.playback.black { Text(L("출력 블랙")).font(.caption.bold()).padding(4).background(Color.red).padding(6) }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.2)))
                HStack(spacing: 8) {
                    Text(L("미리보기 = 출력 그대로:")).font(.caption).foregroundColor(.secondary)
                    Text(pr.profile(pr.previewProfile).name).font(.caption.bold())
                    Spacer()
                    Toggle(L("반전해서 보기"), isOn: $pr.previewMirrored).font(.caption).controlSize(.small)
                        .help(L("출력과 똑같이 반전된 모습으로 봅니다 (유리 정렬용)"))
                }
                PrompterScrubber(pr: pr)
                PrompterTransport(pr: pr, big: true)
               }
                PrompterSpeedLever(pr: pr).frame(width: 116)
              }
              .frame(maxHeight: 560)
                Picker("", selection: $tab) {
                    Text(L("표시 프로필")).tag(0)
                    Text(L("네트워크")).tag(1)
                }.pickerStyle(.segmented).labelsHidden()
                ScrollView { if tab == 0 { PrompterProfiles(pr: pr) } else { PrompterNetwork(pr: pr) } }
            }
            .padding(10)
            .frame(minWidth: 520)
        }
        .background(PrompterKeys(pr: pr))
        .onAppear {
            owner = pr.owner
            // switched to the other Mac and back: the unapplied text is still there
            if let s = pr.stash, MacLink.shared.hasMain, s.draft != s.base {
                draft = s.draft; base = s.base; selected = s.selected
            } else {
                draft = pr.script; base = pr.script; selected = selected ?? pr.script.blocks.first?.id
            }
        }
        .onDisappear { if pr.owner == owner { pr.stash = PrompterStash(draft: draft, base: base, selected: selected) } }
        .onChange(of: pr.version) { _, _ in
            // a project opened or the script was applied elsewhere: follow it unless there are unapplied edits
            // (then `base` stays where the draft started, so Apply can merge the other change in)
            if draft == base { draft = pr.script; base = pr.script }
            if selected == nil || draft.index(of: selected!) == nil { selected = draft.blocks.first?.id }
        }
        .sheet(isPresented: $pasting) { pasteSheet }
    }

    // MARK: Blocks

    private var blockList: some View {
        return VStack(spacing: 6) {
            HStack {
                Text(L("블록")).font(.headline)
                Spacer()
                Button { addBlock() } label: { Image(systemName: "plus") }.help(L("블록 추가"))
                Button { pasteText = draft.text; pasting = true } label: { Image(systemName: "doc.on.clipboard") }
                    .help(L("대본 전체를 붙여넣기 / 편집 ('# 이름' 줄이 새 블록을 시작합니다)"))
            }
            List(selection: $selected) {
                ForEach(draft.blocks) { b in
                    HStack(spacing: 6) {
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                            let current = pr.playback.pos(pr.script, at: pr.now).block
                            Image(systemName: b.id == current ? "arrowtriangle.right.fill" : "circle")
                                .font(.system(size: 9)).foregroundColor(b.id == current ? .accentColor : .secondary)
                        }
                        Text(b.name.isEmpty ? L("(이름 없음)") : b.name).lineLimit(1)
                        Spacer()
                        if pr.script.index(of: b.id) != nil {
                            Button(L("이동")) { pr.jump(to: b.id) }.buttonStyle(.borderless).help(L("읽기 위치를 이 블록의 처음으로"))
                        }
                    }
                    .tag(b.id)
                    .contextMenu {
                        Button(L("위로")) { move(b.id, -1) }
                        Button(L("아래로")) { move(b.id, 1) }
                        Button(L("삭제"), role: .destructive) { draft.blocks.removeAll { $0.id == b.id } }
                    }
                }
                .onMove { draft.blocks.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset)
        }
        .padding(10)
    }

    private func addBlock() {
        let b = PrompterBlock(name: L("블록") + " \(draft.blocks.count + 1)", text: "")
        if let s = selected, let i = draft.index(of: s) { draft.blocks.insert(b, at: i + 1) } else { draft.blocks.append(b) }
        selected = b.id
    }
    private func move(_ id: UUID, _ d: Int) {
        guard let i = draft.index(of: id), draft.blocks.indices.contains(i + d) else { return }
        draft.blocks.swapAt(i, i + d)
    }

    // MARK: Editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = selected, let i = draft.index(of: s) {
                let block = $draft.blocks.row(i)      // by id: the cursor may still be in a block that was deleted
                TextField(L("블록 이름"), text: block.name).textFieldStyle(.roundedBorder).font(.headline)
                TextEditor(text: block.text)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden).background(Color.black.opacity(0.25))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Text(L("블록을 추가하거나 대본을 붙여넣으세요.")).foregroundColor(.secondary)
                Spacer()
            }
            HStack(spacing: 6) {
                if let s = selected, let i = draft.index(of: s) {
                    Button { draft.blocks[i].text += (draft.blocks[i].text.isEmpty || draft.blocks[i].text.hasSuffix("\n") ? "" : "\n") + "[" + L("제목") + "]\n" } label: {
                        Label(L("제목 넣기"), systemImage: "text.badge.plus")
                    }
                    .help(L("[ ] 안의 줄은 색이 있는 제목이 됩니다 (예: [Instart Video (2:31)]). 블록 끝에 추가됩니다."))
                }
            }
            if let e = pr.linkError {
                Text(e).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { pr.linkError = nil }
            }
            HStack {
                if dirty {
                    Label(L("적용하지 않은 변경"), systemImage: "pencil.circle").foregroundColor(.orange).font(.caption)
                }
                Spacer()
                Button(L("되돌리기")) { draft = pr.script; base = pr.script }.disabled(!dirty)
                Button(L("적용")) { apply() }
                    .keyboardShortcut(.return, modifiers: .command).disabled(!dirty || applying)
                    .help(L("변경을 프롬프터에 적용합니다 (⌘↩). 지금 읽는 줄은 제자리에 있습니다."))
            }
        }
        .padding(10)
        .sheet(isPresented: Binding(get: { !conflicts.isEmpty }, set: { if !$0 { conflicts = [] } })) { conflictSheet }
    }

    private func apply() {
        guard pr.isMirror else {
            // merged: a block fixed from the browser or the sub Mac meanwhile is kept; the same block changed on both sides is asked about
            // while Mac Link is in use, else this window's text wins, as before 3.0.8
            let both = MacLink.shared.role == .off ? [] : PrompterScript.conflicts(draft: draft, base: base, current: pr.script)
            guard both.isEmpty else { conflicts = both; return }
            let m = PrompterScript.merge(draft: draft, base: base, current: pr.script)
            pr.apply(m); draft = m; base = m
            return
        }
        applying = true
        let sent = draft
        PrompterMirror.shared.apply(draft: sent, base: base) { out in
            applying = false
            guard let out else { return }
            if !out.conflicts.isEmpty { conflicts = out.conflicts }
            else if let s = out.script {
                // typed on while it was on its way: that text stays, not yet applied
                if draft == sent { draft = s; base = s } else { base = sent }
            }
        }
    }

    /// Somebody else (the main Mac; here: the sub Mac or a browser) changed a block this operator changed too: both
    /// texts, the operator says which.
    @ViewBuilder private var conflictSheet: some View {
        if let c = conflicts.first {
            VStack(alignment: .leading, spacing: 10) {
                Text(pr.isMirror ? L("메인 맥에서도 이 블록이 바뀌었습니다") : L("다른 곳에서도 이 블록이 바뀌었습니다")).font(.headline)
                HStack(alignment: .top, spacing: 10) {
                    conflictSide(L("내 글"), c.mine)
                    conflictSide(pr.isMirror ? L("메인 맥 글") : L("다른 곳의 글"), c.theirs)
                }
                HStack {
                    Button(L("취소")) { conflicts = [] }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(pr.isMirror ? L("메인 맥 글로") : L("다른 곳의 글로")) { resolve(c, .theirs) }
                    Button(L("둘 다 남기기")) { resolve(c, .both) }
                    Button(L("내 글로")) { resolve(c, .mine) }
                }
            }
            .padding(14)
            .frame(width: 680)
        }
    }

    private func conflictSide(_ title: String, _ b: PrompterBlock?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            Text(b?.name ?? "").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            ScrollView {
                Text(b?.text ?? L("(삭제됨)")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            .frame(height: 240)
            .background(Color.black.opacity(0.25))
        }
        .frame(maxWidth: .infinity)
    }

    private func resolve(_ c: PrompterConflict, _ choice: PrompterScript.Choice) {
        PrompterScript.resolve(c, choice, draft: &draft, base: &base, mineSuffix: " (" + L("내 글") + ")")
        conflicts.removeFirst()
        if conflicts.isEmpty { apply() }
    }

    private var pasteSheet: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("대본")).font(.headline)
            Text(L("'# 이름'으로 시작하는 줄이 새 블록을 시작합니다. 적용을 눌러야 프롬프터에 반영됩니다.")).font(.caption).foregroundColor(.secondary)
            TextEditor(text: $pasteText).font(.system(size: 14)).frame(minWidth: 620, minHeight: 420)
            HStack {
                Spacer()
                Button(L("취소")) { pasting = false }.keyboardShortcut(.cancelAction)
                Button(L("확인")) {
                    let s = PrompterScript.parse(pasteText).keepingIDs(of: draft)     // same name = same block
                    draft = s; selected = s.blocks.first?.id; pasting = false
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
    }
}

/// Start/Pause, Black, one line back, previous/next block; a live speed bar (drag = the speed changes while
/// reading) and a position bar through the whole script with its blocks (drag = scrub to a place).
struct PrompterTransport: View {
    @ObservedObject var pr = PrompterEngine.shared
    var big = false

    var body: some View {
        VStack(spacing: big ? 8 : 4) {
            HStack(spacing: 6) {
                Button { pr.toggle() } label: {
                    Label(pr.playback.playing ? L("일시정지") : L("시작"), systemImage: pr.playback.playing ? "pause.fill" : "play.fill")
                        .frame(minWidth: big ? 110 : 0)
                }
                .tint(pr.playback.playing ? .red : .accentColor).buttonStyle(.borderedProminent).help(L("시작 / 일시정지 (Space)"))
                Button { pr.lineBack() } label: { Image(systemName: "arrow.up.to.line") }.help(L("한 줄 뒤로 (↑)"))
                Button { pr.previousBlock() } label: { Image(systemName: "backward.end") }.help(L("이전 블록 (Page Up)"))
                Button { pr.nextBlock() } label: { Image(systemName: "forward.end") }.help(L("다음 블록 (Page Down)"))
                Spacer(minLength: 6)
                Button { pr.toggleBlack() } label: { Label(L("출력 블랙"), systemImage: "rectangle.fill") }
                    .tint(pr.playback.black ? .red : nil).buttonStyle(.bordered).help(L("출력 화면을 검게 하고 일시정지 (B)"))
            }
            .controlSize(big ? .large : .regular)
        }
    }
}

/// Live speed: a wide vertical lever in the hardware look of the faders. Up = faster; drag the cap (it moves
/// from where it is, no jump), double-click = 140 wpm. The words per minute show above it.
struct PrompterSpeedLever: View {
    @ObservedObject var pr = PrompterEngine.shared
    var compact = false
    @ViewState private var start: Double? = nil
    private static let marks: [Double] = [60, 100, 140, 200, 260, 330, 400]

    var body: some View {
        let r = PrompterPlayback.wpmRange, span = r.upperBound - r.lowerBound
        VStack(spacing: compact ? 3 : 6) {
            Text("\(Int(pr.playback.wpm))")
                .font(.system(size: compact ? 15 : 26, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 1, green: 0.66, blue: 0.22))
                .frame(maxWidth: .infinity).padding(.vertical, compact ? 2 : 5)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.08))))
                .help(L("예상 속도 (분당 단어 수)"))
            Text("WPM").font(.system(size: 9, weight: .bold)).foregroundColor(Color(white: 0.6))
            Image(systemName: "hare.fill").font(.system(size: compact ? 10 : 13)).foregroundColor(Color(white: 0.6))
            GeometryReader { g in
                let capH: CGFloat = compact ? 30 : 46
                let travel = max(1, g.size.height - capH)
                let f = (pr.playback.wpm - r.lowerBound) / span
                let y = travel * CGFloat(1 - f)
                let capW = g.size.width * (compact ? 0.86 : 0.6)
                let mid = g.size.width / 2
                ZStack(alignment: .top) {
                    Canvas { ctx, size in
                        let slot = CGRect(x: mid - 5, y: capH / 2 - 6, width: 10, height: travel + 12)
                        ctx.fill(Path(roundedRect: slot, cornerRadius: 5), with: .color(.black))
                        // the part below the cap lights up: how fast it runs
                        let lit = CGRect(x: mid - 3, y: y + capH / 2, width: 6, height: max(0, travel - y + 4))
                        ctx.fill(Path(roundedRect: lit, cornerRadius: 3), with: .color(Color(red: 1, green: 0.62, blue: 0.2).opacity(0.75)))
                        ctx.stroke(Path(roundedRect: slot.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5), with: .color(.white.opacity(0.08)), lineWidth: 1)
                        for m in Self.marks {
                            let my = (capH / 2 + travel * CGFloat(1 - (m - r.lowerBound) / span)).rounded()
                            ctx.fill(Path(CGRect(x: 4, y: my, width: compact ? 4 : 7, height: 1)), with: .color(.white.opacity(0.45)))
                            ctx.fill(Path(CGRect(x: size.width - (compact ? 8 : 11), y: my, width: compact ? 4 : 7, height: 1)), with: .color(.white.opacity(0.45)))
                            if !compact {
                                ctx.draw(Text("\(Int(m))").font(.system(size: 8.5, weight: .medium)).foregroundColor(Color(white: 0.7)),
                                         at: CGPoint(x: 13, y: my + 0.5), anchor: .leading)
                            }
                        }
                    }
                    FaderCap().frame(width: capW, height: capH).offset(y: y)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let s0 = start ?? pr.playback.wpm
                        start = s0
                        let w = s0 - Double(v.translation.height / travel) * span
                        pr.setWPM((min(r.upperBound, max(r.lowerBound, w)) / 5).rounded() * 5)
                    }
                    .onEnded { _ in start = nil })
                .simultaneousGesture(TapGesture(count: 2).onEnded { pr.setWPM(140) })
            }
            Image(systemName: "tortoise.fill").font(.system(size: compact ? 10 : 13)).foregroundColor(Color(white: 0.6))
        }
        .padding(compact ? 5 : 9)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(LinearGradient(colors: [Color(white: 0.19), Color(white: 0.11)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07)))
        .help(L("끌면 읽는 중에도 속도가 바로 바뀝니다"))
    }
}

/// The whole script as a bar: blocks as segments, the reading place as the knob; drag to scrub.
struct PrompterScrubber: View {
    @ObservedObject var pr = PrompterEngine.shared

    var body: some View {
        let s = pr.script
        let starts = pr.blockStarts()      // once per script version, not summed again per block
        let total = max(1, Double(s.totalChars))
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                // the blocks only change with the script: outside the 10 Hz timeline
                ForEach(Array(s.blocks.enumerated()), id: \.element.id) { k, b in
                    let x = Double(k < starts.count ? starts[k] : 0) / total * w
                    let bw = max(2, Double(b.text.utf16.count) / total * w - 2)
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(k % 2 == 0 ? 0.16 : 0.24))
                        .frame(width: bw, height: 22)
                        .overlay(alignment: .leading) {
                            if bw > 50 { Text(b.name).font(.system(size: 10, weight: .semibold)).lineLimit(1).padding(.leading, 5).frame(width: bw, alignment: .leading) }
                        }
                        .offset(x: x)
                        .help(b.name)
                }
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    let at = s.global(pr.pos())
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.accentColor.opacity(0.45)).frame(width: max(0, at / total * w), height: 22)
                        Capsule().fill(Color.white).overlay(Capsule().stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .frame(width: 5, height: 30).offset(x: at / total * w - 2.5)
                    }
                    .frame(width: w, height: 30, alignment: .leading)
                    .allowsHitTesting(false)
                }
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if let p = s.pos(global: max(0, min(1, v.location.x / max(1, w))) * total) { pr.move(to: p) }
            })
        }
        .frame(height: 30)
        .help(L("대본 전체: 끌어서 위치를 옮깁니다"))
    }
}

/// The large straight operator view: same place as every output, names of the blocks, the reading line.
/// Mouse wheel / trackpad scroll it by hand.
struct PrompterPreview: NSViewRepresentable {
    var pr = PrompterEngine.shared
    func makeNSView(context: Context) -> PreviewView { let v = PreviewView(); v.pr = pr; return v }
    func updateNSView(_ v: PreviewView, context: Context) { v.pr = pr }

    final class PreviewView: NSView {
        var pr = PrompterEngine.shared
        private var timer: Timer?
        private var layout: PrompterLayout?
        private var layoutKey = ""
        private var lastKey = ""
        /// Drawn at the outputs' own size and scaled down: the same line breaks, size and place as the output.
        private static let W: CGFloat = 1920, H: CGFloat = 1080

        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate(); timer = nil
            guard window != nil else { return }
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.refresh() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        override func removeFromSuperview() { timer?.invalidate(); timer = nil; super.removeFromSuperview() }

        /// The chosen profile as the output draws it; mirroring only when asked (the operator reads along).
        private func look() -> PrompterProfile {
            let e = pr
            var p = e.profile(e.previewProfile)
            if !e.previewMirrored { p.mirrorH = false; p.mirrorV = false }
            return p
        }

        private func currentLayout(_ s: PrompterEngine.Snapshot, _ p: PrompterProfile) -> PrompterLayout {
            let k = "\(s.version)|\(s.looks)|\(p.id)"
            if k != layoutKey || layout == nil {
                layout = PrompterPainter.layout(s.script, p, W: Self.W, H: Self.H, names: false)
                layoutKey = k
            }
            return layout!
        }

        private func refresh() {
            let s = pr.snapshot()
            let p = look()
            let l = currentLayout(s, p)
            let pos = s.playback.pos(s.script, at: pr.now)
            let key = "\(layoutKey)|\(Int(l.y(pos) * 2))|\(s.playback.black)|\(p.mirrorH)\(p.mirrorV)|\(Int(bounds.width))"
            if key != lastKey { lastKey = key; needsDisplay = true }
            pr.lineChars = l.lineChars(at: pos)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 10 else { return }
            let s = pr.snapshot()
            let p = look()
            let l = currentLayout(s, p)
            ctx.saveGState()
            ctx.scaleBy(x: bounds.width / Self.W, y: bounds.height / Self.H)
            PrompterPainter.paint(ctx, W: Self.W, H: Self.H, profile: p, layout: l,
                                  at: s.playback.pos(s.script, at: pr.now), black: s.playback.black, operatorView: true,
                                  labels: (L("왼쪽"), L("오른쪽")))
            ctx.restoreGState()
        }

        override func scrollWheel(with e: NSEvent) {
            let s = pr.snapshot()
            let l = currentLayout(s, look())
            let k = Self.H / max(1, bounds.height)          // view points → output pixels
            let dy = (e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * k : e.scrollingDeltaY * l.advance) * (look().mirrorV ? -1 : 1)
            let at = pr.pos()
            guard let to = l.pos(atY: l.y(at) - dy) else { return }
            // the main Mac's place arrives a moment later: send the distance, so wheel steps add up
            if pr.isMirror { pr.scroll(chars: s.script.global(to) - s.script.global(at)) } else { pr.move(to: to) }
        }
    }
}

/// Keys while the Teleprompter window is in front and no text field is being typed in.
private struct PrompterKeys: NSViewRepresentable {
    var pr: PrompterEngine
    func makeNSView(context: Context) -> KeyView { let v = KeyView(); v.tool = context.environment.viewerTool; v.pr = pr; return v }
    func updateNSView(_ v: KeyView, context: Context) { v.tool = context.environment.viewerTool; v.pr = pr }

    final class KeyView: NSView {
        var tool: ToolKind?
        var pr = PrompterEngine.shared
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w, w.isKeyWindow else { return ev }
                if w.firstResponder is NSText {
                    if ev.keyCode == 53 { w.makeFirstResponder(nil); return nil }      // Esc leaves the editor
                    return ev
                }
                if !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty { return ev }
                if !ToolKeys.shared.allows(self.tool) { return ev }     // ToolViewer: another tool was clicked last
                if ShortcutManager.shared.claim(ev) != nil { return ev }     // the operator's shortcut
                let e = self.pr
                switch ev.keyCode {
                case 49: e.toggle()                 // space
                case 123: e.slower()                // ←
                case 124: e.faster()                // →
                case 126: e.lineBack()              // ↑
                case 125: e.lineForward()           // ↓
                case 116: e.previousBlock()         // page up
                case 121: e.nextBlock()             // page down
                case 11: e.toggleBlack()            // B
                default: return ev
                }
                return nil
            }
        }
        override func removeFromSuperview() {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            super.removeFromSuperview()
        }
    }
}

/// Display profiles, grouped: text (size first), mirroring and placement, colours and marks. Each profile can
/// become a native input.
private struct PrompterProfiles: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var pr: PrompterEngine
    @ViewState private var fine = false
    private var chosen: UUID? { pr.previewProfile }

    var body: some View {
        let p = pr.profile(chosen)
        let b = Binding(get: { pr.profile(p.id) }, set: { pr.update($0) })
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { p.id }, set: { pr.previewProfile = $0 })) {
                    ForEach(pr.doc.profiles) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(width: 170)
                TextField(L("이름"), text: b.name).textFieldStyle(.roundedBorder).frame(width: 150)
                Button { pr.previewProfile = pr.addProfile().id } label: { Image(systemName: "plus") }.help(L("프로필 추가"))
                Button { pr.removeProfile(p.id); pr.previewProfile = nil } label: { Image(systemName: "trash") }
                    .disabled(pr.doc.profiles.count < 2).help(L("프로필 삭제"))
                Spacer()
                Button(L("입력으로 추가")) { addInput(p) }
                    .help(L("이 프로필로 그리는 텔레프롬프터 입력을 만듭니다 (모니터, 디스플레이, HDMI 출력에 연결)"))
            }
            GroupBox(L("글자")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Button { b.wrappedValue.fontSize = max(0.02, p.fontSize - 0.005) } label: { Text("A−").font(.system(size: 13, weight: .bold)) }
                        Slider(value: b.fontSize, in: 0.02...0.25)
                        Button { b.wrappedValue.fontSize = min(0.25, p.fontSize + 0.005) } label: { Text("A+").font(.system(size: 18, weight: .bold)) }
                        Text("\(Int((p.fontSize * 1080).rounded())) px").font(.system(.body, design: .monospaced)).frame(width: 70, alignment: .trailing)
                            .help(L("1080p 화면에서의 글자 크기"))
                    }
                    HStack(spacing: 8) {
                        Text(L("줄 간격")).frame(width: 90, alignment: .leading)
                        Slider(value: b.lineSpacing, in: 0.9...2.5)
                        Text(String(format: "%.1f×", p.lineSpacing)).font(.system(.body, design: .monospaced)).frame(width: 70, alignment: .trailing)
                    }
                    HStack(spacing: 8) {
                        Text(L("텍스트 폭")).frame(width: 90, alignment: .leading)
                        Slider(value: b.width, in: 0.3...1)
                        Text("\(Int(p.width * 100)) %").font(.system(.body, design: .monospaced)).frame(width: 70, alignment: .trailing)
                    }
                    HStack(spacing: 8) {
                        Text(L("읽기 줄")).frame(width: 90, alignment: .leading)
                        Slider(value: b.readLine, in: 0.1...0.9)
                        Text("\(Int(p.readLine * 100)) %").font(.system(.body, design: .monospaced)).frame(width: 70, alignment: .trailing)
                    }
                }.padding(4)
            }
            GroupBox(L("반전 및 정렬")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 14) {
                        Toggle(L("좌우 반전"), isOn: b.mirrorH)
                        Toggle(L("상하 반전"), isOn: b.mirrorV)
                        Toggle(L("테스트 화면 (왼쪽/오른쪽)"), isOn: b.testPattern)
                    }
                    DisclosureGroup(L("세부 조정 (위치 · 배율 · 회전 · 여백)"), isExpanded: $fine) {
                        HStack(spacing: 10) {
                            MiniNum(L("위치 X %"), value: pct(b.x), range: -50...50, digits: 1)
                            MiniNum(L("위치 Y %"), value: pct(b.y), range: -50...50, digits: 1)
                            MiniNum(L("배율 %"), value: pct(b.scale), range: 10...400)
                            MiniNum(L("회전 °"), value: b.rotation, range: -180...180, digits: 1)
                            MiniNum(L("여백 %"), value: pct(b.margin), range: 0...45)
                        }.padding(.top, 4)
                    }
                }.padding(4)
            }
            GroupBox(L("색과 표시")) {
                HStack(spacing: 10) {
                    ColorPicker(L("글자"), selection: color(b.fg), supportsOpacity: false).fixedSize()
                    ColorPicker(L("배경"), selection: color(b.bg), supportsOpacity: false).fixedSize()
                    ColorPicker(L("제목"), selection: color(b.cueColor), supportsOpacity: false).fixedSize()
                        .help(L("[ ] 안의 줄 (예: [Instart Video (2:31)])"))
                    Toggle(L("읽기 줄"), isOn: b.showLine).fixedSize()
                    Toggle(L("옆 표시"), isOn: b.showMarks).fixedSize()
                    Spacer()
                }.padding(4)
            }
            HStack {
                Picker(L("브라우저 화면 비율"), selection: b.aspect) {
                    Text("16:9").tag(16.0 / 9.0)
                    Text("16:10").tag(16.0 / 10.0)
                    Text("4:3").tag(4.0 / 3.0)
                    Text("9:16").tag(9.0 / 16.0)
                    Text(L("창 채우기")).tag(0.0)
                }.frame(maxWidth: 300)
                .help(L("브라우저 보기는 이 비율의 화면으로 표시됩니다 (나머지는 검게). 그래서 브라우저에도 화면과 같은 줄이 보입니다."))
                Spacer()
            }
            PrompterLinkRow(title: L("보기 링크 (읽기 전용)"),
                            link: pr.isMirror ? "\(pr.net.base)/prompter/view/\(p.id.uuidString.lowercased())?key=\(pr.net.token)" : PrompterRemote.viewLink(p),
                            enabled: pr.isMirror ? pr.net.on : PrompterRemote.enabled)
        }
        .padding(.vertical, 4)
    }

    private func addInput(_ p: PrompterProfile) {
        if pr.isMirror { PrompterMirror.shared.addInput(p.id); return }
        var c = InputConfig(kind: .prompter, name: "Teleprompter · \(p.name)")
        c.prompterProfile = p.id
        engine.addInput(c)
    }
    private func pct(_ b: Binding<Double>) -> Binding<Double> { Binding(get: { b.wrappedValue * 100 }, set: { b.wrappedValue = $0 / 100 }) }
    private func color(_ b: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(cgColor: PrompterPainter.color(b.wrappedValue, CGColor(gray: 1, alpha: 1))) },
                set: { c in
                    guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
                    b.wrappedValue = String(format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255), Int(n.blueComponent * 255))
                })
    }
}

/// Network: on/off, the control link with its PIN, taking the control back.
private struct PrompterNetwork: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var pr: PrompterEngine
    @ViewState private var localOn = PrompterRemote.enabled
    @ViewState private var remoteOn = APIAccess.enabled

    var body: some View {
        let on = pr.isMirror ? pr.net.on : localOn
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("브라우저에서 보기 / 제어 허용"), isOn: Binding(get: { on }, set: {
                if pr.isMirror { pr.setNetwork($0); return }
                localOn = $0; UserDefaults.standard.set($0, forKey: PrompterRemote.enabledKey)
                if !$0 { pr.takeOver() }
            }))
            if on && !(pr.isMirror ? pr.net.serverOn : remoteOn) {
                Text(L("원격 제어가 꺼져 있어 링크가 열리지 않습니다.")).font(.caption).foregroundColor(.orange)
                Button(L("원격 제어 켜기")) {
                    if pr.isMirror { pr.enableServer(); return }
                    APIAccess.enableForLinks(); engine.applyRemoteControl(); remoteOn = APIAccess.enabled
                }
                LinkButtonNote()
            }
            if on {
                PrompterLinkRow(title: L("제어 링크 (PIN 필요)"),
                                link: pr.isMirror ? pr.net.base + "/prompter/control" : PrompterRemote.controlLink, enabled: on)
                HStack(spacing: 12) {
                    Text("PIN").foregroundColor(.secondary)
                    Text(PrompterPairing.shown(pr.pin)).font(.system(size: 26, weight: .bold, design: .monospaced))
                    Spacer()
                    if pr.remoteControl { Label(L("브라우저가 제어 중"), systemImage: "dot.radiowaves.left.and.right").foregroundColor(.green) }
                    Button(L("제어 가져오기")) { pr.takeOver() }
                        .help(L("브라우저의 제어를 끝내고 새 PIN을 만듭니다"))
                }
                Text(L("보기 링크는 표시 프로필 탭에 있습니다. 보기 링크로는 제어할 수 없습니다. 한 번에 한 브라우저만 제어합니다."))
                    .font(.caption).foregroundColor(.secondary)
                Button(L("새 보기 링크")) { if pr.isMirror { pr.newViewLink() } else { PrompterRemote.newToken() } }.help(L("새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다"))
            }
        }
        .padding(.vertical, 4)
    }
}

/// A link with Copy and a QR code (for a tablet or phone).
private struct PrompterLinkRow: View {
    let title: String
    let link: String
    let enabled: Bool
    @ViewState private var qr = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
            if !enabled {
                Text(L("네트워크 탭에서 브라우저 접근을 켜면 링크가 작동합니다.")).font(.caption).foregroundColor(.orange)
            }
            Text(link).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button(L("복사")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }
                Button("QR") { qr.toggle() }
            }
            if qr, let img = Self.qrImage(link) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 180, height: 180).background(Color.white)
            }
        }
    }

    static func qrImage(_ s: String) -> NSImage? { QRInvite.image(s, scale: 8) }   // 2.9.5: one QR helper
}

/// Module column: preview, transport and the blocks to jump to.
struct PrompterModule: View {
    @ObservedObject private var pr = PrompterEngine.shared

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
        VStack(spacing: 6) {
            PrompterPreview().aspectRatio(16.0 / 9.0, contentMode: .fit).frame(maxHeight: 130)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.2)))
            PrompterScrubber()
            HStack(spacing: 4) {
                Button { pr.toggle() } label: { Image(systemName: pr.playback.playing ? "pause.fill" : "play.fill") }
                    .tint(pr.playback.playing ? .red : .accentColor).buttonStyle(.borderedProminent)
                Button { pr.lineBack() } label: { Image(systemName: "arrow.up.to.line") }
                Button { pr.toggleBlack() } label: { Text(L("출력 블랙")) }.tint(pr.playback.black ? .red : nil).buttonStyle(.bordered)
            }
            .controlSize(.small)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
              let cur = pr.playback.pos(pr.script, at: pr.now).block
              ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(pr.script.blocks) { b in
                        Button { pr.jump(to: b.id) } label: {
                            Text(b.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered).tint(b.id == cur ? .accentColor : nil)
                    }
                }
              }
            }
        }
        PrompterSpeedLever(compact: true).frame(width: 52)
        }
        .padding(6)
    }
}
