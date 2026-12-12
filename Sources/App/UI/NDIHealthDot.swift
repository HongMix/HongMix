import SwiftUI

/// NDI receive health on the input tile: green ok, yellow = drops in the last 10 s or a late frame,
/// red = disconnected / no frame yet (no frame for > 1 s while connected is yellow). Polls the (atomic, read-only) stats at 2 Hz; the tooltip
/// lists the numbers. Shown only for NDI inputs.
struct NDIHealthDot: View {
    let input: NDIInput

    static func color(_ s: NDIStats?) -> Color {
        guard let s else { return .gray }
        switch s.health {
        case .ok: return .green
        case .warning: return .yellow
        case .bad: return .red
        }
    }

    static func tooltip(_ s: NDIStats?) -> String {
        guard let s else { return L("NDI 수신 꺼짐") }
        var lines = [s.connected ? Lf("NDI 연결 %@개", "\(s.connections)") : L("NDI 연결 끊김")]
        if !s.formatText.isEmpty { lines.append(Lf("수신 포맷: %@", s.formatText)) }
        lines.append(Lf("영상 프레임 %@ · 드롭 %@", "\(s.videoFrames)", "\(s.videoDropped)"))
        lines.append(Lf("오디오 프레임 %@ · 드롭 %@", "\(s.audioFrames)", "\(s.audioDropped)"))
        lines.append(Lf("대기열 영상 %@ · 오디오 %@", "\(s.queueVideo)", "\(s.queueAudio)"))
        lines.append(s.frameAgeMs < 0 ? L("아직 영상 프레임 없음") : Lf("마지막 프레임 %@ ms 전", "\(s.frameAgeMs)"))
        if s.recentDrops { lines.append(L("최근 10초 안에 드롭 있음")) }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let s = input.ndiStats()
            Text("NDI")
                .font(.system(size: 7, weight: .heavy))
                .foregroundColor(.black)
                .padding(.horizontal, 3).padding(.vertical, 1)
                .background(Self.color(s), in: RoundedRectangle(cornerRadius: 3))
                .help(Self.tooltip(s))
        }
    }
}
