import AppKit
import SwiftUI

/// Windows of the sub Mac that belong to the main Mac's mixer: a plugin's settings, the plugin manager, the floating audio matrix.
/// They never show this Mac's own: with "this Mac" chosen they are dimmed and say so, and this Mac has its own windows for that.
@MainActor enum MainMacWindows {
    private static var windows: [String: NSWindow] = [:]
    private static var ends: [String: () -> Void] = [:]
    private static var titles: [String: () -> String] = [:]
    private static var heights: [String: CGFloat] = [:]

    static func plugin(_ id: UUID) {
        let key = "mainmac-plugin-" + id.uuidString
        if front(key) { return }
        let m = MainMacPlugin(id)
        m.seen = { windows[key]?.occlusionState.contains(.visible) == true }
        m.renamed = { retitle(key) }
        open(key, size: NSSize(width: 580, height: 360), title: { m.title }, end: { m.stop() }) { MainMacPluginView(model: m, key: key) }
        m.start()
    }
    static func manager() {
        let key = "mainmac-plugins", mirror = MixerMirror.shared
        if front(key) { return }
        mirror.managing = true
        mirror.loadLibrary()
        open(key, size: NSSize(width: 620, height: 560), title: { L("플러그인 관리") }, end: { mirror.managing = false }) { MainMacPluginList() }
    }
    static func matrix() {
        let key = "mainmac-matrix"
        if front(key) { return }
        open(key, size: NSSize(width: 960, height: 560), title: { L("오디오 매트릭스") }, end: {}) { MainMacMatrix(key: key) }
    }
    /// Another main Mac, or none.
    static func closeAll() { for w in Array(windows.values) { w.close() } }

    /// SnapshotView, on a connected sub Mac: "mainmac-plugin" (the first plugin), "mainmac-plugins", "mainmac-matrix".
    static func picture(_ name: String) -> (AnyView, NSSize)? {
        let m = MixerMirror.shared
        switch name {
        case "mainmac-plugin":
            guard let id = (m.inputs.flatMap(\.audioFX.au) + m.busSettings.flatMap(\.fx.au)).first?.id else { return nil }
            let p = MainMacPlugin(id)
            p.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { p.stop() }
            return (AnyView(MainMacPluginView(model: p, key: name)), NSSize(width: 580, height: 360))
        case "mainmac-plugins":
            m.managing = true; m.loadLibrary()
            return (AnyView(MainMacPluginList()), NSSize(width: 620, height: 560))
        case "mainmac-matrix": return (AnyView(MainMacMatrix(key: name)), NSSize(width: 960, height: 560))
        default: return nil
        }
    }

    static func retitle(_ key: String? = nil) {
        for (k, w) in windows where key == nil || k == key { if let t = titles[k]?(), w.title != t { w.title = t } }
    }

    /// As tall as the content, on the screen; a height the operator chose stays.
    static func fit(_ key: String, _ height: CGFloat) {
        guard let w = windows[key], height > 0 else { return }
        let now = w.contentLayoutRect.height
        if let was = heights[key], abs(now - was) > 2 { return }
        let screen = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let chrome = max(0, w.frame.height - now), h = min(max(220, height.rounded(.up)), screen.height - chrome)
        heights[key] = h
        guard abs(h - now) > 0.5 else { return }
        var f = w.frame
        f.origin.y = max(screen.minY, f.maxY - h - chrome)
        f.size.height = h + chrome
        w.setFrame(f, display: true)
    }

    private static func front(_ key: String) -> Bool {
        guard let w = windows[key] else { return false }
        w.makeKeyAndOrderFront(nil)
        return true
    }

    private static func open<V: View>(_ key: String, size: NSSize, title: @escaping () -> String, end: @escaping () -> Void, @ViewBuilder _ view: @escaping () -> V) {
        guard let engine = ProjectIO.engineRef else { return }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.identifier = NSUserInterfaceItemIdentifier(key)
        w.appearance = NSAppearance(named: .darkAqua)
        w.title = title()
        w.contentView = NSHostingView(rootView: MainMacRoot(content: view).environment(engine))
        w.setContentSize(size)
        let from = (NSApp.keyWindow ?? FullscreenOutput.switcherWindow)?.frame
        if let f = from, let s = (NSApp.keyWindow ?? FullscreenOutput.switcherWindow)?.screen?.visibleFrame {
            let step = CGFloat(windows.count % 6) * 24
            w.setFrameOrigin(NSPoint(x: max(s.minX, min(s.maxX - w.frame.width, f.midX - size.width / 2 + step)),
                                     y: max(s.minY, min(s.maxY - w.frame.height, f.midY - size.height / 2 - step))))
        } else { w.center() }
        windows[key] = w; ends[key] = end; titles[key] = title
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak w] _ in
            if let token { NotificationCenter.default.removeObserver(token) }
            MainActor.assumeIsolated {
                ends.removeValue(forKey: key)?()
                windows[key] = nil; titles[key] = nil; heights[key] = nil
                w?.contentView = nil
            }
        }
        w.makeKeyAndOrderFront(nil)
    }
}

/// Built again after a change of language or look, as every window.
private struct MainMacRoot<V: View>: View {
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue
    @AppStorage(AppSkin.defaultsKey) private var skin = AppSkin.current.rawValue
    let content: () -> V
    var body: some View {
        content().id(language + skin).preferredColorScheme(.dark)
            .onChange(of: language) { _, _ in MainMacWindows.retitle() }
    }
}

/// The same bar as the mixer, what is wrong, and the content: dimmed and locked while the main Mac can't be operated.
private struct MainMacFrame<V: View>: View {
    @ObservedObject private var link = MacLink.shared
    private let mirror = MixerMirror.shared
    let title: String
    /// What is wrong besides the connection.
    var why: String? = nil
    /// Opens this Mac's own window of the same kind.
    var own: (title: String, open: () -> Void)? = nil
    @ViewBuilder let content: () -> V

    var body: some View {
        let remote = link.isRemote(.mixer), on = remote && link.trouble(.mixer) == nil && mirror.up && why == nil
        VStack(spacing: 0) {
            MacLinkBar(tool: .mixer, title: title)
            if !remote {
                HStack(spacing: 10) {
                    Text(L("이 창은 메인 맥의 것입니다. 위에서 메인 맥을 고르면 다시 조작할 수 있습니다.")).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let own { Button(own.title, action: own.open).fixedSize() }
                }
                .font(.system(size: 11)).foregroundColor(.orange).padding(.horizontal, 12).padding(.vertical, 7)
            } else if let why, link.trouble(.mixer) == nil { note(why) }
            content().disabled(!on).opacity(on ? 1 : 0.45)
            if remote, let p = mirror.problem, p != why { note(p) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.window)
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
    }
}

// MARK: Plugin settings

/// One plugin of the main Mac while its window is open here. Asks 5×/s for values and sends at most 20 changes a second, each only when
/// the one before was answered, so nothing piles up on a slow connection or a slow plugin.
@MainActor final class MainMacPlugin: ObservableObject {
    let id: UUID
    private(set) var desk = AUParamDesk()
    private(set) var rows: [AUParam] = []
    @Published private(set) var why: String?
    @Published private(set) var listed = false
    @Published private(set) var bypass = false
    @Published private(set) var title = L("플러그인 설정")
    @Published private(set) var problem: String?
    @Published var search = "" { didSet { rows = desk.found(search) } }
    var seen: () -> Bool = { true }
    var renamed: () -> Void = {}
    /// The rows on screen: their values are asked for first.
    var sight: Set<UInt64> = []

    private var timer: Timer?
    private var beat = 0, era = 0, retryAt = 0.0, problemNo = 0
    private var listing = false, reading = false, setting = false, usable = false

    init(_ id: UUID) { self.id = id }

    func start() {
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)       // also while a slider is dragged
        timer = t
        tick()
    }
    func stop() {
        timer?.invalidate(); timer = nil
        if usable {
            setting = false; send()                 // the last value of a slider let go just now, also while one is on its way
            MacLink.shared.send(.mixer, "au.close", AUParamAsk(slot: id))
        }
        era += 1
    }

    /// `why` only for what is wrong with the plugin; the connection is said by the bar.
    private func look() {
        let m = MixerMirror.shared, link = MacLink.shared
        var w: String?
        let up = m.up && m.ready && link.isRemote(.mixer) && link.trouble(.mixer) == nil
        if up {
            if let p = m.plugin(id) {
                let t = "\(p.slot.name) — \(p.strip)"
                if t != title { title = t; renamed() }
                if bypass != p.slot.bypass { bypass = p.slot.bypass }
                if m.lib == nil { w = L("플러그인 창은 메인 맥에서 엽니다") }
                else if !m.auOn { w = L("메인 맥에서 Audio Unit이 꺼져 있습니다") }
                else { w = m.auInfo[id.uuidString]?.err }
            } else { w = L("메인 맥에 이 플러그인이 더 이상 없습니다") }
        }
        if why != w { why = w }
        let now = up && w == nil
        if usable && !now {                         // nothing is queued; old answers don't count any more; the list is asked for again
            era += 1
            listing = false; reading = false; setting = false; listed = false; retryAt = 0
            desk.dropped()
            objectWillChange.send()
        }
        usable = now
    }

    private func tick() {
        look()
        guard usable else { return }
        beat &+= 1
        if !listed { list(); return }
        send()
        if beat % 4 == 0, seen() { read() }
    }

    private func ask(_ name: String, _ body: AUParamAsk, _ done: @escaping (Data?, String?) -> Void) {
        let e = era
        MacLink.shared.ask(.mixer, name, body) { [weak self] d, err in if let self, self.era == e { done(d, err) } }
    }
    private func list() {
        guard !listing, CACurrentMediaTime() >= retryAt else { return }
        listing = true
        ask("au.list", AUParamAsk(slot: id)) { [self] d, err in
            listing = false
            guard let d, let l = try? JSONDecoder().decode(AUParamList.self, from: d) else {
                retryAt = CACurrentMediaTime() + 2
                return say(err ?? L("메인 맥의 플러그인 값을 읽을 수 없습니다"))
            }
            desk.set(l)
            rows = desk.found(search)
            problem = nil
            listed = true
        }
    }
    private func read() {
        guard !reading, !desk.isEmpty else { return }
        reading = true
        let (no, a) = desk.nextRead(sight.sorted())
        ask("au.read", AUParamAsk(slot: id, run: desk.run, a: a)) { [self] d, err in
            reading = false
            guard let d, let r = try? JSONDecoder().decode(AUParamRead.self, from: d) else { if let err { say(err) }; return }
            let was = desk.shown
            if !desk.took(r, no) { listed = false } else if desk.shown != was { objectWillChange.send() }
        }
    }
    private func send() {
        guard listed, !setting, desk.busy else { return }
        setting = true
        ask("au.set", AUParamAsk(slot: id, run: desk.run, v: desk.due())) { [self] _, err in
            setting = false
            if let err { say(err) }                 // the next read shows the main Mac's value again
        }
    }

    func edit(_ p: AUParam, _ v: Double) { guard usable, listed else { return }; desk.edit(p.a, v); objectWillChange.send() }
    func grab(_ p: AUParam, _ on: Bool) { desk.grabbed = on ? p.a : nil }
    func setBypass(_ on: Bool) { if usable { MixerMirror.shared.bypass(id, on) } }

    private func say(_ t: String) {
        if problem != t { problem = t }
        problemNo += 1
        let no = problemNo
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.problemNo == no { self?.problem = nil } }
    }
}

private struct MainMacPluginView: View {
    @ObservedObject var model: MainMacPlugin
    let key: String

    var body: some View {
        MainMacFrame(title: L("플러그인 설정"), why: model.why) {
            VStack(spacing: 0) {
                if !model.listed && model.desk.isEmpty {
                    Spacer()
                    if model.why == nil { Text(L("메인 맥의 플러그인을 불러오는 중…")).foregroundColor(.secondary).padding(12) }
                    Spacer()
                } else if model.desk.isEmpty {
                    Spacer()
                    Text(L("이 플러그인에는 조절할 값이 없습니다")).foregroundColor(.secondary).multilineTextAlignment(.center).padding(12)
                    Spacer()
                } else {
                    if model.desk.params.count > 12 { searchField }
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(model.rows) { p in
                                MainMacParamRow(p: p, title: model.desk.title(p), value: model.desk.shown[p.a], model: model)
                                    .onAppear { model.sight.insert(p.a) }
                                    .onDisappear { model.sight.remove(p.a) }
                                Divider()
                            }
                            if model.rows.isEmpty { Text(L("찾는 값이 없습니다")).foregroundColor(.secondary).padding(14) }
                        }
                    }
                }
                Divider()
                footer
            }
        }
        .frame(minWidth: 500, minHeight: 220)
        .onChange(of: model.listed, initial: true) { _, on in
            if on { MainMacWindows.fit(key, min(680, 110 + CGFloat(model.desk.params.count) * 35 + (model.desk.params.count > 12 ? 44 : 0))) }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            TextField(L("검색"), text: $model.search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            Spacer()
            Text("\(model.rows.count) / \(model.desk.params.count)").font(.caption).foregroundColor(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let p = model.problem { Text(p).foregroundColor(.orange) }
                if model.desk.left > 0 { Text(Lf("값이 너무 많아 %@개는 표시하지 않습니다. 메인 맥의 플러그인 창에서 조절하세요.", "\(model.desk.left)")).foregroundColor(.orange) }
                Text(L("플러그인 회사의 고유한 그림 대신 값 목록으로 나옵니다.")).foregroundColor(.secondary)
            }
            .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle(L("바이패스"), isOn: Binding(get: { model.bypass }, set: { model.setBypass($0) })).toggleStyle(.button).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

private struct MainMacParamRow: View {
    let p: AUParam
    let title: String
    let value: AUVal?
    let model: MainMacPlugin

    var body: some View {
        HStack(spacing: 12) {
            Text(title).lineLimit(2).frame(width: 170, alignment: .leading).help(title)
            Group {
                if p.isSwitch {
                    Toggle("", isOn: Binding(get: { (value?.v ?? 0) > Double(p.lo) }, set: { model.edit(p, Double($0 ? p.hi : p.lo)) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini).frame(maxWidth: .infinity, alignment: .leading)
                } else if p.o != nil {
                    Picker("", selection: Binding(get: { value.map { AUParamText.step($0.v, p) } ?? -1 },
                                                  set: { model.edit(p, Double(p.lo) + Double($0)) })) {
                        ForEach(Array(AUParamText.options(p).enumerated()), id: \.offset) { k, o in Text(o.name).tag(k) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Slider(value: Binding(get: { AUParamText.position(value?.v ?? Double(p.lo), p) }, set: { model.edit(p, AUParamText.value($0, p)) }),
                           in: 0...1, onEditingChanged: { model.grab(p, $0) })
                    Text(AUParamText.text(value, p)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: 96, alignment: .trailing)
                        .help(AUParamText.text(value, p))
                }
            }
            .disabled(p.fixed || value == nil)
        }
        .font(.system(size: 12))
        .opacity(p.fixed ? 0.55 : 1)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(minHeight: 34)
    }
}

// MARK: Plugin manager

/// AUPluginManagerView for the main Mac: which plugins its strips' menus offer, and the load of those in use.
private struct MainMacPluginList: View {
    private let mirror = MixerMirror.shared
    @ViewState private var search = ""

    private var filtered: [MixerLibraryItem] {
        search.isEmpty ? mirror.library : mirror.library.filter { $0.n.localizedCaseInsensitiveContains(search) || $0.m.localizedCaseInsensitiveContains(search) }
    }
    private struct Used: Identifiable { let id: UUID; let name: String; let strip: String; let info: MixerState.AUInfo }
    private var inUse: [Used] {
        let strips = mirror.inputs.map { ($0.name, $0.audioFX.au) } + mirror.busSettings.enumerated().map { (MixerMirror.busName($1, $0), $1.fx.au) }
        return strips.flatMap { name, au in au.compactMap { s in
            mirror.auInfo[s.id.uuidString].flatMap { $0.err == nil ? Used(id: s.id, name: s.name, strip: name, info: $0) : nil }
        } }
    }

    var body: some View {
        MainMacFrame(title: L("메인 맥의 플러그인"), why: mirror.ready && !mirror.auOn ? L("메인 맥에서 Audio Unit이 꺼져 있습니다") : nil,
                     own: (L("이 맥의 플러그인 관리 열기"), { AUPluginManagerWindow.show() })) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField(L("검색"), text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    Spacer()
                    Text(Lf("%@개 설치됨 · %@개 메뉴에 표시", "\(mirror.library.count)", "\(mirror.library.filter(\.on).count)")).font(.caption).foregroundColor(.secondary)
                    Button(L("다시 검색")) { mirror.rescanLibrary() }
                }
                List {
                    ForEach(filtered) { item in
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(get: { item.on }, set: { mirror.offer(item.id, $0) })).labelsHidden().toggleStyle(.checkbox)
                            Text(item.n).lineLimit(1)
                            Text(item.m).foregroundColor(.secondary).lineLimit(1)
                            Spacer()
                            Text((item.v3 ? "AUv3 " : "AU ") + item.ver).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                .frame(minHeight: 200)
                let used = inUse
                if !used.isEmpty {
                    Text(L("사용 중")).font(.headline)
                    ScrollView(.vertical) {
                        VStack(spacing: 6) {
                            ForEach(used) { u in
                                HStack {
                                    Text("\(u.name) — \(u.strip)").lineLimit(1)
                                    Spacer()
                                    Text("CPU \(u.info.load)%").monospacedDigit().foregroundColor(u.info.load > 25 ? .orange : .secondary)
                                    Text(String(format: L("지연 %.1f ms"), Double(u.info.late))).monospacedDigit().foregroundColor(.secondary)
                                    Button(L("창")) { MainMacWindows.plugin(u.id) }
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .frame(height: min(124, CGFloat(used.count) * 31))
                }
                Text(L("CPU = 실시간 대비 처리 시간 (100% = 한 프레임 전체). 체크를 끄면 채널의 FX 메뉴에 나오지 않습니다. 플러그인의 지연은 보정하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .frame(minWidth: 560, minHeight: 460)
    }
}

// MARK: Audio matrix

private struct MainMacHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MainMacMatrix: View {
    private let mirror = MixerMirror.shared
    let key: String
    var body: some View {
        MainMacFrame(title: L("오디오 매트릭스"), own: (L("이 맥의 오디오 매트릭스 열기"), { ContentView.apiOpenWindow?("audiomatrix") })) {
            if mirror.ready {
                ScrollView(.vertical) {
                    BusManagerSheet(floating: true, main: true)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { g in Color.clear.preference(key: MainMacHeight.self, value: g.size.height) })
                }
                .onPreferenceChange(MainMacHeight.self) { h in DispatchQueue.main.async { MainMacWindows.fit(key, h + 34) } }
            } else {
                Spacer()
                Text(L("메인 맥의 믹서를 불러오는 중…")).foregroundColor(.secondary)
                Spacer()
            }
        }
        .environment(\.mixerMirror, mirror)
        .frame(minWidth: 820, minHeight: 300)
    }
}
