import SwiftUI
import UniformTypeIdentifiers
import Combine

/// Tools › Audio Player: the music player (design: docs/research/audio-player-design.md), laid out like the Video Cue
/// window: what plays, the time and the keys on the left, the playlists (tabs) and their tracks on the right.
/// The module in the module dock is the narrow version. Its sound is the "Audio Player" strip in the audio mixer.
struct AudioPlayerWindow: View {
    @ObservedObject private var player = AudioPlayerEngine.shared

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                AudioPlayerNowPlaying(player: player, clock: player.clock, compact: false)
                AudioPlayerKeys(player: player, compact: false)
                AudioPlayerFaderHint()
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(width: 380)
            Divider()
            VStack(spacing: 0) {
                AudioPlaylistTabs(player: player, compact: false)
                HStack {
                    Text(L("곡 목록")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                    Spacer()
                    Button(L("파일 추가…")) { addFiles() }.cueKey()
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                AudioTrackList(player: player, compact: false)
                    .padding(.horizontal, 6).padding(.bottom, 8)
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
    }

    private func addFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.allowedContentTypes = [.audio, .folder]
        guard p.runModal() == .OK else { return }
        let urls = p.urls
        DispatchQueue.global(qos: .userInitiated).async {      // a NAS folder is listed off the main thread
            let paths = AudioPlayOrder.audioFiles(in: urls)
            DispatchQueue.main.async { player.add(paths: paths) }
        }
    }
}

/// 2.9.6: the "Audio Player" mixer strip starts at −∞ (silent). Until it exists or while its fader is down, a short
/// caption says where the sound goes and what to raise. Watches only the strip's volume, not the whole input.
private struct AudioPlayerFaderHint: View {
    @Environment(SwitcherEngine.self) private var engine

    var body: some View {
        if let input = engine.inputsForGrid.first(where: { $0.kind == .audioPlayer }) {
            Silent(input: input)
        } else {
            caption(L("첫 곡을 재생하면 오디오 믹서에 'Audio Player' 채널이 생깁니다. 처음에는 −∞(무음)이니 그 페이더를 올리세요."))
        }
    }

    private struct Silent: View {
        let input: InputSource
        @ViewState private var silent = false
        var body: some View {
            Group {
                if silent { AudioPlayerFaderHint.caption(L("'Audio Player' 채널 페이더가 −∞(무음)입니다. 오디오 믹서에서 올리면 들립니다.")) }
            }
            // 3.0.1: set only on a change — a write of the same value re-rendered the view, which subscribed again,
            // got the current value again … (main thread busy forever while the Audio Player window was open)
            .onReceive(input.$volume.map { $0 <= 0 }.removeDuplicates()) { if silent != $0 { silent = $0 } }
        }
    }

    fileprivate static func caption(_ text: String) -> some View {
        Label(text, systemImage: "speaker.slash")
            .font(.caption).foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func caption(_ text: String) -> some View { Self.caption(text) }
}

/// Module dock version: tabs (with more than one playlist), what plays, the tracks, the keys.
struct AudioPlayerModule: View {
    @ObservedObject private var player = AudioPlayerEngine.shared

    var body: some View {
        VStack(spacing: 6) {
            if player.doc.lists.count > 1 { AudioPlaylistTabs(player: player, compact: true) }
            AudioPlayerNowPlaying(player: player, clock: player.clock, compact: true).padding(.horizontal, 8)
            AudioTrackList(player: player, compact: true).padding(.horizontal, 6)
            AudioPlayerKeys(player: player, compact: true).padding(.horizontal, 6)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Playlist tabs

/// Playlists as tabs, as in Video Cue: click = show (▶ plays from it; what plays keeps playing), + = new,
/// right-click = rename / save / delete, folder = open a saved playlist.
extension AudioPlaylist {
    /// 2.9.6: the automatic name ("Playlist 1" / "재생목록 2") follows the UI language; a name the user typed stays.
    var displayName: String {
        for prefix in ["Playlist ", "재생목록 "] where name.hasPrefix(prefix) {
            if let n = Int(name.dropFirst(prefix.count)) { return Lf("재생목록 %@", "\(n)") }
        }
        return name
    }
}

struct AudioPlaylistTabs: View {
    @ObservedObject var player: AudioPlayerEngine
    let compact: Bool
    @ViewState private var renaming: Int? = nil
    @ViewState private var name = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(player.doc.lists.indices, id: \.self) { k in
                    if renaming == k {
                        TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 140)
                            .onSubmit { player.renameList(k, name); renaming = nil }
                            .onExitCommand { renaming = nil }
                    } else {
                        tab(k)
                    }
                }
                if !compact {
                    small("plus", L("새 재생목록")) { player.addList(name: Lf("재생목록 %@", "\(player.doc.lists.count + 1)")) }
                    small("folder", L("저장한 재생목록 열기")) { open() }
                }
            }
            .padding(.horizontal, compact ? 6 : 10).padding(.top, compact ? 0 : 8)
        }
        .onChange(of: player.doc.lists.count) { _, _ in renaming = nil }
    }

    private func tab(_ k: Int) -> some View {
        let shown = k == player.doc.shown
        let playing = player.current.map { c in player.doc.lists[k].tracks.contains { $0.id == c } } ?? false
        return Button { player.showList(k) } label: {
            HStack(spacing: 4) {
                if playing { Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)) }
                Text(player.doc.lists[k].displayName).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, compact ? 8 : 10).frame(height: compact ? 22 : 24)
            .foregroundColor(shown ? .white : .secondary)
            .replayKey(shown ? Theme.accent : ReplayKey.neutral, radius: 4)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("이름 바꾸기…")) { name = player.doc.lists[k].name; renaming = k }
            Button(L("파일로 저장…")) { save(k) }
            Button(L("재생목록 삭제"), role: .destructive) { delete(k) }.disabled(player.doc.lists.count < 2)
        }
        .help(L("재생목록 — 클릭: 보기 (▶는 이 목록에서 재생) · 우클릭: 이름 · 저장 · 삭제 (재생 중인 곡은 계속)"))
    }

    /// An empty playlist goes at once; one with tracks asks (it cannot be brought back).
    private func delete(_ k: Int) {
        let list = player.doc.lists[k]
        guard UIRules.holdsWork(items: list.tracks.count) else { player.removeList(k); return }
        LossConfirm.ask(Lf("재생목록 '%@'을(를) 삭제할까요?", list.displayName),
                        Lf("곡 %@개의 목록이 지워지고 되돌릴 수 없습니다. 음악 파일은 그대로입니다.", "\(list.tracks.count)"), L("삭제")) {
            if let i = player.doc.lists.firstIndex(where: { $0.id == list.id }) { player.removeList(i) }
        }
    }

    private func small(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                .replayKey(ReplayKey.neutral, radius: 4)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func save(_ k: Int) {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: AudioPlaylist.fileExtension) ?? .json]
        p.nameFieldStringValue = player.doc.lists[k].name + "." + AudioPlaylist.fileExtension
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try player.saveList(k, to: url) } catch { NSAlert(error: error).runModal() }
    }

    private func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: AudioPlaylist.fileExtension) ?? .json]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try player.openList(from: url) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - Track list

/// The shown playlist: drop files / folders (where dropped, or last), drag to reorder, ⌫ removes,
/// double-click / Enter plays now (crossfades when something plays).
struct AudioTrackList: View {
    @ObservedObject var player: AudioPlayerEngine
    let compact: Bool
    @ViewState private var selection = Set<UUID>()
    @ViewState private var dropTargeted = false

    var body: some View {
        let next = player.upNext       // once per redraw, not per row
        return List(selection: $selection) {
            ForEach(Array(player.doc.tracks.enumerated()), id: \.element.id) { i, t in
                row(i, t, next: next).tag(t.id)
                    .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .onMove { player.move($0, to: $1) }
            .onInsert(of: [.fileURL]) { index, providers in
                Self.loadPaths(providers) { player.add(paths: $0, at: index) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if player.doc.tracks.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "music.note.list").font(.system(size: 26)).foregroundColor(.secondary)
                    Text(L("음악 파일이나 폴더를 여기로 끌어 오세요")).font(.system(size: 12)).foregroundColor(.secondary)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: dropTargeted ? 2 : 0))
        // drops on the empty list / below the rows: files go last
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { dropTargeted }, set: { dropTargeted = $0 })) { providers in
            Self.loadPaths(providers) { player.add(paths: $0) }
            return true
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, ids.count == 1 { Button(L("지금 재생")) { player.play(id) } }
            Button(L("목록에서 빼기")) { player.remove(ids) }
        } primaryAction: { ids in
            if let id = ids.first { player.play(id) }
        }
        .onDeleteCommand { player.remove(selection) }
        .onChange(of: selection) { _, s in if s.count == 1 { player.selected = s.first } }
        .onChange(of: player.doc.shown) { _, _ in selection = [] }
    }

    private func row(_ i: Int, _ t: AudioTrack, next upNext: UUID?) -> some View {
        let live = player.current == t.id
        let next = !live && upNext == t.id
        // only the stored check: no disk access while drawing (a gone file is found off the main thread)
        let bad: String? = { if case .unusable(let why)? = player.checks[t.path] { return why } else { return nil } }()
        return HStack(spacing: compact ? 6 : 8) {
            Text("\(i + 1)").font(.system(size: compact ? 11 : 12, weight: .bold).monospacedDigit())
                .foregroundColor(compact ? .secondary : .primary).frame(width: compact ? 20 : 26, alignment: .trailing)
            Button {
                if live { player.togglePlay() } else { player.play(t.id) }
            } label: {
                Image(systemName: live && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 11)).foregroundColor(live ? .white : Theme.preview)
                    .frame(width: 26, height: 22)
                    .replayKey(live && player.paused ? Theme.accent : ReplayKey.neutral, radius: 4)
            }
            .buttonStyle(.plain)
            .disabled(bad != nil)
            .help(live ? L("재생 / 일시정지 (Space)") : L("지금 재생 (더블클릭·↩도 같음, 재생 중이면 크로스페이드)"))
            if let bad {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundColor(.orange).help(bad)
            }
            Text(t.name).font(.system(size: compact ? 12 : 13, weight: live ? .bold : .regular)).lineLimit(1)
                .foregroundColor(bad != nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(player.lengths[t.path].map(AudioPlayerNowPlaying.time) ?? "")
                .font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
        }
        .padding(.horizontal, compact ? 4 : 8).padding(.vertical, compact ? 3 : 6)
        .background(RoundedRectangle(cornerRadius: 4).fill(live ? Theme.live.opacity(0.35) : Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(next ? Theme.preview : .clear, lineWidth: 1.5))
        .help(bad ?? t.path)
    }

    /// Dropped files / folders → audio file paths; folders are listed off the main thread (a NAS folder could stall the UI).
    static func loadPaths(_ providers: [NSItemProvider], _ done: @escaping ([String]) -> Void) {
        var urls = [URL?](repeating: nil, count: providers.count)
        let wait = DispatchGroup(), lock = NSLock()
        for (k, p) in providers.enumerated() {
            wait.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in lock.lock(); urls[k] = url; lock.unlock(); wait.leave() }
        }
        wait.notify(queue: .global(qos: .userInitiated)) {
            let found = AudioPlayOrder.audioFiles(in: urls.compactMap { $0 })
            DispatchQueue.main.async { done(found) }
        }
    }
}

// MARK: - Keys

/// Window: a big PLAY / PAUSE key like Video Cue's GO, ⏮ STOP ⏭ under it, then shuffle / repeat / crossfade.
/// Module: one row of small keys.
struct AudioPlayerKeys: View {
    @ObservedObject var player: AudioPlayerEngine
    let compact: Bool

    var body: some View {
        if compact {
            HStack(spacing: 4) {
                small("backward.end.fill", L("이전 곡 (3초가 지났으면 처음부터)")) { player.previous() }
                playKey(height: 36, size: 18)
                small("stop.fill", L("정지 (짧게 페이드아웃)")) { player.stop() }
                small("forward.end.fill", L("다음 곡 (크로스페이드)")) { player.next() }
                shuffleKey(width: 30); repeatKey(width: 30); crossfadeMenu(width: 46)
            }
        } else {
            VStack(spacing: 8) {
                playKey(height: 84, size: 34)
                    .keyboardShortcut(.space, modifiers: [])      // window only: Space in the main window stays the switcher's
                HStack(spacing: 8) {
                    wide("backward.end.fill", L("이전 곡 (3초가 지났으면 처음부터)")) { player.previous() }
                    wide("stop.fill", L("정지 (짧게 페이드아웃)")) { player.stop() }
                    wide("forward.end.fill", L("다음 곡 (크로스페이드)")) { player.next() }
                }
                HStack(spacing: 8) {
                    shuffleKey(width: nil); repeatKey(width: nil); crossfadeMenu(width: nil)
                }
            }
        }
    }

    private func playKey(height: CGFloat, size: CGFloat) -> some View {
        Button { if !TypingKeys.toField() { player.togglePlay() } } label: {      // Space in a playlist name
            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                .font(.system(size: size, weight: .heavy)).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: height)
                .replayKey(player.playing ? Theme.live : Color(red: 0.16, green: 0.55, blue: 0.25), radius: compact ? 4 : 8)
        }
        .buttonStyle(.plain)
        .disabled(player.doc.tracks.isEmpty && player.current == nil)
        .help(L("재생 / 일시정지 (Space)"))
    }

    private func shuffleKey(width: CGFloat?) -> some View {
        toggleKey("shuffle", L("셔플"), title: compact ? nil : L("셔플"), lit: player.doc.shuffle, width: width) { player.doc.shuffle.toggle() }
    }

    private func repeatKey(width: CGFloat?) -> some View {
        let r = player.doc.repeatMode
        return toggleKey(r == .one ? "repeat.1" : "repeat",
                         r == .off ? L("반복 꺼짐 — 누르면 목록 반복") : r == .all ? L("목록 반복 — 누르면 한 곡 반복") : L("한 곡 반복 — 누르면 반복 꺼짐"),
                         title: compact ? nil : (r == .off ? L("반복") : r == .all ? L("목록 반복") : L("한 곡 반복")),
                         lit: r != .off, width: width) { player.doc.repeatMode = r.next }
    }

    private func crossfadeMenu(width: CGFloat?) -> some View {
        Menu {
            ForEach([0.0, 1, 2, 3, 5, 8, 12], id: \.self) { s in
                Button((player.doc.crossfade == s ? "✓ " : "") + (s == 0 ? L("크로스페이드 없음 (바로 이어서)") : Lf("%@초", "\(Int(s))"))) {
                    player.doc.crossfade = s
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 11, weight: .bold))
                Text(player.doc.crossfade == 0 ? L("컷") : "\(Int(player.doc.crossfade)) s").font(.system(size: compact ? 11 : 13, weight: .bold))
            }
            .foregroundColor(.white).frame(maxWidth: width == nil ? .infinity : width, minHeight: 36)
            .frame(width: width)
            .replayKey(player.doc.crossfade > 0 ? Theme.accent : ReplayKey.neutral, radius: compact ? 4 : 6)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(L("크로스페이드: 다음 곡이 이만큼 겹쳐서 들어옵니다"))
    }

    private func toggleKey(_ symbol: String, _ help: String, title: String?, lit: Bool, width: CGFloat?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                if let title { Text(title).font(.system(size: 12, weight: .bold)).lineLimit(1) }
            }
            .foregroundColor(.white).frame(maxWidth: width == nil ? .infinity : width, minHeight: 36)
            .frame(width: width)
            .replayKey(lit ? Theme.accent : ReplayKey.neutral, radius: compact ? 4 : 6)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func wide(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 36).replayKey(ReplayKey.neutral, radius: 6)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func small(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                .frame(width: 30, height: 36).replayKey(ReplayKey.neutral, radius: 4)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Now playing

/// What plays, the remaining time, the seek bar and what's next: the only part that redraws while a track plays.
struct AudioPlayerNowPlaying: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject var clock: AudioPlayerClock
    let compact: Bool
    @ViewState private var scrub: Double?

    static func time(_ s: Double) -> String { let t = Int(max(0, s).rounded(.down)); return String(format: "%d:%02d", t / 60, t % 60) }

    var body: some View {
        let remaining = clock.duration > 0 ? clock.duration - clock.position : nil
        let big = Text(remaining.map { "−" + VideoCuePlayerWindow.clock($0) } ?? VideoCuePlayerWindow.clock(0))
            .font(.system(size: compact ? 22 : 54, weight: .bold, design: .monospaced))
            .foregroundColor(player.current == nil ? Color.white.opacity(0.18) : (remaining ?? 99) < 10 ? Theme.live : .white)
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            if compact {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(player.track(player.current)?.name ?? "—").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    big
                }
            } else {
                line(L("재생 중"), player.track(player.current)?.name ?? "—", color: .primary)
                big
            }
            HStack(spacing: 6) {
                Slider(value: Binding(get: { scrub ?? clock.position }, set: { scrub = $0 }),
                       in: 0...max(1, clock.duration)) { editing in
                    if !editing, let s = scrub { player.seek(s); scrub = nil }
                }
                .controlSize(.small)
                .disabled(player.current == nil || clock.duration <= 0)
                Text("\(Self.time(scrub ?? clock.position)) / \(Self.time(clock.duration))")
                    .font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
            }
            line(L("다음"), player.track(player.upNext)?.name ?? "—", color: Theme.preview)
        }
    }

    private func line(_ label: String, _ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).textCase(.uppercase).font(.system(size: compact ? 9 : 10, weight: .bold)).foregroundColor(.secondary)
                .frame(width: compact ? nil : 64, alignment: .leading)
            Text(text).font(.system(size: compact ? 11 : 15, weight: .semibold)).foregroundColor(color).lineLimit(1)
        }
    }
}
