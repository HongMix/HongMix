import SwiftUI
import AppKit
import CoreImage

// 3.0.0 Tools › Virtual PTZ: make Virtual PTZ inputs, frame them on the original picture (red box), follow people
// (A–D), joystick / presets, and an overview of every box of one source. Engine: VirtualPTZ.swift.

private let vptzOrange = Color(red: 0.91, green: 0.53, blue: 0.16)   // HongMix orange #E8862A
private let vptzBox = Color(red: 0.95, green: 0.22, blue: 0.20)

/// A still of a picture for offscreen snapshots (MonitorView's Metal layer is not captured there).
enum VPTZStill {
    static func image(_ pb: CVPixelBuffer?) -> CGImage? {
        guard let pb else { return nil }
        let ci = CIImage(cvPixelBuffer: pb)
        return CIContext().createCGImage(ci, from: ci.extent)
    }
}

/// The original picture of a source, live (or a still in snapshots), filling its frame.
private struct VPTZPicture: View {
    let source: InputSource?
    let snapshot: Bool
    var body: some View {
        if snapshot {
            if let img = VPTZStill.image(source?.video.latest()) {
                Image(decorative: img, scale: 1).resizable()
            } else { Color.black }
        } else if let s = source {
            MonitorView(fps: 30) { [weak s] in s?.monitorFrame() }
        } else { Color.black }
    }
}

/// What a Virtual PTZ input shows (its box, as placed), live or a still crop in snapshots.
private struct VPTZOutputPicture: View {
    let input: VirtualInput
    let snapshot: Bool
    var body: some View {
        if snapshot {
            if let img = VPTZStill.image(input.source?.video.latest()), let m = input.ptz?.peek {
                let r = m.geo.rect(m.box)
                let crop = CGRect(x: r.minX * CGFloat(img.width), y: r.minY * CGFloat(img.height),
                                  width: r.width * CGFloat(img.width), height: r.height * CGFloat(img.height)).integral
                if let c = img.cropping(to: crop) { Image(decorative: c, scale: 1).resizable() } else { Color.black }
            } else { Color.black }
        } else {
            MonitorView(fps: 30, placement: { [weak input] in input?.videoAdjust }) { [weak input] in input?.monitorFrame() }
        }
    }
}

struct VirtualPTZWindow: View {
    enum Page: String { case editor, overview }
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    var snapshot = false
    @ViewState private var page: Page
    @ViewState private var overviewSource: UUID?

    init(snapshot: Bool = false, page: Page = .editor) {
        self.snapshot = snapshot
        _page = ViewState(wrappedValue: page)
    }

    private var list: [VirtualInput] { vp.inputs(engine) }
    private var current: VirtualInput? { list.first { $0.id == vp.selected } ?? list.first }
    private var sources: [InputSource] {
        var seen = Set<UUID>(), out: [InputSource] = []
        for v in list { if let s = v.source, seen.insert(s.id).inserted { out.append(s) } }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if list.isEmpty {
                empty
            } else {
                HStack(spacing: 0) {
                    sidebar.frame(width: 240)
                    Divider()
                    Group {
                        if page == .overview, let s = sources.first(where: { $0.id == overviewSource }) ?? current?.source ?? sources.first {
                            VPTZOverview(source: s, snapshot: snapshot, open: { v in vp.selected = v.id; page = .editor })
                        } else if let v = current {
                            VPTZEditor(input: v, snapshot: snapshot).id(v.id)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 1040, minHeight: 700)
        .background(Color(white: 0.09))
        .sheet(isPresented: Binding(get: { vp.showCreate && !snapshot }, set: { vp.showCreate = $0 })) {
            VPTZCreateSheet(initialSource: vp.createFor).environment(engine)
        }
        .onAppear { if !snapshot { watch() } }
        .onChange(of: vp.selected) { _, _ in if !snapshot { watch() } }
        .onChange(of: page) { _, _ in if !snapshot { watch() } }
        .onDisappear { if !snapshot { vp.watching = [] } }
    }

    /// People are looked for only in the source on screen.
    private func watch() {
        let s = page == .overview ? (overviewSource ?? current?.originalID) : current?.originalID
        vp.watching = s.map { [$0] } ?? []
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 18, weight: .semibold)).foregroundColor(vptzOrange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Virtual PTZ").font(.system(size: 17, weight: .bold))
                Text(L("한 카메라 화면에서 여러 입력을 잘라 냅니다 (다시 디코딩하지 않음)"))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize()
            }
            Spacer(minLength: 12)
            if !list.isEmpty {
                Picker("", selection: $page) {
                    Text(L("편집")).tag(Page.editor)
                    Text(L("개요")).tag(Page.overview)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Button {
                vp.createFor = current?.originalID
                vp.showCreate = true
            } label: {
                Label(L("+ 입력 소스 만들기"), systemImage: "plus.rectangle.on.rectangle")
                    .font(.system(size: 13, weight: .bold)).padding(.horizontal, 10).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent).tint(vptzOrange)
            .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 44)).foregroundColor(vptzOrange)
            Text(L("아직 가상 PTZ 입력이 없습니다")).font(.title3.bold())
            Text(L("카메라 하나(4K면 더 좋음)의 화면에서 진행자·게스트·투샷 같은 입력을 잘라 내고, 사람을 자동으로 따라가게 합니다. 원본은 한 번만 디코딩합니다."))
                .multilineTextAlignment(.center).foregroundColor(.secondary).frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
            Button(L("+ 입력 소스 만들기")) { vp.createFor = nil; vp.showCreate = true }
                .buttonStyle(.borderedProminent).tint(vptzOrange).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(sources, id: \.id) { s in
                    Text(Lf("원본: %@", "\(engine.number(of: s)). \(s.name)"))
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                        .lineLimit(1).padding(.top, 8).padding(.horizontal, 8)
                    ForEach(list.filter { $0.originalID == s.id }, id: \.id) { v in
                        VPTZRow(input: v, selected: v.id == current?.id) {
                            vp.selected = v.id
                            if page == .overview { overviewSource = s.id }
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(Color(white: 0.07))
    }
}

/// One Virtual PTZ input in the list: tally bar, number, name, mode.
private struct VPTZRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: VirtualInput
    let selected: Bool
    let pick: () -> Void
    var body: some View {
        let t = engine.tally(of: input)
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(t == 1 ? Theme.program : t == 2 ? Theme.preview : Color.gray.opacity(0.35))
                .frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("⤢ \(engine.number(of: input)). \(input.name)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(VPTZText.mode(input)).font(.system(size: 10)).foregroundColor(input.vptz?.following == true ? .green : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? vptzOrange.opacity(0.25) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: pick)
    }
}

enum VPTZText {
    static func mode(_ v: VirtualInput) -> String {
        let c = v.vptz ?? VirtualPTZConfig()
        if c.following { return Lf("자동 · 사람 %@", VPTZPeopleTracker.letter(c.followSlot)) }
        let m = v.ptz?.peek ?? VPTZMotion()
        return Lf("수동 · %@×", String(format: "%.1f", m.geo.zoom(m.resting)))
    }
}

// MARK: editor

private struct VPTZEditor: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    @ObservedObject var input: VirtualInput
    let snapshot: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if vp.onAirWarning == input.id {
                    Label(L("방송 중 — 상자를 움직이면 Program 화면이 바로 움직입니다"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(.black)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.orange))
                }
                Text(L("빨간 상자 = 이 입력이 내보내는 영역. 끌어서 옮기고, 모서리로 크기를 바꿉니다. 사람(A–D)을 클릭하면 따라갑니다. 빈 곳을 끌면 새 상자."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                VPTZSourceCanvas(input: input, snapshot: snapshot)
                VPTZInfoLine(input: input, snapshot: snapshot)
                VPTZSiblingRow(input: input, snapshot: snapshot)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            Divider()
            ScrollView {
                VPTZControls(input: input, snapshot: snapshot).padding(14)
            }
            .frame(width: 330)
            .background(Color(white: 0.075))
        }
    }
}

/// The original picture with the red output box, people A–D and the drag gestures.
private struct VPTZSourceCanvas: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    @ObservedObject var input: VirtualInput
    let snapshot: Bool

    private enum Drag { case move(VPTZBox), resize(anchor: CGPoint, sx: CGFloat, sy: CGFloat), draw }
    @ViewState private var drag: Drag?
    @ViewState private var drawFrom: CGPoint?
    @ViewState private var drawTo: CGPoint?
    @ViewState private var hovering = false
    @ViewState private var wheel: Any?

    var body: some View {
        let geo = input.ptz?.peek.geo ?? VPTZGeometry()
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                VPTZPicture(source: input.source, snapshot: snapshot)
                    .frame(width: g.size.width, height: g.size.height)
                if snapshot {
                    overlay(g.size, input.ptz?.peek ?? VPTZMotion())
                } else {
                    TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                        overlay(g.size, input.ptz?.peek ?? VPTZMotion())
                    }
                }
                if let a = drawFrom, let b = drawTo {
                    Rectangle().stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .frame(width: abs(b.x - a.x), height: abs(b.y - a.y))
                        .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in changed(v, g.size) }
                .onEnded { v in ended(v, g.size) })
            .onHover { hovering = $0 }
        }
        .aspectRatio(CGFloat(geo.src), contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .onAppear { if !snapshot { installWheel() } }
        .onDisappear { if let w = wheel { NSEvent.removeMonitor(w); wheel = nil } }
    }

    /// Scroll wheel over the picture: zoom (the event is used up so the window does not scroll).
    private func installWheel() {
        guard wheel == nil else { return }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak input] ev in
            guard hovering, let v = input else { return ev }
            let d = Double(ev.scrollingDeltaY) * (ev.hasPreciseScrollingDeltas ? 0.004 : 0.05)
            if d != 0 { VirtualPTZEngine.shared.step(v, zoom: max(-0.3, min(0.3, d)), e: engine) }
            return nil
        }
    }

    @ViewBuilder private func overlay(_ size: CGSize, _ m: VPTZMotion) -> some View {
        let people = input.originalID.flatMap { vp.people[$0] } ?? []
        let c = input.vptz ?? VirtualPTZConfig()
        ZStack(alignment: .topLeading) {
            ForEach(people, id: \.slot) { p in
                let followed = c.following && c.followSlot == p.slot
                let r = scaled(p.box, size)
                Rectangle()
                    .stroke(followed ? Color.green : Color.yellow.opacity(p.visible ? 0.9 : 0.4),
                            style: StrokeStyle(lineWidth: followed ? 2.5 : 1.5, dash: followed ? [] : [6, 4]))
                    .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                Text(VPTZPeopleTracker.letter(p.slot))
                    .font(.system(size: 12, weight: .heavy)).foregroundColor(.black)
                    .frame(width: 20, height: 18)
                    .background(RoundedRectangle(cornerRadius: 3).fill(followed ? Color.green : Color.yellow))
                    .position(x: r.minX + 10, y: max(9, r.minY - 9))
            }
            let r = scaled(m.geo.rect(m.box), size)
            Rectangle().fill(Color.black.opacity(0.35)).frame(width: size.width, height: size.height)
                .mask(ZStack { Rectangle(); Rectangle().frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY).blendMode(.destinationOut) }.compositingGroup())
                .allowsHitTesting(false)
            Rectangle().stroke(vptzBox, lineWidth: 3).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
            ForEach(0..<4, id: \.self) { k in
                Rectangle().fill(vptzBox).frame(width: 10, height: 10)
                    .position(x: k % 2 == 0 ? r.minX : r.maxX, y: k < 2 ? r.minY : r.maxY)
            }
            Text("\(input.name) · \(String(format: "%.1f", m.geo.zoom(m.box)))×")
                .font(.system(size: 11, weight: .bold)).foregroundColor(.white).lineLimit(1).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(vptzBox)
                .position(x: min(max(r.minX + 60, 60), size.width - 60), y: min(r.maxY + 10, size.height - 10))
        }
        .allowsHitTesting(false)
    }

    private func scaled(_ r: CGRect, _ s: CGSize) -> CGRect {
        CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height)
    }

    private func changed(_ v: DragGesture.Value, _ size: CGSize) {
        guard let live = input.ptz, size.width > 1, size.height > 1 else { return }
        let m = live.peek
        if drag == nil {
            let r = scaled(m.geo.rect(m.box), size)
            let p = v.startLocation
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
            if let k = corners.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) < 14 }) {
                let anchor = corners[3 - k]
                drag = .resize(anchor: CGPoint(x: anchor.x / size.width, y: anchor.y / size.height),
                               sx: k % 2 == 0 ? -1 : 1, sy: k < 2 ? -1 : 1)
            } else if r.contains(p) && !hitsPerson(p, size) {
                drag = .move(m.box)
            } else {
                drag = .draw
            }
        }
        switch drag {
        case .move(let b0)?:
            var b = b0
            b.cx += Double(v.translation.width / size.width)
            b.cy += Double(v.translation.height / size.height)
            VirtualPTZEngine.shared.setBox(input, b, e: engine)
        case .resize(let a, let sx, let sy)?:
            let dx = abs(Double(v.location.x / size.width - a.x)), dy = abs(Double(v.location.y / size.height - a.y))
            let w = max(VPTZGeometry.minW, max(dx, dy * m.geo.out / max(0.01, m.geo.src)))
            let h = m.geo.height(w)
            let b = VPTZBox(cx: Double(a.x) + Double(sx) * w / 2, cy: Double(a.y) + Double(sy) * h / 2, w: w)
            VirtualPTZEngine.shared.setBox(input, b, e: engine, keepFollow: input.vptz?.following == true)
        case .draw?:
            drawFrom = v.startLocation; drawTo = v.location
        case nil: break
        }
    }

    private func hitsPerson(_ p: CGPoint, _ size: CGSize) -> Bool { person(at: p, size) != nil }

    private func person(at p: CGPoint, _ size: CGSize) -> Int? {
        let people = input.originalID.flatMap { vp.people[$0] } ?? []
        let n = CGPoint(x: p.x / size.width, y: p.y / size.height)
        return people.filter { $0.box.contains(n) }.min { $0.box.width * $0.box.height < $1.box.width * $1.box.height }?.slot
    }

    private func ended(_ v: DragGesture.Value, _ size: CGSize) {
        defer { drag = nil; drawFrom = nil; drawTo = nil }
        guard case .draw? = drag, let live = input.ptz else { return }
        let a = v.startLocation, b = v.location
        if hypot(b.x - a.x, b.y - a.y) < 6 {
            // a click: the person under it is followed
            if let s = person(at: a, size) { VirtualPTZEngine.shared.follow(input, on: true, slot: s) }
            return
        }
        let r = CGRect(x: min(a.x, b.x) / size.width, y: min(a.y, b.y) / size.height,
                       width: abs(b.x - a.x) / size.width, height: abs(b.y - a.y) / size.height)
        VirtualPTZEngine.shared.setBox(input, live.peek.geo.box(around: r), animated: false, e: engine)
    }
}

/// Source size, zoom and the quality warning under the picture.
private struct VPTZInfoLine: View {
    @ObservedObject var input: VirtualInput
    let snapshot: Bool
    var body: some View {
        if snapshot { line(input.ptz?.peek ?? VPTZMotion()) } else {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in line(input.ptz?.peek ?? VPTZMotion()) }
        }
    }
    private func line(_ m: VPTZMotion) -> some View {
        let up = m.geo.upscale(m.box)
        let srcW = Int(m.geo.srcPixels), srcH = Int((m.geo.srcPixels / max(0.01, m.geo.src)).rounded())
        let boxW = Int((m.box.w * m.geo.srcPixels).rounded())
        return HStack(spacing: 14) {
            Text(Lf("원본 %@", "\(srcW)×\(srcH)")).foregroundColor(.secondary)
            Text(Lf("영역 너비 %@ px", "\(boxW)")).foregroundColor(.secondary)
            Text(Lf("줌 %@×", String(format: "%.1f", m.geo.zoom(m.box))))
            if up > VPTZGeometry.softAbove {
                Label(Lf("%@배 확대 — 화질이 떨어집니다 (1.5배 넘음)", String(format: "%.1f", up)), systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11, weight: .medium)).lineLimit(1)
    }
}

/// Right panel: output, joystick, presets, follow, moves.
private struct VPTZControls: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    @ObservedObject var input: VirtualInput
    let snapshot: Bool
    @FocusState private var keys: Bool

    private var cfg: Binding<VirtualPTZConfig> {
        Binding(get: { input.vptz ?? VirtualPTZConfig() }, set: { input.vptz = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            output
            manual
            presets
            follow
            moves
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(vptzOrange).textCase(.uppercase)
    }

    private var output: some View {
        let t = engine.tally(of: input)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                section(L("내보내는 화면"))
                Spacer()
                if t == 1 { tag("PGM", Theme.program) } else if t == 2 { tag("PVW", Theme.preview) }
            }
            VPTZOutputPicture(input: input, snapshot: snapshot)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .background(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(t == 1 ? Theme.program : t == 2 ? Theme.preview : Color.gray.opacity(0.4), lineWidth: 2))
            HStack(spacing: 6) {
                Button(L("Preview로")) { engine.setPreview(input.id) }
                Text(Lf("입력 %@ · 원본 %@", "\(engine.number(of: input))", input.source?.name ?? "—"))
                    .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }
        }
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 10, weight: .heavy)).foregroundColor(.white).padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(c))
    }

    private var manual: some View {
        VStack(alignment: .leading, spacing: 8) {
            section(L("수동"))
            HStack(alignment: .center, spacing: 14) {
                VPTZJoystick(input: input).frame(width: 110, height: 110)
                VStack(spacing: 6) {
                    Button { vp.step(input, zoom: 0.15, e: engine) } label: { Label(L("줌인"), systemImage: "plus.magnifyingglass").frame(width: 110) }
                    Button { vp.step(input, zoom: -0.15, e: engine) } label: { Label(L("줌아웃"), systemImage: "minus.magnifyingglass").frame(width: 110) }
                    Button { if let g = input.ptz?.peek.geo { vp.setBox(input, g.full, animated: true, e: engine) } } label: {
                        Label(L("전체 화면"), systemImage: "arrow.up.left.and.arrow.down.right").frame(width: 110)
                    }
                }
            }
            Text(L("화살표 키: 이동 · + / − 또는 휠: 줌"))
                .font(.system(size: 10)).foregroundColor(.secondary)
        }
        .focusable(!snapshot)
        .focused($keys)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, "+", "=", "-"], phases: [.down, .repeat]) { k in
            switch k.key {
            case .leftArrow: vp.step(input, pan: -0.05, e: engine)
            case .rightArrow: vp.step(input, pan: 0.05, e: engine)
            case .upArrow: vp.step(input, tilt: -0.05, e: engine)
            case .downArrow: vp.step(input, tilt: 0.05, e: engine)
            case "-": vp.step(input, zoom: -0.1, e: engine)
            default: vp.step(input, zoom: 0.1, e: engine)
            }
            return .handled
        }
        .onAppear { if !snapshot { keys = true } }
    }

    private var presets: some View {
        let list = input.vptz?.presets ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                section(L("프리셋"))
                Spacer()
                Button(L("+ 지금 화면 저장")) {
                    let used = Set(list.map(\.number))
                    if let n = (1...99).first(where: { !used.contains($0) }) { vp.save(input, preset: n) }
                }
                .controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(1...8, id: \.self) { n in
                    let p = list.first { $0.number == n }
                    Button {
                        if p != nil { _ = vp.recall(input, preset: n, e: engine) } else { vp.save(input, preset: n) }
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(n)").font(.system(size: 12, weight: .bold))
                            Text(p?.name ?? L("비어 있음")).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .tint(input.lastPreset == n ? vptzOrange : nil)
                    .opacity(p == nil ? 0.6 : 1)
                    .contextMenu {
                        Button(L("지금 화면으로 저장")) { vp.save(input, preset: n) }
                        if p != nil { Button(L("삭제"), role: .destructive) { vp.deletePreset(input, n) } }
                    }
                }
            }
            Text(L("빈 칸 클릭 = 저장 · 오른쪽 클릭 = 덮어쓰기·삭제")).font(.system(size: 10)).foregroundColor(.secondary)
        }
    }

    private var follow: some View {
        let seen = Set((input.originalID.flatMap { vp.people[$0] } ?? []).filter(\.visible).map(\.slot))
        return VStack(alignment: .leading, spacing: 8) {
            section(L("자동 따라가기"))
            Toggle(L("고른 사람 따라가기 (줌은 그대로)"), isOn: Binding(get: { cfg.wrappedValue.following },
                                                       set: { vp.follow(input, on: $0) }))
            HStack(spacing: 6) {
                Text(L("사람")).frame(width: 78, alignment: .leading).lineLimit(1)
                ForEach(0..<4, id: \.self) { k in
                    let on = cfg.wrappedValue.followSlot == k
                    Button { vp.follow(input, on: true, slot: k) } label: {
                        Text(VPTZPeopleTracker.letter(k)).font(.system(size: 12, weight: .heavy)).frame(width: 34, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .tint(on && cfg.wrappedValue.following ? .green : on ? vptzOrange : nil)
                    .opacity(seen.contains(k) || on ? 1 : 0.45)
                }
            }
            slider(L("머리 위 여백"), cfg.follow.headroom, 0...0.3, percent: true)
            HStack {
                Text(L("가로 위치")).frame(width: 78, alignment: .leading).lineLimit(1)
                Picker("", selection: cfg.follow.horizontal) {
                    Text(L("왼쪽")).tag(VPTZHorizontal.left)
                    Text(L("가운데")).tag(VPTZHorizontal.center)
                    Text(L("오른쪽")).tag(VPTZHorizontal.right)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 2) {
                slider(L("속도"), cfg.follow.speed, 0...1, percent: false)
                HStack { Text(L("부드럽게")); Spacer(); Text(L("빠르게")) }.font(.system(size: 9)).foregroundColor(.secondary).padding(.leading, 70)
            }
            slider(L("흔들림 무시"), cfg.follow.deadzone, 0...0.3, percent: true)
            Toggle(L("사람을 놓치면 넓게 (끄면 마지막 자리 유지)"), isOn: cfg.follow.wideWhenLost)
        }
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, percent: Bool) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).lineLimit(1).minimumScaleFactor(0.85)
            Slider(value: v, in: r)
            Text(percent ? "\(Int((v.wrappedValue * 100).rounded()))%" : "\(Int((v.wrappedValue * 100).rounded()))")
                .font(.system(size: 10).monospacedDigit()).frame(width: 34, alignment: .trailing)
        }
    }

    private var moves: some View {
        VStack(alignment: .leading, spacing: 8) {
            section(L("움직임"))
            HStack {
                Toggle(L("부드럽게 이동"), isOn: cfg.smooth)
                Spacer()
                Stepper(value: cfg.moveSeconds, in: 0.5...5, step: 0.5) {
                    Text(Lf("%@초", String(format: "%.1f", cfg.wrappedValue.moveSeconds))).font(.system(size: 11).monospacedDigit())
                }
                .disabled(!cfg.wrappedValue.smooth)
                .fixedSize()
            }
            Picker(L("카메라 방식"), selection: cfg.mode) {
                Text(L("따로 있는 카메라 (컷)")).tag(VPTZCameraMode.cut)
                Text(L("움직이는 한 카메라")).tag(VPTZCameraMode.glide)
            }
            Text(cfg.wrappedValue.mode == .cut
                 ? L("다른 입력처럼 컷으로 바뀝니다.")
                 : L("같은 원본의 가상 PTZ에서 넘어오면 상자가 그 자리에서 부드럽게 옮겨 옵니다."))
                .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(L("MultiCorder ISO 녹화 (잘린 화면 그대로)"), isOn: $input.multiCorder)
                .padding(.top, 4)
        }
    }
}

/// Spring-back joystick (the PTZ window's face): pan / tilt while held, stops by itself when released.
struct VPTZJoystick: View {       // also used by PTZ Control (3.0.2, #138)
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: VirtualInput
    @ViewState private var offset: CGSize = .zero
    @ViewState private var dragging = false

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2
            PTZJoystickFace(r: r, offset: offset)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        dragging = true
                        var d = CGSize(width: v.location.x - r, height: v.location.y - r)
                        let len = hypot(d.width, d.height), maxLen = r * 0.75
                        if len > maxLen { d = CGSize(width: d.width / len * maxLen, height: d.height / len * maxLen) }
                        offset = d
                        send(maxLen)
                    }
                    .onEnded { _ in
                        dragging = false
                        offset = .zero
                        VirtualPTZEngine.shared.joystick(input, x: 0, y: 0, z: 0, e: engine)
                    })
                .task(id: dragging) {   // keep-alive while held still (the box stops 0.5 s after the last one)
                    while dragging, !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(200))
                        if dragging, !Task.isCancelled { send(r * 0.75) }
                    }
                }
        }
    }

    private func send(_ maxLen: CGFloat) {
        VirtualPTZEngine.shared.joystick(input, x: Double(offset.width / maxLen), y: Double(offset.height / maxLen), z: 0, e: engine)
    }
}

// MARK: overview

/// One source with every Virtual PTZ box on it (numbered, coloured by tally) and a row of the outputs.
private struct VPTZOverview: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    let source: InputSource
    let snapshot: Bool
    let open: (VirtualInput) -> Void

    private var outs: [VirtualInput] { vp.inputs(engine).filter { $0.originalID == source.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Lf("원본: %@ — 상자 색: 빨강 = Program, 초록 = Preview", "\(engine.number(of: source)). \(source.name)"))
                .font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    VPTZPicture(source: source, snapshot: snapshot).frame(width: g.size.width, height: g.size.height)
                    if snapshot { boxes(g.size) } else {
                        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in boxes(g.size) }
                    }
                }
            }
            .aspectRatio(CGFloat(outs.first?.ptz?.peek.geo.src ?? 16.0 / 9), contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .frame(maxHeight: 430)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(outs.enumerated()), id: \.element.id) { k, v in
                        VPTZOutputCard(input: v, index: k + 1, snapshot: snapshot).onTapGesture { open(v) }
                    }
                }
                .padding(.bottom, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func color(_ v: VirtualInput) -> Color {
        let t = engine.tally(of: v)
        return t == 1 ? Theme.program : t == 2 ? Theme.preview : Color.white.opacity(0.75)
    }

    @ViewBuilder private func boxes(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(outs.enumerated()), id: \.element.id) { k, v in
                if let m = v.ptz?.peek {
                    let r0 = m.geo.rect(m.box)
                    let r = CGRect(x: r0.minX * size.width, y: r0.minY * size.height, width: r0.width * size.width, height: r0.height * size.height)
                    Rectangle().stroke(color(v), lineWidth: engine.tally(of: v) == 0 ? 2 : 3.5)
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                    Text("\(k + 1) \(v.name)")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(.black).lineLimit(1).fixedSize()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(color(v))
                        .position(x: r.minX + 40, y: max(10, r.minY + 10))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Editor: every Virtual PTZ output of the same source under the picture (tally borders + mode), so the
/// operator sees all crops while editing one. Click one to edit it.
private struct VPTZSiblingRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var vp = VirtualPTZEngine.shared
    @ObservedObject var input: VirtualInput
    let snapshot: Bool
    var body: some View {
        let outs = vp.inputs(engine).filter { $0.originalID == input.originalID }
        if outs.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("이 원본의 모든 출력 (클릭 = 편집)")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(outs.enumerated()), id: \.element.id) { k, v in
                            VPTZOutputCard(input: v, index: k + 1, snapshot: snapshot, width: 150, editing: v.id == input.id)
                                .onTapGesture { vp.selected = v.id }
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
            .padding(.top, 6)
        }
    }
}

private struct VPTZOutputCard: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var input: VirtualInput
    let index: Int
    let snapshot: Bool
    var width: CGFloat = 208
    var editing = false
    var body: some View {
        let t = engine.tally(of: input)
        let c = t == 1 ? Theme.program : t == 2 ? Theme.preview : Color.gray.opacity(0.5)
        VStack(alignment: .leading, spacing: 4) {
            VPTZOutputPicture(input: input, snapshot: snapshot)
                .frame(width: width, height: width * 9 / 16).background(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(c, lineWidth: t == 0 ? 1 : 3))
            Text("\(index) · ⤢ \(engine.number(of: input)). \(input.name)").font(.system(size: width < 200 ? 11 : 12, weight: .semibold)).lineLimit(1)
                .foregroundColor(editing ? .orange : .primary)
            Text(VPTZText.mode(input)).font(.system(size: 10))
                .foregroundColor(input.vptz?.following == true ? .green : .secondary).lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}

// MARK: create

/// What the create form fills in (also used by Add Input › Virtual PTZ).
struct VPTZDraft {
    var source: UUID?
    var names: [String] = [""]
    var start: VirtualPTZEngine.Start = .center
}

/// Source (with resolution), names (several at once), start position.
struct VPTZCreateForm: View {
    @Environment(SwitcherEngine.self) var engine
    @Binding var draft: VPTZDraft

    static func sources(_ e: SwitcherEngine) -> [InputSource] {
        e.inputs.filter { !($0 is VirtualInput) && !$0.kind.isAudioOnly }
    }
    static func resolution(_ i: InputSource) -> String {
        guard let f = i.video.latest() else { return L("신호 없음") }
        return "\(CVPixelBufferGetWidth(f))×\(CVPixelBufferGetHeight(f))"
    }

    var body: some View {
        Section(L("원본")) {
            Picker(L("원본 입력"), selection: $draft.source) {
                Text(L("선택…")).tag(UUID?.none)
                ForEach(Self.sources(engine), id: \.id) { i in
                    Text("\(engine.number(of: i)). \(i.name) · \(Self.resolution(i))").tag(UUID?.some(i.id))
                }
            }
            Text(L("4K 원본이면 2배까지 확대해도 HD 화질 그대로입니다. 원본은 한 번만 디코딩합니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        Section(L("이름 (하나에 입력 하나)")) {
            ForEach(draft.names.indices, id: \.self) { k in
                HStack {
                    TextField(Lf("이름 %@", "\(k + 1)"), text: Binding(get: { draft.names.indices.contains(k) ? draft.names[k] : "" },
                                                                    set: { if draft.names.indices.contains(k) { draft.names[k] = $0 } }),
                              prompt: Text(k == 0 ? L("예: 진행자") : k == 1 ? L("예: 게스트") : L("예: 투샷")))
                    if draft.names.count > 1 {
                        Button { draft.names.remove(at: k) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
            }
            if draft.names.count < 8 {
                Button(L("+ 이름 추가")) { draft.names.append("") }
            }
        }
        Section(L("시작 위치")) {
            Picker(L("시작 위치"), selection: $draft.start) {
                Text(L("가운데 (2배)")).tag(VirtualPTZEngine.Start.center)
                Text(L("전체 화면")).tag(VirtualPTZEngine.Start.full)
                Text(L("사람 찾기 (AR)")).tag(VirtualPTZEngine.Start.people)
            }
            .pickerStyle(.radioGroup)
            Text(L("사람 찾기: 찾은 사람을 왼쪽부터 이름 순서대로 잡고, 남는 이름은 모두를 잡는 투샷이 됩니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Make the inputs (people: after a search off the main thread).
    static func commit(_ d: VPTZDraft, _ e: SwitcherEngine) {
        guard let src = e.inputs.first(where: { $0.id == d.source }) else { return }
        let names = d.names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let vp = VirtualPTZEngine.shared
        if d.start == .people {
            vp.findPeople(in: src) { p in vp.create(source: src, names: names, start: .people, people: p, e: e) }
        } else {
            vp.create(source: src, names: names, start: d.start, e: e)
        }
    }
}

struct VPTZCreateSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss
    @ViewState private var draft = VPTZDraft()
    let initialSource: UUID?
    var snapshot = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("가상 PTZ 입력 만들기")).font(.title3.bold())
                Spacer()
            }
            .padding([.horizontal, .top], 16)
            Form { VPTZCreateForm(draft: $draft) }
                .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(L("취소")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("만들기")) {
                    VPTZCreateForm.commit(draft, engine)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.source == nil)
            }
            .padding(12)
        }
        .frame(width: 560, height: 620)
        .onAppear {
            draft.source = initialSource ?? draft.source ?? VPTZCreateForm.sources(engine).first?.id
            if snapshot { draft.names = [L("진행자"), L("게스트"), L("투샷")]; draft.start = .people }
        }
    }
}
