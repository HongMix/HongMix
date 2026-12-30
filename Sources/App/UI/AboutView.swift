import SwiftUI
import AppKit

/// Settings › General: language.
struct GeneralSettings: View {
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue
    @AppStorage(FFmpegInput.rateConformKey) private var rateConform = true
    @AppStorage(InputConfig.prompterNeverOnAirKey) private var prompterNeverOnAir = false
    @AppStorage(GuestCallEngine.enabledKey) private var remoteGuests = false
    @AppStorage(VideohubEngine.enabledKey) private var videohub = false
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeck = false
    @AppStorage(ToolsMenu.key) private var toolsMenu = false
    @AppStorage(FeaturesAfterNew.key) private var featuresAfterNew = false
    @AppStorage(BarTools.onKey) private var barToolsOn = false      // 3.0.2 (#147)
    @AppStorage(InputConfig.newVideoLoopKey) private var newVideoLoop = false
    @AppStorage(InputTileRate.key) private var tileFPS = 6
    @AppStorage(TileScroll.key) private var tileScrollPause = false
    @AppStorage(InputCloseConfirm.key) private var confirmClose = true
    @AppStorage(FirstClick.key) private var firstClickActs = false
    @AppStorage(ReplaceGuard.key) private var confirmReplaceLive = true
    @AppStorage(SwitcherCloseButton.quitsKey) private var closeButtonQuits = false
    @AppStorage("onAirShowsConnection") private var onAirShowsConnection = false
    @AppStorage(SwitcherEngine.lightUnseenKey) private var lightUnseen = false
    @AppStorage(TallyRule.key) private var tallyOneRule = false
    @AppStorage(SwitchSafety.previewWaitsKey) private var previewWaits = SwitchSafety.previewWaitsDefault
    @AppStorage(SwitchSafety.emptyStaysKey) private var emptyPreviewStays = SwitchSafety.emptyStaysDefault
    @AppStorage(SwitchSafety.asksAirKeysKey) private var asksAirKeys = SwitchSafety.asksAirKeysDefault
    @AppStorage(SwitchSafety.asksDelaySourceKey) private var asksDelaySource = SwitchSafety.asksDelaySourceDefault
    @AppStorage(AudioDeviceClock.key) private var followDeviceClock = false
    @AppStorage(DeviceFade.key) private var ftbDevices = false
    @AppStorage(MuteOnly.key) private var muteOnly = false
    @AppStorage("auPluginsExperimental") private var auPlugins = false
    @ObservedObject private var focus = FocusGuard.shared
    @AppStorage(RecoverySettings.resumeKey) private var recoveryResume = false
    @AppStorage(RecoverySettings.hangKey) private var recoveryHang = false
    @AppStorage(RecoverySettings.hangSecondsKey) private var recoveryHangSeconds = 10

    private func syncRecovery() {
        DispatchQueue.main.async { if let e = ProjectIO.engineRef { RecoveryWriter.shared.sync(engine: e) } }
    }
    @ViewState private var showCheck = SystemCheck.showAtLaunch
    @ViewState private var updateCheck = UpdateCheck.enabled
    @AppStorage(UpdateNotice.badgeKey) private var updateBadge = false

    var body: some View {
        Form {
            Picker(L("언어 / Language"), selection: Binding(get: { language }, set: { v in
                if let l = AppLanguage(rawValue: v) { AppLanguage.set(l) }
                language = v
            })) {
                ForEach(AppLanguage.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.radioGroup)
            Text(L("바꾸면 화면이 바로 새 언어로 바뀝니다. 송출·녹화는 그대로 계속됩니다."))
                .font(.caption).foregroundColor(.secondary)
            // 3.0.2 (승훈): each description sits in its toggle's row (one text column, one switch column; no divider
            // between a switch and its own text)
            Section(L("추가 기능")) {
                Text(L("한 번에 켜고 열려면 파일 › 기능 켜기… (⌘N)를 쓰세요. 쓰는 중인 기능은 끌 수 없습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(isOn: $featuresAfterNew) {      // 3.0.2 (#142)
                    Text(L("[새로 만들기] 후 기능 켜기 창 열기"))
                    Text(L("새 프로젝트를 만든 뒤 기능 켜기 창을 띄워, 이번 방송에 쓸 기능을 바로 고르게 합니다. 끄면(기본) 아무 창도 뜨지 않습니다."))
                }
                Toggle(isOn: $barToolsOn) {      // 3.0.2 (#147, otiumvisuals): the same switch as in ⋯ Tools
                    Text(L("사용한 도구를 아래 바에 표시"))
                    Text(L("⋯ 도구에서 연 도구(PTZ, CCU, Talent Cue, Video Cue, H 타이틀 데스크, MultiLayouts, Remote Guests)가 그 뒤로 아래 바에 버튼으로 남습니다. 버튼을 오른쪽 클릭 › 바에서 제거. 끄면(기본) 바는 그대로입니다."))
                }
                Toggle(isOn: Binding(
                    get: { remoteGuests },
                    set: { on in
                        if !on, FeatureCenter.refuseOff("remoteguests") { return }      // 3.0.1: in a call
                        remoteGuests = on
                        if !on { GuestCallEngine.shared.stop() }      // off ends a running call (nothing left hidden)
                    })) {
                    Text(L("Remote Guests (VDO.Ninja)"))
                    Text(L("원격 게스트를 브라우저 링크로 받습니다 (VDO.Ninja, 무료, 앱·계정 필요 없음): 아래쪽 버튼, 입력 추가 › Remote Guest. 끄면(기본) 아무것도 보이지 않습니다."))
                }
                Toggle(isOn: Binding(
                    get: { videohub },
                    set: { on in
                        if !on, FeatureCenter.refuseOff("videohub") { return }
                        videohub = on
                        if on { VideohubEngine.shared.start() } else { VideohubEngine.shared.disconnect() }
                    })) {
                    Text(L("Blackmagic Videohub"))
                    Text(L("네트워크의 Videohub 라우터를 Tools › Videohub 창과 API (VideohubRoute Value=출력,입력)로 전환합니다. 끄면(기본) 아무것도 보이지 않습니다."))
                }
                Toggle(isOn: Binding(
                    get: { hyperdeck },
                    set: { on in
                        if !on, FeatureCenter.refuseOff("hyperdeck") { return }
                        hyperdeck = on
                        if on { HyperDeckEngine.shared.start() } else { HyperDeckEngine.shared.disconnect() }
                    })) {
                    Text(L("Blackmagic HyperDeck"))
                    Text(L("네트워크의 HyperDeck을 재생 장치로 씁니다 (Tools › HyperDeck, API HyperDeckPlay 등). 연결한 입력이 Program에 오르면 재생, 내려가면 정지합니다. 끄면(기본) 아무것도 보이지 않습니다."))
                }
                Toggle(isOn: $toolsMenu.offGuard("toolsmenu")) {
                    Text(L("Tools 메뉴와 ToolViewer"))
                    Text(L("메뉴 막대의 윈도우 옆에 도구 창을 모은 Tools 메뉴를 둡니다. ToolViewer (⇧⌘T)는 도구 4개까지 한 화면에 보여 줍니다 (두 번째 모니터용). 끄면(기본) 메뉴는 예전 그대로입니다."))
                }
            }
            Section(L("충돌 안전망")) {
                Toggle(L("Backstage: HongMix가 멈춰도 Talent Display·사회자 링크 유지, 자동 재시작"), isOn: Binding(
                    get: { Backstage.enabled },
                    set: { if !$0, Backstage.enabled, FeatureCenter.refuseOff("backstage") { return }
                           UserDefaults.standard.set($0, forKey: Backstage.enabledKey); BackstageLink.start(); syncRecovery() }))
                Text(L("작은 보조 프로세스가 Talent 화면을 계속 그리고 사회자 링크(포트 8089)를 받습니다. HongMix가 정상 종료 없이 사라지면 다시 시작합니다(2분에 최대 3번)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("다시 켜지면 송출·녹화·오버레이 이어가기"), isOn: Binding(
                    get: { recoveryResume },
                    set: { on in
                        recoveryResume = on
                        if on && !Backstage.enabled { UserDefaults.standard.set(true, forKey: Backstage.enabledKey); BackstageLink.start() }
                        syncRecovery()
                    }))
                Text(L("Backstage가 HongMix를 다시 켜면 꺼지기 전에 켜져 있던 송출·녹화(새 파일)·NDI·MultiCorder·오버레이와 영상 재생 위치를 되살립니다. 위쪽 빨간 띠의 '복구 취소'로 멈출 수 있습니다. 메뉴로 종료하면 아무것도 되살리지 않습니다. 리플레이 녹화는 다시 켜지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("먹통 감지: 화면과 그림이 모두 멈추면 다시 켜기"), isOn: Binding(
                    get: { recoveryHang },
                    set: { on in
                        recoveryHang = on
                        if on && !Backstage.enabled { UserDefaults.standard.set(true, forKey: Backstage.enabledKey); BackstageLink.start() }
                        syncRecovery()
                    }))
                Picker(L("먹통 판정 시간"), selection: $recoveryHangSeconds) {
                    ForEach(RecoverySettings.choices, id: \.self) { Text(Lf("%@초", "\($0)")).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!recoveryHang)
                Text(L("창이 응답하지 않아도 송출 그림이 계속 나가고 있으면 건드리지 않습니다. 창과 그림이 모두 이 시간 넘게 멈췄을 때만, 어디서 멈췄는지 보고서(사고 기록 폴더)를 남기고 다시 켭니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("실수 방지")) {
                Toggle(L("새 텔레프롬프터 입력은 송출 안 함"), isOn: $prompterNeverOnAir)
                Text(L("새로 만든 텔레프롬프터 입력에 '송출 안 함'이 켜진 채로 시작합니다 (진행자 모니터용, Program에는 안 나감). 이미 있는 입력은 그대로입니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("입력을 닫을 때 확인"), isOn: $confirmClose)
                Text(L("입력 타일의 ✕나 메뉴로 닫을 때 한 번 더 묻습니다. 닫은 입력은 위쪽 Undo로 되돌릴 수 있습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("송출·녹화 중 새 프로젝트·열기 전에 확인"), isOn: $confirmReplaceLive)
                Text(L("다른 프로젝트 열기·되살리기는 모든 출력을 멈춥니다. 출력이 켜져 있으면 한 번 더 묻습니다. 새로 만들기는 이 설정과 상관없이 항상 묻습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("빨간 닫기 버튼으로 HongMix 종료"), isOn: $closeButtonQuits)
                Text(L("끄면(기본) 스위처 창만 숨기고 송출·녹화는 계속됩니다. Dock 아이콘이나 윈도우 메뉴로 다시 엽니다. 켜면 ⌘Q처럼 종료합니다 (출력 중이면 묻고, 세션은 자동 저장)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("ON AIR 표시에 송출 연결 상태"), isOn: $onAirShowsConnection)
                Text(L("송출이 켜져 있지만 모든 송출의 연결이 끊기면(플랫폼이 종료, 네트워크 끊김, 다시 연결 중) 위쪽 ON AIR가 주황색 NOT CONNECTED로 바뀝니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("오디오 키로 한 버스만 음소거"), isOn: $muteOnly)
                    .onChange(of: muteOnly) { _, _ in
                        // the audio snapshot honors bus mutes only while this is on: re-read it now
                        ProjectIO.engineRef?.inputs.forEach { $0.refreshAudioParams() }
                    }
                Text(L("버스 보기(위쪽 A·B…)에서 입력의 오디오 키는 그 버스만 음소거합니다 (주황 MUTE A). 마스터 보기에서는 오른쪽 클릭 › MUTE 마스터만: 버스에는 그대로 나갑니다. 끄면(기본) 오디오 키는 언제나 전체 음소거."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("뒤에 있는 창도 첫 클릭으로 바로 동작"), isOn: $firstClickActs)
                Text(L("Video Cue·ME 2 같은 창이 앞에 있지 않을 때, 첫 클릭으로 창을 앞으로 가져오면서 누른 버튼도 바로 실행합니다. 끄면(기본) 첫 클릭은 창만 앞으로 가져옵니다 — 방송 중 GO를 잘못 누르는 실수를 막습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("재생 설정")) {
                Toggle(L("파일 프레임레이트 맞춤 (60 ↔ 59.94)"), isOn: Binding(get: { rateConform }, set: { v in
                    rateConform = v
                    NotificationCenter.default.post(name: .hongMixRateConformChanged, object: nil)
                }))
                Text(L("60.00fps 파일을 59.94 프로그램에서 0.1% 느리게 재생해 약 17초마다 생기던 프레임 드랍을 없앱니다. 오디오도 같이 맞춰져 음정 차이는 들리지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Picker(L("입력 썸네일 부드럽게"), selection: Binding(get: { tileFPS }, set: { v in
                    tileFPS = v
                    InputTileRate.set(v)
                })) {
                    ForEach(InputTileRate.choices, id: \.self) { Text("\($0) fps").tag($0) }
                }
                .pickerStyle(.segmented)
                Text(L("입력 칸의 작은 화면만 해당합니다. 6 fps는 CPU를 아끼려고 일부러 끊어 그리는 것이고, Program·Preview·송출·녹화는 항상 원래 속도(예: 59.94)로 나갑니다. 사양이 넉넉한 맥은 30 fps로 두면 부드럽게 보입니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("스크롤 중 썸네일 잠시 멈춤"), isOn: $tileScrollPause)
                Text(L("입력이 많을 때 입력 칸을 스크롤하는 동안 작은 화면을 멈췄다가, 스크롤이 끝나면 약 0.15초 뒤 다시 움직입니다. 탤리·이름은 계속 바뀝니다. Program·출력에는 영향이 없습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("새 영상 입력 기본 루프"), isOn: $newVideoLoop)
                Text(L("새로 추가하는 영상(Add Input · Finder 드래그 · API)에 적용됩니다. 이미 있는 입력은 각 타일의 Loop 버튼으로 바꿉니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("안 보이는 입력은 가볍게 (웹 페이지 5 fps, AI 배경 제거 6장에 1번)"), isOn: $lightUnseen)
                Text(L("Program·Preview·오버레이·송출 버스·입력 모니터 창 어디에도 없는 입력만 해당합니다. 그 입력은 MultiView 타일에서 끊겨 보이고, Preview를 거치지 않고 바로 컷하면 첫 순간에 최대 0.2초 전 그림이 나갈 수 있습니다. MultiView를 송출하거나 MultiCorder가 켜져 있으면 쓰지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("방송 안전")) {
                Toggle(L("탤리 규칙 하나로 (레이어·MultiLayout 상자 속 입력도 빨강)"), isOn: Binding(
                    get: { tallyOneRule }, set: { tallyOneRule = $0; TallyRule.set($0) }))
                Text(L("켜면 Program·오버레이에 보이는 레이어, MultiLayout 상자, 가상 입력의 원본도 방송 중(빨강)으로 알리고, 전환 중 들어오는 소스도 MultiView 테두리가 빨강이 됩니다. 끄면(기본) 이전 버전과 같습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("전환 중에 고른 Preview는 전환이 끝난 뒤 적용"), isOn: $previewWaits)
                Text(L("켜면 AUTO, T-bar, 스팅어가 진행되는 동안 고른 Preview가 기다렸다가 전환이 끝나면 들어갑니다. 끄면 지금 들어오는 화면이 그 입력으로 바로 바뀝니다(이전 버전과 같음). ME 1에만 해당합니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("Preview가 비어 있으면 CUT과 T-bar를 무시"), isOn: $emptyPreviewStays)
                Text(L("켜면 빈 Preview로 전환해 Program이 검은 화면이 되는 일을 막습니다. 끄면 검은 화면으로 전환합니다(이전 버전과 같음)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("녹화·송출·검은 화면(FTB) 단축키는 먼저 묻기"), isOn: $asksAirKeys)
                Text(L("켜면(기본) 키보드 단축키로 녹화나 송출을 시작하거나 멈출 때, NDI·OMT·DeckLink 출력을 멈출 때, 검은 화면으로 갈 때 먼저 묻습니다. Return과 Esc는 취소이고, 같은 단축키를 다시 눌러도 실행되지 않습니다. 질문에 답할 때까지 컷 키(Space, 숫자)는 동작하지 않습니다(Space도 취소). 검은 화면에서 돌아올 때와 화면의 버튼, API, Companion, MIDI, X-Touch, 매크로는 이 질문을 하지 않습니다. 매크로나 스크립트를 실행하는 단축키도 묻지 않습니다. 끄면 바로 실행합니다(이전 버전과 같음)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("나가는 화면을 딜레이에서 다른 소스로 바꿀 때 먼저 묻기"), isOn: $asksDelaySource)
                Text(L("켜면(기본) 켜져 있는 출력, Output 2–4, 모니터가 딜레이를 내보내는 동안 딜레이가 없는 소스를 고르면 먼저 묻습니다. API와 Companion 명령은 묻지 않습니다. 끄면 바로 바뀝니다(이전 버전과 같음)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("오디오 출력이 장치 클럭을 따라감"), isOn: $followDeviceClock)
                Text(L("켜면 오디오 장치의 클럭에 맞춰 아주 조금(최대 ±0.5%) 리샘플해서, 긴 방송에서 소리가 밀리거나 끊기는 것을 막습니다. 출력 장치를 다시 시작할 때 적용됩니다. 끄면(기본) 이전 버전과 같습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("FTB가 오디오 장치 출력도 줄이기"), isOn: $ftbDevices)
                Text(L("켜면 USB·Dante 같은 오디오 장치로 나가는 버스 소리도 FTB와 함께 사라집니다. 끄면(기본) 장치 소리는 FTB 중에도 계속 나갑니다. 헤드폰은 항상 그대로입니다. 바로 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("Audio Unit 플러그인 (실험적)"), isOn: Binding(get: { auPlugins }, set: { if !$0, auPlugins, FeatureCenter.refuseOff("auplugins") { return }; auPlugins = $0; AUHost.shared.setEnabled($0) }))
                Text(L("켜면 오디오 채널·버스·Master에 Audio Unit 플러그인을 걸 수 있습니다. 플러그인은 HongMix 밖의 별도 프로세스에서 돌고, 너무 느리거나 멈춘 플러그인은 자동으로 건너뜁니다(소리는 원음으로 계속). 끄면(기본) 플러그인을 쓰지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("HongMix를 켜면 방해 금지 켜기"), isOn: Binding(get: { focus.autoOn }, set: { focus.autoOn = $0 }))
                Toggle(L("HongMix를 끄면 방해 금지 끄기"), isOn: Binding(get: { focus.offOnQuit }, set: { focus.offOnQuit = $0 }))
                HStack {
                    Text(focus.installed ? L("방해 금지 단축어: 승인됨") : L("방해 금지 단축어: 승인 필요"))
                        .foregroundColor(focus.installed ? .secondary : .orange)
                    Spacer()
                    if !focus.installed { Button(L("승인…")) { focus.askApproval() } }
                }
                Text(L("방송 중 전화·문자·알림 창이 키보드, 마우스, Companion 제어를 가져가지 않게 합니다. 끄는 방법: 위쪽 '방해 금지' 버튼, 또는 제어 센터 › 집중 모드."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("실행할 때 시작 전 점검 보기"), isOn: Binding(get: { showCheck }, set: { showCheck = $0; SystemCheck.showAtLaunch = $0 }))
                Toggle(L("시작 전 점검에서 인터넷 속도 측정"), isOn: Binding(get: { SystemCheck.shared.internetCheck },
                                                               set: { SystemCheck.shared.internetCheck = $0; showCheck = showCheck }))
                Text(L("속도 측정과 외부 IP 확인은 Cloudflare 속도 측정 서버에 접속합니다. 핫스팟 연결은 측정하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("업데이트")) {
                Toggle(L("업데이트 확인"), isOn: Binding(get: { updateCheck }, set: { v in
                    updateCheck = v
                    UpdateCheck.enabled = v
                    if v { UpdateCheck.shared.checkIfDue() }
                }))
                Text(L("GitHub에서 최신 버전 번호만 확인합니다. 서버나 계정은 필요 없습니다.") + " "
                     + L("실행할 때마다, 녹화·송출 중이 아닐 때만 확인하고, 결과는 시작 전 점검 창에 보입니다. 인터넷이 끊겨 있으면 다시 연결될 때 한 번 더 확인합니다. 시작 전 점검의 '인터넷 속도 측정'을 끄면 확인하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("새 버전이 있으면 위쪽 막대에 표시"), isOn: $updateBadge).disabled(!updateCheck)
                AboutUpdateHint()
                PreviousVersionRow()
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings › About: credits, contact — and a little secret (click the icon 7 times).
/// Settings › Appearance: skin, hardware look, tiles, compact look, the module column (was in General).
struct AppearanceSettings: View {
    @AppStorage(AppSkin.defaultsKey) private var appSkin = AppSkin.current.rawValue
    @AppStorage(AppLook.key) private var hardwareLook = true
    @AppStorage(AppLook.textureKey) private var metalTexture = false
    @AppStorage(AppLook.tallyHeaderKey) private var tallyHeader = false
    @AppStorage(ReplaySlotChip.tidyKey) private var tidyTiles = false
    @AppStorage(AppLook.compactKey) private var compactLook = false
    @AppStorage(TransitionColumn.clockKey) private var transitionClock = false
    @AppStorage(ModulesLayout.key) private var modulesLayout = false
    @AppStorage("outputsShowSource") private var outputsShowSource = false

    var body: some View {
        Form {
            Section(L("화면 모양")) {
                Picker(L("스킨"), selection: $appSkin) {
                    ForEach(AppSkin.allCases) { skin in Text(skin.title).tag(skin.rawValue) }
                }
                .pickerStyle(.radioGroup)
                .onChange(of: appSkin) { _, _ in AppSkin.reload() }
                Text(L("Monochrome: 흑백 화면에 색은 의미에만 (Program 빨강 · Preview 초록), 상단·하단 바는 유리 재질. 기본: 기존 HongMix 화면 (Output 초록 · Preview 주황)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("하드웨어 모양 (입체 버튼 · 믹서 채널 · 트랜지션 패널)"), isOn: $hardwareLook)
                Text(L("끄면 예전처럼 평평하고 깔끔한 화면입니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("배경에 금속 질감 (브러시드 메탈)"), isOn: $metalTexture)
                    .disabled(!hardwareLook)
                    .padding(.leading, 18)
                Toggle(L("외부 출력 목록에 출력마다 소스 표시"), isOn: $outputsShowSource)
                Text(L("External Outputs 왼쪽 목록에서 이름 뒤에 보내는 그림을 보여 줍니다 (→ Program, → Output 2: Preview, → 3. 카메라)."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("Program · Preview 색은 제목 줄에만 (테두리는 차분한 회색)"), isOn: $tallyHeader)
                    .disabled(appSkin != AppSkin.mono.rawValue)
                Text(L("Black & White 스킨: 모니터 전체를 빨강/초록으로 두르는 대신 제목 줄만 물들이고 아래에 색 선을 긋습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("입력 타일: R 칩은 리플레이 CAM으로 지정된 입력에만, 속성 버튼 표시"), isOn: $tidyTiles)
                Text(L("R 칩은 리플레이 CAM으로 지정된 입력에만 보이고 (지정은 ⚙ 메뉴 › 리플레이 소스), 타일 머리에 속성을 바로 여는 버튼이 생깁니다."))
                Toggle(L("컴팩트 모양"), isOn: $compactLook)
                Text(L("위쪽 상태 줄을 별도 띠 없이 창 배경에 두고, 하드웨어 모양의 오디오 채널을 기본 모양의 크기로 줄이고, 트랜지션 탭을 한 줄로 붙입니다."))
                Toggle(L("모듈 열 (실험적)"), isOn: $modulesLayout.offGuard("modules"))
                Text(L("입력과 오디오 믹서 사이에 빠른 조작 열을 둡니다 (Video Cue · Talent Cue · 스코어보드 · Replay · PTZ), 보기 › 모듈에서 추가합니다. 끄면(기본) 메인 창은 예전 그대로입니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("트랜지션 열 위에 시계 표시"), isOn: $transitionClock)
            }
        }
        .formStyle(.grouped)
    }
}

struct AboutView: View {
    @ViewState private var taps = 0
    @ViewState private var showSecret = false

    var body: some View {
        // Settings window is a fixed 860×520; with the secret note shown the page can be taller,
        // so fall back to scrolling instead of clipping the top/bottom.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 6)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .rotationEffect(.degrees(showSecret ? 360 : 0))
                .animation(.spring(response: 0.6, dampingFraction: 0.6), value: showSecret)
                .onTapGesture {
                    taps += 1
                    if taps >= 7 { showSecret = true; taps = 0 }
                }
            Text("HongMix").font(.system(size: 26, weight: .heavy))
            Text("Version \(AppInfo.version) (\(AppInfo.build)) · Apple Silicon").font(.caption).foregroundColor(.secondary)
            AboutUpdateHint()

            if showSecret {
                VStack(spacing: 6) {
                    Text("You found it.").font(.headline)
                    Text("HongMix was made by Hong Seunghoon for his friends —\nthe people who fill every broadcast with good times.\nThank you for being one of them.")
                        .multilineTextAlignment(.center)
                    Text("나는 방송을 사랑하고, 기술을 사랑합니다.\n당신들의 의견을 존중합니다.")
                        .multilineTextAlignment(.center).padding(.top, 4)
                    Text("I love broadcasting, and I love technology.\nI respect your opinions.")
                        .font(.callout).multilineTextAlignment(.center).foregroundColor(.secondary)
                    Text("— 홍승훈 Hong Seunghoon").font(.caption).foregroundColor(.secondary)
                }
                .padding(12)
                .frame(maxWidth: 460)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.18)))
                .transition(.scale.combined(with: .opacity))
                .onTapGesture { withAnimation { showSecret = false } }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text(L("만든 사람")).foregroundColor(.secondary)
                    Text(L("홍승훈 (Hong Seunghoon) · 대한민국 Korea"))
                }
                GridRow {
                    Text(L("만든 날")).foregroundColor(.secondary)
                    Text("2026-10-28")
                }
                GridRow {
                    Text(L("문의")).foregroundColor(.secondary)
                    // assembled at run time so the address isn't searchable in the public source (spam)
                    let mail = ["honhpd123", "gmail.com"].joined(separator: "@")
                    Link(mail, destination: URL(string: "mailto:" + mail + "?subject=HongMix")!)
                }
                GridRow {
                    Text(L("오픈소스")).foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        Text(String(cString: mc_core_version()))
                        if let u = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "txt") {
                            Button(L("고지 보기")) { NSWorkspace.shared.open(u) }.buttonStyle(.link)
                        }
                    }
                }
            }
            .font(.system(size: 12))

            Spacer(minLength: 4)
            Text("NDI® is a registered trademark of Vizrt NDI AB. Blackmagic Design, DeckLink and Desktop Video are trademarks of Blackmagic Design Pty. Ltd. This product uses FFmpeg libraries under the LGPL v3. Web Browser inputs use the Chromium Embedded Framework (BSD) and Chromium (see CREDITS.html in the app's Resources). vMix is a trademark of StudioCoast Pty Ltd; HongMix is an independent product and is not affiliated with it.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.3), value: showSecret)
    }
}


/// App version from Info.plist (shown in the top bar and About).
enum AppInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
}

extension Notification.Name {
    static let hongMixRateConformChanged = Notification.Name("HongMixRateConformChanged")
}
