import SwiftUI
import UniformTypeIdentifiers

/// Tools › Audio Player: the music player (design: docs/research/audio-player-design.md). The window and the module
/// in the module dock are the same view; its sound is the "Audio Player" strip in the audio mixer.
struct AudioPlayerWindow: View {
    var body: some View {
        AudioPlayerPanel(player: .shared, compact: false)
            .padding(10)
            .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
    }
}

/// Module dock version (narrow column).
struct AudioPlayerModule: View {
    var body: some View { AudioPlayerPanel(player: .shared, compact: true).padding(6) }
}

struct AudioPlayerPanel: View {
    @ObservedObject var player: AudioPlayerEngine
    let compact: Bool
    @ViewState private var selection = Set<UUID>()
    @ViewState private var dropTargeted = false

    var body: some View {
        VStack(spacing: compact ? 6 : 10) {
            AudioPlayerNowPlaying(player: player, clock: player.clock, compact: compact)
            list
            transport
        }
    }

    // MARK: List

    private var list: some View {
        let next = player.upNext       // once per redraw, not per row
        return List(selection: $selection) {
            ForEach(Array(player.doc.tracks.enumerated()), id: \.element.id) { i, t in
                row(i, t, next: next).tag(t.id)
            }
            .onMove { player.move($0, to: $1) }
            .onInsert(of: [.fileURL]) { index, providers in
                AudioPlayerPanel.loadURLs(providers) { player.add(paths: $0, at: index) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.black.opacity(0.25)))
        .overlay {
            if player.doc.tracks.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "music.note.list").font(.system(size: 26)).foregroundColor(.secondary)
                    Text(L("음악 파일이나 폴더를 여기로 끌어 오세요")).font(.system(size: 12)).foregroundColor(.secondary)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.accent, lineWidth: dropTargeted ? 2 : 0))
        // drops on the empty list / below the rows: files go last
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { dropTargeted }, set: { dropTargeted = $0 })) { providers in
            AudioPlayerPanel.loadURLs(providers) { player.add(paths: $0) }
            return true
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, ids.count == 1 { Button(L("지금 재생")) { player.play(id) } }
            Button(L("목록에서 빼기")) { player.remove(ids) }
        } primaryAction: { ids in
            if let id = ids.first { player.play(id) }      // double-click / Enter: play now (crossfades)
        }
        .onDeleteCommand { player.remove(selection) }
        .onChange(of: selection) { _, s in if s.count == 1 { player.selected = s.first } }
    }

    private func row(_ i: Int, _ t: AudioTrack, next upNext: UUID?) -> some View {
        let live = player.current == t.id
        let next = !live && upNext == t.id
        // only the stored check: no disk access while drawing (a gone file is found off the main thread)
        let bad: String? = { if case .unusable(let why)? = player.checks[t.path] { return why } else { return nil } }()
        return HStack(spacing: 6) {
            Button {
                if live { player.togglePlay() } else { player.play(t.id) }
            } label: {
                Image(systemName: live && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 11)).foregroundColor(.white)
                    .frame(width: 28, height: 22)
                    .replayKey(live && player.paused ? Theme.accent : ReplayKey.neutral, radius: Theme.radius)
            }
            .buttonStyle(.plain)
            .disabled(bad != nil)
            Text("\(i + 1)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundColor(.secondary)
                .frame(width: 22, alignment: .trailing)
            if bad != nil { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundColor(.orange) }
            Text(t.name).font(.system(size: 12, weight: live ? .bold : .regular)).lineLimit(1)
                .foregroundColor(bad != nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(player.lengths[t.path].map(AudioPlayerNowPlaying.time) ?? "")
                .font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .listRowBackground(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(live ? Theme.live.opacity(0.55) : (next ? Theme.preview.opacity(0.22) : Color.clear)).padding(.horizontal, 2))
        .help(bad ?? t.path)
    }

    /// Dropped files / folders → audio file paths; folders are listed off the main thread (a NAS folder could stall the UI).
    static func loadURLs(_ providers: [NSItemProvider], _ done: @escaping ([String]) -> Void) {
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

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 6) {
            key("backward.end.fill", L("이전 곡 (3초가 지났으면 처음부터)")) { player.previous() }
            Button { player.togglePlay() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .replayKey(player.playing ? Theme.quickPlay : (player.paused ? Theme.accent : Theme.quickPlay), radius: Theme.radius)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(compact ? nil : KeyboardShortcut(.space, modifiers: []))   // window only: Space in the main window stays the switcher's
            .disabled(player.doc.tracks.isEmpty)
            .help(L("재생 / 일시정지 (Space)"))
            key("stop.fill", L("정지 (짧게 페이드아웃)")) { player.stop() }
            key("forward.end.fill", L("다음 곡 (크로스페이드)")) { player.next() }
            Divider().frame(height: 24)
            key("shuffle", L("셔플"), lit: player.doc.shuffle) { player.doc.shuffle.toggle() }
            key(player.doc.repeatMode == .one ? "repeat.1" : "repeat",
                player.doc.repeatMode == .off ? L("반복 꺼짐 — 누르면 목록 반복")
                    : player.doc.repeatMode == .all ? L("목록 반복 — 누르면 한 곡 반복") : L("한 곡 반복 — 누르면 반복 꺼짐"),
                lit: player.doc.repeatMode != .off) { player.doc.repeatMode = player.doc.repeatMode.next }
            crossfadeMenu
        }
    }

    private var crossfadeMenu: some View {
        Menu {
            ForEach([0.0, 1, 2, 3, 5, 8, 12], id: \.self) { s in
                Button((player.doc.crossfade == s ? "✓ " : "") + (s == 0 ? L("크로스페이드 없음 (바로 이어서)") : Lf("%@초", "\(Int(s))"))) {
                    player.doc.crossfade = s
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 10, weight: .bold))
                Text(player.doc.crossfade == 0 ? L("컷") : "\(Int(player.doc.crossfade)) s").font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.white).frame(width: compact ? 48 : 58, height: 36)
            .replayKey(player.doc.crossfade > 0 ? Theme.accent : ReplayKey.neutral, radius: Theme.radius)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(L("크로스페이드: 다음 곡이 이만큼 겹쳐서 들어옵니다"))
    }

    private func key(_ symbol: String, _ help: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                .frame(width: compact ? 30 : 36, height: 36).replayKey(lit ? Theme.accent : ReplayKey.neutral, radius: Theme.radius)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Title, remaining time and seek bar: the only part that redraws while a track plays.
struct AudioPlayerNowPlaying: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject var clock: AudioPlayerClock
    let compact: Bool
    @ViewState private var scrub: Double?

    static func time(_ s: Double) -> String { let t = Int(max(0, s).rounded(.down)); return String(format: "%d:%02d", t / 60, t % 60) }

    var body: some View {
        let remaining = clock.duration > 0 ? clock.duration - clock.position : nil
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(player.track(player.current)?.name ?? "—").font(.system(size: compact ? 12 : 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(remaining.map { "−" + Self.time($0) } ?? "0:00")
                    .font(.system(size: compact ? 22 : 28, weight: .bold, design: .monospaced))
                    .foregroundColor(player.current == nil ? Color.white.opacity(0.18) : (remaining ?? 99) < 10 ? Theme.live : .white)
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
            HStack(spacing: 6) {
                Text(L("다음")).textCase(.uppercase).font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                Text(player.track(player.upNext)?.name ?? "—").font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.preview).lineLimit(1)
            }
        }
        .padding(.horizontal, compact ? 2 : 4)
    }
}
