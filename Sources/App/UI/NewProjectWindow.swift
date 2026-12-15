import SwiftUI
import AppKit

/// File › New Project (⌘N) and the very first launch: name and format, the tools to show and the most used
/// settings, in three short steps. Starting replaces the project like ⌘N always did (same "outputs running"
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
                                              modulesOn: ModulesLayout.on)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("새 프로젝트")
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: NewProjectView(start: start, current: engine.format, firstLaunch: firstLaunch,
                                                               onCancel: { close() },
                                                               onStart: { c in close(); create(c, engine: engine) }))
        if let main = FullscreenOutput.switcherWindow {
            let f = main.frame
            w.setFrameOrigin(NSPoint(x: f.midX - 280, y: f.midY - 260))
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
    @ViewState private var step = 0
    @AppStorage(NewProjectChoices.showKey) private var showWindow = true
    @FocusState private var nameFocused: Bool

    init(start: NewProjectChoices, current: VideoFormat, firstLaunch: Bool, step: Int = 0,
         onCancel: @escaping () -> Void, onStart: @escaping (NewProjectChoices) -> Void) {
        _c = ViewState(wrappedValue: start)
        _step = ViewState(wrappedValue: step)
        self.current = current
        self.firstLaunch = firstLaunch
        self.onCancel = onCancel
        self.onStart = onStart
    }

    private let titles = [L("프로젝트"), L("도구"), L("자주 쓰는 설정")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(step + 1)  " + titles[step]).font(.system(size: 18, weight: .bold))
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(i <= step ? Color.white : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
                    }
                }
            }
            .padding(.bottom, 14)
            Group {
                switch step {
                case 0: projectStep
                case 1: toolsStep
                default: settingsStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().padding(.vertical, 12)
            HStack {
                if step == 0 {
                    Toggle(L("새 프로젝트를 만들 때 이 창 보기"), isOn: $showWindow).font(.system(size: 11))
                }
                Spacer()
                Button(step == 0 ? L("취소") : L("뒤로")) { if step == 0 { onCancel() } else { step -= 1 } }
                    .keyboardShortcut(.cancelAction)
                if step < 2 {
                    Button(L("다음")) { step += 1 }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L("프로젝트 시작")) { onStart(c) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 560, height: 520)
        .onAppear { nameFocused = true }
    }

    // MARK: 1 · Project

    private var formats: [VideoFormat] {
        VideoFormat.presets.contains(where: { $0.id == current.id }) ? VideoFormat.presets : [current] + VideoFormat.presets
    }
    private var heights: [Int] { formats.map(\.height).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private var chosen: VideoFormat { formats.first { $0.id == c.formatID } ?? current }

    private func resolutionName(_ h: Int) -> String {
        guard let f = formats.first(where: { $0.height == h }) else { return "\(h)" }
        switch h {
        case 2160: return "4K UHD · \(f.width)×\(h)"
        case 1080: return "Full HD · \(f.width)×\(h)"
        case 720: return "HD · \(f.width)×\(h)"
        default: return "\(f.width)×\(h)"
        }
    }
    private func fpsName(_ f: VideoFormat) -> String {
        let v = f.fps
        return v == v.rounded() ? "\(Int(v)) fps" : String(format: "%.2f fps", v)
    }

    private var projectStep: some View {
        Form {
            TextField(L("프로젝트 이름"), text: $c.name, prompt: Text(L("예: 일요일 예배 12-22")))
                .focused($nameFocused)
            Picker(L("해상도"), selection: Binding(
                get: { chosen.height },
                set: { h in
                    // keep the frame rate when the new size has it
                    let same = formats.first { $0.height == h && $0.fpsNum * chosen.fpsDen == chosen.fpsNum * $0.fpsDen }
                    c.formatID = (same ?? formats.first { $0.height == h } ?? current).id
                })) {
                ForEach(heights, id: \.self) { Text(resolutionName($0)).tag($0) }
            }
            Picker(L("프레임레이트"), selection: $c.formatID) {
                ForEach(formats.filter { $0.height == chosen.height }) { Text(fpsName($0)).tag($0.id) }
            }
            Text(c.formatID == current.id ? L("지금 프로젝트와 같은 형식입니다.") : L("나중에 설정 › 비디오에서 바꿀 수 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }

    // MARK: 2 · Tools

    private var toolsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("나중에 언제든 설정에서 켜고 끌 수 있습니다. 여기서 고른 것은 방송에 나가지 않습니다."))
                .font(.system(size: 12)).foregroundColor(.secondary)
            section(L("아래쪽 모듈"))
            ForEach(NewProjectChoices.toolModules, id: \.self) { k in
                card(icon: k.symbol, title: k.title, text: moduleText(k), isOn: Binding(
                    get: { c.modules.contains(k) },
                    set: { if $0 { c.modules.insert(k) } else { c.modules.remove(k) } }))
            }
            section(L("메뉴와 기능"))
            card(icon: "wrench.and.screwdriver", title: "Tools", text: L("Camera Control, Virtual PTZ, Title Desk, Scopes … 를 메뉴 하나에"),
                 isOn: $c.toolsMenu)
            card(icon: "person.crop.rectangle", title: "Remote Guests", text: L("브라우저 링크로 원격 게스트 받기 (VDO.Ninja)"),
                 isOn: $c.remoteGuests)
        }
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

    // MARK: 3 · Settings

    private var settingsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("나중에 언제든 설정에서 켜고 끌 수 있습니다. 여기서 고른 것은 방송에 나가지 않습니다."))
                .font(.system(size: 12)).foregroundColor(.secondary)
            card(icon: "lifepreserver", title: L("충돌 안전망"),
                 text: L("HongMix가 멈추면 다시 켜고 송출·녹화를 이어갑니다"), isOn: $c.safetyNet)
            card(icon: "text.alignleft", title: L("새 텔레프롬프터 입력은 송출 안 함"),
                 text: L("진행자 모니터용: Program에는 나가지 않습니다"), isOn: $c.prompterNeverOnAir)
            Spacer()
            Text(firstLaunch ? L("다음에 새 프로젝트를 만들 때 이 창이 다시 열립니다 (파일 › 새 프로젝트).")
                             : L("나머지 설정은 HongMix › 설정에 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: parts

    private func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).padding(.top, 4)
    }

    private static let on = Color(red: 0.19, green: 0.78, blue: 0.33)

    /// One tool: the whole row toggles it.
    private func card(icon: String, title: String, text: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16)).foregroundColor(isOn.wrappedValue ? Self.on : .secondary)
                Image(systemName: icon).font(.system(size: 14)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: .semibold)).frame(width: 140, alignment: .leading)
                Text(text).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(isOn.wrappedValue ? 0.08 : 0.03)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
