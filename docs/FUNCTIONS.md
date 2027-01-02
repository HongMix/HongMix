# HongMix 제어 함수 설명서

> English: [FUNCTIONS.en.md](FUNCTIONS.en.md) · 이 파일은 `scripts/gen-functions.py`가 `docs/api/functions.json`에서 만듭니다. 직접 고치지 말고 JSON을 고친 뒤 스크립트를 실행하세요.

HongMix는 HTTP(`http://<IP>:8088/api/?Function=이름&Input=…&Value=…`)와 TCP 8099(`FUNCTION 이름 Input=…&Value=…`)로 제어합니다. 함수 이름과 파라미터 이름(Input, Value, Duration, SelectedName, SelectedIndex)은 널리 쓰이는 스위처 Web/TCP API 형식을 따르므로, 그 형식에 맞춘 Companion·Stream Deck 버튼과 스크립트를 IP만 바꿔서 쓸 수 있습니다. 같은 맥에서는 `localhost`를 씁니다. 웹 페이지(웹 리모트, 탤리 등)는 [설명서 13장](manual/ko/13-external-control.md)을 보세요.

**공통 규칙**

- 함수 이름은 대소문자를 가리지 않습니다 (`cut` = `Cut`).
- `Input`에는 입력 번호(1부터), 입력 이름, 또는 key(UUID)를 넣을 수 있습니다.
- 표의 `[ ]`는 생략할 수 있는 파라미터입니다. 함수 이름의 `1–8`은 번호 하나, `[A–G]`는 글자 하나를 뜻합니다 (예: `OverlayInput3In`, `BusCAudio`). `A/B`는 그중 하나입니다.
- <sup>HM</sup> 표시는 HongMix가 더한 함수입니다 (공통 형식에는 없음).
- 다른 기기에서 부를 때: 파일을 읽는 주소(BrowserNavigate, DataSourceAdd)는 http(s)만, Snapshot 파일은 `~/Pictures/HongMix` 안의 이름만 받습니다. 시험용 함수 중 일부는 이 맥에서만 부를 수 있습니다 (맨 아래 부록).

**응답**

- 성공: HTTP는 `Function completed successfully.`, TCP는 `FUNCTION OK 이름`.
- 실패: HTTP는 500과 메시지, TCP는 `FUNCTION ER 메시지`.
- 일부러 구현하지 않은 함수는 `Not supported in HongMix: 이름`, 없는 함수는 `Function not found: 이름`으로 답합니다.
- `Function` 없이 `/api`를 열면 상태 XML을 돌려줍니다.

**상태 XML**

상태 XML에는 SRT 입력마다 `<inputSrtStats>`가 들어갑니다. `number`, `connected`, `mode`, `rttMs`, `lossPercent`, `lost`, `retransmitted`, `dropped`, `recentDrops`, `rateMbps`, `bufferMs`, `latencyMs`, `recommendedLatencyMs` 속성을 제공하며 상대 주소와 암호는 노출하지 않습니다.

HongMix가 더하는 블록: `<hmVideoCue>`(큐 목록·선택·재생 중), `<hmMultiLayout>`(장면·상자), `<hmOutputs>`(모든 출력과 소스), `<dataSources>`, `<schedule>`, `<hmCaptions>`, `<hmReplay>`, `<hmReplayDelay>`(채널 A·B 단순 지연), 그리고 옵션을 켜면 HyperDeck·Videohub 상태.

**TCP 8099 명령**

| 명령 | 응답 |
|---|---|
| `FUNCTION 이름 쿼리` | `FUNCTION OK 이름` / `FUNCTION ER 메시지` |
| `XML` | `XML <바이트 수>` 다음에 XML 본문 |
| `XMLTEXT vmix/inputs/input[1]/@title` | `XMLTEXT OK 값` |
| `TALLY` | `TALLY OK 0121…` (입력마다 한 자리: 0 꺼짐, 1 Output, 2 Preview) |
| `SUBSCRIBE TALLY` / `SUBSCRIBE ACTS` (`UNSUBSCRIBE`) | 변경이 생길 때마다 TALLY 또는 ACTS 줄을 보냄 |
| `ACTS Input 1` | `ACTS OK Input 1 1` |
| `QUIT` | 연결 종료 |

## 함수 수

| 범주 | 항목 | 부를 수 있는 이름 | 그중 HongMix 전용 |
|---|---:|---:|---:|
| [전환 (Transition)](#전환-transition) | 14 | 38 | 5 |
| [오버레이 (Overlay)](#오버레이-overlay) | 6 | 49 | 0 |
| [출력 · 녹화 (Output & Recording)](#출력--녹화-output--recording) | 34 | 36 | 21 |
| [송출 (Streaming)](#송출-streaming) | 11 | 11 | 4 |
| [오디오 (Audio)](#오디오-audio) | 39 | 41 | 14 |
| [오디오 버스 (Audio Bus)](#오디오-버스-audio-bus) | 24 | 85 | 6 |
| [입력 (Input)](#입력-input) | 39 | 53 | 24 |
| [레이어 · 위치 (Input Layers & Position)](#레이어--위치-input-layers--position) | 22 | 31 | 11 |
| [타이틀 · 데이터 · 시계 · 자막 (Titles & Data)](#타이틀--데이터--시계--자막-titles--data) | 84 | 86 | 54 |
| [목록 · 미디어 · Video Cue (Lists & Media)](#목록--미디어--video-cue-lists--media) | 58 | 59 | 29 |
| [웹 브라우저 (Browser)](#웹-브라우저-browser) | 9 | 9 | 1 |
| [NDI / SRT / OMT](#ndi--srt--omt) | 4 | 4 | 2 |
| [멀티뷰 · 모니터 · MultiLayout (MultiView)](#멀티뷰--모니터--multilayout-multiview) | 15 | 17 | 12 |
| [ME 2 · Master Overlay](#me-2--master-overlay) | 10 | 21 | 21 |
| [리플레이 (Replay)](#리플레이-replay) | 45 | 58 | 14 |
| [Talent Cue · 프롬프터 (Talent/Prompter)](#talent-cue--프롬프터-talentprompter) | 20 | 20 | 20 |
| [스코어보드 (Scoreboard)](#스코어보드-scoreboard) | 4 | 4 | 4 |
| [런다운 · 예약 · 스크립트 (Rundown & Schedule)](#런다운--예약--스크립트-rundown--schedule) | 15 | 15 | 12 |
| [창 · 화면 (Windows & UI)](#창--화면-windows--ui) | 22 | 23 | 23 |
| [원격 게스트 · Remote Studio · 장비 (PTZ, HyperDeck, Videohub, MIDI)](#원격-게스트--remote-studio--장비-ptz-hyperdeck-videohub-midi) | 106 | 115 | 93 |
| [시험용 함수 (Test hooks)](#부록-시험용-함수-test-hooks) | 76 | 76 | 76 |
| **합계** | **657** | **851** | **446** |

## 전환 (Transition)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Cut` | [Input] | Preview를 Output으로 바로 전환합니다. Input을 주면 그 입력을 먼저 Preview에 올립니다. |
| `Fade / Merge / Wipe / Slide / Fly / CrossZoom / Zoom` | [Input], [Duration=ms] | 해당 효과로 Preview를 Output으로 전환합니다. Input을 주면 먼저 Preview에 올리고, Duration을 생략하면 기본 전환 시간을 씁니다. |
| `QuickPlay` | Input | 입력을 Preview에 올린 뒤 1번 전환 버튼으로 Output에 보냅니다. 이미 Output이면 아무것도 하지 않습니다. |
| `CutDirect`<br>같은 함수: `ActiveInput` | Input | Preview를 거치지 않고 입력을 바로 Output으로 보냅니다. |
| `PreviewInput` | Input | 입력을 Preview에 올립니다. |
| `PreviewInputNext` |  | 다음 번호의 입력을 Preview에 올립니다. 끝에서는 첫 입력으로 돌아갑니다. |
| `PreviewInputPrevious` |  | 이전 번호의 입력을 Preview에 올립니다. 처음에서는 마지막 입력으로 돌아갑니다. |
| `Transition1–4` | [Input] | 전환 버튼 1~4를 그 효과와 시간으로 실행합니다. Input을 주면 먼저 Preview에 올립니다. |
| `SetTransitionEffect1–4` | Value=Fade\|Merge\|Wipe\|Slide\|Fly\|CrossZoom\|Zoom\|FadeToBlack | 전환 버튼 1~4의 효과를 바꿉니다 (FadeToBlack은 검은 화면을 거치는 전환입니다). |
| `SetTransitionDuration1–4` | Value=ms | 전환 버튼 1~4의 시간을 바꿉니다. |
| `Stinger1–4` | [Input] | 해당 Stinger 미디어를 위에 재생하면서 컷 지점에서 전환합니다 (Stinger 1–4, Stinger 설정이나 SetStinger1–4로 지정). |
| `SetStinger` <sup>HM</sup><br>같은 함수: `SetStinger1–4` | Input=media input, [Value=cut point ms] | Stinger 1의 미디어 입력과 (선택) 컷 지점을 정합니다. SetStinger2~4는 Stinger 2~4를 정합니다. |
| `SetFader` | Value=0–255 | T-바 위치를 정합니다. 255에 닿으면 전환이 끝납니다. |
| `FadeToBlack`<br>같은 함수: `FTB` |  | 블랙 페이드를 켜고 끕니다. |

## 오버레이 (Overlay)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `OverlayInput1–8`<br>같은 함수: `OverlayInput1–8Zoom` | Input | 오버레이 채널 1~8에서 입력을 토글합니다 (없으면 넣고, 있으면 뺍니다). …Zoom도 같은 동작이며 줌 애니메이션은 없습니다. |
| `OverlayInput1–8In` | Input | 오버레이 채널 1~8에 입력을 넣습니다. |
| `OverlayInput1–8Out` |  | 오버레이 채널 1~8을 전환 효과로 뺍니다. |
| `OverlayInput1–8Off` |  | 오버레이 채널 1~8을 전환 없이 즉시 뺍니다. |
| `OverlayInput1–8Last` |  | 그 채널에 마지막으로 올렸던 입력을 다시 넣습니다. |
| `OverlayInputAllOff` |  | 오버레이 8개 채널을 모두 뺍니다. |

## 출력 · 녹화 (Output & Recording)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `StartRecording` |  | 모든 녹화 출력을 시작합니다. |
| `StopRecording` |  | 모든 녹화 출력을 멈춥니다. |
| `StartStopRecording` |  | 녹화를 시작하고, 하나라도 녹화 중이면 멈춥니다. |
| `PauseRecording` <sup>HM</sup> |  | 진행 중인 녹화를 모두 잠시 멈춥니다. 쉬는 동안은 파일에 담기지 않습니다. |
| `ResumeRecording` <sup>HM</sup> |  | 쉬고 있는 녹화를 모두 같은 파일에 이어서 녹화합니다. |
| `PauseResumeRecording` <sup>HM</sup> |  | 녹화를 잠시 멈추고, 모두 쉬고 있으면 이어서 녹화합니다. |
| `StartExternal` |  | NDI·OMT·DeckLink 출력을 켭니다. |
| `StopExternal` |  | NDI·OMT·DeckLink 출력을 끕니다. |
| `StartStopExternal` |  | NDI·OMT·DeckLink 출력을 함께 켜고 끕니다. |
| `StartMultiCorder` |  | MultiCorder 체크된 입력의 ISO 녹화를 시작합니다. |
| `StopMultiCorder` |  | MultiCorder 녹화를 멈춥니다. |
| `StartStopMultiCorder` |  | MultiCorder 녹화를 켜고 끕니다. |
| `PauseMultiCorder` <sup>HM</sup> | [Input] | MultiCorder 녹화를 잠시 멈춥니다. Input을 주면 그 입력의 녹화만 멈춥니다. |
| `ResumeMultiCorder` <sup>HM</sup> | [Input] | MultiCorder를 같은 파일에 이어서 녹화합니다. Input을 주면 그 입력만 이어 갑니다. |
| `PauseResumeMultiCorder` <sup>HM</sup> | [Input] | MultiCorder 녹화를 잠시 멈추고, 모두 쉬고 있으면 이어서 녹화합니다. Input을 주면 그 입력만 바꿉니다. |
| `SetMultiCorder` <sup>HM</sup> | Input, Value=On\|Off | 입력의 'MultiCorder 녹화' 체크를 켜거나 끕니다 (Off가 아니면 켭니다). 다음 시작부터 적용됩니다. |
| `SetOutput2–4` | Value=Output\|Preview\|Clean\|MultiView\|Input, [Input] | Output 2~4의 소스를 정합니다. Input을 고르거나 Input=을 함께 주면 그 입력을 보냅니다. |
| `SetOutputSource` <sup>HM</sup> | Value=output,source | 출력 하나의 소스를 정합니다: Output/Output2~4, Preview, Clean, MultiView, MultiView2… 또는 이름, 입력(이름·번호 또는 Input=). |
| `SetOutputOverlays` <sup>HM</sup> | Value=output[,overlay,…] | Program을 내보내는 출력에서 적은 오버레이(1~8)를 뺍니다. 목록이 없으면 모든 오버레이를 보냅니다. |
| `SetOutputOrientation` <sup>HM</sup> | Value=output,0\|90\|180\|270[,h][,v] | 출력을 회전하고, h·v를 주면 좌우·상하로 뒤집습니다. 다음 시작부터 적용됩니다. |
| `SetOutputCrop` <sup>HM</sup> | Value=output,left\|center\|right\|0–1 | 9:16·1:1 출력의 자르는 위치를 송출 중에 옮깁니다. |
| `SetOutputExternal2` | Value=Output\|Output2–4 | 두 번째 NDI/OMT/DeckLink 출력이 보낼 Output 버스를 정합니다. |
| `SetCanvas` <sup>HM</sup> | Value=WxH[@num/den] | 프로젝트 해상도와 프레임레이트(1~120)를 바꿉니다 (예: 1080x1920, 1920x1080@50/1). 모든 출력이 꺼져 있어야 합니다. |
| `SetRecordingFormat` <sup>HM</sup> | Value=[recording name,]Project\|1080p\|720p50… | 녹화별 해상도(프로젝트보다 작게)와 프레임레이트(같게·절반)를 정합니다. 다음 시작부터 적용됩니다. |
| `SetRecordAudioTracks` <sup>HM</sup> | Value=bus letters, e.g. AB (empty = off) | 모든 녹화에 적은 버스를 추가 오디오 트랙으로 넣습니다 (빈 값 = 끔). 녹화가 하나라도 실행 중이면 거절합니다. |
| `SetRecordBackup` <sup>HM</sup> | Value=folder (empty = off) | 모든 녹화 출력의 백업 녹화 폴더를 정합니다 (빈 값 = 끔). 다음 시작부터 적용됩니다. |
| `SetRecordSpill` <sup>HM</sup> | Value=on\|off[,folder] | 주 디스크가 가득 차면 다른 디스크에서 이어서 녹화합니다. 다음 시작부터 적용됩니다. |
| `RecordDiskWarning` <sup>HM</sup> | Value=10\|30\|60\|0 | 남은 녹화 시간이 그 분 수보다 적어지면 경고합니다 (0 = 끔). |
| `RecordPauseReminder` <sup>HM</sup> | Value=5\|10\|20\|30\|60\|0 | 녹화가 이 시간(분)만큼 쉬고 있으면 한 번 알립니다 (0 = 안 함). |
| `SetDelay` <sup>HM</sup> | Value=seconds | 모든 송출·녹화 출력의 방송 지연을 정합니다 (최대 6시간). 다음 시작부터 적용됩니다. |
| `DelayDump` <sup>HM</sup> |  | 지연 중인 출력의 지연분을 버리고 바로 실시간으로 내보냅니다. |
| `Snapshot` | [Value=file] | Output을 PNG로 저장합니다 (기본 위치 ~/Pictures/HongMix). 다른 기기에서는 ~/Pictures/HongMix 안의 파일 이름만 씁니다. |
| `SnapshotInput` | Input, [Value=file] | 입력 화면을 PNG로 저장합니다 (Snapshot과 같은 규칙). |
| `ClipMarker` <sup>HM</sup> | Value | 실행 중인 녹화(첫 녹화 출력)의 지금 위치에 Clip Studio 마커를 넣습니다: Value = Clip Studio 분류 번호(1 = 첫째) 또는 분류 이름, 쉼표 뒤에 메모를 붙일 수 있습니다 ("2,7번 골"). 비우면 첫째 분류. 시작/끝 방식으로 설정한 분류는 첫 호출이 시작, 다음 호출이 끝입니다. 파일 옆 <파일>.markers.json에 저장됩니다. |

## 송출 (Streaming)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `StartStreaming` | [Value=n] | 송출 출력을 시작합니다. Value를 주면 맞는 출력(이름이 n으로 끝나거나 Output n+1을 보내는 출력)만 시작합니다. |
| `StopStreaming` | [Value=n] | 송출 출력을 멈춥니다 (Value는 StartStreaming과 같음). 주의: Value=0은 첫 번째 송출 하나가 아니라 Output 1을 보내는 송출을 모두 멈춥니다 (이름이 0으로 끝나는 송출도). |
| `StartStopStreaming` | [Value=n] | 맞는 송출이 켜져 있으면 끄고, 아니면 켭니다. |
| `StartSRTOutput` <sup>HM</sup> | [Value=Output number] | SRT 송출 출력만 시작합니다 (Value를 주면 그 Output을 보내는 것만). 설정된 SRT 출력이 없으면 오류입니다. |
| `StopSRTOutput` <sup>HM</sup> | [Value=Output number] | SRT 송출 출력을 멈춥니다. |
| `StartStopSRTOutput` <sup>HM</sup> | [Value=Output number] | SRT 송출 출력을 켜고 끕니다. |
| `StreamingSetURL` | Value=URL or index,URL | 송출 출력(0부터, 기본 0)의 서버를 바꿉니다. srt://는 SRT 주소, 그 밖에는 RTMP 서버로 설정합니다. 송출 출력이 없으면 하나 만듭니다. 다음 시작부터 적용됩니다. |
| `StreamingSetKey` | Value=key or index,key | 스트림 키를 바꿉니다. 다음 시작부터 적용됩니다. |
| `StreamingSetUsername` | Value=name or index,name | RTMP 사용자 이름을 바꿉니다. 다음 시작부터 적용됩니다. |
| `StreamingSetPassword` | Value=password or index,password | RTMP 암호를 바꿉니다. 다음 시작부터 적용됩니다. |
| `StreamingSetVerifyTLS` <sup>HM</sup> | Value=On/Off or index,On/Off | RTMPS/HTTPS의 TLS 인증서 확인을 켜거나 끕니다 (기본 켜짐). 자체 서명 인증서 서버에서만 끄세요. 다음 시작부터 적용됩니다. |

## 오디오 (Audio)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Audio` | Input | 입력 음소거를 토글합니다. |
| `AudioOn` | Input | 입력 음소거를 풉니다. |
| `AudioOff` | Input | 입력을 음소거합니다. |
| `AudioAuto` | Input | Audio Auto(오디오가 비디오를 따라감)를 토글합니다. |
| `AudioAutoOn` | Input | Audio Auto를 켭니다. |
| `AudioAutoOff` | Input | Audio Auto를 끕니다. |
| `AudioBus` | Input, Value=M,A,B… (default M) | 입력을 적은 버스마다 보내기/빼기로 토글합니다. |
| `AudioBusOn` | Input, Value=M,A,B… | 입력을 적은 버스로 보냅니다. |
| `AudioBusOff` | Input, Value=M,A,B… | 입력을 적은 버스에서 뺍니다. |
| `SetVolume` | Input, Value=0–100 | 입력 볼륨을 바꿉니다. |
| `SetVolumeFade` | Input, Value=volume,ms | 입력 볼륨을 지정한 시간 동안 그 값으로 페이드합니다. |
| `SetVolumeChannel1–2` | Input, Value=0–100 | 왼쪽(1)·오른쪽(2) 채널 레벨을 바꿉니다. |
| `SetGain` | Input, Value=0–24 (dB) | 입력 게인을 바꿉니다. |
| `SetGainChannel1–2` | Input, Value=0–24 (dB) | 채널 1·2 레벨을 dB 게인으로 정합니다 (SetVolumeChannel과 같은 채널 레벨을 씁니다). |
| `SetBalance` | Input, Value=-1–1 | 입력 밸런스를 바꿉니다. |
| `Solo` | Input | 입력의 헤드폰 Solo를 토글합니다. |
| `SoloOn` | Input | Solo를 켭니다. |
| `SoloOff` | Input | Solo를 끕니다. |
| `SetMasterVolume` | Value=0–100 | 마스터 볼륨을 바꿉니다. |
| `SetHeadphonesVolume` | Value=0–100 | 헤드폰 볼륨을 바꿉니다. |
| `MasterAudio` |  | 마스터 음소거를 토글합니다. |
| `MasterAudioOn` |  | 마스터 음소거를 풉니다. |
| `MasterAudioOff` |  | 마스터를 음소거합니다. |
| `AudioMixerShowHide` |  | 오디오 믹서를 보이거나 숨깁니다. |
| `SetAudioChannels` <sup>HM</sup> | Input=audio input, Value=13/14 \| 5 \| 1/2 | 오디오 입력이 쓸 인터페이스 채널을 고릅니다: 스테레오 쌍 또는 채널 하나(모노). 1/2가 기본입니다. |
| `PluginOn` <sup>HM</sup> | Input or Value=bus,…; Value=[bus,]denoise\|gate\|eq\|comp | 입력·버스(A~G)·Master의 내장 플러그인을 켭니다. |
| `PluginOff` <sup>HM</sup> | same as PluginOn | 내장 플러그인을 끕니다. |
| `PluginOnOff` <sup>HM</sup> | same as PluginOn | 내장 플러그인을 토글합니다. |
| `SetPlugin` <sup>HM</sup> | Value=[bus,]plugin,parameter,value | denoise amount, gate threshold, eq low/mid/high, comp threshold/ratio 값을 정합니다. |
| `AudioPluginAdd` <sup>HM</sup> | Input or Value=bus,…; Value=[bus,]type:subtype:maker or name | Audio Unit 효과를 채널 끝에 추가합니다 (최대 8개). 컴포넌트 id나 이름을 씁니다. |
| `AudioPluginRemove` <sup>HM</sup> | Value=[bus,]slot | 그 슬롯(1부터)의 Audio Unit을 뺍니다. |
| `AudioPluginBypass` <sup>HM</sup> | Value=[bus,]slot[,on\|off] | 슬롯을 바이패스합니다. on/off가 없으면 토글합니다. |
| `AudioPluginParam` <sup>HM</sup> | Value=[bus,]slot,parameter,value | 그 슬롯 Audio Unit의 파라미터를 정합니다. |
| `AudioPluginShow` | Value=[bus,]slot | 플러그인 자체 창을 엽니다. |
| `AudioPluginManager` <sup>HM</sup> |  | Audio Unit 플러그인 관리자를 엽니다. |
| `DuckingOn` <sup>HM</sup> |  | 자동 더킹을 켭니다. |
| `DuckingOff` <sup>HM</sup> |  | 자동 더킹을 끕니다. |
| `SetDuckTrigger` <sup>HM</sup> | Input, Value=On\|Off (empty = On) | 입력을 더킹 트리거로 정합니다 (이 소리가 나면 다른 소리를 줄입니다). |
| `SetDucked` <sup>HM</sup> | Input, Value=On\|Off (empty = On) | 트리거가 울릴 때 이 입력을 줄이게 합니다. |

## 오디오 버스 (Audio Bus)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Bus[A–G]Audio` |  | 버스 음소거를 토글합니다. |
| `Bus[A–G]AudioOn` |  | 버스 음소거를 풉니다. |
| `Bus[A–G]AudioOff` |  | 버스를 음소거합니다. |
| `BusXAudio` | Value=A–G (M = Master) | Value로 지정한 버스의 음소거를 토글합니다. |
| `BusXAudioOn` | Value=A–G | Value로 지정한 버스의 음소거를 풉니다. |
| `BusXAudioOff` | Value=A–G | Value로 지정한 버스를 음소거합니다. |
| `Bus[A–G]SendToMaster` |  | 버스를 Master로 보내기를 토글합니다. |
| `Bus[A–G]SendToMasterOn` |  | 버스를 Master로 보냅니다. |
| `Bus[A–G]SendToMasterOff` |  | 버스를 Master로 보내지 않습니다. |
| `BusXSendToMaster` | Value=A–G | Value 버스의 Master 보내기를 토글합니다. |
| `BusXSendToMasterOn` | Value=A–G | Value 버스를 Master로 보냅니다. |
| `BusXSendToMasterOff` | Value=A–G | Value 버스를 Master로 보내지 않습니다. |
| `Bus[A–G]Solo` |  | 버스 Solo를 토글합니다. |
| `Bus[A–G]SoloOn` |  | 버스 Solo를 켭니다. |
| `Bus[A–G]SoloOff` |  | 버스 Solo를 끕니다. |
| `BusXSolo` | Value=A–G | Value 버스의 Solo를 토글합니다. |
| `BusXSoloOn` | Value=A–G | Value 버스의 Solo를 켭니다. |
| `BusXSoloOff` | Value=A–G | Value 버스의 Solo를 끕니다. |
| `SetBus[A–G]Volume` | Value=0–100 | 버스 볼륨을 바꿉니다. |
| `SetBusSend` <sup>HM</sup> | Input, Value=bus,0–100 | 입력이 그 버스로 보내는 레벨을 정합니다 (100 = Master와 같음). |
| `SetBusSendFollow` <sup>HM</sup> | Input, Value=bus | 그 버스로 가는 레벨이 채널 페이더를 따라갑니다. |
| `SetBusSendOwn` <sup>HM</sup> | Input, Value=bus | 그 버스로 가는 레벨을 따로 둡니다. |
| `SetBusName` <sup>HM</sup> | Value=bus,name (empty = default) | 버스(A~G) 이름을 정합니다. |
| `SetBusColor` <sup>HM</sup><br>같은 함수: `SetBusColour` | Value=bus,#RRGGBB (empty = default) | 버스 색을 정합니다. |

## 입력 (Input)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `AddInput` | Value=Type\|path | 입력을 추가합니다. Type: Video(AudioFile, Media), Image, Photos(폴더), PDF(Slides, PowerPoint), Colour, TestSignal[\|json], NDI, OMT, Stream(SRT, RTMP), Browser, DesktopCapture, Audio, Title\|템플릿, Clock[\|모드], VirtualSet, VideoCue, Telestrator, MultiLayout, VideoCall\|슬롯. |
| `RemoveInput` | Input | 입력을 삭제합니다. |
| `MoveInput` | Input, Value=new number | 입력을 그 번호 자리로 옮깁니다. |
| `SetInputName` | Input, Value=name | 입력 이름을 바꿉니다. |
| `CreateVirtualInput` | Input | 원본을 다시 디코딩하지 않고 위치·자르기·레이어가 따로인 가상 입력을 만듭니다. |
| `ResetInput` | Input | 입력의 모든 영상 설정(위치·자르기·색)을 초기화합니다. |
| `SetAlpha` | Input, Value=0–255 | 입력의 불투명도를 바꿉니다. |
| `MirrorOn` | Input | 화면을 좌우 반전합니다. |
| `MirrorOff` | Input | 좌우 반전을 끕니다. |
| `DeinterlaceOn` | Input | 디인터레이스를 켭니다. |
| `DeinterlaceOff` | Input | 디인터레이스를 끕니다. |
| `SharpenOn` | Input | 샤프닝을 켭니다. |
| `SharpenOff` | Input | 샤프닝을 끕니다. |
| `SetCCGainR/G/B/RGB` | Input, Value=0–4 | 색보정 Gain(채널 하나 또는 RGB 모두)을 정합니다. |
| `SetCCGammaR/G/B/RGB` | Input, Value=0.1–4 | 색보정 Gamma를 정합니다. |
| `SetCCLiftR/G/B/RGB` | Input, Value=-1–1 | 색보정 Lift를 정합니다. |
| `SetCCHue` | Input, Value=-180–180 | 색상(도)을 바꿉니다. |
| `SetCCSaturation` | Input, Value=0–3 (1 = original) | 채도를 바꿉니다. |
| `SetCCExposure` <sup>HM</sup> | Input, Value=-3–3 (stops) | 노출(스톱)을 바꿉니다. |
| `SetCCContrast/Highlights/Shadows/Blacks` <sup>HM</sup> | Input, Value=-100–100 | 대비·하이라이트·섀도·블랙을 바꿉니다. |
| `SetCCTemperature/Tint` <sup>HM</sup> | Input, Value=-100–100 | 색온도(+ 따뜻하게)·틴트(+ 마젠타)를 바꿉니다. |
| `ColourCorrectionReset`<br>같은 함수: `ColorCorrectionReset` | Input | 색보정만 초기화합니다. |
| `SetLUT` <sup>HM</sup> | Input, Value=.cube file (empty = off) | 입력에 LUT를 적용합니다 (빈 값 = 끔). |
| `SetLUTStrength` <sup>HM</sup> | Input, Value=0–1 | LUT 적용 강도를 정합니다. |
| `BackgroundRemovalOn` <sup>HM</sup> | Input | AI 배경 제거를 켭니다. |
| `BackgroundRemovalOff` <sup>HM</sup> | Input | AI 배경 제거를 끕니다. |
| `BackgroundRemovalOnOff` <sup>HM</sup> | Input | AI 배경 제거를 토글합니다. |
| `SetBackgroundRemoval` <sup>HM</sup> | Input, Value=transparent\|blur\|image[,fast\|balanced\|accurate] | 배경과 처리 품질을 정하고 배경 제거를 켭니다. |
| `UpscaleOn` <sup>HM</sup> | Input | 저해상도 입력의 AI 화질 올리기를 켭니다 (지원되는 macOS만). |
| `UpscaleOff` <sup>HM</sup> | Input | AI 화질 올리기를 끕니다. |
| `Upscale` <sup>HM</sup> | Input | AI 화질 올리기를 토글합니다. |
| `SetNeverOnAir` <sup>HM</sup> | Input, Value=On\|Off | 방송에 내보내지 않음: Preview·Program·오버레이·레이어를 거부하고 MultiView·모니터에는 보입니다. |
| `SetBackupInput` <sup>HM</sup> | Input, Value=backup input (empty = none) | 이 입력이 끊기면 대신 나갈 백업 입력을 정합니다. |
| `ChangesLiveOn` <sup>HM</sup> |  | 송출 중인 입력의 변경을 바로 반영합니다. |
| `ChangesLiveOff` <sup>HM</sup> |  | 송출 중인 입력의 변경을 다음 전환까지 보류합니다. |
| `ChangesLiveOnOff` <sup>HM</sup> |  | 두 방식을 토글합니다. |
| `ApplyChanges` <sup>HM</sup> |  | 보류한 변경을 지금 송출에 반영합니다. |
| `DesktopCaptureAudio` <sup>HM</sup> | Input=Desktop Capture, Value=on\|off (empty = toggle) | 화면 캡처에 소리도 함께 받습니다 (캡처가 다시 시작됩니다). |
| `RelaunchChromeKeepDrawing` <sup>HM</sup> | Value=confirm, [Browser=chrome\|edge\|brave] | 가려진 창도 계속 그리도록 브라우저를 종료 후 다시 엽니다 (탭은 복원). Value=confirm이 필요합니다. |

## 레이어 · 위치 (Input Layers & Position)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `SetZoom` | Input, Value=0.01–5 | 입력을 줌합니다 (1 = 100%). X/Y 줌은 비례로 되돌립니다. |
| `SetZoomX` | Input, Value=0.01–5 | 가로 줌을 정합니다. |
| `SetZoomY` | Input, Value=0.01–5 | 세로 줌을 정합니다. |
| `SetPanX` | Input, Value=-2–2 | 가로 위치를 정합니다. |
| `SetPanY` | Input, Value=-2–2 | 세로 위치를 정합니다. |
| `SetFitMode` <sup>HM</sup><br>같은 함수: `SetPositionFit` | Input, Value=fit\|fill\|stretch | 화면 맞춤·꽉 채우기(잘림)·늘리기를 고릅니다. |
| `SetCropX1/X2/Y1/Y2` | Input, Value=0–1 | 가장자리 하나를 자릅니다 (X1 왼쪽, X2 오른쪽, Y1 위, Y2 아래; X2·Y2는 화면이 끝나는 위치). |
| `SetCrop` | Input, Value=X1,Y1,X2,Y2 | 네 가장자리를 한 번에 자릅니다. |
| `SetLayer`<br>같은 함수: `SetMultiViewOverlay` | Input, Value=layer (1–10),input (empty = none) | 대상 입력의 레이어에 입력을 넣습니다. 그 번호까지 없는 레이어는 새로 만듭니다. |
| `LayerOn`<br>같은 함수: `MultiViewOverlayOn` | Input, Value=layer | 레이어를 보입니다. |
| `LayerOff`<br>같은 함수: `MultiViewOverlayOff` | Input, Value=layer | 레이어를 숨깁니다. |
| `LayerOnOff`<br>같은 함수: `MultiViewOverlay` | Input, Value=layer | 레이어를 토글합니다. |
| `MoveLayer`<br>같은 함수: `MoveMultiViewOverlay` | Input, Value=from,to | 레이어 쌓는 순서를 바꿉니다 (높을수록 앞). |
| `SetLayerOpacity` <sup>HM</sup> | Input, Value=layer,0–100 | 레이어 불투명도를 정합니다. |
| `SetLayerRotation` <sup>HM</sup> | Input, Value=layer,-180–180 | 레이어를 시계 방향 각도로 회전합니다. |
| `SetLayerRect` <sup>HM</sup> | Input, Value=layer,x,y,width,height | 레이어 사각형을 출력 픽셀 단위로 정합니다. |
| `LayerPreset` <sup>HM</sup> | Input, Value=layer,preset name | 저장된 레이어 프리셋을 적용합니다. 레이어의 입력은 그대로입니다. |
| `LayerPresetSave` <sup>HM</sup> | Input, Value=layer,preset name | 레이어 배치를 앱 전체 프리셋으로 저장합니다 (같은 이름은 교체, 최대 60자). |
| `LayerTrim` <sup>HM</sup> | Input, Value=layer | 레이어를 소스의 보이는 픽셀만큼 잘라냅니다 (알파가 있는 타이틀·PNG). 투명 가장자리가 없으면 오류입니다. |
| `LayerLayout` <sup>HM</sup> | Input, Value=split2\|split2Fit\|split3\|quad\|nine\|sixteen\|onePlus3\|onePlus5\|pipBR\|pipBL\|pipTR\|twoPip\|none | 레이어를 레이아웃으로 배치하고 빈 칸은 다른 입력으로 채웁니다. none은 레이어를 모두 지웁니다. |
| `VirtualSetPresenter` <sup>HM</sup> | Input=Virtual Set, Value=presenter input (empty/0 = none) | Virtual Set의 진행자 입력을 정합니다. |
| `VirtualSetPreset` <sup>HM</sup> | Input=Virtual Set, Value=centre\|leftThird\|rightThird\|full | 진행자를 프리셋 위치에 놓습니다. |

## 타이틀 · 데이터 · 시계 · 자막 (Titles & Data)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `SetText` | Input, SelectedName or SelectedIndex, Value | 타이틀 필드의 텍스트를 바꿉니다 (예: Headline.Text). |
| `SetTextColour`<br>같은 함수: `SetTextColor` | Input, SelectedName, Value=#RRGGBB or color name | 텍스트 색을 바꿉니다. |
| `SetTextVisible` | Input, SelectedName | 텍스트를 보이기/숨기기로 토글합니다. |
| `SetTextVisibleOn` | Input, SelectedName | 텍스트를 보입니다. |
| `SetTextVisibleOff` | Input, SelectedName | 텍스트를 숨깁니다. |
| `SetImage` | Input, SelectedName, Value=file or URL | 이미지를 바꿉니다. |
| `SetImageVisible` | Input, SelectedName | 이미지를 토글합니다. |
| `SetImageVisibleOn` | Input, SelectedName | 이미지를 보입니다. |
| `SetImageVisibleOff` | Input, SelectedName | 이미지를 숨깁니다. |
| `SetColor`<br>같은 함수: `SetColour` | Input, [SelectedName=Background.Fill], Value | 도형 색을 바꿉니다. |
| `SetTablePage` <sup>HM</sup> | Input, [SelectedName=table], Value=N\|Next\|Previous | 표 필드의 N번째 페이지(1부터)를 보입니다. |
| `SetCountdown` | Input, Value=ss, mm:ss or hh:mm:ss | 카운트다운 시간을 정합니다. |
| `StartCountdown` | Input | 카운트다운을 시작합니다. |
| `StopCountdown` | Input | 카운트다운을 멈추고 처음으로 되돌립니다. |
| `PauseCountdown` | Input | 카운트다운을 일시정지하거나 다시 진행합니다. |
| `SuspendCountdown` | Input | 카운트다운을 일시정지합니다. |
| `AdjustCountdown` | Input, Value=seconds (+/-) | 카운트다운에 시간을 더하거나 뺍니다. |
| `ChangeCountdown` | Input, Value=time | 남은 시간을 바꿉니다. |
| `SetTickerSpeed` | Input, Value | 티커 속도를 바꿉니다. |
| `PauseRender` | Input | 타이틀 갱신을 멈춥니다. |
| `ResumeRender` | Input | 타이틀 갱신을 다시 시작합니다. |
| `SelectTitlePreset` | Input, Value=index | 저장한 타이틀 프리셋을 적용합니다. |
| `NextTitlePreset` | Input | 다음 프리셋을 적용합니다. |
| `PreviousTitlePreset` | Input | 이전 프리셋을 적용합니다. |
| `TitleBeginAnimation` | Input, Value=TransitionIn\|TransitionOut | 인/아웃 애니메이션을 재생합니다. |
| `DataSourceSelectRow` | Value=name,table,row | 데이터 소스의 행을 고릅니다. |
| `DataSourceNextRow` | Value=name[,table] | 다음 행을 고릅니다. |
| `DataSourcePreviousRow` | Value=name[,table] | 이전 행을 고릅니다. |
| `DataSourceAutoNextOn` | Value=name | 자동 다음 행을 켭니다. |
| `DataSourceAutoNextOff` | Value=name | 자동 다음 행을 끕니다. |
| `DataSourceAutoNextOnOff` | Value=name | 자동 다음 행을 토글합니다. |
| `DataSourceLoopOn` <sup>HM</sup> | Value=name | 자동 다음 행이 끝에서 첫 행으로 돌아갑니다. |
| `DataSourceLoopOff` <sup>HM</sup> | Value=name | 반복을 끕니다. |
| `DataSourceLoopOnOff` <sup>HM</sup> | Value=name | 반복을 토글합니다. |
| `DataSourceTransposeOn` <sup>HM</sup> | Value=name | 행과 열을 바꿔서 읽습니다. |
| `DataSourceTransposeOff` <sup>HM</sup> | Value=name | 행과 열을 그대로 읽습니다. |
| `DataSourceAdd` <sup>HM</sup> | Value=name,URL or path | 데이터 소스를 추가합니다 (다른 기기에서는 http(s) 주소만). |
| `DataSourceBind` <sup>HM</sup> | Input, SelectedName=field, Value=name,column[,text\|image\|color\|visible\|table\|allrows[,+N\|-N\|N]], [Format], [Separator] | 타이틀 필드를 열(번호·이름)에 연결합니다. 행은 선택을 따라가거나(+N/-N) 고정(N)입니다. |
| `DataSourceRefresh` <sup>HM</sup> | [Value=name] | 데이터 소스를 지금 다시 읽습니다 (이름을 비우면 모든 소스). |
| `DataSourceFreezeOn` <sup>HM</sup> | Value=name | 방송 중 고정: 방송 중인 타이틀은 글자를 바꾸지 않고, 내려간 뒤에 새 데이터를 적용합니다. |
| `DataSourceFreezeOff` <sup>HM</sup> | Value=name | 방송 중 고정을 끕니다 (기다리던 데이터를 적용). |
| `DataSourceFreezeOnOff` <sup>HM</sup> | Value=name | 방송 중 고정을 켜고 끕니다. |
| `DataSourceKeepLastOn` <sup>HM</sup> | Value=name | 새로고침이 실패해도 마지막 좋은 값을 유지합니다 (기본). |
| `DataSourceKeepLastOff` <sup>HM</sup> | Value=name | 새로고침이 실패하면 연결된 글자를 비웁니다. |
| `DataSourceKeepLastOnOff` <sup>HM</sup> | Value=name | 오류 시 마지막 값 유지를 켜고 끕니다. |
| `TitleBindField` <sup>HM</sup> | Input, SelectedName=field, Value=name,column, [Format=template], [NumberFormat=true] | 타이틀 필드를 열(Format을 주면 생략 가능) 또는 {{country}} · {{chips}} 같은 글 틀에 연결합니다. 이미 연결돼 있으면 바꿉니다. 필드 종류가 무엇을 채울지 정합니다 (글자·그림·색·표). |
| `TitleUnbindField` <sup>HM</sup> | Input, SelectedName=field | 타이틀 필드의 데이터 연결을 풉니다 (직접 입력으로 돌아가고 글자는 그대로). |
| `TitleSetRow` <sup>HM</sup> | Input, Value=row | 타이틀이 읽는 모든 데이터 소스의 N번째 행(1부터)을 고릅니다. |
| `TitleNextRow` <sup>HM</sup> | Input | 타이틀이 읽는 모든 데이터 소스를 다음 행으로 넘깁니다. |
| `TitlePrevRow` <sup>HM</sup> | Input | 타이틀이 읽는 모든 데이터 소스를 이전 행으로 되돌립니다. |
| `TitleApplyPendingRow` <sup>HM</sup> | Input | 방송 중 고정된 타이틀이 기다리던 데이터 행을 지금 적용합니다 (내려가면 저절로 적용됩니다). |
| `ClockStart` <sup>HM</sup> | Input=Clock | 시계 입력의 타이머를 시작합니다. |
| `ClockStop` <sup>HM</sup> | Input=Clock | 타이머를 멈춥니다. |
| `ClockStartStop` <sup>HM</sup> | Input=Clock | 타이머를 토글합니다. |
| `ClockReset` <sup>HM</sup> | Input=Clock | 타이머를 리셋합니다. |
| `SetClockCountdown` <sup>HM</sup> | Input=Clock, Value=mm:ss, seconds or 'to HH:mm' | 시계를 그 시간(또는 그 시각까지)의 카운트다운으로 바꾸고 리셋합니다. |
| `StartCaptions` <sup>HM</sup> |  | 실시간 자막을 시작합니다. |
| `StopCaptions` <sup>HM</sup> |  | 실시간 자막을 멈춥니다. |
| `StartStopCaptions` <sup>HM</sup> |  | 실시간 자막을 토글합니다. |
| `CaptionsTest` <sup>HM</sup> |  | 시험 문장을 보냅니다. |
| `ClearCaptions` <sup>HM</sup> |  | 현재 자막을 지웁니다. |
| `SetCaptionLayout` <sup>HM</sup> | Value=right\|bottom\|band | 자막 레이아웃 프리셋을 정합니다. |
| `CaptionLabelOn` <sup>HM</sup> |  | AI 자막 라벨을 보입니다. |
| `CaptionLabelOff` <sup>HM</sup> |  | AI 자막 라벨을 숨깁니다. |
| `CaptionLabelOnOff` <sup>HM</sup> |  | AI 자막 라벨을 토글합니다. |
| `SetCaptionLines` <sup>HM</sup> | Value=1–6 | 자막 줄 수를 정합니다. |
| `SetCaptionSize` <sup>HM</sup> | Value=16–96 | 자막 글자 크기를 정합니다. |
| `SetCaptionLetterSpacing` <sup>HM</sup> | Value=-4–16 | 자간을 정합니다. |
| `SetCaptionLineSpacing` <sup>HM</sup> | Value=90–200 (%) | 줄 간격을 정합니다. |
| `SetCaptionChars` <sup>HM</sup> | Value=6–40 | 줄당 글자 수를 정합니다. |
| `TitleDeskTake` <sup>HM</sup> | Value (optional) | H 타이틀 데스크: 다음 카드를 그 타이틀 입력의 오버레이에 냅니다 (Value = 번호나 카드 이름: 그 카드). 그 오버레이에 다른 것이 있으면 먼저 내립니다. |
| `TitleDeskOut` <sup>HM</sup> | Value (optional) | H 타이틀 데스크: 다음 카드의 오버레이를 내립니다 (Value = 1~8: 그 오버레이). |
| `TitleDeskAllOut` <sup>HM</sup> |  | H 타이틀 데스크: 데스크가 쓰는 모든 오버레이를 내립니다. |
| `TitleDeskNext` <sup>HM</sup> |  | H 타이틀 데스크: 다음 카드를 NEXT로 고릅니다 (끝이면 다음 타이틀 입력으로). |
| `TitleDeskPrevious` <sup>HM</sup> |  | H 타이틀 데스크: 이전 카드를 NEXT로 고릅니다. |
| `TitleDeskSelect` <sup>HM</sup> | Value | H 타이틀 데스크: 이 번호나 이름의 카드를 NEXT로 고릅니다. |
| `TitleDeskNextRow` <sup>HM</sup> |  | H 타이틀 데스크: 다음 카드가 데이터 카드이면 다음 행(다음 선수)을 보여 줍니다. |
| `TitleDeskPreviousRow` <sup>HM</sup> |  | H 타이틀 데스크: 다음 데이터 카드가 이전 행을 보여 줍니다. |
| `TitleDeskToggle` <sup>HM</sup> | Value | H 타이틀 데스크: 이 번호나 이름의 카드가 방송 중이 아니면 내보내고, 방송 중이면 내립니다 (점수판·로고 버튼). NEXT는 그대로입니다. |
| `TitleDeskUpdate` <sup>HM</sup> |  | H 타이틀 데스크: 방송 중인 NEXT 카드의 바꾼 글자를 바로 내보냅니다 (내리고 올리지 않음). |
| `ARFollow` <sup>HM</sup> | Input=graphic, Value=camera,x,y,w,h | AR 따라가기: 그래픽(예: 오버레이의 이름 타이틀)이 그 상자(왼쪽 위부터 0…1) 안의 대상 옆에 붙어 따라갑니다. 카메라가 Program에 있을 때만 보입니다. |
| `ARFollowAuto` <sup>HM</sup> | Input=graphic, Value=camera | ARFollow와 같지만, 카메라에서 찾은 가장 큰 사람(없으면 가장 큰 다른 대상)을 따라갑니다. |
| `ARFollowStop` <sup>HM</sup> | [Input=graphic] | AR 따라가기를 멈춥니다. Input이 없으면 모두. |
| `ARFollowPosition` <sup>HM</sup> | Input=graphic, Value=Above\|Below\|Left\|Right[,gap] | 그래픽이 대상 옆 어디에 있을지와 간격(화면의 0–0.3). |

## 목록 · 미디어 · Video Cue (Lists & Media)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Play` | Input | 입력을 재생합니다. |
| `Pause` | Input | 입력을 일시정지합니다. |
| `PlayPause` | Input | 재생·일시정지를 토글합니다. |
| `Restart` | Input | 처음으로 되돌립니다. |
| `Loop` | Input | 반복 재생을 토글합니다. |
| `LoopOn` | Input | 반복 재생을 켭니다. |
| `LoopOff` | Input | 반복 재생을 끕니다. |
| `SetPosition` | Input, Value=ms | 그 재생 위치로 이동합니다. |
| `SetRate`<br>같은 함수: `SetRateSlowMotion` | Input, Value=0.05–4 | 재생 속도를 바꿉니다. |
| `MarkIn` | Input | 현재 위치를 구간 시작으로 정합니다. |
| `MarkOut` | Input | 현재 위치를 구간 끝으로 정합니다. |
| `MarkReset` | Input | 구간 시작·끝을 모두 해제합니다. |
| `MarkResetIn` | Input | 구간 시작을 해제합니다. |
| `MarkResetOut` | Input | 구간 끝을 해제합니다. |
| `AutoPlayOn` | Input | Output에 들어가면 자동 재생합니다. |
| `AutoPlayOff` | Input | 자동 재생을 끕니다. |
| `AutoPauseOn` | Input | Output에서 빠지면 자동으로 일시정지합니다. |
| `AutoPauseOff` | Input | 자동 일시정지를 끕니다. |
| `AutoRestartOn` | Input | Output에서 빠지면 처음으로 되돌립니다. |
| `AutoRestartOff` | Input | 자동 처음으로를 끕니다. |
| `NextItem` | Input=list | List 입력의 다음 항목으로 갑니다. |
| `PreviousItem` | Input=list | 이전 항목으로 가서 실행합니다. |
| `SelectIndex` | Input, Value=n (1-based) | List 입력의 n번째 항목, 또는 Photos·PDF 슬라이드의 n번째 장을 고릅니다. |
| `ListAdd` | Input=list, Value=file path | 목록에 파일을 추가합니다. |
| `ListRemove` | Input=list, Value=n | n번째 항목을 뺍니다. |
| `ListRemoveAll` | Input=list | 송출 중인 항목만 남기고 모두 뺍니다. |
| `ListShuffle` | Input=list | 목록을 섞습니다. |
| `NextPicture` | [Input] | 다음 사진·슬라이드로 넘깁니다. Input이 없으면 Program, 다음으로 Preview의 Photos·PDF 입력을 씁니다. |
| `PreviousPicture` | [Input] | 이전 사진·슬라이드로 넘깁니다 (Input은 NextPicture와 같음). |
| `TelestratorAdd` <sup>HM</sup> | Value=file | Telestrator 발표자가 불러올 수 있는 클립에 영상 파일을 추가합니다. |
| `TelestratorMoment` <sup>HM</sup> | Value=seconds[,name] | 실행 중인 녹화의 지난 몇 초(기본 10초, 이어지는 3초 포함)를 Telestrator 클립으로 저장합니다. |
| `TelestratorClear` <sup>HM</sup> |  | Telestrator 그림을 지웁니다. |
| `TelestratorLock` <sup>HM</sup> | Value=on\|off\|toggle | Telestrator 발표자를 잠급니다: 그리기와 재생이 멈추고 화면은 그대로 있습니다. |
| `AudioPlayerAdd` <sup>HM</sup> | Value=file or folder | 오디오 파일 또는 폴더의 오디오 파일(이름순)을 Audio Player 목록 끝에 추가합니다. |
| `AudioPlayerPlay` <sup>HM</sup> | Value | Value = 보이는 재생목록의 곡 번호(1 = 첫 곡): 바로 재생(크로스페이드). 비우면 선택한(또는 첫) 곡을 재생하고, 일시정지 중이면 이어서 재생합니다. |
| `AudioPlayerPause` <sup>HM</sup> |  | Audio Player를 일시정지합니다 (짧은 페이드). |
| `AudioPlayerPlayPause` <sup>HM</sup> |  | Audio Player 재생 / 일시정지 전환. |
| `AudioPlayerStop` <sup>HM</sup> |  | Audio Player를 정지합니다 (0.3초 페이드아웃). |
| `AudioPlayerNext` <sup>HM</sup> |  | 다음 곡 (크로스페이드). |
| `AudioPlayerPrevious` <sup>HM</sup> |  | 이전 곡. 3초가 지났으면 처음부터 다시. |
| `VideoCueGo` <sup>HM</sup> | [Player=n or Input=Video Cue] | 다음 큐를 시작합니다 (크로스페이드). Player=n 또는 Video Cue 입력으로 플레이어를 고릅니다 (기본 1). |
| `VideoCueStop` <sup>HM</sup> | [Player=n or Input=Video Cue] | 재생 중인 큐를 페이드아웃합니다. |
| `VideoCuePanic` <sup>HM</sup> | [Player=n or Input=Video Cue] | 즉시 검은 화면과 무음으로 바꿉니다. |
| `VideoCueNext` <sup>HM</sup> | [Player=n or Input=Video Cue] | GO로 시작할 다음 큐를 고릅니다. |
| `VideoCuePrevious` <sup>HM</sup> | [Player=n or Input=Video Cue] | 이전 큐를 고릅니다. |
| `VideoCueSelect` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=cue number | 큐를 고릅니다 (1부터). |
| `VideoCuePause` <sup>HM</sup> | [Player=n or Input=Video Cue] | 재생 중인 큐를 일시정지하거나 다시 재생합니다. |
| `VideoCueAdd` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=file path | 큐 목록 끝에 영상·이미지·오디오 파일을 추가합니다. |
| `VideoCueBackground` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=none\|color,#RRGGBB\|image,path\|video,path | 큐가 없을 때 보이는 배경을 정합니다 (영상은 소리 없이 반복). |
| `VideoCueFrame` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=output,path\|none | Video Cue 출력 하나에 프레임 이미지를 씌웁니다 (1 = 첫 Video Cue 입력). |
| `VideoCueList` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=list number or name | 보이는 큐 목록(탭)을 바꿉니다. 다른 목록의 큐는 계속 재생됩니다. |
| `VideoCueListAdd` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=name | 큐 목록을 새로 만들고 보입니다. |
| `VideoCueListSave` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=file (.hmcues) | 보이는 큐 목록을 파일로 저장합니다 (미디어 파일은 제자리에 둡니다). |
| `VideoCueListLoad` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=file | 저장한 큐 목록을 새 탭으로 엽니다. |
| `VideoCueGroupAdd` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=name,first-last[,0] | 큐 번호 범위로 그룹을 만듭니다 (0 = 이어서 재생 안 함). |
| `VideoCueGroupGo` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=group name or number | 그룹의 첫 큐부터 시작합니다. |
| `VideoCueReady` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=group name or number | 그룹을 시작하지 않고 다음으로 둡니다. 입력이 방송 중이 아니면 첫 화면을 보여줍니다. |
| `VideoCueSwitch` <sup>HM</sup> | [Player=n or Input=Video Cue], Value=start,on\|off or leave,nothing\|pause\|stop | 보이는 목록의 모든 큐: Program으로 가면 다음 큐 시작 여부, Program에서 빠질 때의 동작을 정합니다. |

## 웹 브라우저 (Browser)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `BrowserNavigate` | Input, Value=URL | 페이지를 엽니다 (다른 기기에서는 http(s)만). |
| `BrowserReload` | Input | 새로고침합니다. |
| `BrowserBack` | Input | 뒤로 갑니다. |
| `BrowserForward` | Input | 앞으로 갑니다. |
| `BrowserKeyboardEnabled` | Input | 페이지가 키보드 입력을 받게 합니다. |
| `BrowserKeyboardDisabled` | Input | 페이지의 키보드 입력을 막습니다. |
| `BrowserMouseEnabled` | Input | 페이지가 마우스 입력을 받게 합니다. |
| `BrowserMouseDisabled` | Input | 페이지의 마우스 입력을 막습니다. |
| `BrowserClick` <sup>HM</sup> | Input, Value=x,y (0–1) | 그 위치를 클릭합니다 (Preview 클릭과 같음). |

## NDI / SRT / OMT

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `NDISelectSourceByName` | Input=NDI, Value=source name | NDI 입력의 소스를 바꿉니다. |
| `NDISelectSourceByIndex` | Input=NDI, Value=index (0-based) | 찾은 NDI 소스 목록의 n번째(0부터)로 바꿉니다. |
| `NDIReconnect` <sup>HM</sup> | Input=NDI | NDI 입력을 바로 다시 연결합니다. 새 수신기가 송신기 주소를 다시 찾고, 재시도 대기를 건너뜁니다. 새 프레임이 올 때까지 마지막 화면이 남습니다. |
| `OMTSelectSourceByName` <sup>HM</sup> | Input=OMT, Value=HOST (Source) or omt://host:port | OMT 입력의 소스를 바꿉니다. |

## 멀티뷰 · 모니터 · MultiLayout (MultiView)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Fullscreen` |  | 풀스크린 출력을 켜고 끕니다. |
| `FullscreenOn` |  | 풀스크린 출력을 켭니다. |
| `FullscreenOff` |  | 풀스크린 출력을 끕니다. |
| `SetOutputFullscreen`<br>같은 함수: `SetOutputFullscreen2` | Value=Output\|Preview\|MultiView\|Clean\|Input\|Output2–4, [Input] | 풀스크린 출력에 보낼 소스를 정합니다. |
| `DisplayOutputMode` <sup>HM</sup> | Value=window\|fullscreen | 디스플레이 출력을 창 또는 전체화면으로 보입니다. |
| `DisplayOutputDisplay` <sup>HM</sup> | Value=display ID (0 = automatic) | 디스플레이 출력이 쓸 모니터를 고릅니다. |
| `SetMonitorOutput` <sup>HM</sup><br>같은 함수: `MonitorOutput` | Value=monitor[,Output\|Preview\|Clean\|MultiView\|Aux1–3\|Output2–4\|Off\|input] | 모니터별 출력을 엽니다 (스위처 화면에는 열지 않음). 소스가 없으면 Input= 또는 Program입니다. Aux1~3은 Output 2~4를 따라갑니다. |
| `MonitorOutputOff` <sup>HM</sup> | Value=monitor | 그 모니터의 출력을 닫습니다. |
| `IdentifyMonitors` <sup>HM</sup> |  | 연결된 화면에 모니터 번호를 잠시 표시합니다. |
| `MultiLayoutScene` <sup>HM</sup> | [Input=MultiLayout], Value=scene number or name | 장면으로 바꿉니다. 상자들이 그 장면의 시간과 방식으로 움직입니다. Input이 없으면 Program, Preview, 첫 MultiLayout 순으로 씁니다. |
| `MultiLayoutNext` <sup>HM</sup> | [Input=MultiLayout] | 다음 장면으로 바꿉니다. |
| `MultiLayoutPrevious` <sup>HM</sup> | [Input=MultiLayout] | 이전 장면으로 바꿉니다. |
| `MultiLayoutBoxInput` <sup>HM</sup> | [Input=MultiLayout], Value=box (1–8),input (empty/0 = none) | 상자의 입력을 바꿉니다 (크로스페이드). |
| `MultiLayoutBoxOn` <sup>HM</sup> | [Input=MultiLayout], Value=box (1–8) | 지금 장면에서 상자를 애니메이션으로 보입니다. |
| `MultiLayoutBoxOff` <sup>HM</sup> | [Input=MultiLayout], Value=box (1–8) | 상자를 애니메이션으로 숨깁니다. |

## ME 2 · Master Overlay

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `ME2On / ME2Off / ME2OnOff` <sup>HM</sup> | [Value=Force] | ME 2(두 번째 M/E)를 켜고 끕니다. ME2On은 설정 › ME 2(보낼 곳, 소리 버스, 멀티뷰)를 씁니다. 출력·스트림·녹화·멀티뷰가 ME 2를 쓰고 있으면 끄기를 거절합니다(`ME 2 in use: …`). Value=Force면 그래도 끕니다. ME 2가 꺼져 있으면 ME 2·Master 함수는 모두 `ME 2 off`로 답하고 아무것도 하지 않습니다. 전환 함수에 `Mix=1`을 주면 ME 2에서 실행합니다(호환용). Companion은 HongMix 모듈의 ME 2 동작을 쓰세요. |
| `SetMEName` <sup>HM</sup> | Value=2,name | ME 2의 이름 (Value=2,이름). |
| `SetME2Transition` <sup>HM</sup> | Value=effect[,ms] | ME 2 AUTO 트랜지션 (Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom)과 시간. |
| `SetME2AudioBus` <sup>HM</sup> | Value=A\|B\|C\|D\|E\|F\|G\|None | ME 2 소리(ME 2 화면을 따라감)를 보낼 버스. Master는 계속 ME 1의 소리입니다. ME 2가 버스를 놓으면 원래 보내기가 서서히 돌아옵니다. |
| `ME2Follow / ME2Own` <sup>HM</sup> |  | ME 2가 ME 1을 따라가기 (ME 1의 Program을 ME 2의 AUTO로 가져옴) / 따로 전환. ME 2에서 직접 전환하면 Own이 됩니다. |
| `CutBoth / AutoBoth` <sup>HM</sup> | [Input] | ME 1의 Preview를 두 ME에 동시에 CUT / AUTO. ME 1 전용 / ME 2 전용 입력은 다른 ME에 올라가지 않습니다. |
| `SetInputDestination` <sup>HM</sup> | Input, Value=Normal\|Both\|ME1\|ME2 | 입력의 ME 대상 (Normal이 아니면 XML에 `hmDestination`). |
| `SetME2Stinger` <sup>HM</sup> | Value=input[,cut point ms] or None | ME 2의 스팅어 클립 (`Stinger1 Mix=1`). None = ME 1의 Stinger 1과 같게. 같은 클립을 두 ME에서 동시에 재생할 수 없습니다. |
| `MasterOverlay1–2/In/Out/Off` <sup>HM</sup> | [Input] | 두 ME 모두 위에 보이는 Master Overlay 1–2 (ME 2가 켜져 있을 때만). Input이 없으면 그 채널의 마지막 입력. |
| `MasterFadeToBlack` <sup>HM</sup> |  | 두 ME와 Master Overlay를 검게 (켜기/끄기, ME 2가 켜져 있을 때만). |

## 리플레이 (Replay)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `ReplaySetSource` <sup>HM</sup> | Input (empty = none), Value=CAM 1–4 | 입력을 리플레이 카메라 슬롯에 지정합니다. |
| `ReplayStartRecording` |  | 리플레이 녹화를 시작합니다. |
| `ReplayStopRecording` |  | 리플레이 녹화를 멈춥니다. |
| `ReplayStartStopRecording` |  | 리플레이 녹화를 토글합니다. |
| `ReplayMarkIn`<br>같은 함수: `ReplayMarkInLive` |  | 이벤트 시작을 표시합니다 (리플레이 위치, 라이브면 지금). |
| `ReplayMarkOut` |  | 이벤트 끝을 표시해 이벤트를 만듭니다. |
| `ReplayMarkInOut`<br>같은 함수: `ReplayMarkInOutLive` | [Value=seconds, default 5] | 마지막 몇 초로 이벤트를 만듭니다. |
| `ReplayPlay` |  | 선택한 채널을 재생합니다. |
| `ReplayPause` |  | 일시정지합니다. |
| `ReplayPlayPause` |  | 재생·일시정지를 토글합니다. |
| `ReplayLive` |  | 라이브로 돌아갑니다. |
| `ReplayRecorded` |  | 라이브에서 나와 지금 장면에 멈춥니다. |
| `ReplayPlayLastEvent` |  | 마지막 이벤트를 재생합니다. |
| `ReplayPlayEvent`<br>같은 함수: `ReplayPlaySelectedEventToOutput` | [Value=event number] | 그 이벤트를 재생합니다 (기본: 마지막). |
| `ReplayPlayLastEventToOutput`<br>같은 함수: `ReplayPlayToOutput` |  | 마지막 이벤트를 Replay A에서 재생하며 송출하고, 끝나면 이전 입력으로 돌아갑니다. |
| `ReplayDeleteLastEvent` |  | 마지막 이벤트를 지웁니다. |
| `ReplayExportLastEvent` | [Value=horizontal\|vertical\|square] | 마지막 이벤트를 파일로 내보냅니다 (기본: 마지막으로 쓴 비율). |
| `ReplayExportEvent` | Value2 or Selection=event number, [Value=aspect] | 지정한 이벤트를 내보냅니다. |
| `ReplayToVideoCue` <sup>HM</sup> | [Value=event number] | 이벤트(기본: 마지막)를 Video Cue의 Replays 목록으로 보냅니다. |
| `ReplayDelayMode` <sup>HM</sup> | Channel=A\|B, Value=On\|Off\|Toggle | 리플레이 채널을 리플레이 ↔ 딜레이(녹화를 '지금 − N'에 재생)로 바꿉니다. |
| `ReplayDelaySet` <sup>HM</sup> | Channel=A\|B, Value=seconds | 딜레이 시간을 정합니다(0 = LIVE). 리플레이 버퍼가 담을 수 있는 만큼만; 온에어 중에도 묻지 않고 적용합니다. |
| `ReplayDelayLive` <sup>HM</sup> | Channel=A\|B | 딜레이를 LIVE(딜레이 없음)로. |
| `ReplayDelayHold` <sup>HM</sup> | Channel=A\|B, [Value=On\|Off] | 딜레이 화면을 멈춤(딜레이가 늘어남)/이어서. 비우면 전환. |
| `ReplayDelayNudge` <sup>HM</sup> | Channel=A\|B, Value=seconds (+/-) | 딜레이를 초 단위로 바꿉니다(+ = 딜레이 늘림, 녹화가 남아 있는 만큼). |
| `ReplayDelayLock` <sup>HM</sup> | Channel=A\|B, Value=On\|Off\|Toggle | 딜레이 잠금(값·멈춤·LIVE 변경 막기). |
| `ReplayDelayBoth` <sup>HM</sup> | Value=seconds | 딜레이 모드인 모든 채널에 같은 딜레이를 적용합니다. |
| `ReplayDelaySoundOnly` <sup>HM</sup> | Value=On\|Off\|Toggle | Program, ME 2, Preview에 딜레이가 보이는 동안, 그 화면을 Master 소리로 보내는 출력에 딜레이 소리만 내보냅니다(기본 꺼짐, 프로젝트에 저장). |
| `ReplayTrimIn` <sup>HM</sup> | Value=seconds, [Value2=clip number] | 저장한 클립의 IN 지점을 초 단위로 옮깁니다(+ = 뒤로). Value2를 비우면 마지막 클립. |
| `ReplayTrimOut` <sup>HM</sup> | Value=seconds, [Value2=clip number] | 저장한 클립의 OUT 지점을 초 단위로 옮깁니다(+ = 뒤로). Value2를 비우면 마지막 클립. |
| `ReplaySetEventName` <sup>HM</sup> | [Value=name], [Value2=clip number] | 저장한 클립의 이름을 정합니다(80자까지, 비우면 이름 없음). Value2를 비우면 마지막 클립. |
| `ReplayCameraSound` <sup>HM</sup> | Value=1-4, [Value2=Own\|None\|Master\|A–G\|input] | CAM과 함께 녹화할 소리를 고릅니다: 그 카메라 소리(기본), 없음, Master, 버스 A–G, 다른 입력. 바꾼 때부터 적용됩니다. |
| `ReplaySetSpeed` | Value=speed (1 = normal; above 4 = percent) | 리플레이 속도를 정합니다. |
| `ReplayChangeSpeed` | Value=change | 속도를 그만큼 바꿉니다. |
| `ReplayJumpFrames` | Value=frames (+/-) | 프레임 단위로 이동합니다. |
| `ReplayJumpSeconds` | Value=seconds (+/-) | 초 단위로 이동합니다. |
| `ReplayFastForward` |  | 2배속으로 앞으로 재생합니다. |
| `ReplayFastBackward` |  | 2배속으로 거꾸로 재생합니다. |
| `ReplayForward` |  | 재생 방향을 앞으로 합니다. |
| `ReplayReverse` |  | 재생 방향을 거꾸로 합니다. |
| `ReplaySelectChannelA` |  | 채널 A를 선택합니다. |
| `ReplaySelectChannelB` |  | 채널 B를 선택합니다. |
| `ReplaySelectChannelAB` |  | 두 채널을 모두 선택합니다. |
| `ReplayCamera1–4` |  | 선택한 채널을 카메라 1~4로 바꿉니다. |
| `ReplayACamera1–4` |  | 채널 A를 카메라 1~4로 바꿉니다. |
| `ReplayBCamera1–4` |  | 채널 B를 카메라 1~4로 바꿉니다. |

## Talent Cue · 프롬프터 (Talent/Prompter)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `TalentStart` <sup>HM</sup> |  | Talent Cue 타이머를 시작합니다. |
| `TalentPause` <sup>HM</sup> |  | 타이머를 일시정지합니다. |
| `TalentStartPause` <sup>HM</sup> |  | 타이머를 토글합니다. |
| `TalentReset` <sup>HM</sup> |  | 타이머를 리셋합니다. |
| `TalentAddTime` <sup>HM</sup> | Value=seconds (negative = less) | 시간을 더하거나 뺍니다. |
| `TalentMessage` <sup>HM</sup> | Value=message number (0 = hide) | 준비한 메시지를 보입니다 (0 = 숨김). |
| `TalentBlackout` <sup>HM</sup> |  | 출연자 화면 암전을 토글합니다. |
| `TalentBlackoutOn` <sup>HM</sup> |  | 출연자 화면을 암전합니다. |
| `TalentBlackoutOff` <sup>HM</sup> |  | 암전을 끝냅니다. |
| `PrompterPlay` <sup>HM</sup> |  | 프롬프터 스크롤을 시작합니다. |
| `PrompterPause` <sup>HM</sup> |  | 스크롤을 멈춥니다. |
| `PrompterPlayPause` <sup>HM</sup> |  | 스크롤을 토글합니다. |
| `PrompterFaster` <sup>HM</sup> |  | 분당 10단어 빠르게 합니다. |
| `PrompterSlower` <sup>HM</sup> |  | 분당 10단어 느리게 합니다. |
| `PrompterSpeed` <sup>HM</sup> | Value=words per minute | 속도를 정합니다 (5 단위, 최대 1000). |
| `PrompterNext` <sup>HM</sup> |  | 다음 블록으로 갑니다. |
| `PrompterPrevious` <sup>HM</sup> |  | 이전 블록으로 갑니다. |
| `PrompterLineForward` <sup>HM</sup> |  | 한 줄 앞으로 갑니다. |
| `PrompterLineBack` <sup>HM</sup> |  | 한 줄 뒤로 갑니다. |
| `PrompterBlack` <sup>HM</sup> | Value=on\|off (empty = toggle) | 프롬프터 화면을 검게 합니다. |

## 스코어보드 (Scoreboard)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `ScoreboardScore` <sup>HM</sup> | Input=scoreboard title, Value=A\|B,+N\|-N\|N | 팀 점수를 더하거나 빼거나 정합니다. |
| `ScoreboardPeriod` <sup>HM</sup> | Input, Value=+N\|-N\|N (default +1) | 피리어드를 바꿉니다. |
| `ScoreboardClock` <sup>HM</sup> | Input, Value=start\|stop\|startstop\|reset\|set,10:00\|up\|down | 경기 시계를 제어합니다 (up/down = 세는 방향). |
| `ScoreboardReset` <sup>HM</sup> | Input | 두 점수를 0, 피리어드를 1로 하고 시계를 리셋합니다. |

## 런다운 · 예약 · 스크립트 (Rundown & Schedule)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `RundownNext` <sup>HM</sup> |  | 런다운의 다음 항목으로 가서 실행합니다. |
| `RundownPrevious` <sup>HM</sup> |  | 이전 항목으로 가서 실행합니다. |
| `RundownGo` <sup>HM</sup> | Value=item number | 그 항목으로 가서 동작을 실행합니다. |
| `RundownReset` <sup>HM</sup> |  | 런다운을 처음 상태로 되돌립니다 (현재 항목·시간 초기화). |
| `ScheduleAdd` <sup>HM</sup> | Value=HH:MM[:SS],Function[,Input[,Value]], [SelectedName=name] | 매일 실행할 예약 함수를 추가합니다. |
| `ScheduleRemove` <sup>HM</sup> | Value=name or number (empty = all) | 예약 동작을 지웁니다 (빈 값 = 모두). |
| `ScriptStart` | Value=script name | 스크립트를 시작합니다. |
| `ScriptStop` | Value=script name | 스크립트를 멈춥니다. |
| `ScriptStopAll` |  | 모든 스크립트를 멈춥니다. |
| `MacroPress` <sup>HM</sup> | Value=page/key or the key's text | 매크로 패널 버튼을 눌렀다 뗍니다: 1/5 = 1페이지(왼쪽부터 번호, 또는 이름)의 5번 버튼 (왼쪽 위부터 차례로). |
| `MacroHold` <sup>HM</sup> | Value=page/key or the key's text | 매크로 패널 버튼을 길게 눌렀다 뗀 것처럼 '길게 누를 때'와 '손 뗄 때' 동작을 실행합니다. |
| `MacroPanelOn` <sup>HM</sup> | Value=page/key or the key's text | 다른 곳의 버튼(Companion, 컨트롤러)이 매크로 패널 버튼을 누르기 시작합니다: '누를 때' 동작, 또는 0.5초 뒤 '길게 누를 때' 동작. 뗄 때 MacroPanelOff를 보내세요. |
| `MacroPanelOff` <sup>HM</sup> | Value=page/key or the key's text&Duration=ms the button was down (optional) | 버튼에서 손을 뗍니다: '손 뗄 때' 동작을 실행합니다. 녹화·송출을 정지하는 '길게 누를 때' 동작은 이때, Duration이 500 ms 이상일 때만 실행됩니다. Duration을 보낼 수 없으면 MacroHold를 쓰세요. |
| `MacroPage` <sup>HM</sup> | Value=page number, name, next or previous | 매크로 패널의 페이지를 보여 줍니다 (버튼에 넣으면 그 버튼이 있는 판만 바뀝니다). |
| `MacroStopAll` <sup>HM</sup> |  | 아직 기다리는 매크로 단계를 모두 멈춥니다. |

## 창 · 화면 (Windows & UI)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `OpenWindow` <sup>HM</sup> | Value=rundown\|replay\|scopes\|remotestudio\|avsync\|videohub\|hyperdeck\|datasources\|scripts\|audiomixer\|prompter\|talentcue\|videocue\|multilayouts\|toolviewer\|videocall\|multiview\|ptz\|statistics\|clipstudio\|telestrator\|maclink\|demo | 도구 창을 엽니다. |
| `CloseWindow` <sup>HM</sup> | Value=window title or OpenWindow id | 제목이나 id가 맞는 창을 ⌘W처럼 닫습니다. |
| `ModuleAdd` <sup>HM</sup> | Value=audioMixer\|videoCue\|talentCue\|scoreboard\|replay\|ptz\|prompter\|audioPlayer\|macros | 메인 창에 모듈 열을 추가합니다. |
| `ModuleClose` <sup>HM</sup> | Value=module | 모듈 열을 닫습니다. |
| `ModuleToggle` <sup>HM</sup> | Value=module | 모듈 열을 열거나 닫습니다. |
| `SetMixerWidth` <sup>HM</sup> | Value=points (empty/auto = automatic) | 오디오 믹서 열 너비를 정합니다. |
| `MainWindowFullscreen` <sup>HM</sup> | Value=on\|off\|toggle | 스위처 창을 macOS 전체화면으로 바꿉니다. |
| `ShowInputProperties` <sup>HM</sup> | Input, Value=tab (0 General, 3 Position, 6 Layers…) | 입력 설정을 그 탭으로 엽니다. |
| `ToolViewerTools` <sup>HM</sup> | Value=up to 4 tools, e.g. videoCue,audioMixer | ToolViewer에 보일 도구를 정합니다 (최대 4개). |
| `ToolViewerLarge` <sup>HM</sup> | Value=tool or place 1–4 (empty = grid) | 도구 하나를 크게 보입니다. |
| `ToolViewerGrid` <sup>HM</sup> |  | 격자 보기로 돌아갑니다. |
| `ToolViewerFullscreen` <sup>HM</sup> |  | ToolViewer 전체화면을 토글합니다. |
| `DoNotDisturbOn` <sup>HM</sup> |  | 방해금지를 켭니다. |
| `DoNotDisturbOff` <sup>HM</sup> |  | 방해금지를 끕니다. |
| `DoNotDisturbOnOff` <sup>HM</sup> |  | 방해금지를 토글합니다. |
| `StartupCheck` <sup>HM</sup><br>같은 함수: `ShowStartupCheck` |  | 송출 전 점검 창(신호·오디오·저장 공간·네트워크·출력)을 엽니다. |
| `ResizeWindow` <sup>HM</sup> | Value=width,height | 첫 번째 창의 내용 크기를 바꿉니다. |
| `DemoStart` <sup>HM</sup> | Value=news\|talk\|sports\|concert\|basic | 체험 프로젝트를 엽니다 (도움말 › 체험 프로젝트). ON AIR·녹화 중에는 거절하고, 지금 프로젝트는 먼저 저장합니다. 예전 이름 interview(토크쇼), performance(콘서트)도 됩니다. 이 맥에서만 됩니다. |
| `DemoReturn` <sup>HM</sup> |  | 체험을 끝내고 체험 전 프로젝트를 그대로 다시 엽니다. 이 맥에서만 됩니다. |
| `FeaturesWindow` <sup>HM</sup> |  | 기능 켜기 창(⌘N)을 엽니다. 아무것도 켜거나 끄지 않습니다. |
| `FeatureOn` <sup>HM</sup> | Value=audiomixer\|audioplayer\|audiomatrix\|avsync\|ptz\|virtualptz\|ccu\|colormatch\|replay\|clipstudio\|titledesk\|rundown\|datasources\|prompter\|telestrator\|talentcue\|videocue\|scripts\|macros\|stingers\|multilayouts\|me2\|hyperdeck\|videohub\|remoteguests\|intercom\|remotestudio\|maclink\|auxmatrix\|toolsmenu\|toolviewer\|scopes\|multiview\|statistics\|backstage\|modules\|auplugins\|dlscheduled\|dlhotplug\|ndiuyvy\|framesync\|singlegpuwait\|ownclock\|lipsynccapture\|adaptivejitter\|chromiumoop | 기능을 켭니다. 설정의 토글과 같은 방법입니다(창은 띄우지 않음). 프로젝트와 출력은 바뀌지 않습니다. API로는 끌 수 없습니다. |
| `FeatureOpen` <sup>HM</sup> | Value=audiomixer\|audioplayer\|audiomatrix\|avsync\|ptz\|virtualptz\|ccu\|colormatch\|replay\|clipstudio\|titledesk\|rundown\|datasources\|prompter\|telestrator\|talentcue\|videocue\|scripts\|macros\|stingers\|multilayouts\|me2\|hyperdeck\|videohub\|remoteguests\|intercom\|remotestudio\|maclink\|auxmatrix\|toolsmenu\|toolviewer\|scopes\|multiview\|statistics\|backstage\|modules\|auplugins\|dlscheduled\|dlhotplug\|ndiuyvy\|framesync\|singlegpuwait\|ownclock\|lipsynccapture\|adaptivejitter\|chromiumoop | 기능이 꺼져 있으면 켜고, 그 창을 엽니다(이미 열려 있으면 앞으로). |

## 원격 게스트 · Remote Studio · 장비 (PTZ, HyperDeck, Videohub, MIDI)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `GuestCallStart` <sup>HM</sup> |  | 게스트 통화를 시작합니다 (설정에서 원격 게스트가 켜져 있어야 함). |
| `GuestCallStop` <sup>HM</sup> |  | 게스트 통화를 끝냅니다. |
| `GuestCallAdmit` <sup>HM</sup> | Value=guest | 대기 중인(또는 다시 들어온) 게스트를 들입니다. |
| `GuestCallAssign` <sup>HM</sup> | Value=guest,slot (0 = off the inputs) | 게스트를 게스트 입력에 올립니다. |
| `GuestCallLive` <sup>HM</sup> | Value=guest | 입력에 있는 게스트를 온에어로 표시합니다. |
| `GuestCallOffAir` <sup>HM</sup> | Value=guest | 게스트를 오프에어로 표시합니다. |
| `GuestCallReady` <sup>HM</sup> | Value=guest | 게스트를 준비됨으로 표시합니다. |
| `GuestCallNotReady` <sup>HM</sup> | Value=guest | 게스트를 준비 안 됨으로 표시합니다. |
| `GuestCallMute` <sup>HM</sup> | Value=guest | 게스트를 음소거합니다. |
| `GuestCallUnmute` <sup>HM</sup> | Value=guest | 게스트 음소거를 풉니다. |
| `GuestCallHangUp` <sup>HM</sup> | Value=guest | 게스트 연결을 끊습니다. |
| `GuestCallChat` <sup>HM</sup> | Value=text or guest,text | 모두 또는 게스트 한 명에게 채팅을 보냅니다. |
| `GuestCallPin` <sup>HM</sup> | Value=text or guest,text | 모두 또는 게스트 한 명에게 고정 메시지를 보냅니다. |
| `GuestCallName` <sup>HM</sup> | Value=name | 통화 이름을 정합니다 (통화 중에는 불가). |
| `GuestCallReturnVideo` <sup>HM</sup> | Value=program\|preview\|input | 게스트에게 돌려보낼 영상을 정합니다. |
| `GuestCallReturnAudio` <sup>HM</sup> | Value=minus\|off\|master\|A–G | 게스트에게 돌려보낼 소리를 정합니다. |
| `IntercomStart` <sup>HM</sup> |  | 폰 인터컴을 시작합니다. |
| `IntercomStop` <sup>HM</sup> |  | 폰 인터컴을 끝냅니다. 들어온 폰이 모두 끊어집니다. |
| `IntercomToggle` <sup>HM</sup> |  | 폰 인터컴을 시작하거나 끝냅니다. |
| `IntercomWindow` <sup>HM</sup> |  | 인터컴 창을 엽니다. 인터컴을 시작하지는 않습니다. |
| `IntercomTalk` <sup>HM</sup> | Value=number, role, all or directors | 그 번호에게 말하기를 켜거나 끕니다 (다시 누를 때까지 켜 둡니다). 그 번호가 호출 중이면 응답합니다. 다른 컴퓨터에서는 원격 제어에 비밀번호가 있을 때만 됩니다. |
| `IntercomTalkOn` <sup>HM</sup> | Value=number, role, all or directors | 그 번호에게 말하기를 켭니다. IntercomTalkOff까지 켜져 있습니다. 누르는 동안만 말하려면 IntercomTalkHold를 쓰세요. |
| `IntercomTalkHold` <sup>HM</sup> | Value=number, role, all or directors | 버튼을 누르는 동안 그 번호에게 말합니다. 1초마다 다시 보내세요. 마지막으로 보낸 뒤 3초가 지나면 저절로 꺼지고, IntercomTalkOff로 바로 꺼집니다. |
| `IntercomTalkOff` <sup>HM</sup> | [Value=number, role, all or directors] | 그 번호에게 말하기를 끕니다 (버튼을 뗄 때). 비우면 모두 끕니다. |
| `IntercomListen` <sup>HM</sup> | Value=number;on\|off\|toggle | 그 번호 듣기를 켜거나 끕니다. |
| `IntercomVolume` <sup>HM</sup> | Value=number;0-100\|+5\|-5 | 그 번호의 소리 크기를 정하거나(0–100), 올리고 내립니다(+5, -5). |
| `IntercomCall` <sup>HM</sup> | Value=number, role, all or directors | 그 번호를 호출합니다 (호출음과 진동). |
| `IntercomReply` <sup>HM</sup> | [Value=number] | 가장 최근 호출에, 또는 그 번호의 호출에 응답하고 그 사람에게 말하기를 켭니다. |
| `IntercomCallClear` <sup>HM</sup> | [Value=number] | 그 번호의 호출을 응답하지 않고 지웁니다. 비우면 모두 지웁니다. |
| `IntercomMicMute` <sup>HM</sup> | [Value=on\|off\|toggle] | 인터컴의 내 마이크를 끄거나 켭니다. 비우면 바꿉니다. |
| `IntercomSoundMute` <sup>HM</sup> | [Value=on\|off\|toggle] | 인터컴 소리를 모두 끄거나 켭니다. 비우면 바꿉니다. |
| `IntercomTally` <sup>HM</sup> | Value=number;program\|preview\|off\|unknown | 탈리를 “번호만”으로 둔 번호의 탈리를 정합니다. |
| `IntercomPicture` <sup>HM</sup> | [Value=on\|off\|toggle\|directors\|everyone] | 폰에 보내는 방송 화면을 켜거나 끄고, 감독만 볼지 모두 볼지 정합니다. 비우면 켜고 끄기를 바꿉니다. |
| `RemoteStudioConnect` <sup>HM</sup> | Value=link name (empty = first) | Remote Studio 연결을 켭니다. |
| `RemoteStudioDisconnect` <sup>HM</sup> | Value=link name | Remote Studio 연결을 끊습니다. |
| `RemoteStudioToggle` <sup>HM</sup> | Value=link name | Remote Studio 연결을 토글합니다. |
| `PTZMoveUp/Down/Left/Right/UpLeft/UpRight/DownLeft/DownRight` | Input=camera, [Value=speed 0–1] | PTZMoveStop까지 PTZ 카메라를 움직입니다. |
| `PTZMoveStop` | Input=camera | 움직임을 멈춥니다. |
| `PTZHome` | Input=camera | 홈 위치로 갑니다. |
| `PTZZoomIn` | Input=camera, [Value=speed 0–1] | 줌인합니다. |
| `PTZZoomOut` | Input=camera, [Value=speed 0–1] | 줌아웃합니다. |
| `PTZZoomStop` | Input=camera | 줌을 멈춥니다. |
| `PTZFocusAuto` | Input=camera | 자동 초점으로 합니다. |
| `PTZFocusManual` | Input=camera | 수동 초점으로 합니다. |
| `PTZFocusNear` | Input=camera, [Value=speed 0–1] | 초점을 가깝게 합니다. |
| `PTZFocusFar` | Input=camera, [Value=speed 0–1] | 초점을 멀게 합니다. |
| `PTZFocusStop` | Input=camera | 초점 이동을 멈춥니다. |
| `PTZPresetRecall` <sup>HM</sup> | Input=camera, Value=preset (0–255) | 카메라 프리셋을 불러옵니다. |
| `PTZPresetStore` <sup>HM</sup> | Input=camera, Value=preset (0–255) | 지금 위치를 프리셋으로 저장합니다. |
| `PTZMoveToVirtualInputPosition` | Input=camera | HongMix에는 PTZ 가상 입력이 없어 카메라의 Preview 프리셋(없으면 첫 프리셋)을 불러옵니다. |
| `PTZMoveToVirtualInputPositionByIndex` | Input=camera, Value=index (0-based) | 카메라 프리셋 목록의 n번째(0부터)를 불러옵니다. |
| `PTZCreateVirtualInput` | Input=camera | 오류를 돌려줍니다. PTZPresetStore를 쓰세요. |
| `PTZUpdateVirtualInput` | Input=camera | 오류를 돌려줍니다. PTZPresetStore를 쓰세요. |
| `PTZSetCamera` <sup>HM</sup> | Input=camera, Value=viscaIP\|viscaTCP\|viscaUDP\|ndi,host[,port[,address]] | 입력 카메라의 제어 방식과 주소를 정하고 다시 연결합니다. |
| `PTZTrackStart` <sup>HM</sup> | Input=camera, [Value=Close\|Waist\|Full\|None] | 가운데에 가까운 사람을 따라가기 시작합니다 (Value는 샷, None = 줌 안 함). |
| `PTZTrackToggle` <sup>HM</sup> | Input=camera, [Value=shot] | 추적을 시작하거나 멈춥니다. |
| `PTZTrackShot` <sup>HM</sup> | Input=camera, Value=Close\|Waist\|Full\|None | 추적 샷만 정합니다. |
| `PTZTrackStop` <sup>HM</sup> | Input=camera | 추적을 멈춥니다. |
| `PTZTrackZoom` <sup>HM</sup> | Input=camera, Value=On\|Off\|Toggle | 사람이 가까워지거나 멀어지면 줌을 따라 바꿉니다. |
| `PTZTrackPanLock` <sup>HM</sup> | Input=camera, Value=On\|Off\|Toggle | 추적 중 좌우 이동을 고정합니다. |
| `PTZTrackTiltLock` <sup>HM</sup> | Input=camera, Value=On\|Off\|Toggle | 추적 중 상하 이동을 고정합니다. |
| `CCUSelect` <sup>HM</sup> | Input=camera | CCU 패널이 조정할 카메라를 고릅니다. |
| `CCUSet` <sup>HM</sup> | [Input=camera], Value=iris\|gain\|shutter\|nd\|wb\|tint\|masterblack\|whiter\|whiteg\|whiteb\|gammar\|gammag\|gammab\|blackr\|blackg\|blackb\|saturation\|contrast\|hue\|detail\|knee\|bars\|autoiris,number | CCU 조정 값을 패널에 보이는 숫자로 정합니다 (F2.8 → 2.8, +6 dB → 6, 1/50 → 50, 5600K → 5600, 페인트 −100…100, detail·knee·bars·autoiris는 on/off). |
| `CCUStep` <sup>HM</sup> | [Input=camera], Value=iris\|gain\|shutter\|nd\|wb\|tint\|masterblack\|whiter\|whiteg\|whiteb\|gammar\|gammag\|gammab\|blackr\|blackg\|blackb\|saturation\|contrast\|hue\|detail\|knee\|bars\|autoiris,up\|down[,steps] | CCU 조정 값을 카메라 값 목록에서 한 칸(또는 n칸) 올리거나 내립니다. |
| `CCUAWB` <sup>HM</sup> | [Input=camera] | 카메라 자동 화이트 밸런스(원푸시)를 합니다. |
| `CCUABB` <sup>HM</sup> | [Input=camera] | 카메라 자동 블랙 밸런스를 합니다 (프로토콜에 있을 때). |
| `CCUAF` <sup>HM</sup> | [Input=camera] | 카메라 원푸시 자동 초점을 합니다. |
| `CCUCall` <sup>HM</sup> | [Input=camera] | CALL: CAM 키가 깜박입니다 (프로토콜이 되면 카메라 탤리 램프도). |
| `CCUBars` <sup>HM</sup> | [Input=camera], [Value=on\|off\|toggle] | 카메라 컬러바를 켜고 끕니다. |
| `CCUDetail` <sup>HM</sup> | [Input=camera], [Value=on\|off\|toggle] | 디테일(샤프닝)을 켜고 끕니다. |
| `CCUKnee` <sup>HM</sup> | [Input=camera], [Value=on\|off\|toggle] | 니(Knee)를 켜고 끕니다. |
| `CCUAutoIris` <sup>HM</sup> | [Input=camera], [Value=on\|off\|toggle] | AUTO IRIS를 켜고 끕니다. |
| `CCUPanelActive` <sup>HM</sup> | [Value=on\|off\|toggle] | PANEL ACTIVE(켬) 또는 잠금(끔): 잠그면 어떤 조정도 카메라에 가지 않습니다. |
| `CCUCoarse` <sup>HM</sup> | [Value=on\|off\|toggle] | COARSE: 노브·조이스틱·CCUStep이 4칸씩 움직입니다. |
| `CCUScene` <sup>HM</sup> | [Input=camera], Value=recall\|store,1–6 | 카메라의 CCU 장면 1–6을 불러오거나 저장합니다 (HongMix에 저장). |
| `CCUSetCamera` <sup>HM</sup> | Input=camera, Value=protocol,host[,port[,id]] | 카메라 제어 프로토콜(visca, sonyVISCA, blackmagic, atem, panasonicPTZ, canon, sony, sonyHDC, none)과 주소를 정합니다. id = ATEM 카메라 번호 또는 VISCA 주소. |
| `HyperDeckPlay` <sup>HM</sup> | [Device=number or name] | HyperDeck을 재생합니다 (Device, 없으면 Input=에 연결된 덱, 없으면 첫 덱). |
| `HyperDeckStop` <sup>HM</sup> | [Device=number or name] | 덱을 멈춥니다. |
| `HyperDeckPlayPause` <sup>HM</sup> | [Device=number or name] | 재생을 토글합니다. |
| `HyperDeckRecord` <sup>HM</sup> | [Device=number or name] | 녹화를 시작합니다. |
| `HyperDeckRecordToggle` <sup>HM</sup> | [Device=number or name] | 녹화를 토글합니다. |
| `HyperDeckRewind` <sup>HM</sup> | [Device=number or name] | 클립 처음으로 갑니다. |
| `HyperDeckNext` <sup>HM</sup> | [Device=number or name] | 다음 클립으로 갑니다. |
| `HyperDeckPrevious` <sup>HM</sup> | [Device=number or name] | 이전 클립으로 갑니다. |
| `HyperDeckCue` <sup>HM</sup> | [Device=number or name], Value=clip number | 클립을 큐합니다. |
| `HyperDeckRecordAll` <sup>HM</sup> |  | 모든 덱에서 녹화를 시작합니다. |
| `HyperDeckStopAll` <sup>HM</sup> |  | 모든 덱을 멈춥니다. |
| `VideohubRoute` <sup>HM</sup> | [Device], Value=output,input (number or label) | Videohub 입력을 출력으로 연결합니다. |
| `VideohubSetInputLabel` <sup>HM</sup> | [Device], Value=number,name | Videohub 입력 이름을 바꿉니다. |
| `VideohubSetOutputLabel` <sup>HM</sup> | [Device], Value=number,name | Videohub 출력 이름을 바꿉니다. |
| `MIDILearn` <sup>HM</sup> | Value=Function\|Input\|Value (empty/cancel = stop) | 다음 MIDI 메시지를 그 함수에 연결합니다. |
| `MIDIEnable` <sup>HM</sup> | Value=on\|off (empty = toggle) | MIDI 제어를 켜고 끕니다. |
| `VirtualPTZCreate` <sup>HM</sup> | Input=source, Value=name[,name…][,start=center\|full\|people] | 가상 PTZ 입력을 만듭니다. 원본 화면의 일부를 움직이며 보여 줍니다(다시 디코딩하지 않음). 이름마다 입력 하나. start=people이면 화면에서 찾은 사람을 차례로 잡고, 남는 이름은 모두를 잡는 투샷이 됩니다. |
| `VirtualPTZSelect` <sup>HM</sup> | Input=Virtual PTZ | 창·조이스틱과 Input 없는 함수가 다룰 가상 PTZ 입력을 고릅니다. |
| `VirtualPTZPan` <sup>HM</sup> | [Input=Virtual PTZ], [Value=step −1…1] | 상자를 너비의 비율만큼 왼쪽(−)·오른쪽(+)으로 옮깁니다(기본 0.1). 자동 따라가기는 꺼집니다. |
| `VirtualPTZTilt` <sup>HM</sup> | [Input=Virtual PTZ], [Value=step −1…1] | 상자를 높이의 비율만큼 위(−)·아래(+)로 옮깁니다(기본 0.1). 자동 따라가기는 꺼집니다. |
| `VirtualPTZZoom` <sup>HM</sup> | [Input=Virtual PTZ], [Value=step] | 줌인(+0.1 = 10% 가깝게, 기본) 또는 줌아웃(−)합니다. 자동 따라가기는 꺼집니다. |
| `VirtualPTZSetBox` <sup>HM</sup> | [Input=Virtual PTZ], Value=x,y,w[,smooth] | 상자를 정합니다: 왼쪽 위 모서리와 너비(원본의 0…1, 높이는 출력 비율대로). smooth를 붙이면 부드럽게 움직입니다. |
| `VirtualPTZRecallPreset` <sup>HM</sup> | [Input=Virtual PTZ], Value=preset | 입력의 프리셋을 불러옵니다(방송 중이거나 '한 카메라' 모드면 부드럽게). |
| `VirtualPTZSavePreset` <sup>HM</sup> | [Input=Virtual PTZ], Value=preset (1–99)[,name] | 지금 상자를 프리셋으로 저장합니다. |
| `VirtualPTZFollowOn / VirtualPTZFollowOff / VirtualPTZFollowOnOff` <sup>HM</sup> | [Input=Virtual PTZ] | 고른 사람 자동 따라가기 켜기 / 끄기 / 전환. 줌은 하지 않고 상자 크기를 그대로 둡니다. |
| `VirtualPTZFollowFace` <sup>HM</sup> | [Input=Virtual PTZ], Value=A\|B\|C\|D | 사람 A–D(가상 PTZ 창에 보이는 글자)를 따라가고 자동 따라가기를 켭니다. |
| `VirtualPTZSpeed` <sup>HM</sup> | [Input=Virtual PTZ], Value=0–1 | 따라가기 속도: 0 = 부드럽게, 1 = 빠르게. |
| `VirtualPTZMode` <sup>HM</sup> | [Input=Virtual PTZ], Value=Cut\|Glide | Cut = 따로 있는 카메라(기본). Glide = 움직이는 한 카메라: 같은 원본의 다른 가상 PTZ 입력에서 넘어오면 상자가 그 자리에서 미끄러져 옵니다. |
| `VirtualPTZJoystickSpeed` <sup>HM</sup> | [Input=Virtual PTZ], Value=0.05…1 | 가상 PTZ 입력의 PTZ Control 속도 노브: 조이스틱·줌 페이더·W A S D · Q E 키로 움직이는 빠르기 (0.05…1, 기본 0.6). 따라가기 속도(VirtualPTZSpeed)와는 따로입니다. |
| `VirtualPTZSmooth` <sup>HM</sup> | [Input=Virtual PTZ], Value=0…2 | 가상 PTZ 입력의 PTZ Control 부드럽게 노브: 조이스틱·줌·키 움직임이 서서히 시작·정지하는 시간 (0…2초, 기본 0.3). |

## 지원하지 않는 함수

아래 함수(이름이 이렇게 시작하는 것)는 공통 형식에는 있지만 HongMix가 일부러 구현하지 않았고 `Not supported in HongMix: 이름`으로 답합니다. 리플레이 함수 중 위 표에 없는 것도 같은 답을 합니다.

- `PlayList…`
- `NextPlayList`
- `PreviousPlayList`
- `SelectPlayList`
- `StartPlayList`
- `StopPlayList`
- `VideoCall…`
- `ListPlayOut`
- `ListExport`
- `ListShowHide`
- `AudioPlugin…` (구현된 것 제외: `AudioPluginAdd`, `AudioPluginRemove`, `AudioPluginBypass`, `AudioPluginParam`, `AudioPluginShow`, `AudioPluginManager`)
- `BusAAudioPlugin…`
- `BusBAudioPlugin…`
- `BusXAudioPlugin…`
- `MasterAudioPlugin…`
- `NDICommand`
- `NDIStartRecording`
- `NDIStopRecording`
- `PreviewOverlayInput…`
- `SetDynamicInput…`
- `SelectCategory`
- `SetPictureEffect…`
- `SetPictureTransition`
- `VideoDelay…`
- `SaveVideoDelay`
- `AutoPlayFirst…`
- `AutoPlayNext…`
- `AudioChannelMatrix…`
- `SetVolumeChannelMixer`
- `ColourCorrectionAuto`
- `InputPreview…`
- `WaitForCompletion`
- `LivePause…`
- `LivePlayPause`
- `KeyPress`
- `LastPreset`
- `OpenPreset`
- `SavePreset`
- `WriteDurationToRecordingLog`

`Script…`은 코드의 미지원 목록에 있지만 위 스크립트 함수가 먼저 받습니다. 표에 없는 스크립트 함수는 `Unknown function`으로 답합니다.

## 부록: 시험용 함수 (Test hooks)

개발·스크린샷용 함수입니다. 방송 중에는 쓰지 마세요. '이 맥만'인 함수는 다른 기기에서 부르면 `Only from this Mac`으로 거절합니다.

| 함수 | 파라미터 | 동작 | 부를 수 있는 곳 |
|---|---|---|---|
| `BrowserEvalJS` <sup>HM</sup> | Input=browser, Value=JavaScript | 페이지에서 JavaScript를 실행하고 결과를 상태 줄에 보입니다. | 이 맥만 |
| `TestReplaceFile` <sup>HM</sup> | Input, Value=path | Finder ⌘-드롭 파일 교체를 실행합니다 (먼저 묻습니다). | 이 맥만 |
| `DismissSheet` <sup>HM</sup> | Value=1\|2 | 열린 시트를 버튼 1·2로 답합니다. | 이 맥만 |
| `SnapshotAllWindows` <sup>HM</sup> | Value=folder | 보이는 HongMix 창마다 PNG로 저장합니다. | 이 맥만 |
| `SnapshotView` <sup>HM</sup> | Value=name,path | 화면 밖에서 뷰를 그려 저장합니다 (잠긴 화면에서도). | 이 맥만 |
| `SnapshotMultiView` <sup>HM</sup> | Value=on\|off\|path | on: 출력 없이 Output 2를 그립니다. 경로: 첫 MultiView를 PNG로 저장. off: 멈춤. | 이 맥만 |
| `MainWindowSize` <sup>HM</sup> | Value=width,height[,window] | 스위처 창(또는 ID·제목으로 고른 도구 창)의 내용 크기를 정합니다 (화면 크기 제한 없음). | 이 맥만 |
| `SetLanguage` <sup>HM</sup> | Value=ko\|en\|nl\|fr\|es\|pl\|hi | 설정 › 일반처럼 HongMix 언어를 바꿉니다. | 이 맥만 |
| `DataSourceSet` <sup>HM</sup> | Value=Name,key,value | 데이터 소스 설정(format, path, header, transpose, poll, autonextseconds, url)을 바꾸고 다시 읽습니다. | 이 맥만 |
| `DataSourceRemove` <sup>HM</sup> | Value=Name | 데이터 소스와 그 연결을 지웁니다. | 이 맥만 |
| `DataSourceDump` <sup>HM</sup> | Value=Name,file | 데이터 소스의 제목·행·선택 행·상태를 JSON으로 씁니다. | 이 맥만 |
| `DataSourceResolve` <sup>HM</sup> | Value=file,address | 데이터 소스 주소를 HongMix가 실제로 읽는 주소로 바꿔 씁니다 (Google Sheets → CSV). | 이 맥만 |
| `DataSourceTabs` <sup>HM</sup> | Value=file,address | 공개 Google Sheet의 탭 수를 씁니다. | 이 맥만 |
| `DataSourcePathTree` <sup>HM</sup> | Value=Name,file | 데이터 소스의 경로 찾기 트리(배열·반복 요소·Excel 시트와 행 수)를 JSON으로 씁니다. | 이 맥만 |
| `UIAudit` <sup>HM</sup> | Value=file[,press\|menubar][,window] | QC: 보이는 창의 모든 버튼을 JSON으로 씁니다 (press: 안전한 버튼을 눌러 화면이 바뀌는지 기록). menubar: 메뉴 막대의 모든 항목을 적고, 동작이 없는 항목을 알려 줍니다. | 이 맥만 |
| `DataSourceFindPath` <sup>HM</sup> | Value=Name\|close | 데이터 소스 창을 열고 그 소스의 경로 찾기를 엽니다. | 이 맥만 |
| `TitleDump` <sup>HM</sup> | Input=… Value=file | 타이틀의 모든 필드(텍스트, 색, 보이기, 이미지)를 JSON으로 씁니다. | 이 맥만 |
| `TestDump` <sup>HM</sup> | Value=file | 입력(슬라이드 수 포함)과 Video Cue·Audio Player 개수를 JSON으로 씁니다. | 이 맥만 |
| `TitleImportTest` <sup>HM</sup> | Value=file, SelectedName=file | 디자인 파일을 새 타이틀로 가져오고(H 타이틀 데스크에 끌어놓기와 같은 경로) 결과(레이어, 보고서 항목, 새 입력)를 JSON으로 씁니다. | 이 맥만 |
| `ProjectSaveTo` <sup>HM</sup> | Value=file | 파일 › 저장처럼 프로젝트를 파일로 저장합니다. | 이 맥만 |
| `ProjectOpenFrom` <sup>HM</sup> | Value=file | 파일 › 열기처럼 프로젝트 파일을 엽니다 (창·확인 없이). | 이 맥만 |
| `CaptionCorrect` <sup>HM</sup> | Value=outfile\|csv\|text | 자막 교정 CSV를 적용한 결과 문장을 씁니다. | 이 맥만 |
| `AVSyncOpen` <sup>HM</sup> | Input, Value=face\|flash | 그 입력으로 A/V 싱크 측정 창을 엽니다 (face = 얼굴 싱크 검사, flash = 정밀). | 이 맥만 |
| `AVSyncClose` <sup>HM</sup> |  | A/V 싱크 측정 창을 ⌘W처럼 닫습니다 (측정·검사가 멈춥니다). | 이 맥만 |
| `SnapshotWindow` <sup>HM</sup> | [Value=path] | 모니터를 포함한 메인 창을 PNG로 저장합니다. | 이 맥만 |
| `ClickWindow` <sup>HM</sup> | Value=title\|sheet,x,y | 그 창에 클릭을 보냅니다 (실제 포인터는 움직이지 않음). | 이 맥만 |
| `DoubleClickWindow` <sup>HM</sup> | Value=title,x,y | 그 창에 더블클릭을 보냅니다 (실제 포인터는 움직이지 않음). | 이 맥만 |
| `KeyWindow` <sup>HM</sup> | Value=title,keycode[,shift\|cmd\|down\|up] | 그 창에 키 누름을 보냅니다. 실제 키보드처럼 처리됩니다 (키보드는 건드리지 않음). | 이 맥만 |
| `TypeWindow` <sup>HM</sup> | Value=title,text | 그 창의 선택된 칸에 글자를 입력합니다. | 이 맥만 |
| `DragWindow` <sup>HM</sup> | Value=title\|sheet,x,y,x2,y2 | 그 창에 드래그를 보냅니다. | 이 맥만 |
| `TestScreensChanged` <sup>HM</sup> |  | macOS 화면 구성 변경 알림을 흉내 냅니다. | 이 맥만 |
| `ShowFocusApproval` <sup>HM</sup> |  | 방해금지 승인 시트를 보입니다. | 이 맥만 |
| `TestHitTest` <sup>HM</sup> | Value=title,x,y | 그 위치에 있는 뷰 클래스 이름을 돌려줍니다. | 이 맥만 |
| `TestReframeOutput` <sup>HM</sup> | Value=url,9:16\|1:1\|original,crop\|blur\|black[,height][,fx][,start] | 'Reframe Test' 송출 출력을 만들거나 다시 설정합니다. | 이 맥만 |
| `OutputWindowFill` <sup>HM</sup> |  | 출력 창의 초록 버튼(채우기) 동작을 실행합니다. | 모든 기기 |
| `OutputWindowZoomButton` <sup>HM</sup> |  | 출력 창의 초록 버튼을 실제로 클릭합니다. | 모든 기기 |
| `OutputWindowSystemFullScreen` <sup>HM</sup> |  | 출력 창에 ⌃⌘F를 실행합니다. | 모든 기기 |
| `OutputWindowExit` <sup>HM</sup> |  | 출력 창에 Esc를 실행합니다. | 모든 기기 |
| `ColorMatchTest` <sup>HM</sup> | Input=reference, Value=targets[;chart\|scene\|face[;parade\|vector\|wave]] | 그 기준·대상으로 카메라 색 맞춤 창을 엽니다 (시험용). | 이 맥만 |
| `TelestratorTest` <sup>HM</sup> | Value=state\|reset | Telestrator 상태를 답합니다 (시험용). | 이 맥만 |
| `ClipStudioTest` <sup>HM</sup> | Value=state\|live\|play\|seek:<s>\|mark:<1-9>\|playall\|open:<file>\|away:<item>\|air[:<item>]\|item[:play,restart,next,previous,<s>]\|export\|export916\|fcpxml\|xmeml | Clip Studio를 조작하고 상태를 답합니다 (시험용). | 이 맥만 |
| `StingerSettingsTab` <sup>HM</sup> | Value=1–4 | Stinger 설정을 그 탭으로 엽니다 (시험용). | 이 맥만 |
| `DismissModal` <sup>HM</sup> | Value=1\|2 | 앱 모달 경고창에 답합니다 (버튼 1 또는 2). | 이 맥만 |
| `TestCloseButton` <sup>HM</sup> |  | 스위처 창의 빨간 닫기 버튼을 누릅니다. | 이 맥만 |
| `TestGuestCall` <sup>HM</sup> | Value=number | 통화 모델에 더미 게스트를 그 수만큼 넣습니다 (0 = 없음). 네트워크는 쓰지 않습니다. | 이 맥만 |
| `TestMenu` <sup>HM</sup> | Value=Menu/Item[/Sub] | 메뉴 막대 항목을 누릅니다. | 이 맥만 |
| `TestOpenProject` <sup>HM</sup> | Value=/path/name.bmix | 파일 › 열기처럼 프로젝트 파일을 엽니다 (opened / not opened). | 이 맥만 |
| `TestReopen` <sup>HM</sup> |  | Dock 아이콘 클릭과 같은 동작을 합니다 (shown / nothing to show). | 이 맥만 |
| `TestSaveProject` <sup>HM</sup> | Value=/path/name.bmix | 저장과 같은 방법으로 프로젝트를 그 파일에 저장합니다. | 이 맥만 |
| `TitleHoldPlay` <sup>HM</sup> | Input=title, Value=1\|0 | 1: 송출 중 IN→OUT 사이를 재생, 0: IN 프레임에서 멈춤. | 이 맥만 |
| `TestFeatureOff` <sup>HM</sup> | Value=feature id | 기능 켜기 창의 끄기와 같은 동작을 합니다 (off / locked: 이유). | 이 맥만 |
| `NonModalPress` <sup>HM</sup> | Value=alert id,return\|1\|2\|3 | 떠 있는 경고창에서 Return이나 버튼을 누릅니다. | 이 맥만 |
| `TestCaptionLine` <sup>HM</sup> | Value | 인식기 없이 실시간 자막의 다 말한 한 줄(Value=문장 또는 문장\|번역, "clear"는 지우기, "off"는 시험 끝)을 숨김 자막 출력으로 보냅니다. 보낸·건너뛴 줄 수와 출력마다 남은 양을 알려 줍니다. | 이 맥만 |
| `TestReplayDelayPending` <sup>HM</sup> | Value=A\|B,change\|live\|toobig\|clear | 딜레이 채널의 질문 상자(온에어 중 변경, 온에어 중 LIVE, 버퍼보다 긺)를 화면 확인용으로 띄웁니다; clear 로 닫습니다. | 이 맥만 |
| `TestPressButton` <sup>HM</sup> | Value=window\|label part[\|n[\|frame]] | 창의 버튼 하나를 접근성(accessibility)으로 누릅니다 — 클릭과 같습니다(QC). 누른 버튼 이름을, 없으면 그 창의 버튼 이름들을 돌려줍니다. \|frame 을 붙이면 누르지 않고 위치(창 내용 기준, 왼쪽 위부터 포인트)만 돌려줍니다. | 이 맥만 |
| `TestReplayCamFrames` <sup>HM</sup> |  | 리플레이 창의 채널별 CAM 버튼 위치(창 기준 포인트, 가운데·크기)를 돌려줍니다 — 클릭 시험용(QC). | 이 맥만 |
| `TestClipClock` <sup>HM</sup> | Value=mode,phase,ppm | 클립 시계를 밀거나 어긋나게 합니다 — 타이밍 시험용(QC). | 이 맥만 |
| `TestEncodeLoad` <sup>HM</sup> | Value=text | 인코딩이 그만큼(%) 필요한 것처럼 셉니다(100 = 실제대로) — 인코더 부하 경고 시험용(QC). | 이 맥만 |
| `TestEncoderTest` <sup>HM</sup> | Value=start\|cancel\|clear\|old\|report | 인코딩 테스트를 창 없이 시작·취소·지우기 하거나 결과를 돌려줍니다(QC). | 이 맥만 |
| `TestFirstRun` <sup>HM</sup> | Value=text | 첫 실행 화면을 띄우거나 단계를 바꾸거나 닫습니다(QC). | 이 맥만 |
| `TestRecordingStop` <sup>HM</sup> | Value=close\|folder:/path | "녹화가 멈췄습니다" 알림의 버튼을 누릅니다(QC). | 이 맥만 |
| `TestReplayClear` <sup>HM</sup> |  | 리플레이 설정의 "녹화본과 이벤트 모두 지우기"를 누릅니다. 확인 창도 그대로 뜹니다 (점검용). | 이 맥만 |
| `TestReplayTrace` <sup>HM</sup> | Value=text | 리플레이 타이밍 기록을 남기고 돌려주며, 디스크·멈춤 시험을 준비합니다(QC). | 이 맥만 |
| `TestGuestReturn` <sup>HM</sup> | Value=\|crash\|viewurl | Remote Guests 리턴 피드의 상태와 보내는 페이지(webkit / cef)를 돌려줍니다. crash 는 WebKit 페이지 프로세스가 죽은 것처럼 만듭니다(QC). viewurl 은 게스트가 리턴 피드를 보는 링크를 돌려줍니다. | 이 맥만 |
| `TestVPTZDrive` <sup>HM</sup> | Value=x,y,z\|raw:x,y,z | 선택한 가상 PTZ 입력을 PTZ Control 조종판처럼 움직입니다(−1…1, 속도·부드럽게 적용; 0,0,0 = 놓기). raw: 는 3.0.1처럼 엔진 조이스틱을 바로 씁니다(QC). | 이 맥만 |
| `TestVPTZBox` <sup>HM</sup> |  | 선택한 가상 PTZ 입력의 지금 상자: cx,cy,w (QC). | 이 맥만 |
| `TestWindowIDs` <sup>HM</sup> |  | 모든 창의 식별자(+ 보임, − 안 보임)와 앱이 숨겨져 있는지 알려 줍니다. | 이 맥만 |
| `TestRestoreBackup` <sup>HM</sup> | Value=1–3 | 시작 창의 되살리기 버튼 (보관된 세션 1–3). | 이 맥만 |
| `ScrollWindowToEnd` <sup>HM</sup> | Value=window title | 그 창의 첫 스크롤 영역을 끝까지 내립니다 (화면 점검). | 이 맥만 |
| `TestBlockMain` <sup>HM</sup> | Value=ms (1–20000) | 메인 스레드를 그 시간만큼 멈춥니다 (응답 없는 디스크 흉내). 멈춤 감시 기록과 출력이 계속 도는지 점검합니다. | 이 맥만 |
| `TestSlowDisk` <sup>HM</sup> | Value=ms (0 = off, ≤ 60000) | 파일 확인(디스크 접근)마다 그 시간만큼 더 걸리게 합니다 (응답 없는 디스크 흉내). 앱과 API가 계속 답하는지 점검합니다. 0 = 끄기. | 이 맥만 |
| `TestUpdate` <sup>HM</sup> | Value=state\|start\|cancel\|install\|later\|back | 업데이트 막대의 버튼과 같은 동작을 합니다. state는 업데이트 상태를 알려 줍니다. | 이 맥만 |
| `HoldWindow` <sup>HM</sup> | Value=title,x,y[,seconds] | 그 창에서 마우스 버튼을 누르고 그 시간(초) 뒤에 놓습니다 (실제 포인터는 움직이지 않음). | 이 맥만 |
| `TestIntercom` <sup>HM</sup> | Value=state\|relay:on\|relay:off\|lab:ws address\|sdk:path\|page:local\|link:number\|inputs\|demo:on\|demo:off | 인터컴 시험용(QC). HongMix를 환경 변수 HONGMIX_INTERCOM_TEST=1로 켰을 때만, 이 Mac에서 바로 부를 때만 됩니다: 상태를 돌려주고, 중계 연결만 쓰게 하고, 인터넷 없이 시험할 서버와 SDK 파일을 정하고, 초대 링크를 돌려주고, 체험용 사람을 채웁니다. | 이 맥만 |
| `TestMacLink` <sup>HM</sup> | Value=state\|role:off, main or sub\|port:number\|pin:six digits\|pair:host:port,PIN\|unpair\|remote:replay=on\|allow:replay=off\|remove\|cut\|stall | 맥 연결 시험용(QC). HongMix를 환경 변수 HONGMIX_MACLINK_TEST=1(이 Mac 안에서만, 알리지 않음) 또는 2로 켰을 때만, 이 Mac에서 바로 부를 때만 됩니다: 맥 연결을 켜고, 상태를 읽고, 핀 번호를 정하고 넣고, 기능을 고르고, 연결을 끊습니다. | 이 맥만 |
| `TestShowSafety` <sup>HM</sup> | Value=on\|off\|state\|finish\|cancel\|light:ok\|light:watch\|light:act\|light:real | 방송 잠금을 켜고 끄거나 잠금 창에 답하고, 상태등에 예시를 띄웁니다. state는 둘의 상태를 알려 줍니다. | 이 맥만 |
