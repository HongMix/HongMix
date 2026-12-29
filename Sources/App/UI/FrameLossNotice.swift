import Combine
import SwiftUI

/// 3.0.2: says on the operator's screen that pictures are being lost, where, and what to do. Never on Program or in a file.
/// Fed once a second with the other figures (EncoderLoss). The window only hears of it when the look or the marked buttons change;
/// the numbers redraw just the chip.
final class FrameLossNotice: ObservableObject {
    static let shared = FrameLossNotice()
    enum Look: String { case none, losing, past }
    enum BarButton { case record, stream, replay, tools }
    struct Row: Identifiable, Equatable { let id: String, title: String; var lost: Int64, losing: Bool, last: Date? }
    final class Detail: ObservableObject {
        @Published var total: Int64 = 0
        @Published var rows: [Row] = []
        @Published var drops = 0                // pictures the renderer left out
        @Published var programOK = true
        @Published var encoder = false          // known reasons
        @Published var disk = false
    }

    @Published private(set) var look = Look.none
    @Published private(set) var marked: Set<BarButton> = []
    let detail = Detail()
    private var seen: [String: EncoderLoss.Output] = [:]        // as it stood when OK was clicked
    private var seenReads = 0, seenDrops = 0, dropsNow = 0
    private var fake = false
    private static let kinds: Set<EncoderLoss.Kind> = [.recording, .multiCorder, .replay, .stream, .replayDisk, .delay, .delaySound]

    private static func key(_ o: EncoderLoss.Output) -> String { o.kind.rawValue + "|" + o.name }
    private static func reads() -> Int { let r = ReplayEngine.shared.deckReads; return r.early + r.missing + ReplayEngine.shared.lateReads.reduce(0) { $0 + $1.pictures + $1.sound } }

    func update(_ e: SwitcherEngine) {
        guard !fake else { return }
        let now = Date()
        let lost = EncoderLoss.outputs.filter { Self.kinds.contains($0.kind) && $0.total > (seen[Self.key($0)]?.total ?? 0) }
        dropsNow = e.droppedTicks
        if dropsNow < seenDrops { seenDrops = 0 }       // the render thread started again, or the count was reset: it counts from 0
        guard !lost.isEmpty else {
            if look != .none { look = .none; marked = [] }
            return
        }
        var rows: [Row] = []
        func add(_ kind: EncoderLoss.Kind, _ name: String, _ title: String) {
            guard let o = lost.first(where: { $0.kind == kind && $0.name == name }) else {
                rows.append(Row(id: kind.rawValue + "|" + name, title: title, lost: 0, losing: false, last: nil)); return
            }
            rows.append(Row(id: Self.key(o), title: title, lost: o.total - (seen[Self.key(o)]?.total ?? 0),
                            losing: now.timeIntervalSince(o.last) < 5, last: o.last))
        }
        // running recordings and streams stand there with 0 too: what is fine is half of the answer
        for (kind, lossKind) in [(OutputKind.record, EncoderLoss.Kind.recording), (.stream, .stream)] {
            var names: [String] = []        // losses are counted by name: two outputs of the same name are one row
            for o in e.outputs where o.config.kind == kind && o.running && !names.contains(o.config.name) { names.append(o.config.name) }
            for o in lost where o.kind == lossKind && !names.contains(o.name) { names.append(o.name) }
            let pgm = kind == .record && names.count == 1 && e.outputs.contains {
                $0.config.kind == .record && $0.config.name == names[0] && ($0.config.source == .program || ($0.config.source == nil && $0.config.bus == 1))
            }
            for n in names {
                add(lossKind, n, kind == .record ? (pgm ? L("녹화 (PGM)") : Lf("녹화 · %@", n)) : (names.count == 1 ? L("스트림") : Lf("스트림 · %@", n)))
            }
        }
        for o in lost where o.kind == .multiCorder { add(o.kind, o.name, "MultiCorder · " + o.name.dropFirst("MultiCorder ".count)) }
        for o in lost where o.kind == .replay {
            add(o.kind, o.name, Lf("리플레이 · 카메라 %@", o.name.replacingOccurrences(of: "Replay CAM ", with: "").replacingOccurrences(of: " (scaling)", with: "")))
        }
        for o in lost where o.kind == .delay { add(o.kind, o.name, Lf("딜레이 %@ · 멈춘 화면", String(o.name.suffix(1)))) }
        for o in lost where o.kind == .delaySound { add(o.kind, o.name, Lf("딜레이 %@ · 빠진 소리", String(o.name.suffix(1)))) }
        for o in lost where o.kind == .replayDisk { add(o.kind, o.name, L("리플레이 디스크")) }
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Detail, T>, _ v: T) { if detail[keyPath: path] != v { detail[keyPath: path] = v } }
        set(\.rows, rows)
        set(\.total, rows.reduce(0) { $0 + $1.lost })
        set(\.drops, dropsNow - seenDrops)
        set(\.programOK, dropsNow == seenDrops && Self.reads() == seenReads)
        set(\.encoder, lost.contains { $0.encoder > (seen[Self.key($0)]?.encoder ?? 0) })
        set(\.disk, lost.contains { $0.kind == .replayDisk || $0.disk > (seen[Self.key($0)]?.disk ?? 0) })
        let l: Look = rows.contains { $0.losing } ? .losing : .past
        let m = Set(lost.map { o -> BarButton in
            switch o.kind { case .recording: return .record; case .stream: return .stream; case .multiCorder: return .tools; default: return .replay }
        })
        if look != l { look = l }
        if marked != m { marked = m }
    }

    /// OK: gone until something new is lost.
    func acknowledge() {
        for o in EncoderLoss.outputs { seen[Self.key(o)] = o }
        seenReads = Self.reads(); seenDrops = dropsNow
        fake = false
        look = .none; marked = []
    }

    /// API SnapshotView only: the pictures of the notice without losing anything.
    func preview(_ what: String, _ n: Int64) {
        fake = what != "off"
        detail.total = n; detail.drops = 0; detail.programOK = true; detail.encoder = true; detail.disk = n % 2 == 1
        detail.rows = [Row(id: "1", title: L("녹화 (PGM)"), lost: 0, losing: false, last: nil), Row(id: "2", title: L("스트림"), lost: 0, losing: false, last: nil),
                       Row(id: "3", title: "MultiCorder · Cam 1", lost: n - n / 4, losing: what == "losing", last: Date()),
                       Row(id: "4", title: Lf("리플레이 · 카메라 %@", "3"), lost: n / 4, losing: false, last: Date())]
        look = fake ? (what == "losing" ? .losing : .past) : .none
        marked = fake ? [.record, .stream, .replay, .tools] : []
    }
}

/// Left of FPS. Takes what room there is: words and number, the number, or just the dot. Nothing beside it moves or is cut.
struct FrameLossChipSlot: View {
    @ObservedObject private var notice = FrameLossNotice.shared
    var body: some View {
        if notice.look != .none {
            ViewThatFits(in: .horizontal) {
                FrameLossChipHost(size: .full)
                FrameLossChipHost(size: .number)
                FrameLossChipHost(size: .dot)
            }
        }
    }
}

/// Its own small view graph, like the figures beside it (StatsChipsHost): a new number does not lay out the window again.
private struct FrameLossChipHost: NSViewRepresentable {
    let size: FrameLossChip.Size
    func makeNSView(context: Context) -> NSHostingView<FrameLossChip> {
        let v = NSHostingView(rootView: FrameLossChip(size: size))
        v.sizingOptions = [.intrinsicContentSize]
        v.setContentHuggingPriority(.required, for: .horizontal)
        v.setContentHuggingPriority(.required, for: .vertical)
        return v
    }
    func updateNSView(_ v: NSHostingView<FrameLossChip>, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<FrameLossChip>, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

struct FrameLossChip: View {
    enum Size { case full, number, dot }
    let size: Size
    @ObservedObject private var notice = FrameLossNotice.shared
    @ObservedObject private var detail = FrameLossNotice.shared.detail
    @ViewState private var open = false

    var body: some View {
        let red = notice.look == .losing, amber = Color(red: 1, green: 0.7, blue: 0.25)
        let words = red ? Lf("프레임 빠짐 · %@", "\(detail.total)") : Lf("프레임 빠졌음 · %@", "\(detail.total)")
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Circle().frame(width: 7, height: 7)
                if size != .dot { Text(size == .full ? words : "\(detail.total)") }
            }
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            .lineLimit(1).fixedSize()
            .foregroundColor(red ? .white : amber)
            .padding(.horizontal, size == .dot ? 4 : 8).frame(height: 18)
            .background(Capsule().fill(red ? Color(red: 0.85, green: 0.2, blue: 0.17) : Color.orange.opacity(0.18)))
            .overlay(Capsule().strokeBorder(red ? .clear : Color.orange.opacity(0.85), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(words)
        .popover(isPresented: $open, arrowEdge: .bottom) { FrameLossPopover { open = false; notice.acknowledge() } }
    }
}

struct FrameLossPopover: View {
    let close: () -> Void
    @ObservedObject private var notice = FrameLossNotice.shared
    @ObservedObject private var detail = FrameLossNotice.shared.detail
    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    private let red = Color(red: 1, green: 0.42, blue: 0.38), green = Color(red: 0.3, green: 0.85, blue: 0.39)

    private func row(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(value).fontWeight(.bold).monospacedDigit().foregroundColor(color).fixedSize()
            }
            .padding(.vertical, 6)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(notice.look == .past ? L("프레임이 빠졌습니다") : L("프레임이 빠지고 있습니다"))
                .font(.system(size: 14, weight: .semibold)).foregroundColor(notice.look == .past ? .orange : red).padding(.bottom, 8)
            if detail.programOK { row(L("방송 화면"), L("정상"), green) }
            else if detail.drops > 0 { row(L("방송 화면"), Lf("%@장 건너뜀", "\(detail.drops)"), red) }
            ForEach(detail.rows) { r in
                if r.lost == 0 { row(r.title, "0", green) }
                else if r.losing { row(r.title, Lf("%@ · 빠지는 중", "\(r.lost)"), red) }
                else { row(r.title, Lf("%@ · %@에 멈춤", "\(r.lost)", Self.clock.string(from: r.last ?? Date())), .orange) }
            }
            if detail.encoder || detail.disk {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    if detail.encoder { Text(L("맥이 한꺼번에 압축할 수 있는 양을 넘었습니다. 필요 없는 녹화를 하나 끄세요.")) }
                    if detail.disk { Text(L("디스크 쓰기가 느립니다. 다른 디스크에 녹화하세요.")) }
                }
                .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            HStack { Spacer(); Button(L("확인"), action: close) }.padding(.top, 12)
        }
        .font(.system(size: 13))
        .padding(14).frame(width: 340)
    }
}

/// Orange line on the bar button of an output that lost pictures. Drawn over it: the button keeps its size.
struct FrameLossBorder: View {
    let button: FrameLossNotice.BarButton
    @ObservedObject private var notice = FrameLossNotice.shared
    var body: some View {
        if notice.marked.contains(button) {
            RoundedRectangle(cornerRadius: AppSkin.isMono && button != .tools ? 15 : Theme.radius, style: .continuous)
                .strokeBorder(BlinkingLabel.orange, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }
}
