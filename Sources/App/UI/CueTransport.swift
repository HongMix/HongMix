import SwiftUI

/// Show Lock: what changes a picture that is on air is asked about, like the other on-air controls.
private func onAirControl<P: CuePlayerControl>(_ player: P, _ go: @escaping () -> Void) {
    // the main Mac's player (Mac link): the main Mac says when to ask
    guard let own = player as? VideoCueEngine, !VideoCueEngine.offAir(own) else { return go() }
    ShowLock.run(L("Video Cue 조작"), go)
}

/// Under the Preview / Output monitor for a Video Cue input: what one GO plays (a group that plays through, or one
/// cue) handled as one video: restart, play / pause, clip before / after, a bar over the whole item, the time left
/// (red in the last 10 seconds). The name opens the playlist, to put another item next.
struct CueTransportBar<P: CuePlayerControl>: View {
    @ObservedObject var player: P
    @ViewState private var scrub: Double? = nil

    var body: some View {
        Ticker(every: player.liveRunning && !player.livePaused ? 0.1 : 0.5) { _ in     // paused: a jump still shows
            let t = player.transport
            HStack(spacing: 6) {
                key("backward.end.fill", L("처음부터 (Restart)")) { onAirControl(player) { player.transportRestart() } }.disabled(t == nil)
                key(t?.running == true && t?.paused == false ? "pause.fill" : "play.fill",
                    t?.running == true && t?.paused == false ? L("일시정지") : L("재생")) { onAirControl(player) { player.transportPlay() } }.disabled(t == nil)
                if let t, t.item.cues.count > 1 {
                    key("chevron.left", L("이전 클립")) { onAirControl(player) { player.transportPrevious() } }
                    key("chevron.right", L("다음 클립")) { onAirControl(player) { player.transportNext() } }.disabled(t.item.index + 1 >= t.item.cues.count)
                }
                CueItemMenu(player: player, transport: t).equatable().frame(maxWidth: 170, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                if let t { bar(t) } else { Spacer(minLength: 0) }
                CueTimeLeft(transport: t)
            }
            .padding(.horizontal, 6)
        }
    }

    private func bar(_ t: VideoCueEngine.Transport) -> some View {
        // the whole item; only the clip while a clip's length isn't known yet
        let whole = t.item.total != nil
        let length = max(0.001, t.item.total ?? t.clipLength ?? 0.001), now = scrub ?? (whole ? t.elapsed : nil) ?? t.offset
        return GeometryReader { g in
            let x = { (s: Double) -> CGFloat in CGFloat(min(1, max(0, s / length))) * g.size.width }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.6)).frame(height: 8)
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: x(now), height: 8)
                if whole, let starts = t.item.starts {
                    ForEach(Array(starts.enumerated().dropFirst()), id: \.offset) { _, s in
                        Rectangle().fill(Color.white.opacity(0.6)).frame(width: 1, height: 12).offset(x: x(s))
                    }
                }
                Rectangle().fill(Color.white).frame(width: 2, height: 16).offset(x: x(now) - 1)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // on release only: another clip means opening its file
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in scrub = Double(min(max(0, v.location.x), g.size.width) / max(1, g.size.width)) * length }
                .onEnded { _ in if let s = scrub { onAirControl(player) { player.transportSeek(s) } }; scrub = nil })
        }
        .frame(height: 20)
        .help(L("클릭·드래그로 위치 이동"))
    }

    private func key(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                .frame(width: 26, height: 20).background(Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: 3)).hmBevel(cornerRadius: 3)
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// "Rider 12 · 2/5": a click lists the playlist's items; the one picked is next.
/// Equatable: the bar ticks ten times a second while playing, and an open menu must not be rebuilt each time.
struct CueItemMenu<P: CuePlayerControl>: View, Equatable {
    let player: P
    private let title: String, help: String, names: [String], firsts: [Int]

    init(player: P, transport: VideoCueEngine.Transport?) {
        self.player = player
        title = transport.map { t in t.item.name + (t.item.cues.count > 1 ? " · \(t.item.index + 1)/\(t.item.cues.count)" : "") } ?? "—"
        help = transport.map { $0.item.cues[$0.item.index].note }.flatMap { $0.isEmpty ? nil : $0 } ?? L("다음에 재생할 항목 고르기")
        let p = player.list.pickable
        names = p.map(\.name); firsts = p.map(\.first)
    }

    static func == (a: CueItemMenu, b: CueItemMenu) -> Bool {
        a.player === b.player && a.title == b.title && a.help == b.help && a.names == b.names && a.firsts == b.firsts
    }

    var body: some View {
        Menu {
            ForEach(Array(zip(firsts, names)), id: \.0) { first, name in Button(name) { player.prepare(first) } }
        } label: {
            Text(title).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .font(.system(size: 11, weight: .semibold))
        .help(help)
    }
}

struct CueTimeLeft: View {
    let transport: VideoCueEngine.Transport?
    var body: some View {
        let left = transport?.remaining
        Text(left.map { "−" + VideoCuePlayerWindow.clock($0) } ?? "–:––")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundColor(transport?.running == true && (left ?? 99) <= 10 ? .red : .white)
            .fixedSize()
            .help(L("남은 시간"))
    }
}

/// Input tile of a Video Cue with items in its playlist: play / pause, the item, the time left.
struct TileCueStrip: View {
    @ObservedObject var player: VideoCueEngine

    var body: some View {
        if player.list.groups?.contains(where: \.item) == true {
            Ticker(every: player.liveRunning && !player.livePaused ? 0.2 : 1) { _ in
                let t = player.transport, on = t?.running == true && t?.paused == false
                HStack(spacing: 5) {
                    Button { onAirControl(player) { player.transportPlay() } } label: { Image(systemName: on ? "pause.fill" : "play.fill").frame(width: 22, height: 16) }
                        .help(on ? L("일시정지") : L("재생"))
                    CueItemMenu(player: player, transport: t).equatable()
                    Spacer(minLength: 0)
                    CueTimeLeft(transport: t)
                }
            }
            .font(.system(size: 10))
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Theme.panel.opacity(0.9))
        }
    }
}
