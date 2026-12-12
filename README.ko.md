<p align="center">
  <img src="Resources/AppIcon.png" width="140" alt="HongMix 아이콘">
</p>

<h1 align="center">HongMix</h1>

<!-- HongMix 2.5.1은 밴쿠버 국제공항(YVR)에서 업데이트했습니다. -->

<p align="center">
  <b>맥용 무료 라이브 방송·송출 스위처. M1 이후 모든 맥북 하나로 충분합니다. 윈도우 PC는 이제 필요 없습니다.</b><br>
  vMix 스타일 화면 · vMix 호환 API · SRT · RTMP · NDI® · DeckLink
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/tag/v2.8.9"><b>⬇️ HongMix 2.8.9 다운로드</b></a>
  &nbsp;·&nbsp; <a href="README.md">English</a>
  &nbsp;·&nbsp; <a href="docs/manual/HongMix-Manual.ko.md">설명서</a>
  &nbsp;·&nbsp; <a href="https://github.com/HongMix/HongMix/issues">의견 남기기</a>
</p>

> **처음 실행할 때 “열지 않음” 또는 “휴지통으로 이동”만 보이면:** **시스템 설정 › 개인정보 보호 및 보안**의 아래쪽에서 **그래도 열기**를 누르세요. 고급 사용자는 `xattr -dr com.apple.quarantine /Applications/HongMix.app`을 실행해도 됩니다. HongMix는 공개용 임시 서명이며 아직 Apple 공증 전입니다.

### 최신 업데이트 · 2.8.9
- **녹화 A/V 싱크 수정.** 미디어 파일 소리를 화면에 나온 프레임에 맞춰 섞고(시작·큐·페이드·일시정지 후에도), 테스트 신호 삑도 그 프레임에 나옵니다. 녹화 파일 실측 23.976·25·29.97·50·59.94 fps 모두 ±6 ms 이내(2.8.8: 파일 최대 ±1프레임, 테스트 신호 약 0.2초 늦음). 리플레이 내보내기와 라이브 출력도 같은 믹스를 씁니다.
- **인터레이스 출력.** **설정 › 비디오 › 주사 방식**: 프로그레시브(기본) 또는 1080i50·1080i59.94·1080i60, PAL 576i50, NTSC 480i59.94(NDI만). DeckLink는 카드의 인터레이스 모드, NDI는 interleaved 플래그. 녹화·송출은 프로그레시브 그대로.
- **출력별 포맷.** NDI·DeckLink 출력마다 해상도·p/i·프레임레이트를 따로 정할 수 있습니다(기본: 프로그램과 같게). 크기는 GPU로 바꾸고, 59.94→29.97·50→25 같은 정수 비율은 깔끔하며 그 밖의 변환은 저더 경고가 나옵니다. DeckLink는 카드가 지원하는 모드만 보여 줍니다.
- **프레임레이트 표기 통일.** 어디서나 23.976·24·25·29.97·30·50·59.94·60(23.98 없음), 주사 방식은 해상도에: 1080p23.976, 1080i59.94, 720p50. 설정 메뉴에만 짧은 설명(24p NTSC · 영화, PAL, NTSC, 정수). API·웹·Companion의 포맷 문자열은 공백이 빠집니다: "1080p59.94".

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/01-video-settings-ko.png" alt="HongMix 2.8.9 비디오 설정: 프레임레이트 설명과 주사 방식" width="100%"><br><sub>설명이 붙은 프레임레이트와 새 주사 방식(p / i)</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/02-output-format-ko.png" alt="HongMix 2.8.9 출력별 포맷" width="100%"><br><sub>출력별 포맷: 1080p50 프로그램에서 1080p25로</sub></td>
  </tr>
</table>

### 2.8.8
- **테스트 신호 입력.** **입력 추가 › Test Signal**은 파일 없이 앱 안에서 만드는 시험 화면입니다. 프로젝트 해상도·fps를 그대로 따릅니다. 패턴: SMPTE 컬러바 75%·100%, 그레이스케일, 검은 화면. 아래 검은 띠에 0–100% 눈금의 스윕 트랙이 있습니다.
- **A/V 싱크 + 좌우 확인.** 흰 바가 좌↔우로 왕복합니다(1·2·4초). 왼쪽 끝에 닿는 프레임에 **L 채널만** 삑 하고, 큰 **L** 상자가 초록으로 켜지고, 화면이 하얗게 번쩍입니다. 오른쪽 끝은 **R**. 삑은 그 프레임의 첫 샘플에서 시작해 한 프레임 동안 납니다. 그래서 받는 쪽(녹화·송출·모니터)에서 번쩍과 삑 사이의 차이가 곧 그 경로의 A/V 어긋남입니다. **스윕만**은 플래시 없이, **플래시만**은 1초마다 흰 화면 1프레임과 삑(좌우 번갈아·양쪽·L만·R만).
- **오디오.** 싱크 삑, 계속 톤, 끔. L·R 각각 켜기, 400 Hz–2 kHz, 레벨 기본 −20 dBFS.
- **카운트다운.** 한 프레임씩 줄어드는 mm:ss:ff. 0이 되면 반복 / 0에서 멈춤 / 검은 화면 / 다른 입력으로 컷(이 입력이 Program에 있을 때만, **처음부터**(Restart)로 다시 준비).
- **화면 표시.** 타임코드(TC·시계 시각·경과 시간), 프레임 번호, 입력 이름·해상도·fps, 문구 한 줄. 각각 켜기/끄기와 위치(위·가운데·아래 왼쪽·아래 오른쪽). 프레임 번호는 출력 프레임 클럭을 따르므로 출력이 한 프레임을 건너뛰면 번호도 건너뜁니다.
- **안전.** 타일에 TEST 표시, Program에 올라가면 빨간 **⚠ TEST SIGNAL**(MultiView의 Program 칸에도). 쓰지 않으면 부하가 없습니다. 이전 버전은 이 입력을 SMPTE 컬러바로 엽니다. API: `AddInput&Value=TestSignal`, `Restart&Input=n`.
- **2.8.6 이후 추가(2.8.7): MultiView 스코프와 미터.** MultiView의 어떤 칸이든 Program·Preview·입력 하나의 **웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램**으로 쓸 수 있습니다. **오디오 미터** 칸은 Master, 켜진 버스, 소리 있는 입력을 모두 보여 줍니다(−18 dBFS부터 노랑, −6 dBFS부터 빨강). **칸 오른쪽에 오디오 미터**는 입력·Preview·Program 칸 오른쪽에 스테레오 미터를 붙입니다. 그 MultiView가 나가는 곳(모니터, Output 2–4, NDI, 녹화)에 모두 나옵니다. 분석은 10 Hz로 최대 4개 소스를 함께 쓰고, 쓰는 칸이 없으면 아무것도 돌지 않습니다. 이전 버전에서는 빈 칸으로 열립니다.
- [2.8.9](https://github.com/HongMix/HongMix/releases/tag/v2.8.9)·[2.8.8](https://github.com/HongMix/HongMix/releases/tag/v2.8.8)·[2.8.7](https://github.com/HongMix/HongMix/releases/tag/v2.8.7) 전체 설명 보기

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/01-test-signal-ko.png" alt="HongMix 2.8.8 테스트 신호, L 상자 켜짐" width="100%"><br><sub>테스트 신호: 컬러바·스윕·L/R 상자·화면 표시</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/02-test-signal-settings-ko.png" alt="HongMix 2.8.8 테스트 신호 설정" width="100%"><br><sub>패턴·싱크 방식·오디오·카운트다운을 한 화면에서</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-ko.png" alt="HongMix 2.8.7 스코프와 오디오 미터가 있는 MultiView" width="75%"><br><sub>웨이브폼·퍼레이드·벡터스코프·히스토그램·미터 칸</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.8/03-multiview-warning-ko.png" alt="HongMix 2.8.8 MultiView의 TEST SIGNAL 경고" width="75%"><br><sub>Program 칸의 빨간 ⚠ TEST SIGNAL 경고</sub></td>
  </tr>
</table>

<details>
<summary><b>2.8.2~2.8.6의 전체 화면 41장 보기</b></summary>

### 2.8.6 · HyperDeck·Videohub 여러 대

HyperDeck과 Videohub를 IP만 다르면 몇 대든 추가하고 이름을 붙일 수 있습니다(설정 › 블랙매직). HyperDeck이 연결된 입력 타일에는 덱 이름, 현재 클립, 남은 시간, ● 녹화 / ⏮ / ▶⏸ / ⏭ 버튼이 나옵니다. 모든 HyperDeck·Videohub API 기능에 `Device=`(번호나 이름) 또는 `Input=`을 붙이고, 없으면 1번 장비입니다. 두 기능 모두 기본은 꺼져 있습니다. 기능을 기여해 주신 [@otiumvisuals](https://github.com/otiumvisuals) 님께 감사드립니다! 렌더 스레드 개선 아이디어는 Reddit의 Hawk_Super 님께 받았습니다.

| English | 한국어 |
|---|---|
| ![Blackmagic device settings](docs/screenshots/2.8.6/01-blackmagic-en.png) | ![블랙매직 장비 설정](docs/screenshots/2.8.6/01-blackmagic-ko.png) |
| ![HyperDeck controls](docs/screenshots/2.8.6/02-hyperdeck-en.png) | ![HyperDeck 제어](docs/screenshots/2.8.6/02-hyperdeck-ko.png) |
| ![Videohub device tabs](docs/screenshots/2.8.6/03-videohub-en.png) | ![Videohub 장비 탭](docs/screenshots/2.8.6/03-videohub-ko.png) |
| ![HyperDeck input tile](docs/screenshots/2.8.6/04-hyperdecktile-en.png) | ![HyperDeck 입력 타일](docs/screenshots/2.8.6/04-hyperdecktile-ko.png) |

### 2.8.5 · 웹 서버와 휴대폰 화면

| English / 데스크톱 | 한국어 / 휴대폰 |
|---|---|
| ![Web server settings](docs/screenshots/2.8.5/01-webserver-en.png) | ![웹 서버 설정](docs/screenshots/2.8.5/01-webserver-ko.png) |
| ![Bottom bar](docs/screenshots/2.8.5/02-bottombar-en.png) | ![하단 바](docs/screenshots/2.8.5/02-bottombar-ko.png) |
| ![Talent 휴대폰 화면](docs/screenshots/2.8.5/03-web-talent-phone-ko.png) | ![Talent 전체 화면](docs/screenshots/2.8.5/04-web-talent-fullscreen-phone.png) |
| ![믹서 휴대폰 화면](docs/screenshots/2.8.5/05-web-mixer-phone.png) | ![Video Cue 휴대폰 화면](docs/screenshots/2.8.5/06-web-videocue-phone-ko.png) |
| ![Remote phone page](docs/screenshots/2.8.5/07-web-remote-phone-en.png) | ![리모트 휴대폰 화면](docs/screenshots/2.8.5/07-web-remote-phone-ko.png) |
| ![탈리 휴대폰 화면](docs/screenshots/2.8.5/08-web-tally-phone-en.png) | |

### 2.8.4 · 저장 공간과 자동 복구

| English | 한국어 |
|---|---|
| ![Storage settings](docs/screenshots/2.8.4/01-storage-en.png) | ![저장 공간 설정](docs/screenshots/2.8.4/01-storage-ko.png) |
| ![Recordings](docs/screenshots/2.8.4/02-recordings-en.png) | ![녹화 파일](docs/screenshots/2.8.4/02-recordings-ko.png) |
| ![Recovery settings](docs/screenshots/2.8.4/03-recovery-settings-en.png) | ![자동 복구 설정](docs/screenshots/2.8.4/03-recovery-settings-ko.png) |
| ![Recovery banner](docs/screenshots/2.8.4/04-recovery-banner-en.png) | ![복구 안내](docs/screenshots/2.8.4/04-recovery-banner-ko.png) |
| ![Recovery complete](docs/screenshots/2.8.4/05-recovery-done-en.png) | ![복구 완료](docs/screenshots/2.8.4/05-recovery-done-ko.png) |

### 2.8.3 · X-Touch와 믹서 채널

| English | 한국어 |
|---|---|
| ![X-Touch and MIDI settings](docs/screenshots/2.8.3/01-xtouch-midi-settings-en.png) | ![X-Touch와 MIDI 설정](docs/screenshots/2.8.3/01-xtouch-midi-settings-ko.png) |
| ![Mixer channel name](docs/screenshots/2.8.3/02-mixer-channel-name-en.png) | ![믹서 채널 이름](docs/screenshots/2.8.3/02-mixer-channel-name-ko.png) |

### 2.8.2 · 스트리밍·리프레임·상세 EQ

| English | 한국어 |
|---|---|
| ![Streaming settings](docs/screenshots/2.8.2/01-stream-settings-en.png) | ![스트리밍 설정](docs/screenshots/2.8.2/01-stream-settings-ko.png) |
| ![Platform recommendations](docs/screenshots/2.8.2/02-platform-list-en.png) | ![플랫폼 권장값](docs/screenshots/2.8.2/02-platform-list-ko.png) |
| ![Detailed EQ and spectrum](docs/screenshots/2.8.2/03-detailed-eq-spectrum-en.png) | ![상세 EQ와 스펙트럼](docs/screenshots/2.8.2/03-detailed-eq-spectrum-ko.png) |
| ![Vertical 9:16 blur](docs/screenshots/2.8.2/04-vertical-9x16-blur-en.png) | ![세로 9:16 블러](docs/screenshots/2.8.2/04-vertical-9x16-blur-ko.png) |

</details>

<details>
<summary>HongMix의 다른 화면 캡처 보기</summary>

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/01-extra-features-videohub-hyperdeck-ko.png" alt="HongMix 2.8.1 추가 기능" width="100%"><br><sub>기본으로 꺼진 Videohub·HyperDeck 옵션</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/04-scripts-ko.png" alt="HongMix 2.8.1 Scripts" width="100%"><br><sub>API와 Sleep으로 만드는 짧은 자동 순서</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.1/06-remote-studio-ko.png" alt="HongMix 2.8.1 Remote Studio" width="75%"><br><sub>믹스마이너스가 포함된 Remote Studio SRT 연결</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/01-파일메뉴-프로젝트저장-PR95-ko.png" alt="HongMix 2.7.0 프로젝트 저장 메뉴" width="100%"><br><sub>macOS 26에 돌아온 프로젝트 저장…</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/02-Tools메뉴-PR99-ko.png" alt="HongMix 2.7.0 Tools 메뉴" width="100%"><br><sub>선택해서 켜는 독립 Tools 메뉴</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/05-오디오입력-목록숨김-PR96-ko.png" alt="HongMix 2.7.0 오디오 입력 목록 옵션" width="100%"><br><sub>오디오 입력을 믹서에만 표시</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/07-원격제어-웹페이지허용-PR109-ko.png" alt="HongMix 2.7.0 X-HongMix-Key 안내" width="100%"><br><sub>X-HongMix-Key 안내와 보호</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-main-switcher-test-patterns.png" alt="생성한 테스트 패턴을 사용한 HongMix 2.0.5 메인 스위처" width="100%"><br><sub>메인 스위처 · 생성한 테스트 패턴</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-ptz-control-test-patterns.png" alt="HongMix 2.0.5 PTZ 제어 창" width="100%"><br><sub>독립된 다중 카메라 PTZ 제어</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-new-input-types.png" alt="HongMix 2.0.5 새 입력 형식" width="100%"><br><sub>Photos·PDF 슬라이드·Virtual Set 입력</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-recording-safety.png" alt="HongMix 2.0.5 녹화 안전 설정" width="100%"><br><sub>백업 녹화와 디스크 이어쓰기</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-stream-monitor.png" alt="HongMix 2.0.5 송출 모니터" width="100%"><br><sub>목적지별 송출 상태</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-midi-settings.png" alt="HongMix 2.0.5 MIDI 설정" width="100%"><br><sub>MIDI 학습·템플릿·LED 탤리</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/ko-main.png" alt="HongMix 메인 스위처와 믹서" width="100%"><br><sub>Preview·Program·오디오 믹서가 있는 메인 스위처</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/ko-audio-mixer.png" alt="HongMix 오디오 믹서" width="100%"><br><sub>오디오 믹서: Master·버스·FX·공유 링크</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.0/ko-02-layers-editor.png" alt="HongMix 레이어 편집" width="100%"><br><sub>레이어 편집: 최대 10개, 자르기·정렬·프리셋</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/ko-multiview.png" alt="HongMix MultiView 편집" width="100%"><br><sub>MultiView 편집: 7가지 배치·이름·탤리 테두리</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/ko-videocue.png" alt="HongMix Video Cue" width="100%"><br><sub>Video Cue: GO / STOP / PANIC 큐 목록</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/ko-multilayouts.png" alt="HongMix MultiLayouts" width="100%"><br><sub>MultiLayouts: 8칸 장면과 애니메이션 전환</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/ko-talentcue.png" alt="HongMix Talent Cue" width="100%"><br><sub>Talent Cue: 무대 타이머와 출연자 메시지</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/05-teleprompter-ko.png" alt="HongMix 텔레프롬프터" width="100%"><br><sub>디스플레이 프로필과 PIN 조작이 있는 텔레프롬프터</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.6/ko-captions.png" alt="HongMix 실시간 자막" width="100%"><br><sub>맥 안에서 만드는 실시간 자막과 번역</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.1.1/ko-03-preshow-check.png" alt="HongMix 방송 전 점검" width="100%"><br><sub>방송 전 점검: 실행할 때 맥·네트워크·장비 확인</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/ko-05-web-remote-switcher.png" alt="휴대폰의 HongMix 웹 리모트" width="60%"><br><sub>휴대폰 웹 리모트</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/ko-08-tally.png" alt="HongMix 카메라 탤리 화면" width="60%"><br><sub>카메라 탤리 화면</sub></td>
  </tr>
</table>

</details>

### 1.4.2
- **macOS Space에 맞춘 Display 출력:** Output Window와 디스플레이 채우기가 현재 데스크톱에 그대로 열립니다. 초록 버튼은 검은 전체화면 Space를 남기지 않으며 Esc·더블클릭·우클릭으로 일반 창에 복귀합니다.
- **출력 설정 분리:** Record, External(NDI·DeckLink), Stream 설정을 각각 분리했습니다. External은 Output 2–4 라우팅, Stream은 이중 백업 경로를 함께 설정합니다.
- **Monochrome 운영 스킨:** Preview·Program·ON AIR·경고처럼 의미가 있는 상태에만 색을 사용합니다. 기존 기본 스킨도 설정에서 선택할 수 있습니다.
- **모니터링 작업 흐름:** Display 설정, Replay, Scopes를 하단 버튼으로 바로 열 수 있습니다. Statistics & Monitoring은 다른 모니터·데스크톱으로 옮길 수 있는 별도 창입니다.
- **검증:** 일반 창과 macOS 전체화면 스위처 상태에서 Display 회귀 테스트 총 16/16 단계를 통과했습니다. 다중 모니터 실제 장비 검증은 남아 있습니다.
- 공개 캡처에는 생성한 테스트 패턴만 사용했습니다. 사람 얼굴·타사 방송 영상·스트림 키는 포함하지 않았습니다. [한국어 릴리스 노트](docs/RELEASE-NOTES-1.4.2.ko.md) · [English release notes](docs/RELEASE-NOTES-1.4.2.md)

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-main-switcher-test-patterns.png" alt="테스트 패턴을 사용한 HongMix 1.4.2 Monochrome 메인 스위처" width="100%"><br><sub>Monochrome 스위처 · 생성한 59.94p 테스트 패턴</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-display-settings-test-patterns.png" alt="HongMix 1.4.2 Display 출력 설정" width="100%"><br><sub>별도 출력 창·디스플레이 채우기·소스 선택</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-statistics-monitoring-test-patterns.png" alt="HongMix 1.4.2 통계 및 모니터링 창" width="100%"><br><sub>독립된 Statistics &amp; Monitoring 창</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-external-output-settings.png" alt="HongMix 1.4.2 External 출력 설정" width="100%"><br><sub>NDI·DeckLink와 Output 2–4 라우팅</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/1.4.2/1.4.2-stream-settings.png" alt="HongMix 1.4.2 Stream 설정" width="75%"><br><sub>분리된 RTMP/SRT 설정과 이중 백업 경로</sub></td>
  </tr>
</table>


---

## 이제 맥북이 스위처입니다.

"맥으로 라이브 방송 할 수 있어요?" 이 질문에 대한 답은 오랫동안 **"윈도우 PC 하나 사세요"**였습니다.

HongMix는 그 답을 바꾸려고 만든 프로그램입니다. Apple Silicon용으로 처음부터 새로 짠 라이브 프로덕션 스위처입니다.
- 화면은 Metal로 처리합니다.
- 인코딩은 VideoToolbox를 씁니다.
- 소리는 CoreAudio로 다룹니다.

윈도우 PC도, 가상머신도, Rosetta도 필요 없습니다.

뚜껑을 열고 카메라, SRT, NDI를 꽂으면 바로 온에어입니다.

- **프레임당 평균 1.5ms 렌더**: 1080p59.94에서 M 시리즈 맥 기준 **프레임 드롭 0**
- **설치 거의 한 번으로 끝**: FFmpeg, SRT, NDI® 런타임, Chromium 웹 엔진이 설치 파일 하나에 다 들어 있습니다. 따로 설치하는 것은 선택 기능뿐입니다: OMT 입력용 OMT 라이브러리, DeckLink 카드용 Blackmagic Desktop Video(“추가 설치” 참고).
- **손에 익은 그대로**: vMix와 같은 화면 구성·단축키·HTTP/TCP API를 씁니다. 그래서 Companion이나 Stream Deck을 그대로 연결할 수 있습니다.

## 만든 이유

안녕하세요. 한국에서 조그맣게 방송 기술을 하고 있는 **홍승훈**입니다. 라이브 프로덕션과 SRT·LiveU 원격 송출, 그리고 그 뒤의 시스템을 다룹니다.

저는 맥을 사랑합니다. 그리고 **vMix**도 사랑합니다. vMix는 많은 방송인에게 라이브 프로덕션이 어떠해야 하는지 알려 준 프로그램입니다. HongMix는 vMix를 **레퍼런스로 삼아, 존경하는 마음으로** 만들었습니다. 화면 구성도, 운영 흐름도, API도 vMix를 기준으로 했습니다. 그 경험을 제가 매일 들고 다니는 맥에서도 누리고 싶었습니다.

팔려고 만든 프로그램이 아닙니다. "내 맥으로도 이게 됐으면…" 하고 한 번쯤 생각해 본 **전 세계의 방송 기술자들을 위해** 만들었습니다. 이제 여러분 손에 드립니다. 마음껏 써 보시고, 부숴 보시고, 의견을 들려주세요.

> 나는 방송을 사랑하고, 기술을 사랑합니다. 당신들의 의견을 존중합니다. — 홍승훈

<p align="center"><img src="docs/screenshots/hongmix-program.jpg" alt="프로그램 출력 (1080p59.94)" width="80%"><br><sub>프로그램 출력 (1080p59.94)</sub></p>

## 들어 있는 기능

| 구분 | 기능 |
|---|---|
| **입력** | 카메라·캡처카드(FaceTime, 아이폰 연속성, USB HDMI), **SRT**, **RTMP** 수신, URL/UDP/HLS, **NDI®**, **Blackmagic DeckLink**, **OMT**(외부 libomt), 미디어·**List**, 이미지/PDF/슬라이드, 타이틀, **시계**, **테스트 신호**(컬러바, 스윕·플래시 A/V 싱크, 카운트다운), 화면·창 캡처, **웹 브라우저**(소리 포함), 오디오 장치, 입력별 **방송 금지** |
| **스위칭** | Cut, 전환 4슬롯, T‑바, 스팅어, **오버레이 8채널**, FTB, **트리거**, **런다운(큐시트)**, 스케줄러, 스크립트, Quick Play, Video Cue 목록·그룹, MultiLayout 장면 |
| **화면** | Metal GPU 합성, **레이어**(2·4·9·16분할, PIP), MultiLayouts, 색 보정, 크로마키, AI 배경 제거, AI 업스케일, **3D LUT(.cube)**, 출력 회전·반전, **스코프**(창·MultiView 칸) |
| **오디오** | Master + 버스 A~G, 입력별 버스 레벨, 버스 이름·색, 입력용 노이즈 감소, **상세 파라메트릭 EQ·실시간 스펙트럼**, 컴프·게이트·딜레이, 실험적 **Audio Unit 효과**, **자동 더킹**, EBU R128 **LUFS**, 인터페이스 채널별 입력, **Mackie Control·X-Touch** 모터 페이더·스크리블, 헤드폰 모니터, **MultiView 오디오 미터** |
| **출력** | 출력별 소스·오버레이 선택, RTMP·SRT(**이중 경로**, **리턴 피드**), 플랫폼 권장값, **9:16·1:1 리프레임**, 해상도·절반 fps·**멀티트랙 오디오** 녹화, **방송 딜레이 + DUMP**, MultiCorder, NDI/DeckLink **출력별 포맷**(크기·p/i·레이트), **인터레이스 출력**(1080i50/59.94/60, 576i50, 480i59.94), MultiView·Talent·디스플레이 창, 독립 캔버스 크기·프레임레이트 |
| **운영 도구** | 송출 전 점검, USB 속도 경고, SRT 상황판, 사고 기록, 비밀값을 가리는 앱 로그, 세션 백업 3개, **화면 멈춤 감지·방송 자동 복구**, 저장 공간·녹화 파일 정리, 실시간 자막·번역, Replay, 데이터 소스, Video Cue, Talent Cue, 텔레프롬프터, **TEST SIGNAL 경고가 붙는 테스트 신호** |
| **제어** | vMix 호환 HTTP 8088 / TCP 8099 API, Companion 모듈·`/companion.json`, 휴대폰 탤리, 웹 리모트, 보호된 Video Cue·Audio Mixer·Talent 링크, **한 화면 웹 서버 제어·자체 점검**, 웹페이지별 스위치, 사회자 전체 화면, **37개 자막 언어**, **접근 제어**(로컬/네트워크/링크만, IP 제한·비밀번호), MIDI, Videohub·HyperDeck(여러 대), Remote Studio |
| **언어** | 한국어 / English (설정에서 바로 전환) |

### 기능 안내

기능마다 무엇을 하는지, 어디에 있는지, 한계는 무엇인지 정리했습니다. 단계별 설명은 [사용 설명서](docs/manual/HongMix-Manual.ko.md)에 있습니다.

**입력**
- **카메라·캡처카드**(입력 추가 › Camera, ⌘I): 내장·연속성 카메라와 UVC 캡처 장치. **Auto** 형식은 프로젝트 프레임레이트에 맞추고, 카메라와 오디오 장치를 자동으로 짝지을 수 있습니다.
- **파일**: 영상, 이미지, 사진 폴더, PDF를 입력 영역에 끌어 놓습니다. 여러 영상을 Option을 누른 채 놓으면 **List** 입력 하나가 됩니다. MP4, MOV(알파 있는 ProRes 4444 포함), MXF, TS, MKV, AVI, MP3, WAV. PowerPoint·Keynote·ODP 슬라이드는 Quick Look으로 변환합니다(오피스 불필요, 애니메이션은 빠짐).
- **SRT / RTMP / URL**: SRT 콜러·리스너·랑데부(암호, Stream ID), 푸시를 받는 RTMP 서버, RTMP / HLS / HTTP / RTSP / UDP / TCP 주소. 최근·저장한 SRT 연결 목록, 연결 중에는 RTT·손실과 권장 지연을 보여 주고 **권장값 넣기**로 바로 적용합니다.
- **NDI®**(NDI 6 런타임 내장): 저대역폭 모드, 다른 서브넷용 추가 검색 IP. **OMT**는 라이브러리 두 개를 직접 설치해야 합니다(“추가 설치” 참고).
- **화면·창 캡처**: 앱 소리나 시스템 소리, 마우스 포인터 포함. 화면 및 시스템 오디오 녹음 권한이 필요합니다.
- **웹 브라우저**: 내장 Chromium, 소리와 투명 배경 지원. 모니터에서 페이지를 바로 클릭하고 입력할 수 있습니다.
- **색·시계·테스트 신호**: 컬러바, 단색, 투명. 시계·카운트다운·스톱워치·스튜디오 시계는 기본으로 **방송 금지**(MultiView와 모니터에만 표시). 2.8.8의 **테스트 신호**는 위 설명 참고.
- **오디오 입력**: 인터페이스의 스테레오 쌍이나 모노 채널을 고르거나, 채널마다 입력을 하나씩 추가합니다. 다른 샘플레이트는 48 kHz로 바꿉니다.
- **가상 입력**: 다른 입력과 같은 화면을 다시 디코딩하지 않고 쓰면서 위치·자르기·레이어는 따로 둡니다.
- **신호 끊김 대비**: 라이브 입력마다 끊겼을 때 보여 줄 화면과 **백업 입력**을 정합니다. 송출 중 끊기면 백업으로 바꾸고 신호가 돌아오면 되돌립니다.

**스위칭**
- **PREVIEW**에서 준비하고 **CUT**(Space), **AUTO**, **Quick Play**(Return), T‑바로 **PROGRAM**에 보냅니다. 전환 슬롯 4개, 각 0–5초, **⌥1–4**로 바로 실행.
- **스팅어**는 미디어 입력을 컷 지점과 함께 한 번 재생합니다. **FTB**는 화면과 소리를 함께 줄입니다.
- **오버레이 1–8**: 타일의 1–8을 누르면 Program 위에 올라갑니다(하단 자막, 로고, PIP). 채널별 효과·시간·PIP 위치는 도구 › 오버레이 설정.
- **트리거**: 입력이 Program·오버레이에 오르내릴 때, 재생이 끝날 때, 카운트다운이 0일 때 함수를 실행합니다(지연 가능).
- **런다운 / 큐시트**, **스케줄러**(정한 시각·요일에 함수 실행), **스크립트**(한 줄에 API 함수 하나와 `Sleep`).
- **Video Cue**: 그룹, 페이드, 시작·끝 지점, 끝난 뒤 동작이 있는 큐 목록과 **GO / STOP / PANIC**. 출력 여러 개, 출력별 프레임, 배경, 테스트 카드, 보호된 휴대폰 링크. **GO는 미디어 검사를 기다리지 않습니다.**
- **MultiLayouts**: 장면마다 최대 8칸, 날아오기·커지기·페이드·컷으로 장면 전환, **TAKE**로 준비한 장면을 송출.
- 단축키는 vMix와 같고 설정 › 단축키에서 바꿀 수 있습니다.

**화면**
- **위치** 편집: 화면에서 끌어 옮기고 크기·자르기, 픽셀 값 입력, 맞춤·채우기·늘이기, 가로·세로 따로 확대.
- **레이어**: 입력마다 최대 10개. 2·3·4·9·16분할, 1+3, 1+5, PIP 템플릿, 자동 배정, 간격, 테두리, 정렬·균등 배치, 자석 맞춤, 자르기, 잠금, 배치 프리셋.
- **색 보정**: 노출, 대비, 하이라이트, 그림자, 색온도, 틴트, 채도, 색조, 리프트·감마·게인. Log 카메라용 **3D LUT**(`.cube`, 0–100%).
- **키**: 기본·고급 크로마키와 **AI 배경 제거**(투명·블러·이미지 배경). 1080p59.94 시험 기준 한계: 키를 켠 HD 4개 또는 4K 2개.
- **AI 업스케일**: 저해상도 소스 확대(macOS 26 이상). 입력이 Program·Preview·송출 중 레이어에 있을 때만 작동합니다.
- **캔버스**: UHD 픽셀 수 이내의 아무 크기, 1–120 fps. 세로 9:16은 실험 기능. 출력마다 회전·반전.
- **스코프**: 웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램을 별도 창(**+**로 추가)과 2.8.7부터 MultiView 칸에서.

**오디오**
- **Master와 버스 A~G**. **M / A / B …**로 입력을 Master와 버스에 보내고, Solo는 헤드폰으로, **Audio Auto**는 화면을 따라갑니다.
- **버스별 레벨**: 믹서 위에서 버스를 고르면 입력 페이더가 그 버스로 가는 레벨만 바꿉니다(IEM·송출용 믹스). 버스 이름·색.
- **채널 FX**: 노이즈 감소(입력만, 3–24 dB, 지연 없음), 게이트, EQ, 컴프. **상세 EQ**는 커브와 실시간 스펙트럼. 게인 최대 +24 dB.
- **자동 더킹**(사회자 마이크가 말하면 음악을 줄임, 기본 −15 dB), **LUFS** 미터.
- **Audio Unit 효과**(실험, 기본 꺼짐): Apple 내장 효과와 직접 설치한 AU 효과를 별도 프로세스에서 실행합니다. 느리거나 멈춘 플러그인은 건너뜁니다. VST·VST3는 지원하지 않습니다.
- **X-Touch / Mackie Control**: 모터 페이더가 입력 채널과 Master를 따르고, 스크리블에 이름·번호·탤리 색, MUTE·SOLO·SELECT·REC LED, 뱅크 이동(설정 › MIDI).
- **믹서 공유**: 보호된 링크로 음향 감독이 휴대폰·노트북에서 페이더·미터·뮤트·솔로·버스 키를 씁니다.

**출력**
- **녹화(REC)**: MP4·MOV·MPEG-TS, H.264·HEVC·ProRes 422. 더 작은 해상도나 절반 프레임레이트, N분마다 새 파일, 두 번째 디스크 백업 녹화, 디스크가 차면 다른 디스크로 이어 쓰기, 버스를 별도 오디오 트랙으로, **디스크 속도 테스트**. 진행 중인 녹화·송출을 멈출 때는 먼저 묻습니다.
- **송출(STREAM)**: RTMP·SRT 목적지 여러 개, H.264·HEVC, VBR·CBR, 플랫폼 권장값, 백업 서버로 **이중 경로**, **방송 딜레이**(5초–6시간)와 **DUMP**, **9:16·1:1 리프레임** 송출(자르기·블러·검정 채움, 크롭 위치 실시간 조정). 송출 모니터는 비트레이트, 드롭, SRT RTT·손실, 재연결을 보여 줍니다. **리턴 피드**는 Program을 SRT 리스너로 현장에 돌려보냅니다.
- **EXTERNAL**: NDI·DeckLink 출력, Fill & Key 선택. 출력마다 Program, Preview, MultiView, Output 2–4, 입력 하나를 고르고 오버레이를 뺄 수 있습니다. 2.8.9부터 출력마다 해상도·p/i·프레임레이트를 따로 정할 수 있고, 프로젝트를 인터레이스(1080i, 576i, NDI의 NTSC 480i)로 낼 수 있습니다.
- **DISPLAY·출력 창·MultiView**: 모니터별 소스, **모니터 번호 표시**, 7가지 MultiView 배치, 라벨, 스코프 칸, 오디오 미터. 부하가 크면 Program보다 MultiView가 먼저 프레임레이트를 낮춥니다.
- **MultiCorder**: 고른 입력을 각각 따로 녹화합니다.
- **Remote Studio**: HongMix 두 대를 SRT로 잇고 서로 믹스마이너스를 보냅니다.

**운영 도구와 안전**
- 실행할 때 **방송 전 점검**(맥 부하, 배터리, 발열, 네트워크, 선택 속도 측정)과 쇼를 점검하는 **송출 전 점검**(출력, 백업, SRT 품질, 디스크, 무음, 클리핑)을 초록·노랑·빨강으로.
- **방해 금지 모드**: 열 때 켜고 끝낼 때 끄기, 위쪽 버튼.
- **사고 기록(블랙박스)**: 송출·녹화 중 신호 끊김, 드롭, 무음, SRT 손실, 출력 오류를 앞뒤 약 10초 Program 화면과 SRT 판정과 함께 저장합니다(`~/Movies/HongMix/Incidents`).
- **충돌 안전망(Backstage)**: 충돌 뒤 HongMix를 다시 열고 사회자 링크를 유지합니다. **자동 복구**를 켜면 송출, 녹화(새 파일), NDI·DeckLink 출력, MultiCorder, 오버레이를 되살립니다. **멈춤 감지**는 창과 화면이 10–30초 멈추면 다시 시작합니다. 기본은 꺼져 있습니다.
- **저장 공간** 설정: 사용량, 사고 기록 자동 정리, 캐시 비우기, 끝낼 때 리플레이 버퍼 비우기. 녹화 파일은 자동으로 지우지 않습니다.
- **인스턴트 리플레이**: 소스 최대 4개, 마크, 슬로 모션과 AI 슬로 모션(기본 꺼짐, GPU 많이 씀), 16:9·9:16·1:1 내보내기.
- **실시간 자막**(맥 안에서 음성 인식): 37개 언어, 번역 18개 언어, 스타일, 세션마다 `.srt` 파일.
- 타이틀·티커용 **Talent Cue**, **텔레프롬프터**, **데이터 소스**(Excel, JSON, XML/RSS, 텍스트, Google 시트).

**제어**
- **HTTP 8088 / TCP 8099**는 vMix API를 따릅니다. Companion vMix 모듈과 Stream Deck은 IP만 이 맥으로 바꾸면 됩니다. HongMix 전용 함수는 [docs/FUNCTIONS.md](docs/FUNCTIONS.md)에 있고, XML 상태에 Video Cue·MultiLayout·출력·HyperDeck·Videohub 피드백이 들어 있습니다.
- **설정 › 웹 서버**: 웹 리모트, API, TCP, 사회자, Video Cue, 믹서, 텔레프롬프터, 받은 편지함, 탤리, Backstage 링크를 포트별로 모아 복사·새 링크·켜기/끄기와 **전체 점검**을 제공합니다.
- **웹 리모트**는 노트북·아이패드·휴대폰에서, **탤리** 화면은 카메라별 빨강·초록 표시만 하고 아무것도 바꾸지 못합니다.
- **MIDI**: 학습 모드, 템플릿, LED 탤리. **Videohub** 라우팅과 **HyperDeck** 조작(여러 대, 기본 꺼짐).

## 지금까지 확인된 것

Apple Silicon 맥에서 동작을 확인했습니다.
- SRT 입력·송출
- RTMP 입력·송출
- NDI® 송수신(NDI 6)
- 맥 내장 FaceTime 카메라, 아이폰 카메라 인식
- **USB HDMI 캡처카드(하기비전)** 인식
- **Blackmagic DeckLink:** SDK 빌드 연동과 입출력 설정 구현, 실제 장비 검증 전
- 웹 브라우저 입력(소리 포함)
- 미디어·리스트 재생
- H.264 녹화와 멀티트랙 오디오
- 레이어, LUT
- 방송 딜레이
- vMix 호환 API(Companion 방식 연결)
- 녹화 A/V 싱크(2.8.9): 미디어 파일·테스트 신호 모두 23.976–59.94 fps에서 ±6 ms 이내
- 테스트 신호: 23.976·25·29.97·50·59.94 fps 녹화에서 카운트다운 프레임 정확, 삑 위치 샘플 단위 일정

알려진 한계:
- HyperDeck·Videohub·X-Touch는 시뮬레이터 장비로 시험했습니다. 실제 장비 제보를 기다립니다.

**테스트를 부탁드립니다.** 아직 베타이고, 제 책상 위에 있는 장비로만 시험할 수 있었습니다. 특히 이런 환경에서 써 보시고 알려 주세요.
- 갖고 계신 캡처카드와 카메라
- 현장의 SRT / RTMP / NDI 연결(LiveU, OBS, 다른 스위처 등)
- Companion / Stream Deck 연결
- 몇 시간 이상 이어지는 방송
- 다른 맥 모델

"M2 Air + 엘가토에서 잘 됨" 같은 짧은 제보도 큰 도움이 됩니다. → **[의견 남기기 (Issues)](https://github.com/HongMix/HongMix/issues/new/choose)**

## 자주 묻는 질문

**윈도우에서 vMix를 쓰는데, 맥에서도 같은 방식으로 할 수 있나요?**
HongMix는 vMix의 화면 구성과 API를 존경하는 마음으로 참고했습니다. 그래서 맥에서도 손에 익은 흐름 그대로 운영할 수 있습니다. vMix를 대체하려는 게 아니라, 맥북밖에 없는 순간을 위한 프로그램입니다. vMix는 훌륭한 프로그램입니다.

**맥북에서 쓸 수 있는 무료 라이브 스위처, SRT·NDI 되는 거 없나요?**
HongMix가 바로 그겁니다.
- SRT 리스너/콜러 입·출력(링크 통계 포함)
- NDI® 입·출력
- RTMP 입·출력
- 녹화
- 이 모든 게 무료 설치 파일 하나에 들어 있습니다.

**Companion · Stream Deck 연결되나요?**
됩니다. vMix HTTP(8088)/TCP(8099) API를 그대로 지원합니다. Companion의 vMix 모듈에서 IP만 이 맥으로 바꾸면 연결됩니다.

**LiveU·SRT 피드, 캡처카드, DeckLink, 아이폰 카메라도 되나요?**
- SRT 피드(LiveU 등): 콜러·리스너로 연결됩니다.
- Blackmagic DeckLink: SDK 연동과 입출력 설정은 구현됐으며 실제 장비 검증 전입니다.
- USB HDMI 캡처카드: 표준(UVC) 캡처카드는 카메라처럼 잡힙니다. 하기비전 캡처카드로 확인했고, 엘가토·매그웰 등도 같은 방식이라 될 것으로 보입니다(제보 부탁드립니다).
- 아이폰: 연속성 카메라로 바로 쓸 수 있습니다.

**새 현장에서 립싱크와 좌우 채널은 어떻게 확인하나요?**
**테스트 신호**(2.8.8)를 Program에 올리고 받는 쪽을 보세요. 흰 번쩍임과 삑이 같이 와야 하고, 왼쪽 삑은 켜진 **L** 상자와 함께 와야 합니다. 둘 사이의 차이가 그 경로의 A/V 어긋남입니다.

**OBS랑 뭐가 달라요?**
OBS는 훌륭한 송출 프로그램입니다. HongMix는 vMix 계열의 프로덕션 스위처입니다. Preview/Program, 전환, 오버레이, 멀티 버스 오디오, 자막, 제어 API 중심이라 쓰는 방식이 다릅니다.

**어떤 맥에서 되나요?** macOS 14 이상의 Apple Silicon 맥(M1 이후 전 모델)입니다. 인텔 맥은 지원하지 않습니다.

## 설치

### 필요한 것

| | 필요 |
|---|---|
| **맥** | Apple Silicon(M1 이후). 인텔 맥은 지원하지 않습니다. |
| **macOS** | 14 Sonoma 이상. 실시간 자막은 macOS 26에서 새 엔진을 쓰고, AI 업스케일은 macOS 26이 필요합니다. |
| **NDI®** | 따로 설치할 것 없음. NDI 6 런타임이 앱에 들어 있습니다(2.8.x는 NDI 6.4). NDI Tools는 시험용으로 선택. |
| **DeckLink / UltraStudio** | Blackmagic **Desktop Video** 드라이버 |
| **OMT 입력** | `libomt.dylib`, `libvmx.dylib`(v1.0.0.19)를 `/usr/local/lib`에. [설명서](docs/manual/HongMix-Manual.ko.md#omt) 참고 |
| **실시간 자막** | 음성 인식 권한. 인식은 맥 안에서 합니다. |
| **원격 게스트** | 인터넷(외부 VDO.Ninja 서비스 사용). 기본 꺼짐. |

1. [Releases](https://github.com/HongMix/HongMix/releases/latest)에서 최신 **HongMix DMG 또는 PKG**를 받습니다. macOS 14 이상, Apple Silicon 맥이 필요합니다. 응용 프로그램 폴더에 설치하는 PKG를 권장합니다.
2. 더블클릭해서 설치합니다.
3. 처음 열 때만 응용 프로그램 폴더에서 HongMix를 우클릭 → **열기** → **열기** 하세요. 아직 Apple 공증을 받지 않은 앱이라 macOS가 한 번 확인합니다.

설명서: [한국어](docs/manual/HongMix-Manual.ko.md) · [English](docs/manual/HongMix-Manual.en.md) (텍스트판: `docs/HongMix-설명서.txt`, `docs/HongMix-Manual-EN.txt`)

### 추가 설치와 설정

| 쓰려는 기능 | 따로 할 일 | 안 하면 |
|---|---|---|
| 기본 기능(카메라, SRT/RTMP, NDI, 웹 브라우저, 녹화·송출, 테스트 신호) | 없음. 설치 파일에 들어 있습니다 | — |
| **OMT 입력** | [한국어 설명서](docs/manual/HongMix-Manual.ko.md#omt)에 따라 `libomt.dylib`와 `libvmx.dylib` 설치, 로컬 네트워크 허용 | 입력 추가 › OMT에 라이브러리를 찾을 수 없다고 표시 |
| **Blackmagic DeckLink 카드** | Blackmagic 지원 사이트에서 **Desktop Video** 설치 | DeckLink 장치가 목록에 안 나옴 |
| **Companion / Stream Deck** | **설정 › 웹 서버**에서 원격 제어 켜기, **같은 네트워크의 장비** 허용. 기존 vMix 모듈은 그대로 사용 | 연결 안 됨. **링크만** 모드에서도 안 됨 |
| **HongMix Companion 모듈** | Companion 5.1+, Node.js 22와 직접 만든 모듈 패키지. 설명서 참고. 이 설치 방법은 **아직 직접 확인하지 못함** | 기존 vMix 모듈 사용 |
| **웹 리모트·사회자·Video Cue·믹서 링크** | **설정 › 웹 서버**에서 원격 제어 켜기. 링크만 열려면 **링크만** 선택 | 링크가 안 열림 |
| **HyperDeck / Videohub** | 설정 › 블랙매직에서 **HyperDeck 사용** / **Videohub 라우터 사용**을 켜고 장비를 주소로 추가(포트 9993 / 9990) | 도구가 안 보임 |
| **X-Touch / Mackie Control** | 설정 › MIDI에서 Mackie Control을 켜고 포트 선택 | 페이더가 안 움직임 |
| **화면 캡처** | 화면 및 시스템 오디오 녹음 허용 후 HongMix 다시 실행 | 화면 녹음 권한 안내 |
| **Google 시트 데이터 소스** | 시트를 **링크가 있는 모든 사용자**로 공유 | HTTP 401/403 |

## macOS 권한

각 기능을 처음 쓸 때 macOS가 허용을 묻습니다 (시스템 설정 › 개인정보 보호 및 보안):

| 기능 | 권한 |
|---|---|
| Desktop Capture 입력, 시스템 오디오 | **화면 및 시스템 오디오 녹음** |
| 카메라 / 캡처 카드 입력 | 카메라 |
| Audio Input (마이크, 오디오 인터페이스), 캡처카드 소리 | 마이크 |
| NDI·OMT 검색, SRT/RTMP 수신, 원격 제어, Companion | 로컬 네트워크 |
| 실시간 자막 | 음성 인식 |
| 열 때·끝낼 때 방해 금지(선택) | HongMix 단축어를 한 번 승인(단축어 앱) |

HongMix는 손쉬운 사용 권한을 쓰지 않습니다. 권한을 켠 뒤에는 **HongMix를 종료했다가 다시 실행**하세요. 화면 녹음 권한은 앱을 다시 켤 때 적용됩니다.

**HongMix를 켜 두었는데도 Desktop Capture에 "Screen Recording permission needed"가 나오나요?**
macOS는 권한을 앱의 서명에 기록합니다. 배포판은 아직 공증 없이 임시(ad-hoc) 서명이라, 업데이트 후 macOS가 HongMix를
새 앱으로 볼 수 있습니다. 설정 화면에는 예전 "HongMix"가 켜진 것처럼 보입니다. 업데이트 후 한 번 이렇게 하세요:

1. HongMix를 종료합니다.
2. 터미널에서: `tccutil reset ScreenCapture com.hongseunghoon.HongMix` (HongMix 항목만 지웁니다)
3. HongMix를 열고 **Desktop Capture**를 추가 → **시스템 설정 열기** → HongMix를 켭니다.
4. HongMix를 종료했다가 다시 실행합니다.

## 소스로 빌드하기

### 준비물

| | 버전 / 받는 곳 |
|---|---|
| 맥 | Apple Silicon, macOS 14 이상(앱 대상 macOS 14.0, arm64 전용) |
| 도구 | Swift 6 컴파일러가 든 Apple Command Line Tools(Swift 5 언어 모드로 빌드, Swift 6.4에서 확인). Xcode 전체는 없어도 됩니다. |
| Homebrew | `pkgconf srt dav1d opus libvpx openssl@3`(`build-ffmpeg-lgpl.sh`가 설치), `cmake`(CEF), `dylibbundler`·`xcodegen`(`make-dmg.sh`가 설치) |
| FFmpeg | 소스에서 LGPL로 빌드: `scripts/build-ffmpeg-lgpl.sh` → `build/ffmpeg-lgpl`(기본 FFmpeg 8.0, `FFMPEG_VERSION`으로 변경) |
| CEF | `scripts/fetch-cef.sh` → `ThirdParty/cef`(macOS arm64 stable minimal). 없으면 웹 브라우저 입력이 빠집니다. |
| NDI SDK for Apple | `/Library/NDI SDK for Apple`에 6.4.0 이상. `make-dmg.sh`가 런타임을 넣고, 더 오래된 버전이면 멈춥니다. |
| DeckLink SDK | Desktop Video SDK(16.0 확인)의 `Mac/include`를 `ThirdParty/DeckLinkSDK/include`에 복사 |
| OMT | 선택, `scripts/fetch-omt.sh`. 공개 배포판에는 넣지 않습니다. |

새로 받은 저장소는 CEF, DeckLink SDK, `build/ffmpeg-lgpl` 없이도 빌드는 되지만, 그 앱에는 웹 브라우저 입력이나 DeckLink가 조용히 빠져 있습니다. 배포 전에 빌드 로그를 확인하세요.

```bash
xcode-select --install                 # Command Line Tools (Xcode 없어도 됨)
./scripts/build-ffmpeg-lgpl.sh         # LGPL FFmpeg → build/ffmpeg-lgpl (한 번만)
./scripts/fetch-cef.sh                 # Chromium Embedded Framework → ThirdParty/cef (한 번만)
./scripts/build-cli.sh                 # → build/cli/HongMix.app
./scripts/make-dmg.sh                  # → build/dist/HongMix-<버전>.dmg / .pkg
brew install ffmpeg srt pkgconf        # scripts/test-all.sh에 필요
bash scripts/test-all.sh               # 앱 없이 도는 전체 시험(CI와 같음)
HONGMIX_SIGN_ID="Apple Development: …" ./scripts/build-cli.sh  # 선택: 고정 서명
./scripts/fetch-omt.sh                 # 선택: 직접 빌드할 앱에 OMT 라이브러리 포함
```

`make-dmg.sh`는 기본으로 ad-hoc 서명합니다. 내 맥에서 빌드할 때마다 권한을 유지하려면 코드 서명 인증서를 만들어
키체인 접근에서 *코드 서명: 항상 신뢰*로 지정한 뒤 `SIGN_ID="<인증서 이름>"`으로 빌드하세요.
직접 만든 인증서로 공개 배포하지는 마세요. 그 인증서를 신뢰하지 않는 맥에서는 화면 녹음 권한이 적용되지 않습니다.

선택 SDK (저장소에 포함하지 않음):
- [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/): 설치할 때 라이선스에 직접 동의해야 합니다. `make-dmg.sh`는
  설치된 런타임을 넣고, 6.4보다 오래되면 멈춥니다.
- Blackmagic DeckLink SDK: `ThirdParty/DeckLinkSDK/README.md`를 따라 하세요.
- 웹 브라우저 입력용 CEF: `scripts/fetch-cef.sh`

공개 배포판에는 OMT 라이브러리를 넣지 않습니다. 사용자가 직접 설치합니다(“추가 설치” 참고).

## 원격 제어 보안

원격 제어는 **기본으로 꺼집니다.** Companion·Stream Deck·웹 리모트를 쓸 때 **설정 › 웹 서버**에서 켜세요. 켠 뒤 보안 설정에서 HTTP 8088 / TCP 8099의 범위를 정할 수 있습니다.
- 허용 범위: 같은 네트워크 / 이 맥에서만
- 허용할 IP 목록
- 웹·HTTP 비밀번호
- **링크만**: 다른 기기는 키가 있는 Talent Cue·Video Cue·Audio Mixer 링크와 탈리만 열 수 있습니다. 다른 기기의 Companion·Stream Deck·웹 리모트는 **같은 네트워크의 장비**를 골라야 합니다.
- 웹 페이지마다 켜기/끄기가 있고, **새 링크**를 만들면 예전 링크는 더 이상 작동하지 않습니다.
- 선택: 비밀번호를 정하면 TCP 8099도 이 맥과 허용 IP에서만 받습니다. 기본은 꺼져 있어 다른 맥의 기존 Companion이 그대로 동작합니다.

다른 웹사이트가 브라우저를 통해 보내는 명령은 항상 차단됩니다.

## 의견 보내기

버그, 아이디어, "이건 불편해요", "덕분에 방송 살렸어요", 무엇이든 **[Issues](https://github.com/HongMix/HongMix/issues)**에 남겨 주세요. 메일 주소는 스팸 방지를 위해 공개하지 않습니다.

## 라이선스와 고지

- 서드파티 고지: [`docs/THIRD-PARTY-NOTICES.txt`](docs/THIRD-PARTY-NOTICES.txt)
- FFmpeg는 GPL 부품 없는 **LGPL v3**로 빌드해 동적 링크합니다.
- NDI®는 Vizrt NDI AB의 등록 상표입니다. HongMix는 NDI의 제품이 아닙니다.
- DeckLink는 Blackmagic Design Pty Ltd의 상표입니다.
- vMix는 StudioCoast Pty Ltd의 상표입니다. HongMix는 vMix를 존경하는 마음으로 만든 독립 프로젝트로, StudioCoast와 관계가 없으며 승인이나 후원을 받지 않았습니다. vMix의 코드나 자산은 사용하지 않았습니다.
