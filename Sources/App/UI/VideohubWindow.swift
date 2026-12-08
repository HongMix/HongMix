import SwiftUI

/// Tools › Videohub: route a Blackmagic Videohub. Panel = pick a destination, click a source (like a hardware
/// panel); Matrix = every crosspoint at once. A click routes at once; Undo puts the last route back.
struct VideohubWindow: View {
    @ObservedObject private var hub = VideohubEngine.shared
    @ViewState private var output = 0
    @ViewState private var matrix = false
    @ViewState private var search = ""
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
        .frame(minWidth: 900, minHeight: 560)
        .background(Theme.window)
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
            TextField(L("검색"), text: $search).textFieldStyle(.roundedBorder).frame(width: 150)
            Button { hub.undo() } label: { Label(L("되돌리기"), systemImage: "arrow.uturn.backward") }
                .disabled(hub.lastRoute == nil || !live)
                .help(L("마지막 전환을 이전 소스로 되돌립니다"))
        }
        .padding(10)
    }

    private var statusPill: some View {
        let (text, color): (String, Color) = switch hub.status {
        case .off: (L("꺼짐"), .gray)
        case .connecting: (L("연결 중…"), .orange)
        case .connected: ("\(s.model.isEmpty ? "Videohub" : s.model) · \(s.inputLabels.count)×\(s.outputLabels.count)", .green)
        case .failed(let why): (Lf("연결 안 됨: %@", why), .red)
        }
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
            header(L("대상 (출력)"))
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(s.outputLabels.indices.filter { matches(s.outputLabels[$0], $0) }, id: \.self) { o in
                        destinationRow(o)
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
            header(Lf("소스 → %@", s.outputLabels.indices.contains(o) ? s.outputLabels[o] : ""))
            if locked {
                Label(L("이 대상은 다른 패널이 잠가서 바꿀 수 없습니다"), systemImage: "lock.fill")
                    .font(.callout).foregroundColor(.red).padding(.horizontal, 12).padding(.bottom, 6)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                    ForEach(s.inputLabels.indices.filter { matches(s.inputLabels[$0], $0) }, id: \.self) { i in
                        sourceKey(i, output: o, feeds: feeds[i] ?? 0)
                    }
                }
                .padding(10)
            }
            .disabled(locked || !live)
            .opacity(locked ? 0.5 : 1)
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

    // MARK: Renaming (on the hub: every panel sees the new name)

    private func startRename(_ input: Bool, _ n: Int) {
        guard live else { return }
        draft = input ? s.inputLabels[n] : s.outputLabels[n]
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
    @ObservedObject var hub: VideohubEngine
    @Binding var output: Int
    @ViewState private var hover: (Int, Int)? = nil

    private let cell: CGFloat = 16, labelW: CGFloat = 130, labelH: CGFloat = 110

    var body: some View {
        let s = hub.state
        let w = labelW + cell * CGFloat(s.inputLabels.count), h = labelH + cell * CGFloat(s.outputLabels.count)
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

    private func point(_ p: CGPoint, _ s: VideohubState) -> (Int, Int)? {
        let i = Int((p.x - labelW) / cell), o = Int((p.y - labelH) / cell)
        guard p.x >= labelW, p.y >= labelH, s.inputLabels.indices.contains(i), s.outputLabels.indices.contains(o) else { return nil }
        return (o, i)
    }

    private func draw(_ g: GraphicsContext, _ s: VideohubState) {
        let rows = s.outputLabels.count, cols = s.inputLabels.count
        for o in 0..<rows {      // zebra rows, hovered row and column
            let r = CGRect(x: labelW, y: labelH + CGFloat(o) * cell, width: CGFloat(cols) * cell, height: cell)
            if o % 2 == 0 { g.fill(Path(r), with: .color(.white.opacity(0.03))) }
            if hover?.0 == o || o == output { g.fill(Path(r), with: .color(.accentColor.opacity(o == output ? 0.18 : 0.10))) }
        }
        if let (_, i) = hover {
            g.fill(Path(CGRect(x: labelW + CGFloat(i) * cell, y: labelH, width: cell, height: CGFloat(rows) * cell)), with: .color(.accentColor.opacity(0.10)))
        }
        var grid = Path()
        for c in 0...cols where c % 4 == 0 { let x = labelW + CGFloat(c) * cell; grid.move(to: CGPoint(x: x, y: labelH)); grid.addLine(to: CGPoint(x: x, y: labelH + CGFloat(rows) * cell)) }
        for r in 0...rows where r % 4 == 0 { let y = labelH + CGFloat(r) * cell; grid.move(to: CGPoint(x: labelW, y: y)); grid.addLine(to: CGPoint(x: labelW + CGFloat(cols) * cell, y: y)) }
        g.stroke(grid, with: .color(.white.opacity(0.12)), lineWidth: 0.5)
        for o in 0..<rows {
            let y = labelH + CGFloat(o) * cell
            let bold = hover?.0 == o || o == output
            g.draw(Text("\(o + 1) \(s.outputLabels[o])").font(.system(size: 10, weight: bold ? .bold : .regular)).foregroundColor(bold ? .white : .secondary),
                   at: CGPoint(x: labelW - 6, y: y + cell / 2), anchor: .trailing)
            let i = s.routing[o]
            let pend = hub.pending[o]
            let dot = CGRect(x: labelW + CGFloat(pend ?? i) * cell + 3, y: y + 3, width: cell - 6, height: cell - 6)
            g.fill(Path(ellipseIn: dot), with: .color(pend != nil ? .orange : .green))
            if s.locks.indices.contains(o), s.locks[o] == .lockedByOther {
                g.draw(Text(Image(systemName: "lock.fill")).font(.system(size: 8)).foregroundColor(.red), at: CGPoint(x: 8, y: y + cell / 2))
            }
        }
        for i in 0..<cols {
            let x = labelW + CGFloat(i) * cell + cell / 2
            let bold = hover?.1 == i
            var t = g
            t.translateBy(x: x, y: labelH - 6)
            t.rotate(by: .degrees(-60))
            t.draw(Text("\(i + 1) \(s.inputLabels[i])").font(.system(size: 10, weight: bold ? .bold : .regular)).foregroundColor(bold ? .white : .secondary),
                   at: .zero, anchor: .leading)
        }
    }
}
