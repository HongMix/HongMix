import SwiftUI

/// 2.9.4: AUX output matrix in the main window (View › AUX Output Matrix, off by default): Output 2–4 × sources.
/// A row whose output is running needs a second press within 2 s; a locked row doesn't change at all.
struct AuxMatrixBar: View {
    static let shownKey = "auxMatrixShown"
    static let lockedKey = "auxMatrixLocked"          // bit (b - 2) = Output b locked
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(AuxMatrixBar.lockedKey) private var locked = 0
    @ViewState private var armed: (bus: Int, src: BusSource, at: Date)?
    @ViewState private var hint = ""

    private struct Column: Identifiable {
        let id: String
        let title: String
        let src: BusSource
        let help: String
    }

    private var columns: [Column] {
        var c: [Column] = [
            Column(id: "pgm", title: "PGM", src: .program, help: L("Output (프로그램)")),
            Column(id: "cln", title: "CLEAN", src: .clean, help: L("Clean (오버레이 제외)")),
            Column(id: "pvw", title: "PVW", src: .preview, help: L("미리보기")),
            Column(id: "mv", title: "MV", src: .multiview, help: "MultiView"),
        ]
        for i in engine.inputs.prefix(16) {
            let n = engine.number(of: i)
            c.append(Column(id: i.id.uuidString, title: "\(n)", src: .input(i.id), help: "\(n). \(i.name)"))
        }
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(2...4, id: \.self) { b in row(b) }
            if !hint.isEmpty {
                Text(hint).font(.system(size: 10)).foregroundColor(.orange)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.black.opacity(0.25))
    }

    private func isLive(_ b: Int) -> Bool {
        engine.outputs.contains { $0.running && $0.config.bus == b && $0.config.source == nil }
    }

    @ViewBuilder private func row(_ b: Int) -> some View {
        let lock = locked & (1 << (b - 2)) != 0
        let live = isLive(b)
        let cur = engine.busSources[b - 2]
        HStack(spacing: 3) {
            Text("OUT \(b)").font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundColor(live ? Theme.program : Theme.buttonText)
                .frame(width: 44, alignment: .leading)
                .help(live ? L("송출 중인 출력: 두 번 눌러야 바뀝니다") : "")
            Button { locked ^= 1 << (b - 2) } label: {
                Image(systemName: lock ? "lock.fill" : "lock.open").font(.system(size: 10))
                    .foregroundColor(lock ? .orange : .secondary).frame(width: 18, height: 20)
            }
            .buttonStyle(.plain)
            .help(lock ? L("잠김 — 누르면 풀림") : L("잠그기 — 실수로 바뀌지 않게"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(columns) { c in cell(b, c, on: cur == c.src, lock: lock, live: live) }
                }
            }
        }
    }

    private func cell(_ b: Int, _ c: Column, on: Bool, lock: Bool, live: Bool) -> some View {
        let isArmed = armed.map { $0.bus == b && $0.src == c.src } ?? false
        return Button { press(b, c, lock: lock, live: live, on: on) } label: {
            Text(c.title)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .foregroundColor(on ? .white : (lock ? .secondary : Theme.buttonText))
                .frame(minWidth: c.title.count > 2 ? 40 : 24, minHeight: 20)
                .padding(.horizontal, 2)
                .background(on ? Theme.brand.opacity(0.9) : (isArmed ? Color.orange.opacity(0.55) : Theme.button))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .opacity(lock && !on ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .help("Output \(b) ← \(c.help)")
    }

    private func press(_ b: Int, _ c: Column, lock: Bool, live: Bool, on: Bool) {
        guard !lock, !on else {
            if lock { hint = Lf("Output %@ 잠김", "\(b)") }
            return
        }
        if live {
            if let a = armed, a.bus == b, a.src == c.src, Date().timeIntervalSince(a.at) <= 2 {
                armed = nil; hint = ""
                engine.setBusSource(b, c.src)
            } else {
                armed = (b, c.src, Date())
                hint = Lf("Output %@ 송출 중 — 2초 안에 한 번 더 누르면 바뀝니다", "\(b)")
                let stamp = armed?.at
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) {
                    if armed?.at == stamp { armed = nil; hint = "" }
                }
            }
        } else {
            armed = nil; hint = ""
            engine.setBusSource(b, c.src)
        }
    }
}
