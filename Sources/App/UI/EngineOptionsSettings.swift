import SwiftUI
import AppKit

/// 2.9.4: Settings › Network › Remote control — TCP 8099 sign-in (AUTH) and scoped tokens. Off by default.
struct TCPSignInControls: View {
    @Environment(SwitcherEngine.self) var engine
    let apiPassword: String
    @AppStorage(APIAccess.tcpRequirePasswordKey) private var requireAuth = false
    @ViewState private var tokens: [APIRules.TCPToken] = APIAccess.tcpTokens
    @ViewState private var newName = ""
    @ViewState private var newScope: APIRules.TCPScope = .switch
    @ViewState private var shownOnce: String?      // the token just made: shown in full once

    var body: some View {
        Toggle(L("TCP에도 비밀번호 요구"), isOn: $requireAuth)
            .onChange(of: requireAuth) { _, _ in apply() }
        Text(L("켜면 TCP 8099 클라이언트는 먼저 AUTH <비밀번호 또는 토큰>을 보내야 합니다. 이 Mac에서 접속해도 마찬가지입니다. AUTH를 보내지 못하는 TCP 도구는 접속할 수 없으니, 켜기 전에 쓰는 도구를 확인하세요. Companion HongMix 모듈은 HTTP를 써서 상관없습니다."))
            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        if requireAuth && apiPassword.isEmpty && tokens.isEmpty {
            Label(L("비밀번호나 토큰이 없어서 TCP 로그인이 적용되지 않습니다."), systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundColor(.orange)
        }
        LabeledContent(L("TCP 토큰")) {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(tokens, id: \.token) { t in
                    HStack(spacing: 8) {
                        Text(t.name.isEmpty ? "—" : t.name).lineLimit(1).truncationMode(.tail)
                        Text(t.scope == .full ? L("전체") : L("전환만"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.scope == .full ? BC.amber : BC.ok)
                        Text(shownOnce == t.token ? t.token : String(t.token.prefix(4)) + "…")
                            .font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
                            .textSelection(.enabled)
                        Button { copy(t.token) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help(L("토큰 복사"))
                        Button(role: .destructive) { remove(t) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help(L("토큰 삭제"))
                    }
                }
                HStack(spacing: 6) {
                    TextField(L("이름"), text: $newName).frame(width: 140)
                    Picker(L("권한"), selection: $newScope) {
                        Text(L("전환만")).tag(APIRules.TCPScope.switch)
                        Text(L("전체")).tag(APIRules.TCPScope.full)
                    }
                    .labelsHidden().fixedSize()
                    Button(L("토큰 추가")) { add() }
                }
            }
        }
        if shownOnce != nil {
            Text(L("이 토큰은 지금만 전체가 보입니다. 복사해 두세요.")).font(.caption).foregroundColor(.orange)
        }
        Text(L("전환만: 컷·전환·스팅어·오버레이·볼륨·음소거·런다운 다음/이전. 파일, 설정, 출력 시작/정지는 안 됩니다.") + " "
             + L("바꾼 내용은 TCP에 바로 적용됩니다. 로그인하지 않은 연결은 끊깁니다."))
            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            .onChange(of: apiPassword) { _, _ in apply() }
    }

    private func apply() { engine.tcpAPI.applyAuthSettings() }
    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
    private func add() {
        let t = APIAccess.addTCPToken(name: newName.trimmingCharacters(in: .whitespaces), scope: newScope)
        tokens = APIAccess.tcpTokens
        shownOnce = t.token
        newName = ""
        copy(t.token)
        apply()
    }
    private func remove(_ t: APIRules.TCPToken) {
        APIAccess.removeTCPToken(t.token)
        tokens = APIAccess.tcpTokens
        if shownOnce == t.token { shownOnce = nil }
        apply()
    }
}

/// 2.9.6: the main display's refresh rate vs the project frame rate. Pure (tested); read only when Settings › Engine
/// opens or the displays change, never per frame.
enum DisplayRefreshHint {
    /// The refresh rate (Hz) to suggest, or nil when `display` already fits `project` (an integer multiple, ±0.05%)
    /// or either is unknown. 23.976 → 47.95, 24 → 48, 25 → 50, 29.97 → 59.94, 30 → 60, 50 → 50, 59.94 → 59.94, 60 → 60.
    static func suggestion(display: Double, project: Double) -> Double? {
        guard display > 1, project > 1 else { return nil }
        let ratio = display / project
        let n = ratio.rounded()
        if n >= 1, abs(ratio - n) / n < 0.0005 { return nil }
        var target = project
        while target < 47 { target *= 2 }
        return target
    }

    /// Main display (the one with the menu bar): the mode's rate, else the screen's maximum (ProMotion reports 0).
    static func mainDisplayHz() -> Double {
        if let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()), mode.refreshRate > 1 { return mode.refreshRate }
        return Double(NSScreen.screens.first?.maximumFramesPerSecond ?? 0)
    }

    static func hz(_ v: Double) -> String {
        abs(v - v.rounded()) < 0.005 ? String(format: "%.0f", v) : String(format: "%.2f", v)
    }
}

/// 2.9.4: Settings › Engine — recording / DeckLink output options and experimental engine switches.
/// Everything here keeps the 2.9.3 behaviour by default except the recording auto-restart (on).
struct EngineOptionsSettings: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(NDIReceiveUYVY.key) private var ndiUYVY = false
    @ViewState private var displayHz: Double = 0
    @AppStorage(OutputChannel.recordAutoRetryKey) private var recordAutoRetry = true
    @AppStorage(OutputChannel.sharedEncodeKey) private var sharedEncode = true
    @AppStorage(OutputChannel.followLineKey) private var followLine = true
    @AppStorage(OutputChannel.deckLinkScheduledKey) private var dlScheduled = false
    @AppStorage(DeckLinkHotplug.key) private var dlHotplug = false
    @AppStorage(InputFrameSync.key) private var frameSync = false
    @AppStorage(InputFrameSync.captureKey) private var captureSync = InputFrameSync.captureDefault
    @AppStorage(AudioBlockClock.key) private var ownClock = false
    @AppStorage(SwitcherEngine.singleGPUWaitKey) private var singleGPUWait = false
    @AppStorage(AudioUnderflow.concealKey) private var concealUnderflow = true      // 248: on by default
    @AppStorage(LiveLipSync.networkKey) private var lipSyncNetwork = true
    @AppStorage(LiveSoundSync.key) private var soundStamps = LiveSoundSync.onByDefault
    @AppStorage(LiveLipSync.captureKey) private var lipSyncCapture = false
    @AppStorage(LiveLipSync.deckLinkKey) private var lipSyncDeckLink = true
    @AppStorage(LiveLipSync.cameraKey) private var lipSyncCamera = true
    @AppStorage(LiveLipSync.screenKey) private var lipSyncScreen = true
    @AppStorage(AudioUnderflow.jitterKey) private var adaptiveJitter = false
    @AppStorage("browserPopupMode") private var popupMode = 0
    @AppStorage(ChromiumLoad.alwaysKey) private var chromiumAlways = false
    @AppStorage(ChromiumLoad.outOfProcessKey) private var chromiumOOP = false
    @AppStorage(TileGridAppKit.key) private var tileAppKit = true
    @AppStorage(TileGrid.key) private var tileMetal = false
    @ViewState private var macModeAuto = MacAppearance.changesByItself      // read again when the operator comes back from System Settings

    var body: some View {
        Form {
            if let want = DisplayRefreshHint.suggestion(display: displayHz, project: engine.format.fps) {
                Section(L("디스플레이")) {
                    Label(String(format: L("메인 디스플레이 주사율(%@ Hz)이 프로젝트 프레임(%@)과 맞지 않습니다. 시스템 설정 › 디스플레이 › 주사율을 %@ Hz로 바꾸면 썸네일과 미리보기가 더 부드럽게 움직입니다."),
                                      DisplayRefreshHint.hz(displayHz), DisplayRefreshHint.hz(engine.format.fps), DisplayRefreshHint.hz(want)),
                          systemImage: "display")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(L("맥 화면 모드")) {
                HStack(spacing: 10) {
                    Label(macModeAuto ? L("지금: 자동 — '다크'로 고정하는 것이 안전합니다") : L("지금: 고정됨"),
                          systemImage: macModeAuto ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundColor(macModeAuto ? .orange : .green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L("설정 열기")) { NSWorkspace.shared.open(MacAppearance.settings) }.fixedSize()
                }
                Text(L("왜 필요한가: 맥이 밝은 모드와 어두운 모드 사이를 바꾸면 열려 있는 모든 창을 한꺼번에 다시 그립니다. 그 순간 방송 화면이 1~4장 늦을 수 있습니다. '자동'이면 해가 뜨고 질 때 방송 중에도 바뀝니다. HongMix 창은 맥의 모드와 상관없이 항상 어둡습니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in macModeAuto = MacAppearance.changesByItself }
            Section(L("입력 타일")) {
                Toggle(L("AppKit 타일 (빠른 스크롤)"), isOn: $tileAppKit)
                Text(L("켜면 입력 타일 스크롤이 훨씬 부드럽습니다(끊김 98% 감소). 끄면 2.9.5 방식."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(L("Metal 타일 영상 (고른 썸네일)"), isOn: $tileMetal)
                Text(L("켜면 입력 썸네일이 디스플레이에 맞춰 고르게 움직입니다. GPU를 약 8% 더 씁니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    let pending = tileAppKit != TileGridAppKit.enabled || tileMetal != TileGrid.enabled
                    Label(L("다시 시작하면 적용"), systemImage: pending ? "exclamationmark.circle.fill" : "arrow.clockwise")
                        .font(.caption).foregroundColor(pending ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L("지금 다시 시작")) { ProjectIO.requestRestart() }
                        .fixedSize()
                        .help(L("출력이 켜져 있으면 먼저 종료할지 묻습니다."))
                }
            }
            Section(L("캡처 카드 · 카메라")) {
                Toggle(L("입력 프레임 싱크"), isOn: $captureSync)
                Text(L("장면이 고르지 않게 들어와도 반복과 건너뜀을 줄입니다. 화면이 최대 1프레임 늦어집니다. 입력을 다시 열면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("녹화 · 출력")) {
                Toggle(L("녹화 실패 시 새 파일로 자동 재시작"), isOn: $recordAutoRetry)
                Text(L("디스크 쓰기 오류로 녹화가 멈추면 2·5·10초 뒤 새 파일로 다시 시작합니다 (최대 5번). 직접 정지하면 다시 시작하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("같은 설정의 출력은 한 번만 인코딩"), isOn: $sharedEncode)
                Text(L("같은 화면을 같은 인코딩 설정으로 내보내는 스트림끼리, 녹화끼리 인코더 하나를 함께 씁니다. 받는 곳 하나가 느리거나 끊겨도 나머지는 그대로 나갑니다. 설정이 하나라도 다르면 따로 인코딩합니다. 이미 켜진 출력과 함께 쓰면 시작이 최대 1초 늦을 수 있습니다. 인코더에 문제가 생기면 함께 쓰는 출력이 모두 잠깐 끊길 수 있습니다. 출력을 다음에 시작할 때부터 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(L("인터넷이 느리면 VBR 스트림 화질 자동으로 낮추기"), isOn: $followLine)
                Text(L("인터넷이 스트림의 비트레이트보다 느려지면 화면을 건너뛰는 대신 비트레이트를 낮추고, 다시 빨라지면 천천히 되돌립니다. 녹화와 다른 스트림은 그대로입니다. CBR, UDP, 30초 넘는 지연 송출은 낮추지 않습니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $dlScheduled.offGuard("dlscheduled")) { untested(L("DeckLink 예약 재생 (카드 클럭, 실험적)")) }
                Text(L("DeckLink 출력을 카드 클럭으로 내보냅니다 (3프레임 미리 채움, 모자라면 마지막 프레임 반복). 출력을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $dlHotplug.offGuard("dlhotplug")) { untested(L("DeckLink 재연결 시 출력 자동 복구 (실험적)")) }
                Text(L("DeckLink 장치를 뺐다 다시 꽂으면 같은 이름의 장치로 출력과 입력을 다시 엽니다. 출력·입력을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("고급 (엔진)")) {
                Toggle(isOn: $ndiUYVY.offGuard("ndiuyvy")) { untested(L("NDI를 UYVY로 받기 (실험적)")) }
                Text(L("NDI 입력을 BGRA 대신 UYVY(4:2:2)로 받아 입력마다 메모리와 복사량을 절반으로 줄입니다. 알파가 있는 소스는 그대로 BGRA로 받습니다. NDI 입력을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $frameSync.offGuard("framesync")) { untested(L("입력 프레임 싱크 (실험적)")) }
                Text(L("입력 프레임이 틱 경계에 걸려 반복·건너뜀이 생길 때 고르는 시점을 반 프레임 옮깁니다. 캡처 카드와 카메라는 위의 설정을 따릅니다. 입력마다 프레임 2장을 더 씁니다. 앱을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $singleGPUWait.offGuard("singlegpuwait")) { untested(L("GPU 대기 한 번 (실험적)")) }
                Text(L("Program·Preview·버스·디스플레이가 패스마다가 아니라 프레임마다 한 번만 GPU를 기다립니다. 렌더는 조금 빨라지지만, 시험에서 NDI로 되돌려 받는 소리의 끊김이 늘었습니다. 앱을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $ownClock.offGuard("ownclock")) { untested(L("오디오 자체 클럭 (실험적)")) }
                Text(L("오디오 믹스를 영상 렌더와 따로 10ms마다 돌립니다. 영상 렌더가 잠깐 멈춰도 출력 소리가 끊기지 않습니다. 리플레이·MultiCorder ISO 소리는 약 10–20ms 늦을 수 있습니다. 앱을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("오디오 끊김 메우기"), isOn: $concealUnderflow)
                Text(L("입력 소리가 잠깐 끊기면 무음 대신 마지막 10ms 소리를 이어 붙여 40ms 안에 서서히 줄입니다. 틱 소리가 줄어듭니다. 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("NDI·SRT 입력 립싱크"), isOn: $lipSyncNetwork)
                Text(L("NDI·OMT·SRT 입력의 소리는 끊기지 않게 120ms 버퍼를 거쳐 나갑니다. 켜면(기본) 그 입력의 영상도 같은 시간만큼 늦춰 소리와 맞춥니다. 끄면 영상이 소리보다 약 7프레임 먼저 나갑니다. 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if lipSyncNetwork {
                    Toggle(L("SRT·RTMP 소리를 시간 기록으로 맞추기"), isOn: $soundStamps)
                    Text(L("소리를 그 소리의 영상과 정확히 맞춥니다. 소리를 뭉쳐서 보내는 송출기는 필요한 만큼 더 늦춥니다 (120ms부터 최대 400ms). 늘릴 때 영상이 잠깐 멈출 수 있고, 나중에 다시 그럴 수도 있지만 점점 드물어집니다. 바로 적용됩니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $lipSyncCapture.offGuard("lipsynccapture")) { untested(L("캡처 입력 립싱크 (실험적)")) }
                Text(L("DeckLink·카메라·화면 캡처 입력의 영상도 소리 버퍼만큼(120ms) 늦춥니다. 실제 장비로는 아직 시험하지 못했습니다. 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if lipSyncCapture {
                    Toggle("DeckLink", isOn: $lipSyncDeckLink)
                    Toggle(L("카메라·캡처 카드"), isOn: $lipSyncCamera)
                    Toggle(L("화면 캡처"), isOn: $lipSyncScreen)
                }
                Toggle(isOn: $adaptiveJitter.offGuard("adaptivejitter")) { untested(L("NDI·SRT 적응형 오디오 버퍼 (실험적)")) }
                Text(L("NDI·네트워크 스트림 입력의 소리가 늦게 와서 버퍼가 비면 버퍼를 최대 1프레임까지 늘리고, 20초 동안 괜찮으면 천천히 줄입니다. 립싱크를 지키려고 1프레임을 넘지 않습니다 (늘어난 시간은 통계에 표시). 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("Chromium 항상 미리 준비"), isOn: $chromiumAlways)
                Text(L("끄면(기본) 마지막 세션에 Chromium 브라우저 입력이 있을 때만 시작할 때 Chromium을 준비합니다. 그 밖에 추가한 브라우저 입력은 도우미 프로그램(HongMix Web Host)에서 Chromium으로 엽니다. Chromium은 앱 전체의 메모리 관리를 바꾸므로 쓰지 않을 때는 올리지 않는 편이 안전합니다. 앱을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $chromiumOOP.offGuard("chromiumoop")) { untested(L("Chromium 별도 프로세스 (실험적)")) }
                Text(L("Chromium을 HongMix 안에 올리지 않고 작은 도우미 프로그램(HongMix Web Host)에서 돌립니다. Chromium이 앱 전체의 메모리 관리를 바꾸지 않아 NDI 수신과 함께 쓸 때 더 안전합니다. 도우미가 멈추면 브라우저 입력을 1·2·4초 뒤 다시 엽니다. 화면은 GPU로 넘겨받아 한 번 더 복사합니다. 켜면 브라우저 입력을 언제든 Chromium으로 열 수 있습니다. 앱을 다시 시작하면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Picker(L("브라우저 팝업"), selection: $popupMode) {
                    Text(L("같은 입력에서 열기")).tag(0)
                    Text(L("막기")).tag(1)
                }
                Text(L("브라우저 입력의 페이지가 새 창을 열 때의 동작입니다. 페이지를 다시 열면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { displayHz = DisplayRefreshHint.mainDisplayHz() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displayHz = DisplayRefreshHint.mainDisplayHz()
        }
    }

    private func untested(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text(L("실장비 확인 전"))
                .font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(BC.warn, in: RoundedRectangle(cornerRadius: 3))
                .fixedSize()
        }
    }
}
