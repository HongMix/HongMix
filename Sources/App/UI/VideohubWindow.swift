import SwiftUI

/// Tools › Videohub: route a Blackmagic Videohub. Panel = pick a destination, click a source (like a hardware
/// panel); Matrix = every crosspoint at once. A click routes at once; Undo puts the last route back.
struct VideohubWindow: View {
    @ObservedObject private var hubs = VideohubEngine.shared
    @ViewState private var selected: UUID? = nil

    var body: some View {
        let dev = hubs.devices.first { $0.id == selected } ?? hubs.devices[0]
        VStack(spacing: 0) {
            HStack(spacing: 6) {
              ScrollView(.horizontal, showsIndicators: false) {   // ten decks still fit: the bar scrolls
               HStack(spacing: 6) {
                ForEach(hubs.devices) { d in
                    DeviceTab(device: d, chosen: d === dev) { selected = d.id }
                        .contextMenu {
                            Button(L("이 장비 빼기"), role: .destructive) { hubs.remove(d) }.disabled(hubs.devices.count < 2)
                        }
                }
                Button { selected = hubs.add().id } label: { Image(systemName: "plus") }
                    .help(L("Videohub 추가 (IP만 다르면 몇 대든)"))
               }
              }
                Spacer(minLength: 8)
                DeviceNameField(device: dev)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            VideohubPanel(hub: dev).id(dev.id)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(Theme.window)
    }
}

/// One hub: what the window was before 2.8.6.
struct VideohubPanel: View {
    @ObservedObject var hub: VideohubDevice
    @ViewState private var output = 0
    @ViewState private var matrix = false
    @ViewState private var search = ""
    @ViewState private var arranging = false     // groups, order, hidden (routing is off meanwhile)
    @ViewState private var renaming: VHName? = nil      // which label is being typed
    @ViewState private var draft = ""
    @FocusState private var nameFocus: Bool

    private var s: VideohubState { hub.state }
    private var live: Bool { hub.status == .connected }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            ZStack {
                if s.outputLabels.isEmpty {
                    emptyState
                } else if matrix {
                    VideohubMatrix(hub: hub, output: $output)
                } else {
                    HStack(spacing: 0) {
                        destinations.frame(width: 300)
                        Divider()
                        sources
                    }
                }
                if !live && !s.outputLabels.isEmpty { offlineBanner }
            }
            if let m = hub.message {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text(m).font(.callout)
                    Spacer()
                    Button { hub.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 12).padding(.vertical, 6).background(Color.orange.opacity(0.15))
            }
        }
    }

    // MARK: Top bar: status, address, view, search, undo

    private var topBar: some View {
        HStack(spacing: 10) {
            statusPill
            TextField(L("Videohub 주소 (IP)"), text: $hub.host).textFieldStyle(.roundedBorder).frame(width: 160)
                .onSubmit { hub.connect() }
            Button(hub.status == .off ? L("연결하기") : L("연결 끊기")) {
                hub.status == .off ? hub.connect() : hub.disconnect()
            }
            .disabled(hub.host.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
            Picker("", selection: $matrix) {
                Label(L("패널"), systemImage: "square.grid.3x2").tag(false)
                Label(L("매트릭스"), systemImage: "grid").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            Toggle(isOn: $arranging) { Label(L("정리"), systemImage: "square.and.pencil") }
                .toggleStyle(.button)
                .help(L("그룹 만들기, 타일 끌어 옮기기, 숨기기 · 정리 중에는 전환되지 않습니다"))
            TextField(L("검색"), text: $search).textFieldStyle(.roundedBorder).frame(width: 150)
            Button { hub.undo() } label: { Label(L("되돌리기"), systemImage: "arrow.uturn.backward") }
                .disabled(hub.lastRoute == nil || !live)
                .help(L("마지막 전환을 이전 소스로 되돌립니다"))
        }
        .padding(10)
    }

    private var statusPill: some View {
        var (text, color): (String, Color) = switch hub.status {
        case .off: (L("꺼짐"), .gray)
        case .connecting: (L("연결 중…"), .orange)
        case .connected: ("\(s.model.isEmpty ? "Videohub" : s.model) · \(s.inputLabels.count)×\(s.outputLabels.count)", .green)
        case .failed(let why): (Lf("연결 안 됨: %@", why), .red)
        }
        if hub.addressNotApplied { (text, color) = (L("새 주소 미적용 · Return 키"), .orange) }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(color.opacity(0.15)))
        .help(text)
    }

    // MARK: Panel: destinations

    private func matches(_ label: String, _ n: Int) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || label.localizedCaseInsensitiveContains(q) || "\(n + 1)" == q
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader(L("대상 (출력)"), input: false)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections(input: false), id: \.key) { sec in
                        sectionHeader(sec.group, input: false)
                        ForEach(sec.items.filter { matches(s.outputLabels[$0], $0) }, id: \.self) { o in
                            tile(input: false, o, group: sec.group?.id) { destinationRow(o) }
                        }
                    }
                }
                .padding(6)
            }
        }
    }

    private func destinationRow(_ o: Int) -> some View {
        let chosen = o == output
        let src = s.routing.indices.contains(o) ? s.routing[o] : 0
        let waiting = hub.pending[o] != nil
        return HStack(spacing: 8) {
            Text("\(o + 1)").font(.system(size: 11, weight: .bold, design: .monospaced))
                .frame(width: 26).foregroundColor(chosen ? .white : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                if renaming == VHName(input: false, n: o) {
                    nameField
                } else {
                    Text(s.outputLabels[o]).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left").font(.system(size: 9))
                    Text(s.inputLabels.indices.contains(src) ? s.inputLabels[src] : "—").lineLimit(1)
                }
                .font(.system(size: 11)).foregroundColor(waiting ? .orange : .green.opacity(0.9))
            }
            Spacer(minLength: 0)
            lockIcon(o)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(chosen ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(chosen ? Color.accentColor : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { startRename(false, o) }
        .simultaneousGesture(TapGesture().onEnded { output = o })
        .contextMenu { Button(L("이름 바꾸기…")) { startRename(false, o) } }
    }

    @ViewBuilder private func lockIcon(_ o: Int) -> some View {
        switch s.locks.indices.contains(o) ? s.locks[o] : .unlocked {
        case .lockedByOther: Image(systemName: "lock.fill").foregroundColor(.red).help(L("다른 패널이 잠갔습니다"))
        case .lockedByUs: Image(systemName: "lock.fill").foregroundColor(.secondary).help(L("이 연결이 잠갔습니다"))
        case .unlocked: EmptyView()
        }
    }

    // MARK: Panel: sources

    private var sources: some View {
        let o = s.outputLabels.indices.contains(output) ? output : 0
        let locked = s.locks.indices.contains(o) && s.locks[o] == .lockedByOther
        let feeds = Dictionary(grouping: s.routing, by: { $0 }).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 0) {
            columnHeader(Lf("소스 → %@", s.outputLabels.indices.contains(o) ? s.outputLabels[o] : ""), input: true)
            if locked {
                Label(L("이 대상은 다른 패널이 잠가서 바꿀 수 없습니다"), systemImage: "lock.fill")
                    .font(.callout).foregroundColor(.red).padding(.horizontal, 12).padding(.bottom, 6)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sections(input: true), id: \.key) { sec in
                        sectionHeader(sec.group, input: true)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                            ForEach(sec.items.filter { matches(s.inputLabels[$0], $0) }, id: \.self) { i in
                                tile(input: true, i, group: sec.group?.id) { sourceKey(i, output: o, feeds: feeds[i] ?? 0) }
                            }
                        }
                    }
                }
                .padding(10)
            }
            .disabled((locked || !live) && !arranging)
            .opacity(locked && !arranging ? 0.5 : 1)
        }
    }

    @ViewBuilder private func sourceKey(_ i: Int, output o: Int, feeds: Int) -> some View {
        if renaming == VHName(input: true, n: i) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .monospaced)).opacity(0.7)
                nameField
                Spacer(minLength: 0)
            }
            .padding(8).frame(height: 64)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.button))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 1.5))
        } else {
            sourceButton(i, output: o, feeds: feeds)
        }
    }

    private func sourceButton(_ i: Int, output o: Int, feeds: Int) -> some View {
        let on = s.routing.indices.contains(o) && s.routing[o] == i && hub.pending[o] == nil
        let waiting = hub.pending[o] == i
        return Button {
            guard !arranging else { return }
            if let e = hub.route(output: o, input: i) { hub.message = e }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .monospaced)).opacity(0.7)
                    Spacer()
                    if feeds > 0 {
                        Text("→\(feeds)").font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4).background(Capsule().fill(Color.white.opacity(0.12)))
                            .help(Lf("%@개 대상으로 나갑니다", "\(feeds)"))
                    }
                }
                Text(s.inputLabels[i]).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(height: 64)
            .foregroundColor(on || waiting ? .black : .white)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.green : waiting ? Color.orange : Theme.button))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.08)))
            .animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain)
        .contextMenu { Button(L("이름 바꾸기…")) { startRename(true, i) } }
        .help(waiting ? L("Videohub 확인 대기 중") : on ? L("지금 연결됨") : L("클릭 = 이 소스로 전환"))
    }

    // MARK: Arranging: groups, order, hidden (this Mac only, per hub)

    private struct Sec { var key: String; var group: VideohubLayout.Group? ; var items: [Int] }

    private func layout(_ input: Bool) -> Binding<VideohubLayout> { input ? $hub.inputLayout : $hub.outputLayout }

    private func sections(input: Bool) -> [Sec] {
        let l = input ? hub.inputLayout : hub.outputLayout
        return l.sections(count: input ? s.inputLabels.count : s.outputLabels.count, showHidden: arranging)
            .map { Sec(key: $0.group?.id.uuidString ?? "rest", group: $0.group, items: $0.items) }
    }

    private func columnHeader(_ title: String, input: Bool) -> some View {
        HStack {
            header(title)
            Spacer()
            if arranging {
                Button { layout(input).wrappedValue.addGroup(L("새 그룹")) } label: { Label(L("그룹"), systemImage: "plus") }
                    .buttonStyle(.borderless).padding(.trailing, 10).padding(.top, 6)
            }
        }
    }

    /// A group's title (named and deletable while arranging); the rest gets one only when there are groups.
    @ViewBuilder private func sectionHeader(_ g: VideohubLayout.Group?, input: Bool) -> some View {
        let l = layout(input)
        if let g {
            HStack(spacing: 6) {
                if arranging {
                    Image(systemName: "folder").foregroundColor(.secondary)
                    TextField(L("그룹 이름"), text: Binding(get: { g.name }, set: { l.wrappedValue.renameGroup(g.id, $0) }))
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    Button { l.wrappedValue.deleteGroup(g.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help(L("그룹 삭제 (타일은 기타로)"))
                } else {
                    Text(g.name.isEmpty ? L("그룹") : g.name).font(.system(size: 12, weight: .bold)).foregroundColor(.white.opacity(0.85))
                }
                Spacer()
            }
            .padding(.top, 8).padding(.horizontal, 4)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in drop(items, input: input, group: g.id, before: nil) }
        } else if !l.wrappedValue.groups.isEmpty {
            Text(L("기타")).font(.system(size: 12, weight: .bold)).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8).padding(.horizontal, 4)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { items, _ in drop(items, input: input, group: nil, before: nil) }
        }
    }

    /// A tile; while arranging: an eye to hide / show, drag to move, drop another tile here to put it before.
    @ViewBuilder private func tile<C: View>(input: Bool, _ n: Int, group: UUID?, @ViewBuilder _ content: () -> C) -> some View {
        if arranging {
            let hidden = (input ? hub.inputLayout : hub.outputLayout).hidden.contains(n)
            content()
                .opacity(hidden ? 0.35 : 1)
                .overlay(alignment: .topTrailing) {
                    Button { layout(input).wrappedValue.setHidden(n, !hidden) } label: {
                        Image(systemName: hidden ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 11)).padding(4)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    .buttonStyle(.plain).padding(3)
                    .help(hidden ? L("다시 보이기") : L("숨기기"))
                }
                .draggable("\(input ? "i" : "o"):\(n)")
                .dropDestination(for: String.self) { items, _ in drop(items, input: input, group: group, before: n) }
        } else {
            content()
        }
    }

    private func drop(_ items: [String], input: Bool, group: UUID?, before: Int?) -> Bool {
        let want = input ? "i:" : "o:"
        let ns = items.compactMap { $0.hasPrefix(want) ? Int($0.dropFirst(2)) : nil }
        guard !ns.isEmpty else { return false }
        var l = layout(input).wrappedValue
        for n in ns { l.move(n, toGroup: group, before: before) }
        layout(input).wrappedValue = l
        return true
    }

    // MARK: Renaming (on the hub: every panel sees the new name)

    private func startRename(_ input: Bool, _ n: Int) {
        let labels = input ? s.inputLabels : s.outputLabels
        guard live, labels.indices.contains(n) else { return }   // a smaller hub may have answered while the menu was open
        draft = labels[n]
        renaming = VHName(input: input, n: n)
    }

    private var nameField: some View {
        TextField("", text: $draft)
            .textFieldStyle(.roundedBorder).font(.system(size: 12, weight: .semibold))
            .onSubmit {
                if let r = renaming, let e = hub.rename(input: r.input, r.n, draft) { hub.message = e }
                renaming = nil
            }
            .onExitCommand { renaming = nil }
            .focused($nameFocus)
            .onAppear { nameFocus = true }
            .help(L("Enter = 저장 (Videohub의 모든 패널에 보임) · Esc = 취소"))
    }

    // MARK: States

    private func header(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .bold)).textCase(.uppercase).foregroundColor(.secondary)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.connected.to.line.below").font(.system(size: 40)).foregroundColor(.secondary)
            Text(hub.status == .connecting ? L("Videohub에 연결하는 중…") : L("Videohub의 IP 주소를 입력하고 연결하세요"))
                .font(.headline)
            Text(L("같은 네트워크의 Blackmagic Videohub (포트 9990). 이름, 연결, 잠금을 실시간으로 보여 줍니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var offlineBanner: some View {
        VStack {
            Label(L("연결이 끊겼습니다 — 다시 연결하는 중…"), systemImage: "wifi.exclamationmark")
                .font(.callout.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.red.opacity(0.85)))
                .padding(.top, 12)
            Spacer()
        }
    }
}

private struct VHName: Equatable { var input: Bool; var n: Int }

/// Every crosspoint at once: outputs as rows, inputs as columns, one Canvas (1600 cells stay light).
private struct VideohubMatrix: View {
    @ObservedObject var hub: VideohubDevice
    @Binding var output: Int
    @ViewState private var hover: (Int, Int)? = nil

    private let cell: CGFloat = 16, labelW: CGFloat = 130, labelH: CGFloat = 110

    var body: some View {
        let s = hub.state
        let (outs, ins) = axes(s)
        let w = labelW + cell * CGFloat(ins.count), h = labelH + cell * CGFloat(outs.count)
        ScrollView([.horizontal, .vertical]) {
            Canvas { g, _ in draw(g, s) }
                .frame(width: w, height: h)
                .contentShape(Rectangle())
                .onContinuousHover { p in
                    if case .active(let pt) = p { hover = point(pt, s) } else { hover = nil }
                }
                .gesture(SpatialTapGesture().onEnded { t in
                    guard let (o, i) = point(t.location, s) else { return }
                    output = o
                    if let e = hub.route(output: o, input: i) { hub.message = e }
                })
                .padding(10)
        }
    }

    /// Rows and columns in the arranged order, hidden ones left out (real hub numbers).
    private func axes(_ s: VideohubState) -> (outs: [Int], ins: [Int]) {
        (hub.outputLayout.order(count: s.outputLabels.count), hub.inputLayout.order(count: s.inputLabels.count))
    }

    private func point(_ p: CGPoint, _ s: VideohubState) -> (Int, Int)? {
        let (outs, ins) = axes(s)
        let c = Int((p.x - labelW) / cell), r = Int((p.y - labelH) / cell)
        guard p.x >= labelW, p.y >= labelH, ins.indices.contains(c), outs.indices.contains(r) else { return nil }
        return (outs[r], ins[c])
    }

    private func draw(_ g: GraphicsContext, _ s: VideohubState) {
        let (outs, ins) = axes(s)
        let rows = outs.count, cols = ins.count
        let col = Dictionary(uniqueKeysWithValues: ins.enumerated().map { ($1, $0) })
        for (r, o) in outs.enumerated() {      // zebra rows, hovered / chosen row
            let rect = CGRect(x: labelW, y: labelH + CGFloat(r) * cell, width: CGFloat(cols) * cell, height: cell)
            if r % 2 == 0 { g.fill(Path(rect), with: .color(.white.opacity(0.03))) }
            if hover?.0 == o || o == output { g.fill(Path(rect), with: .color(.accentColor.opacity(o == output ? 0.18 : 0.10))) }
        }
        if let (_, i) = hover, let c = col[i] {
            g.fill(Path(CGRect(x: labelW + CGFloat(c) * cell, y: labelH, width: cell, height: CGFloat(rows) * cell)), with: .color(.accentColor.opacity(0.10)))
        }
        var grid = Path()
        for c in 0...cols where c % 4 == 0 { let x = labelW + CGFloat(c) * cell; grid.move(to: CGPoint(x: x, y: labelH)); grid.addLine(to: CGPoint(x: x, y: labelH + CGFloat(rows) * cell)) }
        for r in 0...rows where r % 4 == 0 { let y = labelH + CGFloat(r) * cell; grid.move(to: CGPoint(x: labelW, y: y)); grid.addLine(to: CGPoint(x: labelW + CGFloat(cols) * cell, y: y)) }
        g.stroke(grid, with: .color(.white.opacity(0.12)), lineWidth: 0.5)
        for (r, o) in outs.enumerated() {
            let y = labelH + CGFloat(r) * cell
            let bold = hover?.0 == o || o == output
            g.draw(Text("\(o + 1) \(s.outputLabels[o])").font(.system(size: 10, weight: bold ? .bold : .regular)).foregroundColor(bold ? .white : .secondary),
                   at: CGPoint(x: labelW - 6, y: y + cell / 2), anchor: .trailing)
            let pend = hub.pending[o]
            if let c = col[pend ?? s.routing[o]] {     // a hidden source: no dot in this view
                let dot = CGRect(x: labelW + CGFloat(c) * cell + 3, y: y + 3, width: cell - 6, height: cell - 6)
                g.fill(Path(ellipseIn: dot), with: .color(pend != nil ? .orange : .green))
            }
            if s.locks.indices.contains(o), s.locks[o] == .lockedByOther {
                g.draw(Text(Image(systemName: "lock.fill")).font(.system(size: 8)).foregroundColor(.red), at: CGPoint(x: 8, y: y + cell / 2))
            }
        }
        for (c, i) in ins.enumerated() {
            let x = labelW + CGFloat(c) * cell + cell / 2
            let bold = hover?.1 == i
            var t = g
            t.translateBy(x: x, y: labelH - 6)
            t.rotate(by: .degrees(-60))
            t.draw(Text("\(i + 1) \(s.inputLabels[i])").font(.system(size: 10, weight: bold ? .bold : .regular)).foregroundColor(bold ? .white : .secondary),
                   at: .zero, anchor: .leading)
        }
    }
}
