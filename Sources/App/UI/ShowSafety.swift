import AppKit
import SwiftUI

// 3.0.7 (승훈): the show lock and the status light. Both sit in the top bar, on the bottom bar, or nowhere (⋯ Tools).

// MARK: - Show lock

/// While it is on, what could ruin a running show needs a 2-second hold: stopping a recording, a stream or an external output,
/// closing an input, settings, another project, quitting. Cutting, titles, sound, Replay playback and starting are as always.
/// Clicks and keys on this Mac only: the API, Companion, MIDI and macros are not held. Off at every launch.
final class ShowLock: ObservableObject {
    static let shared = ShowLock()
    static let seconds = 2.0
    @Published private(set) var on = false
    /// The API closes a window with the same call as a click on its red button; it is not held.
    private var passing = false
    var holds: Bool { on && !passing }
    func pass(_ go: () -> Void) { passing = true; go(); passing = false }
    struct Ask { let what: String; let dropped: () -> Void; let go: () -> Void }
    private(set) var asking: Ask?
    private var panel: NSPanel?
    private var closing: DispatchWorkItem?
    private var esc: Any?

    func set(_ v: Bool) {
        guard on != v else { return }
        on = v; close()
        // settings left open would still take clicks: the gear opens them again, held
        if v { for w in NSApp.windows where w.isVisible && w.identifier?.rawValue.contains("Settings") == true { w.close() } }
        AppLog.info("Show lock " + (v ? "on" : "off"))
    }

    /// Off: `go` at once. On: `go` after the hold. It may come seconds later: what `go` stops may have stopped meanwhile.
    static func run(_ what: String, _ go: @escaping () -> Void) {
        guard shared.on else { return go() }
        shared.ask(what, go)
    }

    /// A small floating window with the button to hold, at the pointer. Never modal; gone after 12 s, with Esc or when unlocked.
    /// It never takes the keyboard: Space and the number keys go on cutting. `dropped`: nobody held it.
    func ask(_ what: String, detail: String = "", dropped: @escaping () -> Void = {}, _ go: @escaping () -> Void) {
        close()
        asking = Ask(what: what, dropped: dropped, go: go)
        let p = HoldPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 130), styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = L("방송 잠금")
        p.identifier = NSUserInterfaceItemIdentifier("showLock")
        p.isReleasedWhenClosed = false; p.level = .floating; p.hidesOnDeactivate = false
        p.appearance = NSAppearance(named: .darkAqua)
        let v = FirstMouseHost(rootView: AnyView(HoldQuestion(what: what, detail: detail) { [weak self] in self?.finish() }))
        p.contentView = v
        p.setContentSize(v.fittingSize)
        let m = NSEvent.mouseLocation, f = p.frame
        let s = (NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? f
        p.setFrameOrigin(NSPoint(x: min(max(m.x - f.width / 2, s.minX + 8), s.maxX - f.width - 8), y: min(max(m.y + 14, s.minY + 8), s.maxY - f.height - 8)))
        panel = p
        p.orderFront(nil)
        esc = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard ev.keyCode == 53, let self, self.panel != nil else { return ev }
            self.close(); return nil
        }
        later(12)
    }
    private func later(_ s: Double) {
        closing?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        closing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
    /// The button is down: the window stays for as long as that takes.
    func pressing(_ down: Bool) { if down { closing?.cancel() } else if panel != nil { later(12) } }

    func finish() {
        guard let a = asking else { return }
        asking = nil
        close()
        AppLog.info("Show lock: held for \"\(a.what)\"")
        a.go()
    }
    func close() {
        let a = asking
        closing?.cancel(); closing = nil; asking = nil
        if let esc { NSEvent.removeMonitor(esc) }
        esc = nil
        panel?.orderOut(nil); panel = nil
        a?.dropped()
    }
}

private final class HoldPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func close() { super.close(); ShowLock.shared.close() }
}
private final class FirstMouseHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Fills from the left while it is held; the action runs when it is full, never before.
struct HoldFill: ViewModifier {
    let color: Color
    let done: () -> Void
    var tapped: () -> Void = {}
    @ViewState private var down = false

    func body(content: Content) -> some View {
        content
            .background(alignment: .leading) {
                GeometryReader { g in color.frame(width: down ? g.size.width : 0).animation(down ? .linear(duration: ShowLock.seconds) : .easeOut(duration: 0.12), value: down) }
            }
            .overlay {
                HoldPad(pressed: { p in down = p; ShowLock.shared.pressing(p) }, done: done, tapped: tapped)
            }
    }
}

/// The mouse part, plain AppKit: works on the first click also while another app or window is in front, and never misses the release.
private struct HoldPad: NSViewRepresentable {
    let pressed: (Bool) -> Void, done: () -> Void, tapped: () -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func sizeThatFits(_ p: ProposedViewSize, nsView: Pad, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: Pad, context: Context) { v.pressed = pressed; v.done = done; v.tapped = tapped }
    static func dismantleNSView(_ v: Pad, coordinator: ()) { v.stop() }

    final class Pad: NSView {
        var pressed: (Bool) -> Void = { _ in }, done: () -> Void = {}, tapped: () -> Void = {}
        private var full: Timer?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        func stop() { full?.invalidate(); full = nil }
        override func mouseDown(with event: NSEvent) {
            stop(); pressed(true)
            let t = Timer(timeInterval: ShowLock.seconds, repeats: false) { [weak self] _ in
                guard let self, self.full != nil else { return }
                self.stop(); self.pressed(false); self.done()
            }
            full = t
            RunLoop.main.add(t, forMode: .common)
        }
        override func mouseDragged(with event: NSEvent) {       // slid off the button: let go
            if full != nil, !bounds.insetBy(dx: -40, dy: -40).contains(convert(event.locationInWindow, from: nil)) { stop(); pressed(false) }
        }
        override func mouseUp(with event: NSEvent) {
            guard full != nil else { return }
            stop(); pressed(false); tapped()
        }
    }
}

private struct HoldQuestion: View {
    let what: String, detail: String
    let done: () -> Void
    private let red = Color(red: 0.71, green: 0.20, blue: 0.18)
    var body: some View {
        VStack(spacing: 10) {
            Text(L("잠겨 있습니다. 2초 동안 누르세요.")).font(.system(size: 13)).foregroundColor(Color(white: 0.85))
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundColor(Color(white: 0.7)).multilineTextAlignment(.center).frame(width: 300).fixedSize(horizontal: false, vertical: true) }
            Label(what, systemImage: "lock.fill")
                .font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                .padding(.horizontal, 18).frame(minWidth: 280).frame(height: 42)
                .modifier(HoldFill(color: red, done: done))
                .background(red.opacity(0.35)).clipShape(Capsule(style: .circular))
                .overlay(Capsule(style: .circular).strokeBorder(red, lineWidth: 1))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { done() }
        }
        .fixedSize().padding(16).background(Color(white: 0.13))
    }
}

/// Over a button that would stop something: held on the button itself. A short click opens the window that says what to do.
struct LockCover: ViewModifier {
    let active: Bool
    let what: String
    let go: () -> Void
    @ObservedObject private var lock = ShowLock.shared
    func body(content: Content) -> some View {
        content.overlay {
            if lock.on && active {
                Color.clear
                    .modifier(HoldFill(color: Color.white.opacity(0.35), done: { lock.close(); AppLog.info("Show lock: held for \"\(what)\""); go() }, tapped: { lock.ask(what, go) }))
                    .overlay(alignment: .leading) { Image(systemName: "lock.fill").font(.system(size: 7, weight: .bold)).foregroundColor(.white).padding(.leading, 4).allowsHitTesting(false) }
                    .help(L("잠겨 있습니다. 2초 동안 누르세요."))
            }
        }
    }
}

struct ShowLockChip: View {
    @ObservedObject private var lock = ShowLock.shared
    var height: CGFloat = 20
    var short = false
    var body: some View {
        if lock.on {
            label("lock.fill", L("잠김")).foregroundColor(Color(white: 0.08))
                .modifier(HoldFill(color: Color.orange.opacity(0.75), done: { lock.set(false) }, tapped: { lock.ask(L("잠금 풀기")) { lock.set(false) } }))
                .background(Color(white: 0.92)).clipShape(Capsule(style: .circular))
                .help(L("방송 잠금 켜짐: 녹화·송출 멈추기, 입력 지우기, 설정, 프로젝트 열기, 종료는 2초 눌러야 됩니다. 2초 누르면 풀립니다."))
                .accessibilityAddTraits(.isButton).accessibilityAction { lock.set(false) }
        } else {
            Button { lock.set(true) } label: {
                label("lock.open", L("잠금")).foregroundColor(Theme.buttonText)
                    .background(Capsule(style: .circular).fill(Color.white.opacity(0.07))).overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 1)).contentShape(Capsule(style: .circular))
            }
            .buttonStyle(.plain)
            .help(L("방송 잠금: 켜면 녹화·송출 멈추기, 입력 지우기, 설정, 프로젝트 열기, 종료는 2초 눌러야 됩니다. 컷, 자막, 소리는 그대로입니다."))
        }
    }
    private func label(_ icon: String, _ t: String) -> some View {
        HStack(spacing: 5) { Image(systemName: icon); if !short { Text(t) } }
            .font(.system(size: height > 24 ? 12 : 11, weight: .semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, height > 24 ? 12 : 9).frame(height: height)
    }
}

// MARK: - Status light

/// One light for the whole show, with one plain line: what happened and what to do. Fed once a second; the window hears of it
/// only when something it shows changes.
final class StatusLight: ObservableObject {
    static let shared = StatusLight()
    typealias Row = StatusRules.Row
    /// What the light itself says. The list has its own object: its figures change every second, the light must not redraw for that.
    struct Head: Equatable { var level = StatusRules.Level.ok, title = "", todo = "" }
    @Published private(set) var head = Head()
    final class List: ObservableObject { @Published fileprivate(set) var rows: [Row] = [] }
    let list = List()
    private var fake: [Row]?, fakeUntil = Date.distantPast
    private var lostAt: [UUID: Date] = [:]          // streams that are down, or were until less than 10 s ago
    private var liveAt: [UUID: Date] = [:]          // since when a stream that was down is back
    private var ticksSeen = 0, dropTimes: [Date] = []   // Program pictures the renderer left out: when that was seen

    private func say(_ r: [Row]) {
        if r != list.rows { list.rows = r }
        var h = Head(title: L("모두 정상"), todo: L("조치 필요 없음"))
        if let w = StatusRules.worst(r) { h = Head(level: w.row.level, title: w.row.title + (w.more > 0 ? Lf(" 외 %@개", "\(w.more)") : ""), todo: w.row.todo) }
        guard h != head else { return }
        if h.level != head.level || h.title != head.title { AppLog.info("Status light: \(h.level) \(h.title)") }
        head = h
    }

    func update(_ e: SwitcherEngine) {
        if fake != nil, Date() > fakeUntil { fake = nil }       // a forgotten test picture never hides the real thing
        let real = look(e)
        say(fake ?? real)
    }

    private func look(_ e: SwitcherEngine) -> [Row] {
        var r: [Row] = []
        let streams = (e.outputs + e.remoteOutputs).filter { $0.config.kind == .stream && $0.running && !$0.config.returnFeed }
        lostAt = lostAt.filter { id, _ in streams.contains { $0.id == id } }
        liveAt = liveAt.filter { id, _ in lostAt[id] != nil }
        for i in RecordingStop.shared.items {
            let why = RecordingStop.name(i.why).map { $0.prefix(1).uppercased() + $0.dropFirst() + " · " } ?? ""
            let retry = i.tries > 0 && !i.gaveUp
            r.append(Row(id: i.id, name: i.kind == .recording ? L("파일 녹화") : i.title, level: .act, text: L("녹화 멈춤") + (i.why == .unknown ? "" : " · " + (RecordingStop.name(i.why) ?? "")),
                         title: i.kind == .replay ? L("리플레이 녹화 멈춤") : L("녹화 멈춤"), todo: why + (retry ? L("재시작 중") : L("눌러서 확인"))))
        }
        for o in streams {
            let n = o.config.name
            var row = Row(id: "s\(o.id)", name: n, text: L("정상") + (o.lastKbps > 0 ? String(format: " · %.1f Mbps", o.lastKbps / 1000) : ""))
            if o.health == .live {
                // back for a second and gone again, over and over, is one long trouble: only 10 s without a break end it
                if lostAt[o.id] != nil {
                    let since = liveAt[o.id] ?? Date(); liveAt[o.id] = since
                    if Date().timeIntervalSince(since) > 10 { lostAt[o.id] = nil; liveAt[o.id] = nil }
                }
                if o.lineSlow { row.level = .watch; row.text = L("인터넷 느림"); row.title = Lf("%@ 네트워크 느림", n); row.todo = L("네트워크를 확인하세요") }
            } else {
                // it goes on trying by itself; after half a minute that alone does not help any more
                let since = lostAt[o.id] ?? Date(); lostAt[o.id] = since; liveAt[o.id] = nil
                let long = Date().timeIntervalSince(since) > 30
                if o.wasConnected, o.config.proto == .srt, o.config.srtMode == "listener" {      // it waits to be called: nothing to repair here
                    row.level = .watch; row.text = L("수신 측 연결 대기 중"); row.title = Lf("%@ 수신 측 없음", n); row.todo = L("수신 측이 연결되면 다시 송출됩니다")
                } else if o.wasConnected {
                    row.level = long ? .act : .watch; row.text = L("끊김, 재연결 중")
                    row.title = Lf("%@ 끊김", n); row.todo = long ? L("인터넷을 확인하세요") : L("자동으로 재연결 중")
                } else if o.health == .failing {
                    row.level = .act; row.text = L("연결 안 됨"); row.title = Lf("%@ 연결 안 됨", n); row.todo = L("주소와 키를 확인하세요")
                } else {
                    row.level = .watch; row.text = L("연결 중"); row.title = Lf("%@ 연결 중", n); row.todo = long ? L("주소와 수신 측을 확인하세요") : L("잠시 기다리세요")
                }
            }
            r.append(row)
        }
        for o in e.outputs where (o.config.kind == .ndi || o.config.kind == .decklink) && o.running && o.health == .failing {
            r.append(Row(id: "x\(o.id)", name: o.config.name, level: .act, text: L("송출 안 됨"), title: Lf("%@ 출력 안 됨", o.config.name), todo: L("출력을 껐다 켜세요")))
        }
        let told = RecordingStop.shared.items.contains { $0.kind != .replay }
        if !told, e.outputs.contains(where: { $0.config.kind == .record && $0.running && $0.fault != nil }) || !e.isoFaults.isEmpty {       // also after "Close" on the notice
            r.append(Row(id: "rec", name: L("파일 녹화"), level: .act, text: L("녹화 멈춤"), title: L("녹화 멈춤"), todo: L("녹화를 껐다 켜세요")))
        } else if !told, e.outputs.contains(where: { $0.config.kind == .record && $0.running }) || e.multiCorderOn {
            let left = e.recordingSafety.lowestRemainingSeconds.flatMap { $0 < 100 * 3600 ? " · " + RecordingSafety.remainingText($0) : nil } ?? ""
            let low = e.recordingSafety.diskWarning, rows = e.recordRows, resting = rows.filter { $0.pausedSince != nil }.count
            if resting > 0 {        // 3.0.7: the operator's own doing, no fault: orange until it goes on
                let all = resting == rows.count
                r.append(Row(id: "pause", name: L("녹화 일시정지됨"), level: .watch, text: all && rows.count > 1 ? Lf("%@개 모두 일시정지", "\(resting)") : rows.count > 1 ? Lf("%@개 일시정지", "\(resting)") : L("일시정지됨"),
                             title: all ? L("녹화 일시정지됨") : Lf("녹화 %@개 일시정지", "\(resting)"), todo: L("REC를 눌러 녹화를 재개하세요")))
            }
            if low || resting == 0 || resting < rows.count { r.append(Row(id: "rec", name: L("파일 녹화"), level: low ? .watch : .ok, text: (low ? L("디스크가 곧 찹니다") : L("정상")) + left, title: L("녹화 디스크가 곧 찹니다"), todo: L("공간을 비우세요"))) }
        }
        // it records, but on one disk only
        for o in e.outputs where o.config.kind == .record && o.running && o.fault == nil && (o.mainDiskFailed || o.backupState == 2) {
            let main = o.mainDiskFailed
            r.append(Row(id: "b\(o.id)", name: L("백업 녹화"), level: .watch, text: main ? L("백업 디스크로만 녹화 중") : L("백업 녹화 안 됨"),
                         title: main ? L("백업 디스크로만 녹화 중") : L("백업 녹화 안 됨"), todo: main ? L("주 디스크를 확인하세요") : L("백업 디스크를 확인하세요")))
        }
        if ReplayEngine.shared.fault != nil, !RecordingStop.shared.items.contains(where: { $0.kind == .replay }) {      // the same for Replay
            r.append(Row(id: "replay", name: L("리플레이"), level: .act, text: L("녹화 멈춤"), title: L("리플레이 녹화 멈춤"), todo: L("녹화를 껐다 켜세요")))
        }
        let sending = e.outputs.contains { $0.running } || e.multiCorderOn
        r.append(Row(id: "sound", name: L("소리"), level: sending && e.lowVolumeAlert ? .watch : .ok, text: sending && e.lowVolumeAlert ? L("5초 넘게 소리 없음") : L("정상"),
                     title: L("소리 없음"), todo: L("오디오 믹서를 확인하세요")))
        let lost = e.lostInputs.count
        r.append(Row(id: "in", name: L("입력"), level: lost > 0 ? .watch : .ok, text: lost > 0 ? Lf("신호 끊김 %@개", "\(lost)") : L("정상"),
                     title: Lf("입력 신호 끊김 %@개", "\(lost)"), todo: L("카메라와 케이블을 확인하세요")))
        // Program itself: one short stall is worth a look, one after another means act (the count starts again with the render thread)
        if e.droppedTicks > ticksSeen { dropTimes.append(Date()) }
        ticksSeen = e.droppedTicks
        dropTimes.removeAll { Date().timeIntervalSince($0) > 10 }
        let hitch = dropTimes.last.map { Date().timeIntervalSince($0) < 5 } ?? false
        let losing = hitch && dropTimes.count >= 3, mem = SystemLoad.shared.pressure >= 2
        // A recording, stream, Replay or Delay that loses pictures while Program is fine: said by name, and not twice for what stopped above
        let notice = FrameLossNotice.shared
        if notice.look == .losing {
            var stopped = Set(e.outputs.filter { $0.config.kind == .record && $0.fault != nil }.map { EncoderLoss.Kind.recording.rawValue + "|" + $0.config.name })
            if ReplayEngine.shared.fault != nil { stopped.formUnion(notice.detail.rows.map(\.id).filter { $0.hasPrefix(EncoderLoss.Kind.replay.rawValue + "|") || $0.hasPrefix(EncoderLoss.Kind.replayDisk.rawValue + "|") }) }
            if let l = notice.detail.rows.first(where: { $0.losing && !stopped.contains($0.id) }) {
                r.append(Row(id: "loss", name: l.title, level: .act, text: L("프레임 드롭 발생"), title: Lf("%@: 프레임 드롭 발생", l.title),
                             todo: notice.detail.disk ? L("디스크를 확인하세요") : L("출력이나 입력을 줄이세요")))
            }
        }
        r.append(Row(id: "mac", name: L("맥"), level: losing ? .act : hitch || mem ? .watch : .ok,
                     text: losing ? L("프레임 드롭 발생") : hitch ? L("프레임 드롭 잠깐 발생") : mem ? L("메모리 부족") : L("정상"),
                     title: losing ? L("프레임 드롭 발생") : hitch ? L("프레임 드롭 잠깐 발생") : L("맥 메모리 부족"),
                     todo: losing ? L("출력이나 입력을 줄이세요") : hitch ? L("계속되면 출력이나 입력을 줄이세요") : L("다른 앱을 닫으세요")))
        return StatusRules.sorted(r)
    }

    /// QC pictures only; ends by itself after a minute.
    func preview(_ what: String) {
        fakeUntil = Date().addingTimeInterval(60)
        let ok = [Row(id: "a", name: "YouTube", text: L("정상") + " · 6.0 Mbps"), Row(id: "b", name: L("파일 녹화"), text: L("정상")), Row(id: "c", name: L("소리"), text: L("정상"))]
        switch what {
        case "watch": fake = StatusRules.sorted(ok + [Row(id: "t", name: "Twitch", level: .watch, text: L("끊김, 재연결 중"), title: Lf("%@ 끊김", "Twitch"), todo: L("자동으로 재연결 중"))])
        case "act":
            let why = RecordingStop.name(.space) ?? ""
            fake = StatusRules.sorted(ok.filter { $0.id != "b" } + [Row(id: "r", name: L("파일 녹화"), level: .act, text: L("녹화 멈춤") + " · " + why, title: L("녹화 멈춤"),
                                                                       todo: why.prefix(1).uppercased() + why.dropFirst() + " · " + L("눌러서 확인"))])
        case "ok": fake = ok
        default: fake = nil
        }
        say(fake ?? [])
    }
}

struct StatusLightChip: View {
    @ObservedObject private var light = StatusLight.shared
    @Environment(SwitcherEngine.self) var engine
    var height: CGFloat = 20
    @ViewState private var open = false

    static func color(_ l: StatusRules.Level) -> Color {
        l == .act ? Color(red: 1, green: 0.32, blue: 0.28) : l == .watch ? Color(red: 1, green: 0.62, blue: 0.16) : Color(red: 0.27, green: 0.77, blue: 0.36)
    }
    var body: some View {
        ViewThatFits(in: .horizontal) { chip(true, true); chip(true, false); chip(false, false) }
            .popover(isPresented: $open, arrowEdge: height > 24 ? .top : .bottom) { StatusLightList { open = false }.environment(engine) }
    }
    private func chip(_ title: Bool, _ todo: Bool) -> some View {
        let l = light.head.level, c = Self.color(l)
        return Button { open.toggle() } label: {
            HStack(spacing: 6) {
                StatusDot(level: l)
                if title { Text(light.head.title).fontWeight(.semibold).foregroundColor(.white) }
                if todo { Text(light.head.todo).foregroundColor(Color(white: 0.8)) }
            }
            .font(.system(size: height > 24 ? 12 : 11)).lineLimit(1).fixedSize()
            .padding(.horizontal, title ? (height > 24 ? 12 : 9) : 6).frame(height: height)
            .background(Capsule(style: .circular).fill(l == .ok ? Color.white.opacity(0.06) : c.opacity(0.22)))
            .overlay(Capsule(style: .circular).strokeBorder(c.opacity(l == .ok ? 0.45 : 1), lineWidth: 1)).contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .help(light.head.title + ": " + light.head.todo)
        .accessibilityLabel(light.head.title + ", " + light.head.todo)
    }
}

/// Never by its color alone: act now is a square.
struct StatusDot: View {
    let level: StatusRules.Level
    var body: some View {
        RoundedRectangle(cornerRadius: level == .act ? 1.5 : 4.5).fill(StatusLightChip.color(level)).frame(width: 9, height: 9)
    }
}

struct StatusLightList: View {
    let close: () -> Void
    @ObservedObject private var light = StatusLight.shared.list
    @Environment(SwitcherEngine.self) var engine
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(light.rows) { r in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    StatusDot(level: r.level)
                    Text(r.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).frame(width: 100, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text)
                        if r.level != .ok { Text(r.todo).foregroundColor(.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                if r.id != light.rows.last?.id { Divider() }
            }
            if RecordingStop.shared.items.contains(where: { $0.kind != .replay }) {
                HStack { Spacer(); Button(L("다른 폴더에 녹화")) { close(); RecordingStop.shared.chooseFolder(engine) }.buttonStyle(.borderedProminent).tint(.blue) }.padding(.top, 8)
            }
        }
        .font(.system(size: 13)).padding(14).frame(width: 340, alignment: .leading)
    }
}

// MARK: - Where they are

enum ShowSafetyPlace {
    static let topKey = "showSafetyTop"         // on by default
    static let barKey = "showSafetyBar"         // off by default
}

/// Both together. `height` 20 = top bar, 30 = bottom bar.
struct ShowSafetyChips: View {
    var height: CGFloat = 20
    var body: some View {
        HStack(spacing: 6) {
            StatusLightChip(height: height)
            ViewThatFits(in: .horizontal) { ShowLockChip(height: height); ShowLockChip(height: height, short: true) }
        }
    }
}
struct ShowSafetyTop: View {
    @AppStorage(ShowSafetyPlace.topKey) private var on = true
    var body: some View { if on { ShowSafetyChips() } }
}
struct ShowSafetyBar: View {
    @AppStorage(ShowSafetyPlace.barKey) private var on = false
    var body: some View { if on { ShowSafetyChips(height: 30) } }
}

/// ⋯ Tools: the lock itself and where the two are shown.
struct ShowSafetyMenu: View {
    @ObservedObject private var lock = ShowLock.shared
    @AppStorage(ShowSafetyPlace.topKey) private var top = true
    @AppStorage(ShowSafetyPlace.barKey) private var bar = false
    var body: some View {
        Button(lock.on ? L("방송 잠금 풀기…") : L("방송 잠금 켜기")) { if lock.on { lock.ask(L("잠금 풀기")) { lock.set(false) } } else { lock.set(true) } }
        Toggle(L("상태등·잠금을 맨 위 줄에 표시"), isOn: $top)
        Toggle(L("상태등·잠금을 아래 바에 표시"), isOn: $bar)
    }
}

/// The gear in the top bar and "Settings…" in the menu: held while the show is locked.
struct LockedSettingsButton<Label: View>: View {
    @Environment(\.openSettings) private var openSettings
    @ViewBuilder let label: () -> Label
    var body: some View { Button { ShowLock.run(L("설정 열기")) { openSettings() } } label: { label() } }
}
