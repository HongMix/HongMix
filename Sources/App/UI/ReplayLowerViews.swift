import SwiftUI
import AppKit

// After 3.0.2: the lower half of the Replay window (mockup approved 2026-12-25): big source pictures, each with its own picture
// and sound choice, and beside them the clip list with IN and OUT of every clip. Sizes: ReplayLowerLayout.

struct ReplayLowerArea: View {
    @ReplayDesk var replay
    @Binding var exportSelection: Set<UUID>
    @Binding var exportEvents: [ReplayEvent]

    /// The least height this half keeps in a window of height `h`; the decks above take what they need first.
    static func minHeight(_ h: CGFloat, width: CGFloat) -> CGFloat {
        width >= ReplayLowerLayout.sideMin ? max(250, min(h * 0.38 - 30, 520)) : max(300, min(h * 0.42 - 20, 560))
    }

    var body: some View {
        GeometryReader { g in
            let used = (0..<ReplaySettings.maxCameras).filter { input($0) != nil }
            let side = g.size.width >= ReplayLowerLayout.sideMin
            let title: CGFloat = 22
            let l = ReplayLowerLayout.make(width: g.size.width, height: side ? g.size.height - title : min(230, g.size.height * 0.52) - title, used: used.count)
            if side {
                HStack(alignment: .top, spacing: 0) {
                    sources(l, used).frame(width: l.sources, height: g.size.height, alignment: .top)
                    Rectangle().fill(Color(white: 0.22)).frame(width: 1).padding(.horizontal, (ReplayLowerLayout.divider - 1) / 2)
                    ReplayClipBin(wide: l.wideRows, exportSelection: $exportSelection, exportEvents: $exportEvents)
                        .frame(width: l.clips)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    sources(l, used).frame(height: min(230, g.size.height * 0.52), alignment: .top)
                    ReplayClipBin(wide: true, exportSelection: $exportSelection, exportEvents: $exportEvents)
                }
            }
        }
    }

    private func input(_ k: Int) -> ReplaySource? { replay.source(replay.settings.slots[k]) }

    private func sources(_ l: ReplayLowerLayout, _ used: [Int]) -> some View {
        let empty = (0..<ReplaySettings.maxCameras).filter { !used.contains($0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("REPLAY SOURCES").font(.system(size: 12, weight: .bold)).fixedSize()
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    Text(L("그림 클릭 / 1–4 키 = 선택한 덱의 앵글 전환")).lineLimit(1)
                    Color.clear.frame(width: 1, height: 1)
                }
                .font(.caption).foregroundColor(.secondary)
            }
            .frame(height: 16)
            HStack(alignment: .top, spacing: ReplayLowerLayout.gap) {
                ForEach(used, id: \.self) { k in
                    if let i = replay.ownInput(k) { ReplaySourceCard(slot: k, watch: i, stacked: l.stackedMenus).frame(width: l.card) }
                    else { ReplaySourceCard(slot: k, watch: ReplaySide.now, stacked: l.stackedMenus).frame(width: l.card) }
                }
                if used.isEmpty {
                    ForEach(empty, id: \.self) { k in ReplayEmptySlot(slot: k, big: true).frame(width: l.card).frame(maxHeight: 160) }
                } else if !empty.isEmpty {
                    VStack(spacing: ReplayLowerLayout.gap) { ForEach(empty, id: \.self) { k in ReplayEmptySlot(slot: k, big: false) } }
                        .frame(width: l.empty).frame(maxHeight: .infinity)
                }
            }
        }
    }
}

/// What a CAM slot can take as its picture.
private struct ReplaySourceItems: View {
    @ReplayDesk var replay
    let slot: Int
    var body: some View {
        Button(L("없음 (녹화 안 함)")) { replay.setSource(slot, nil) }
        Divider()
        ForEach(replay.sources) { i in
            let other = replay.slot(of: i.id)
            Button(i.title + (other != nil && other != slot ? "  (CAM \(other! + 1))" : "")) {
                replay.setSource(slot, i.id)
            }
        }
    }
}

/// A slot without a source: a small box that asks for one.
private struct ReplayEmptySlot: View {
    let slot: Int
    let big: Bool
    var body: some View {
        Menu { ReplaySourceItems(slot: slot) } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: big ? 18 : 15, weight: .semibold))
                Text("CAM \(slot + 1)").font(.system(size: 12, weight: .bold))
                if big { Text(L("소스 선택")).font(.system(size: 11)).lineLimit(1) }
            }
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])).foregroundColor(Color(white: 0.34)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(L("소스 선택"))
    }
}

/// One used CAM: its live picture, big, the sound that is recorded with it, and both choices.
struct ReplaySourceCard<W: ObservableObject>: View {
    @ReplayDesk var replay
    let slot: Int
    @ObservedObject var watch: W            // this Mac's input, or the main Mac's Replay
    let stacked: Bool
    private var input: ReplaySource { replay.source(replay.settings.slots[slot]) ?? ReplaySource(id: UUID(), number: 0, name: "—") }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ReplayNow { live in head(live.channels) }.frame(height: 22)
            picture
            if stacked { VStack(spacing: 4) { sourceMenu; soundMenu } } else { HStack(spacing: 6) { sourceMenu; soundMenu } }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.12)))
        .overlay(ReplayNow { live in RoundedRectangle(cornerRadius: 7).strokeBorder(edge(live.channels), lineWidth: 2) }.allowsHitTesting(false))
    }

    private func decks(_ ch: [ReplayChannelUI]) -> [Int] { (0..<2).filter { ch[$0].camera == slot && ch[$0].clip == nil } }
    private func edge(_ ch: [ReplayChannelUI]) -> Color { decks(ch).first.map { ReplayColors.deck[$0] } ?? Color(white: 0.22) }

    private func head(_ ch: [ReplayChannelUI]) -> some View {
        let rec = replay.recording && replay.recordingSlots.indices.contains(slot) && replay.recordingSlots[slot] != nil
        return HStack(spacing: 6) {
            Text("CAM \(slot + 1)").font(.system(size: 12, weight: .heavy)).foregroundColor(slot == 1 ? .black : .white).fixedSize()
                .padding(.horizontal, 8).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill(ReplayColors.cam(slot)))
            ForEach(decks(ch), id: \.self) { d in
                ViewThatFits(in: .horizontal) {
                    Text(d == 0 ? "◀ DECK A" : "◀ DECK B")
                    Text(d == 0 ? "◀ A" : "◀ B")
                }
                .font(.system(size: 11, weight: .heavy)).foregroundColor(ReplayColors.deck[d]).lineLimit(1)
            }
            Spacer(minLength: 0)
            if rec { Text("● REC").font(.system(size: 11, weight: .heavy)).foregroundColor(.red).fixedSize() }
        }
        .help([input.size, replay.settings.codecLabel].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private var picture: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if replay.remote { ReplayRemoteCell(cell: .cam(slot), fps: 15) } else {
                let own = replay.ownInput(slot)
                MonitorView(fps: 15) { [weak own] in own?.currentFrame() }
            }
            HStack(alignment: .bottom) {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    ReplayOwnLabel(inRemote: replay.remote) {
                        Text(replay.recordTimecode()).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.7)))
                    }
                }
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
                    let (l, r) = replay.camLevel(slot)
                    HStack(spacing: 2) { VerticalMeter(level: l); VerticalMeter(level: r) }.overlay(MeterSegments())
                }
                .frame(width: 14).frame(maxHeight: 120)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .help(L("이 카메라와 함께 녹화되는 소리"))
            }
            .padding(6)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture { replay.pressCamera(slot, on: nil) }
    }

    private var sourceMenu: some View {
        Menu { ReplaySourceItems(slot: slot) } label: {
            face(AppLanguage.pick(ko: "화면", en: "Picture", [.nl: "Beeld", .fr: "Image", .es: "Imagen", .pl: "Obraz", .hi: "तस्वीर"]), input.title, .white, warn: false)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(input.title)
    }

    private func face(_ title: String, _ text: String, _ color: Color, warn: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).fixedSize()
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundColor(color).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if warn { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundColor(.orange) }
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 26)
        .replayKey(ReplayKey.neutral)
        .contentShape(Rectangle())
    }

    // MARK: Sound

    private var sound: ReplayCamSound {
        let s = replay.settings.sounds[slot]
        if case .input(let u) = s, replay.source(u) == nil { return .own }      // that input is gone
        return s
    }

    private func busName(_ b: Int) -> String { b == 0 ? "Master" : "Bus " + AudioBus.all[b] }

    private func loops(_ b: Int) -> Bool { replay.loops(b) }

    private var soundMenu: some View {
        let s = sound
        let text: (String, Color)
        var warn = false
        switch s {
        case .own: text = input.hasAudio ? (L("이 카메라 소리"), .white) : (L("카메라 소리 없음"), ReplayColors.clock)
        case .none: text = (L("소리 없이 녹화"), .secondary)
        case .bus(let b): text = (busName(b), .white); warn = loops(b)
        case .input(let u): text = (replay.source(u)?.title ?? "—", .white)
        }
        return Menu { soundItems(s) } label: { face(L("소리"), text.0, text.1, warn: warn) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help(warn ? L("이 버스에 리플레이 소리가 들어 있어 같은 소리가 다시 녹화됩니다") : L("이 카메라와 함께 녹화할 소리. 바꾸면 그때부터 녹화되는 장면에 적용됩니다"))
    }

    @ViewBuilder private func soundItems(_ now: ReplayCamSound) -> some View {
        item(L("이 카메라 소리 (기본)"), .own, now)
        Divider()
        Section(L("다른 입력의 소리")) {
            let own = input.id
            ForEach(replay.sources.filter { $0.id != own && ($0.hasAudio || $0.soundOnly || .input($0.id) == now) }) { i in
                item(i.title, .input(i.id), now)
            }
        }
        Section(L("믹서")) {
            item("Master" + (loops(0) ? "  ⚠︎" : ""), .bus(0), now)
            ForEach(busList(now), id: \.self) { b in item(busName(b) + (loops(b) ? "  ⚠︎" : ""), .bus(b), now) }
        }
        Divider()
        item(L("소리 없이 녹화"), .none, now)
    }

    private func busList(_ now: ReplayCamSound) -> [Int] {
        (1..<AudioMixer.busCount).filter { replay.buses.contains($0) || now == .bus($0) }
    }

    private func item(_ title: String, _ s: ReplayCamSound, _ now: ReplayCamSound) -> some View {
        Toggle(title, isOn: Binding(get: { s == now }, set: { _ in replay.setSound(slot, s) }))
    }
}

// MARK: - Clip list

/// Small pictures of the clips, made once each in the background.
@MainActor final class ReplayPictures: ObservableObject {
    static let shared = ReplayPictures()
    @Published private(set) var images: [String: CGImage] = [:]
    private var order: [String] = [], asked: Set<String> = []
    private static let most = 300                   // about 25 MB

    static func key(_ frame: Int64, _ camera: Int) -> String { (MacLink.shared.isRemote(.replay) ? "main/" : "") + "\(ReplaySide.now.desk.recordingNumber)/\(camera)/\(frame)" }

    func want(_ frame: Int64, camera: Int, tries: Int = 4) {
        let k = Self.key(frame, camera)
        guard images[k] == nil, asked.insert(k).inserted else { return }
        ReplaySide.now.desk.clipPicture(frame, camera: camera) { [weak self] img in
            guard let self else { return }
            if let img {
                self.images[k] = img
                self.order.append(k)
                if self.order.count > Self.most { let old = self.order.removeFirst(); self.images[old] = nil; self.asked.remove(old) }
            } else if tries > 1 {                   // just marked: the picture is still on its way to the disk
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.asked.remove(k)
                    if k == Self.key(frame, camera) { self.want(frame, camera: camera, tries: tries - 1) }
                }
            }
        }
    }
}

private struct ReplayClipPicture: View {
    @ObservedObject var pictures = ReplayPictures.shared
    let frame: Int64, camera: Int
    var body: some View {
        let k = ReplayPictures.key(frame, camera)
        ZStack {
            Color.black
            if let i = pictures.images[k] { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "film").foregroundColor(Color(white: 0.3)) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .task(id: k) { pictures.want(frame, camera: camera) }
    }
}

struct ReplayClipBin: View {
    @ReplayDesk var replay
    let wide: Bool
    @Binding var exportSelection: Set<UUID>
    @Binding var exportEvents: [ReplayEvent]
    @ViewState private var editing: Edit?
    @ObservedObject private var extra = ReplayExtraClips.shared
    @ViewState private var from = From.all
    private enum From: Hashable { case all, own, other }
    @ViewState private var air: Set<Int> = []       // numbers of the clips that go out now
    @ViewState private var airOther: Set<UUID> = [] // the same for the other Mac's
    static var qcEdit = false                       // QC picture: the editor's content of the newest clip

    struct Edit: Equatable { var id: UUID; var at: ReplayClipEditor.Part }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L("CLIP BIN")).font(.system(size: 12, weight: .bold)).fixedSize()
                    .help(L("더블클릭 = 리플레이 덱에 로드 · I / O = IN / OUT · Space = 재생 · 1–4 = 앵글"))
                Text("\(replay.events.count + (others ? extra.rows.count : 0))").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundColor(.secondary).fixedSize()
                if !exportSelection.isEmpty {
                    Button { exportEvents = replay.events.filter { exportSelection.contains($0.id) } } label: {
                        Label(Lf("선택한 클립 %@개 내보내기", "\(exportSelection.count)"), systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small).fixedSize()
                }
                Spacer(minLength: 4)
                if !replay.exportMessage.isEmpty {
                    Text(replay.exportMessage).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle).help(replay.exportMessage)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text(L("더블클릭 = 덱에 로드 · 시각을 더블클릭 = IN / OUT 고치기")).lineLimit(1)
                        Text(L("시각을 더블클릭 = IN / OUT 고치기")).lineLimit(1)
                        Color.clear.frame(width: 1, height: 1)
                    }
                    .font(.caption).foregroundColor(.secondary)
                }
                if others {
                    Picker("", selection: $from) {
                        Text(L("전체")).tag(From.all)
                        Text(L("이 맥")).tag(From.own)
                        Text(extra.macName.isEmpty ? L("서브 맥") : String(extra.macName.prefix(20))).tag(From.other)
                    }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                }
            }
            .frame(height: others ? 20 : 16)
            VStack(spacing: 0) {
                header
                Divider()
                if replay.events.isEmpty && !others {
                    Text(L("클립이 없습니다. SET IN과 SET OUT을 누르면 여기에 쌓입니다"))
                        .font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(12)
                } else {
                    List(selection: $exportSelection) {
                        if others {
                            ForEach(mixed) { m in
                                switch m {
                                case .own(let e): line(e)
                                case .other(let x): ReplayExtraRow(clip: x, wide: wide, pic: pic, time: time, length: length, angles: angles, keys: keys, more: more)
                                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)).listRowBackground(airOther.contains(x.id) ? Theme.live.opacity(0.42) : Color.clear).selectionDisabled()
                                }
                            }
                        } else {
                            ForEach(replay.events.reversed()) { line($0) }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.10)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.24), lineWidth: 1).allowsHitTesting(false))
        }
        .background(ReplayNow { live in
            let now = onAir(live.channels)
            let theirs = others ? Set((0..<2).compactMap { c in replay.delayAirTag(c) != nil ? live.channels[c].clip?.id : nil }) : []
            Color.clear.onChange(of: now, initial: true) { _, v in air = v }.onChange(of: theirs, initial: true) { _, v in airOther = v }
        })
    }

    private func line(_ e: ReplayEvent) -> some View {
        row(e)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(air.contains(e.number) ? Theme.live.opacity(0.42) : Color.clear)
    }

    /// The other Mac's clips stand in this Mac's list only.
    private var others: Bool { !replay.remote && !extra.rows.isEmpty }
    private enum Mixed: Identifiable {
        case own(ReplayEvent), other(ReplayExtraClip)
        var id: UUID { switch self { case .own(let e): return e.id; case .other(let x): return x.id } }
    }
    /// Newest first by the time of OUT.
    private var mixed: [Mixed] {
        let own: [(Date, Mixed)] = from == .other ? [] : replay.events.map { (ReplayEngine.shared.wallTime($0.outFrame) ?? .distantPast, .own($0)) }
        let other: [(Date, Mixed)] = from == .own ? [] : extra.rows.map { ($0.made, .other($0)) }
        return (own + other).sorted { $0.0 > $1.0 }.map(\.1)
    }

    /// Clips a deck shows on an output right now.
    private func onAir(_ ch: [ReplayChannelUI]) -> Set<Int> {
        Set((0..<2).compactMap { c in !ch[c].live && !ch[c].delay && ch[c].eventNumber != nil && replay.delayAirTag(c) != nil ? ch[c].eventNumber : nil })
    }

    // Column widths (wide / narrow list)
    private var pic: CGFloat { wide ? 88 : 64 }
    private var time: CGFloat { wide ? 96 : 126 }
    private let length: CGFloat = 54, keys: CGFloat = 62, more: CGFloat = 22, angles: CGFloat = 104

    private var header: some View {
        HStack(spacing: 8) {
            Text(L("클립")).frame(width: pic, alignment: .leading)
            Text(L("이름")).frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                Text("IN").foregroundColor(ReplayColors.clock).frame(width: time, alignment: .leading)
                Text("OUT").foregroundColor(ReplayColors.clock).frame(width: time, alignment: .leading)
            } else {
                Text("IN / OUT").foregroundColor(ReplayColors.clock).frame(width: time, alignment: .leading)
            }
            Text(L("길이")).frame(width: length, alignment: .leading)
            if wide { Text(L("앵글")).frame(width: angles, alignment: .leading) }
            Text(L("재생")).frame(width: keys, alignment: .leading)
            Color.clear.frame(width: more, height: 1)
        }
        .font(.system(size: 11, weight: .bold)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 16).frame(height: 24)
    }

    private func title(_ e: ReplayEvent) -> String { e.name.isEmpty ? Lf("클립 %@", "\(e.number)") : e.name }

    private func note(_ e: ReplayEvent) -> (String, Color)? {
        if let p = replay.exports[e.id] { return (Lf("내보내는 중 %@%%", "\(Int(p * 100))"), .accentColor) }
        guard let a = replay.aiClips[e.id] else { return nil }
        if a.failed { return ("AI ✕", .red) }
        if a.ready { return ("AI ✓", Color(red: 0.7, green: 0.5, blue: 1)) }
        return (String(format: "AI %.0f%%", a.progress * 100) + (a.paused ? " ⏸" : ""), a.paused ? .orange : .secondary)
    }

    private func row(_ e: ReplayEvent) -> some View {
        HStack(spacing: 8) {
            ReplayClipPicture(frame: e.inFrame, camera: e.camera).frame(width: pic, height: pic * 9 / 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(e)).font(.system(size: 13, weight: .bold)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 5) {
                    Text(String(format: "%04d", e.number) + (wide ? "" : " · CAM \(e.camera + 1)")).foregroundColor(.secondary)
                    if air.contains(e.number) { Text(wide ? "● ON AIR" : "●").foregroundColor(Color(red: 1, green: 0.55, blue: 0.5)) }
                    else if let (t, c) = note(e) {
                        Text(t).foregroundColor(c)
                            .help(replay.exports[e.id] == nil ? L("AI 슬로모션 클립: 백그라운드 렌더 진행률 — 완료되면 슬로 재생이 AI 프레임으로 부드러워집니다") : "")
                    }
                }
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .help(title(e) + " · " + source(e.camera))
            if wide {
                point(e, .inPoint, e.inFrame)
                point(e, .outPoint, e.outFrame)
            } else {
                VStack(alignment: .leading, spacing: 2) { small(e, .inPoint, "IN", e.inFrame); small(e, .outPoint, "OUT", e.outFrame) }
                    .frame(width: time, alignment: .leading)
            }
            Text(replay.duration(e)).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: length, alignment: .leading)
            if wide {
                HStack(spacing: 3) {
                    ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                        Button { replay.setEventCamera(e.id, k) } label: {
                            Text("\(k + 1)").font(.system(size: 11, weight: .heavy))
                                .foregroundColor(e.camera == k ? (k == 1 ? .black : .white) : .secondary)
                                .frame(width: 23, height: 24)
                                .replayKey(e.camera == k ? ReplayColors.cam(k) : ReplayKey.neutral, radius: 4)
                        }
                        .buttonStyle(.plain).help(source(k))
                    }
                }
                .frame(width: angles, alignment: .leading)
            }
            HStack(spacing: 4) { play(e, 0); play(e, 1) }.frame(width: keys, alignment: .leading)
            Menu { items(e) } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).frame(width: more, height: 26).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help(L("고치기, 내보내기, Video Cue, 삭제"))
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { replay.pressClip(e, on: replay.clipChannel.map { [$0] }) }
        .contextMenu { items(e) }
        .popover(isPresented: Binding(get: { editing?.id == e.id }, set: { if !$0, editing?.id == e.id { editing = nil } }), arrowEdge: .leading) {
            ReplayClipEditor(clip: e, start: editing?.at ?? .name) { editing = nil }
        }
    }

    private func source(_ k: Int) -> String {
        guard let i = replay.source(replay.settings.slots[k]) else { return "CAM \(k + 1)" }
        return "CAM \(k + 1) · \(i.title)"
    }

    private func point(_ e: ReplayEvent, _ part: ReplayClipEditor.Part, _ frame: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(replay.recordedClockTimecode(frame)).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(ReplayColors.clock)
            Text(replay.timecode(frame)).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundColor(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: time, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = Edit(id: e.id, at: part) }
        .help(L("노란색 = 녹화한 시각, 회색 = 녹화 TC. 더블클릭하면 고칩니다"))
    }

    private func small(_ e: ReplayEvent, _ part: ReplayClipEditor.Part, _ name: String, _ frame: Int64) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 9.5, weight: .bold)).foregroundColor(.secondary).frame(width: 24, alignment: .leading)
            Text(replay.recordedClockTimecode(frame)).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(ReplayColors.clock)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = Edit(id: e.id, at: part) }
        .help(Lf("녹화 TC %@. 더블클릭하면 고칩니다", replay.timecode(frame)))
    }

    private func play(_ e: ReplayEvent, _ c: Int) -> some View {
        let off = replay.settings.delayMode[c]
        return Button { replay.pressClip(e, on: [c]) } label: {
            Text(c == 0 ? "A" : "B").font(.system(size: 13, weight: .heavy)).frame(width: 28, height: 26).replayKey(ReplayKey.neutral)
        }
        .buttonStyle(.plain).disabled(off).opacity(off ? 0.35 : 1)
        .help(off ? L("이 채널은 딜레이 중이라 클립을 재생할 수 없습니다") : Lf("덱 %@에서 재생", c == 0 ? "A" : "B"))
    }

    @ViewBuilder private func items(_ e: ReplayEvent) -> some View {
        Button(L("이름과 IN · OUT 고치기…")) { editing = Edit(id: e.id, at: .name) }
        Menu(L("앵글")) {
            ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                Toggle(source(k), isOn: Binding(get: { e.camera == k }, set: { _ in replay.setEventCamera(e.id, k) }))
            }
        }
        Divider()
        Button(L("이 클립 내보내기 (MP4 · 가로/세로)")) { exportEvents = [e] }.disabled(replay.exports[e.id] != nil)
        Button(Lf("Video Cue %@의 'Replays' 목록 끝에 추가", "\(replay.settings.videoCuePlayer)")) { replay.sendToVideoCue([e]) }.disabled(replay.exports[e.id] != nil)
        Divider()
        Button(L("클립 삭제"), role: .destructive) { exportSelection.remove(e.id); replay.deleteEvent(e.id) }
    }
}

/// Name, IN and OUT of one clip; nothing changes before Apply.
struct ReplayClipEditor: View {
    enum Part: Hashable { case name, inPoint, outPoint }
    @ReplayDesk var replay
    let clip: ReplayEvent
    let start: Part
    let close: () -> Void
    @ViewState private var name = ""
    @ViewState private var points: [Int64] = []      // IN, OUT
    @ViewState private var text = ["", ""]
    @ViewState private var problem: String?
    @FocusState private var focus: Part?

    var body: some View {
        let p = points.count == 2 ? points : [clip.inFrame, clip.outFrame]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(L("이름")).fixedSize()
                TextField(Lf("클립 %@", "\(clip.number)"), text: $name).textFieldStyle(.roundedBorder).focused($focus, equals: .name)
            }
            HStack(alignment: .top, spacing: 14) { side(0, "IN", p[0]); side(1, "OUT", p[1]) }
            Text(L("시각을 쓰거나 +2, -1.5처럼 초를 써서 옮깁니다")).font(.caption).foregroundColor(.secondary)
            HStack {
                Text(L("길이") + "  " + String(format: "%.2fs", Double(p[1] - p[0]) / max(1, replay.frameRate)))
                    .font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundColor(p[1] > p[0] ? .primary : .red)
                if let m = problem { Text(m).font(.caption).foregroundColor(.orange).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                Button(L("취소"), role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(L("적용")) { apply() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 500)
        .onAppear {
            name = clip.name; points = [clip.inFrame, clip.outFrame]
            text = points.map { replay.recordedClockTimecode($0) }
            focus = start
        }
    }

    private func side(_ i: Int, _ title: String, _ frame: Int64) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13, weight: .heavy)).foregroundColor(ReplayColors.clock)
                Spacer()
                Text(replay.timecode(frame)).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
            }
            ReplayClipPicture(frame: frame, camera: clip.camera).frame(height: 128)
            TextField("00:00:00:00", text: $text[i]).textFieldStyle(.roundedBorder)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .focused($focus, equals: i == 0 ? .inPoint : .outPoint)
                .onSubmit { _ = read(i) }
            HStack(spacing: 4) {
                step(i, "−1s", -Int64(replay.frameRate.rounded())); step(i, "−1f", -1); step(i, "+1f", 1); step(i, "+1s", Int64(replay.frameRate.rounded()))
            }
            Button(L("선택한 덱의 위치로")) { put(i, replay.channelsUI[replay.selected.min() ?? 0].position) }
                .disabled(replay.channelsUI[replay.selected.min() ?? 0].clip != nil)       // another Mac's clip has no place here
                .controlSize(.small).help(L("덱에서 원하는 장면을 찾은 뒤 누릅니다"))
        }
        .frame(maxWidth: .infinity)
    }

    private func step(_ i: Int, _ t: String, _ d: Int64) -> some View {
        Button(t) { if read(i) { put(i, points[i] + d) } }.controlSize(.small).font(.system(size: 11, weight: .semibold).monospacedDigit())
    }

    private func put(_ i: Int, _ f: Int64) {
        guard points.count == 2 else { return }
        let (first, head) = replay.recordedRange()
        points[i] = max(max(0, first), min(max(0, head), f))
        text[i] = replay.recordedClockTimecode(points[i])
        problem = nil
    }

    /// What is typed in field i → the point. false = not understood (the point stays).
    @discardableResult private func read(_ i: Int) -> Bool {
        guard points.count == 2 else { return false }
        if text[i] == replay.recordedClockTimecode(points[i]) { return true }
        guard let f = replay.trimFrame(text[i], now: points[i]) else {
            problem = L("시각을 읽을 수 없거나 녹화되어 있지 않습니다"); return false
        }
        put(i, f)
        return true
    }

    private func apply() {
        guard read(0), read(1) else { return }
        let id = clip.id, new = name.trimmingCharacters(in: .whitespacesAndNewlines) != clip.name ? name : nil
        replay.setPoints(id, in: points[0], out: points[1]) { why in
            if let why { problem = why; return }
            if let new { replay.renameEvent(id, new) }
            close()
        }
    }
}

/// A clip of the other Mac: its file is on the way, here, or stuck.
private struct ReplayExtraRow: View {
    @ReplayDesk var replay
    @ObservedObject private var extra = ReplayExtraClips.shared
    let clip: ReplayExtraClip
    let wide: Bool
    let pic: CGFloat, time: CGFloat, length: CGFloat, angles: CGFloat, keys: CGFloat, more: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Color.black
                if let i = clip.picture { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fit) }
                else { Image(systemName: "film").foregroundColor(Color(white: 0.3)) }
            }
            .frame(width: pic, height: pic * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.name.isEmpty ? Lf("클립 %@", "\(clip.number)") : clip.name).font(.system(size: 13, weight: .bold)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 5) {
                    Text(extra.macName.isEmpty ? L("서브 맥") : extra.macName).foregroundColor(.white).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Theme.accent))
                    if wide { Text(String(format: "%04d", clip.number) + " · CAM \(clip.camera + 1)").foregroundColor(.secondary) } else { file }
                }
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit()).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                tc(clip.inText).frame(width: time, alignment: .leading)
                tc(clip.outText).frame(width: time, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) { tc(clip.inText); tc(clip.outText) }.frame(width: time, alignment: .leading)
            }
            Text(String(format: "%.1fs", clip.seconds)).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: length, alignment: .leading)
            if wide { file.font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: angles, alignment: .leading) }
            HStack(spacing: 4) { play(0); play(1) }.frame(width: keys, alignment: .leading)
            Menu { items } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).frame(width: more, height: 26).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        }
        .padding(.horizontal, 8).frame(height: 52).contentShape(Rectangle())
        .onTapGesture(count: 2) { if clip.playable, let c = replay.clipChannel { extra.act?(clip.id, .play(deck: c)) } }
        .contextMenu { items }
    }

    private func tc(_ t: String) -> some View {
        Text(t).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(ReplayColors.clock).lineLimit(1).minimumScaleFactor(0.8)
    }

    @ViewBuilder private var file: some View {
        switch clip.file {
        case .coming(let p):
            let p = p.isFinite ? min(1, max(0, p)) : 0
            VStack(alignment: .leading, spacing: 3) {
                Text(Lf("받는 중 %@%%", "\(Int(p * 100))")).lineLimit(1).minimumScaleFactor(0.8)
                if wide { ProgressView(value: p).progressViewStyle(.linear).controlSize(.mini) }
            }
        case .here(let what):
            VStack(alignment: .leading, spacing: 1) {
                Text("✓ " + L("받음")).foregroundColor(Color(red: 0.35, green: 0.85, blue: 0.5))
                if wide { Text(what).font(.system(size: 10)).foregroundColor(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.7).help(what)
        case .broken(let why):
            Text(why).foregroundColor(.orange).lineLimit(wide ? 2 : 1).minimumScaleFactor(0.8).help(why)
        }
    }

    private func play(_ c: Int) -> some View {
        let off = !clip.playable || replay.settings.delayMode[c]
        return Button { extra.act?(clip.id, .play(deck: c)) } label: {
            Text(c == 0 ? "A" : "B").font(.system(size: 13, weight: .heavy)).frame(width: 28, height: 26).replayKey(ReplayKey.neutral)
        }
        .buttonStyle(.plain).disabled(off).opacity(off ? 0.35 : 1)
        .help(!clip.playable ? L("파일을 다 받으면 켜집니다") : off ? L("이 채널은 딜레이 중이라 클립을 재생할 수 없습니다") : Lf("덱 %@에서 재생", c == 0 ? "A" : "B"))
    }

    @ViewBuilder private var items: some View {
        Button(Lf("Video Cue %@의 'Replays' 목록 끝에 추가", "\(replay.settings.videoCuePlayer)")) { extra.act?(clip.id, .videoCue) }.disabled(!clip.playable)
        Divider()
        Button(L("클립 삭제"), role: .destructive) { extra.act?(clip.id, .delete) }
    }
}
