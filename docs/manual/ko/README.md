# HongMix 3.0.9 설명서

HongMix는 Apple Silicon 맥용 무료 라이브 프로덕션 스위처입니다. 방송 스위처에 익숙한 화면 구성과 단축키, HTTP·TCP 원격 API를 갖춰 Bitfocus Companion·Stream Deck으로 바로 조작할 수 있습니다.

장마다 **어디에 있나 → 무엇을 하나 → 순서대로 하기**로 씁니다. 현장에서 바로 떠올릴 수 있게 **이럴 때 쓰세요** 상자와 **팁 / 주의**를 붙였습니다.

> English: [Manual](../en/README.md) · 변경 기록: [CHANGELOG.ko.md](../../../CHANGELOG.ko.md) · 함수 목록: [FUNCTIONS.md](../../FUNCTIONS.md) · 텍스트판: [HongMix-설명서.txt](../../HongMix-설명서.txt)

**표기 약속**
- **굵은 글씨**는 화면에 보이는 이름 그대로입니다. `›`는 메뉴·탭을 차례로 들어간다는 뜻입니다 (예: **설정 › 웹 서버**).
- **설정**은 **⌘,**(HongMix 메뉴 › 설정…)로 엽니다.
- 입력 종류 이름과 창 이름(Camera, Video Cue, MultiView …)은 한국어 화면에서도 영어로 나옵니다.
- 예시 주소의 `<맥 IP>`는 여러분 맥의 주소로 바꿔 넣으세요. 실제 주소는 **설정 › 웹 서버**에서 복사하는 것이 가장 정확합니다.

## 목차

| 장 | 내용 |
|---|---|
| [0. HongMix 한눈에 보기](00-at-a-glance.md) | HongMix 한 대로 할 수 있는 일을 흐름별로 정리하고, 처음 읽을 순서를 안내합니다 |
| [1. 설치와 첫 실행](01-installation.md) | PKG·DMG 설치, 첫 실행, 권한, 추가 설치, 처음 설치 점검표 |
| [2. 화면 구성](02-main-window.md) | 위 막대, 아래 막대, 메뉴 막대, 입력 타일 다루기 |
| [3. 입력 추가](03-inputs.md) | 카메라, 파일, SRT·RTMP·NDI, 화면 캡처, 웹 페이지, 테스트 신호, Video Cue, MultiLayouts, 백업 |
| [4. 화면 전환](04-switching.md) | Preview/Program, 전환 효과, Stinger, 단축키, 바로 송출 / 전환 시 송출 |
| [5. 오버레이 1~8](05-overlays.md) | 오버레이 채널에 입력 올리기와 설정 |
| [6. 입력 설정](06-input-settings.md) | 위치, 레이어·PIP, 색 보정·LUT, Key, AI 화질 올리기, 트리거, PTZ, Camera Control (CCU), AR 따라가기 |
| [7. 오디오 믹서](07-audio-mixer.md) | 채널, 버스, 입력별 오디오 지연, 플러그인, 상세 EQ, 덕킹, X-Touch, Audio Player, 한 버스만 음소거 |
| [8. 타이틀과 MultiView](08-titles-multiview.md) | 타이틀, 카운트다운, 점수판, 데이터 소스, 스코프·미터 칸이 있는 MultiView, H 타이틀 데스크 |
| [9. 출력](09-outputs.md) | 포맷·스캔, 녹화, 인코딩 테스트, 송출, NDI·DeckLink, A/V 싱크 측정, 디스플레이, MultiCorder, 무대 도구 |
| [10. 리플레이와 실시간 자막](10-replay-captions.md) | 카메라 4대 즉시 리플레이, 슬로모션, 채널별 딜레이, 실시간 자막·번역, 숨김 자막(CC) |
| [11. 방송 안전](11-on-air-safety.md) | 방송 전·직전 점검, 프레임 빠짐·녹화 멈춤 알림, 새 버전 알림, 신호 끊김 대비, 블랙박스, 자동 복구 |
| [12. 웹 리모트와 웹 서버](12-web-remote.md) | 원격 제어, 웹 서버 탭, 웹 리모트, 폰 페이지, 탤리 |
| [13. 외부 제어](13-external-control.md) | Companion·Stream Deck, API 예시, 스크립트, MIDI |
| [14. HyperDeck과 Videohub](14-hyperdeck-videohub.md) | HyperDeck·Videohub 여러 대 추가와 제어 |
| [15. 설정 탭별 안내](15-settings.md) | 설정의 모든 탭: 비디오, 네트워크, 일반, 화면 모양, 저장 공간, 정보, 단축키 |
| [16. 문제 해결과 알려진 제한](16-troubleshooting.md) | 자주 묻는 질문, 알려진 제한, 아래 부록 |
| [17. 단축키](17-keyboard-shortcuts.md) | 창별 모든 키: 메인 창, 메뉴, Replay, Video Cue, MultiLayouts, PTZ, Teleprompter …, 내 단축키 |
| [18. 프로젝트와 백업](18-projects-and-backups.md) | 저장과 열기, 자동 저장, 세션 백업과 되살리기, 프로젝트에 들어가는 것, 다른 맥으로 옮기기 |
| [19. 성능과 진단](19-performance-and-diagnostics.md) | 위쪽 바 수치, 통계와 상태 그래프, 블랙박스, 부하가 높을 때의 MultiView, 로그, 장시간 시험, 문제 알리기 |
| [20. 용어집](20-glossary.md) | Program/Preview, 오버레이, 버스, ISO, NDI·SRT, 59.94와 60, p/i, LUT 등 앱에서 쓰는 용어 |
| [21. ME 2 (두 번째 M/E)](21-me2.md) | 두 번째 스위처: 자체 Program·오버레이·FTB·오디오 버스, 입력별 대상, 탤리 |
| [22. 맥 연결](22-mac-link.md) | 맥 두 대를 핀 번호로 연결해 Replay, 오디오 믹서, 텔레프롬프터, Talent Cue, Video Cue를 나눠 맡기 |

**부록** (16장에 있음)
- [부록 A. 현장 체크리스트](16-troubleshooting.md#부록-a-현장-체크리스트)
- [부록 B. 요구 사항과 저작권 고지](16-troubleshooting.md#부록-b-요구-사항과-저작권-고지)

> [!NOTE]
> **처음이라면 이 순서로 읽으세요**
> [1장](01-installation.md) 설치 → [2장](02-main-window.md) 화면 구성 → [3장](03-inputs.md)에서 입력 2~3개 추가 → [4장](04-switching.md) 화면 전환 → [9장](09-outputs.md) 녹화·송출 → [11장](11-on-air-safety.md) 방송 안전 → [부록 A](16-troubleshooting.md#부록-a-현장-체크리스트) 체크리스트.
