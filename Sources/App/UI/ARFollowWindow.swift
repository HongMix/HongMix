import SwiftUI
import AppKit

/// "AR follow" window for one camera: pick the person, horse or car a graphic should follow (click one of the
/// suggested boxes, or drag a box around anything), choose the graphic and where it sits.
enum ARFollowWindow {
    private static var windows: [UUID: NSWindow] = [:]

    static func show(_ camera: InputSource, engine: SwitcherEngine) {
        if let w = windows[camera.id] { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.title = Lf("AR 따라가기 · %@", camera.name)
        w.contentView = NSHostingView(rootView: ARFollowView(camera: camera).environment(engine))
        w.contentMinSize = NSSize(width: 520, height: 420)
        w.center()
        let id = camera.id
        windows[id] = w
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            windows[id] = nil
            if let token { NotificationCenter.default.removeObserver(token) }
        }
        w.makeKeyAndOrderFront(nil)
    }

    /// The camera was removed from the project.
    static func close(_ id: UUID) { windows[id]?.close() }

    /// On screen (not minimized or hidden behind others): only then does the window look for suggestions.
    static func isVisible(_ id: UUID) -> Bool { windows[id]?.occlusionState.contains(.visible) ?? false }
}

struct ARFollowView: View {
    @Environment(SwitcherEngine.self) var engine
    let camera: InputSource
    @ObservedObject private var ar = ARFollowEngine.shared
    @ViewState private var suggestions: [CGRect] = []
    @ViewState private var people: [CGRect] = []
    @ViewState private var graphicID: UUID?
    @ViewState private var anchor: ARAnchor = .above
    @ViewState private var gap: Double = 0.02
    @ViewState private var dragFrom: CGPoint?
    @ViewState private var dragTo: CGPoint?
    @ViewState private var finder: Timer?

    private var graphics: [InputSource] { engine.inputs.filter { $0.id != camera.id && $0.kind != .audio } }
    private var following: ARFollowEngine.Status? { graphicID.flatMap { ar.status[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("노란 상자(사람·말·차)를 클릭하거나 따라갈 것 주위로 상자를 그리세요."))
                .font(.callout).foregroundColor(.secondary)
            picture
            HStack(spacing: 12) {
                Picker(L("그래픽"), selection: $graphicID) {
                    Text(L("선택…")).tag(UUID?.none)
                    ForEach(graphics) { g in Text("\(engine.number(of: g)). \(g.name)").tag(UUID?.some(g.id)) }
                }
                .frame(maxWidth: 280)
                .help(L("따라가게 할 그래픽 (예: 이름 타이틀). 투명 배경이 있는 입력."))
                Picker(L("위치"), selection: $anchor) {
                    Text(L("위")).tag(ARAnchor.above)
                    Text(L("아래")).tag(ARAnchor.below)
                    Text(L("왼쪽")).tag(ARAnchor.left)
                    Text(L("오른쪽")).tag(ARAnchor.right)
                }
                .pickerStyle(.segmented).fixedSize()      // a fixed width broke "Position" into one letter per line
            }
            HStack(spacing: 12) {
                Text(L("간격"))
                Slider(value: $gap, in: 0...0.1).frame(width: 180)
                Button(L("가장 큰 것 따라가기")) { if let b = ARFinder.biggest((people, suggestions)) { start(b) } }
                    .disabled(graphicID == nil || suggestions.isEmpty)
                    .help(L("찾은 사람 중 가장 큰 사람을, 없으면 가장 큰 대상을 따라갑니다"))
                Spacer()
                statusBadge
                Button(L("멈추기")) { if let g = graphicID { ar.stop(graphic: g) } }
                    .disabled(following == nil)
            }
            Text(L("그래픽은 오버레이 버튼으로 켜고 끕니다. 이 카메라가 Program에 있을 때만 보이고, 대상을 놓치면 사라졌다가 다시 찾으면 나타납니다. 추적은 이 카메라가 Preview나 Program에 있을 때만 돌아서, Program으로 넘길 때 이미 자리를 잡고 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(14)
        .onChange(of: anchor) { _, _ in pushSettings() }
        .onChange(of: gap) { _, _ in pushSettings() }
        .onChange(of: graphicID) { _, g in
            if let g, let s = ar.follows[g] { anchor = s.anchor; gap = Double(s.gap) }
        }
        .onAppear {
            graphicID = ar.follows.first { $0.value.camera == camera.id }?.key
                ?? graphics.first { $0.kind == .title }?.id
            startFinder()
        }
        .onDisappear { finder?.invalidate(); finder = nil }
    }

    private var picture: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                MonitorView(fps: 30) { [weak camera] in camera?.monitorFrame() }
                ForEach(Array(suggestions.enumerated()), id: \.offset) { _, b in
                    Rectangle().stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: b.width * g.size.width, height: b.height * g.size.height)
                        .position(x: b.midX * g.size.width, y: b.midY * g.size.height)
                }
                if let a = dragFrom, let b = dragTo {
                    Rectangle().stroke(Color.green, lineWidth: 2)
                        .frame(width: abs(b.x - a.x), height: abs(b.y - a.y))
                        .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragFrom = v.startLocation; dragTo = v.location }
                .onEnded { v in
                    dragFrom = nil; dragTo = nil
                    let w = g.size.width, h = g.size.height
                    guard w > 0, h > 0 else { return }
                    let a = CGPoint(x: v.startLocation.x / w, y: v.startLocation.y / h)
                    let b = CGPoint(x: v.location.x / w, y: v.location.y / h)
                    if hypot(b.x - a.x, b.y - a.y) < 0.02 {   // a click: the suggestion under it
                        if let s = ARPick.at(a, in: suggestions) { start(s) }
                    } else {
                        start(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
                    }
                })
            .allowsHitTesting(graphicID != nil)
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .background(Color.black)
    }

    private var statusBadge: some View {
        let s = following
        return Text(s == .following ? L("따라가는 중") : s == .lost ? L("놓침, 다시 찾는 중...")
                    : s == .idle ? L("대기: Program·Preview에 없음") : L("따라가지 않음"))
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(s == nil ? .secondary : .black)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 3)
                .fill(s == .following ? Color.green : s == .lost ? Color.orange : s == .idle ? Color.gray : Color.clear))
    }

    private func start(_ box: CGRect) {
        guard let gid = graphicID, let gr = engine.inputs.first(where: { $0.id == gid }), box.width > 0.005, box.height > 0.005 else { return }
        // a person re-acquires the biggest person after a cut; another subject the operator chose stays as before
        let target: ARTarget? = people.contains(box) ? .person : suggestions.contains(box) ? .any : nil
        ar.follow(graphic: gr, camera: camera, box: box,
                  settings: ARFollowSettings(camera: camera.id, anchor: anchor, gap: CGFloat(gap)), target: target)
    }

    private func pushSettings() {
        guard let g = graphicID, ar.follows[g] != nil else { return }
        ar.set(ARFollowSettings(camera: camera.id, anchor: anchor, gap: CGFloat(gap)), for: g)
    }

    /// Suggestions twice a second while the window is on screen (Vision on the finder's queue, one at a time).
    private func startFinder() {
        finder?.invalidate()
        var busy = false
        let id = camera.id
        finder = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak camera] _ in
            guard !busy, ARFollowWindow.isVisible(id), let camera, camera.video.age < 0.5, let pb = camera.video.latest() else { return }
            busy = true
            ARFinder.search(pb) { found in people = found.people; suggestions = found.people + found.other; busy = false }
        }
    }
}
