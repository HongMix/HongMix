<sub>HongMix 3.0.2 설명서 · [목차](README.md)</sub>

# 13. 외부 제어

HongMix는 HTTP·TCP API로 Companion, Stream Deck, 스크립트 등 외부 컨트롤러와 연결됩니다. 먼저 원격 제어를 켜세요 ([12장](12-web-remote.md#원격-제어-켜기)).

| 방식 | 주소 |
|---|---|
| HTTP Web API | `http://<맥 IP>:8088/api/?Function=Cut` |
| TCP API | 포트 **8099** (`FUNCTION Cut`) |
| 웹 리모트 | `http://<맥 IP>:8088/` |
| 탤리 | `http://<맥 IP>:8088/tally` |

모든 함수와 매개변수는 **[API 함수 목록](../../FUNCTIONS.md)**에 있습니다.

## TCP API (포트 8099)

TCP API는 컨트롤러가 즉시 피드백을 받는 데 쓰는 한 줄 텍스트 프로토콜입니다. 명령은 한 줄에 하나입니다.

| 명령 | 하는 일 |
|---|---|
| `FUNCTION Cut` · `FUNCTION PreviewInput Input=2` | 함수 실행(HTTP와 이름·매개변수가 같음) |
| `XML` · `XMLTEXT vmix/active` | 전체 XML 상태, 또는 그중 값 하나 |
| `TALLY` | 모든 입력의 탤리(0 꺼짐 · 1 프로그램 · 2 프리뷰) |
| `SUBSCRIBE TALLY` · `SUBSCRIBE ACTS` | 탤리·액티베이터가 바뀔 때마다 보냄(`UNSUBSCRIBE`로 중지) |
| `STATE` · `SUBSCRIBE STATE` | JSON 상태 한 줄, 또는 바뀐 부분만 계속 받기 (2.9.5, 아래 참고) |
| `HELLO` | 이 HongMix가 지원하는 것 (2.9.5) |
| `VERSION` · `QUIT` | 버전, 연결 끊기 |

> [!IMPORTANT]
> **비밀번호를 정하면 TCP 8099는 이 맥과 허용한 IP에서만 됩니다.** TCP 클라이언트에는 비밀번호를 물을 수 없기 때문입니다. **설정 › 웹 서버**의 **비밀번호가 있으면 TCP 8099도 이 맥과 허용한 IP에서만**(기본 켜짐)을 끄면 TCP 8099는 비밀번호 없이 **허용**과 **허용할 IP만** 설정만 따릅니다. 단, **설정 › 네트워크 › TCP에도 비밀번호 요구**를 켜면 TCP가 비밀번호를 직접 받으므로 IP 목록이 없어도 접속합니다(위 IP 옵션을 직접 켜 두었다면 목록도 적용됩니다). 예전 버전에서 이미 비밀번호를 쓰던 설정은 그대로 열려 있으니, 이 옵션을 켜는 것을 권합니다. [12장](12-web-remote.md#원격-제어-켜기)을 보세요.

## Bitfocus Companion / Stream Deck

Companion에서는 **HongMix 모듈**(hongmix-switcher)을 씁니다. HongMix의 모든 함수가 액션으로 들어 있고, 탤리·상태·Video Cue 진행률·Talent Cue 타이머가 실시간으로 버튼에 표시됩니다. 입력·큐·장면에 맞춰 버튼(프리셋)도 자동으로 생깁니다.

1. Companion 5.1 이상을 준비합니다. HongMix 모듈은 아직 Companion 기본 목록에 없으므로, HongMix 릴리스의 `hongmix-switcher-<버전>.tgz`를 **Companion › Modules › Import module package**로 가져옵니다.
2. 연결에서 **HongMix**를 추가하고, 맥 IP(같은 맥이면 `127.0.0.1`), 포트 **8088**, 비밀번호(HongMix에 정했다면)를 넣습니다.
3. HongMix에서 원격 제어를 **네트워크의 기기**로 켭니다. **링크만**은 Companion을 막습니다.
4. 프리셋에서 버튼을 끌어다 놓거나, 액션 목록에서 원하는 함수를 고릅니다.

> [!IMPORTANT]
> **HongMix와 같은 맥에서 Companion을 쓰면 모듈 0.7.0이 필요합니다 (3.0.2).** 예전 모듈의 명령은 다른 기기에서 온 것으로 다룹니다. 허용된 폴더 밖의 파일은 열리지 않고, 스트림을 다른 서버 주소로 바꾸면 저장된 스트림 키가 지워집니다.
>
> **0.7.2 (3.0.5):** 연결이 끊기면 스스로 다시 연결하고, 입력 번호가 프로젝트를 따라갑니다. 릴리스의 새 모듈을 설치하세요.
>
> **0.9.1 (3.0.9):** 미리 만든 버튼의 글자가 단어 중간에서 끊기지 않고, 인터컴 번호가 없을 때 `$NA` 대신 OFFLINE이 나옵니다. Macro Panel과 인터컴을 여는 버튼이 눌리고, Clip Studio, Telestrator, 맥 연결을 여는 버튼이 생겼습니다.
>
> **0.9.0 (3.0.8):** Telestrator 기능(클립 추가, 순간 저장, 그림 지우기, 발표자 잠금), `ClipMarker`, `VideoCueReady`가 추가됐습니다. 쓰려면 릴리스에 첨부된 모듈 0.9.0을 설치하세요.
>
> **0.8.0 (3.0.7):** 인터컴(번호별 말하기, 모두에게 말하기, 호출)과 녹화 일시정지 버튼이 추가됐습니다. 새 버튼을 쓰려면 릴리스에 있는 0.8.0 모듈을 설치하세요.

> [!NOTE]
> HongMix의 HTTP·TCP API는 vMix용 도구와도 호환되므로, 예전에 만든 Companion·Stream Deck 버튼은 IP만 바꿔 그대로 씁니다.

## API 예시

```
http://<맥 IP>:8088/api/?Function=PreviewInput&Input=2
http://<맥 IP>:8088/api/?Function=Fade&Duration=1000
http://<맥 IP>:8088/api/?Function=OverlayInput1In&Input=5
http://<맥 IP>:8088/api/?Function=SetText&Input=3&SelectedName=Headline.Text&Value=Hello
http://<맥 IP>:8088/api/?Function=LayerPreset&Input=4&Value=1,Interview
http://<맥 IP>:8088/api/?Function=OpenWindow&Value=replay
http://<맥 IP>:8088/api/?Function=ShowInputProperties&Input=2&Value=3
```

함수 없이 `/api/`를 부르면 XML 상태를 돌려줍니다. SRT 입력마다 `<inputSrtStats>`, 그리고 `<hmVideoCue>`, `<hmMultiLayout>`, `<hmOutputs>`, HyperDeck·Videohub 상태가 들어 있습니다. 직접 만든 스크립트에서 읽을 수 있습니다. Companion HongMix 모듈은 더 가벼운 상태 푸시(아래)를 씁니다.

이 주소를 브라우저 주소창이나 즐겨찾기로 여는 것은 3.0.2부터 기본으로 막혀 있습니다. 쓰려면 **설정 › 웹 서버 › 브라우저 주소창·즐겨찾기로 보낸 명령 허용**을 켜세요.

> [!NOTE]
> **포맷 문자열** API·Companion·웹 리모트의 `format`은 예전처럼 `"1080p 50"`입니다(2.8.9에서 잠깐 공백 없이 바뀌었다가 2.9.0에서 되돌림). 새 필드 `formatLabel`(`"1080p50"`)과 `scan`(`"p"` 또는 `"i"`)을 함께 줍니다.

## HongMix 전용 함수 (주요)

| 도구 | 함수 |
|---|---|
| 레이어·위치 | `SetFitMode`, `SetZoomX` / `SetZoomY`, `LayerLayout`, `SetLayer`, `LayerPreset` / `LayerPresetSave`, `SetLUT` |
| 출력 | `SetOutputSource` (Value=출력,소스: `Program`, `Clean`, `Preview`, `Output2`–`Output4`, `MultiView`, 입력), `SetOutputOverlays`, `SetOutputOrientation`, `SetOutputCrop`, `SetRecordingFormat`, `SetDelay` / `DelayDump` |
| Video Cue | `VideoCueGo`, `VideoCueStop`, `VideoCuePanic`, `VideoCueNext`, `VideoCuePrevious`, `VideoCueSelect`, `VideoCueAdd`, `VideoCueFrame` |
| MultiLayouts | `MultiLayoutScene`, `MultiLayoutNext` / `MultiLayoutPrevious`, `MultiLayoutBoxInput`, `MultiLayoutBoxOn` / `MultiLayoutBoxOff` |
| HyperDeck | `HyperDeckPlay`, `HyperDeckRecordAll`, `HyperDeckStopAll` 등. `Device=`(번호나 이름) 또는 `Input=`으로 장비 지정, 없으면 1번 |
| Videohub | `VideohubRoute` (Value=출력,입력), `VideohubSetInputLabel`, `VideohubSetOutputLabel`, `Device=` |
| Teleprompter | `PrompterPlayPause`, `PrompterFaster`, `PrompterSlower` 등 |
| Remote Studio | `RemoteStudioConnect`, `RemoteStudioDisconnect`, `RemoteStudioToggle` |
| Scripts | `ScriptStart` (Value=이름), `ScriptStop`, `ScriptStopAll` |
| 스코어보드 | `ScoreboardScore`, `ScoreboardPeriod`, `ScoreboardClock`, `ScoreboardReset` |
| 기능 켜기 (3.0.1) | `FeaturesWindow` (기능 켜기 창 열기), `FeatureOn` (Value=기능 id, 켜기만), `FeatureOpen` (Value=기능 id, 켜고 창 열기). 끄는 API는 없습니다 |
| 그 밖 | `RundownNext`, `ClockStart` / `ClockStop` / `ClockReset`, `OpenWindow` / `CloseWindow`, `ShowInputProperties`, `AddInput` (Value=`TestSignal`, `VideoCue`, `MultiLayout` …), 오디오 `SetBusSend`·`PluginOn`·`AudioPlugin*`·더킹 함수 |

정확한 매개변수는 [API 함수 목록](../../FUNCTIONS.md)을 보세요.

### 기능 켜기 API (3.0.1)

예: `/api/?Function=FeatureOpen&Value=hyperdeck`. `/api/state`의 `features`에 기능마다 `{id, name, on, locked, window, experimental}`가 있어 켜짐·잠김을 읽을 수 있습니다.

실험실(실험적) 기능은 기능 켜기 창에서 한 번 켜서 질문에 답한 뒤에만 API로 켤 수 있습니다 (그 전에는 `experimental` 답). API로 연 창은 지금 쓰는 창의 키보드를 빼앗지 않습니다.

기능 id: `audiomixer`, `audioplayer`, `audiomatrix`, `avsync`, `ptz`, `virtualptz`, `ccu`, `colormatch`, `replay`, `titledesk`, `rundown`, `datasources`, `prompter`, `talentcue`, `videocue`, `scripts`, `stingers`, `multilayouts`, `me2`, `hyperdeck`, `videohub`, `remoteguests`, `remotestudio`, `auxmatrix`, `toolsmenu`, `toolviewer`, `scopes`, `multiview`, `statistics`, `backstage`, `modules`, `auplugins`, `dlscheduled`, `dlhotplug`, `ndiuyvy`, `framesync`, `singlegpuwait`, `ownclock`, `lipsynccapture`, `adaptivejitter`, `chromiumoop`

Companion 모듈 **0.6.2**에는 이 함수의 액션, 피드백 **Feature on**(초록)과 **Feature in use (locked)**(주황), 프리셋 페이지 **Turn On Features**(기능마다 버튼 하나와 창 열기 버튼)가 있습니다. **새 프로젝트** API·Companion 액션은 없습니다.

## Scripts

<img src="../../screenshots/2.8.1/04-scripts-ko.png" width="640" alt="Scripts">

**윈도우 › Scripts**. 여러 동작을 이름 붙인 한 묶음으로 만들어 버튼 하나로 실행합니다.

1. **스크립트 추가**를 누르고 이름을 붙입니다.
2. 한 줄에 API 함수 하나(`Function=Cut&Input=1`), 기다리기는 `Sleep 1000`(밀리초). `'`, `//`, `#`로 시작하는 줄은 메모입니다.
3. **실행**으로 시험합니다. 실행 중인 스크립트는 **중지**, 전체는 **모두 중지**.
4. 단축키·MIDI·Companion·트리거에서 `ScriptStart` (Value = 이름)로 시작합니다.

```
# 오프닝
Function=OverlayInput1Out
Function=Fade&Input=오프닝 영상&Duration=1000
Sleep 12000
Function=Fade&Input=카메라 1&Duration=500
Function=OverlayInput2In&Input=이름 자막
```

> [!TIP]
> **이럴 때 쓰세요** 오프닝·클로징처럼 매번 같은 순서로 여러 버튼을 눌러야 할 때. Stream Deck 버튼 하나에 `ScriptStart`를 걸어 두면 실수가 줄어듭니다.

## 매크로 패널

<img src="../../screenshots/3.0.2/macro-panel-ko.png" width="640" alt="매크로 패널">

**윈도우 › Macro Panel** (3.0.2). 직접 만드는 버튼판입니다. Stream Deck 같은 화면이 HongMix 안에 있다고 보면 됩니다. 장비나 Companion이 없어도 되고, 버튼 하나로 여러 동작을 차례로 실행합니다.

1. **편집**을 누릅니다. 준비된 버튼(전환, 입력, 오버레이, 녹화·송출 …)을 넣거나 빈 칸을 클릭해 직접 만듭니다.
2. 버튼 편집에서 텍스트, 아이콘, 그림, 색을 고르고 동작을 더합니다. 검색하면 HongMix의 모든 기능이 나옵니다. **먼저 기다리기**로 동작 앞에 쉬는 시간을 넣습니다.
3. 버튼마다 동작이 세 가지입니다: **누를 때**, **길게 누를 때**(0.5초 이상), **손 뗄 때**. 카메라라면 누를 때 = 움직이기 시작, 손 뗄 때 = 정지로 씁니다.
4. **완료**를 누릅니다. 편집 중에는 버튼을 눌러도 실행되지 않습니다.

- **불빛**: 첫 동작에 맞춰 버튼이 스스로 켜집니다(Program 빨강, Preview 초록, 녹화 중 빨강 …). 조건을 직접 더할 수도 있습니다.
- **실시간 값**: `{rec}`처럼 적으면 녹화 시간이 나옵니다. **실시간 값 넣기**에 모두 있습니다.
- 페이지는 50개까지, 한 페이지에 16 × 10칸까지입니다. 버튼은 프로젝트에 저장됩니다. **… › 내보내기**와 **페이지 불러오기**로 다른 프로젝트에 옮깁니다.
- **모두 정지**는 아직 기다리는 동작을 모두 멈춥니다.
- 메인 창 아래쪽의 한 칸으로 넣을 수도 있습니다.

> [!IMPORTANT]
> **녹화와 송출은 길게 눌러야 멈춥니다.** 준비된 REC, STREAM, 리플레이 REC 버튼은 짧게 누르면 시작합니다. 멈추려면 0.5초 누르고 있어야 해서, 실수로 한 번 건드려도 방송이 끝나지 않습니다. 직접 만들 때도 정지 동작은 **길게**에 넣으세요.

- **다른 기기에서 누르기**(다른 컴퓨터의 Companion, 탤리 태블릿 …)는 **… › 다른 기기에서 누르기 허용**을 켜야 됩니다. 버튼의 동작이 이 맥의 권한으로 실행되기 때문입니다. 같은 맥의 Companion은 모듈 0.7.0으로 바로 됩니다.
- API: `MacroPress`, `MacroHold`, `MacroPanelOn` / `MacroPanelOff`, `MacroPage`, `MacroStopAll`.
- 프로젝트를 HongMix 3.0.1 이하에서 저장하면 매크로 패널 버튼이 사라집니다. 먼저 사본을 만들어 두세요.

## MIDI

**설정 › MIDI**:
- **MIDI 사용**을 켜고 **MIDI 포트**를 고릅니다.
- **MIDI 매핑**: 아래에서 기능을 고르고 **학습**을 누른 뒤 컨트롤러를 움직이면 연결됩니다. 페이더·노브에 T-바나 볼륨 기능을 고르면 값이 컨트롤을 따라갑니다(값은 비워 두기).
- **템플릿 적용**: 자주 쓰는 컨트롤러(nanoKONTROL2 등) 기본 배치.
- **LED 탤리**: Program = 빨강, Preview = 초록. nanoKONTROL2는 KORG KONTROL Editor에서 LED Mode를 External로.
- **Mackie Control (Behringer X-Touch)**: [7장](07-audio-mixer.md#x-touch--mackie-control) 참고.

방송 전에 모든 할당을 시험하세요.


## HongMix Companion 모듈 0.6.0 (3.0.0)

Bitfocus Companion용 HongMix 모듈입니다. HongMix의 모든 기능을 버튼으로 쓰고, 버튼 색과 글자는 HongMix가 실시간으로 보내 줍니다.

**순서대로**
1. Companion 5.1 이상이 필요합니다. HongMix 릴리스 페이지에서 모듈 `.tgz`를 받고, Companion › **Modules › Import module package**로 넣습니다.
2. Companion에서 **HongMix** 연결을 추가합니다: Mac의 IP (같은 Mac이면 `127.0.0.1`), 포트 **8088**, HongMix 원격 제어에 암호가 있으면 암호. HongMix 원격 제어는 **네트워크의 장치**를 허용해야 합니다.
3. Companion의 **Presets**를 열고 만들어진 버튼을 페이지로 끌어 놓습니다. 그룹마다 한 페이지를 1분 안에 만들 수 있습니다.
   - **Switching, Inputs, Overlays, Outputs**: CUT, AUTO, FTB, 입력을 Preview로, 오버레이 1–4, 녹화, 송출.
   - **ME 2** (버튼 32개): ME 2 Preview 입력 1–16, ME 2 키, 두 ME와 Master.
   - **CCU Select / Exposure / White & Paint / Tools**: 카메라를 고르고 아이리스, 게인, 셔터, ND, 화이트 밸런스, 페인트, 컬러 바, CALL. 카메라에 없는 조정은 버튼이 회색이 됩니다.
   - **Virtual PTZ**: 가상 PTZ마다 Preview로(빨강 = 방송 중), 따라가기 켜기/끄기(노랑), 고르기(주황). 고른 가상 PTZ용으로 팬·틸트·줌, 사람 A–D 따라가기(초록), 프리셋 1–4.
   - **Data**: 이전 / 다음 줄, 새로 고침(주황 = 오래됨), 방송 중 고정(빨강).
   - Video Cue, MultiLayouts, Talent Cue, PTZ.
4. 그 밖의 기능은 API 함수 이름의 액션을 넣습니다 (예: **VirtualPTZFollowFace**). 입력 칸은 형식에 맞게(목록, 숫자) 나옵니다.

### 인터컴과 녹화 일시 정지 버튼 (3.0.7)

Companion의 **Presets › Intercom**에서 끌어 놓습니다. 버튼은 이름이 아니라 **번호**로 움직이므로, 이름을 바꿔도 그대로 쓸 수 있습니다.

| 버튼 색과 글자 | 뜻 |
|---|---|
| 파랑, `TALK` | 그 번호에게 말하는 중 |
| 빨강 / 초록 | 그 번호가 방송 중 / 다음 |
| 노랑 깜빡임, `CALLING` | 그 번호가 호출 중. 누르면 응답합니다 |
| 어두움, `OFFLINE` | 연결되지 않음 |
| `SPEAKS`, `ON AIR`, `NEXT`, `MIC OFF`, `READY` | 말하는 중, 방송 중, 다음, 마이크 꺼짐, 준비됨 |

- **Hold to talk**: 누르는 동안만 말합니다. Companion이나 네트워크가 끊기면 3초 안에 저절로 꺼집니다. **Talk on / off**는 다시 누를 때까지 켜 둡니다.
- 그 밖에: 모두·감독에게 말하기와 호출, 응답, 호출 지우기, 듣기, 소리 크기, 내 마이크, 소리 모두 끄기, 폰 화면 보내기, 인터컴 창 열기.
- 변수 예: `$(hongmix:intercom_2_name)`, `$(hongmix:intercom_2_status)`, `$(hongmix:intercom_2_ping)`, `$(hongmix:intercom_talking_to)`, `$(hongmix:intercom_calls)`.
- 직접 만드는 도구는 누르는 동안 `IntercomTalkHold`를 1초마다 보내고, 뗄 때 `IntercomTalkOff`를 보내세요. 다른 컴퓨터에서 말하기를 켜려면 HongMix 원격 제어에 비밀번호가 있어야 합니다.

**Presets › Recording Pause**: 녹화를 모두 멈추기·이어서 하기, MultiCorder 입력 하나만 멈추기. 주황 `PAUSED`는 모두 쉬는 중, 노랑은 일부만 쉬는 중입니다.

**어떻게 동작하나**
- 버튼은 HongMix HTTP API(`/api/?Function=…`)를 부릅니다. 액션 목록은 HongMix의 `docs/api/functions.json`에서 만들어서, API 함수마다 버튼이 있습니다.
- 색과 글자는 `ws://…:8088/api/ws`로 실시간으로 옵니다. 처음에 전체 상태를 한 번 보내고, 그 뒤에는 바뀐 것만 보냅니다. 연결이 끊기면 1–10초 안에 다시 붙고, 그동안은 주기적으로 물어봅니다.
- 버튼에 넣을 수 있는 변수 예: `$(hongmix:vptz_selected_name)`, `$(hongmix:vptz_3_status)` (`AUTO B` 또는 `2.0x`), `$(hongmix:ccu_iris)`, `$(hongmix:data_1_name)`.

**옵션과 기본값**
- **Dangerous on air**: 방송을 흔들 수 있는 기능(송출 중지, 입력 닫기 …)은 그 버튼에서 이 칸을 체크해야만 실행됩니다. 기본은 꺼짐.
- **Polling only** (연결 설정): 꺼짐. 예전 HongMix에서 씁니다.
- 어떤 값이든 피드백으로: **Any state value** (`/api/state`의 경로), **Input: a state field is on**.

**자주 하는 실수**
- *버튼이 안 먹고 로그에 "marked dangerous on air"가 떠요.* 정말 필요하면 그 버튼에서 **Dangerous on air**를 체크하세요.
- *피드백이 안 와요.* 암호를 확인하고, 원격 제어가 네트워크 장치를 허용하는지 보세요 (**링크만**이면 안 됨).
- *가상 PTZ·CCU 버튼이 안 먹어요.* 버튼에 카메라/입력을 안 정하면 HongMix에서 고른 것에 적용됩니다. 먼저 고르거나, 버튼 옵션에서 정하세요.
- *Data 버튼이 다른 소스를 움직여요.* 프리셋은 데이터 소스 1을 씁니다. 버튼 액션에서 이름을 바꾸세요.
- *모듈을 바꿨는데 버튼이 그대로예요.* 프리셋은 템플릿이라 놓은 버튼도 새 기능을 받습니다. 0.3.0 전에 만든 버튼만 다시 끌어 놓으세요.

> [!WARNING]
> **실험적 (모듈 설치와 실시간 피드백) — 실장비 확인 전, GitHub 이슈로 알려 주세요.**

---

[← 12. 웹 리모트와 웹 서버](12-web-remote.md) · [목차](README.md) · [14. HyperDeck과 Videohub →](14-hyperdeck-videohub.md)

## TCP 로그인과 토큰 (2.9.4)
**설정 › 네트워크 › TCP에도 비밀번호 요구**를 켜면 TCP 8099 클라이언트는 첫 줄에 `AUTH <비밀번호 또는 토큰>`을 보내야 합니다 (응답 `AUTH OK` / `AUTH ER`). 10초 안에 보내지 않거나 다른 명령을 먼저 보내면 연결을 끊습니다. 1분에 5번 틀리면 그 기기는 1분 기다립니다. 이 맥도 예외가 아닙니다. 또 모든 기기를 합쳐 1분에 60번 틀리면 그 1분 동안 다른 기기는 시도할 수 없습니다. 이 맥, 전에 로그인한 기기, 목록에 적은 IP는 예외입니다.
**TCP 토큰**은 비밀번호 대신 씁니다. "전환만" 토큰은 컷·전환·스팅어·오버레이·볼륨·음소거·런다운 다음/이전만 되고, 파일·설정·출력 시작/정지는 `FUNCTION ER Not allowed with this token`으로 거절됩니다. "전체"는 비밀번호와 같습니다. 토큰은 만들 때 한 번만 전체가 보이니 복사해 두세요.
- 주의: AUTH를 보내지 못하는 TCP 도구는 접속할 수 없습니다. 켜기 전에 쓰는 도구를 확인하세요. Companion HongMix 모듈은 HTTP라 상관없습니다. 끄면 예전처럼 로그인 없이 됩니다.

## 상태 API와 실시간 푸시 (2.9.5)
Companion 모듈이나 직접 만든 도구가 HongMix 상태를 한 번에 읽고, 바뀐 것만 받을 수 있습니다. 인증은 기존과 같습니다 (HTTP는 웹/HTTP 비밀번호, TCP는 AUTH).

| 주소 / 명령 | 내용 |
|---|---|
| `GET /api/state` · TCP `STATE` | 전체 상태 JSON. `/companion.json`의 모든 항목 + 입력 키·레벨(dBFS)·출력과 오류·버스·HyperDeck·Videohub·전환·스팅어 |
| `GET /api/info` · TCP `HELLO` | 앱 버전, `apiVersion`(지금 `"1"`), 지원 기능 목록 |
| `GET /api/ping-bg` | (3.0.0) 메인 스레드 밖에서 답합니다: `mainHangs`의 `count`, `longestMs`, `mainLagMs`, `hungNow`. "메인 스레드 멈춤"과 "느림"을 구분합니다. `/api/state`에도 `mainHangs`(`count`, `longestMs`)가 있습니다. UI 멈춤(2초 응답 없음)마다 Incidents 폴더에 모든 스레드의 스택이 남습니다 |
| TCP `SUBSCRIBE STATE` | 처음에 `STATE FULL {…}` 한 줄, 그다음 바뀐 경로만 `STATE PATCH {"inputs.2.muted":true}` (초당 최대 15번, 레벨은 10번). 지워진 경로는 `null` |
| `ws://<맥 IP>:8088/api/ws` | 같은 내용을 WebSocket으로 (`{"state":…}` 다음 `{"patch":…}`). 비밀번호가 있으면 Basic 인증 또는 `X-HongMix-Key` 헤더. "링크만" 모드에서는 열리지 않음 |

- 함수 목록은 기계가 읽을 수 있게 `docs/api/functions.json`에 매개변수 형식(`args`), 분류(`category`, Companion 묶음), 결과가 보이는 상태 경로(`state`), `safe`(`false` = 방송 중 위험: 입력 삭제·초기화·지우기 등, 모듈이 먼저 묻기)를 담았습니다.
- `/companion.json`과 XML 상태는 예전과 똑같습니다. 같은 값을 한곳에서 만들어 서로 어긋나지 않습니다.
- 아무도 구독하지 않으면 푸시는 전혀 돌지 않습니다.
