import SwiftUI
import AppKit

/// 3.0.1 "Turn On Features" (⌘N, Tools menu; started from PR #142 by otiumvisuals): every tool window and every
/// feature that is off by default, one row each. Turning one on writes the same key and runs the same code as its
/// Settings toggle; it never loads or replaces the project and never stops an output. Turning off asks first and is
/// locked while the feature is in use (and, by default, while anything records or streams).
struct Feature: Identifiable {
    enum Group: Int, CaseIterable, Identifiable {
        case audio, camera, graphics, devices, monitoring, labs
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .audio: return L("오디오")
            case .camera: return L("카메라")
            case .graphics: return L("그래픽·진행")
            case .devices: return L("장비·연결")
            case .monitoring: return L("모니터링")
            case .labs: return L("실험실")
            }
        }
    }

    enum Kind {
        /// A Tools-menu window: "on" = the Tools menu is on (Settings › General › Tools menu and ToolViewer).
        case tool
        /// Off by default behind its own Settings key (HyperDeck, Videohub, Remote Guests).
        case gated(key: String)
        /// ME 2 (a project setting: the second mix/effects bank).
        case me2
        /// A Settings toggle without a window of its own (Tools menu, labs options …).
        case setting(key: String)
    }

    let id: String
    let title: String
    let icon: String
    let group: Group
    let kind: Kind
    /// The window it opens (SwiftUI Window id), nil = none.
    var window: String? = nil
    /// Opens something that is not a SwiftUI Window (e.g. the Audio Unit plug-in manager).
    var openAction: (() -> Void)? = nil
    var experimental = false
    /// Its module column can sit under the main window (Settings › General › Module columns).
    var module: ModuleKind? = nil
    /// One caption line: what it is for.
    var caption: String = ""
    /// The change needs a restart (engine options).
    var needsRestart = false
}

@MainActor
final class FeatureCenter: ObservableObject {
    static let shared = FeatureCenter()

    /// Settings: lock every "turn off" while anything records or streams (default on).
    static let lockOnAirKey = "featuresLockWhileOnAir"
    /// The experimental features already confirmed once.
    static let experimentalSeenKey = "featuresExperimentalSeen"

    /// Bumped by the window's 1 s timer so status lines and locks follow the live state.
    @Published var tick = 0
    /// "켜짐" note shown on a row for a moment (features without a window).
    @Published var flash: String?

    /// Captured from a SwiftUI view (main window / this window): opens Window scenes from anywhere (API, Companion).
    var openWindow: OpenWindowAction?

    static var lockOnAir: Bool { UserDefaults.standard.object(forKey: lockOnAirKey) as? Bool ?? true }

    // MARK: catalogue

    nonisolated static var all: [Feature] {
        [
            // audio
            Feature(id: "audiomixer", title: "Audio Mixer", icon: "slider.vertical.3", group: .audio, kind: .tool, window: "audiomixer",
                    caption: L("채널·버스·Master를 큰 창으로")),
            Feature(id: "audioplayer", title: "Audio Player", icon: "music.note.list", group: .audio, kind: .tool, window: "audioplayer",
                    module: .audioPlayer, caption: L("음악·효과음 재생 목록")),
            Feature(id: "audiomatrix", title: L("오디오 매트릭스"), icon: "square.grid.3x3", group: .audio, kind: .tool, window: "audiomatrix",
                    caption: L("입력 소리를 버스·출력으로 보내기")),
            Feature(id: "avsync", title: L("A/V 싱크 측정"), icon: "metronome", group: .audio, kind: .tool, window: "avsync",
                    caption: L("소리와 영상의 어긋남 재기")),
            // camera
            Feature(id: "ptz", title: "PTZ", icon: "video.circle", group: .camera, kind: .tool, window: "ptz", module: .ptz,
                    caption: L("PTZ 카메라 조작·프리셋")),
            Feature(id: "virtualptz", title: "Virtual PTZ", icon: "viewfinder", group: .camera, kind: .tool, window: "virtualptz",
                    caption: L("카메라 한 대로 여러 샷")),
            Feature(id: "ccu", title: "Camera Control", icon: "camera.aperture", group: .camera, kind: .tool, window: "ccu",
                    caption: L("카메라 색·노출 조정 (CCU)")),
            Feature(id: "colormatch", title: L("카메라 색 맞춤"), icon: "paintpalette", group: .camera, kind: .tool, window: "colormatch",
                    caption: L("카메라끼리 색 맞추기")),
            Feature(id: "replay", title: "Replay", icon: "gobackward", group: .camera, kind: .tool, window: "replay", module: .replay,
                    caption: L("즉시 다시 보기·하이라이트")),
            Feature(id: "clipstudio", title: "Clip Studio", icon: "film.stack", group: .camera, kind: .tool, window: "clipstudio",
                    caption: L("녹화 중에 되감아 보고 마커·클립 내보내기")),
            // graphics & running the show
            Feature(id: "titledesk", title: L("H 타이틀 데스크"), icon: "textformat", group: .graphics, kind: .tool, window: "titledesk",
                    caption: L("자막·타이틀을 한곳에서")),
            Feature(id: "rundown", title: "Rundown", icon: "list.number", group: .graphics, kind: .tool, window: "rundown",
                    caption: L("큐시트 순서대로 진행")),
            Feature(id: "datasources", title: "Data Sources", icon: "tablecells", group: .graphics, kind: .tool, window: "datasources",
                    caption: L("엑셀·CSV·웹 데이터를 자막에")),
            Feature(id: "prompter", title: "Teleprompter", icon: "text.alignleft", group: .graphics, kind: .tool, window: "prompter",
                    module: .prompter, caption: L("프롬프터 원고")),
            Feature(id: "telestrator", title: "Telestrator", icon: "hand.draw", group: .graphics, kind: .tool, window: "telestrator",
                    caption: L("발표자가 태블릿으로 영상에 그리기")),
            Feature(id: "talentcue", title: "Talent Cue", icon: "person.wave.2", group: .graphics, kind: .tool, window: "talentcue",
                    caption: L("출연자 화면에 큐·시간")),
            Feature(id: "videocue", title: "Video Cue", icon: "film.stack", group: .graphics, kind: .tool, window: "videocue",
                    module: .videoCue, caption: L("영상 클립을 차례로 재생")),
            Feature(id: "scripts", title: "Scripts", icon: "chevron.left.forwardslash.chevron.right", group: .graphics, kind: .tool,
                    window: "scripts", caption: L("버튼 하나로 여러 동작")),
            Feature(id: "macros", title: "Macro Panel", icon: "square.grid.3x3.fill", group: .graphics, kind: .tool, window: "macros",
                    module: .macros, caption: L("Stream Deck처럼 직접 만드는 버튼판")),
            Feature(id: "stingers", title: L("Stinger 설정"), icon: "sparkles.tv", group: .graphics, kind: .tool, window: "stingers",
                    caption: L("트랜지션 영상(Stinger)")),
            Feature(id: "multilayouts", title: "MultiLayouts", icon: "rectangle.3.group", group: .graphics, kind: .tool, window: "multilayouts",
                    caption: L("여러 소스를 한 화면 배치로")),
            Feature(id: "me2", title: "ME 2", icon: "square.on.square", group: .graphics, kind: .me2, window: "me2",
                    caption: L("두 번째 믹스 이펙트 (빈 상태로 켜짐)")),
            // devices & connections
            Feature(id: "hyperdeck", title: "HyperDeck", icon: "externaldrive", group: .devices, kind: .gated(key: HyperDeckEngine.enabledKey),
                    window: "hyperdeck", caption: L("Blackmagic HyperDeck 재생·녹화")),
            Feature(id: "videohub", title: "Videohub", icon: "arrow.triangle.branch", group: .devices, kind: .gated(key: VideohubEngine.enabledKey),
                    window: "videohub", caption: L("Blackmagic Videohub 라우터")),
            Feature(id: "remoteguests", title: "Remote Guests", icon: "person.2.wave.2", group: .devices,
                    kind: .gated(key: GuestCallEngine.enabledKey), window: "videocall", caption: L("브라우저 링크로 원격 출연자 (VDO.Ninja)")),
            Feature(id: "intercom", title: L("인터컴"), icon: "headphones", group: .devices, kind: .tool, window: "intercom",
                    caption: L("폰으로 쓰는 인터컴과 탈리")),
            Feature(id: "remotestudio", title: "Remote Studio", icon: "antenna.radiowaves.left.and.right", group: .devices, kind: .tool,
                    window: "remotestudio", caption: L("원격 스튜디오 연결")),
            Feature(id: "maclink", title: L("맥 연결"), icon: "macbook.and.iphone", group: .devices, kind: .tool, window: "maclink",
                    caption: L("맥 두 대를 핀 번호로 연결")),
            Feature(id: "auxmatrix", title: L("AUX 영상 매트릭스"), icon: "rectangle.split.3x3", group: .devices, kind: .tool, window: "auxmatrix",
                    caption: L("AUX 출력에 보낼 영상")),
            Feature(id: "toolsmenu", title: L("Tools 메뉴와 ToolViewer"), icon: "menubar.rectangle", group: .devices,
                    kind: .setting(key: ToolsMenu.key), caption: L("메뉴 막대에 Tools 메뉴")),
            // monitoring
            Feature(id: "toolviewer", title: "ToolViewer", icon: "rectangle.grid.2x2", group: .monitoring, kind: .tool, window: "toolviewer",
                    caption: L("도구 4개를 한 화면에 (두 번째 모니터)")),
            Feature(id: "scopes", title: "Scopes", icon: "waveform.path.ecg", group: .monitoring, kind: .tool, window: "scopes",
                    caption: L("파형·벡터스코프")),
            Feature(id: "multiview", title: "MultiView", icon: "square.grid.2x2", group: .monitoring, kind: .tool, window: "multiview",
                    caption: L("멀티뷰 배치")),
            Feature(id: "statistics", title: L("통계 및 모니터링"), icon: "chart.xyaxis.line", group: .monitoring, kind: .tool,
                    window: "statistics", caption: L("렌더·드롭·CPU 그래프")),
            Feature(id: "backstage", title: "Backstage", icon: "lifepreserver", group: .monitoring, kind: .setting(key: Backstage.enabledKey),
                    caption: L("HongMix가 멈춰도 Talent 화면 유지·자동 재시작")),
            // labs
            Feature(id: "modules", title: L("모듈 열"), icon: "rectangle.bottomthird.inset.filled", group: .labs,
                    kind: .setting(key: ModulesLayout.key), experimental: true, caption: L("메인 창 아래 빠른 조작 열")),
            Feature(id: "auplugins", title: L("Audio Unit 플러그인"), icon: "puzzlepiece.extension", group: .labs,
                    kind: .setting(key: "auPluginsExperimental"), openAction: { AUPluginManagerWindow.show() }, experimental: true,
                    caption: L("채널·버스에 AU 플러그인")),
            Feature(id: "dlscheduled", title: L("DeckLink 예약 재생"), icon: "clock.badge.checkmark", group: .labs,
                    kind: .setting(key: OutputChannel.deckLinkScheduledKey), experimental: true, caption: L("출력을 다시 시작하면 적용")),
            Feature(id: "dlhotplug", title: L("DeckLink 재연결 자동 복구"), icon: "cable.connector", group: .labs,
                    kind: .setting(key: DeckLinkHotplug.key), experimental: true, caption: L("출력·입력을 다시 시작하면 적용")),
            Feature(id: "ndiuyvy", title: L("NDI를 UYVY로 받기"), icon: "memorychip", group: .labs, kind: .setting(key: NDIReceiveUYVY.key),
                    experimental: true, caption: L("NDI 입력을 다시 시작하면 적용")),
            Feature(id: "framesync", title: L("입력 프레임 싱크"), icon: "timer", group: .labs, kind: .setting(key: InputFrameSync.key),
                    experimental: true, caption: L("앱을 다시 시작하면 적용"), needsRestart: true),
            Feature(id: "singlegpuwait", title: L("GPU 대기 한 번"), icon: "cpu", group: .labs, kind: .setting(key: SwitcherEngine.singleGPUWaitKey),
                    experimental: true, caption: L("앱을 다시 시작하면 적용"), needsRestart: true),
            Feature(id: "ownclock", title: L("오디오 자체 클럭"), icon: "waveform", group: .labs, kind: .setting(key: AudioBlockClock.key),
                    experimental: true, caption: L("앱을 다시 시작하면 적용"), needsRestart: true),
            Feature(id: "lipsynccapture", title: L("캡처 입력 립싱크"), icon: "mouth", group: .labs, kind: .setting(key: LiveLipSync.captureKey),
                    experimental: true, caption: L("바로 적용")),
            Feature(id: "adaptivejitter", title: L("NDI·SRT 적응형 오디오 버퍼"), icon: "arrow.left.and.right", group: .labs,
                    kind: .setting(key: AudioUnderflow.jitterKey), experimental: true, caption: L("바로 적용")),
            Feature(id: "chromiumoop", title: L("Chromium 별도 프로세스"), icon: "globe", group: .labs,
                    kind: .setting(key: ChromiumLoad.outOfProcessKey), experimental: true, caption: L("앱을 다시 시작하면 적용"),
                    needsRestart: true),
        ]
    }

    nonisolated static func feature(_ id: String) -> Feature? { all.first { $0.id == id.lowercased() } }

    // MARK: state

    func isOn(_ f: Feature) -> Bool {
        switch f.kind {
        case .tool: return UserDefaults.standard.bool(forKey: ToolsMenu.key)
        case .gated(let key), .setting(let key): return UserDefaults.standard.bool(forKey: key)
        case .me2: return ProjectIO.engineRef?.me2 != nil
        }
    }

    /// Its window is open now.
    func isWindowOpen(_ f: Feature, in open: [String]? = nil) -> Bool {
        guard let w = f.window else { return false }
        return (open ?? Self.openWindowIDs()).contains { raw in raw == w || raw.hasPrefix(w + "-") }
    }

    /// Identifiers of the visible windows (one scan of NSApp.windows for a whole list).
    static func openWindowIDs() -> [String] {
        NSApp.windows.compactMap { $0.isVisible ? $0.identifier?.rawValue : nil }
    }

    static var onAir: Bool {
        ProjectIO.engineRef?.outputs.contains { $0.running && ($0.config.kind == .record || $0.config.kind == .stream) } ?? false
    }
    static var anyOutputRunning: Bool { ProjectIO.engineRef?.outputs.contains { $0.running } ?? false }

    /// Why it can't be turned off now (nil = it can). Tool windows have no "off" (only close the window).
    func offLock(_ f: Feature) -> String? {
        if let own = inUse(f) { return own }
        if Self.lockOnAir, Self.onAir { return L("송출·녹화 중에는 끌 수 없습니다 (설정: 끄기 전부 잠금)") }
        return nil
    }

    /// The feature itself is busy (on air, recording, in a call …).
    func inUse(_ f: Feature) -> String? {
        let e = ProjectIO.engineRef
        switch f.id {
        case "hyperdeck":
            let d = HyperDeckEngine.shared.devices
            if d.contains(where: { $0.recording || $0.playing }) { return L("HyperDeck 녹화·재생 중") }
        case "videohub":
            if VideohubEngine.shared.devices.contains(where: { $0.status == .connected }) { return L("Videohub 라우팅 사용 중") }
        case "remoteguests":
            let g = GuestCallEngine.shared
            if g.connected || !g.call.guests.isEmpty { return L("원격 게스트 통화 중") }
        case "intercom":
            if IntercomEngine.shared.running { return L("인터컴 사용 중") }
        case "maclink":
            if MainActor.assumeIsolated({ MacLink.shared.connected || !MacLink.shared.host.online.isEmpty }) { return L("맥 연결 사용 중") }
        case "me2":
            if let e, e.me2 != nil, !e.me2Usage().isEmpty { return L("ME 2를 송출·출력에 쓰는 중") }
        case "toolsmenu", "modules":    // turning these off hides busy tools
            for id in ["replay", "audioplayer", "videocue"] { if let f2 = Self.feature(id), let r = inUse(f2) { return r } }
        case "replay":
            if ReplayEngine.shared.recording { return L("리플레이 녹화 중") }
        case "audioplayer":
            if AudioPlayerEngine.shared.playing { return L("오디오 플레이어가 PGM에 나가는 중") }
        case "videocue":
            if let e, e.input(withID: e.programID) is VideoCueInput { return L("비디오 큐가 PGM에 나가는 중") }
        default: break
        }
        return nil
    }

    /// One status line: "녹화 중 3대 · 연결 4대", "통화 중 2명", "사용 안 함" …
    func status(_ f: Feature) -> String {
        let on = isOn(f)
        switch f.id {
        case "hyperdeck" where on:
            let d = HyperDeckEngine.shared.devices
            let rec = d.filter(\.recording).count, play = d.filter(\.playing).count, con = d.filter(\.connected).count
            var parts: [String] = []
            if rec > 0 { parts.append(Lf("녹화 중 %@대", "\(rec)")) }
            if play > 0 { parts.append(Lf("재생 중 %@대", "\(play)")) }
            parts.append(Lf("연결 %@대", "\(con)"))
            return parts.joined(separator: " · ")
        case "videohub" where on:
            let n = VideohubEngine.shared.devices.filter { $0.status == .connected }.count
            return n > 0 ? Lf("연결 %@대", "\(n)") : L("연결 안 됨")
        case "remoteguests" where on:
            let n = GuestCallEngine.shared.call.guests.count
            return n > 0 ? Lf("통화 중 %@명", "\(n)") : L("통화 없음")
        default:
            break
        }
        if let busy = inUse(f) { return busy }
        if !on { return L("사용 안 함") }
        if isWindowOpen(f) { return L("켜짐 · 창 열림") }
        return f.needsRestart ? L("켜짐 · 다시 시작하면 적용") : L("켜짐")
    }

    /// The module column is under the main window.
    func moduleAttached(_ f: Feature) -> Bool {
        guard let k = f.module, let e = ProjectIO.engineRef else { return false }
        return ModulesLayout.on && e.bottomLayout.modules.contains { $0.kind == k }
    }

    func setModuleAttached(_ f: Feature, _ on: Bool) {
        guard let k = f.module, let e = ProjectIO.engineRef else { return }
        if on {
            UserDefaults.standard.set(true, forKey: ModulesLayout.key)
            if !e.bottomLayout.modules.contains(where: { $0.kind == k }) { e.bottomLayout.add(k) }
        } else {
            for m in e.bottomLayout.modules where m.kind == k { e.bottomLayout.remove(m.id) }
        }
        tick += 1
    }

    // MARK: actions

    /// Turns it on (same key / same code as Settings). Never touches the project or an output.
    func turnOn(_ f: Feature) {
        let d = UserDefaults.standard
        switch f.kind {
        case .tool: d.set(true, forKey: ToolsMenu.key)
        case .gated(let key):
            d.set(true, forKey: key)
            if key == VideohubEngine.enabledKey { VideohubEngine.shared.start() }
            if key == HyperDeckEngine.enabledKey { HyperDeckEngine.shared.start() }
        case .me2: ProjectIO.engineRef?.setME2Enabled(true)       // empty: ME 1's Program and Preview, nothing changes on air
        case .setting(let key):
            d.set(true, forKey: key)
            switch key {
            case Backstage.enabledKey: BackstageLink.start(); syncRecovery()
            case "auPluginsExperimental": AUHost.shared.setEnabled(true)
            default: break
            }
        }
        AppLog.info("Feature on: \(f.id)")
        tick += 1
    }

    /// Turns it off (the window asks first). Refused while locked.
    @discardableResult func turnOff(_ f: Feature) -> Bool {
        guard offLock(f) == nil else { return false }
        let d = UserDefaults.standard
        switch f.kind {
        case .tool: return false
        case .gated(let key):
            d.set(false, forKey: key)
            if key == VideohubEngine.enabledKey { VideohubEngine.shared.disconnect() }
            if key == HyperDeckEngine.enabledKey { HyperDeckEngine.shared.disconnect() }
            if key == GuestCallEngine.enabledKey { GuestCallEngine.shared.stop() }
        case .me2: ProjectIO.engineRef?.setME2Enabled(false)
        case .setting(let key):
            d.set(false, forKey: key)
            switch key {
            case Backstage.enabledKey: BackstageLink.start(); syncRecovery()
            case "auPluginsExperimental": AUHost.shared.setEnabled(false)
            default: break
            }
        }
        AppLog.info("Feature off: \(f.id)")
        tick += 1
        return true
    }

    /// Opens (or brings forward) its window. false = it has none.
    /// `keepFocus` (API / Companion): the window comes up but the key window (the operator's keyboard) stays where it was.
    @discardableResult func open(_ f: Feature, keepFocus: Bool = false) -> Bool {
        let key = keepFocus ? NSApp.keyWindow : nil
        defer {
            if let key {
                for t in [0.05, 0.3] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if NSApp.keyWindow !== key, key.isVisible { key.makeKey() } } }
            }
        }
        if let a = f.openAction { a(); return true }
        guard let w = f.window else { return false }
        if let win = NSApp.windows.first(where: { win in
            guard let raw = win.identifier?.rawValue else { return false }
            return win.isVisible && (raw == w || raw.hasPrefix(w + "-"))
        }) {
            if keepFocus { win.orderFront(nil) } else { win.makeKeyAndOrderFront(nil) }
        } else {
            openWindow?(id: w)
        }
        // no NSApp.activate: from the API / Companion it must not take the screen (from a click the app is in front already)
        tick += 1
        return true
    }

    func hasWindow(_ f: Feature) -> Bool { f.window != nil || f.openAction != nil }

    private func syncRecovery() {
        DispatchQueue.main.async { if let e = ProjectIO.engineRef { RecoveryWriter.shared.sync(engine: e) } }
    }

    /// The first time an experimental feature is turned on (asked once per feature).
    func experimentalConfirmed(_ f: Feature) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.experimentalSeenKey) ?? []).contains(f.id)
    }
    func markExperimentalConfirmed(_ f: Feature) {
        var s = UserDefaults.standard.stringArray(forKey: Self.experimentalSeenKey) ?? []
        if !s.contains(f.id) { s.append(f.id) }
        UserDefaults.standard.set(s, forKey: Self.experimentalSeenKey)
    }

    /// Settings toggles: refuse turning off while locked (same rule as this window), with the reason.
    static func refuseOff(_ id: String) -> Bool {
        guard let f = feature(id), let r = shared.offLock(f) else { return false }
        let a = NSAlert()
        a.messageText = Lf("지금은 %@을(를) 끌 수 없습니다", f.title)
        a.informativeText = r
        a.addButton(withTitle: L("확인"))
        NonModalAlert.show(a, id: "featureOffLocked", replace: true, focus: true)
        return true
    }

    /// API / Companion: "features" in /api/state — id, on, locked (can't be turned off now), window (open).
    func stateList() -> [[String: Any]] {
        let open = Self.openWindowIDs()
        return Self.all.map { f in
            let on = isOn(f)
            return ["id": f.id, "name": f.title, "on": on, "locked": on && f.kind.canTurnOff && offLock(f) != nil, "window": isWindowOpen(f, in: open),
                    "experimental": f.experimental]
        }
    }

    /// API / Companion: `<features>` in the state XML (on / locked per feature).
    func xml() -> String {
        var s = "<features lockOnAir=\"\(Self.lockOnAir)\">"
        let open = Self.openWindowIDs()
        for f in Self.all {
            let on = isOn(f)
            let locked = on && f.kind.canTurnOff && offLock(f) != nil
            s += "<feature id=\"\(f.id)\" on=\"\(on)\" locked=\"\(locked)\" window=\"\(isWindowOpen(f, in: open))\"/>"
        }
        return s + "</features>"
    }
}

/// Keeps `FeatureCenter.openWindow` set (main window and the Turn On Features window both carry it).
struct OpenWindowCapture: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear { FeatureCenter.shared.openWindow = openWindow }
    }
}

extension Binding where Value == Bool {
    /// 3.0.1: a Settings toggle that is refused while the feature is in use (or while on air, the lock-all option), like ⌘N's Turn Off.
    @MainActor func offGuard(_ id: String) -> Binding<Bool> {
        Binding(get: { wrappedValue }, set: { v in
            if !v, wrappedValue, FeatureCenter.refuseOff(id) { return }
            wrappedValue = v
        })
    }
}
