# HongMix 2.8.1 (빌드 229) 인수인계

## 버전 정리 (헷갈리지 않게)
| 버전 (빌드) | 상태 |
|---|---|
| 2.7.0 (225) | GitHub main에 공개된 마지막 버전 |
| 2.8.0 (226) | 중간 빌드. 공개 안 함 (운영자 Mac에만 설치됐었음) |
| 2.7.1 (227) | 중간 빌드. 공개 안 함 |
| **2.8.1 (229)** | **최종본. 이것만 공개.** 228의 기능 코드와 같고, FFmpeg 개인 경로를 제거해 다시 패키징 |

`HongMix 2.8.0 배포`, `HongMix 2.7.1 배포` 폴더는 지난 빌드라 올리지 않습니다 (지워도 됨).

---

## 0. 먼저 할 일 (상단 고정)
| 할 일 | 누가 | 상태 |
|---|---|---|
| **NDI SDK for Apple 6.4 이상** 설치 — 빌드 Mac 필수 (#113: 6.4 미만이면 make-dmg가 멈춤). https://downloads.ndi.tv/SDK/NDI_SDK_Mac/Install_NDI_SDK_v6_Apple.pkg (안내: https://ndi.video/for-developers/ndi-sdk/download/) | 운영자 | ✅ 6.4.0.2 설치됨 |
| **Node.js LTS** 설치 — Companion 모듈 테스트용(선택). https://nodejs.org/en/download | 운영자 | ✅ v26.14.0 설치됨 |
| `HongMix-2.8.1.pkg` 설치 (관리자 암호) — 정보 창에 2.8.1 (229) 확인 | 운영자 | ⏳ |
| 빌드 Mac 준비물 (git에 없음, 원본 저장소에서 복사): `ThirdParty/cef` (CEF 156.0.15), `ThirdParty/DeckLinkSDK`, `build/ffmpeg-lgpl`. 없으면 빌드는 "성공"하지만 브라우저 입력·DeckLink가 빠짐 | GPT | 빌드 시 |
| (선택) OMT 입력: `scripts/fetch-omt.sh` | GPT | 선택 |
| 실제 장비 확인: Videohub, HyperDeck, PTZ 추적(카메라), VDO.Ninja 그룹(옵션 켜고), Remote Studio(두 스튜디오) | 운영자 | ⏳ 장비 있을 때 |

새 SDK는 NDI 6.4 하나뿐입니다. Videohub·HyperDeck·PTZ(VISCA)·VDO.Ninja·Remote Studio(SRT)는 네트워크 프로토콜과 macOS 기본 기능(Vision 등)만 씁니다.

---

## 1. GitHub에 아직 없는 새 기능 (2.7.0 → 2.8.1)
모든 새 기능은 **켜지 않으면 2.7.0과 똑같이 동작**합니다 (커뮤니티 규칙: 눈에 보이는 변경은 옵션, 기본 끔).

| # | 기능 | 기본값 | 스크린샷 |
|---|---|---|---|
| #117 | **Videohub 라우터**: 블랙매직 Videohub를 HongMix에서 라우팅 (패널/매트릭스, 이름 바꾸기, 그룹 정리, 잠금 표시). API `VideohubRoute` | 끔 (설정 › 일반 › 추가 기능) | 01, 02 |
| #118 | **HyperDeck 재생 데크**: 연결한 입력이 Program에 오르면 재생, 내려가면 정지/처음으로. API `HyperDeckPlay` 등 | 끔 | 01, 03 |
| #116 | **Scripts**: vMix식 스크립트 (한 줄에 API 하나 + `Sleep`). 단축키·MIDI·Companion·트리거로 실행 | 실행할 때만 | 04 |
| #106 | **텔레프롬프터**: 블록 대본, 디스플레이 프로필을 입력으로, 브라우저 보기/PIN 제어, API(PrompterPlay/Pause/Faster/Slower/Next…) | 네트워크 기능 끔 | 05 |
| #119 | **Remote Studio**: HongMix 두 스튜디오를 SRT로 연결, 서로 자기 소리 뺀 믹스(믹스마이너스) | 연결할 때만 | 06 |
| #101–#105, #120 | **Video Cue**: 플레이어 여러 개, 패키지/재연결, 편집자 받은함(브라우저 업로드), 인스펙터 미리보기·게인·헤드폰, 리플레이 → Video Cue, 클릭하면 큐 준비 | 받은함 끔, 클릭 준비 끔 | 07 |
| #92 #93 #110 #111 | **PTZ**: 부드러운 시작/정지, 사람 추적(Track), 팬/틸트 잠금, 컨트롤 서피스 모양 | 부드러움 끔, 하드웨어 모양 끔 | (카메라 필요, 캡처 없음) |
| #112 | **Remote Guests 그룹**: VDO.Ninja 그룹으로 무대/대기실 분리 | **끔 (새 옵션)** | (통화 중에만 보임) |
| #115 | **Data Sources**: Tools 메뉴에서 열기 + 티커용 "모든 행" 연결 | — | (글로 설명) |
| #113 | 배포 스크립트: NDI SDK 6.4 미만이면 중단 | — | — |

### 릴리스 노트 문구 (KO / EN)
- **Videohub** — 네트워크의 블랙매직 Videohub를 Tools › Videohub에서 라우팅합니다. 설정 › 일반 › 추가 기능에서 켭니다. / Route a Blackmagic Videohub on the network from Tools › Videohub. Turn it on in Settings › General › Extra features.
- **HyperDeck** — HyperDeck을 재생 데크로: 연결한 입력이 Program에 오르면 재생합니다(전환 시작 시). / A HyperDeck as a playback deck: it plays when its linked input goes to Program (as the transition starts).
- **Scripts** — 한 줄에 API 하나와 Sleep으로 짧은 자동 시퀀스를 만듭니다. / Short automated sequences: one API function per line, with Sleep.
- **Teleprompter** — 블록 대본, 디스플레이별 프로필, 브라우저 보기와 PIN 제어, API. / Script in blocks, a profile per display, browser view and PIN control, API.
- **Remote Studio** — 두 HongMix 스튜디오를 SRT로 연결하고 서로 믹스마이너스를 보냅니다. / Link two HongMix studios over SRT, each sending the other a mix-minus.
- **Video Cue** — 여러 플레이어, 편집자 받은함, 미리보기·큐별 게인·헤드폰, 리플레이 클립 보내기, 클릭하면 큐 준비(옵션). / Several players, an editor inbox, preview with per-cue gain and headphones, replay clips to Video Cue, click readies a cue (option).
- **PTZ** — 사람 추적, 부드러운 시작/정지, 팬/틸트 잠금, 컨트롤 서피스 모양(옵션). / Person tracking, smooth start/stop, pan/tilt lock, control-surface look (option).
- **Remote Guests** — VDO.Ninja 그룹으로 무대와 대기실을 나누는 옵션. / Option to keep stage and green room apart with VDO.Ninja groups.
- **Data Sources** — Tools 메뉴에서 열고, 한 열의 모든 행을 티커로. / Open from the Tools menu; all rows of a column feed a ticker.

---

## 2. Claude 수정 (리뷰 결과, 기여자 코드 위에)
- **Videohub/HyperDeck**: 장비가 이상한 응답을 보내거나 연결이 끊기면 앱이 죽던 문제 3건, 한글 이름 깨짐(UTF-8이 패킷 경계에서 잘림), HyperDeck을 전환 시작 시 재생, 창 오류문 번역.
- **PTZ**: 비상 정지 즉시, 추적 직후 조작 충돌 제거, 추적 중 메인 창 초당 10회 다시 그리기 제거, 같은 VISCA 명령 반복 억제, 카메라 연결 없으면 추적 거부, 잠금과 줌 추적 연동, 드래그 취소 시 계속 줌되던 문제, 창 높이(1280×800), 하드웨어 모양 옵션(기본 끔).
- **Video Cue**: 받은함 업로드 30초 무응답 정리, 디스크 쓰기를 API 큐에서 분리(Companion GO 지연 방지), 전체 속도 제한, 끄기/디스크 부족 시 중단, **헤드폰을 뽑으면 미리듣기가 PA로 나가지 않게**, 게인 램프, 방송 중 플레이어 변경 처리, 리플레이 이중 내보내기 방지, 패키지 아닌 폴더 덮어쓰기 거부, 클릭 준비 옵션화 + 방송 중·전환 중 준비 안 함 + 페이드인 유지.
- **텔레프롬프터**: PIN 오입력 제한을 기기(IP)별로, 편집 요청 크기·시간 제한, 스크러버 계산량 축소.
- **Scripts**: 스크립트끼리 부르는 무한 반복 차단, 저장 지연.
- **Remote Guests 그룹**: 옵션(기본 끔)으로, 그룹 토글 3초 반복(게스트 소리 들락날락) 방지.
- **Remote Studio**: 연결 중 다른 포맷 프로젝트 열기, 서브그룹 마이크 포함, 두 번째 입력 제외, 스트림 출력에만, 오디오 스레드 할당 제거, SEND 비트레이트 표시.
- 병합: 2.7.0의 Aux(#107)·웹페이지 보안(#109)과 충돌 정리, 둘 다 유지.

## 3. 검증
- 테스트 35/35 (replay_store 시간 측정이 운영자 앱 동시 실행 중 1회 초과 → 재실행 통과, 리플레이 코드 변경 없음), Companion 모듈 10/10, i18n 통과, 새 `@State` 없음, 메인 창 `.shadow` 없음.
- 패키징: NDI 6.4.0.2, LGPL FFmpeg, CEF 156.0.15, DeckLink, codesign OK.
- 운영자 프로젝트 실측 (2.7.1 = 2.8.1과 같은 코드): A/B 각 2회 드롭 0/0/0, GPU 동일. 5분 소크 드롭 0, 렌더 최대 4 ms, 메모리 일정, 크래시 0. 2.8.0 단계에서 2.7.0과도 같은 프로젝트로 비교해 차이 없음.
- 운영자 설정·프로젝트는 매번 백업과 완전히 같게 복원.
- **실제 장비 미검증**: Videohub(가짜 40×40 장비로 확인), HyperDeck(가짜 데크), PTZ 추적, VDO.Ninja 그룹, Remote Studio.

## 4. 스크린샷 (`screenshots/`, 각 -ko / -en)
| 파일 | 내용 |
|---|---|
| 01-설정-추가기능-Videohub-HyperDeck | 설정 › 일반 › 추가 기능: Videohub, HyperDeck 켜기 |
| 02-Videohub-라우터-PR117 | Videohub 창 (가짜 40×40 장비, 출력 3 잠금 표시) |
| 03-HyperDeck-PR118 | HyperDeck 창 (가짜 데크: 클립 목록, 입력 연결) |
| 04-Scripts-PR116 | Scripts 창 (예제 스크립트) |
| 05-텔레프롬프터-PR106 | 텔레프롬프터 창 (속도 레버, 디스플레이 프로필) |
| 06-RemoteStudio-PR119 | Remote Studio 창 (예시 연결, 연결 전) |
| 07-VideoCue-받은함-클릭준비-PR102-103-120 | Video Cue: 플레이어 탭, 편집자 받은함, 클릭하면 큐 준비 (원격 링크 주소는 가림) |

캡처는 캡처 기능만 추가한 테스트 빌드에서 가짜 데이터로 찍었습니다(배포 안 함, 저장소에 안 들어감). PTZ·Remote Guests 그룹·Data Sources는 카메라/통화/데이터가 있어야 보여서 글로만 설명합니다.

## 5. GPT 작업 순서
1. `merge/v281.bundle` 가져오기: `git fetch "<경로>/merge/v281.bundle" v281:v281` → main에 머지 (PR head 목록: `merge/PR-heads.txt`, Claude 수정만: `merge/2.8.1-claude-fixes.patch`).
2. 버전 2.8.1 / 229 확인 (Resources/Info.plist). 빌드 228은 FFmpeg에 빌드 Mac 경로가 남아 폐기함.
3. 릴리스: DMG/PKG와 `SHA256.txt`, 릴리스 노트는 위 1장 문구 + 스크린샷 01–07 (KO/EN).
4. PR 답변: `PR-답변-초안.md` (#92–#120 전부) — **운영자 승인 후** 게시하고 PR 닫기. 이슈 #45에는 답하지 않음.
5. README의 버전/기능 목록 갱신.

## 6. 다음 후보 (빌드 230~)
- PTZPanel.swift 조이스틱·줌 로커 드래그 취소 처리 (기존 코드).
- 텔레프롬프터 입력 스크롤 시 CPU 1080p 다시 그리기 → GPU 경로.
- Remote Studio: 버스 안의 한 입력만 빼는 정밀 믹스마이너스.
- Videohub: 연결은 됐지만 크기 0×0(Videohub가 아닌 장치)이면 "IP를 입력하세요" 대신 "Videohub가 아닌 장치" 안내 (캡처 중 발견).
- 실제 장비 확인 결과 반영.
