<sub>HongMix 3.0.2 설명서 · [목차](README.md)</sub>

# 20. 용어집

HongMix 화면과 이 설명서에 나오는 말을 짧게 풀었습니다. 용어 뒤의 링크는 자세히 설명한 장으로 갑니다.

## 전환

| 용어 | 뜻 |
|---|---|
| **Program (PGM)** | 방송에 나가는 화면. 송출, 녹화, 출력으로 갑니다. 출력 소스 목록에서는 **Output (프로그램)**으로 나옵니다. Black & White 스킨에서는 빨강 ([4장](04-switching.md)) |
| **Preview (PVW)** | 다음에 내보낼 화면을 미리 준비하는 곳. Black & White 스킨에서는 초록 |
| **Cut (컷)** | Preview를 바로 Program으로. 키 **Space** |
| **트랜지션 (전환 효과)** | 효과를 넣은 전환 (Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom …). **AUTO**는 고른 효과로, **Quick Play**는 트랜지션 1로, **T-Bar**는 손으로 ([4장](04-switching.md#전환-열)) |
| **Take (테이크)** | 준비한 것을 방송으로 보내기. **전환 시 송출**은 다음 전환까지 바뀐 내용을 Preview에만 두고, MultiLayouts의 **TAKE**는 미리보기 장면을 내보냅니다 ([4장](04-switching.md#바로-송출--전환-시-송출)) |
| **Stinger (스팅어)** | 미디어 클립(투명 배경이면 좋음)을 위에 재생하면서 넘기는 전환. **컷 지점**에서 아래의 Program이 바뀝니다 |
| **FTB** | Fade To Black: 화면과 소리를 검게 내립니다. 한 번 더 누르면 돌아옵니다 |
| **오버레이 채널 (1~8)** | Program 위에 얹는 층 8개. 로고, 하단 자막, PIP를 따로따로 켜고 끕니다 ([5장](05-overlays.md)) |
| **Clean (오버레이 없음)** | 오버레이 채널을 뺀 Program. 출력 소스로 고릅니다 ([9장](09-outputs.md#출력-소스와-오버레이-빼기)) |
| **레이어 / PIP** | 입력 하나 안에 여러 입력을 배치 (분할 화면, 화면 속 화면) ([6장](06-input-settings.md#레이어-분할-화면pip)) |
| **MultiLayout** | 상자 최대 8개와 저장한 장면을 가진 입력. 장면끼리 움직이며 바뀝니다 ([3장](03-inputs.md#multilayouts)) |
| **가상 입력** | 한 번만 디코딩하면서 위치·자르기만 따로 쓰는 입력 복사본 ([3장](03-inputs.md#가상-입력)) |
| **탤리** | 방송 표시등: 빨강 = Program, 초록 = Preview. 탤리 웹 페이지, MIDI LED, MultiView에 나옵니다 ([12장](12-web-remote.md#카메라-탤리)) |

## 화면과 포맷

| 용어 | 뜻 |
|---|---|
| **프로그램 포맷** | 프로젝트 전체의 크기, 프레임레이트, 주사 방식(**설정 › 비디오**). 입력은 여기에 맞춰 크기가 바뀝니다 ([9장](09-outputs.md#프로그램-포맷과-주사-방식)) |
| **59.94와 60** | 59.94(정확히 60000/1001)는 NTSC 계열 프레임레이트, 60은 딱 떨어지는 수입니다. 29.97 / 30, 23.976 / 24도 같은 관계입니다. 25·50은 PAL 계열입니다. HongMix는 23.98이 아니라 항상 23.976으로 씁니다 |
| **p / i** | **프로그레시브**(한 장 전체) 또는 **인터레이스**(반쪽 두 장, 필드). 인터레이스의 숫자는 필드 수입니다: 1080i50 = 초당 필드 50장 = 프레임 25장. 인터레이스는 DeckLink와 NDI로만 나갑니다 |
| **프레임 예산** | 한 프레임을 그리는 데 쓸 수 있는 시간: 1000 ÷ 프레임레이트 (59.94p ≈ 16.7 ms). 위쪽 바의 **Render**와 비교합니다 ([19장](19-performance-and-diagnostics.md#위쪽-바-읽기)) |
| **Drop (드롭)** | 렌더러가 늦어서 건너뛴 프레임. 0이어야 합니다 |
| **프레임레이트 맞춤 (60 ↔ 59.94)** | 60.00 파일을 59.94 프로그램에서 0.1% 느리게 재생해 약 17초마다 생기던 드롭을 없앱니다 (**설정 › 일반 › 재생 설정**) |
| **LUT** | 카메라 Log 영상(S-Log3, V-Log, C-Log …)을 Rec.709로 바꾸거나 룩을 입히는 `.cube` 색 표 ([6장](06-input-settings.md#색-보정과-lut)) |
| **Key / 크로마 키** | 화면 일부를 투명하게: 특정 색(그린 스크린), 파일의 알파, AI 배경 제거 ([6장](06-input-settings.md#key)) |
| **알파 / Fill & Key** | 투명도. **Overlay 알파** 출력은 오버레이를 투명 배경으로 보내고, 외부 키를 지원하는 DeckLink 카드에서는 fill + key로 나갑니다 ([9장](09-outputs.md#external-ndiomtdecklink)) |
| **MultiView** | 여러 소스를 한 화면에 모은 모니터 화면. 이름표, 탤리 테두리, 스코프·미터 칸 ([8장](08-titles-multiview.md#multiview)) |
| **스코프** | 화면 측정 도구(웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램). Scopes 창과 MultiView 칸에 ([8장](08-titles-multiview.md#scopes-창)) |
| **Test Signal (테스트 신호)** | 앱 안에서 만드는 시험 화면: 컬러 바, A/V 싱크용 스윕·번쩍·삐, 톤, 카운트다운. 카메라 없이 출력을 확인합니다 ([3장](03-inputs.md#test-signal-테스트-신호)) |

## 소리

| 용어 | 뜻 |
|---|---|
| **Master** | Program, 송출, 녹화로 가는 메인 믹스 |
| **버스 (A~G)** | Master 말고 따로 만드는 믹스. 예: 인이어 모니터, 객석 마이크를 뺀 송출용. 입력마다 보낼 버스를 고릅니다 ([7장](07-audio-mixer.md)) |
| **더킹** | 정한 입력(진행자 마이크)이 말하는 동안 다른 소리를 자동으로 낮춥니다 ([7장](07-audio-mixer.md#자동-더킹)) |
| **오디오 지연** | 늦게 오는 화면에 맞춰 입력의 소리를 늦춥니다 ([7장](07-audio-mixer.md#입력별-오디오-지연)) |
| **Audio Unit (AU)** | macOS 오디오 플러그인 형식. HongMix에서 AU 효과를 쓸 수 있습니다(실험적). VST는 지원하지 않습니다 |
| **장치 클럭** | 오디오 장치마다 자기 시계로 돕니다. **오디오 출력이 장치 클럭을 따라감**은 아주 조금 리샘플해서 긴 방송에서 소리가 밀리지 않게 합니다 (**설정 › 일반**) |
| **A/V 싱크** | 화면과 소리가 함께 도착하는지. **A/V 싱크 측정**으로 잽니다 ([9장](09-outputs.md#av-싱크-측정-새-창)) |

## 신호와 연결

| 용어 | 뜻 |
|---|---|
| **NDI** | 로컬 네트워크로 보내는 영상 (NDI 6 런타임 내장). 소스를 자동으로 찾습니다 ([3장](03-inputs.md#ndi)) |
| **OMT** | Open Media Transport. 또 다른 공개 네트워크 영상 형식. 라이브러리 두 개를 따로 설치합니다 ([3장](03-inputs.md#omt)) |
| **SRT** | Secure Reliable Transport: 잃은 패킷을 다시 보내 주는 인터넷 영상 전송. **Caller**는 거는 쪽, **Listener**는 기다리는 쪽, **Rendezvous**는 서로 거는 방식 ([3장](03-inputs.md#stream--srt-srtrtmprtsphls)) |
| **Latency (SRT 지연)** | SRT가 다시 보낸 패킷을 기다리는 시간. RTT의 4배 이상, 양쪽 같게 |
| **RTT** | 왕복 시간: 패킷이 갔다 오는 데 걸리는 시간 |
| **손실 / 드롭 (SRT)** | 손실 = 빠진 패킷(재전송으로 복구되기도 함), 드롭 = 끝내 포기한 패킷(화면이 깨짐) |
| **RTMP / RTSP / HLS** | 다른 스트림 프로토콜. 대부분의 방송 사이트는 RTMP로 받습니다. HongMix는 RTMP 푸시를 받을 수도 있습니다 |
| **DeckLink / UltraStudio** | Blackmagic SDI·HDMI 카드와 장치. **Desktop Video** 드라이버가 필요합니다 ([1장](01-installation.md#추가-설치와-설정)) |
| **HyperDeck / Videohub** | HongMix로 제어할 수 있는 Blackmagic 녹화기와 비디오 라우터 ([14장](14-hyperdeck-videohub.md)) |
| **Companion / Stream Deck** | HongMix API로 HongMix를 움직이는 버튼 컨트롤러 ([13장](13-external-control.md)) |
| **API** | 원격 명령: HTTP 8088 포트, TCP 8099 포트. 함수 이름은 [FUNCTIONS.md](../../FUNCTIONS.md)에 |

## 출력과 녹화

| 용어 | 뜻 |
|---|---|
| **REC / STREAM / EXTERNAL / DISPLAY** | 아래 바의 출력 버튼 네 개: 녹화, 송출, NDI·OMT·DeckLink, 전체 화면 모니터 ([9장](09-outputs.md)) |
| **Output 2~4 (Aux)** | 소스를 따로 고르는 추가 출력. 모니터·디스플레이가 이것을 따라가게 하면 소스를 바꿀 때 모두 함께 바뀝니다 |
| **ISO / MultiCorder** | 입력마다 따로 파일로 동시에 녹화 ([9장](09-outputs.md#multicorder-입력별-iso-녹화)) |
| **인스턴트 리플레이** | 카메라 최대 4대를 녹화해 두었다가 방금 장면을 바로(슬로모션으로도) 다시 보여 줍니다. **IN / OUT**으로 클립을 정합니다 ([10장](10-replay-captions.md#인스턴트-리플레이)) |
| **스냅샷** | 지금 Program을 PNG로 저장 (**⋯ 도구 › 스냅샷 저장**) |

## 방송 도구와 안전

| 용어 | 뜻 |
|---|---|
| **시작 전 점검 / 송출 전 점검** | 켤 때 맥·네트워크를 보는 점검, 방송 직전에 방송 구성을 보는 점검 ([11장](11-on-air-safety.md#시작-전-점검)) |
| **블랙박스 / 사고 기록** | 방송 중 문제를 그 앞뒤 출력 화면과 함께 남긴 기록 ([19장](19-performance-and-diagnostics.md#블랙박스와-사고-기록)) |
| **Backstage** | Talent 화면을 살려 두고 HongMix가 멈추면 다시 켜는 작은 도우미 (자동 복구) ([11장](11-on-air-safety.md#자동-복구-backstage)) |
| **페일오버 / 백업 입력** | 라이브 입력의 신호가 끊기면 자동으로 대신 나가는 입력 ([3장](03-inputs.md#신호-끊김과-백업)) |
| **Video Cue** | 클립을 **GO**로 하나씩 내보내는 재생 목록 플레이어 ([3장](03-inputs.md#video-cue)) |
| **Rundown** | 방송 순서를 항목별로 적은 큐시트 ([9장](09-outputs.md#rundown--큐시트)) |
| **데이터 소스** | 값을 타이틀 칸에 채워 넣는 스프레드시트, CSV, JSON 등 ([8장](08-titles-multiview.md#data-sources-데이터-소스)) |
| **Talent Cue** | 무대 위 사람에게 보여 주는 타이머와 메시지 ([9장](09-outputs.md#talent-cue-무대-타이머메시지)) |
| **프로젝트 / 세션** | 프로젝트는 저장한 `.bmix` 파일, 세션은 지금 열려 있는 상태(자동 저장됨) ([18장](18-projects-and-backups.md)) |

---

[← 19. 성능과 진단](19-performance-and-diagnostics.md) · [목차](README.md)
