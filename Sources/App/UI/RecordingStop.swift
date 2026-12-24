import AppKit
import SwiftUI

/// 3.0.2: says on the operator's screen that something which should record does not: a recording, MultiCorder or Replay.
/// Fed once a second. It stays, also after the last automatic try, until it records again, is switched off or closed here.
/// The reason is named only when it is known.
final class RecordingStop: ObservableObject {
    static let shared = RecordingStop()
    enum Kind: Int { case recording, multiCorder, replay }
    enum Why: String { case unknown, disk, space, write }
    struct Item: Identifiable, Equatable {
        let id: String, kind: Kind, title: String
        var why = Why.unknown, tries = 0, gaveUp = false
        var alone = false               // the only recording there is: no name needed
        var fileThere = false           // the disk is gone and has the file up to that point
    }
    @Published private(set) var items: [Item] = []      // not closed yet
    @Published private(set) var rec = false             // the REC button: no running recording really records
    @Published private(set) var streamOK = false
    private var closed: Set<String> = []
    private var fake = false

    /// The reason, from the error text of the recorder and from what its disk says now (both never wait for the disk).
    static func why(_ text: String, folder: String) -> Why {
        if RecordDisk.cachedMounted(folder) == false { return .disk }
        if text.contains("No space left") { return .space }
        if RecordDisk.cachedMounted(folder) == true, let free = RecordDisk.cachedFreeBytes(folder), free > 0, free < 100_000_000 { return .space }
        let write = ["Input/output error", "Read-only file system", "Permission denied", "Operation not permitted", "No such file or directory",
                     "Device not configured", "Operation timed out", "Resource busy", "Stale NFS", "Bad file descriptor", "녹화 폴더를 만들 수 없음", "리플레이 쓰기"]
        return write.contains { text.contains($0) } ? .write : .unknown
    }

    func update(_ e: SwitcherEngine) {
        guard !fake else { return }
        var now: [Item] = []
        let recs = e.outputs.filter { $0.config.kind == .record }
        for o in recs {
            guard let text = o.fault else { continue }
            let w = Self.why(text, folder: o.folderNow)
            now.append(Item(id: "rec|\(o.id)|\(o.faults)", kind: .recording, title: o.config.name, why: w, tries: o.retries.done, gaveUp: o.retries.gaveUp,
                            alone: recs.count == 1, fileThere: w == .disk && o.faultHadFile))
        }
        for (id, f) in e.isoFaults {
            let w = Self.why(f.text, folder: f.folder)
            now.append(Item(id: "mc|\(id)|\(f.n)", kind: .multiCorder, title: f.name, why: w, fileThere: w == .disk && f.hadFile))
        }
        if let f = ReplayEngine.shared.fault {
            let w = Self.why(f.text, folder: ReplayEngine.shared.settings.folderPath)
            now.append(Item(id: "replay|\(f.n)", kind: .replay, title: L("리플레이"), why: w))
        }
        now.sort { ($0.kind.rawValue, $0.title) < ($1.kind.rawValue, $1.title) }
        closed.formIntersection(now.map(\.id))
        let show = now.filter { !closed.contains($0.id) }
        if items != show { items = show }
        let running = recs.filter { $0.running && !$0.config.returnFeed }
        let r = !running.isEmpty && running.allSatisfy { $0.fault != nil }
        if rec != r { rec = r }
        let streams = e.outputs.filter { $0.config.kind == .stream && $0.running }
        let s = !streams.isEmpty && streams.allSatisfy { $0.health == .live }
        if streamOK != s { streamOK = s }
    }

    /// Close: gone until something stops again. The REC button goes on saying it.
    func acknowledge() {
        closed.formUnion(items.map(\.id)); items = []
        if fake { fake = false; rec = false }
    }

    func recordElsewhere(_ folder: String, _ e: SwitcherEngine) {
        update(e)       // it may have tried again (and failed) while the folder was chosen
        // only what the notice shows: one that was closed stays stopped
        for o in e.outputs where o.config.kind == .record && o.fault != nil && items.contains(where: { $0.id == "rec|\(o.id)|\(o.faults)" }) { o.recordElsewhere(folder, format: e.format) }
        let isos = e.isoFaults.filter { f in items.contains { $0.id == "mc|\(f.key)|\(f.value.n)" } }.map(\.key)
        if !isos.isEmpty { e.multiCorderElsewhere(folder, isos) }
        AppLog.info("Recording goes on in another folder, for this recording only: \(folder)")
        update(e)
    }

    func chooseFolder(_ e: SwitcherEngine) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = L("이번 녹화에만 쓸 폴더를 고르세요. 저장된 설정은 그대로입니다.")
        p.begin { [weak self] r in if r == .OK, let u = p.url { self?.recordElsewhere(u.path, e) } }
    }

    /// API SnapshotView only: the pictures of the notice without stopping anything.
    func preview(_ why: String, _ tries: Int, _ kind: Int) {
        fake = why != "off"
        let w = Why(rawValue: why) ?? .unknown, k = Kind(rawValue: kind) ?? .recording
        items = fake ? [Item(id: "fake", kind: k, title: k == .multiCorder ? "Cam 1" : "Record", why: w, tries: min(5, tries), gaveUp: tries > 5, alone: true, fileThere: w == .disk && k != .replay)] : []
        rec = fake && k == .recording; streamOK = true
    }

    static func name(_ w: Why) -> String? {
        switch w { case .disk: return L("디스크 없음"); case .space: return L("공간 없음"); case .write: return L("쓰기 오류"); case .unknown: return nil }
    }
    var shortText: String {
        guard let i = items.first else { return "" }
        let t: String
        switch i.kind {
        case .recording: t = rec || i.alone ? L("녹화 안 됨") : Lf("녹화 안 됨: %@", i.title)
        case .multiCorder: t = L("MultiCorder 녹화 안 됨")
        case .replay: t = L("리플레이 녹화 안 됨")
        }
        return t
    }
    var fullText: String { [shortText, items.first.flatMap { Self.name($0.why) }].compactMap { $0 }.joined(separator: " · ") }
}

/// Left of the frame loss notice and FPS. Takes what room there is: with the reason, without, or the dot.
struct RecordingStopChip: View {
    @ObservedObject private var stop = RecordingStop.shared
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var open = false

    var body: some View {
        if !stop.items.isEmpty {
            ViewThatFits(in: .horizontal) { chip(stop.fullText); chip(stop.shortText); chip(nil) }
                .popover(isPresented: $open, arrowEdge: .bottom) { RecordingStopPopover { open = false }.environment(engine) }
        }
    }
    private func chip(_ text: String?) -> some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Circle().frame(width: 7, height: 7)
                if let text { Text(text) }
            }
            .font(.system(size: 11, weight: .bold)).lineLimit(1).fixedSize()
            .foregroundColor(.white)
            .padding(.horizontal, text == nil ? 4 : 8).frame(height: 18)
            .background(Capsule().fill(Color(red: 0.85, green: 0.2, blue: 0.17)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).help(stop.fullText)
    }
}

struct RecordingStopPopover: View {
    let close: () -> Void
    @ObservedObject private var stop = RecordingStop.shared
    @Environment(SwitcherEngine.self) var engine

    private func reason(_ w: RecordingStop.Why) -> String? {
        switch w {
        case .disk: return L("녹화 디스크를 찾을 수 없습니다.")
        case .space: return L("녹화 디스크에 남은 공간이 없습니다.")
        case .write: return L("녹화 디스크에 쓸 수 없습니다.")
        case .unknown: return nil
        }
    }
    private func kindText(_ i: RecordingStop.Item) -> String {
        switch i.kind { case .recording: return Lf("녹화 · %@", i.title); case .multiCorder: return "MultiCorder · " + i.title; case .replay: return i.title }
    }

    var body: some View {
        let many = stop.items.count > 1 || stop.items.first.map { $0.kind != .recording } ?? false
        VStack(alignment: .leading, spacing: 8) {
            Text(L("녹화가 멈췄습니다")).font(.system(size: 14, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.42, blue: 0.38))
            ForEach(stop.items) { i in
                VStack(alignment: .leading, spacing: 3) {
                    if many { Text(kindText(i)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle) }
                    if let r = reason(i.why) { Text(r) }
                    if i.gaveUp { Text(Lf("%@번 다시 시도했지만 시작되지 않았습니다.", "\(i.tries)")) }
                    else if i.tries > 0 { Text(Lf("다시 시작하는 중입니다 (%@/%@)", "\(i.tries)", "\(OutputChannel.retryDelays.count)")) }
                    if i.fileThere { Text(L("멈추기 전까지의 파일은 그 디스크에 남아 있습니다. 다시 연결한 뒤 확인해 주세요.")).foregroundColor(.secondary) }
                }
            }
            Text(stop.streamOK ? L("방송과 송출은 계속됩니다.") : L("방송 화면은 계속됩니다."))
            HStack {
                Spacer()
                Button(L("닫기")) { close(); stop.acknowledge() }
                if stop.items.contains(where: { $0.kind != .replay }) {
                    Button(L("다른 폴더에 녹화")) { close(); stop.chooseFolder(engine) }.buttonStyle(.borderedProminent).tint(.blue)
                }
            }
            .padding(.top, 4)
        }
        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(width: 340, alignment: .leading)
    }
}
