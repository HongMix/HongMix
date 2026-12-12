import SwiftUI

/// NDI receive health on the input tile: green ok, yellow = drops in the last 10 s or a late frame,
/// red = disconnected / no frame yet. Numbers are in the Statistics window.
/// 2.9.0: one shared 2 Hz poll for every NDI tile (it was a TimelineView per tile that also rebuilt a long
/// tooltip every tick). A tile redraws only when its colour changes.
struct NDIHealthDot: View {
    let input: NDIInput
    @ObservedObject private var board = NDIHealthBoard.shared

    static func color(_ s: NDIStats?) -> Color { color(code: s.map { $0.health.rawValue } ?? -1) }

    static func color(code: Int) -> Color {
        switch code {
        case NDIStats.Health.ok.rawValue: return .green
        case NDIStats.Health.warning.rawValue: return .yellow
        case NDIStats.Health.bad.rawValue: return .red
        default: return .gray
        }
    }

    private static func help(code: Int) -> String {
        switch code {
        case NDIStats.Health.ok.rawValue: return L("NDI 수신 정상")
        case NDIStats.Health.warning.rawValue: return L("NDI: 최근 드롭 또는 프레임 지연 · 자세한 숫자는 통계 창")
        case NDIStats.Health.bad.rawValue: return L("NDI 연결 끊김 또는 아직 영상 없음")
        default: return L("NDI 수신 꺼짐")
        }
    }

    var body: some View {
        let code = board.health[input.id] ?? -1
        Text("NDI")
            .font(.system(size: 7, weight: .heavy))
            .foregroundColor(.black)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(Self.color(code: code), in: RoundedRectangle(cornerRadius: 3))
            .help(Self.help(code: code))
            .onAppear { board.watch(input) }
            .onDisappear { board.unwatch(input.id) }
    }
}

/// Health codes of the NDI inputs whose tiles are on screen (-1 = receiver off). Main thread only.
final class NDIHealthBoard: ObservableObject {
    static let shared = NDIHealthBoard()
    @Published private(set) var health: [UUID: Int] = [:]
    private final class Ref { weak var input: NDIInput?; init(_ i: NDIInput) { input = i } }
    private var watched: [UUID: Ref] = [:]
    /// how many dots show each input (two tiles of one input must not silence each other)
    private var counts: [UUID: Int] = [:]
    private var timer: Timer?

    func watch(_ i: NDIInput) {
        watched[i.id] = Ref(i)
        counts[i.id, default: 0] += 1
        tick()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { NDIHealthBoard.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func unwatch(_ id: UUID) {
        let n = (counts[id] ?? 1) - 1
        if n > 0 { counts[id] = n; return }
        counts[id] = nil
        watched[id] = nil
        if watched.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func tick() {
        var next: [UUID: Int] = [:]
        for (id, ref) in watched {
            guard let i = ref.input else { watched[id] = nil; counts[id] = nil; continue }
            next[id] = i.ndiStats().map { $0.health.rawValue } ?? -1
        }
        if next != health { health = next }
    }
}
