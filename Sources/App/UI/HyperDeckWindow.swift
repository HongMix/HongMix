import SwiftUI

/// Tools › HyperDeck: a Blackmagic HyperDeck as a playback deck. Transport and clip list on top; below, the link
/// to the HongMix input that shows the deck (on Program = play, off Program = the chosen action).
struct HyperDeckWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var deck = HyperDeckEngine.shared

    private var s: HyperDeckState { deck.state }
    private var live: Bool { deck.status == .connected }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            transport.padding(12)
            Divider()
            clips
            Divider()
            link.padding(12)
        }
        .frame(minWidth: 480, minHeight: 480)
        .background(Theme.window)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            statusPill
            TextField(L("HyperDeck 주소 (IP)"), text: $deck.host).textFieldStyle(.roundedBorder).frame(width: 160)
                .onSubmit { deck.connect() }
            Button(deck.status == .off ? L("연결하기") : L("연결 끊기")) {
                deck.status == .off ? deck.connect() : deck.disconnect()
            }
            .disabled(deck.host.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
        .padding(10)
    }

    private var statusPill: some View {
        let (text, color): (String, Color) = switch deck.status {
        case .off: (L("꺼짐"), .gray)
        case .connecting: (L("연결 중…"), .orange)
        case .connected: (s.model.isEmpty ? "HyperDeck" : s.model, .green)
        case .failed(let why): (Lf("연결 안 됨: %@", why), .red)
        }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(color.opacity(0.15)))
        .help(text)
    }

    // MARK: Transport: where it is, what it plays, the buttons

    private var transport: some View {
        let clip = s.clips.first { $0.id == s.clipID }
        let color: Color = s.status == "record" ? .red : s.status == "play" ? .green : .secondary
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.timecode.isEmpty ? "--:--:--:--" : s.timecode)
                    .font(.system(size: 34, weight: .bold, design: .monospaced))
                Spacer()
                Text(s.status.isEmpty ? "—" : s.status.uppercased())
                    .font(.system(size: 13, weight: .heavy)).foregroundColor(color)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(color.opacity(0.15)))
            }
            Text(clip.map { "\($0.id)  \($0.name)" } ?? L("클립 없음")).font(.callout).foregroundColor(.secondary).lineLimit(1)
            HStack(spacing: 8) {
                button("backward.end.fill", L("클립 처음으로")) { deck.toStart() }
                button("play.fill", L("재생")) { deck.play() }
                button("stop.fill", L("정지")) { deck.stop() }
                button("record.circle", L("녹화")) { deck.record() }.foregroundColor(.red)
            }
            .disabled(!live)
            if !s.lastError.isEmpty {
                Label(Lf("HyperDeck: %@", s.lastError), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func button(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 16)).frame(width: 44, height: 30) }
            .buttonStyle(.bordered).help(help)
    }

    // MARK: Clips: a click cues it (ready on its first frame)

    private var clips: some View {
        Group {
            if s.clips.isEmpty {
                Text(live ? L("디스크에 클립이 없습니다") : L("HyperDeck에 연결하면 클립이 여기에 나옵니다"))
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(s.clips) { c in
                    HStack {
                        Text("\(c.id)").font(.system(.body, design: .monospaced)).foregroundColor(.secondary).frame(width: 30, alignment: .trailing)
                        Text(c.name).lineLimit(1)
                        Spacer()
                        Text(c.duration).font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
                    }
                    .fontWeight(c.id == s.clipID ? .bold : .regular)
                    .contentShape(Rectangle())
                    .onTapGesture { deck.cue(clip: c.id) }
                    .help(L("클릭: 이 클립 준비 (재생은 Program 또는 ▶)"))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Link to a HongMix input

    private var link: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("HongMix 입력"), selection: $deck.linkedInput) {
                Text(L("연결 안 함")).tag(UUID?.none)
                ForEach(engine.inputs) { i in Text(i.name).tag(UUID?.some(i.id)) }
            }
            Picker(L("Program에서 내려가면"), selection: $deck.offAction) {
                Text(L("계속 재생")).tag(HyperDeckLogic.OffAction.nothing)
                Text(L("정지")).tag(HyperDeckLogic.OffAction.stop)
                Text(L("정지하고 클립 처음으로")).tag(HyperDeckLogic.OffAction.rewind)
            }
            .disabled(deck.linkedInput == nil)
            Text(L("HyperDeck 화면을 받는 입력(캡처 카드 등)을 고르세요. 이 입력이 Program에 오르면 HyperDeck이 재생합니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }
}
