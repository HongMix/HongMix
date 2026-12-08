# HongMix 2.7.0 (빌드 225) 인수인계

작성: Claude · 2026-12-08 · 대상: 운영자, GPT(커밋·배포·PR 댓글 담당)

---

> ## 📌 먼저 해야 할 일 (상단 고정 — 릴리스 노트 맨 위에도 이 표를 고정)
>
> | # | 할 일 | 누가 | 상태 | 왜 |
> |---|---|---|---|---|
> | 1 | **PKG 설치** (`HongMix-2.7.0.pkg` 더블클릭, 관리자 암호) | 운영자 | ❌ 빌드 225 설치 필요 | 빌드 224는 FFmpeg에 빌드 Mac 경로가 남아 폐기했고, 개인 경로를 제거한 225로 교체함 |
> | 2 | **NDI SDK 6.4 이상 직접 다운로드·설치** (ndi.video › Download NDI SDK › *NDI SDK for Apple*) | 운영자 | ❌ 필요 | 이 Mac은 **6.3.2.0**. PR #113(6.4 미만이면 DMG 제작 중단)은 SDK를 올린 뒤에만 머지 가능. 2.7.0에는 #113 **미포함** |
> | 3 | **Node.js 설치** (`brew install node`) | 운영자 (선택) | ❌ 없음 | #107이 Companion 모듈(JS)을 바꿨는데 이 Mac에 node가 없어 `companion-module` 테스트를 못 돌림. GitHub CI에서는 돌아감 |
> | 4 | **OMT 라이브러리** (`scripts/fetch-omt.sh`) | 운영자 (선택) | 2.6.6과 동일 (미포함) | OMT 입력을 쓸 때만 필요. 회귀 아님 |
> | 5 | 빌드하는 쪽은 git에 없는 3가지를 갖출 것: `ThirdParty/cef` (CEF 156.0.15), `ThirdParty/DeckLinkSDK`, `build/ffmpeg-lgpl` | GPT / 빌드 담당 | 이번엔 `~/Documents/ChatGPT/HongMIX`에서 복사 | 빠지면 **경고만 뜨고** 브라우저 입력·DeckLink 없는 앱이 "성공"으로 빌드됨 (이번에 실제로 한 번 겪음). 빌드 로그에 "내장 브라우저 엔진 없음"이 보이면 실패로 볼 것 |
> | 6 | 설치 후 눈으로 1–2분 확인 | 운영자 | ❌ | 아래 "운영자 확인 목록". 드래그(#98)는 자동으로 검증할 수 없음 |

---

## 1. 이번 버전 한눈에

- **PR 11개** 머지 (모두 otiumvisuals). 충돌 없음.
- **Claude 수정 3건**. 그중 **#109 보안 수정이 중요**합니다 (3절).
- 실측 결과 2.6.6과 성능이 같습니다. 드롭 0, 5분 소크 드롭 0, 크래시 0 (4절).
- **새 기능은 모두 기본 꺼짐이거나 화면 배치만 바뀝니다.** 방송 동작은 그대로입니다.

## 2. 새 기능·변경 (설명 + 캡처)

캡처는 `screenshots/` 폴더에 있고, 같은 번호로 `-ko`와 `-en` 두 장씩입니다.

| 번호 | PR | 한국어 설명 | English (release notes) | 캡처 |
|---|---|---|---|---|
| 01 | #95 | **파일 메뉴에 "프로젝트 저장…"(⌘S)이 다시 보입니다.** macOS 26에서는 이 메뉴가 사라져 있었습니다. | **Save Project… (⌘S) is back in the File menu** on macOS 26, where it had disappeared. | `01-파일메뉴-프로젝트저장-PR95` |
| 02 | #99 | **Tools 메뉴가 메뉴 막대의 Window 옆에 독립 메뉴로 생깁니다.** 설정 › 일반 › "Tools 메뉴와 ToolViewer"를 켰을 때만 나타나고, 기본은 꺼짐입니다. 도구 창과 ToolViewer(⇧⌘T)를 모아 둡니다. | **Tools is now its own menu next to Window** (only with Settings › General › "Tools menu and ToolViewer" on; off by default). | `02-Tools메뉴-PR99` |
| 03 | #100, #99 | **설정 › 일반이 짧아졌습니다.** 화면 관련 옵션이 빠지고 "추가 기능" 섹션(Remote Guests, Tools 메뉴)이 생겼습니다. | **Settings › General is shorter**: look options moved out; a new "Extra features" section holds Remote Guests and the Tools menu. | `03-설정-일반-PR100-PR99` |
| 04 | #100 | **설정에 "화면 모양" 탭이 새로 생겼습니다.** 스킨, 하드웨어 모양, 금속 질감, 탤리 제목 줄, 입력 타일, 컴팩트 모양, 모듈 열, 트랜지션 시계가 이 탭에 모였습니다. | **New Settings › Appearance tab**: skin, hardware look, metal texture, tally header, tiles, compact look, module column and transition clock. | `04-설정-화면모양탭-PR100` |
| 05 | #96 | **오디오 입력에 "입력 목록에 표시 안 함"이 생겼습니다** (기본 꺼짐). 켜면 그 오디오 입력은 입력 타일 목록에서 빠지고 믹서에만 보입니다. 입력 추가 창과 속성 › 오디오에서 켜고 끕니다. | **Audio inputs: "Don't show in the input list"** (off by default). The input then lives only in the mixer. | `05-오디오입력-목록숨김-PR96` |
| 06 | #114 | **MultiLayout 인스펙터가 "상자 / 전체 레이아웃" 두 탭으로 나뉘었습니다.** 상자 탭은 입력, 그림(채우기·맞추기, 확대, 접히는 세부 조정), 모양(모서리, 테두리), 접히는 위치·크기로 구성됩니다. 모서리 둥글게는 화면 높이의 절반까지 올라가서 정사각형 상자는 **원형**이 됩니다. | **MultiLayout inspector split into Box / Whole layout.** Rounded corners now go up to half the output height, so a square box becomes a **circle**. | `06-MultiLayout-인스펙터-PR114` |
| 07 | #109 | **원격 제어 › "웹페이지 연결 허용"** (기본 꺼짐). 이 Mac의 브라우저에서 연 웹페이지(예: 웨비나 플랫폼)가 API 비밀번호를 **`X-HongMix-Key` 헤더**로 보내면 HongMix를 조작할 수 있습니다. 다른 기기는 안 되고, 비밀번호가 없으면 안 되며, 5번 틀리면 1분 동안 막힙니다. "키 생성"과 "키 복사" 버튼이 있습니다. | **Remote control › "Web pages may connect"** (off by default): a web page in a browser on this Mac can use the API by sending the password in the **`X-HongMix-Key`** header. Never from other devices, never without a password; 5 wrong tries block web pages for a minute. | `07-원격제어-웹페이지허용-PR109` |
| — | #107 | **Aux: 모니터·디스플레이 출력이 Output 2–4를 따라갈 수 있습니다.** 소스 목록의 "Output N (Aux) → 현재 소스"를 고르면, Output N의 소스를 바꿀 때 그 Output을 따르는 화면이 모두 함께 바뀝니다. Output 바에 "모니터 N대"가 표시됩니다. API: `SetMonitorOutput Value=1,Aux1`. Companion: "Aux: set source" 동작과 "Aux carries this source" 피드백. | **Aux: monitors and displays can follow Output 2–4**; changing the output changes every display on it. API `SetMonitorOutput Value=n,Aux1–3`; Companion action and feedback. | 캡처 없음 ¹ |
| — | #98 | **화면 배율이 100 %가 아닐 때도 드래그 앤 드롭이 됩니다** (카테고리 탭, 타일, Finder 파일). 100 %일 때는 예전과 똑같습니다. | **Drag and drop works again at window zoom ≠ 100 %.** | 동작 변경이라 캡처 없음 |
| — | #94 | **NDI: 네트워크가 2개인 송신기에 바로 연결합니다** (예: 유선 + 자체 Wi-Fi가 있는 OBSBOT). 예전에는 몇 분 동안 "신호 없음"이었습니다. 주소가 하나인 송신기는 바뀌지 않습니다. | **NDI senders on two networks connect at once.** | UI 없음 |
| — | #97 | 시작 화면 아래쪽의 어두운 띠 제거, 열 구분선을 놓으면 커서가 돌아옴, Talent 시계 성능 개선. | Launch screen glow fix, divider cursor fix, Talent clock formatter reused. | — |
| — | #108 | 스트레스 테스트 도구가 API 비밀번호(`HONGMIX_API_PASSWORD`)를 보냅니다. 개발용입니다. | Stress runner sends the API password (dev tool). | — |

¹ Aux 선택지는 드롭다운 안에 있어서 화면 밖 렌더로는 보이지 않습니다. 운영 Mac의 모니터에 실제로 Aux를 걸면 방송 화면이 바뀔 수 있어 하지 않았습니다. 대신 API로 확인했습니다 (`companion.json`의 aux 3개 정상).

## 3. Claude 수정 (`merge/2.7.0-followups.patch`, 5파일 +9/−7)

1. **#109 보안 수정 (중요)**
   - **문제:** 원래 PR은 웹페이지 비밀번호를 `Authorization: Basic` 헤더로 받았습니다. 같은 브라우저에서 웹 리모트에 로그인한 적이 있으면, 브라우저는 저장해 둔 Basic 자격증명을 **아무 사이트의 cross-site 요청에도 스스로 붙입니다**. 단순 GET은 preflight가 없고 CORS는 응답 읽기만 막기 때문에, 옵션을 켠 동안에는 **악성 웹사이트가 Cut 같은 명령을 실행할 수 있었습니다**.
   - **수정:** 웹페이지는 **`X-HongMix-Key` 헤더**로만 인증합니다. 커스텀 헤더는 브라우저가 스스로 붙이지 않고 항상 preflight를 거칩니다. preflight의 `Allow-Headers`도 `X-HongMix-Key`로 바꿨고, 설정 안내문(KO/EN)에 헤더 이름을 넣었습니다.
   - **영향 없음:** Companion, curl, 내장 웹 리모트(Origin이 없거나 같은 출처)는 예전처럼 Basic을 씁니다.
2. #100 병합 뒤 `AboutView.swift` 닫는 괄호 들여쓰기 정리.
3. 버전 2.7.0, 빌드 225 (`Resources/Info.plist`).
4. FFmpeg의 configure 경로를 공개용 임시 경로로 분리하고, 배포 시 `/Users/`가 남으면 중단하도록 검사 추가. 빌드 224는 배포하지 않음.

## 4. 검증 결과 (전부 이 Mac에서 실측)

| 항목 | 결과 |
|---|---|
| 테스트 `scripts/test-all.sh` | **30/30 통과** (apirules에 #109 테스트 포함) |
| i18n 검사 | 통과. 새 문구는 모두 EN 있음, US 철자 |
| 릴리스 패키지 (빌드 225) | `hdiutil verify` VALID, `codesign --deep --strict` OK, CEF 포함, libavcodec **LGPL v3**, FFmpeg와 HongMix 실행 파일에 운영자 개인 경로 0건 |
| 회귀 A/B (운영 프로젝트, 30초 정지 + 페이드 20 + 컷 10, 번갈아 2회씩) | 2.6.6: 드롭 0/0/0 ×2, GPU 5.2 · 5.5 % · **2.7.0: 드롭 0/0/0 ×2, GPU 5.7 · 5.6 %** (오차 범위) |
| 5분 소크 (3초마다 페이드·컷) | **드롭 0**, 렌더 최대 6 ms, UI 멈춤 최대 35 ms, RSS 222 MB 일정, 크래시 0 |
| 실행 | 10회 이상 정상 실행·종료, 크래시 리포트 0 |
| #109 실측 (옵션 켬 + 임시 비밀번호) | 페이지 + Basic → **401 (차단)**, 페이지 + 틀린 키 → 401, 페이지 + 맞는 키 → 200 + ACAO, preflight 204 + `Allow-Headers: X-HongMix-Key`, 가짜 Host → 403, 5회 틀림 → 429, 차단 중에도 Companion → 200 |
| #107 실측 | `companion.json`에 aux 3개 정상, API 도움말에 Aux1–3 |
| 리허설 | 새 클론에서 PR 11개 머지 + 패치 적용 → 빌드 트리와 **트리 해시 동일** (`fe2a74a…`) |
| 운영자 상태 | 테스트·캡처를 할 때마다 설정, Application Support, Incidents, 로그를 원래대로 복원(설정 바이트 동일 확인). 테스트로 생긴 키(`apiPassword`, `apiWebPages`, `toolsMenu`) 삭제 |

결과 원본: `meas270.log`, `test270.log`, `test-log-2.7.0.txt`, 측정 스크립트 `scripts/`

### 캡처를 만든 방법
- 설정, 입력 추가, MultiLayout, 원격 제어 화면은 앱의 화면 밖 렌더 기능(`SnapshotView`)으로 찍었습니다. 화면 모양 탭과 오디오 입력 화면은 이 기능에 항목이 없어서 **캡처 전용 테스트 빌드**에 항목만 추가해 찍었습니다. 이 빌드는 **배포하지 않았고**, 패치에도 들어 있지 않습니다. UI 코드는 배포본과 같습니다.
- 메뉴(01, 02)는 실제 메뉴를 화면에 6초 띄우고 그 메뉴 창만 `screencapture`로 찍었습니다.
- MultiLayout(06)은 테스트용 MultiLayout 입력을 임시로 넣고 찍은 뒤 프로젝트를 복원했습니다.
- 오디오 입력(05)은 장치 목록에 **개인 기기 이름이 보여서 잘라냈습니다.** 원본은 올리지 마세요.

## 5. 검토 메모 (머지는 하되 알아둘 점)

- **#94**: Bonjour 조회는 NDI 수신 스레드에서만 실행됩니다(메인 스레드 아님). 송신기가 꺼져 있으면 재연결 한 번마다 최대 약 2초 더 걸리지만, 재연결 간격이 5–40초라 영향은 없습니다. 실제 카메라로는 확인하지 못했습니다.
- **#107**: `BusSource`에 `.output(n)` 케이스가 추가됐습니다. 2.7.0에서 Aux를 쓴 프로젝트를 2.6.x로 열면 **그 모니터 설정은 읽히지 않습니다**(앞으로만 호환). 출력이 출력을 따르는 것은 1단계로 막혀 있습니다.
- **#98**: 배율이 100 %일 때는 새 코드가 아예 붙지 않습니다.
- **#99**: 2.6.5에서 만든 옵션 설계(기본 꺼짐)를 유지합니다.
- **이번 변경과 무관한 기존 사소한 점** (다음 버전 후보):
  - macOS 26 파일 메뉴의 "Close"는 시스템 항목이라 한국어 UI에서도 영어로 나옵니다 (01 캡처).
  - 화면 모양 탭에서 "입력 타일"과 "컴팩트 모양"의 설명문 2개는 작은 회색 글씨가 아니라 본문 크기로 나옵니다 (예전 일반 탭에서도 그랬음, 04 캡처).

## 6. 운영자 확인 목록 (설치 후 1–2분)

1. 파일 메뉴에 "프로젝트 저장…" (⌘S)이 있는가 (#95)
2. 설정에 "화면 모양" 탭이 있고 스킨 등이 그쪽에 있는가 (#100)
3. 보기 배율을 100 %가 아닌 값으로 두고 Finder 파일을 입력 쪽으로 끌어 놓기 (#98)
4. MultiLayout 창 오른쪽에 "상자 / 전체 레이아웃" 전환이 있는가 (#114)

## 7. GPT 작업 순서

1. 저장소 `~/Documents/ChatGPT/HongMIX` (main `3d32f53`)에서 머지: #95 → #97 → #98 → #108 → #96 → #100 → #99 → #94 → #107 → #114 → #109 (모두 `--no-ff`). PR 헤드가 `merge/PR-heads.txt`와 다르면 멈추고 운영자에게 알릴 것.
2. `git apply merge/2.7.0-followups.patch`
3. 이 문서를 `docs/HANDOFF-2.7.0.md`로, `scripts/`를 `docs/test-results/2.7.0/scripts/`로 함께 커밋.
4. 결과 트리 해시는 `fe2a74a…`여야 합니다 (`git add -A; git write-tree`, ThirdParty/와 build/ 제외).
5. 커밋하지 말 것: `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/`
6. DMG와 PKG 빌드 225는 이미 만들고 검증했습니다. **다시 빌드하지 마세요.** SHA256은 `SHA256.txt`.
7. 릴리스 노트: 맨 위에 "먼저 해야 할 일" 표 → 2절의 English 열 → 캡처 (`-en`, 필요하면 `-ko`도).
8. PR 댓글은 `PR-댓글-초안.md`를 **운영자 승인 뒤에만** 올릴 것. #109에는 X-HongMix-Key로 바꾼 이유를 반드시 설명.
9. 열어 둘 것: #113, #92, #93, #110, #111, #101–#106, #112. 하지 말 것: 이슈 #45 답변, 이슈 #36 닫기.

## 8. 다음 버전 후보 (이번에 미포함)

- **#113** NDI 6.4 강제: SDK 업데이트(상단 2번) 후
- **Video Cue 시리즈** #101→#102→#103→#104→#105 (약 4,000줄. #103은 외부 업로드라 보안 검토 필수)
- **PTZ** #92, #93, #110, #111 (약 5,000줄, 실기 카메라 필요)
- **#106** 텔레프롬프터 (Video Cue와 같은 파일에서 충돌, 그 다음에)
- **#112** Remote Guests 그룹 (작성자 Draft)
- 5절의 기존 사소한 점 2개

다음 빌드 번호: **226**
