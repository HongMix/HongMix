import SwiftUI
import AppKit
import UniformTypeIdentifiers
import QuickLookThumbnailing
import AVFoundation

/// Window "Video Cue": with more than one cue player, a choice of player on top; then that player's window.
struct VideoCueWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var player = 1
    @ObservedObject private var link = MacLink.shared

    var body: some View {
        VStack(spacing: 0) {
            MacLinkBar(tool: .videoCue, title: "Video Cue")
            if link.isRemote(.videoCue) {
                RemoteCueWindow()
            } else {
                let n = min(player, CuePlayerPicker.count(engine))
                CuePlayerPicker(player: $player, canAdd: true).padding(.horizontal, 14).padding(.top, 10)
                CuePlayerPane(cue: VideoCueEngine.player(n)).id(n)
            }
        }
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
    }
}

/// "Video Cue 1 | Video Cue 2 | +": which cue player a window or module shows. Each player has its own
/// playlists and its own Video Cue input(s); + (window) makes the next player with its input.
struct CuePlayerPicker: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var player: Int
    var canAdd = false
    @ViewState private var renaming: Int? = nil
    @ViewState private var name = ""

    /// Players there are: every one made so far, and every one an input shows.
    static func count(_ e: SwitcherEngine) -> Int {
        max(VideoCueEngine.players.count, e.inputs.compactMap { ($0 as? VideoCueInput)?.player.number }.max() ?? 1)
    }

    var body: some View {
        let n = Self.count(engine)
        if n > 1 || canAdd {
            HStack(spacing: 4) {
                ForEach(1...n, id: \.self) { k in
                    let input = engine.inputs.first { ($0 as? VideoCueInput)?.player.number == k }
                    if renaming == k, let input {
                        TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 140)
                            .onSubmit {
                                let t = name.trimmingCharacters(in: .whitespaces)
                                if !t.isEmpty { input.name = t }
                                renaming = nil
                            }
                            .onExitCommand { renaming = nil }
                    } else {
                        Button { player = k } label: {
                            Group {
                                if let input { CuePlayerName(number: k, input: input) } else { Text(VideoCueList.playerTitle(k, input: nil)) }
                            }
                            .font(.system(size: 11, weight: .bold)).lineLimit(1)
                            .padding(.horizontal, 10).frame(height: 24)
                            .foregroundColor(k == min(player, n) ? .white : .secondary)
                            .replayKey(k == min(player, n) ? Theme.accent : ReplayKey.neutral, radius: 4)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L("이름 바꾸기…")) { name = VideoCueList.playerTitle(k, input: input?.name); renaming = k }
                                .disabled(input == nil)
                        }
                        .help(Lf("Video Cue %@ — 우클릭: 이름 바꾸기 (스위처 입력 이름도 함께 바뀝니다)", "\(k)"))
                    }
                }
                if canAdd && n < VideoCueEngine.maxPlayers {
                    Button {
                        var c = InputConfig(kind: .videoCue, name: "Video Cue \(n + 1)")
                        c.cuePlayer = n + 1
                        VideoCueEngine.player(n + 1).load(VideoCueList())   // its backdrop, as after opening a project
                        engine.addInput(c)
                        player = n + 1
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                            .replayKey(ReplayKey.neutral, radius: 4)
                    }
                    .buttonStyle(.plain)
                    .help(L("새 Video Cue 플레이어 (자체 목록과 자체 입력)"))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// A player's name on its tab: follows its input's name, wherever that is changed.
private struct CuePlayerName: View {
    let number: Int
    @ObservedObject var input: InputSource
    var body: some View { Text(VideoCueList.playerTitle(number, input: input.name)) }
}

/// Parts of the cue window that don't need a player.
enum VideoCuePlayerWindow {
    static func clock(_ s: Double) -> String {
        let t = max(0, s)
        return String(format: "%d:%02d.%d", Int(t) / 60, Int(t) % 60, Int((t * 10).truncatingRemainder(dividingBy: 10)))
    }

    /// Where a drop lands.
    enum DropPlace { case before(UUID), after(UUID), group(UUID), end }

    /// Files from Finder (in their order), or cues dragged inside the list (their id as text), dropped at `place`.
    static func dropCues<P: CuePlayerControl>(_ providers: [NSItemProvider], _ place: DropPlace, _ cue: P) -> Bool {
        var handled = false
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if !files.isEmpty {
            handled = true
            loadPaths(files) { paths in
                let n = cue.number
                guard let cue = cue as? VideoCueEngine else {       // the main Mac's list: the files are on this Mac
                    MainActor.assumeIsolated { for p in paths { RemoteCue.shared.sendFileToMain(URL(fileURLWithPath: p), n) } }
                    return
                }
                switch place {
                case .before(let id): cue.insert(paths: paths, before: id, group: nil)
                case .after(let id): cue.insert(paths: paths, after: id)
                case .group(let g): cue.insert(paths: paths, before: nil, group: g)
                case .end: cue.insert(paths: paths, before: nil, group: nil)
                }
            }
        }
        for p in providers where !files.contains(p) && p.canLoadObject(ofClass: NSString.self) {
            handled = true
            _ = p.loadObject(ofClass: NSString.self) { s, _ in
                guard let s = s as? String, let id = UUID(uuidString: s) else { return }
                DispatchQueue.main.async {
                    switch place {
                    case .before(let b): cue.move([id], before: b, group: nil)
                    case .after(let a): cue.move([id], after: a)
                    case .group(let g): cue.move([id], before: nil, group: g)
                    case .end: cue.move([id], before: nil, group: nil)
                    }
                }
            }
        }
        return handled
    }

    /// The dropped files (and the media in dropped folders) in the order they were dropped, delivered once on main.
    static func loadPaths(_ providers: [NSItemProvider], _ done: @escaping ([String]) -> Void) {
        var urls = [URL?](repeating: nil, count: providers.count)
        let wait = DispatchGroup()
        let lock = NSLock()
        for (k, p) in providers.enumerated() {
            wait.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                lock.lock(); urls[k] = url; lock.unlock()
                wait.leave()
            }
        }
        // a dropped folder is listed off the main thread (a NAS folder could stall the UI)
        wait.notify(queue: .global(qos: .userInitiated)) {
            let paths = urls.compactMap { $0 }.flatMap { VideoCuePlayerWindow.media(in: $0) }
            DispatchQueue.main.async { done(paths) }
        }
    }

    /// A dropped folder adds the video, image and audio files in it (sorted by name).
    static func media(in url: URL) -> [String] {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue else { return [url.path] }
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.filter { f in
            guard let t = UTType(filenameExtension: f.pathExtension) else { return false }
            return t.conforms(to: .movie) || t.conforms(to: .image) || t.conforms(to: .audio)
        }.map(\.path).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// One cue player: the cue list (drop files), GO / STOP / PANIC, what plays and what's next, and the
/// selected cue's settings. Space = GO and Esc = STOP while this window is in front.
struct CuePlayerPane<P: CuePlayerControl>: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var cue: P
    @ObservedObject private var other = RemoteCue.shared
    @ViewState private var editing: UUID? = nil
    /// Where a drag over the list would land: before / after this cue (blue line).
    @ViewState private var dropOn: UUID? = nil
    @ViewState private var dropAfter = false
    @ViewState private var dropAtEnd = false
    /// Measured height of a cue row (the drop delegate's upper / lower half); a row is ~48 pt, not 34.
    @ViewState private var rowHeight: CGFloat = 48
    @AppStorage(VideoCueInbox.enabledKey) private var inboxOn = false
    @AppStorage(VideoCueEngine.clickReadiesKey) private var clickReadies = false
    @AppStorage(VideoCueEngine.monitorBarKey) private var monitorBar = false

    /// This player's outputs (read through the engine so the window follows inputs being added / removed).
    private var input: InputSource? { own.flatMap { p in engine.inputs.first { ($0 as? VideoCueInput)?.player === p } } }
    /// This Mac's player, or the copy of the main Mac's (one of the two).
    private var own: VideoCueEngine? { cue as? VideoCueEngine }
    private var remote: RemoteCuePlayer? { cue as? RemoteCuePlayer }
    private var outputs: [(id: UUID, name: String)] {
        if let remote { return remote.outputs.map { ($0.id, $0.name) } }
        return engine.inputs.filter { ($0 as? VideoCueInput)?.player === own }.map { ($0.id, $0.name) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                preview.frame(minHeight: 150).layoutPriority(1)
                nowNext
                if let remote { CueTransportBar(player: remote).frame(height: 24) }
                keys
                // a low window: these scroll, the picture keeps its size
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let own {
                            CueOutputsPanel(cue: own)
                            CueRemoteLink(player: cue.number)
                            Toggle(L("편집자 받은함 (브라우저로 파일 받기)"), isOn: $inboxOn).toggleStyle(.checkbox).font(.system(size: 11))
                                .help(L("편집자가 브라우저로 파일을 보내면 이 맥에 저장되고 'Inbox – 이름' 목록 끝에 추가됩니다. 자동으로 송출되지는 않습니다."))
                            if inboxOn { CueRemoteLink(player: cue.number, inbox: true) }
                        } else if let remote {
                            RemoteCueOutputs(cue: remote)
                            Toggle(L("편집자 받은함 (브라우저로 파일 받기)"), isOn: option("inbox", other.inbox)).toggleStyle(.checkbox).font(.system(size: 11))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle(L("클릭하면 큐 준비"), isOn: own != nil ? $clickReadies : option("clickReadies", other.clickReadies))
                                .toggleStyle(.checkbox).font(.system(size: 11))
                            Text(L("큐를 클릭하면 첫 프레임으로 준비하고 이 입력을 Preview에 올립니다. 송출 중이거나 전환 중에는 선택만 합니다."))
                                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle(L("모니터 아래 Video Cue 조작 버튼"), isOn: own != nil ? $monitorBar : option("monitorBar", other.monitorBar))
                                .toggleStyle(.checkbox).font(.system(size: 11))
                            Text(L("Preview·Output 모니터 아래에 처음부터·재생·위치 이동 버튼을 보여줍니다. 방송 중인 영상도 바로 바뀝니다."))
                                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 60)
                // last thing in the column, away from GO
                key("PANIC – BLACK SCREENS", fill: Theme.live, help: L("모두 즉시 검은 화면 · 무음")) { cue.panic() }
            }
            .padding(14)
            .frame(width: 440)
            Divider()
            cueList
            Divider()
            Group {
                if let id = editing, let i = cue.list.cues.firstIndex(where: { $0.id == id }) {
                    let snapshot = cue.list.cues[i]
                    // by id: a field committing after another project's list loaded can't write a wrong index
                    CueInspector(c: Binding(get: { cue.list.cues.first { $0.id == id } ?? snapshot },
                                            set: { cue.update($0) }),
                                 remote: remote,
                                 playing: cue.deckCue.contains(id),
                                 outputs: outputs,
                                 outSize: remote != nil ? other.size : CGSize(width: engine.format.width, height: engine.format.height),
                                 phones: { let r = engine.audioOutputRoutes[8]
                                     return CueListen.device(enabled: r.enabled, uid: r.deviceUID, firstChannel: r.firstChannel) }())
                        .id(cue.list.cues[i].id)          // a fresh preview per cue
                } else {
                    Text(L("큐를 클릭하면 여기서 미리 보고 설정합니다."))
                        .foregroundColor(.secondary).multilineTextAlignment(.center).padding(30)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 400)
        }
        .frame(minWidth: 1300, minHeight: 640)
        .onChange(of: cue.shown) { _, _ in editing = nil }      // another playlist: its cues, not the old selection
    }

    // MARK: Left: picture, now / next, keys

    private func option(_ key: String, _ now: Bool) -> Binding<Bool> {
        Binding(get: { now }, set: { on in remote?.command("option") { $0.value = key; $0.on = on } })
    }

    @ViewBuilder private var preview: some View {
        if let remote {
            Color.black
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { if !outputs.isEmpty { RemoteCueScreen(cue: remote) } }
                .overlay {
                    if outputs.isEmpty {
                        VStack(spacing: 8) {
                            Text(L("스위처에 Video Cue 입력이 아직 없습니다.")).foregroundColor(.secondary)
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            Button(L("Video Cue 입력 추가")) { remote.command("inputAdd") }.fixedSize()
                        }
                        .padding(12)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(cue.live != nil ? Theme.live : Color.white.opacity(0.2), lineWidth: 1.5))
        } else if let input {
            MonitorView(fps: 30) { [weak input] in input?.monitorFrame() }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(cue.live != nil ? Theme.live : Color.white.opacity(0.2), lineWidth: 1.5))
        } else {
            // a 16:9 black box the same size as the picture, the message and the button centred in it
            Color.black
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(
                    VStack(spacing: 12) {
                        Text(L("스위처에 Video Cue 입력이 아직 없습니다.")).foregroundColor(.secondary)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Button(L("Video Cue 입력 추가")) {
                            var c = InputConfig(kind: .videoCue, name: cue.number == 1 ? "Video Cue" : "Video Cue \(cue.number)")
                            c.cuePlayer = cue.number
                            engine.addInput(c)
                        }
                        .fixedSize()
                    }
                    .padding(12))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.2), lineWidth: 1.5))
        }
    }

    private func name(_ i: Int?) -> String {
        guard let i, cue.list.cues.indices.contains(i) else { return "—" }
        return "\(i + 1). \(cue.list.cues[i].displayName)"
    }

    private var nowNext: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("재생 중")).textCase(.uppercase).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).frame(width: 64, alignment: .leading)
                Text(cue.liveCue.map { c in (cue.liveIndex.map { "\($0 + 1). " } ?? "") + c.displayName } ?? "—")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            // only this text redraws 10×/s
            TimelineView(.periodic(from: .now, by: cue.liveCue == nil ? 3600 : 0.1)) { _ in   // still when nothing plays
                Text(cue.remaining.map { "−" + VideoCuePlayerWindow.clock($0) } ?? VideoCuePlayerWindow.clock(0))
                    .font(.system(size: 54, weight: .bold, design: .monospaced))
                    .foregroundColor(cue.remaining.map { $0 < 10 ? Theme.live : .white } ?? Color.white.opacity(0.18))
            }
            HStack(alignment: .firstTextBaseline) {
                Text(L("다음")).textCase(.uppercase).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).frame(width: 64, alignment: .leading)
                Text(name(cue.selected)).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.preview).lineLimit(1)
            }
        }
    }

    private var keys: some View {
        VStack(spacing: 8) {
            Button {
                if TypingKeys.toField() { return }   // Space pressed in a field (a name, a number) is typed there
                cue.go()
            } label: {
                Text("GO").font(.system(size: 34, weight: .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .replayKey(Color(red: 0.16, green: 0.55, blue: 0.25), radius: 8)
            }
            .buttonStyle(.plain)
            .toolShortcut(.space)
            .disabled(!cue.list.cues.indices.contains(cue.selected))
            .help(L("다음 큐 시작 (스페이스)"))
            HStack(spacing: 8) {
                key("◀", help: L("이전 큐 선택")) { cue.previous() }
                key("STOP", help: L("현재 큐를 페이드아웃 (Esc)")) {
                    if NSApp.currentEvent?.type == .keyDown, let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.isEditable {
                        field.window?.makeFirstResponder(nil); return
                    }   // Esc ends the typing
                    cue.stop()
                }
                    .keyboardShortcut(.cancelAction)      // STOP works whichever tool was clicked last: no other one uses Esc
                key("▶", help: L("다음 큐 선택")) { cue.next() }
            }
        }
    }

    private func key(_ title: String, fill: Color = ReplayKey.neutral, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 36)
                .replayKey(fill, radius: 6)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Right: the cue list

    private var cueList: some View {
        VStack(spacing: 0) {
            CueListTabs(cue: cue)
            HStack {
                Text(L("큐 목록")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                Spacer()
                Button(L("그룹 추가")) { cue.addGroup(name: Lf("그룹 %@", "\((cue.list.groups?.count ?? 0) + 1)")) }.cueKey()
                    .help(L("새 그룹: 큐를 끌어다 넣으세요. '이어서 재생'이면 GO 한 번에 그룹 전체가 차례로 재생됩니다."))
                BackgroundButton(background: Binding(get: { cue.list.background }, set: { cue.setBackground($0) }), remote: remote)
                Button(L("파일 추가…")) { addFiles() }.cueKey()
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            CueSwitchSettings(cue: cue)
                .padding(.horizontal, 10).padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sections, id: \.id) { sec in
                        if let g = sec.group {
                            CueGroupHeader(cue: cue, group: g, count: sec.items.count)
                            if !g.collapsed {
                                ForEach(sec.items, id: \.1.id) { i, c in row(i, c).padding(.leading, 14) }
                            }
                        } else {
                            ForEach(sec.items, id: \.1.id) { i, c in row(i, c) }
                        }
                    }
                    if cue.list.cues.isEmpty {
                        Text(L("영상, 이미지, 오디오 파일을 여기로 끌어다 놓으세요."))
                            .foregroundColor(.secondary).padding(30)
                    }
                    // the end of the list: a drop here puts files / cues last (outside any group)
                    Color.clear.frame(minHeight: 80).contentShape(Rectangle())
                        .overlay(alignment: .top) { if dropAtEnd { Rectangle().fill(Theme.accent).frame(height: 2) } }
                        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(get: { dropAtEnd }, set: { dropAtEnd = $0 })) {
                            drop($0, .end)
                        }
                }
                .padding(.horizontal, 8)
            }
            // anywhere else in the column (gaps between rows): files go last; a dragged cue is not moved
            // (it used to jump to the end of the list unseen) — drop it on a row or on the end zone
            .onDrop(of: [.fileURL], isTargeted: nil) { drop($0, .end) }
        }
    }

    /// The list in runs: cues without a group, and each group (header + its cues). Empty groups at the end.
    private struct Section { let id: String; let group: CueGroup?; let items: [(Int, VideoCue)] }
    private var sections: [Section] {
        var out: [Section] = []
        var run: [(Int, VideoCue)] = []
        var runGroup: UUID?? = nil
        let groups = cue.list.groups ?? []
        func flush() {
            guard let rg = runGroup, !run.isEmpty else { return }
            let g = rg.flatMap { id in groups.first { $0.id == id } }
            out.append(Section(id: (g?.id.uuidString ?? "free") + "-\(run[0].1.id)", group: g, items: run))
        }
        for (i, c) in cue.list.cues.enumerated() {
            let g: UUID? = c.group.flatMap { id in groups.contains { $0.id == id } ? id : nil }
            if runGroup == nil || runGroup! != g { flush(); run = []; runGroup = .some(g) }
            run.append((i, c))
        }
        flush()
        let used = Set(cue.list.cues.compactMap(\.group))
        for g in groups where !used.contains(g.id) { out.append(Section(id: g.id.uuidString, group: g, items: [])) }
        return out
    }

    private func drop(_ providers: [NSItemProvider], _ place: VideoCuePlayerWindow.DropPlace) -> Bool {
        VideoCuePlayerWindow.dropCues(providers, place, cue)
    }

    private func row(_ i: Int, _ c: VideoCue) -> some View {
        let live = cue.liveIndex == i
        let next = cue.selected == i
        return HStack(spacing: 8) {
            Text("\(i + 1)").font(.system(size: 12, weight: .bold).monospacedDigit()).frame(width: 26, alignment: .trailing)
            // Play: start this cue; while it plays: Pause / Play
            Button {
                if live && c.kind != .still && cue.liveRunning { cue.togglePause() } else if let remote { remote.play(c.id) } else { cue.select(i); cue.go() }
            } label: {
                Image(systemName: live && c.kind != .still && cue.liveRunning ? (cue.livePaused ? "play.fill" : "pause.fill") : "play.fill")
                    .font(.system(size: 11)).foregroundColor(live ? .white : Theme.preview)
                    .frame(width: 26, height: 22).replayKey(live && cue.livePaused ? Theme.accent : ReplayKey.neutral, radius: 4)
            }
            .buttonStyle(.plain)
            .help(live && c.kind != .still && cue.liveRunning ? (cue.livePaused ? L("계속 재생") : L("일시정지")) : L("이 큐 바로 시작"))
            Button { setCue(c.id) { $0.endAction = $0.endAction == .loop ? .hold : .loop } } label: {
                Image(systemName: "repeat").font(.system(size: 11, weight: .bold))
                    .foregroundColor(c.endAction == .loop ? .white : .secondary)
                    .frame(width: 26, height: 22)
                    .replayKey(c.endAction == .loop ? Theme.accent : ReplayKey.neutral, radius: 4)
            }
            .buttonStyle(.plain)
            .help(L("이 큐 반복 재생 (끄면 마지막 화면 유지)"))
            if remote != nil {
                RemoteCueThumb(player: cue.number, id: c.id, symbol: c.kind == .video ? "film" : c.kind == .still ? "photo" : "music.note")
            } else {
                CueThumb(path: c.path, symbol: c.kind == .video ? "film" : c.kind == .still ? "photo" : "music.note")
            }
            if let check = cue.checkText(c), !check.ok {
                let why = check.text
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.displayName).lineLimit(1).strikethrough()
                    Label(why, systemImage: "exclamationmark.triangle.fill").font(.caption).lineLimit(1)
                }
                .foregroundColor(Color(red: 0.95, green: 0.33, blue: 0.30))
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Lf("이 파일은 HongMix에서 열지 않습니다: %@", why))
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.displayName).lineLimit(1)
                    if !c.note.isEmpty {
                        Label(c.note, systemImage: "note.text").font(.caption).foregroundColor(Color(red: 1, green: 0.84, blue: 0.3))
                            .lineLimit(1).help(c.note)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(cue.checkText(c)?.text ?? "")
            }
            CueFadeChip(c: Binding(get: { cue.list.cues.first { $0.id == c.id } ?? c }, set: { v in setCue(c.id) { $0 = v } }))
            // which outputs show this cue: one small key per output (only with more than one output)
            let outs = outputs
            if outs.count > 1 {
                HStack(spacing: 3) {
                    ForEach(Array(outs.enumerated()), id: \.element.id) { k, o in
                        let on = c.shows(on: o.id)
                        Button {
                            setCue(c.id) { x in
                                x.hiddenOn.removeAll { $0 == o.id }
                                if on { x.hiddenOn.append(o.id) }
                            }
                        } label: {
                            Text("\(k + 1)").font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(on ? .white : .secondary)
                                .frame(width: 20, height: 18)
                                .replayKey(on ? Theme.accent : ReplayKey.neutral, radius: 3)
                        }
                        .buttonStyle(.plain)
                        .help((on ? L("표시: ") : L("숨김: ")) + o.name)
                    }
                }
            }
            Text(c.endAction.label).font(.caption).foregroundColor(.secondary).frame(width: 110, alignment: .trailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 4).fill(live ? Theme.live.opacity(0.35) : editing == c.id ? Color.white.opacity(0.10) : Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(next ? Theme.preview : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { editing = c.id; if let own { engine.readyVideoCue(own, i) } else { remote?.click(c.id) } }
        // drag to reorder (or into / out of a group); drop files or cues here = before this cue
        .onDrag { NSItemProvider(object: c.id.uuidString as NSString) }
        .overlay(alignment: dropAfter ? .bottom : .top) {
            if dropOn == c.id { Rectangle().fill(Theme.accent).frame(height: 3).offset(y: dropAfter ? 2 : -2) }
        }
        // upper half = before this cue, lower half = after it (both in its group)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
            if h > 0, abs(h - rowHeight) > 0.5 { rowHeight = h }
        }
        .onDrop(of: [.fileURL, .plainText], delegate: CueRowDrop(id: c.id, rowHeight: rowHeight,
            mark: { id, after in dropOn = id; dropAfter = after },
            perform: { providers, after in drop(providers, after ? .after(c.id) : .before(c.id)) }))
        .contextMenu {
            let groups = cue.list.groups ?? []
            Button(L("이 큐로 새 그룹")) { cue.addGroup(name: Lf("그룹 %@", "\(groups.count + 1)"), cues: [c.id]) }
            if !groups.isEmpty {
                Menu(L("그룹으로 이동")) {
                    ForEach(groups) { g in Button(g.name) { cue.move([c.id], before: nil, group: g.id) } }
                }
            }
            if c.group != nil { Button(L("그룹에서 빼기")) { cue.move([c.id], before: nil, group: nil) } }
            Divider()
            Button(L("삭제")) {
                if editing == c.id { editing = nil }
                cue.remove(id: c.id)
            }
        }
    }

    /// Change one cue by id (the list may have been reordered since the view was drawn).
    private func setCue(_ id: UUID, _ change: (inout VideoCue) -> Void) {
        guard var c = cue.list.cues.first(where: { $0.id == id }) else { return }
        change(&c)
        cue.update(c)
    }

    private func addFiles() {
        if let remote {
            other.browser = CueBrowse(player: cue.number, title: L("메인 맥의 파일 추가"), kind: .media, multiple: true) { paths, _ in
                remote.command("addFiles") { $0.paths = paths }
            }
            return
        }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.movie, .image, .audio]
        if p.runModal() == .OK { own?.add(paths: p.urls.map(\.path)) }
    }
}

extension VideoCue.EndAction {
    var label: String {
        switch self {
        case .hold: return L("마지막 화면 유지")
        case .black: return L("검은 화면으로")
        case .loop: return L("반복")
        case .next: return L("다음 큐 자동 시작")
        }
    }
}

/// Settings of one cue (changes apply from its next GO).
private struct CueInspector: View {
    @Binding var c: VideoCue
    let remote: RemoteCuePlayer?
    @ObservedObject private var other = RemoteCue.shared
    let playing: Bool
    let outputs: [(id: UUID, name: String)]
    let outSize: CGSize
    /// The mixer's Headphones device, nil = none usable: then the preview is never heard (never the default output).
    let phones: String?
    @StateObject private var frames = CueFrames()
    @StateObject private var preview = CuePreviewPlayer()
    @ViewState private var scrub = 0.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                CuePreview(image: remoteFrame ?? (preview.playing ? (preview.image ?? frames.image) : frames.image), cue: c, outSize: outSize)
                if c.kind != .still && remote == nil {
                    // the same LED meter as the audio mixer, after the cue's gain
                    LayerMeter(meter: { [weak preview] in preview?.levels ?? (0, 0) }, segment: MeterSegments.pitch)
                        .frame(width: 11)
                        .overlay(MeterSegments().allowsHitTesting(false))
                        .frame(maxHeight: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding([.horizontal, .top], 12)
            if c.kind != .still && duration > 0 { timing.padding(.horizontal, 12).padding(.top, 8) }
            if c.kind != .still && remote == nil { listenRow.padding(.horizontal, 12).padding(.top, 8) }
            form
        }
        .onAppear { scrub = c.inPoint; if remote == nil { frames.open(c); frames.show(at: c.inPoint) } }
        .onDisappear { preview.stop() }
        .onChange(of: c.gainDB) { _ in preview.setGain(c.gain) }
        .onChange(of: preview.time) { t in if preview.playing { scrub = t } }
        .onChange(of: preview.playing) { on in if !on { frames.show(at: scrub) } }
    }

    /// The main Mac's file: its picture comes over the link (a still's thumbnail, a video's frame at the slider).
    private var remoteFrame: CGImage? {
        guard let remote else { return nil }
        return (other.image(remote.number, c.id, at: c.kind == .video ? scrub : nil) ?? other.image(remote.number, c.id))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// The file's length; for the main Mac's file, what it told about the item that is next or playing
    /// (else up to the end mark, and the marks are typed in the fields below).
    private var duration: Double {
        guard let remote else { return frames.duration }
        let s = remote.state
        if c.outPoint == 0, let i = s.itemCues.firstIndex(where: { $0.id == c.id }), s.itemLengths.indices.contains(i),
           let length = s.itemLengths[i] { return length + c.inPoint }
        return c.outPoint
    }

    /// Play the cue here (never on air), listen on the headphones, and set its gain while watching the meter.
    private var listenRow: some View {
        HStack(spacing: 8) {
            Button { preview.stop(); scrub = c.inPoint; frames.show(at: c.inPoint) } label: {
                Image(systemName: "backward.end.fill").frame(width: 22)
            }
            .cueKey()
            .help(L("처음으로 (시작 지점)"))
            Button {
                if preview.playing { preview.stop() }
                else { preview.play(c.path, from: scrub < (c.outPoint > 0 ? c.outPoint : .infinity) ? scrub : c.inPoint,
                                    to: c.outPoint, gain: c.gain, deviceUID: phones) }
            } label: {
                Label(preview.playing ? L("정지") : L("미리 재생"), systemImage: preview.playing ? "stop.fill" : "play.fill")
                    .frame(minWidth: 70)
            }
            .cueKey()
            .help(L("미리보기에서만 재생합니다 (방송에는 나가지 않음)"))
            Toggle(isOn: $preview.listen) { Image(systemName: "headphones") }
                .disabled(phones == nil)
                .toggleStyle(.button)
                .tint(Theme.accent)
                .help(L("헤드폰 출력으로 듣기"))
            Text(L("게인")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            Slider(value: $c.gainDB, in: VideoCue.gainRange, step: 0.5)
                .controlSize(.small)
            Text(String(format: c.gainDB > 0 ? "+%.1f dB" : "%.1f dB", c.gainDB))
                .font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 56, alignment: .trailing)
                .onTapGesture(count: 2) { c.gainDB = 0 }
                .help(L("두 번 클릭하면 0 dB"))
        }
        .controlSize(.small)
    }

    /// In / out on the file's timeline: drag to look, then set the start or the end there.
    private var timing: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let d = max(duration, 0.001), w = g.size.width
                let end = c.outPoint > 0 ? c.outPoint : d
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(height: 4)
                    Capsule().fill(Theme.preview.opacity(0.8))
                        .frame(width: max(2, w * (end - c.inPoint) / d), height: 4)
                        .offset(x: w * c.inPoint / d)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 8)
            Slider(value: Binding(get: { scrub }, set: { scrub = $0; if remote == nil { frames.show(at: $0) } }), in: 0...max(duration, 0.001))
                .controlSize(.small)
            HStack {
                Button(L("시작 지점을 여기로")) { c.inPoint = scrub; if c.outPoint > 0 && c.outPoint <= scrub { c.outPoint = 0 } }.cueKey()
                Spacer()
                Text(VideoCuePlayerWindow.clock(scrub)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                Spacer()
                Button(L("끝 지점을 여기로")) { if scrub > c.inPoint { c.outPoint = scrub } }.cueKey()
            }
            .controlSize(.small)
        }
    }

    private var form: some View {
        // compact: small fields side by side instead of one tall row per setting
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if outputs.count > 1 {
                    group(L("이 큐를 보여줄 출력")) {
                        HStack(spacing: 6) {
                            ForEach(outputs, id: \.id) { o in
                                let on = c.shows(on: o.id)
                                Button { c.hiddenOn.removeAll { $0 == o.id }; if on { c.hiddenOn.append(o.id) } } label: {
                                    Text(o.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                        .foregroundColor(on ? .white : .secondary)
                                        .padding(.horizontal, 10).frame(height: 24)
                                        .replayKey(on ? Theme.accent : ReplayKey.neutral, radius: 4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                group(L("이름")) {
                    TextField("", text: $c.name, prompt: Text(c.displayName)).textFieldStyle(.roundedBorder)
                }
                group(L("메모 (방송에 나가지 않음)")) {
                    TextField("", text: $c.note, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                }
                group(L("재생")) {
                    HStack(alignment: .bottom, spacing: 8) {
                        if c.kind == .still {
                            MiniNum(L("표시 (초, 0 = 다음 GO)"), value: Binding(get: { c.stillSeconds }, set: { c.setStillSeconds($0) }), range: 0...3600, digits: 1, width: 70)
                        } else {
                            MiniNum(L("시작 (초)"), value: $c.inPoint, range: 0...86400, digits: 1)
                            MiniNum(L("끝 (초, 0 = 끝)"), value: $c.outPoint, range: 0...86400, digits: 1)
                        }
                        MiniNum(L("페이드 인"), value: $c.fadeIn, range: 0...30, digits: 1)
                        MiniNum(L("페이드 아웃"), value: $c.fadeOut, range: 0...30, digits: 1)
                    }
                    // one label column, the controls full width beside it (the long explanations are in the help)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        row(L("끝나면")) {
                            Picker("", selection: $c.endAction) {
                                ForEach(VideoCue.EndAction.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                        }
                        row(L("Program으로 가면")) {
                            Toggle(L("이 큐 자동 시작"), isOn: $c.goOnAir)
                                .help(L("Video Cue 입력이 Program으로 가면 이 큐 시작"))
                        }
                        row(L("Program에서 빠질 때")) {
                            Picker("", selection: $c.offAction) {
                                ForEach(VideoCue.OffAction.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .help(L("Program에서 빠지면"))
                        }
                        row(L("GO 하면")) {
                            Picker("", selection: $c.me) {
                                Text(L("전환하지 않음")).tag("")
                                Text(L("Program에 (ME 1, 따라가는 ME 2도)")).tag(InputDestination.normal.rawValue)
                                Text(L("ME 1에만 (홀)")).tag(InputDestination.me1Only.rawValue)
                                Text(L("ME 2에만 (방송, 끝나면 ME 2는 다시 ME 1을 따라감)")).tag(InputDestination.me2Only.rawValue)
                                Text(L("두 ME 모두")).tag(InputDestination.both.rawValue)
                            }
                            .help(L("GO 하면 Video Cue 입력을"))
                        }
                    }
                    .controlSize(.small)
                    if playing {
                        Text(L("재생 중인 큐의 시작·끝·페이드 변경은 다음 GO부터, 화면 설정은 바로 적용됩니다.")).font(.caption).foregroundColor(.secondary)
                    }
                }
                if c.kind != .audio {
                    group(L("화면")) {
                        Picker("", selection: $c.fit) {
                            Text(L("맞추기")).tag(VideoCue.Fit.fit)
                            Text(L("꽉 채우기 (잘림)")).tag(VideoCue.Fit.fill)
                            Text(L("늘리기")).tag(VideoCue.Fit.stretch)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        HStack(spacing: 8) {
                            MiniNum(L("줌"), value: $c.zoom, range: 0.1...5, digits: 2)
                            MiniNum("Pan X", value: $c.panX, range: -2...2, digits: 2)
                            MiniNum("Pan Y", value: $c.panY, range: -2...2, digits: 2)
                        }
                    }
                    group(L("크롭 %")) {
                        HStack(spacing: 8) {
                            MiniNum(L("왼쪽"), value: percent(\.cropL), range: 0...90)
                            MiniNum(L("오른쪽"), value: percent(\.cropR), range: 0...90)
                            MiniNum(L("위"), value: percent(\.cropT), range: 0...90)
                            MiniNum(L("아래"), value: percent(\.cropB), range: 0...90)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    /// A section in its own quiet panel: small caps title, then the controls.
    private func group<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundColor(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.06), lineWidth: 1))
    }

    /// A label (right-aligned, secondary) and its control filling the rest of the row.
    private func row<V: View>(_ label: String, @ViewBuilder _ control: () -> V) -> some View {
        GridRow {
            Text(label).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1).gridColumnAlignment(.trailing)
            control().labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func percent(_ k: WritableKeyPath<VideoCue, Double>) -> Binding<Double> {
        Binding(get: { c[keyPath: k] * 100 }, set: { c[keyPath: k] = $0 / 100 })
    }
}

/// The list's fallback picture (what shows when no cue does): none (black), a colour, a still or a looping video.
private struct BackgroundButton: View {
    @Binding var background: CueBackground?
    let remote: RemoteCuePlayer?
    @ViewState private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Label(L("배경"), systemImage: background == nil ? "rectangle" : "rectangle.inset.filled")
        }
        .help(L("큐가 없을 때 보이는 화면: 색, 이미지 또는 반복 영상"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Form {
                Picker(L("배경"), selection: Binding(get: { background?.kind }, set: { k in
                    guard let k else { background = nil; return }
                    var b = background ?? CueBackground(); b.kind = k; background = b
                })) {
                    Text(L("배경 없음 (검은 화면)")).tag(CueBackground.Kind?.none)
                    Text(L("색")).tag(CueBackground.Kind?.some(.color))
                    Text(L("이미지")).tag(CueBackground.Kind?.some(.image))
                    Text(L("비디오")).tag(CueBackground.Kind?.some(.video))
                }
                if let b = background {
                    if b.kind == .color {
                        ColorPicker(L("색"), selection: Binding(get: { Self.color(b.color) }, set: { background?.color = Self.hex($0) }),
                                    supportsOpacity: false)
                    } else {
                        HStack {
                            Text(b.path.isEmpty ? "—" : (b.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(L("파일 선택…")) { choose(b.kind) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 340)
        }
    }

    /// "#RRGGBB" ↔ Color (the background deck is a ColorInput, which reads that spec).
    static func color(_ hex: String) -> Color {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static func hex(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
    }

    private func choose(_ kind: CueBackground.Kind) {
        if let remote {
            open = false
            RemoteCue.shared.browser = CueBrowse(player: remote.number, title: L("메인 맥의 배경 파일"), kind: kind == .image ? .image : .video) { paths, _ in
                remote.command("background") { $0.value = kind.rawValue; $0.path = paths.first }
            }
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = kind == .image ? [.image] : [.movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        background?.path = url.path
    }
}

/// Small pictures for the cue list: made once per file by Quick Look (off the main thread), then kept in memory,
/// so the list costs nothing while the show runs.
final class CueThumbs: ObservableObject {
    static let shared = CueThumbs()
    @Published private(set) var images: [String: NSImage] = [:]
    private var asked = Set<String>()

    func image(_ path: String) -> NSImage? {
        if images[path] == nil, asked.insert(path).inserted {
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 64, height: 36),
                                                       scale: 2, representationTypes: .thumbnail)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                guard let img = rep?.nsImage else { return }       // no picture (most audio): the row keeps its symbol
                DispatchQueue.main.async { self.images[path] = img }
            }
        }
        return images[path]
    }
}

/// A cue's thumbnail in the list, or its kind's symbol until (or unless) there is one.
struct CueThumb: View {
    let path: String
    let symbol: String
    var height: CGFloat = 36
    @ObservedObject private var thumbs = CueThumbs.shared

    var body: some View {
        ZStack {
            Color.black
            if let img = thumbs.image(path) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: symbol).foregroundColor(.secondary)
            }
        }
        .frame(width: height * 16 / 9, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

/// A frame of the selected cue's file for the sidebar preview: stills as they are, video at any moment
/// (AVFoundation; files only FFmpeg can read get their Quick Look thumbnail and no timeline).
@MainActor final class CueFrames: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var duration = 0.0
    private var generator: AVAssetImageGenerator?
    private var path = ""

    func open(_ cue: VideoCue) {
        path = cue.path
        let url = URL(fileURLWithPath: cue.path)
        if cue.kind == .still {
            // 3.0.1: decoded beside main (a still on a disk that stopped answering froze the app), on one serial
            // queue per disk (a dead disk parks one thread, not one per click); the old cue's picture goes at once
            image = nil
            let want = cue.path
            VolumeQueues.thumbs.async(want) { [weak self] in
                var thumb: CGImage?
                if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 1280,
                                                                         kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
                }
                nonisolated(unsafe) let done = thumb
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.path == want else { return }
                        self.image = done
                    }
                }
            }
            return
        }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1280, height: 720)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator = gen
        Task { [weak self] in
            let d = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard let self, self.path == cue.path else { return }
            if d.isFinite && d > 0 { self.duration = d } else { self.fallback() }
        }
    }

    /// The frame at `seconds` (the newest request wins).
    func show(at seconds: Double) {
        guard let gen = generator else { return }
        gen.cancelAllCGImageGeneration()
        gen.generateCGImageAsynchronously(for: CMTime(seconds: seconds, preferredTimescale: 600)) { [weak self] img, _, _ in
            guard let img else { return }
            DispatchQueue.main.async { self?.image = img }
        }
    }

    private func fallback() {
        generator = nil
        let req = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 640, height: 360),
                                               scale: 1, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let cg = rep?.cgImage else { return }
            DispatchQueue.main.async { self?.image = cg }
        }
    }
}

/// The cue as it will look on the output: the output's shape, the picture placed by the cue's fit / zoom / pan /
/// crop (the same geometry as `sampleLayer` in Mixer.metal and PositionEditor).
private struct CuePreview: View {
    let image: CGImage?
    let cue: VideoCue
    let outSize: CGSize

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            ZStack(alignment: .topLeading) {
                Color.black
                if let image {
                    let full = rect(for: image, crop: false), shown = rect(for: image, crop: true)
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: full.width * W, height: full.height * H)
                        .offset(x: full.minX * W, y: full.minY * H)
                        .mask(alignment: .topLeading) {
                            Rectangle().frame(width: shown.width * W, height: shown.height * H)
                                .offset(x: (shown.minX - full.minX) * W, y: (shown.minY - full.minY) * H)
                        }
                } else if cue.kind == .audio {
                    Image(systemName: "music.note").font(.system(size: 34)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipped()
        }
        .aspectRatio(outSize.width / max(1, outSize.height), contentMode: .fit)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2)))
    }

    /// Normalised rectangle (y down) of the picture, before (`crop: false`) or after cropping.
    private func rect(for img: CGImage, crop: Bool) -> CGRect {
        let sa = CGFloat(img.width) / CGFloat(max(1, img.height)), da = outSize.width / max(1, outSize.height)
        var w: CGFloat, h: CGFloat
        switch cue.fit {
        case .stretch: w = 1; h = 1
        case .fill: w = sa > da ? sa / da : 1; h = sa > da ? 1 : da / sa
        case .fit: w = sa > da ? 1 : sa / da; h = sa > da ? da / sa : 1
        }
        var x = (1 - w) / 2, y = (1 - h) / 2
        if crop {
            x += cue.cropL * w; y += cue.cropT * h
            w *= max(0, 1 - cue.cropL - cue.cropR); h *= max(0, 1 - cue.cropT - cue.cropB)
        }
        let z = cue.zoom
        return CGRect(x: (x - 0.5) * z + 0.5 + cue.panX / 2, y: (y - 0.5) * z + 0.5 - cue.panY / 2, width: w * z, height: h * z)
    }
}

/// Window › Outputs: every Video Cue input is an output. Name it, put it on a monitor, show a test card.
/// The monitor goes through the same per-monitor outputs as Display ⚙ (DisplayMap).
private struct CueOutputsPanel: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var map = DisplayMap.shared
    @ObservedObject var cue: VideoCueEngine

    private var outputs: [InputSource] { engine.inputs.filter { ($0 as? VideoCueInput)?.player === cue } }
    private var screens: [(number: Int, screen: NSScreen)] {
        let switcher = FullscreenOutput.switcherWindow?.screen
        return NSScreen.screens.enumerated().filter { $0.element != switcher }.map { ($0.offset + 1, $0.element) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("출력")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).textCase(.uppercase)
                Spacer()
                Button(L("모니터 번호 표시")) { map.identify() }.controlSize(.small)
                Button {
                    // the sound already comes from the first output: a second one on Master would double it
                    let base = cue.number == 1 ? "Video Cue" : "Video Cue \(cue.number) –"
                    var c = InputConfig(kind: .videoCue, name: "\(base) \(outputs.count + 1)")
                    c.cuePlayer = cue.number
                    if !outputs.isEmpty { c.buses = "" }
                    engine.addInput(c)
                } label: {
                    Image(systemName: "plus")
                }
                .controlSize(.small).help(L("출력 추가"))
            }
            ForEach(outputs, id: \.id) { o in row(o) }
        }
        .padding(.top, 6)
    }

    private func row(_ o: InputSource) -> some View {
        HStack(spacing: 6) {
            TextField("", text: Binding(get: { o.name }, set: { o.name = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 120)
            Menu {
                Button(L("화면 없음")) { put(o, on: nil) }
                Divider()
                ForEach(screens, id: \.number) { n, s in Button(title(n, s)) { put(o, on: s) } }
            } label: {
                Text(screen(of: o).map { title($0.number, $0.screen) } ?? L("화면 없음")).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Menu {
                Button(L("프레임 선택… (투명 PNG)")) {
                    let p = NSOpenPanel()
                    p.allowedContentTypes = [.png, .image]
                    if p.runModal() == .OK, let u = p.url { cue.list.setFrame(CueFrame.detect(u.path), for: o.id) }
                }
                if let f = cue.list.frame(for: o.id) {
                    Divider()
                    Button(L("영상을 프레임 구멍에 맞추기 (자동)")) { cue.list.setFrame(CueFrame.detect(f.path), for: o.id) }
                    Button(L("영상이 화면 전체를 채움")) { cue.list.setFrame(CueFrame(path: f.path), for: o.id) }
                    Divider()
                    Button(L("프레임 없음")) { cue.list.setFrame(nil, for: o.id) }
                }
            } label: {
                Image(systemName: cue.list.frame(for: o.id) != nil ? "square.dashed.inset.filled" : "square.dashed")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help(cue.list.frame(for: o.id).map { L("프레임: ") + ($0.path as NSString).lastPathComponent } ?? L("이 출력에 프레임 (오버레이 그림) 넣기"))
            Toggle(L("테스트 화면"), isOn: Binding(get: { cue.testCard.contains(o.id) }, set: { cue.setTestCard($0, output: o.id) }))
                .toggleStyle(.button).controlSize(.small)
            Button { InputCloseConfirm.close(o, engine: engine, returnCancels: true) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(outputs.count < 2)
                .help(outputs.count < 2 ? L("마지막 출력은 지울 수 없습니다") : L("이 출력 삭제"))
        }
        .contextMenu {
            Button(L("이 출력 삭제"), role: .destructive) { InputCloseConfirm.close(o, engine: engine, returnCancels: true) }.disabled(outputs.count < 2)
        }
    }

    private func title(_ n: Int, _ s: NSScreen) -> String {
        let custom = map.customName(s)
        return "\(n). " + (custom.isEmpty ? s.localizedName : custom)
    }

    private func screen(of o: InputSource) -> (number: Int, screen: NSScreen)? {
        screens.first { map.isShowing($0.screen) && map.assignment(for: $0.screen)?.source == .input(o.id) }
    }

    /// One monitor per output: the old monitor goes off, the new one shows this output.
    private func put(_ o: InputSource, on s: NSScreen?) {
        func move() {
            if let old = screen(of: o) { map.set(source: nil, for: old.screen) }
            if let s { map.set(source: .input(o.id), for: s) }
        }
        // 3.0.7: a monitor that shows this output now goes off: held while the show is locked
        guard let s else { return screen(of: o) == nil ? move() : ShowLock.run(L("디스플레이 출력 끄기"), move) }
        if ShowLock.shared.on, screen(of: o) != nil { return ShowLock.shared.ask(L("디스플레이 출력 끄기")) { place(o, on: s, move) } }
        place(o, on: s, move)
    }

    private func place(_ o: InputSource, on s: NSScreen, _ move: @escaping () -> Void) {
        guard let now = map.assignment(for: s) else { return move() }
        DelaySourceConfirm.pick(map.displayName(s), running: now.on, from: now.source, to: .input(o.id), engine: engine, go: move)
    }
}

/// Remote link for Video Cue (phone / laptop in the venue): GO, STOP, PANIC, next / previous and the list.
/// A browser link with its own key: the Video Cue remote, or the inbox where editors drop files.
private struct CueRemoteLink: View {
    @Environment(SwitcherEngine.self) var engine
    let player: Int
    var inbox = false
    @ViewState private var token = ""
    @ViewState private var remoteOn = APIAccess.enabled
    /// This Mac's address, read in .onAppear / on a new link: getifaddrs (and a first token write) stay out of body.
    @ViewState private var ip: String?

    private var link: String {
        let host = APIAccess.mode == "local" ? "localhost" : (ip ?? "localhost")
        return "http://\(host):8088/videocue\(inbox ? "/inbox" : "")?key=\(token)" + (player > 1 ? "&p=\(player)" : "")
    }
    private func refresh() {
        if token.isEmpty { token = inbox ? VideoCueInbox.token : VideoCueRemote.token }
        ip = HTTPAPIServer.localIPAddress()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(inbox ? L("받은함 링크 (편집자가 파일 보내기)") : L("원격 링크 (브라우저)")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                .help(inbox ? L("편집자가 브라우저로 파일을 보내면 이 맥에 저장되고 'Inbox – 이름' 목록 끝에 추가됩니다. 자동으로 송출되지는 않습니다.") : "")
            if !remoteOn {
                Text(L("원격 제어가 꺼져 있어 링크가 열리지 않습니다.")).font(.caption).foregroundColor(.orange)
                Button(L("원격 제어 켜기")) {
                    APIAccess.enableForLinks()
                    engine.applyRemoteControl()
                    remoteOn = APIAccess.enabled
                }.cueKey()
                LinkButtonNote()
            } else {
                Text(link).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                HStack {
                    Button(L("복사")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }.cueKey()
                    Button(L("새 링크")) { token = inbox ? VideoCueInbox.newToken() : VideoCueRemote.newToken(); refresh() }.cueKey()
                        .help(L("새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다"))
                }
            }
        }
        .onAppear { refresh() }
    }
}

/// A small number field with its label above it (compact inspectors). Drag on it left / right to change the
/// value in steps; dragging higher up makes the steps bigger, lower makes them finer. Typing still works.
struct MiniNum: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var digits = 0
    var width: CGFloat = 58
    var step: Double
    @ViewState private var dragStart: Double? = nil

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, digits: Int = 0, width: CGFloat = 58, step: Double? = nil) {
        self.title = title; self._value = value; self.range = range; self.digits = digits; self.width = width
        self.step = step ?? (digits == 0 ? 1 : digits == 1 ? 0.1 : 0.01)
    }

    private func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1).fixedSize()
            TextField("", value: Binding(get: { value }, set: { value = clamp($0) }),
                      format: .number.precision(.fractionLength(0...digits)))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .frame(width: width)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { g in
                            if dragStart == nil { dragStart = value }
                            // 1 step per 4 points sideways; each 60 points up = steps ×10, down = ÷10
                            let scale = pow(10, max(-2, min(2, -Double(g.translation.height) / 60)))
                            let steps = (Double(g.translation.width) / 4).rounded()
                            let raw = (dragStart ?? value) + steps * step * scale
                            let q = step * scale
                            value = clamp((raw / q).rounded() * q)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .help(L("좌우로 끌어 값 바꾸기 · 위로 끌면 큰 단위, 아래로 끌면 작은 단위"))
        }
    }
}

extension VideoCue.OffAction {
    var label: String {
        switch self {
        case .nothing: return L("아무것도 안 함")
        case .pause: return L("일시정지 (돌아오면 계속)")
        case .stop: return L("멈추고 다음 큐 준비")
        }
    }
}

/// Playlists as tabs: click = show (GO plays from it; what plays keeps playing), + = new, right-click = rename / delete.
private struct CueListTabs<P: CuePlayerControl>: View {
    @ObservedObject var cue: P
    @ViewState private var renaming: Int? = nil
    @ViewState private var name = ""
    @ViewState private var packaging = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(0..<cue.tabCount, id: \.self) { k in
                    if renaming == k {
                        TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 140)
                            .onSubmit { cue.renameList(k, name); renaming = nil }
                            .onExitCommand { renaming = nil }
                    } else {
                        Button { cue.showList(k) } label: {
                            Text(cue.listName(k)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                .padding(.horizontal, 10).frame(height: 24)
                                .foregroundColor(k == cue.shown ? .white : .secondary)
                                .replayKey(k == cue.shown ? Theme.accent : ReplayKey.neutral, radius: 4)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L("이름 바꾸기…")) { name = cue.listName(k); renaming = k }
                            Button(L("파일로 저장…")) { save(k) }
                            Button(L("패키지 만들기 (목록 + 미디어)…")) { package(k) }.disabled(packaging)
                            Button(L("미디어 다시 연결…")) { relink() }
                            Button(L("목록 삭제"), role: .destructive) { delete(k) }.disabled(cue.tabCount < 2)
                        }
                        .help(L("큐 목록 — 클릭: 이 목록에서 GO · 우클릭: 이름 · 삭제 (재생 중인 큐는 계속 재생)"))
                    }
                }
                Button { cue.addList(name: Lf("큐 목록 %@", "\(cue.tabCount + 1)")) } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                        .replayKey(ReplayKey.neutral, radius: 4)
                }
                .buttonStyle(.plain)
                .help(L("새 큐 목록"))
                if packaging {
                    ProgressView().controlSize(.small)
                    Text(L("패키지 만드는 중…")).font(.system(size: 11)).foregroundColor(.secondary)
                }
                Button { open() } label: {
                    Image(systemName: "folder").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                        .replayKey(ReplayKey.neutral, radius: 4)
                }
                .buttonStyle(.plain)
                .help(L("저장한 큐 목록 열기 (다른 프로덕션에서 만든 목록)"))
            }
            .padding(.horizontal, 10).padding(.top, 8)
        }
        .onChange(of: cue.tabCount) { _, _ in renaming = nil }
    }
}

extension CueListTabs {
    /// An empty list goes at once; one with cues asks (it cannot be brought back).
    fileprivate func delete(_ k: Int) {
        guard let own else { cue.removeList(k); return }      // the main Mac asks its own question
        let ids = own.allLists[k].cues.map(\.id)
        guard UIRules.holdsWork(items: ids.count) else { own.removeList(k); return }
        LossConfirm.ask(Lf("큐 목록 '%@'을(를) 삭제할까요?", own.listName(k)),
                        Lf("큐 %@개가 지워지고 되돌릴 수 없습니다.", "\(ids.count)"), L("삭제")) {
            if let i = own.allLists.firstIndex(where: { $0.cues.map(\.id) == ids }) { own.removeList(i) }
        }
    }

    private var own: VideoCueEngine? { cue as? VideoCueEngine }

    /// The main Mac's file browser, for the copy of its player (false = this Mac's own panels).
    private func onMain(_ title: String, _ kind: CueFiles.Kind, list k: Int? = nil, save: String? = nil, _ command: String) -> Bool {
        guard let remote = cue as? RemoteCuePlayer else { return false }
        let tab = k.map { remote.listName($0) }
        RemoteCue.shared.browser = CueBrowse(player: cue.number, title: title, kind: kind, saveName: save) { paths, name in
            var c = CueCommand(p: remote.number)
            c.i = k; c.value = tab; c.path = paths.first; c.name = name.isEmpty ? nil : name
            MainActor.assumeIsolated {
                RemoteCue.shared.send(command, c, result: { d in if let d { RemoteCue.shared.message = String(decoding: d, as: UTF8.self) } })
            }
        }
        return true
    }

    fileprivate func save(_ k: Int) {
        if onMain(L("메인 맥에 저장"), .folder, list: k, save: cue.listName(k), "listSave") { return }
        guard let cue = own else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: VideoCueList.fileExtension) ?? .json]
        p.nameFieldStringValue = cue.listName(k) + "." + VideoCueList.fileExtension
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try cue.saveList(k, to: url) } catch { NSAlert(error: error).runModal() }
    }

    /// Choose a folder: missing media in every playlist are found there by file name (also in subfolders).
    fileprivate func relink() {
        if onMain(L("메인 맥의 미디어 폴더"), .folder, "relink") { return }
        guard let cue = own else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = L("미디어가 있는 폴더를 고르세요 (하위 폴더도 찾습니다)")
        guard p.runModal() == .OK, let url = p.url else { return }
        let paths = Set(cue.allLists.flatMap { $0.cues.map(\.path) })
        DispatchQueue.global(qos: .userInitiated).async {
            let files = VideoCueList.files(in: url)
            let gone = paths.filter { !FileManager.default.fileExists(atPath: $0) }      // here: a disk that hangs must not stop main
            DispatchQueue.main.async {
                let (found, missing) = cue.relink(using: files, gone: gone)
                let a = NSAlert()
                a.messageText = Lf("미디어 %@개를 다시 연결했습니다.", "\(found)")
                if missing > 0 { a.informativeText = Lf("아직 찾지 못한 파일: %@개", "\(missing)") }
                NonModalAlert.show(a, focus: NSApp.isActive)     // 2.9.6: a main-queue block never runs a modal loop
            }
        }
    }

    /// A folder with the list and a copy of its media, to send to another Mac (it relinks itself on loading).
    fileprivate func package(_ k: Int) {
        if onMain(L("메인 맥에 패키지 만들기"), .folder, list: k, save: cue.listName(k), "listPackage") { return }
        guard let cue = own else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = cue.listName(k)
        p.message = L("이 이름의 폴더에 목록과 미디어 복사본을 넣습니다")
        guard p.runModal() == .OK, let url = p.url else { return }
        let l = cue.allLists.indices.contains(k) ? cue.allLists[k] : cue.list
        let name = url.lastPathComponent
        packaging = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try VideoCueEngine.package(l, name: name, into: url) }
            DispatchQueue.main.async {
                packaging = false
                switch result {
                case .success(let missing):
                    let a = NSAlert()
                    a.messageText = L("패키지를 만들었습니다.")
                    a.informativeText = missing > 0 ? Lf("찾지 못해 빠진 미디어 파일: %@개", "\(missing)") : url.path
                    // 2.9.6: non-modal (this main-queue block must not hold the API / tally while nobody clicks)
                    NonModalAlert.show(a, focus: NSApp.isActive) { _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }
                case .failure(VideoCueList.PackageError.holdsMedia):
                    let a = NSAlert(); a.messageText = L("이 폴더에 목록의 미디어가 있습니다. 다른 이름이나 위치를 고르세요.")
                    NonModalAlert.show(a, focus: NSApp.isActive)
                case .failure(VideoCueList.PackageError.notPackage):
                    let a = NSAlert(); a.messageText = L("이 폴더에는 패키지가 아닌 파일이 있어 바꾸지 않았습니다. 다른 이름이나 위치를 고르세요.")
                    NonModalAlert.show(a, focus: NSApp.isActive)
                case .failure(let e): NonModalAlert.show(NSAlert(error: e), focus: NSApp.isActive)
                }
            }
        }
    }

    fileprivate func open() {
        if onMain(L("메인 맥의 큐 목록 열기"), .list, "listLoad") { return }
        guard let cue = own else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: VideoCueList.fileExtension) ?? .json, .json]
        guard p.runModal() == .OK, let url = p.url else { return }
        // reading the file and checking its media (maybe on a NAS) happen off the main thread
        DispatchQueue.global(qos: .userInitiated).async {
            let read = Result { try VideoCueEngine.readList(from: url) }
            DispatchQueue.main.async {
                switch read {
                case .success(let (l, missing)):
                    cue.addLoadedList(l, from: url)
                    if missing > 0 {
                        let a = NSAlert()
                        a.messageText = Lf("미디어 파일 %@개를 이 맥에서 찾지 못했습니다.", "\(missing)")
                        a.informativeText = L("목록은 열렸습니다. 미디어가 있는 폴더를 고르면 파일 이름으로 찾아 연결합니다.")
                        a.addButton(withTitle: L("폴더 선택…"))
                        a.addButton(withTitle: L("나중에"))
                        // 2.9.6: non-modal (this main-queue block must not hold the API / tally while nobody clicks)
                        NonModalAlert.show(a, focus: NSApp.isActive) { r in if r == .alertFirstButtonReturn { relink() } }
                    }
                case .failure:
                    let a = NSAlert(); a.messageText = L("큐 목록 파일이 아닙니다.")
                    NonModalAlert.show(a, focus: NSApp.isActive)
                }
            }
        }
    }
}

/// The list's switch settings: set every cue at once (a cue can still differ in its own settings).
private struct CueSwitchSettings<P: CuePlayerControl>: View {
    @ObservedObject var cue: P

    var body: some View {
        let cues = cue.list.cues
        // an empty list: what cues added later will get
        let allGo = cues.isEmpty ? (cue.list.goOnAirDefault ?? false) : cues.allSatisfy(\.goOnAir), someGo = cues.contains(where: \.goOnAir)
        let offs = Set(cues.map(\.offAction))
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { allGo }, set: { cue.applySwitchSettings(goOnAir: $0) })) {
                Text(L("Program으로 가면 다음 큐 시작")).font(.system(size: 11))
            }
            .toggleStyle(.checkbox)
            .help(someGo && !allGo ? L("일부 큐만 켜져 있습니다 — 누르면 모든 큐에 적용") : L("모든 큐에 적용 (큐마다 오른쪽 설정에서 예외 가능)"))
            if someGo && !allGo { Text(L("(일부)")).font(.system(size: 10)).foregroundColor(.secondary) }
            Spacer(minLength: 0)
            Text(L("Program에서 빠지면")).font(.system(size: 11)).foregroundColor(.secondary)
            Picker("", selection: Binding(get: { offs.count == 1 ? offs.first! : (cue.list.offActionDefault ?? .nothing) },
                                          set: { cue.applySwitchSettings(offAction: $0) })) {
                ForEach(VideoCue.OffAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 190)
            .help(offs.count > 1 ? L("큐마다 다릅니다 — 고르면 모든 큐에 적용") : L("모든 큐에 적용 (큐마다 예외 가능)"))
            if offs.count > 1 { Text(L("(큐마다 다름)")).font(.system(size: 10)).foregroundColor(.secondary) }
        }
    }
}

/// A group's header row: collapse, colour, name, play-through, GO for the group; drop cues / files on it.
private struct CueGroupHeader<P: CuePlayerControl>: View {
    @ObservedObject var cue: P
    let group: CueGroup
    let count: Int
    @ViewState private var renaming = false
    @ViewState private var name = ""
    @ViewState private var targeted = false

    private var colors: [String] { ["#5B8DEF", "#E5534B", "#F0A030", "#3FB950", "#A371F7", "#8B949E"] }

    var body: some View {
        HStack(spacing: 8) {
            Button { cue.updateGroup(group.id) { $0.collapsed.toggle() } } label: {
                Image(systemName: group.collapsed ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .bold)).frame(width: 16)
            }
            .buttonStyle(.plain)
            Button { cue.goGroup(group.id) } label: {
                Image(systemName: "play.fill").font(.system(size: 11)).foregroundColor(Theme.preview)
                    .frame(width: 26, height: 22).replayKey(ReplayKey.neutral, radius: 4)
            }
            .buttonStyle(.plain).disabled(count == 0)
            .help(L("그룹의 첫 큐부터 시작"))
            Circle().fill(Color(talentHex: group.color)).frame(width: 10, height: 10)
            if renaming {
                TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 180)
                    .onSubmit { let n = name; cue.updateGroup(group.id) { $0.name = n }; renaming = false }
                    .onExitCommand { renaming = false }
            } else {
                Text(group.name).font(.system(size: 12, weight: .bold)).lineLimit(1)
                    .onTapGesture(count: 2) { name = group.name; renaming = true }
            }
            Text(Lf("%@개", "\(count)")).font(.caption).foregroundColor(.secondary)
            Spacer()
            Toggle(isOn: Binding(get: { cue.list.cues.first { $0.group == group.id }?.goOnAir ?? false },
                                 set: { cue.setGroupStart(group.id, onAir: $0) })) {
                Text(L("Program에서 시작")).font(.system(size: 11))
            }
            .toggleStyle(.checkbox).disabled(count == 0)
            .help(L("켜면 입력을 Program에 올릴 때 시작합니다. 끄면 GO를 기다립니다."))
            Toggle(isOn: Binding(get: { group.playThrough }, set: { v in cue.updateGroup(group.id) { $0.playThrough = v } })) {
                Text(L("이어서 재생")).font(.system(size: 11))
            }
            .toggleStyle(.checkbox)
            .help(L("켜면 GO 한 번에 그룹의 큐가 차례로 재생되고, 마지막 큐는 자기 끝 동작을 따릅니다."))
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(talentHex: group.color).opacity(0.18)))
        .overlay(alignment: .leading) { Rectangle().fill(Color(talentHex: group.color)).frame(width: 3) }
        .contentShape(Rectangle())
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: targeted ? 2 : 0))
        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(get: { targeted }, set: { targeted = $0 })) { providers in
            VideoCuePlayerWindow.dropCues(providers, .group(group.id), cue)
        }
        .contextMenu {
            Button(L("이름 바꾸기…")) { name = group.name; renaming = true }
            Menu(L("색")) {
                ForEach(colors, id: \.self) { c in Button(c == group.color ? "✓ " + c : c) { cue.updateGroup(group.id) { $0.color = c } } }
            }
            Divider()
            Button(L("그룹 해제 (큐는 남김)")) { cue.removeGroup(group.id) }
        }
    }
}

/// Fade in / out of a cue, right in its row: click to change.
private struct CueFadeChip: View {
    @Binding var c: VideoCue
    @ViewState private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Text(String(format: "↗%.1f ↘%.1f", c.fadeIn, c.fadeOut)).font(.caption.monospacedDigit())
                .foregroundColor(c.fadeIn > 0 || c.fadeOut > 0 ? .primary : .secondary.opacity(0.6))
                .padding(.horizontal, 5).frame(height: 18)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(L("페이드 인 / 아웃 (초) — 클릭해서 바꾸기"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                MiniNum(L("페이드 인"), value: $c.fadeIn, range: 0...30, digits: 1)
                MiniNum(L("페이드 아웃"), value: $c.fadeOut, range: 0...30, digits: 1)
                Text(L("시작할 때 검은 화면에서, 멈추거나 '검은 화면으로' 끝날 때 검은 화면으로. 다음 큐로 넘어갈 때는 다음 큐의 페이드 인으로 크로스페이드합니다."))
                    .font(.caption).foregroundColor(.secondary).frame(width: 260, alignment: .leading)
            }
            .padding(12)
        }
    }
}

/// Drop on a cue row: the upper half puts it before the cue, the lower half after it; shows where (blue line).
private struct CueRowDrop: DropDelegate {
    let id: UUID
    let rowHeight: CGFloat
    let mark: (UUID?, Bool) -> Void
    let perform: ([NSItemProvider], Bool) -> Bool

    private func after(_ info: DropInfo) -> Bool { info.location.y > rowHeight / 2 }
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL, .plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { mark(id, after(info)); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { mark(nil, false) }
    func performDrop(info: DropInfo) -> Bool {
        let a = after(info)
        mark(nil, false)
        return perform(info.itemProviders(for: [.fileURL, .plainText]), a)
    }
}
