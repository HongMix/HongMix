<sub>HongMix 3.0.0 설명서 · [목차](README.md)</sub>

# 16. 문제 해결과 알려진 제한

## 자주 묻는 질문

**앱이 열리지 않습니다 ("확인되지 않은 개발자").**
응용 프로그램 폴더에서 HongMix를 우클릭 → **열기** → **열기** ([1장](01-installation.md#처음-실행)).

**카메라·마이크가 안 보입니다.**
**시스템 설정 › 개인정보 보호 및 보안 › 카메라 / 마이크**에서 HongMix를 허용한 뒤, **Add Input › Camera**에서 새로고침을 누르세요. 캡처 장치는 USB 3 포트에 직접 꽂으세요.

**화면 캡처가 검거나 느립니다.**
**화면 및 시스템 오디오 녹음**을 허용하고, macOS가 요청하면 HongMix를 다시 켜세요.

**NDI 소스가 안 보입니다.**
**로컬 네트워크**를 허용하세요. 다른 서브넷이면 **설정 › 네트워크 › NDI 추가 검색 IP**에 장비 IP를 넣습니다.

**SRT 화면이 깨지거나 끊깁니다.**
1. **⋯ 도구 › 상황판 / 블랙박스…** 또는 SRT 설정(타일 더블클릭)에서 RTT와 손실을 봅니다.
2. Latency를 RTT의 4배 이상, 양쪽 같게. **권장값 넣기**.
3. 다시 끊기면 `~/Movies/HongMix/Incidents/incidents.txt`와 `srt.txt`의 판정을 확인합니다.

**웹 리모트·Companion·휴대폰 링크가 연결되지 않습니다.**
1. **설정 › 웹 서버**에서 **원격 제어 켜기**가 켜져 있나요? **전체 점검**을 눌러 어느 페이지가 막혔는지 봅니다.
2. **허용**이 **같은 네트워크의 장비**인가요? **이 맥에서만**이면 다른 기기에서 안 열립니다. **링크만**이면 웹 리모트·API가 다른 기기에서 막힙니다.
3. 주소는 **복사** 버튼으로 받은 그대로 씁니다. `https`가 아니라 `http`입니다.
4. 휴대폰이 맥과 **같은 Wi-Fi**인가요? 모바일 데이터, 게스트 Wi-Fi, VPN은 안 됩니다.
5. **허용할 IP만**에 주소를 적었다면 휴대폰 IP도 들어 있어야 합니다.
6. 페이지별 스위치가 꺼져 있지 않나요? 링크를 **새 링크**로 바꾼 뒤 예전 링크를 쓰고 있지 않나요?
7. **로컬 네트워크** 권한, macOS 방화벽의 들어오는 연결을 확인합니다.

**Render가 높거나 Drop이 늘어납니다.**
- **입력 썸네일 부드럽게**를 6 fps로 낮춥니다.
- 59.94p에서 AI 배경 제거는 **Fast**, 필요 없는 AI 화질 올리기는 끕니다.
- CPU로 디코딩되는 파일은 **최적화 미디어 만들기 (ProRes)**.
- 전원에 연결하고 시작 전 점검에서 발열을 봅니다.
- **통계 및 모니터링** 창에서 입력별 fps·늦은 프레임을 봅니다.
- 화면 지연 배너가 자주 뜨면 **맥 정리 › 정리하기** ([11장](11-on-air-safety.md#맥-정리와-시스템-건강-배너)).

**녹화 파일의 소리가 어긋납니다.**
2.8.9 이상인지 확인하세요. Test Signal로 녹화해 번쩍임과 삑을 비교합니다 ([9장 실측표](09-outputs.md#av-싱크-실측)). 녹화는 맞는데 TV에서 어긋나면 TV·프로젝터 쪽 지연입니다.

**DeckLink로 인터레이스가 안 나갑니다.**
**설정 › 비디오 › 주사 방식**이 **인터레이스 (i)**이고, 카드가 그 모드를 지원하는지 확인하세요. 출력별 포맷을 직접 지정했다면 거기의 p/i가 우선합니다. 녹화·스트림은 원래 프로그레시브로 나갑니다.

**출력 프레임레이트를 바꿀 수 없습니다.**
출력 레이트는 프로그램 이하만 고를 수 있습니다. 예전에 높은 레이트로 저장된 출력은 프로그램 레이트로 맞춰 켜집니다.

**HongMix가 예기치 않게 꺼졌습니다.**
다음 실행 때 충돌 보고서를 안내합니다. 다음부터 자동으로 다시 켜지게 하려면 **설정 › 일반 › 충돌 안전망 › Backstage**를 켜세요.

**입력을 실수로 닫았습니다.**
위쪽 **Undo**로 되살립니다.

**59.94 프로그램에서 60.00fps 파일을 써도 되나요?**
네. **설정 › 일반 › 재생 설정 › 파일 프레임레이트 맞춤 (60 ↔ 59.94)**을 켜세요.

**API 포맷 문자열이 2.8.9에서 바뀌어 Companion 버튼이 안 맞습니다.**
2.9.0에서 예전 표기(`1080p 50`)로 되돌렸습니다. 새 표기는 `formatLabel`에 있습니다.

## 알려진 제한

정직하게 적습니다. 방송 전에 꼭 확인하세요.

| 항목 | 내용 |
|---|---|
| 파일 싱크 재정렬 | 미디어 파일의 소리를 화면 프레임에 다시 맞출 때 아주 짧은 틱이 들릴 수 있습니다. 다음 버전에서 고칠 예정입니다. |
| 실제 장비 미검증 | **DeckLink 실출력과 인터레이스 실화면**, **HyperDeck·Videohub·X-Touch**(시뮬레이터로만 시험), **OMT 송신기**, **HongMix Companion 모듈 패키징**은 실제 장비·환경에서 확인하지 못했습니다. 제보를 기다립니다. |
| 장시간 | 8시간 이상 장시간 소크 시험은 아직입니다. 긴 방송은 사전에 같은 맥으로 길게 돌려 보세요. |
| 인터레이스 | DeckLink·NDI 출력에만 적용됩니다. 녹화·스트림·MultiView는 프로그레시브입니다. NTSC 480i는 NDI만. |
| 출력 레이트 | 출력별 프레임레이트는 프로그램보다 높일 수 없습니다. 정수 비율이 아니면 저더가 생깁니다. |
| 자동 복구 | Backstage·이어가기·먹통 감지는 모두 기본 꺼짐. 녹화는 새 파일로 이어지고, 리플레이 녹화는 다시 켜지지 않습니다. |
| 세로 캔버스 | 실험적입니다. 입력 위치 편집 상자가 실제와 어긋날 수 있습니다. (세로 **출력**은 정식 기능) |
| Remote Guests | 외부 VDO.Ninja 서비스와 인터넷이 필요합니다. |
| AI 기능 | AI 화질 올리기는 macOS 26 이상. AI 배경 제거·슬로모션은 GPU를 많이 씁니다. |
| Audio Unit | 실험적. VST/VST3 미지원. 원음 전환 시 플러그인 지연은 보상하지 않습니다. |
| 공증 | Apple 공증 전이라 처음 실행 때 우클릭 → 열기가 필요합니다. |
| 예전 버전 호환 | 2.8.x 새 설정(인터레이스, 출력별 포맷, 테스트 신호, 스코프 칸 등)은 이전 버전에서 무시되거나 기본 화면으로 열립니다. 운영 맥은 같은 버전으로 맞추세요. |

# 부록 A. 현장 체크리스트

인쇄해서 쓰세요.

## 방송 전 (전날 ~ 30분 전)

- [ ] HongMix 버전이 모든 운영 맥에서 같다
- [ ] 전원 어댑터 연결, 덮개 열림, 발열 정상 (시작 전 점검)
- [ ] **디스크 여유** 확인 — 녹화 시간의 2배 이상, 외장 SSD는 APFS/exFAT
- [ ] 녹화 설정: 폴더, 코덱, **백업 녹화** 또는 **이어서 녹화**, **디스크 속도 테스트**
- [ ] 방해 금지 켜짐, 자동 업데이트 끔 (방송용 맥 세팅)
- [ ] **설정 › 일반 › 충돌 안전망 › Backstage** 켬 (무인이면 이어가기도)
- [ ] 라이브 입력마다 **백업 입력** 지정
- [ ] SRT Latency ≥ RTT×4, 양쪽 같게
- [ ] **Test Signal**로 녹화·송출·현장 모니터 립싱크와 L/R 확인
- [ ] 출력 포맷: 프로그램 포맷, 주사 방식(p/i), 출력별 포맷이 받는 장비와 맞음
- [ ] **설정 › 웹 서버 › 전체 점검** 모두 초록 → 사회자·카메라맨·음향에게 링크 복사해 전달
- [ ] Companion·Stream Deck·MIDI·X-Touch 버튼 전부 한 번씩 눌러 보기
- [ ] **송출 전 점검** 모두 초록 (노랑은 이유 확인)
- [ ] Test Signal이 Program에 남아 있지 않다 (⚠ TEST SIGNAL 표시 없음)

## 방송 중

- [ ] 위쪽 **Render / Drop** 수시로 확인
- [ ] STREAM이 빨간색(연결됨) — 주황 깜빡임이면 송출 모니터 확인
- [ ] REC 표시와 예상 녹화 가능 시간
- [ ] 주황 띠(키보드가 다른 앱)가 뜨면 바로 눌러 복귀
- [ ] 사고가 나면 당황하지 말고: 백업 입력·FTB·DUMP(딜레이 사용 시)

## 방송 후

- [ ] STREAM → REC 순서로 정지 (확인 창에서 정지)
- [ ] 녹화 파일 재생해 처음·중간·끝 확인, 백업 디스크로 복사
- [ ] 사고가 있었다면 `~/Movies/HongMix/Incidents`의 보고서 보관 (**상황판 › 보고서 저장…**)
- [ ] 링크를 외부에 공유했다면 **새 링크**로 키 교체
- [ ] **설정 › 저장 공간**에서 리플레이 버퍼·오래된 녹화 정리
- [ ] 방해 금지 끄기 확인

# 부록 B. vMix 기능 대응표

vMix에 익숙한 분을 위한 대응표입니다. "가까움"은 같은 목적이지만 방식이 다른 경우입니다.

| vMix | HongMix | 비고 |
|---|---|---|
| Preview / Output, Cut, Fade, Quick Play, T-Bar | 같음 | 단축키도 vMix 기본 세트 |
| Overlay 1–4 | **오버레이 1~8** | 채널 8개 |
| Stinger | Stinger | 미디어 입력 + 컷 지점 |
| Inputs (Camera, Video, List, Image, Photos, PowerPoint, Colour, NDI, SRT, Web Browser, Audio, Desktop Capture) | 같음 | PowerPoint·Keynote는 Office 없이 |
| Virtual Set | Virtual Set | |
| Multi View (입력의 레이어) | **레이어** 탭, **MultiLayouts** | MultiLayouts는 장면·애니메이션 |
| Multiview 출력 | **MultiView** 여러 개 | 스코프·오디오 미터 칸 |
| Title Designer / GT Titles | **Title** + 타이틀 편집기 | 갤러리·내 템플릿 |
| Data Sources | **Data Sources** | Excel·CSV·JSON·XML·Google 시트, 모든 행 티커 |
| Audio Mixer, Buses A–G | 같음 + 버스별 자체 레벨 | 상세 EQ, 노이즈 감소 |
| Audio plugins (VST) | **Audio Unit** (실험적) | VST 미지원 |
| Recording, MultiCorder | **REC**, **MultiCorder** | 백업 디스크·이어서 녹화 |
| Streaming (여러 대상) | **STREAM** 여러 개 + 이중 경로 | 세로 9:16 동시 송출, 플랫폼 권장값 |
| External Output, Fullscreen | **EXTERNAL**(NDI·DeckLink), **DISPLAY** | 출력별 포맷, 인터레이스 |
| Fill & Key | Fill & Key | DeckLink 외부 키 |
| Instant Replay | **Replay** (4캠) | AI 슬로모션, 9:16 내보내기 |
| vMix Call | **Remote Guests** (VDO.Ninja) | 가까움 — 외부 서비스, 인터넷 필요 |
| Web Controller | **웹 리모트** | 데스크톱·아이패드·휴대폰 배치 |
| Tally (웹) | **/tally** | |
| Web API, TCP API | 같음 (8088 / 8099) | Companion vMix 모듈 그대로 |
| Shortcuts | **설정 › 단축키** | |
| Triggers | 입력 설정 › **트리거** | |
| Scripting (VB.NET) | **Scripts** | 가까움 — API 한 줄씩 + Sleep |
| PTZ | **PTZ** | VISCA·NDI, 사람 추적 |
| Video Delay / Stream Delay | **방송 딜레이** + DUMP | 최대 6시간 |
| Colour correction, LUT | 색 보정, LUT | |
| Chroma key | 크로마키 + **AI 배경 제거** | |
| Countdown, Clock | 카운트다운 타이틀, **Clock**, Test Signal 카운트다운 | |
| Lists / Playlist | **List**, **Video Cue** | Video Cue는 GO/STOP/PANIC 큐 운영 |
| (없음) | Talent Cue, Teleprompter, Remote Studio, Rundown, 스케줄러 | HongMix 추가 도구 |
| (없음) | 블랙박스 사고 기록, 자동 복구, 먹통 감지, 시작 전·송출 전 점검 | 방송 안전 |
| (없음) | HyperDeck·Videohub 여러 대, X-Touch | Blackmagic·Mackie 제어 |

# 부록 C. 요구 사항과 저작권 고지

## 요구 사항

- Apple Silicon 맥(M1 이후). 인텔 맥은 지원하지 않습니다.
- macOS 14 Sonoma 이상. 실시간 자막은 macOS 26 이상에서 새 엔진, AI 화질 올리기는 macOS 26 이상.
- NDI: 따로 설치할 것 없음(NDI 6 런타임 내장).
- 선택 장비: Blackmagic DeckLink / UltraStudio(Desktop Video 드라이버), NDI 장비, Blackmagic HyperDeck·Videohub, Behringer X-Touch(Mackie Control), PTZ 카메라(VISCA over IP 또는 NDI PTZ), MIDI 컨트롤러, Stream Deck(Companion).

## 만든 사람과 라이선스

- 만든 사람: 홍승훈 (Hong Seunghoon), 대한민국
- 오픈소스 구성 요소(FFmpeg, libsrt, NDI 런타임, Chromium 등)와 라이선스: **설정 › 정보 › 고지 보기**, [docs/THIRD-PARTY-NOTICES.txt](../../THIRD-PARTY-NOTICES.txt)
- 의견·버그 제보: [github.com/HongMix/HongMix/issues](https://github.com/HongMix/HongMix/issues)

vMix는 StudioCoast Pty Ltd의 상표입니다. HongMix는 독립 프로젝트이며 StudioCoast와 제휴하거나 보증받지 않았습니다. NDI®는 Vizrt NDI AB의 등록 상표이고, DeckLink·HyperDeck·Videohub는 Blackmagic Design Pty Ltd의, X-Touch는 Behringer의 상표입니다.

---

[← 15. 설정 탭별 안내](15-settings.md) · [목차](README.md) · [17. 단축키 →](17-keyboard-shortcuts.md)
