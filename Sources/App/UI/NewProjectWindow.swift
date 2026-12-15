import SwiftUI
import AppKit

/// File › New Project (⌘N) and the very first launch, on one screen: name and format, the tools that are off
/// until turned on, and the most used settings. Starting replaces the project like ⌘N always did (same "outputs running"
/// question); Cancel changes nothing. Nothing goes on air and no output starts.
enum NewProjectWindow {
    private static var window: NSWindow?

    /// Settings › General: open this window for a new project (default on).
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: NewProjectChoices.showKey) as? Bool ?? true
    }

    /// First launch: once, only with an empty project and nothing running (never after a crash restart,
    /// which comes back with its inputs).
    static func showAtFirstLaunch(engine: SwitcherEngine) {
        let d = UserDefaults.standard
        guard enabled, !d.bool(forKey: NewProjectChoices.seenKey), engine.inputs.isEmpty,
              !engine.outputs.contains(where: { $0.running }) else { return }
        d.set(true, forKey: NewProjectChoices.seenKey)
        show(engine: engine, firstLaunch: true)
    }

    static func show(engine: SwitcherEngine, firstLaunch: Bool = false) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let start = NewProjectChoices.current(formatID: engine.format.id, layout: engine.bottomLayout,
                                              modulesOn: ModulesLayout.on, me2: engine.me2 != nil)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("새 프로젝트")
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: NewProjectView(start: start, current: engine.format, firstLaunch: firstLaunch,
                                                               onCancel: { close() },
                                                               onStart: { c in close(); create(c, engine: engine) }))
        if let main = FullscreenOutput.switcherWindow {
            let f = main.frame
            w.setFrameOrigin(NSPoint(x: f.midX - 320, y: f.midY - 280))
        } else { w.center() }
        window = w
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak w] _ in
            w?.contentView = nil
            window = nil
            if let t = token { NotificationCenter.default.removeObserver(t) }
        }
        w.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }

    private static func create(_ c: NewProjectChoices, engine: SwitcherEngine) {
        // the window may have stood open for a while: ask about running outputs now, as ⌘N does
        DispatchQueue.main.async {
            guard ProjectIO.confirmReplaceForNew(engine) else { return }
            c.apply()
            if c.remoteGuests == false { GuestCallEngine.shared.stop() }     // off ends a running call, as in Settings
            if c.hyperdeck { HyperDeckEngine.shared.start() } else { HyperDeckEngine.shared.disconnect() }
            if c.videohub { VideohubEngine.shared.start() } else { VideohubEngine.shared.disconnect() }
            if c.safetyNet { BackstageLink.start() }
            RecoveryWriter.shared.sync(engine: engine)
            ProjectIO.newProject(engine, choices: c)
        }
    }
}

struct NewProjectView: View {
    @ViewState var c: NewProjectChoices
    let current: VideoFormat
    let firstLaunch: Bool
    let onCancel: () -> Void
    let onStart: (NewProjectChoices) -> Void
    @AppStorage(NewProjectChoices.showKey) private var showWindow = true
    @FocusState private var nameFocused: Bool

    init(start: NewProjectChoices, current: VideoFormat, firstLaunch: Bool,
         onCancel: @escaping () -> Void, onStart: @escaping (NewProjectChoices) -> Void) {
        _c = ViewState(wrappedValue: start)
        self.current = current
        self.firstLaunch = firstLaunch
        self.onCancel = onCancel
        self.onStart = onStart
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("새 프로젝트")).font(.system(size: 18, weight: .bold))
            projectRow
            Text(L("바로 켤 도구를 고르세요. 나중에 언제든 설정에서 켜고 끌 수 있고, 여기서 고른 것은 방송에 나가지 않습니다."))
                .font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    section(L("아래쪽 모듈"))
                    ForEach(NewProjectChoices.toolModules, id: \.self) { k in
                        tile(k.symbol, k.title, moduleText(k), Binding(
                            get: { c.modules.contains(k) },
                            set: { if $0 { c.modules.insert(k) } else { c.modules.remove(k) } }))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    section(L("기본으로 꺼져 있는 기능"))
                    tile("wrench.and.screwdriver", L("Tools 메뉴"), L("모든 도구 창을 메뉴 하나에, ToolViewer"), $c.toolsMenu)
                    tile("rectangle.2.swap", "ME 2", L("두 번째 프로그램 (무대 화면, 클린 피드)"), $c.me2)
                    tile("person.crop.rectangle", "Remote Guests", L("브라우저 링크로 원격 게스트"), $c.remoteGuests)
                    tile("externaldrive", "HyperDeck", L("네트워크 HyperDeck 재생"), $c.hyperdeck)
                    tile("arrow.triangle.branch", "Videohub", L("Videohub 라우터 전환"), $c.videohub)
                }
            }
            section(L("자주 쓰는 설정"))
            HStack(spacing: 12) {
                tile("lifepreserver", L("충돌 안전망"), L("멈추면 다시 켜고 송출·녹화 이어가기"), $c.safetyNet)
                tile("text.alignleft", L("텔레프롬프터 송출 안 함"), L("새 텔레프롬프터는 Program에 안 나감"), $c.prompterNeverOnAir)
            }
            Spacer(minLength: 0)
            HStack {
                Toggle(L("새 프로젝트를 만들 때 이 창 보기"), isOn: $showWindow).font(.system(size: 11))
                Spacer()
                Button(L("취소")) { onCancel() }.keyboardShortcut(.cancelAction)
                Button(L("프로젝트 시작")) { onStart(c) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .onAppear { nameFocused = true }
    }

    // MARK: name and format

    private var formats: [VideoFormat] {
        VideoFormat.presets.contains(where: { $0.id == current.id }) ? VideoFormat.presets : [current] + VideoFormat.presets
    }
    private var heights: [Int] { formats.map(\.height).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private var chosen: VideoFormat { formats.first { $0.id == c.formatID } ?? current }

    private func resolutionName(_ h: Int) -> String {
        guard let f = formats.first(where: { $0.height == h }) else { return "\(h)" }
        switch h {
        case 2160: return "4K · \(f.width)×\(h)"
        case 1080: return "Full HD · \(f.width)×\(h)"
        case 720: return "HD · \(f.width)×\(h)"
        default: return "\(f.width)×\(h)"
        }
    }
    private func fpsName(_ f: VideoFormat) -> String {
        let v = f.fps
        return v == v.rounded() ? "\(Int(v)) fps" : String(format: "%.2f fps", v)
    }

    private var projectRow: some View {
        HStack(spacing: 10) {
            TextField(L("프로젝트 이름"), text: $c.name, prompt: Text(L("프로젝트 이름")))
                .textFieldStyle(.roundedBorder).focused($nameFocused)
            Picker("", selection: Binding(
                get: { chosen.height },
                set: { h in
                    // keep the frame rate when the new size has it
                    let same = formats.first { $0.height == h && $0.fpsNum * chosen.fpsDen == chosen.fpsNum * $0.fpsDen }
                    c.formatID = (same ?? formats.first { $0.height == h } ?? current).id
                })) {
                ForEach(heights, id: \.self) { Text(resolutionName($0)).tag($0) }
            }
            .labelsHidden().frame(width: 170)
            Picker("", selection: $c.formatID) {
                ForEach(formats.filter { $0.height == chosen.height }) { Text(fpsName($0)).tag($0.id) }
            }
            .labelsHidden().frame(width: 95)
        }
        .help(L("해상도와 프레임레이트: 지금 프로젝트와 같게 시작합니다. 나중에 설정 › 비디오에서 바꿀 수 있습니다."))
    }

    private func moduleText(_ k: ModuleKind) -> String {
        switch k {
        case .replay: return L("리플레이와 슬로모션")
        case .ptz: return L("PTZ 카메라 조작과 프리셋")
        case .videoCue: return L("영상 클립 목록을 차례로 재생")
        case .audioPlayer: return L("쇼 음악 재생 목록")
        case .prompter: return L("진행자용 원고 스크롤")
        default: return ""
        }
    }

    // MARK: parts

    private static let on = Color(red: 0.19, green: 0.78, blue: 0.33)

    private func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
    }

    /// One tool: the whole tile toggles it.
    private func tile(_ icon: String, _ title: String, _ text: String, _ isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15)).foregroundColor(isOn.wrappedValue ? Self.on : .secondary)
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(text).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(height: 40)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(isOn.wrappedValue ? 0.09 : 0.035)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isOn.wrappedValue ? Self.on.opacity(0.5) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
