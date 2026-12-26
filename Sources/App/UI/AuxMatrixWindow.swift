import AppKit
import SwiftUI

/// 2.9.4 v2: AUX video matrix window — Output 2–4 × PGM / CLEAN / PVW / MV / inputs. The source going out is orange.
/// A locked row needs a second press within 2 s (the first press shows a dashed outline). SetOutput2–4 unchanged.
struct AuxMatrixWindow: View {
    static let shownKey = "auxMatrixShown"            // the window is open
    static let lockedKey = "auxMatrixLocked"          // bit (b - 2) = Output b locked
    static let onTopKey = "auxMatrixOnTop"
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var map = DisplayMap.shared
    @AppStorage(AuxMatrixWindow.lockedKey) private var locked = 0
    @AppStorage(AuxMatrixWindow.onTopKey) private var onTop = false
    @ViewState private var armed: Armed?
    @ViewState private var window: NSWindow?

    struct Armed: Equatable { var bus: Int; var src: BusSource; var at: Date }

    private struct Cell: Identifiable {
        let id: String
        let title: String
        let sub: String
        let src: BusSource
        let stripe: Color?
    }

    private var fixed: [Cell] {
        [Cell(id: "pgm", title: "PGM", sub: L("프로그램"), src: .program, stripe: nil),
         Cell(id: "cln", title: "CLEAN", sub: L("오버레이 제외"), src: .clean, stripe: nil),
         Cell(id: "pvw", title: "PVW", sub: L("미리보기"), src: .preview, stripe: nil),
         Cell(id: "mv", title: "MV", sub: "MultiView", src: .multiview, stripe: nil)]
    }

    private var inputCells: [Cell] {
        engine.inputs.map { i in
            let n = engine.number(of: i)
            let tally: Color = i.id == engine.programID ? BC.onAir : (i.id == engine.previewID ? BC.ok : Self.kindColor(i.kind))
            return Cell(id: i.id.uuidString, title: "\(n)", sub: i.name, src: .input(i.id), stripe: tally)
        }
    }

    static func kindColor(_ k: InputKind) -> Color {
        switch k {
        case .camera, .decklink, .ndi: return Color(red: 0.35, green: 0.6, blue: 0.95)
        case .media, .replay: return Color(red: 0.7, green: 0.5, blue: 0.95)
        case .title, .image: return Color(red: 0.95, green: 0.75, blue: 0.3)
        case .browser, .screen, .stream: return Color(red: 0.35, green: 0.8, blue: 0.75)
        default: return Color.gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("버튼을 누르면 그 Output의 소스가 바로 바뀝니다. 자물쇠를 잠근 줄은 2초 안에 두 번 눌러야 바뀝니다."))
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Toggle(L("항상 위"), isOn: $onTop).toggleStyle(.checkbox).fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(2...4, id: \.self) { b in row(b) }
            }
        }
        .padding(14)
        .fittedToolWindow(width: 900, minWidth: 640)
        .background(WindowGrabber { w in window = w; w.level = onTop ? .floating : .normal })
        .onChange(of: onTop) { _, v in window?.level = v ? .floating : .normal }
        .toolWindow("auxmatrix")
    }

    private func outputNames(_ b: Int) -> String {
        let names = engine.outputs.filter { $0.config.bus == b && $0.config.source == nil }.map { $0.config.name }
        let mon = map.assignments.values.filter { $0.source == .output(b) }.count
        var parts: [String] = []
        if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        if mon > 0 { parts.append(Lf("모니터 %@", "\(mon)")) }
        return parts.isEmpty ? L("연결된 출력 없음") : parts.joined(separator: " · ")
    }

    @ViewBuilder private func row(_ b: Int) -> some View {
        let lock = locked & (1 << (b - 2)) != 0
        let cur = engine.busSources[b - 2]
        let live = engine.outputs.contains { $0.running && $0.config.bus == b && $0.config.source == nil }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("OUTPUT \(b)").font(.system(size: 12, weight: .heavy)).tracking(0.6)
                if live { OnAirBadge().help(L("송출 중")) }
                Text(outputNames(b)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Button { locked ^= 1 << (b - 2) } label: {
                    Image(systemName: lock ? "lock.fill" : "lock.open")
                        .foregroundColor(lock ? BC.amber : .secondary).frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(lock ? L("잠김 — 2초 안에 두 번 눌러야 바뀝니다 (누르면 풀림)") : L("잠그기 — 실수로 바뀌지 않게"))
            }
            // fixed sources, a divider, then the inputs; wraps onto more lines when there are many
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 5)], alignment: .leading, spacing: 5) {
                ForEach(fixed) { c in cell(b, c, on: cur == c.src, lock: lock) }
                Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 34)
                ForEach(inputCells) { c in cell(b, c, on: cur == c.src, lock: lock) }
            }
        }
        .bcPanel()
    }

    private func cell(_ b: Int, _ c: Cell, on: Bool, lock: Bool) -> some View {
        let isArmed = armed.map { $0.bus == b && $0.src == c.src } ?? false
        return Button { press(b, c.src, lock: lock, on: on) } label: {
            HStack(spacing: 0) {
                if let s = c.stripe { Rectangle().fill(s).frame(width: 3) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.title).font(BC.mono(12, .bold))
                    Text(c.sub).font(.system(size: 9)).lineLimit(1).truncationMode(.middle).opacity(0.8)
                }
                .padding(.horizontal, 6)
                Spacer(minLength: 0)
            }
            .foregroundColor(on ? .black : BC.keyText)
            .frame(height: 34)
            .background(ZStack {
                (on ? BC.amber : BC.key)
                LinearGradient(colors: [Color.white.opacity(on ? 0.25 : 0.10), .clear], startPoint: .top, endPoint: .center)
            })
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(isArmed ? BC.amber : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Output \(b) ← \(c.title) \(c.sub)")
    }

    private func press(_ b: Int, _ src: BusSource, lock: Bool, on: Bool) {
        guard !on else { return }
        if lock {
            if let a = armed, a.bus == b, a.src == src, Date().timeIntervalSince(a.at) <= 2 {
                armed = nil
                DelaySourceConfirm.pick(bus: b, src, engine: engine)
            } else {
                let a = Armed(bus: b, src: src, at: Date())
                armed = a
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { if armed == a { armed = nil } }
            }
        } else {
            armed = nil
            DelaySourceConfirm.pick(bus: b, src, engine: engine)
        }
    }
}

/// Hands the hosting NSWindow to SwiftUI code once it is attached.
struct WindowGrabber: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { found(w) } }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
