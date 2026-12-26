import SwiftUI
import AppKit
import UniformTypeIdentifiers

// 3.0.1 — title editor parts: undo, local preview player (never touches the on-air input), layer list,
// align / distribute, per-field timeline strip and timing inspector, file import (drop / pick) with a report.

// MARK: - Undo

/// Document snapshots for ⌘Z / ⇧⌘Z (100 steps). Bursts (a drag, typing) become one step.
final class TitleUndo: ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private var undoStack: [TitleDocument] = []
    private var redoStack: [TitleDocument] = []
    private var lastPush = Date.distantPast
    private var applying = false

    /// `live`: fields that data / the API / the Title Desk write (`TitleInput.liveFields`): a new score is no step.
    func changed(from old: TitleDocument, to new: TitleDocument, live: Set<String>) {
        if applying || (!live.isEmpty && old.keepingLive(live, from: new) == new) { return }
        let now = Date()
        if now.timeIntervalSince(lastPush) > 0.6 || undoStack.isEmpty {
            undoStack.append(old)
            if undoStack.count > 100 { undoStack.removeFirst() }
        }
        lastPush = now
        redoStack.removeAll()
        publish()
    }

    func undo(_ title: TitleInput) {
        guard let d = undoStack.popLast() else { return }
        redoStack.append(title.document)
        apply(d, title)
    }

    func redo(_ title: TitleInput) {
        guard let d = redoStack.popLast() else { return }
        undoStack.append(title.document)
        apply(d, title)
    }

    private func apply(_ d: TitleDocument, _ title: TitleInput) {
        applying = true
        title.document = d.keepingLive(title.liveFields, from: title.document)      // never an old score back on air
        lastPush = .distantPast
        DispatchQueue.main.async { self.applying = false }
        publish()
    }

    private func publish() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }
}

// MARK: - Local preview

/// Plays In / Out on the editor canvas only (drawn offscreen with its own clock and media cache):
/// the input itself — maybe on air — is not touched.
final class TitlePreviewPlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var label = ""
    private var start: CFTimeInterval = 0
    private var outMode = false
    private var length: Double = 0
    let media = TitleMediaCache()

    func playIn(_ doc: TitleDocument) {
        var end = 0.0
        for f in doc.fields where f.visible {
            end = max(end, f.inDelay + TitleTimeline.inDuration(f, doc))
            if f.kind == .video || f.kind == .lottie {
                let d = media.duration(f)
                end = max(end, f.inDelay + (f.mediaInEnd > 0 ? TitleTimeline.holdEnd(f, d: d) : (f.mediaLoop ? 2 : d)))
            }
            if f.showUntil > 0 { end = max(end, f.showUntil + TitleTimeline.outDuration(f, doc)) }
        }
        begin(out: false, length: max(0.5, end) + 0.6)
    }

    func playOut(_ doc: TitleDocument) {
        begin(out: true, length: TitleTimeline.outLength(doc) { self.media.duration($0) } + 0.5)
    }

    private func begin(out: Bool, length: Double) {
        outMode = out
        self.length = length
        start = CACurrentMediaTime()
        playing = true
        label = out ? "OUT" : "IN"
    }

    func stop() { playing = false; label = "" }

    /// The clock to draw at, nil = not playing (the canvas shows the live input). Stops itself at the end.
    func clock(_ now: CFTimeInterval, inHold: Double) -> TitleClock? {
        guard playing else { return nil }
        let e = now - start
        if e > length {
            DispatchQueue.main.async { self.stop() }
        }
        if outMode { return TitleClock(t: inHold + 100, outT: e, rest: false) }
        return TitleClock(t: e, outT: nil, rest: false)
    }

    var elapsed: Double { playing ? CACurrentMediaTime() - start : 0 }
    var isOut: Bool { outMode }
}

// MARK: - Layer list

struct TitleLayerList: View {
    @ObservedObject var title: TitleInput
    @Binding var selected: String?
    @Binding var multi: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("레이어")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                Spacer()
                Text(L("위 = 앞")).font(.system(size: 10)).foregroundColor(.secondary)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            List {
                ForEach(order, id: \.self) { i in
                    if title.document.fields.indices.contains(i) { row(i) }
                }
                .onMove { from, to in move(from, to) }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 22)
            Text(L("끌어서 순서 · ⌘클릭 여러 개 · 🔒 화면에서 안 잡힘"))
                .font(.system(size: 9)).foregroundColor(.secondary).padding(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .background(Color.black.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    /// Top layer first (fields are drawn first → last).
    private var order: [Int] { Array(title.document.fields.indices.reversed()) }

    private func row(_ i: Int) -> some View {
        let f = title.document.fields[i]
        let isSel = selected == f.id || multi.contains(f.id)
        return HStack(spacing: 5) {
            Button { title.document.fields[i].visible.toggle() } label: {
                Image(systemName: f.visible ? "eye" : "eye.slash").frame(width: 14)
            }
            .buttonStyle(.plain)
            .help(L("보이기 / 숨기기 (숨기면 송출에도 안 나감)"))
            Button { title.document.fields[i].locked.toggle() } label: {
                Image(systemName: f.locked ? "lock.fill" : "lock.open").frame(width: 14)
                    .foregroundColor(f.locked ? BC.amber : .secondary)
            }
            .buttonStyle(.plain)
            .help(L("잠그면 미리보기에서 끌리지 않습니다"))
            Image(systemName: Self.icon(f)).frame(width: 14).foregroundColor(.secondary)
            Text(f.id).font(.system(size: 11, weight: isSel ? .bold : .regular)).lineLimit(1).truncationMode(.middle)
                .opacity(f.visible ? 1 : 0.45)
            Spacer(minLength: 0)
            if f.hasOwnTiming && f.kind != .video && f.kind != .lottie {
                Image(systemName: "timer").font(.system(size: 9)).foregroundColor(BC.amber).help(L("이 필드만의 애니메이션"))
            }
        }
        .padding(.vertical, 1)
        .listRowBackground(isSel ? Color.accentColor.opacity(0.35) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                if let s = selected, multi.isEmpty { multi.insert(s) }
                if multi.contains(f.id) { multi.remove(f.id) } else { multi.insert(f.id) }
                selected = f.id
            } else {
                multi = []
                selected = f.id
            }
        }
    }

    static func icon(_ f: TitleField) -> String {
        if f.isLottieText { return "text.bubble" }
        switch f.kind {
        case .text: return "textformat"
        case .shape: return "square.fill"
        case .image: return "photo"
        case .table: return "tablecells"
        case .video: return "film"
        case .lottie: return "sparkles"
        }
    }

    /// List rows are top-first; the document is bottom-first.
    private func move(_ from: IndexSet, _ to: Int) {
        var rows = order.map { title.document.fields[$0] }
        rows.move(fromOffsets: from, toOffset: to)
        title.document.fields = rows.reversed()
    }
}

// MARK: - Align / distribute

enum TitleAlign {
    case left, hcenter, right, top, vcenter, bottom, distH, distV

    /// One field: against the frame (safe area when `safe`); several: against each other.
    static func apply(_ a: TitleAlign, ids: Set<String>, to doc: inout TitleDocument, safe: Bool) {
        let idx = doc.fields.indices.filter { ids.contains(doc.fields[$0].id) && !doc.fields[$0].locked }
        guard !idx.isEmpty else { return }
        let m = safe ? 0.05 : 0.0
        var minX = idx.map { doc.fields[$0].x }.min()!, maxX = idx.map { doc.fields[$0].x + doc.fields[$0].w }.max()!
        var minY = idx.map { doc.fields[$0].y }.min()!, maxY = idx.map { doc.fields[$0].y + doc.fields[$0].h }.max()!
        if idx.count == 1 { minX = m; maxX = 1 - m; minY = m; maxY = 1 - m }
        switch a {
        case .left: for i in idx { doc.fields[i].x = minX }
        case .right: for i in idx { doc.fields[i].x = maxX - doc.fields[i].w }
        case .hcenter: for i in idx { doc.fields[i].x = (minX + maxX) / 2 - doc.fields[i].w / 2 }
        case .top: for i in idx { doc.fields[i].y = minY }
        case .bottom: for i in idx { doc.fields[i].y = maxY - doc.fields[i].h }
        case .vcenter: for i in idx { doc.fields[i].y = (minY + maxY) / 2 - doc.fields[i].h / 2 }
        case .distH, .distV:
            guard idx.count >= 3 else { return }
            let h = a == .distH
            let sorted = idx.sorted { h ? doc.fields[$0].x < doc.fields[$1].x : doc.fields[$0].y < doc.fields[$1].y }
            let total = sorted.reduce(0.0) { $0 + (h ? doc.fields[$1].w : doc.fields[$1].h) }
            let span = h ? maxX - minX : maxY - minY
            let gap = (span - total) / Double(sorted.count - 1)
            var p = h ? minX : minY
            for i in sorted {
                if h { doc.fields[i].x = p; p += doc.fields[i].w + gap } else { doc.fields[i].y = p; p += doc.fields[i].h + gap }
            }
        }
    }
}

struct TitleAlignBar: View {
    @ObservedObject var title: TitleInput
    let ids: Set<String>
    @Binding var safe: Bool

    var body: some View {
        HStack(spacing: 2) {
            b("align.horizontal.left", L("왼쪽 맞춤"), .left)
            b("align.horizontal.center", L("가로 가운데"), .hcenter)
            b("align.horizontal.right", L("오른쪽 맞춤"), .right)
            b("align.vertical.top", L("위 맞춤"), .top)
            b("align.vertical.center", L("세로 가운데"), .vcenter)
            b("align.vertical.bottom", L("아래 맞춤"), .bottom)
            b("distribute.horizontal.center", L("가로 분배 (3개 이상)"), .distH).disabled(ids.count < 3)
            b("distribute.vertical.center", L("세로 분배 (3개 이상)"), .distV).disabled(ids.count < 3)
        }
        .disabled(ids.isEmpty)
    }

    private func b(_ icon: String, _ help: String, _ a: TitleAlign) -> some View {
        Button { TitleAlign.apply(a, ids: ids, to: &title.document, safe: safe) } label: { Image(systemName: icon) }
            .help(ids.count == 1 ? help + " — " + (safe ? L("안전 영역 기준") : L("화면 기준")) : help)
    }
}

// MARK: - Timeline strip

/// One row per field (top layer first): In (green), on screen (grey), Out (red), media hold (purple).
/// Drag a bar to move its start (delay); drag its right edge to change its length.
struct TitleTimelineStrip: View {
    @ObservedObject var title: TitleInput
    @ObservedObject var player: TitlePreviewPlayer
    @Binding var selected: String?
    @ViewState private var dragStart: (id: String, delay: Double, dur: Double)? = nil
    private let span = 4.0          // seconds shown

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(L("타임라인")).font(.system(size: 11, weight: .semibold))
                Text(L("막대를 끌어 시작 · 오른쪽 끝을 끌어 길이 · 송출 화면에는 안 나감"))
                    .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Text("0 – \(Int(span)) s").font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
            }
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(Array(title.document.fields.indices.reversed()), id: \.self) { i in
                        if title.document.fields.indices.contains(i), !title.document.fields[i].isLottieText { row(i) }
                    }
                }
            }
            .overlay(alignment: .topLeading) { playhead }
        }
    }

    private var playhead: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.playing)) { _ in
            GeometryReader { g in
                if player.playing {
                    let x = 120 + (g.size.width - 120) * CGFloat(min(1, player.elapsed / span))
                    Rectangle().fill(BC.amber).frame(width: 2).offset(x: x)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func row(_ i: Int) -> some View {
        let f = title.document.fields[i]
        let doc = title.document
        let inD = TitleTimeline.inDuration(f, doc)
        return HStack(spacing: 6) {
            Text(f.id).font(.system(size: 10, weight: selected == f.id ? .bold : .regular)).lineLimit(1).truncationMode(.middle)
                .frame(width: 114, alignment: .leading)
                .onTapGesture { selected = f.id }
            GeometryReader { g in
                let pps = g.size.width / span
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.06))
                    if f.kind == .video || f.kind == .lottie {
                        let d = player.media.duration(f)
                        let hold = f.mediaInEnd > 0 ? TitleTimeline.holdEnd(f, d: d) : d
                        seg(Color.purple.opacity(0.8), x: f.inDelay * pps, w: max(4, hold * pps), text: f.mediaLoop ? L("반복") : L("재생 → 멈춤"))
                    } else {
                        let end = f.showUntil > 0 ? f.showUntil : span
                        seg(Color.white.opacity(0.18), x: (f.inDelay + inD) * pps, w: max(0, (end - f.inDelay - inD) * pps), text: "")
                        seg(BC.ok, x: f.inDelay * pps, w: max(4, inD * pps), text: animName(TitleTimeline.inEffect(f, doc)))
                        if f.showUntil > 0 {
                            seg(BC.onAir, x: f.showUntil * pps, w: max(4, TitleTimeline.outDuration(f, doc) * pps), text: L("나감"))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                    guard title.document.fields.indices.contains(i), !f.locked else { return }
                    if dragStart == nil || dragStart?.id != f.id {
                        let ff = title.document.fields[i]
                        dragStart = (ff.id, ff.inDelay, TitleTimeline.inDuration(ff, doc))
                    }
                    guard let s = dragStart else { return }
                    let startX = s.delay * pps, endX = (s.delay + s.dur) * pps
                    let dt = Double(v.translation.width / pps)
                    if abs(v.startLocation.x - endX) < 8 && v.startLocation.x > startX + 4 {
                        title.document.fields[i].inDuration = max(0.05, (s.dur + dt * 1).rounded(toPlaces: 2))
                    } else {
                        title.document.fields[i].inDelay = max(0, (s.delay + dt).rounded(toPlaces: 2))
                    }
                    selected = f.id
                }.onEnded { _ in dragStart = nil })
            }
            .frame(height: 15)
        }
    }

    private func seg(_ c: Color, x: CGFloat, w: CGFloat, text: String) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(c)
            .frame(width: max(0, w), height: 15)
            .overlay(Text(text).font(.system(size: 9, weight: .bold)).foregroundColor(.black.opacity(0.8)).lineLimit(1).padding(.leading, 3),
                     alignment: .leading)
            .offset(x: x)
    }

    private func animName(_ a: TitleAnimation?) -> String { a?.label ?? L("컷") }
}

private extension Double {
    func rounded(toPlaces p: Int) -> Double { let m = pow(10, Double(p)); return (self * m).rounded() / m }
}

// MARK: - Timing inspector (selected field)

struct TitleFieldTiming: View {
    @ObservedObject var title: TitleInput
    let index: Int
    @ObservedObject var player: TitlePreviewPlayer
    @ViewState private var scanning = false

    var body: some View {
        if title.document.fields.indices.contains(index) {
            let f = title.document.fields[index]
            let field = $title.document.fields.row(index)      // by id: a number field outlives its deleted row
            VStack(alignment: .leading, spacing: 8) {
                if f.kind == .video || f.kind == .lottie { media(f) }
                HStack(spacing: 10) {
                    effectPicker(L("들어오기"), value: field.animIn)
                    number(L("지연"), field.inDelay, 0...20)
                    number(L("길이"), field.inDuration, 0...5, zeroText: L("문서 설정"))
                }
                HStack(spacing: 10) {
                    effectPicker(L("나가기"), value: field.animOut)
                    number(L("지연"), field.outDelay, 0...20)
                    number(L("길이"), field.outDuration, 0...5, zeroText: L("문서 설정"))
                }
                HStack(spacing: 10) {
                    Picker(L("반복"), selection: field.animLoop) {
                        Text(L("없음")).tag("")
                        Text(L("숨쉬기 (크기)")).tag("pulse")
                        Text(L("깜빡임 (밝기)")).tag("blink")
                        Text(L("떠 있기 (위아래)")).tag("float")
                    }
                    .fixedSize()
                    .help(L("다 들어온 뒤 계속 부드럽게 움직입니다 (vMix GT의 Continuous)"))
                    if f.kind == .text {
                        Picker(L("데이터 바뀔 때"), selection: field.animChange) {
                            Text(L("없음 (바로 바뀜)")).tag("")
                            Text(L("겹쳐 바뀌기")).tag("cross")
                            ForEach(TitleAnimation.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                        .fixedSize()
                        .help(L("방송 중 글자가 바뀌면(데이터 연결·SetText·데스크) 옛 글자가 나가고 새 글자가 들어옵니다"))
                    }
                }
                HStack(spacing: 10) {
                    number(L("자동으로 나가기"), field.showUntil, 0...600, zeroText: L("안 함"))
                    Text(L("초 뒤 (TAKE부터)")).font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button(L("문서 설정으로 되돌리기")) {
                        field.wrappedValue.animIn = ""; field.wrappedValue.animOut = ""
                        field.wrappedValue.inDelay = 0; field.wrappedValue.inDuration = 0
                        field.wrappedValue.outDelay = 0; field.wrappedValue.outDuration = 0
                        field.wrappedValue.showUntil = 0
                        field.wrappedValue.animLoop = ""; field.wrappedValue.animChange = ""
                    }
                    .disabled(!f.hasOwnTiming || f.kind == .video || f.kind == .lottie)
                }
                Text(L("비워 두면(문서 설정) 아래 '애니메이션'의 효과·시간을 그대로 씁니다. 하나라도 바꾸면 이 타이틀은 필드마다 따로 움직입니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private func media(_ f: TitleField) -> some View {
        let d = player.media.duration(f)
        let field = $title.document.fields.row(index)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(f.kind == .lottie ? L("애니메이션 (Lottie)") : L("영상")).font(.caption.bold())
                Text(d > 0 ? String(format: L("%.2f초"), d) : L("파일을 열 수 없음"))
                    .font(.caption).foregroundColor(d > 0 ? .secondary : Theme.program)
                Spacer()
                Toggle(L("반복"), isOn: field.mediaLoop).toggleStyle(.checkbox)
            }
            if d > 0 { TitleSectionBar(duration: d, inEnd: f.mediaInEnd, outStart: f.mediaOutStart, loop: f.mediaLoop) }
            HStack(spacing: 10) {
                number(L("멈춤 (들어오기 끝)"), field.mediaInEnd, 0...max(1, d), zeroText: L("끝까지"))
                number(L("나가기 시작"), field.mediaOutStart, 0...max(1, d), zeroText: L("없음"))
            }
            if f.mediaInEnd > 0 {
                // 3.0.1: AE-like hold (play the IN–OUT part, stop just before OUT) or the older freeze on the IN frame
                Picker(L("송출 중 머무를 때"), selection: field.mediaHoldPlay) {
                    Text(L("IN–OUT 사이 움직임 재생 (AE처럼)")).tag(true)
                    Text(L("IN 프레임에서 멈춤")).tag(false)
                }
                .pickerStyle(.radioGroup).font(.caption)
                .help(L("머무는 시간이 IN–OUT 구간보다 길면 OUT 바로 앞 프레임에서 멈춥니다."))
            }
            if f.kind == .video && !TitleMediaImport.videoExts.contains((f.imagePath as NSString).pathExtension.lowercased()) {
                number(L("초당 장수"), field.mediaRate, 0...120, zeroText: "30")
            }
            if f.kind == .video {
                Button(scanning ? L("읽는 중…") : L("알파에서 멈춤·나가기 다시 찾기")) { rescan(f) }.disabled(scanning)
                    .help(L("영상의 투명 부분을 읽어 그래픽이 다 들어온 때와 나가기 시작하는 때를 찾습니다"))
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.purple.opacity(0.12)))
    }

    private func rescan(_ f: TitleField) {
        scanning = true
        let path = f.imagePath, id = f.id
        DispatchQueue.global(qos: .userInitiated).async {
            let s = TitleMediaImport.scanAlpha(URL(fileURLWithPath: path), sequence: false)
            DispatchQueue.main.async {
                scanning = false
                guard let s, let i = title.document.fields.firstIndex(where: { $0.id == id }) else { return }
                title.document.fields[i].mediaInEnd = s.inEnd
                title.document.fields[i].mediaOutStart = s.outStart
            }
        }
    }

    private func effectPicker(_ label: String, value: Binding<String>) -> some View {
        Picker(label, selection: value) {
            Text(L("문서 설정")).tag("")
            Text(L("컷 (바로)")).tag("none")
            ForEach(TitleAnimation.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .frame(width: 250)
    }

    private func number(_ label: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, zeroText: String? = nil) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption).fixedSize()
            TextField("", value: v, format: .number.precision(.fractionLength(0...2)))
                .frame(width: 52).multilineTextAlignment(.trailing)
            Stepper("", value: v, in: range, step: 0.05).labelsHidden()
            if let zeroText, v.wrappedValue == 0 { Text(zeroText).font(.caption2).foregroundColor(.secondary).fixedSize() }
        }
    }
}

// MARK: - File import (drop / pick) + report

/// 3.0.1: the three sections of a movie / Lottie layer — In (plays on TAKE), Hold (stays or loops), Out (plays on OUT).
struct TitleSectionBar: View {
    let duration: Double
    let inEnd: Double
    let outStart: Double
    let loop: Bool

    var body: some View {
        let d = max(0.01, duration)
        let a = inEnd > 0 ? min(d, inEnd) : (outStart > 0 ? outStart : d)
        let b = outStart > 0 ? max(a, min(d, outStart)) : d
        GeometryReader { g in
            HStack(spacing: 1) {
                seg(L("들어오기"), BC.ok, w: g.size.width * a / d)
                seg(loop ? L("머무르기 · 반복") : L("머무르기"), Color.gray.opacity(0.5), w: g.size.width * (b - a) / d)
                seg(L("나가기"), BC.onAir, w: g.size.width * (d - b) / d)
            }
        }
        .frame(height: 16)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .help(L("TAKE = 들어오기 → 머무르기에서 멈춤(반복) · OUT = 나가기로 이어짐"))
    }

    @ViewBuilder private func seg(_ t: String, _ c: Color, w: CGFloat) -> some View {
        if w > 0.5 {
            ZStack {
                c
                if w > 50 { Text(t).font(.system(size: 9, weight: .bold)).foregroundColor(.white).lineLimit(1) }
            }
            .frame(width: w)
        }
    }
}

struct TitleImportPending: Identifiable {
    let id = UUID()
    var name: String
    var fields: [TitleField]
    var notes: [TitleImportNote]
    var document: TitleDocument?            // "Create from file": a whole title
}

enum TitleImportFlow {
    static let dropTypes: [UTType] = [.fileURL]

    /// Reads the files off the main thread, then hands back fields (or a document) + notes on the main thread.
    static func read(_ urls: [URL], ids: Set<String>, newTitle: Bool, done: @escaping (Result<TitleImportPending, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let p = try readNow(urls, ids: ids, newTitle: newTitle)
                DispatchQueue.main.async { done(.success(p)) }
            } catch {
                DispatchQueue.main.async { done(.failure(error)) }
            }
        }
    }

    /// The same read on the calling thread (the async `read` and the import test hooks use it).
    static func readNow(_ urls: [URL], ids: Set<String>, newTitle: Bool) throws -> TitleImportPending {
        var used = ids, fields: [TitleField] = [], notes: [TitleImportNote] = [], name = ""
        var firstDoc: TitleDocument?
        for u in urls.prefix(12) {
            let r = try TitleMediaImport.fields(for: u, ids: used, newTitle: newTitle && urls.count == 1, extractPDFText: true)
            for f in r.fields { used.insert(f.id) }
            fields += r.fields
            if urls.count > 1 { notes.append(.init(level: .ok, text: "— " + u.lastPathComponent)) }
            notes += r.notes
            if name.isEmpty { name = r.name }
            if firstDoc == nil { firstDoc = r.document }
        }
        var doc: TitleDocument?
        if newTitle, urls.count == 1, let whole = firstDoc {
            doc = whole
            if doc?.name.isEmpty ?? true { doc?.name = name }
        } else if newTitle {
            var d = TitleDocument(template: .blank)
            d.fields = fields; d.name = name; d.inOutEffect = .fade
            doc = d
        }
        return TitleImportPending(name: name, fields: fields, notes: notes, document: doc)
    }

    static func urls(from providers: [NSItemProvider], done: @escaping ([URL]) -> Void) {
        var out: [URL] = []
        let g = DispatchGroup()
        let lock = NSLock()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            g.enter()
            _ = p.loadObject(ofClass: URL.self) { u, _ in
                if let u { lock.lock(); out.append(u); lock.unlock() }
                g.leave()
            }
        }
        g.notify(queue: .main) { done(out.filter { TitleMediaImport.canImport($0) }) }
    }

    /// "Get the After Effects script": copies the bundled H Title Exporter next to the title library and
    /// shows it in Finder (the designer runs it in AE: File › Scripts › Run Script File…).
    static func revealAEScript() {
        guard let src = Bundle.main.url(forResource: "H Title Exporter", withExtension: "jsx") else { return }
        let dest = TitleLibrary.folder.appendingPathComponent("H Title Exporter.jsx")
        try? FileManager.default.createDirectory(at: TitleLibrary.folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: src, to: dest)
        NSWorkspace.shared.activateFileViewerSelecting([dest])
    }

    static func pick(multiple: Bool = true) -> [URL] {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = multiple
        p.canChooseDirectories = true
        p.message = L("vMix GT · PSD · AI/PDF · Lottie(JSON) · MOV/MP4 · PNG 시퀀스 폴더 · MOGRT · .htitle · PNG/JPG")
        return p.runModal() == .OK ? p.urls.filter { TitleMediaImport.canImport($0) } : []
    }
}

struct TitleImportReportSheet: View {
    let pending: TitleImportPending
    /// The pending import with only the ticked layers.
    let confirm: (TitleImportPending) -> Void
    let cancel: () -> Void
    @ViewState private var off: Set<String> = []          // unticked field ids
    @ViewState private var preview: CGImage?

    /// Fields the operator can change on air: text (incl. AE text slots), images, colors, tables.
    private var editable: Int {
        chosen.fields.filter { $0.kind == .text || $0.kind == .image || $0.kind == .table || ($0.kind == .shape && !$0.visible) }.count
    }
    private var missing: Int { pending.notes.filter { $0.level == .missing }.count }

    private var chosen: TitleImportPending {
        var p = pending
        let drop = off.union(pending.fields.filter { !$0.lottieField.isEmpty && off.contains($0.lottieField) }.map(\.id))
        p.fields = pending.fields.filter { !drop.contains($0.id) }
        if var d = p.document { d.fields = d.fields.filter { !drop.contains($0.id) }; p.document = d }
        return p
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Lf("가져오기 — %@", pending.name)).font(.headline)
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Rectangle().fill(Color.black)
                    if let preview { Image(decorative: preview, scale: 1).resizable().aspectRatio(16.0 / 9.0, contentMode: .fit) }
                    else { ProgressView().controlSize(.small) }
                }
                .frame(width: 320, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(editable)").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundColor(BC.ok)
                        Text(L("고칠 수 있는 항목")).font(.callout)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(missing)").font(.system(size: 22, weight: .heavy, design: .rounded))
                            .foregroundColor(missing > 0 ? BC.onAir : .secondary)
                        Text(L("못 가져온 것")).font(.callout)
                    }
                    HStack(spacing: 12) {
                        count(.ok, BC.ok, L("그대로"))
                        count(.changed, BC.amber, L("바뀜"))
                    }
                }
            }
            if pending.fields.count > 1 {
                Text(L("레이어 — 체크를 끄면 가져오지 않습니다")).font(.caption.bold()).foregroundColor(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(pending.fields.filter { $0.lottieField.isEmpty }, id: \.id) { f in
                            Toggle(isOn: Binding(get: { !off.contains(f.id) },
                                                 set: { v in if v { off.remove(f.id) } else { off.insert(f.id) }; render() })) {
                                HStack(spacing: 6) {
                                    Image(systemName: icon(f)).frame(width: 16).foregroundColor(.secondary)
                                    Text(f.id).lineLimit(1).truncationMode(.middle)
                                    if f.kind == .text, !f.text.isEmpty {
                                        Text("“\(f.text.prefix(24))”").foregroundColor(.secondary).lineLimit(1)
                                    }
                                    let slots = pending.fields.filter { $0.lottieField == f.id }.count
                                    if slots > 0 { Text(Lf("고칠 글자 %@개", "\(slots)")).foregroundColor(BC.ok) }
                                }
                                .font(.system(size: 12))
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 130)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(pending.notes) { n in
                        HStack(alignment: .top, spacing: 6) {
                            Circle().fill(color(n.level)).frame(width: 8, height: 8).padding(.top, 4)
                            Text(n.text).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 100, maxHeight: 220)
            HStack {
                Text(L("가져온 뒤에도 실행 취소(⌘Z)로 되돌릴 수 있습니다.")).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(L("취소"), action: cancel).keyboardShortcut(.cancelAction)
                Button(pending.document == nil ? L("타이틀에 넣기") : L("편집기로 열기")) { confirm(chosen) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.fields.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 600)
        .onAppear { render() }
    }

    private func render() {
        var doc = pending.document ?? TitleDocument(template: .blank)
        doc.fields = chosen.fields
        DispatchQueue.global(qos: .userInitiated).async {
            let img = TitleCanvas.rendered(doc, clock: .resting, media: TitleMediaCache())
            DispatchQueue.main.async { preview = img }
        }
    }

    private func icon(_ f: TitleField) -> String {
        switch f.kind {
        case .text: return "textformat"
        case .image: return "photo"
        case .video: return "film"
        case .lottie: return "sparkles"
        case .shape: return "square"
        default: return "square.dashed"
        }
    }

    private func count(_ l: TitleImportNote.Level, _ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 9, height: 9)
            Text("\(t) \(pending.notes.filter { $0.level == l }.count)").font(.system(size: 12, weight: .semibold))
        }
    }

    private func color(_ l: TitleImportNote.Level) -> Color {
        switch l { case .ok: return BC.ok; case .changed: return BC.amber; case .missing: return BC.onAir }
    }
}
