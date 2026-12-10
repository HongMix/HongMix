# HongMix 제어 함수 설명서

HongMix는 HTTP(`http://<IP>:8088/api/?Function=이름&Input=…&Value=…`)와 TCP 8099(`FUNCTION 이름 Input=…&Value=…`)로 제어합니다. 함수 이름과 파라미터 이름(Input, Value, Duration, SelectedName, SelectedIndex)은 vMix 공개 Web/TCP API와 같게 맞췄기 때문에, 기존 Companion·Stream Deck 버튼과 스크립트를 IP만 바꿔서 쓸 수 있습니다. 이 문서는 HongMix 동작을 기준으로 새로 작성했습니다.

상태 XML에는 SRT 입력마다 `<inputSrtStats>`가 들어갑니다. `number`, `connected`, `mode`, `rttMs`, `lossPercent`, `lost`, `retransmitted`, `dropped`, `recentDrops`, `rateMbps`, `bufferMs`, `latencyMs`, `recommendedLatencyMs` 속성을 제공하며 상대 주소와 암호는 노출하지 않습니다.

**공통 규칙**

- `Input`에는 입력 번호(1부터), 입력 이름, 또는 key(UUID)를 넣을 수 있습니다.
- 성공하면 HTTP는 `Function completed successfully.`, TCP는 `FUNCTION OK 이름`을 돌려줍니다.
- 실패하면 HTTP는 500, TCP는 `FUNCTION ER 메시지`를 돌려줍니다.
- 일부러 구현하지 않은 함수는 `Not supported in HongMix: 이름`으로 응답합니다.

## 커버리지 (vMix 공개 함수 레퍼런스 기준, Replay·PTZ 등 제외 범주 빼고)

| 범주 | 구현 | 전체 |
|---|---|---|
| Transition | 20 | 20 |
| Output | 30 | 31 |
| Overlay | 25 | 34 |
| Audio | 48 | 70 |
| Title | 24 | 24 |
| Input | 54 | 98 |
| NDI | 2 | 5 |
| Browser | 8 | 8 |
| **합계** | **211** | **290** |

제외한 범주(맥 포팅 범위에서 뺌): Replay (~175), PTZ (22), PlayList (5), DataSources (9), Scripting (5), Preset (3)

## 전환 (Transition)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Cut` | [Input] | Preview를 Output으로 바로 전환합니다. Input을 주면 그 입력을 먼저 Preview에 올립니다. |
| `Fade / Merge / Wipe / Slide / Fly / CrossZoom / Zoom` | [Input] [Duration=ms] | 해당 효과로 Preview를 Output으로 전환합니다. |
| `QuickPlay` | Input | 입력을 Preview에 올린 뒤 1번 전환으로 바로 Output에 보냅니다. |
| `CutDirect / ActiveInput` | Input | Preview는 그대로 두고 입력을 바로 Output으로 보냅니다. |
| `Transition1~4` | [Input] | 전환 버튼 1~4를 실행합니다. |
| `SetTransitionEffect1~4` | Value=효과 이름 | 전환 버튼의 효과를 바꿉니다 (Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom, FadeToBlack). |
| `SetTransitionDuration1~4` | Value=ms | 전환 버튼의 시간을 바꿉니다. |
| `Stinger1~4` | [Input] | 지정한 미디어 입력을 위에 재생하면서 컷 지점에서 전환합니다. 화면의 Stinger ▾ 메뉴에서 입력과 컷 지점을 정합니다. |
| `SetFader` | Value=0~255 | T-바 위치입니다. 255에 닿으면 전환이 완료됩니다. |
| `FadeToBlack` |  | 블랙 페이드를 켜고 끕니다. 오디오도 함께 페이드합니다. |
| `PreviewInput / PreviewInputNext / PreviewInputPrevious` | Input | Preview를 선택합니다. |

## 오버레이 (Overlay)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `OverlayInput1~4` | Input | 오버레이 채널을 토글합니다 (페이드 0.5초). |
| `OverlayInput1~4In / Out` | Input | 오버레이를 넣거나 뺍니다 (페이드). |
| `OverlayInput1~4Off` |  | 페이드 없이 즉시 뺍니다. |
| `OverlayInput1~4Last` |  | 마지막 입력을 다시 올립니다. |
| `OverlayInput1~4Zoom` | Input | 토글과 같습니다 (줌 애니메이션은 없습니다). |
| `OverlayInputAllOff` |  | 모든 오버레이를 뺍니다. |

## 출력 (Output)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `StartStreaming / StopStreaming / StartStopStreaming` | [Value=n] | 스트림 출력을 켜고 끕니다. |
| `StartSRTOutput / StopSRTOutput / StartStopSRTOutput` | [Value=Output 번호] | SRT 프로토콜 스트림 출력만 켜고 끕니다. |
| `StreamingSetURL / StreamingSetKey / StreamingSetUsername / StreamingSetPassword` | Value=텍스트 또는 "인덱스,텍스트" | 스트림 대상을 바꿉니다. srt://로 시작하면 SRT URL로 설정됩니다. |
| `StartRecording / StopRecording / StartStopRecording` |  | 녹화 출력을 켜고 끕니다. |
| `StartExternal / StopExternal / StartStopExternal` |  | NDI와 DeckLink 출력을 함께 켜고 끕니다. |
| `StartMultiCorder / StopMultiCorder / StartStopMultiCorder` |  | 입력별 ISO 녹화를 켜고 끕니다. 입력 속성에서 'MultiCorder' 체크가 필요합니다. |
| `SetOutput2 / 3 / 4` | Value=Output|Clean|Preview|MultiView|Input [+Input] | Output 2~4의 소스를 정합니다. |
| `SetOutputFullscreen / SetOutputFullscreen2` | Value=Output|Output2|Output3|Output4 | 풀스크린 출력에 보낼 Output을 정합니다. |
| `SetOutputExternal2` | Value=Output|Output2… | 두 번째 NDI/DeckLink 출력의 소스를 정합니다. |
| `Fullscreen / FullscreenOn / FullscreenOff` |  | 보조 모니터 풀스크린 출력을 켜고 끕니다. |
| `SetMonitorOutput / MonitorOutput` | Value=모니터번호[,Output\|Preview\|Clean\|MultiView\|Off\|입력] | 보조 모니터별 출력 소스를 지정합니다. 스위처가 표시된 모니터에는 열지 않습니다. |
| `MonitorOutputOff` | Value=모니터번호 | 해당 모니터의 독립 출력을 닫습니다. |
| `IdentifyMonitors` |  | 연결된 화면에 모니터 번호를 잠시 표시합니다. |
| `Snapshot` | [Value=파일 경로] | Output을 PNG로 저장합니다 (기본 위치 ~/Pictures/HongMix). |
| `SnapshotInput` | Input [Value=경로] | 입력 화면을 PNG로 저장합니다. |
| `OpenWindow` | Value=replay\|scopes\|audiomixer\|talentcue\|multiview\|rundown\|ptz | 지정한 도구 창을 엽니다. |
| `CloseWindow` | Value=창 제목 또는 OpenWindow id | 제목(또는 `videocue`, `multilayouts`, `audiomixer` 같은 id)이 일치하는 도구 창을 닫습니다. |

## Audio Unit 플러그인

`Input=…`은 입력 채널을 지정합니다. 버스나 Master는 `Value`의 첫 항목에 `Master`, `A`…`G`를 씁니다. 한 채널에는 최대 8개를 넣을 수 있습니다.

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `AudioPluginAdd` | Input=2 Value=`aufx:lmtr:appl` 또는 Value=`Master,AUPeakLimiter` | Audio Unit 효과를 채널 끝에 추가합니다. 컴포넌트 id나 플러그인 이름을 쓸 수 있습니다. |
| `AudioPluginRemove` | Input 또는 Value=`Master,1` | 1부터 시작하는 슬롯 번호의 플러그인을 제거합니다. |
| `AudioPluginBypass` | Input=2 Value=`1[,on\|off]` | 슬롯을 바이패스합니다. 상태를 생략하면 토글합니다. |
| `AudioPluginParam` | Input=2 Value=`1,cutoff,200` | 슬롯 번호, 파라미터, 값을 지정합니다. |
| `AudioPluginShow` | Input=2 Value=`1` | 플러그인 자체 창을 엽니다. |
| `AudioPluginManager` | 없음 | 플러그인 관리자를 엽니다. |

## 입력 (Input)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Play / Pause / PlayPause / Restart` | Input | 미디어를 제어합니다. |
| `Loop / LoopOn / LoopOff` | Input | 반복 재생을 설정합니다. |
| `SetPosition` | Input, Value=ms | 재생 위치로 이동합니다. |
| `SetRate / SetRateSlowMotion` | Input, Value=0.05~4 | 재생 속도를 바꿉니다. 1이 아니면 오디오는 음소거됩니다. |
| `MarkIn / MarkOut / MarkReset / MarkResetIn / MarkResetOut` | Input | 현재 위치를 구간 시작·끝으로 지정하거나 해제합니다. 반복 재생은 이 구간 안에서 돕니다. |
| `AutoPlayOn/Off, AutoPauseOn/Off, AutoRestartOn/Off` | Input | Output에 들어가거나 빠질 때의 자동 동작을 정합니다. |
| `AddInput` | Value=Type|경로 | 입력을 추가합니다. Type은 Video, Image, Colour, NDI, Stream, Title, Browser, DesktopCapture, Audio, VideoCue, MultiLayout 중 하나입니다 (예: Title|lowerThird, Browser|https://…). |
| `ShowInputProperties` | Input, Value=탭 번호(0~9) | 메인 창에서 해당 입력의 설정을 지정한 탭으로 엽니다. |
| `CreateVirtualInput` | Input | 원본을 다시 디코딩하지 않고 위치·자르기·레이어가 독립된 가상 입력을 만듭니다. 오디오 전용 입력에는 사용할 수 없습니다. 원격 제어가 꺼져 있으면 API 자체가 열리지 않습니다. |
| `RemoveInput / MoveInput / SetInputName` | Input [Value] | 입력을 삭제하거나, 순서를 옮기거나, 이름을 바꿉니다. |
| `SetZoom / SetZoomX / SetZoomY / SetPanX / SetPanY` | Input, Value | 위치와 줌을 바꿉니다. 줌은 0.01~5, 팬은 -2~2입니다. `SetZoom`은 X/Y를 다시 비례 줌으로 맞춥니다. |
| `SetFitMode / SetPositionFit` | Input, Value=fit\|fill\|stretch | 화면 맞춤·꽉 채우기(잘림)·늘리기를 선택합니다. |
| `SetLayerRect` | Input, Value=layer,x,y,width,height | 레이어 사각형을 출력 픽셀 단위로 설정합니다. 유한한 값만 허용합니다. |
| `SetLayerOpacity` | Input, Value=layer,0~100 | 레이어 불투명도를 설정합니다. |
| `SetLayerRotation` | Input, Value=layer,-180~180 | 레이어를 시계 방향 각도로 회전합니다. |
| `LayerTrim` | Input, Value=layer | 현재 알파 프레임에서 투명 배경을 잘라냅니다. 투명 가장자리가 없으면 오류를 반환합니다. |
| `UpscaleOn / UpscaleOff / Upscale` | Input | 지원되는 macOS에서 해당 입력의 AI 화질 올리기를 켜거나 끕니다. |
| `LayerPreset` | Input, Value=layer,preset name | 저장된 레이어 위치 프리셋을 적용합니다. 이름은 대소문자를 구분하지 않으며 레이어의 소스 입력은 바뀌지 않습니다. |
| `LayerPresetSave` | Input, Value=layer,preset name | 현재 레이어 배치를 앱 전체 프리셋으로 저장합니다. 같은 이름은 교체하며 이름은 최대 60자입니다. |

입력 설정의 위치·레이어 탭에서는 Program과 같은 미리보기 위에서 이동·크기·자르기를 마우스와 숫자칸으로 편집하고 출력 픽셀 값을 확인할 수 있습니다. 레이어 잠금·불투명도·회전·위치 복사/붙여넣기와 **투명 배경만 잘라내기**를 지원합니다. 위치 탭의 AI 화질 올리기는 저해상도 소스를 송출 중일 때만 처리합니다.
| `SetCropX1 / X2 / Y1 / Y2, SetCrop` | Input, Value=0~1 (SetCrop: X1,Y1,X2,Y2) | 크롭합니다. |
| `SetAlpha` | Input, Value=0~255 | 불투명도를 바꿉니다. |
| `MirrorOn/Off, DeinterlaceOn/Off, SharpenOn/Off` | Input | 영상 처리를 켜고 끕니다. |
| `SetCCGainR/G/B/RGB, SetCCGammaR/G/B/RGB, SetCCLiftR/G/B/RGB` | Input, Value | 색보정입니다. 범위: Gain 0~4, Gamma 0.1~4, Lift -1~1. |
| `SetCCSaturation / SetCCHue` | Input, Value | 채도(0~3, 1=원본)와 색상(-180~180°)을 바꿉니다. |
| `SetCCExposure` | Input, Value=-3~3 | HongMix: 노출(스톱). |
| `SetCCContrast / SetCCHighlights / SetCCShadows / SetCCBlacks` | Input, Value=-100~100 | HongMix: 대비, 하이라이트, 섀도, 블랙. |
| `SetCCTemperature / SetCCTint` | Input, Value=-100~100 | HongMix: 색온도(+ 따뜻하게), 틴트(+ 마젠타). |
| `ColourCorrectionReset / ResetInput` | Input | 색보정 또는 모든 영상 설정을 초기화합니다. |
| `NDISelectSourceByName / NDISelectSourceByIndex` | Input, Value | NDI 입력의 소스를 바꿉니다. |
| `BackgroundRemovalOn / BackgroundRemovalOff / BackgroundRemovalOnOff` | Input | AI 배경 제거를 켜고 끕니다. |
| `SetBackgroundRemoval` | Input, Value=transparent\|blur\|image[,fast\|balanced\|accurate] | 배경과 처리 품질을 설정합니다. |

## MultiLayout (SuperSource)

Input을 생략하면 Program의 MultiLayout, 없으면 Preview, 없으면 첫 번째 MultiLayout을 씁니다.

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `MultiLayoutScene` | Input, Value=장면 번호(1부터) 또는 이름 | 장면으로 바꿉니다. 상자들이 그 장면의 시간과 방식으로 움직입니다. |
| `MultiLayoutNext / MultiLayoutPrevious` | Input | 다음·이전 장면으로 바꿉니다. |
| `MultiLayoutBoxInput` | Input, Value=상자(1~8),입력 | 상자의 입력을 바꿉니다 (크로스페이드). 입력이 비었거나 0이면 비웁니다. |
| `MultiLayoutBoxOn / MultiLayoutBoxOff` | Input, Value=상자(1~8) | 지금 장면에서 상자를 애니메이션으로 보이거나 숨깁니다. |


## 출력 소스 · 녹화 형식

| 함수 | 매개변수 | 설명 |
|---|---|---|
| `SetOutputSource` | Value=출력 이름·번호,소스 | 출력의 소스: Program, Output2–4 (버스), Preview, Clean, MultiView, MultiView2… 또는 이름, 입력 이름·번호. XML `<hmOutputs>`에 모든 출력과 소스가 나옵니다. |
| `SetRecordingFormat` | Value=[녹화 이름,]Project·1080p·720p50… | 녹화별 해상도(프로젝트보다 작게)와 프레임레이트(같게·절반). 다음 녹화부터. |

XML 상태: `<hmVideoCue selected live remaining>`와 `<cue>`, MultiLayout 입력별 `<hmMultiLayout input scene sceneName boxes>`와 `<scene>`, `<hmOutputs>`와 `<output number name kind running source>`.

## ME 2 · Master Overlay

ME 2(두 번째 M/E)는 기본으로 꺼져 있습니다. 꺼져 있으면 `Mix=1` 함수는 `ME 2 is off (ME2On)` 오류를 돌려줍니다. vMix와 같이 `Mix=0`은 ME 1, `Mix=1`은 ME 2입니다 (Companion에서는 Mix 2). 오버레이 함수는 `Mix=0,1`로 두 ME에 한 번에 보낼 수 있습니다.

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `ME2On / ME2Off / ME2OnOff` |  | ME 2를 켜고 끕니다. 켤 때 ME 1의 Program·Preview와 오버레이 1~4 설정을 가져옵니다. |
| `SetMEName` | Value=2,이름 | ME 2의 이름. |
| `SetME2Transition` | Value=효과[,ms] | ME 2의 CUT/AUTO 트랜지션 (Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom). |
| `SetME2AudioBus` | Value=A~G 또는 None | ME 2의 오디오(비디오 따라감)를 보낼 버스. Master는 계속 ME 1의 소리입니다. |
| `ME2Follow / ME2Own` |  | ME 2가 ME 1을 따라가기 (ME 1의 Program을 ME 2의 AUTO로 가져옴) / 따로 운용. |
| `CutBoth / AutoBoth` | [Input] | ME 1의 Preview를 두 ME에 동시에 CUT / AUTO (ME 1의 선택된 트랜지션). 전용 입력은 다른 ME에 올라가지 않습니다. |
| `SetInputDestination` | Input, Value=Normal·Both·ME1·ME2 | 입력의 ME 대상. XML의 입력에 `hmDestination`으로 나옵니다 (Normal이 아닐 때). |
| `PreviewInput / CutDirect / ActiveInput / Cut / QuickPlay` | Mix=1, [Input] | ME 2에서 실행합니다. ME 2에서 직접 전환하면 ME 2는 Own이 됩니다. Always both 입력은 두 ME 모두 전환합니다. |
| `Fade / Merge / Wipe / … ` | Mix=1, [Input] [Duration] | 그 효과로 ME 2를 전환합니다. |
| `Transition1~4` | Mix=1, [Input] | ME 1의 전환 버튼 1~4 효과·시간으로 ME 2를 전환합니다 (Companion의 Transition 버튼). |
| `FadeToBlack` | Mix=1 | ME 2만 FTB. |
| `Stinger1` | Mix=1, [Input] | ME 2의 스팅어: 클립을 ME 2 위에 재생하고 컷 지점에서 Preview와 Program을 바꿉니다. Always both 입력이면 ME 1의 Stinger 1이 실행되고 ME 2가 따라옵니다. |
| `SetME2Stinger` | Value=입력[,컷 지점 ms] 또는 None | ME 2의 스팅어 클립. None = ME 1의 Stinger 1과 같게. 같은 클립을 두 ME에서 동시에 재생할 수는 없습니다. |
| `OverlayInput1~4 / In / Out / Off / Last` | Mix=1 또는 Mix=0,1, [Input] | ME 2의 오버레이 1~4. Input 없이 `…Last`는 그 채널의 입력을 켜고 끕니다. |
| `MasterOverlay1~2 / In / Out` | [Input] | 두 ME 모두 위에 보이는 Master Overlay. Input이 없으면 그 채널의 마지막 입력. |
| `MasterFadeToBlack` |  | 모든 ME와 Master Overlay를 검게 (켜기/끄기). |

ME 2에는 `Stinger1`만 있습니다 (`Stinger2~4` Mix=1은 오류). ME 1 전용 입력을 `Mix=1`로 보내면 `Input is Only ME 1` 오류입니다.

오버레이 동작: ME 1이 오버레이 1~4에 올린 입력과 Overlay 설정(효과·PIP)은 같은 번호의 ME 2 입력이 되지만, 켜고 끄기는 ME마다 따로입니다. Master Overlay는 두 ME에서 함께 켜지고 꺼집니다.

출력 소스: `SetOutputSource Value=출력,ME2`, Output 2~4의 `SetOutput2~4 Value=ME2`. MultiView 칸은 MultiView 창에서 **ME 2 Program**을 고릅니다. 단축키(설정 › 단축키)에는 ME 열이 있어 `Mix=1` / `Mix=0,1`로 보냅니다.

XML 상태: `<mix number="2"><preview/><active/></mix>` (vMix와 같음, Companion이 읽음), `<hmME number name follow transitioning fadeToBlack effect duration audioBus stingerInput stingerCut stingerOwn>`와 그 안의 `<overlay>`, `<hmMaster fadeToBlack>`와 그 안의 `<overlay>`.

## 리플레이·자막

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `ReplayExportLastEvent` | Value=horizontal\|vertical\|square | 마지막 리플레이 이벤트를 지정 비율로 내보냅니다. |
| `ReplayExportEvent` | Value2 또는 Selection=클립 번호 | 지정한 리플레이 클립을 내보냅니다. |
| `ReplaySetSource` | Input, Value=CAM 1~4 | 입력을 리플레이 카메라 슬롯에 지정합니다. |
| `VideoCueGo / VideoCueStop / VideoCuePanic` |  | Video Cue: 다음 큐 시작(크로스페이드) · 현재 큐 페이드아웃 · 즉시 검은 화면과 무음. |
| `VideoCueNext / VideoCuePrevious / VideoCueSelect` | VideoCueSelect: Value=큐 번호(1부터) | 다음 GO로 시작할 큐를 고릅니다. |
| `ClockStart / ClockStop / ClockStartStop / ClockReset` | Input=시계 입력 | 시계 입력의 타이머(카운트다운·카운트업·스톱워치)를 시작·정지·리셋합니다. |
| `SetClockCountdown` | Input=시계, Value=mm:ss·초 또는 `to HH:mm` | 카운트다운 시간(또는 그 시각까지)으로 바꾸고 리셋합니다. |
| `SetNeverOnAir` | Input, Value=On·Off | 방송에 내보내지 않음: Preview·Program·오버레이·레이어 거부, MultiView·모니터에는 보임 (시계는 기본 On). XML: `hmNeverOnAir`, 시계는 `hmClock`·`hmClockRunning`. |
| `AddInput` | Value=Clock\|clock·countdown·countup·stopwatch | 시계 입력 추가 (기본: 빨간색, 화면의 75%, Mac 설정에 따라 24시간 또는 AM/PM). |
| `VideoCueAdd` | Value=파일 경로 | 큐 목록 끝에 영상·이미지·오디오 파일을 추가합니다. |
| `VideoCuePause` |  | 재생 중인 큐를 일시정지 / 계속 재생합니다. |
| `VideoCueList / VideoCueListAdd` | Value=목록 번호·이름 / 새 이름 | 보이는 큐 목록(탭)을 바꾸거나 새로 만듭니다. GO는 보이는 목록에서 재생하고, 다른 목록의 큐는 계속 재생됩니다. |
| `VideoCueListSave / VideoCueListLoad` | Value=파일 경로 (.hmcues) | 보이는 큐 목록을 파일로 저장 / 저장한 목록을 새 탭으로 엽니다 (다른 프로덕션에서 다시 쓰기). 미디어 파일은 제자리에 둡니다. |
| `VideoCueGroupAdd / VideoCueGroupGo` | Value=이름,첫-끝[,0] / 그룹 이름·번호 | 큐 번호 범위로 그룹을 만들거나 (0 = 이어서 재생 끔) 그룹의 첫 큐부터 시작합니다. |
| `VideoCueSwitch` | Value=start,on\|off 또는 leave,nothing\|pause\|stop | 보이는 목록의 모든 큐: Program으로 가면 다음 큐 시작 / Program에서 빠지면 동작. |
| `VideoCueBackground` | Value=none \| color,#RRGGBB \| image,경로 \| video,경로 | 큐가 없을 때 보이는 배경을 정합니다 (영상은 소리 없이 반복). |
| `StartCaptions / StopCaptions / StartStopCaptions` |  | 실시간 자막을 시작·중지합니다. |
| `CaptionsTest / ClearCaptions` |  | 시험 문장을 보내거나 현재 자막을 지웁니다. |
| `SetCaptionLayout` | Value=right\|bottom\|band | 자막 레이아웃 프리셋을 정합니다. |
| `SetCaptionLines / SetCaptionSize / SetCaptionLetterSpacing / SetCaptionLineSpacing / SetCaptionChars` | Value=숫자 | 자막 줄 수·크기·간격·줄당 글자 수를 설정합니다. |
| `CaptionLabelOn / CaptionLabelOff / CaptionLabelOnOff` |  | AI 자막 라벨을 제어합니다. |

## 방송 안전·시스템

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `DoNotDisturbOn / DoNotDisturbOff / DoNotDisturbOnOff` |  | HongMix용 방해금지 자동화를 켜고 끄거나 토글합니다. 최초 사용 시 포함된 단축어 가져오기가 필요할 수 있습니다. |
| `StartupCheck / ShowStartupCheck` |  | 입력 신호·오디오·저장 공간·네트워크·출력의 송출 전 점검 창을 엽니다. |

### 2.1.2 화면 전용 운영 기능

아래 기능은 현재 HongMix 화면에서 설정하며 별도 공개 API 함수는 아직 없습니다.

- 송출 출력별 VBR 또는 CBR 선택
- 입력의 독립 모니터 창 열기 및 다른 모니터·macOS 데스크톱으로 이동
- 레이어 미디어의 부모 입력 추종과 썸네일 맞춤·꽉 채우기·늘이기 표시
- 꼬인 macOS 실시간 현황 도우미 감지 및 해당 도우미만 재시작하는 **맥 정리**
- 영상 종료·온에어 멈춤 감시 및 자동 복구

## 타이틀 (GT)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `SetText` | Input, SelectedName 또는 SelectedIndex, Value | 텍스트를 바꿉니다. 필드 이름 예시: Headline.Text, Description.Text, TeamA.Text. |
| `SetTextColour` | Input, SelectedName, Value=#RRGGBB 또는 색 이름 | 텍스트 색을 바꿉니다. |
| `SetTextVisible / On / Off` | Input, SelectedName | 텍스트를 보이거나 숨깁니다. |
| `SetImage` | Input, SelectedName, Value=파일 경로 또는 URL | 이미지를 바꿉니다. |
| `SetImageVisible / On / Off` | Input, SelectedName | 이미지를 보이거나 숨깁니다. |
| `SetColor` | Input, SelectedName(기본 Background.Fill), Value | 도형 색을 바꿉니다. |
| `SetCountdown` | Input, Value=mm:ss 또는 hh:mm:ss | 카운트다운 시간을 설정합니다. |
| `StartCountdown / StopCountdown / PauseCountdown / SuspendCountdown` | Input | 카운트다운을 시작, 정지(리셋), 일시정지 토글, 일시정지합니다. |
| `AdjustCountdown / ChangeCountdown` | Input, Value=초 / 시간 | 카운트다운에 시간을 더하거나 빼고, 남은 시간을 바꿉니다. |
| `SetTickerSpeed` | Input, Value | 티커 속도를 바꿉니다. |
| `PauseRender / ResumeRender` | Input | 타이틀 갱신을 멈추거나 다시 시작합니다. |
| `SelectTitlePreset / NextTitlePreset / PreviousTitlePreset` | Input [Value=인덱스] | 저장한 텍스트 프리셋을 적용합니다. |
| `TitleBeginAnimation` | Input, Value=TransitionIn|TransitionOut | 인/아웃 애니메이션을 재생합니다. |

## 오디오 (Audio)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `Audio / AudioOn / AudioOff` | Input | 입력 음소거를 바꿉니다. |
| `AudioAuto / AudioAutoOn / AudioAutoOff` | Input | Audio Auto(오디오가 비디오를 따라감)를 설정합니다. |
| `AudioBus / AudioBusOn / AudioBusOff` | Input, Value=M,A,B… | 입력의 버스 라우팅을 바꿉니다. |
| `SetAudioChannels` | Input(오디오 입력), Value=13/14 · 5 · 1/2 | HongMix: 인터페이스의 채널 — 스테레오 쌍 또는 채널 하나(모노). |
| `SetBusSend` | Input, Value=버스(A–G),레벨(0–100) | HongMix: 입력이 그 버스로 보내는 레벨 (100 = Master와 같음). Master는 그대로. XML `hmBusSends`. |
| `SetBusSendFollow / SetBusSendOwn` | Input, Value=버스 | HongMix: 그 버스 레벨이 채널 페이더를 따라감 / 자체 레벨. |
| `SetBusName / SetBusColor` | Value=버스,이름 / 버스,#RRGGBB | HongMix: 버스 이름과 색 (빈 값 = 기본). XML `<busA name color>`. |
| `PluginOn / PluginOff / PluginOnOff` | Input=… Value=gate·eq·comp, 또는 Value=버스(Master, A–G),플러그인 | HongMix: 입력·버스·Master의 플러그인 켜기/끄기. XML `hmPlugins`, `<busA plugins>`. |
| `SetPlugin` | Value=[버스,]플러그인,항목,값 | HongMix: denoise amount · gate threshold · eq low/mid/high · comp threshold/ratio. 플러그인: denoise, gate, eq, comp. |
| `SetVolume / SetVolumeFade` | Input, Value=0~100 / "볼륨,ms" | 입력 볼륨을 바꿉니다. SetVolumeFade는 지정한 시간 동안 페이드합니다. |
| `SetVolumeChannel1/2, SetGain, SetGainChannel1/2, SetBalance` | Input, Value | 채널 볼륨, 게인(0~24dB), 밸런스(-1~1)를 바꿉니다. |
| `Solo / SoloOn / SoloOff` | Input | 헤드폰 Solo를 켜고 끕니다. |
| `BusAAudio, BusBAudio (+On/Off), BusXAudio (+On/Off)` | Value=A~G (BusX의 경우) | 버스 음소거를 바꿉니다. |
| `BusXSendToMaster (+On/Off), BusXSolo (+On/Off)` | Value=A~G | 버스를 Master로 보내거나 Solo로 돌립니다. |
| `SetBusAVolume ~ SetBusGVolume` | Value=0~100 | 버스 볼륨을 바꿉니다. |
| `SetMasterVolume, MasterAudio (+On/Off), SetHeadphonesVolume` | Value | 마스터 볼륨·음소거와 헤드폰 볼륨을 바꿉니다. |
| `AudioMixerShowHide` |  | 오디오 믹서 패널을 보이거나 숨깁니다. |

## 웹 브라우저 (Browser)

| 함수 | 파라미터 | 동작 |
|---|---|---|
| `BrowserNavigate` | Input, Value=URL | 페이지를 엽니다. |
| `BrowserReload / BrowserBack / BrowserForward` | Input | 새로고침, 뒤로, 앞으로. |
| `BrowserKeyboardEnabled/Disabled, BrowserMouseEnabled/Disabled` | Input | 호환용입니다. 페이지 조작은 입력 메뉴의 '브라우저 창 열기'에서 합니다. |

## 웹 페이지 (HTTP 8088, 2.2.4–2.2.6)

| 주소 | 내용 |
|---|---|
| `/` | 휴대폰 웹 리모트. 탭 3개 — **스위처**(입력 썸네일, 탭 = Preview·길게 = 바로 컷, CUT·AUTO·FTB, 전환 효과·시간, T-바, 오버레이 1~4, 미디어 재생 제어, STREAM·REC는 끌 때 1초 길게 누르기), **오디오**(입력별 볼륨·음소거·레벨 미터, 마스터, 카운트다운 시작·일시정지·정지·±1분), **타이틀**(텍스트 수정 후 적용, 프리셋, IN/OUT, 오버레이 1). 상단에 송출·녹화 시간, 드롭 프레임, SRT 상태(RTT·손실·버린 패킷). 앱 언어(한국어/영어)를 따릅니다. |
| `/tally` | 카메라 탈리(Program 빨강, Preview 초록). **보기 전용이라 HTTP 비밀번호 없이 열립니다**(IP 제한은 적용). 화면 꺼짐 방지: https가 아니어도 동작하도록 무음 영상 재생으로 보완. |
| `/remote.json` | 웹 리모트가 읽는 상태(JSON). 비밀번호 적용. 파일 경로·주소·키는 들어가지 않습니다. |
| `/tally.json` | 탈리 상태(입력 번호·이름·0/1/2). 비밀번호 없이 열림. |
| `/stream.mjpg?source=program\|preview&fps=1–20&w=160–1280` | 2.2.6: PREVIEW·PROGRAM 연속 화면(MJPEG, `<img>`로 재생). 같은 화면·설정은 한 번만 인코딩해 여러 기기에 나눠 보내고, 느린 기기는 프레임을 건너뜁니다. 비밀번호 적용. 웹 리모트의 화질: 부드럽게 15 fps · 보통 8 fps · 절약 2 fps. |
| `/thumb?Input=n&width=240` (또는 `source=program\|preview`) | 입력 썸네일 JPEG. 비밀번호 적용. |

## TCP 8099 명령

| 명령 | 응답 |
|---|---|
| `FUNCTION 이름 쿼리` | `FUNCTION OK 이름` / `FUNCTION ER 메시지` |
| `XML` | `XML <바이트 수>` 다음에 XML 본문 |
| `XMLTEXT vmix/inputs/input[1]/@title` | `XMLTEXT OK 값` |
| `TALLY` | `TALLY OK 0121…` (입력마다 한 자리: 0 꺼짐, 1 Output, 2 Preview) |
| `SUBSCRIBE TALLY` / `SUBSCRIBE ACTS` | 변경이 생길 때마다 TALLY 또는 ACTS 줄을 보냄 |
| `ACTS Input 1` | `ACTS OK Input 1 1` |
| `QUIT` | 연결 종료 |

## 아직 구현하지 않은 함수 (범주별)

- **Output**: WriteDurationToRecordingLog
- **Overlay**: MoveMultiViewOverlay, MultiViewOverlay, MultiViewOverlayOff, MultiViewOverlayOn, PreviewOverlayInput1, PreviewOverlayInput2, PreviewOverlayInput3, PreviewOverlayInput4, SetMultiViewOverlay
- **Audio**: AudioChannelMatrixApplyPreset, AudioPluginOff, AudioPluginOn, AudioPluginOnOff, BusAAudioPluginOff, BusAAudioPluginOn, BusAAudioPluginOnOff, BusAAudioPluginShow, BusBAudioPluginOff, BusBAudioPluginOn, BusBAudioPluginOnOff, BusBAudioPluginShow, BusXAudioPluginOff, BusXAudioPluginOn, BusXAudioPluginOnOff, BusXAudioPluginShow, MasterAudioPluginOff, MasterAudioPluginOn, MasterAudioPluginOnOff, MasterAudioPluginShow, SetVolumeChannelMixer
- **Input**: AutoPlayFirst, AutoPlayFirstOff, AutoPlayFirstOn, AutoPlayNext, AutoPlayNextOff, AutoPlayNextOn, ColourCorrectionAuto, InputPreviewHide, InputPreviewShow, InputPreviewShowHide, LayerOff, LayerOn, LayerOnOff, ListAdd, ListExport, ListPlayOut, ListRemove, ListRemoveAll, ListShowHide, ListShuffle, LivePlayPause, MoveLayer, NextItem, NextPicture, PreviousItem, PreviousPicture, SaveVideoDelay, SelectCategory, SelectIndex, SetDynamicInput1, SetDynamicInput2, SetDynamicInput3, SetDynamicInput4, SetLayer, SetPictureEffect, SetPictureEffectDuration, SetPictureTransition, VideoCallAudioSource, VideoCallVideoSource, VideoDelayStartRecording, VideoDelayStartStopRecording, VideoDelayStopRecording, WaitForCompletion
- **NDI**: NDICommand, NDIStartRecording, NDIStopRecording
