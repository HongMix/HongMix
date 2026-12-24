# HongMix 변경 내역

최신 버전이 위에 있습니다. 설치 파일은 [Releases](https://github.com/HongMix/HongMix/releases)에서 받으세요. [README](README.ko.md)로 돌아가기 · [English](CHANGELOG.md)

## 3.0.4 — 버튼으로 업데이트

_2026-12-25_

**업데이트 전에**
- 3.0.4는 한 번 직접 설치하세요. 그다음 버전부터 HongMix 안에서 업데이트할 수 있습니다.
- 업데이트 뒤 macOS가 화면 녹화, 카메라, 마이크 권한을 다시 물을 수 있습니다.

**새 기능**
- **지금 업데이트**: 시작 전 점검 맨 위에서 누릅니다. 쓰는 동안 새 버전을 받아 검사하고, **설치하고 다시 켜기**를 누르면 하던 프로젝트가 새 버전에서 열립니다.
  - 녹화, 송출, 리플레이 녹화 중에는 받지도 설치하지도 않습니다.
  - 새 버전이 켜지지 않으면 이전 버전과 설정이 저절로 돌아옵니다.
  - **되돌리기**로 이전 버전으로 돌아갈 수 있습니다 (설정 › 정보에도 있음).
  - HongMix 제작자가 서명한 파일만 설치합니다.

**고침**
- 켠 직후 시작 전 점검이 예전 결과로 "최신입니다"라고 나올 수 있던 문제. 이제 창을 열 때 바로 확인하고, 알림은 맨 위에 나옵니다.

## 3.0.3 — 새 리플레이 창, 카메라별 소리

_2026-12-25_

**새 기능**
- **리플레이 창**: 카메라 그림이 커지고, 클립마다 첫 장면, IN, OUT, 길이가 보입니다. 재생과 마크 버튼이 한 줄에 모였습니다.
- **카메라별 소리**: CAM마다 함께 녹화할 소리를 고릅니다. 자기 소리(기본), 다른 입력, Master, 버스 A–G, 소리 없음.
- **저장한 클립 고치기**: 이름과 IN · OUT을 나중에 바꿉니다.
- **아래 바에 도구 고정**: 기능 켜기(⌘N)에서 도구 옆 **고정**을 누릅니다.
- API와 Companion 모듈 0.7.1: `ReplayTrimIn`, `ReplayTrimOut`, `ReplaySetEventName`, `ReplayCameraSound`. 모듈 0.7.0도 그대로 동작합니다.

**고침**
- HongMix를 켠 뒤에 추가한 웹 브라우저 입력이 Chromium 대신 WebKit으로 열려, 소리가 믹서에 나오지 않고 macOS 화면 녹화 표시가 뜨던 문제.
- 외부 제어와 웹 페이지의 보안을 강화했습니다. 3.0.3으로 업데이트하세요.
- 비밀번호를 정하면 새 설정에서는 TCP 8099도 이 맥과 허용한 IP에서만 받습니다. 쓰던 설정은 그대로 둡니다.

## 3.0.2 — 딜레이, 숨김 자막, 인코딩 테스트

_2026-12-24_

**업데이트 전에**
- 녹화 파일이 최대 약 1.4배 커질 수 있습니다. 이제 정한 비트레이트를 제대로 채웁니다.
- 리플레이가 디스크에 5 GB 대신 30 GB를 남겨 둡니다. 쓰던 프로젝트에도 적용됩니다.
- 프로그램 포맷을 바꾸면 다음 리플레이 녹화 때 예전 영상과 이벤트가 묻지 않고 지워집니다.
- 이 맥에서 Companion을 함께 쓰면 HongMix 모듈 0.7.0이 필요합니다.
- 브라우저 주소창이나 즐겨찾기로 보내는 명령은 기본으로 막혀 있습니다.
- 딜레이를 쓰는 프로젝트를 3.0.1에서 열지 마세요. 실시간 화면이 그대로 나갑니다.

**새 기능**
- **리플레이의 딜레이**: 리플레이 채널 A와 B를 각각 몇 초, 몇 분, 몇 시간 늦게, 같은 Replay A / B 입력으로 내보냅니다.
  - 멈춤, −10초 / +10초, LIVE(방송에 나가는 중이면 먼저 물음), 잠금.
  - 두 채널을 함께 보는 모니터 탭과 **두 채널에 같은 딜레이 적용**.
  - 아직 안 나간 영상은 자동으로 지우지 않습니다.
  - 딜레이 채널을 Master 소리로 내보내는 출력에는 그 딜레이 화면의 소리가 나갑니다.
  - 출력에 정해 둔 딜레이 입력은 닫히지 않습니다.
  - API·Companion 액션과 상태.
  - PokerGO의 Doug에게 감사드립니다. 저의 정말 친한 동료이고, 화면을 정한 시간만큼 늦게 내보내는 딜레이는 Doug에게서 실제로 얻은 아이디어로 만들었습니다.
- 리플레이 화면 아래 **채널별 CAM 1–4 버튼**. 리플레이 모드에서도 됩니다.
- H.264 스트림·녹화에 **숨김 자막(CEA-608)**. 출력마다 켜고, 기본은 꺼짐 (#143, basvcds).
- **인코딩 테스트**: 이 맥이 영상을 얼마나 압축할 수 있는지 약 40초 동안 잽니다. 3.0.2를 처음 열면 한 번 저절로 잽니다.
- **넘기 전에 묻기**: 누른 녹화, 스트림, MultiCorder, 리플레이가 100%를 넘기게 되면 먼저 묻습니다. 단축키, API, Companion은 바로 시작합니다.
- 위쪽 막대의 **프레임 빠짐**과 **REC 멈춤** 알림. 알 수 있으면 이유도 나오고, **다른 폴더에 녹화**로 이어 갑니다.
- **PTZ Control 창의 가상 PTZ**: 조이스틱, 줌 페이더, 속도·부드럽게(입력마다 저장), 프리셋 1–8, W A S D · Q E 키 (#150, angeloruggieri).
- **매크로 패널**: 직접 만드는 버튼판(윈도우 › Macro Panel). 버튼마다 누를 때·길게 누를 때·손 뗄 때 각각 여러 동작, 탤리 불빛, 실시간 값, 페이지 50개까지. 준비된 REC·STREAM 버튼은 0.5초 길게 눌러야만 멈추고, 다른 기기에서 누르기는 허용해야 켜집니다 (#158, otiumvisuals).
- Web Browser 입력의 **뒤로·앞으로·새로 고침** 버튼이 Preview와 Program 제목 줄에 있습니다. 내보내는 화면에는 나오지 않습니다.
- **아래 막대의 도구 버튼** (옵션, 기본 꺼짐): **⋯ 도구 › 사용한 도구를 아래 바에 표시** (#147, otiumvisuals).
- **X-Touch 네트워크 연결**: 설정 › MIDI › 네트워크로 연결하는 방법 (#148, otiumvisuals).
- **원격 게스트**: 리턴 피드: 하드웨어 H.264 (실험), 기본 꺼짐. 계속 멈추면 그 통화는 저절로 기본 방식으로 돌아갑니다 (#144, otiumvisuals).
- **첫 실행**: 시작 창이 기능 켜기…를 가리킵니다. 옵션(기본 꺼짐): 설정 › 일반 › [새로 만들기] 후 기능 켜기 창 열기 (#142, otiumvisuals).
- 캡처 카드와 카메라의 **입력 프레임 싱크** (옵션): 설정 › 엔진. 최대 1프레임 늦어집니다.

**바뀐 것**
- **녹화 화질**: 20 Mb/s로 정한 1080p 녹화가 전에는 14.2 Mb/s, 지금은 20.2 Mb/s입니다. H.264·HEVC 녹화와 MultiCorder가 해당하고, 송출과 리플레이는 그대로입니다.
- **새 기본값**: 새로 추가하는 녹화는 H.264 + MP4, 새 프로젝트의 MultiCorder는 HEVC + MP4. 쓰던 프로젝트는 그대로입니다.
- **리플레이 디스크 공간**: 리플레이 설정 › 저장 위치 › 디스크에 남겨 둘 공간에서 5~100 GB. 시작할 때 공간이 모자라면 이번에는 5 GB만 남기고 알려 줍니다.
- **리플레이는 최대 1080p로 녹화**: 4K 프로그램은 줄여서 녹화하고 Program으로 나갈 때 다시 키웁니다.
- **종료하기 전에 더 자주 묻기**: 모니터·LED 월 출력, Remote Studio, 리플레이 녹화만 있을 때도 묻습니다. Return과 Space는 취소입니다.
- **MultiLayout "방송에 나갈 때 애니메이션"**이 가상 복사본이나 그 카메라가 든 세트에서도 됩니다 (#145, otiumvisuals).
- **시계**: 돌아가는 시계 안쪽의 타이머를 더 단순하게 바꿨습니다. 저희 프로젝트에서 잰 CPU 사용량은 같습니다 (#146, otiumvisuals).
- **HongMix Companion 모듈 0.7.0**: 딜레이, 알림, 자막, 가상 PTZ 조작. Companion 5.1 이상이 필요합니다.

**고친 것: 방송 중**
- 창 캡처의 창이 없으면 맥 화면 전체가 대신 나가던 문제. 화면 입력에 고른 모니터가 없을 때도 이제 다른 화면을 내보내지 않습니다. 입력 편집에서 모니터를 다시 고르세요.
- 목록에서 다음 파일로 넘어가기 직전에 항목을 지우거나, JSON 데이터에 잘린 이모지가 있거나, 디스크가 꽉 찬 채 기록·자막 파일을 쓸 때 앱이 꺼질 수 있던 문제.
- 끝나기 5초 안에 다음·이전을 누르거나 아주 짧은 파일이 있으면 목록(List)이 다음 파일로 넘어가지 않던 문제.
- RTMP 연결이 죽어도 송출 중으로 보이고 몇 분 동안 다시 연결하지 않던 문제.
- 다른 프로젝트를 열면 모니터·LED 월 출력이 옛 장면에 멈추던 문제.
- 전환 중에 들어오는 카메라의 탤리가 초록이던 문제. 이제 전환이 시작될 때 빨강이 됩니다.
- "Preview에 올리면 프리셋으로 이동"이 오버레이에 나가거나 전환으로 들어오는 PTZ 카메라까지 움직이던 문제.
- 스팅어로 빠져나온 클립이 화면 밖에서 계속 재생되던 문제.
- 웹 리모트의 T바를 끝까지 민 뒤 손가락이 조금 돌아오면 이전 화면이 다시 나가던 문제.
- 영상 클립을 한꺼번에 많이 재생하면 멈춘 채 돌아오지 않을 수 있던 문제 (#152, otiumvisuals 제보).
- 소리가 있는 실시간 입력(SRT, NDI, RTMP)이 장면을 반복하고 건너뛰던 문제.
- SRT를 연결한 직후 몇 초 동안 장면을 건너뛰고 소리가 늦던 문제.
- 소리만 있는 클립(WAV, MP3, M4A)이 12 ms씩 자꾸 건너뛰던 문제.
- 일부 캡처 카드가 자동 설정에서 59.94 프로젝트인데 60이 아닌 20프레임으로 열리던 문제.
- WebKit으로 도는 브라우저 입력이 HongMix를 숨기면 초당 약 1프레임으로 떨어지던 문제.

**고친 것: 녹화와 송출**
- Program과 다른 크기로 송출하거나 녹화할 때 Program 프레임이 빠질 수 있던 문제.
- 녹화와 송출을 여러 개 함께 켜면 프레임이 빠지던 문제. 리플레이를 먼저 켰을 때 더 심했습니다.
- 아이패드를 맥의 화면(Sidecar)으로 쓸 때 녹화와 리플레이의 프레임이 빠지던 문제를 크게 줄였습니다. 완전히 없어지지는 않았으니, 녹화나 송출 중에는 유선 모니터를 쓰세요.
- 맥의 한계를 넘으면 방송 녹화를 가장 먼저 지킵니다. 다음은 송출과 딜레이, 리플레이, 나머지 녹화 순서입니다.
- 4K59.94 H.264 녹화가 하나만 켜도 프레임이 빠지던 문제.
- 디스크가 잠깐 막혀도 1080p 녹화는 최대 5초까지 기다립니다.
- 애플 프로그램에서 ProRes 녹화의 소리가 거의 안 나오고, H.264 MOV의 소리가 약 44 ms 빠르던 문제.
- MultiCorder는 마지막 장면을 다 넘겨준 뒤에만 파일을 닫습니다 (#151, #156, otiumvisuals).
- MultiCorder: 소리가 나중에 시작된 입력은 파일에서 소리가 화면보다 앞서던 문제.

**고친 것: 리플레이**
- 클립의 마지막 1–3장이 나오지 않던 문제.
- 딜레이가 시작될 때 화면이 한 번 튀거나, 딜레이 시간을 바꾼 뒤 소리가 1프레임 늦게 남던 문제.
- 장면을 반복하고 다음 장면을 건너뛰던 문제와, 소리가 약 130 ms 늦던 문제.
- 저장 한도에 닿으면 화면이 잠깐 멈추던 문제.
- 리플레이 녹화를 껐다 켜면 A와 B가 1번 카메라로 돌아가던 문제.
- 리플레이를 멈춘 뒤에도 소리가 계속 반복되던 문제.
- 어떤 카메라의 저장을 멈추면 이제 화면에서 알려 줍니다.
- 클립 TAKE 도중 카메라를 바꾸면, 나중에 클립이 끝날 때 예전 카메라로 돌아가던 문제.
- 녹화 중에 저장 위치를 바꾸면 남은 공간을 새 디스크로 계산하던 문제.

**고친 것: 그 밖에**
- 비트레이트가 높은 SRT에서 소리가 안 나올 수 있던 문제.
- 소리 없는 SRT에서 화면이 반복되거나 건너뛰던 문제.
- 소리 없는 NDI가 조금씩 떨릴 수 있던 문제.
- 화면 배율을 줄였을 때(예: 80%) 입력 타일 안의 클릭이 안 되던 문제 (#149, otiumvisuals).
- 출력 창에서 모니터 이름이 잘리던 문제.
- Companion: ON TAKE / APPLY 버튼에 불이 들어오지 않고 CAPTIONS CLEAR 버튼이 눌리지 않던 문제 (모듈 0.7.0).
- Companion: 준비된 Video Cue 버튼과 PTZ Track 버튼이 Companion 5에서 동작하지 않던 문제. 이미 놓아 둔 버튼은 모듈을 바꾸면 고쳐집니다 (모듈 0.7.0).
- Video Cue: 재생할 수 없는 큐에 GO를 눌러도 API와 Companion에 성공으로 답하던 문제. 이제 이유를 알려 주고, PANIC도 유지됩니다.
- 좁은 Preview의 제목줄 글자가 잘리던 문제. 자리가 없으면 아이콘만 보입니다.
- 컷이나 전환 키를 누르고 있어도 한 번만 실행합니다. 오버레이, FTB, 재생·일시정지, 녹화·송출 시작/정지, 전체 화면 키도 같습니다.
- 소리 있는 클립이 Program에 들어갈 때 트리거가 두 번 실행되던 문제.
- 녹화 중인 HyperDeck이 Program에서 내려가면 녹화가 멈추던 문제.
- NDI 입력이 잠깐 오류가 난 뒤에도 신호 끊김으로 남던 문제.
- 소리 없는 큰 목록 파일을 미리 읽을 때 메모리를 너무 많이 쓰던 문제.
- 다른 이름으로 저장한 프로젝트가 다음에 옛 이름으로 저장을 권하던 문제.
- 다른 프로젝트를 연 뒤 Undo가 옛 프로젝트의 입력을 되살리던 문제.
- 자동 저장이 실패하면 다시 시도합니다.
- HongMix를 하나 더 열면 먼저 켠 쪽의 Backstage가 꺼지던 문제.
- 나가는 중인 출력은 출력 목록에서 지울 수 없습니다. 먼저 멈추세요.
- 원고로 한꺼번에 만들기: 디자인 목록이 창의 제목과 버튼을 가리던 문제.
- PTZ Control 창에 가상 PTZ 프리셋 9 이상도 보입니다.
- 전반적인 유지 보수와 안전성 보강. 제보 #153, #154: otiumvisuals.

**API와 개발**
- 새 함수: `ReplayDelayMode`, `ReplayDelaySet`, `ReplayDelayBoth`, `ReplayDelayLive`, `ReplayDelayHold`, `ReplayDelayNudge`, `ReplayDelayLock`, `VirtualPTZJoystickSpeed`, `VirtualPTZSmooth`.
- 새 상태: `/api/state`의 `replayDelay`, XML의 `<hmReplayDelay>`, `<encoderLoss>`, `<hmRecordingStop>`.
- 이 맥의 스크립트가 HTTP로 보내는 명령에는 `X-HongMix-Local: 1` 헤더를 넣으세요. 없으면 다른 기기와 같은 규칙을 따릅니다. TCP는 그대로입니다.
- 다른 기기에서 스트림 주소를 다른 서버로 바꾸면 저장된 스트림 키가 지워집니다. `StreamingSetURL`을 먼저, `StreamingSetKey`를 나중에 보내세요.
- API로 추가한 네트워크 입력의 이름은 주소 전체가 아니라 짧은 주소입니다.
- `tests/titlemedia`가 다시 컴파일됩니다 (#157, otiumvisuals).

## 3.0.1 — 체험 프로젝트, 경로 찾기, 안정성

_2026-12-17 출시_

**새 기능**
- **H 타이틀**: PSD · AI · Lottie · AE 파일을 끌어 놓으면 방송용 타이틀이 되고, 가져오기 보고서가 나옵니다. 자막 교정, **가상 PTZ 조이스틱**, 시작 창의 **최근 프로젝트**와 **이전 세션 되살리기**(자동 백업 3개), 위쪽 막대 **업데이트 표시**(옵션)도 있습니다.
- **기능 켜기 (⌘N)**: 쓸 기능만 켜고 바로 엽니다 (41개, 검색, 방송 중 표시). 방송 중엔 잠깁니다.
- 위쪽 막대 왼쪽 **[새로 만들기] 버튼** (파일 › 새 프로젝트…도 같음). **새 프로젝트에는 단축키가 없습니다** (⌘N은 기능 켜기). 항상 먼저 묻고, Return = 취소라서 실수로 지워지지 않습니다.
- **비모달 확인**: 새로 만들기 질문과 "출력이 켜져 있습니다" 확인(프로젝트 열기, 세션 되살리기, 체험에서 돌아가기, 녹화·송출 멈추기, 방송 중 타이틀에 데이터 넣기)이 떠 있는 동안 아무것도 멈추지 않습니다. API, Companion, 탤리, 화면이 계속 돌아갑니다. Space와 Return은 둘 다 취소이고, 그 사이 다른 프로젝트를 열었다면 늦은 답은 아무 일도 하지 않습니다.
- **체험 프로젝트** (도움말 › 체험 프로젝트…): 인터뷰 · 공연 · 기본(오프라인) 중 하나를 고르면 카메라 없이 바로 화면이 찹니다. ON AIR·녹화 중에는 시작하지 않고, 출력은 모두 꺼진 채로 열립니다. **원래 프로젝트로 돌아가기**를 누르면 내 프로젝트가 그대로 돌아옵니다.
- **데이터 소스 › 경로 찾기**: JSON · XML · RSS · Atom은 트리에서, Excel은 시트 목록에서 표를 고르면 행 × 열과 미리보기가 나옵니다.
- **파일 선택과 끌어다 놓기**가 CSV · TSV · Excel · JSON · XML · RSS · Atom을 모두 받고, 형식을 알아서 맞춥니다.
- **Google Sheets**: 첫 탭이 아닌 시트에서 나던 HTTP 400을 고쳤습니다. 탭 메뉴가 생겼고, 읽지 못하면 이유를 알려 줍니다.
- 입력 **기본 이름이 언어를 따라갑니다** (직접 지은 이름은 그대로).

**바뀐 것**
- **HongMix 자체 용어로 통일**: 화면·설명서·Companion 모듈이 vMix 대신 HongMix API와 **HongMix Companion 모듈**(hongmix-switcher 0.6.1)로 안내합니다. 함수 이름, 포트 8088/8099, 기존 Companion·Stream Deck 버튼은 그대로 됩니다.
- **H 타이틀**: 타이틀 도구 이름이 **H 타이틀 데스크**, **H 타이틀 편집기**가 됩니다. API·Companion 액션 ID는 그대로입니다.
- 창 전용 단축키(Video Cue Space/Esc, MultiLayouts, H 타이틀 데스크 키)가 창 제목 대신 창 ID로 찾아, 언어가 바뀌어도 작동합니다.

**고친 것**
- 디스크가 응답하지 않으면 (잠든 NAS·USB 디스크, macOS 폴더 접근 질문) 앱 전체가 몇 분씩 멈출 수 있던 문제 (3.0.0 장시간 시험에서 발견: Video Cue 정지 이미지를 메인 스레드에서 읽음). 파일 확인·읽기를 옆에서 하고 짧게만 기다립니다. 파일 입력이 10초째 "여는 중"이면 알려 주고, 멈춤 감시가 그동안 출력이 계속 돌았는지 기록합니다.
- H 타이틀 데스크 창이 열린 채 다른 프로젝트를 열면 앱이 꺼지던 문제 (3.0.0).
- 느린 재생에서 1배속으로 돌아올 때 1–2초 멈추던 문제, 0.25배속을 "멈춘 클립"으로 잘못 기록하던 문제.
- 데이터를 읽는 도중 경로 · 첫 행 제목 · 행↔열을 바꾸면 무시되던 문제.
- 수천 겹 중첩 JSON · XML 파일로 앱이 꺼질 수 있던 문제.
- 체험 뒤 새 프로젝트를 열어도 리플레이가 체험 폴더에 저장되던 문제.
- 언어를 바꿔도 메뉴 막대와 열린 창 제목이 그대로이던 문제. EN 화면 H 타이틀 데스크 필터 번역 (On Air).
- 숫자 칸 ± 버튼에 VoiceOver 이름을 붙였습니다.

**개발**
- 회귀 스크립트: `scripts/regress/dummy.py` (형식·기능 더미 261항목), `t301.py`, `uiaudit.py` (반응 없는 버튼·메뉴 점검), `shoot301.py` (전체 크기 촬영). Browser 시험 페이지를 `scripts/regress/web`에 넣었습니다.
- 새 시험 함수 (이 Mac에서만): `SnapshotMultiView`, `MainWindowSize`, `DemoStart` / `DemoReturn`, `SetLanguage`, `DataSource*`, `TitleDump`, `TestDump`, `ProjectSaveTo` / `ProjectOpenFrom`, `CaptionCorrect`, `UIAudit`.

## 3.0.0 — ME 2, CCU, 가상 PTZ, 데이터 타이틀, GT 가져오기

_2026-12-15 출시 · 게시하지 않은 2.9.6 내용을 모두 포함_

**큰 새 기능**
- **ME 2와 Master Overlay** (기본 꺼짐): 두 번째 믹스/이펙트. 설정 › ME 2 세 단계, ME 2 창(⌥⌘2), ME 2 멀티뷰, 탤리(빨강·노랑·끔), MIDI / X-Touch. 보여 주는 곳이 있을 때만 렌더합니다. (PR #123)
- **가상 PTZ**: 카메라 한 대 화면에서 입력 여러 개를 잘라 냅니다 (도구 › Virtual PTZ). 상자 끌기, 줌 없이 사람 A–D 따라가기, 프리셋 1–8, 개요, ISO 녹화. 원본은 한 번만 디코딩.
- **데이터 타이틀**: 타이틀 필드를 데이터 소스에 연결, 줄 넘기기, 방송 중 고정, 마지막 값 유지, 오래됨 경고, Title Desk 데이터 줄.
- **vMix GT 타이틀 가져오기** (실험): `.gtzip`을 타이틀 템플릿으로, 가져오기 보고서.
- **CCU v7**: 한 카메라 RCP 패널, 카메라 월, HongMix 보정 탭, Blackmagic(REST / ATEM), VISCA(소니 FR7 / BRC 페인트), 파나소닉 AW·캐논 PTZ(실험). 스크롤 휠로는 값이 바뀌지 않음.
- **RTMPS** (#124): 서버 인증서 확인(출력마다 끌 수 있음), 주소 정리, 원인을 말하는 오류. `StreamingSetVerifyTLS`.
- **NDI / OMT / SRT 입력 립싱크** (켜짐): 화면이 120 ms 소리 버퍼를 기다립니다.
- **OMT** 입력에 라이브러리 설치 방법과 설명서 링크 (OMT는 여전히 포함하지 않음).
- **더 가볍게**: 렌더 루프와 모니터 갱신에서 프레임마다 배열을 만들지 않음. 15분 부하 3회 통과, UI 멈춤 362–436 ms (2.9.5: 439–705 ms).

**새 도구**
- **Title Desk** (⋯ 도구 또는 도구 › Title Desk): 모든 타이틀을 갤러리 썸네일로, 타이틀 입력마다 한 칸, PREVIEW (다음)와 PROGRAM이 있는 데스크. 고친 글자는 TAKE를 눌러야 나갑니다. 창이 앞에 있을 때 **F1 TAKE / F2 OUT / F3 NEXT** (옵션, 켬), 스페이스, Esc (두 번 = 컷, ⇧Esc 모두 내리기), 번호 + Return으로 페이지 이동, **⌘Return UPDATE**로 방송 중 글자만 바로 고치기. 데이터 행, 유지 시간, 다음 컷에 내리기, 내보내기/가져오기, `TitleDesk*` API. (PR #126, otiumvisuals)
- **Camera Control (CCU)** (⋯ 도구 또는 도구 › Camera Control): 탤리가 있는 카메라 벽과 조리개·게인·셔터·화이트밸런스 패널, HongMix 보정. PTZ는 카메라를 움직이고, Camera Control은 그림을 맞춥니다. 지금은 VISCA가 동작하고, 다른 카메라 종류는 저장해 두고 다음 버전에서 연결합니다. (PR #127, otiumvisuals)
- **Audio Player** (도구 › Audio Player): 재생목록, 셔플, 반복, 크로스페이드, 믹서 채널 하나. **새 Audio Player 채널은 −∞에서 시작합니다: 페이더를 올리세요.** 프로젝트를 열 때 저절로 재생하지 않습니다. (PR #133, otiumvisuals)
- **AR 따라가기**: 그래픽이 사람·말·차 옆에 붙어 따라갑니다 (타일 오른쪽 클릭 › AR: 그래픽이 따라가게…). 카메라가 Preview나 Program에 있을 때만 추적합니다. 실험적. (PR #125, otiumvisuals)
- **Companion 모듈 0.6.0**: HongMix가 피드백을 실시간으로 보내고, API 함수마다 액션이 있으며, 방송을 흔들 수 있는 함수는 "Dangerous on air"를 체크해야 실행됩니다. ME 2(버튼 32개), CCU, Virtual PTZ, Data 프리셋 페이지. 실험적.

**전환·리플레이·출력**
- 리플레이 → 프로그램: 들어갈 때와 돌아올 때 컷·믹스·와이프·Stinger 1–4 (기본 컷, 예전과 같음). 리플레이는 나갈 때 재생을 시작하고, 운영자의 CUT / AUTO를 취소하지 않습니다. (#132)
- NDI 출력마다 자기 이름. 이름이 겹치면 안내와 함께 시작하지 않고, 이름이 겹친 예전 프로젝트도 열립니다. (#128)
- 옵션: 외부 출력 목록에 출력마다 소스 표시 (설정 › 화면 모양, 꺼짐). (#129)
- 옵션: 새 텔레프롬프터 입력은 송출 안 함 (설정 › 일반 › 실수 방지, 꺼짐). (#134)
- NDI 입력: 타일 오른쪽 클릭 **NDI 다시 연결** (방송 중이면 먼저 물음)과 `NDIReconnect` API.

**오디오**
- 옵션: 오디오 키로 한 버스만, 또는 마스터만 음소거 (설정 › 일반 › 실수 방지, 꺼짐). 버스 보내기에 POST / PRE 표시. (PR #131)
- 페이더 dB 눈금을 클릭하면 페이더가 움직이지 않고 채널이 선택됩니다. (#130)
- 통계에서 오디오 언더런을 "링 부족"과 "소스 무음"으로 나눠 보여 줍니다. **오디오 끊김 메우기**는 켜짐, **NDI·SRT 적응형 오디오 버퍼**는 옵션 (꺼짐, 1프레임을 넘지 않음).

**메인 창과 부드러움**
- 아래쪽 바: 오디오 믹서 버튼과 ⋯ 도구 메뉴가 오른쪽 끝에 있습니다.
- 입력 타일을 훨씬 덜 다시 그립니다: 컷이나 입력 변경마다 그리지 않고, 마우스를 올리기 전까지 가벼운 타일, 통계 칩은 따로 갱신 (`statsChipsIsolated`, 켬), 미리 그린 키 모양.
- 시험용 터미널 옵션 (꺼짐): `tileMetalGrid`, `tileLayerThumbs`, `tileGridEager`.
- 디스플레이 주사율이 프로젝트 프레임과 맞지 않으면 설정 › 엔진에 안내가 보입니다.

**엔진 옵션 (꺼짐, 실험적)**
- NDI를 UYVY로 받기: NDI 입력마다 메모리와 복사량 절반.
- Chromium 별도 프로세스 (HongMix Web Host): Chromium이 NDI와 함께 쓸 때 앱 전체의 메모리 관리를 바꾸지 않습니다.

**도움말**
- 설명서(KO/EN): 3.0.0의 모든 기능에 사용법 절과 스크린샷을 넣었습니다. Camera Control과 Audio Player는 아직 보여 줄 것이 없을 때 짧은 안내가 나옵니다.

**수정**
- API `CloseWindow`에 "Video Call"을 주면 다시 Remote Guests 창이 닫힙니다.
- 한국어 표기를 모두 "탤리"로 통일.

## 2.9.5 — 안정성, Companion API, 오디오 자체 클럭

_출시 2026-12-13_

**새 기능**
- **오디오 자체 클럭** (설정 › 엔진, 기본 꺼짐, 실험적, 앱을 다시 시작하면 적용). 오디오 믹스를 영상 렌더와 따로 실시간 스레드에서 10ms마다 돌립니다. 영상 렌더가 잠깐 멈춰도 출력 소리가 끊기지 않습니다. 파일 립싱크, Video Cue, 자막, FTB, 믹스마이너스, A/V 싱크 측정의 테스트 비프도 이 클럭에서 처리합니다. 리플레이와 MultiCorder ISO는 잠금 없는 링으로 소리를 받아 약 10–20ms 늦을 수 있습니다. 끄면 예전과 똑같습니다.
- 새 버전 확인은 실행할 때마다, 그리고 Pre-show "다시 검사" 때 GitHub에 묻습니다 (예전엔 하루 한 번).
- 인터넷이 끊겨 있으면 업데이트 확인이 "확인 못 함" 대신 "인터넷에 연결되어 있지 않아 업데이트를 확인할 수 없습니다"라고 알립니다 (시작 전 점검, 설정 › 정보). 연결이 돌아오면 한 번 더 확인합니다 (방송 중에는 안 함).
- **아래쪽 바 정리**: PTZ, Talent Cue, Video Cue, MultiLayouts, Remote Guests 버튼을 아래쪽 바 **⋯ 도구** 메뉴로 옮겼습니다. Statistics 버튼은 왼쪽 끝으로 옮겼고, 오른쪽 끝의 주황 상태 글자는 없앴습니다.
- **카메라 색 맞춤을 더 안전하게** — 큰 변화를 스스로 밀어붙이지 않습니다: 리프트 ±0.05, 감마 0.8–1.25, 색온도 ±40. 불확실하면 화이트밸런스와 게인만 줄인 세기로 맞춥니다 ("장면이 달라 화이트밸런스와 게인만 맞췄습니다", 차트·피부톤으로 바꾸는 메뉴). ΔE 3 미만이면 "이미 비슷합니다 — 바꿀 필요 없음". 약 1초를 분석하고, 먼저 방송 엔지니어처럼 화면을 점검합니다: 클리핑, 블랙 뭉개짐, 노출 차이, 로그 영상, Legal/Full 범위, 색 치우침과 섞인 조명, 깜빡임, 구도, 차트·얼굴 찾기. 벡터스코프에 피부톤 선이 보입니다.
- **Companion·직접 만든 도구용 상태 API**: `GET /api/state`와 TCP `STATE` (`/companion.json`의 모든 항목 + 입력 키, dBFS 레벨, 출력과 오류, 버스, HyperDeck·Videohub, 전환, 스팅어). `SUBSCRIBE STATE`와 `ws://…:8088/api/ws`는 바뀐 것만 보냅니다 (초당 최대 15번, 레벨 10번). `GET /api/info` / TCP `HELLO`는 이 버전이 지원하는 것을 알려 줍니다 (API 버전 "1"). 인증은 기존과 같습니다. `docs/api/functions.json`에 모든 함수의 매개변수·분류·상태 경로·safe를 담았고, 시험이 코드와 맞는지 확인합니다. `/companion.json`과 vMix XML은 그대로입니다.

**성능**
- **GPU 대기 한 번** (설정 › 엔진 › 고급, 기본 꺼짐, 실험적): Program, Preview, 버스 2–4, 전체 화면, 디스플레이가 패스마다가 아니라 프레임마다 한 번만 GPU를 기다리고, 믹서 패스는 GPU에서 차례로 이어집니다. 끄면 2.9.4와 같은 타이밍이며, 시험에서 NDI로 되돌려 받는 소리가 더 안정적이었습니다. 앱을 다시 시작하면 적용됩니다.
- 프로그램을 낮추는 스팅어가 재생되는 동안 오디오 가중치를 매 프레임 복사하지 않습니다.
- 스크롤해서 안 보이는 입력 타일은 그리지 않고 썸네일도 만들지 않습니다 (크기가 바뀔 때만이 아니라 스크롤할 때마다 확인). 다시 보이면 마지막 화면을 곧바로 보여 줍니다. HyperDeck 상태가 바뀔 때 모든 타일을 다시 그리지 않습니다. 새 옵션(기본 꺼짐): 설정 › 일반 › **스크롤 중 썸네일 잠시 멈춤**.
- 메인 스레드 일을 줄였습니다: 출력 회전·크기 조절이 출력 잠금을 잡지 않고(라우팅·통계가 GPU를 기다리지 않음), 크로마키 미리보기·사고 기록 스냅샷·Talent Cue 라이브 파일·브라우저 창 캡처·DeckLink 장치 목록·Chrome 계속 그리기 확인을 메인 밖에서 합니다. 리플레이 SYSTEM TC는 초당 최대 25번만 다시 그리고, PTZ 조이스틱·줌 로커의 유지 타이머는 잡고 있을 때만 돕니다. LUT·키 캐시가 매 프레임 문자열을 만들지 않습니다.

**수정**
- **안정성: 내장 Chromium을 필요할 때만 준비** (설정 › 엔진 "Chromium 항상 미리 준비", 기본 꺼짐). Chromium을 올리면 앱 전체의 메모리 관리가 Chromium 방식으로 바뀌고, 2.9.4는 NDI 입력이 많은 고부하에서 이 안에서 메모리 부족으로 꺼질 수 있었습니다. 이제 마지막 세션에 Chromium 브라우저 입력이 있을 때만 시작할 때 준비하고, 그 밖에는 브라우저 입력을 다음 시작까지 Safari/WebKit으로 표시합니다 (입력 설정에 안내). 예전처럼 늘 준비하려면 옵션을 켜세요.
- **충돌 반복 안전 시작**: 자동 복구가 30초 안에 두 번 HongMix를 다시 띄우면, NDI 입력을 1초 간격으로 하나씩 연결하고 Incidents에 "충돌 반복"으로 남깁니다.
- 스트림 (#124): 연결에 실패하면 이유를 알려 줍니다 — 서버가 스트림 키를 거부함(만료·1회용 키, Facebook Live Producer 등 라이브 준비 안 됨), 보안 연결(RTMPS) 실패, 서버 주소를 찾을 수 없음, 서버에 연결할 수 없음(포트/방화벽). FFmpeg 원문은 아래 줄과 마우스를 올렸을 때 보이고, 출력 목록에서 전체 메시지를 볼 수 있습니다.
- 예약 재생 중인 DeckLink 출력을 정지할 때 창이 약 1초 멈추던 문제를 고쳤습니다. DeckLink 닫기는 메인 스레드 밖에서 하고(카드를 뺀 입력도), 다음 열기는 닫기가 끝난 뒤에 합니다.
- 브라우저 입력: 페이지 작업 요청과 유휴 펌프가 겹칠 때 드물게 프레임이 늦던 문제, 예전 Chromium 프레임 풀의 표면을 곧바로 놓아 줍니다.
- 입력 프레임 싱크(옵션)가 프레임마다 한 번만 정해서 Program·Preview·MultiView가 항상 같은 프레임을 보입니다.
- 오디오 매트릭스 창과, 처음 여는 다른 도구 창의 높이가 내용에 딱 맞습니다.

## 2.9.4 — 스팅어 1–4, AUX·오디오 매트릭스, 카메라 색 맞춤

_출시 2026-12-13_

**새 기능**
- **스팅어 1–4.** 스팅어가 4개입니다. 메인 창은 그대로이고, T-바 아래 선택 메뉴에서 Stinger 1–4를 이름으로 고르며(미디어와 컷 지점도 예전처럼), STINGER는 고른 것을 실행합니다. ⌃⌥1–4는 각각을 바로 실행합니다. 도구 › Stinger 설정(⌥⌘S, 고른 Stinger 탭으로 열림) 창의 탭 1–4에서 이름, 미디어(코덱·알파), 길이, 칸마다 가린 비율이 나오는 12칸 필름스트립, 컷 지점 자동 찾기, 소리와 음량, 'Stinger 동안 프로그램 소리 −10 dB', 미리보기 재생(방송 안 나감)을 정합니다. API `Stinger1`–`Stinger4`, `SetStinger2`–`SetStinger4`, 런다운 동작을 지원합니다. 예전 프로젝트의 스팅어는 Stinger 1이 됩니다. ⌥1–4는 이미 트랜지션 1–4라서 스팅어 단축키는 ⌃⌥1–4입니다.
- **도구 창 모양.** AUX, 오디오 매트릭스, 색 맞춤, Stinger 창을 방송 장비처럼 바꿨습니다. 어두운 패널, 켜지면 불이 들어오는 하드웨어식 버튼, 고정폭 숫자, 하나로 맞춘 탤리 색(빨강 방송 중, 초록 켜짐·정상, 노랑 선택·지금 소스, 파랑 Pre)을 씁니다.
- **AUX 영상 매트릭스.** 도구 › AUX 영상 매트릭스(⌥⌘A) 창에서 Output 2–4 × PGM / CLEAN / PVW / MV / 입력을 고릅니다. 지금 나가는 소스는 주황이고, 줄마다 연결된 출력과 모니터가 보입니다. 잠근 줄은 2초 안에 두 번 눌러야 바뀝니다. '항상 위' 옵션이 있습니다.
- **오디오 매트릭스.** 도구 › 오디오 매트릭스(⌥⌘U, ⌥⌘M은 macOS '모두 최소화'): 칸 클릭으로 보내기, 위아래로 끌어 보내는 음량(dB), ⌥클릭으로 Pre(파랑)/Post(초록). 버스 이름 편집, 버스 미터, 출력마다 버스 선택(송출 출력은 믹스마이너스도)을 지원합니다.
- **카메라 색 맞춤.** 도구 › 카메라 색 맞춤(⌥⌘C): 기준 카메라와 맞출 카메라를 고르고, 컬러 차트·같은 장면·얼굴 피부톤 중 하나로 맞춥니다. 실시간 화면을 반반 나눠 전후를 비교하고, ΔE 평균·최대, 판정, 값 표를 보여 줍니다. 색온도·틴트, RGB 게인·감마·리프트, 채도를 렌더러와 같은 색 단계로 계산해 맞춥니다(얼굴 모드는 색온도·틴트·게인·채도만). 기본으로 미리보기와 이 창에서 먼저 보고, 방송에는 1초에 걸쳐 내보냅니다. '원래대로'나 ⌘Z로 되돌리고, 색 단계 전체를 .cube LUT로도 저장할 수 있습니다. 화면 아래에는 스코프(RGB 퍼레이드·벡터스코프·웨이브폼)가 기준과 대상으로 나란히 나오고, 대상 칸은 원래를 회색으로, 맞춘 뒤를 색으로 겹쳐 보여 줍니다.
- **TCP 8099 경고.** 비밀번호를 정해도 TCP 8099(Companion vMix 모듈은 비밀번호를 보낼 수 없음)가 네트워크에 열려 있으면 설정 › 네트워크에서 알려 줍니다. "지금 연결된 기기만 허용"(TCP 전용 목록이라 웹 리모트 목록은 그대로)이나 "이 맥에서만"을 고를 수 있습니다.

- **TCP 로그인과 토큰.** 설정 › 네트워크 › "TCP에도 비밀번호 요구"(기본 꺼짐): TCP 8099 클라이언트는 먼저 `AUTH <비밀번호 또는 토큰>`을 보내야 합니다. 1분에 5번 틀리면 그 기기는 1분 동안 막히고, 이 맥도 예외가 아닙니다. 권한이 있는 TCP 토큰: "전환만"(컷·전환·스팅어·오버레이·볼륨·음소거·런다운 다음/이전) 또는 "전체". 바꾸면 바로 적용됩니다.
- **설정 › 엔진.** 디스크 쓰기 오류로 녹화가 멈추면 새 파일로 자동 재시작(기본 켬, 2·5·10초, 최대 5번). DeckLink 예약 재생(카드 클럭)과 DeckLink 장치를 다시 꽂으면 출력·입력 자동 복구(둘 다 기본 꺼짐, 실장비 확인 전). 입력 프레임 싱크(꺼짐)와 브라우저 입력 팝업 처리(예전처럼 같은 입력에서 열기, 또는 막기).

**안전·보안**
- 파일 오디오는 최대 2초까지만 미리 쌓입니다(빨리 디코딩되는 파일이 메모리를 채우지 않음). 파일의 앨범 아트를 영상으로 쓰지 않고, 일시정지한 파일도 큐 프레임을 보여 줍니다. 네트워크 입력은 15초 동안 읽기가 멈추면 포기합니다. 종료할 때 출력 닫기를 최대 약 12초만 기다립니다.
- TCP 8099는 HTTP 요청을 보내는 연결을 끊습니다(웹페이지가 쓸 수 없음). 웹 리모트 비밀번호 추측은 기기마다 제한합니다.
- 다른 기기에서 온 호출은 나중에 이 맥의 권한으로 실행될 동작(스케줄, MIDI 학습, 런다운 항목, 큐 목록, 로컬 파일 데이터 소스)을 저장할 수 없습니다.
- 런다운을 움직이는 동작(RundownNext 등)을 건너뛰지 않고, 항목이 끝난 뒤에 실행합니다.

**수정**
- 리플레이: 비우기나 포맷 변경이 실패하면 알려 주고 녹화를 이어 갑니다.
- Incidents 폴더 정리는 HongMix가 만든 폴더만 건드립니다.
- 아주 큰 엑셀 시트는 200만 칸까지 읽습니다.
- Backstage에서 바꾼 Talent Cue 설정이 예전 파일을 읽어도 유지됩니다.

- 실패한 녹화에 "저장됨"이 뜨지 않습니다.
- 녹화 "지연 덤프"가 타임라인을 끊지 않습니다.
- 리플레이: 버퍼 닫기·지우기를 메인 스레드 밖에서 합니다. 이전 버퍼를 닫는 동안 새 녹화는 별도 폴더를 씁니다.
- 디코더가 열리기 전에 요청한 파일 탐색을 잃지 않습니다.
- 오디오: 안전망 건너뛰기와 언더런을 딸깍 소리 없이 페이드합니다.

**성능**
- DeckLink·NDI 출력 복사를 렌더 스레드 밖에서 합니다.
- 렌더·출력·브라우저 잠금을 unfair lock으로 바꿨습니다(UI와 렌더 스레드 사이 우선순위 역전 없음). 느린 틱 분석이 렌더 스레드에서 문자열을 만들지 않습니다.
- LUT·알파 키 사전 처리는 입력마다가 아니라 프레임마다 한 번만 GPU를 기다립니다.
- 브라우저 입력: 재사용 펌프 타이머 하나(유휴 때 60Hz+요청마다 타이머 대신 30Hz 이하), 표면 텍스처 캐시.
- NDI 출력이 렌더 스레드에서 매 프레임을 복사하지 않습니다(NDI 출력 1개일 때 렌더 시간의 약 1/3). 복사는 NDI 보내기 스레드가 합니다.

## 2.9.3 — 안전 수정

_출시 2026-12-13_

**보안**
- **다른 기기에서 지정하는 파일:** 다른 기기(웹 리모트, TCP, Companion)에서 온 API 호출은 동영상·사진·음악·데스크톱·다운로드 폴더나 외장 디스크 안의 파일과 폴더만 지정할 수 있습니다. 문서·라이브러리·숨김·시스템 폴더는 거부하고, 송출 입력은 네트워크 주소만 받습니다. 이 맥에서 하는 호출은 그대로입니다. 예전처럼 모든 폴더를 허용하려면 `remoteAnyFilePath`(defaults)를 켭니다.

**안정성**
- 리플레이가 렌더가 아직 쓰고 있는 인코더를 닫지 않습니다 (기다리고, 충돌 위험이 있으면 열어 둡니다).
- 입력 모니터 창을 닫아도 리스너가 남지 않습니다.
- 립싱크 검사가 일시정지한 입력(멈춘 화면, 무음)을 말하는 시간으로 세지 않습니다.
- 런다운을 움직이는 동작(RundownNext 등)이 든 항목이 HongMix가 꺼질 때까지 되풀이되지 않습니다. 그런 동작은 건너뜁니다.
- 손상된 엑셀(.xlsx) 데이터 소스가 HongMix를 끄지 않습니다.
- Incidents 폴더는 최신 1000건, 60일 이내만 남깁니다 (끝없이 커졌습니다).
- 자동 저장을 메인 스레드 밖에서 해서, 큰 프로젝트나 느린 디스크에서 5초마다 화면이 끊기지 않습니다.
- 실패한 녹화는 멈춘 뒤에도 "저장됨" 대신 오류를 계속 보여 줍니다.
- Backstage가 Talent Cue 설정을 따로 들고 있지 않습니다 (인계 뒤 옛 값이 남았습니다).
- 리플레이: 비우는 중에 누른 녹화는 기다립니다. Program 포맷을 바꾸면 새 포맷으로 리플레이 녹화를 다시 시작합니다. 자동 복구가 리플레이 녹화도 되살립니다.
- 지연 녹화가 멈추거나 새 파일로 넘어갈 때 마지막 지연 구간을 버리지 않습니다.

## 2.9.2 — 부드러운 립싱크 검사, 충돌·멈춤 수정

_출시 2026-12-13_

- **그래프가 미끄러지듯 흐릅니다.** 입 벌림·소리 크기가 0.25초마다 뛰지 않고 계속 흘러갑니다. 새 점은 '지금' 선에서 들어옵니다. 움직임은 Core Animation이 맡고 그래프는 새 데이터가 올 때만, 창이 보일 때만 다시 그립니다. 점이 0.1초 고정 칸에 놓이고 눈금 범위도 천천히 바뀌어 모양이 떨리지 않습니다. 분석 비용은 그대로입니다 (초당 5번 이하로 보고, 4번 이하로 갱신).
- **결과 숫자가 차분해졌습니다.** 최근 3개 결과의 중앙값을 약 1.2초에 걸쳐 따라가고 10 ms 단위로 반올림합니다. 숫자는 굴러가듯 바뀝니다. 프레임 값과 적용 값도 같은 숫자를 씁니다.
- **얼굴·입 상자**가 새 위치로 부드럽게 옮겨 갑니다 (0.15초). '말하는 사람 1명' 표시는 0.5초 이상 유지된 뒤에 바뀝니다.
- **'마지막 값' 표시가 맞게 나옵니다.** 판단된 결과는 2초 동안 현재 값으로 봅니다. 판단 못 한 갱신 한 번으로 '마지막 값 · 0초 전'이 뜨지 않습니다. 사람이 말하고 있지만 아직 말하는 장면이 부족하면 그렇게 알려 줍니다.
- **적용은 숫자가 자리 잡은 뒤에** 눌러집니다. 보이는 값이 그대로 들어갑니다.

**안정성**
- **웹 브라우저(Chromium) 입력이 스스로 살아납니다.** 페이지 프로세스가 멈추면 "다시 불러옵니다 (1/3)"을 띄우고 1·2·4초 뒤 다시 불러옵니다. 1분에 3번을 넘으면 멈추고 입력을 다시 시작하라고 알려 줍니다.
- **스케줄러:** 예약 동작 안에서 예약을 지워도(ScheduleRemove) 앱이 꺼지지 않습니다.
- **리플레이:** 슬롯을 바꾸거나 멈출 때 아직 프레임을 쓰는 인코더를 닫지 않습니다 (드문 충돌).
- **녹화:** 안전 예상치가 디스크 여유 공간을 백그라운드에서 읽어, 멈춘 NAS·USB 디스크 때문에 창이 굳지 않습니다.
- **HEVC 나눠 녹화:** 두 번째 파일부터도 첫 파일처럼 `hvc1` 태그가 붙어 QuickTime·Finder에서 열립니다.
- **방송 전 점검**이 느린 맥에서도 잘 반응하고, 집중 모드 질문 창이 닫힌 뒤에 열립니다.
- **ToolViewer**를 열 때 1초 멈춤이 없습니다 (도구가 차례로 나타남).
- **라이브 오디오 지연:** 10 ms 슬라이더로 조금씩 바꿔도 합계가 50 ms를 넘으면 깔끔하게 다시 맞춥니다 (천천히 밀려 들어오지 않음).
- **Drop 숫자:** 한 번 늦은 것은 한 번만 셉니다 (따라잡는 프레임을 다시 세지 않음). XML API에는 예전 숫자가 `droppedRaw`로 남습니다.
- API 시험용 `AVSyncOpen` / `AVSyncClose` (이 맥에서만).

## 2.9.1 — 가벼워진 화면·A/V 싱크 창 다듬기·소스별 오디오 지연

_출시 2026-12-12_

- **입력 타일·믹서가 가벼워졌습니다.** 파일이 재생되거나 입력 상태가 바뀔 때마다 모든 입력 타일이 다시 그려지던 문제를 고쳤습니다(초당 최대 10번 → 바뀐 타일만). 입력이 많을 때 스크롤·드래그가 버벅이던 원인입니다.
  - 상태 문구·오디오 트랙 표시는 값이 바뀔 때만 알립니다.
  - NDI 상태 점: 타일마다 돌던 타이머를 하나로 합쳤고, 색이 바뀔 때만 다시 그립니다. 자세한 숫자는 통계 창에 있습니다.
- **소스별 오디오 지연을 FX 메뉴에서.** 메인 창·믹서 창의 모든 입력 채널 **FX › 오디오 지연 … ms** (±1프레임 버튼, 10 ms 슬라이더, **0으로**, 자동 측정). 지연이 걸린 채널은 FX 버튼에 `+120ms`처럼 보입니다. 믹서 창 채널의 입력칸은 읽기 전용 표시로 바뀌었습니다.
- **FX 설정 창 글자 잘림 수정.** 창을 넓히고 라벨이 잘리지 않게 했습니다(영어 포함).
- **A/V 싱크 측정 › 얼굴 싱크 검사.**
  - 판단할 장면이 없을 때 "판단 불가" 대신 **마지막 값**과 몇 초 전인지 보여 줍니다.
  - 미리보기 그림과 얼굴·입 상자가 같은 프레임이라 상자가 늦게 따라오지 않습니다.
  - 그래프를 방송 스코프처럼: 1초 눈금, '지금' 선, 소리는 위아래 대칭 파형, 0.3초 평균과 10–95% 범위로 튀는 값에 흔들리지 않습니다.
  - CPU·GPU 사용을 줄였습니다: 얼굴 분석 초당 5번(지켜보기만 할 때 2.5번), 320줄 이하로 줄인 그림에서, 프레임마다 그림을 새로 만들지 않음, 창 갱신 초당 4번, 입-소리 상관 계산은 초당 2번.
- 테스트 신호도 믹서 채널이 생깁니다(페이더·음소거·FX·지연).
- 설정에서 언어를 바꾸면 원격 제어 상태 문구도 바로 바뀝니다.
- 문서: 예전 인수인계 문서와 시험 로그의 개인 경로를 `~`로 바꿨습니다.

## 2.9.0 — A/V 싱크 측정·오디오 지연 6초·NDI 상태·폰 페이지

_2026-12-12에 2.9.1과 함께 출시 (2.9.0 단독 다운로드 없음)_

- **A/V 싱크 측정 (새 창).** ⋯ 도구 › A/V 싱크 측정…, 또는 입력 ⚙ › 오디오 › 오디오 지연 옆 **자동 측정…**
  - **정밀 측정(번쩍+삐):** 쓰지 않는 DeckLink·NDI 출력(또는 송출 중이 아닐 때 PGM)에 테스트 신호를 잠깐 내보내고, 그 화면·소리를 다시 받는 입력(모니터를 찍는 카메라, 케이블 루프백)에서 어긋남을 ms로 잽니다. 불규칙한 간격으로 10번 재서 중앙값을 보여 주고, ±1초를 넘으면 값 대신 "범위 밖"으로 표시합니다. 측정 중 녹화·송출·출력이 시작되면 그 프레임에서 바로 멈춥니다.
  - **얼굴 싱크 검사:** 파일·카메라·NDI·PGM 어느 것이든, 화면에 **한 사람이 말하는 장면**만 골라 입 모양과 소리를 맞춰 봅니다(맥 기본 얼굴 인식, 인터넷 불필요). 해설이 깔리는 장면·여러 명·옆모습은 자동으로 뺍니다. 실제 포커 쇼 24분 녹화로 원본 +10 ms, 소리 +100 ms → +110 ms, −80 ms → −70 ms로 확인했습니다. "방송 중 계속 지켜보기"(기본 꺼짐)는 어긋나면 입력 타일에 표시만 합니다.
  - 값은 **적용**을 눌러야 바뀌고 ⌘Z로 되돌립니다. 한 번 적용하면 다시 재야 합니다.
- **입력별 오디오 지연 최대 6초.** 실시간 입력(카메라·NDI·Dante 등 오디오 장치) 0 ~ +6000 ms, 파일 입력 −1000 ~ +6000 ms(파일은 소리를 앞당길 수도 있음). 입력 ⚙ › 오디오와 **오디오 믹서 창 각 채널** 두 곳에서 조절하고 ±1프레임 버튼이 있습니다. 방송 중에 바꿔도 짧게 페이드해 '틱' 소리가 나지 않습니다.
- **파일 싱크 재정렬 '틱' 제거.** 방송 중 파일 소리를 다시 맞출 때 5 ms 페이드를 넣었습니다.
- **NDI 입력 상태.** NDI 입력 타일에 상태 점(초록 정상 · 노랑 최근 드롭·늦은 프레임·1초 넘게 새 프레임 없음 · 빨강 연결 끊김). 통계 › 네트워크에 해상도·fps·드롭·대기열·마지막 프레임 시간, 송출 전 점검에 경고, XML API에 `<ndiStats>`.
- **새 버전 알림.** 하루 한 번 GitHub에서 최신 버전 번호만 확인해 **시작 전 점검 › 네트워크**에 "새 버전이 나왔습니다 · 업데이트를 권장합니다"와 다운로드 링크를 보여 줍니다. 서버·계정 불필요, 팝업 없음, 자동 설치 없음. 설정 › 정보 › 업데이트에서 끌 수 있고, 인터넷 속도 측정을 끄면 확인도 하지 않습니다.
- **폰·웹 페이지.**
  - **즉시 반영(푸시)** 옵션(설정 › 웹 서버, 기본 꺼짐): 웹 리모트·탤리가 바뀔 때 바로 받습니다. 끊기면 3초 안에 알고 예전 방식으로 돌아갑니다.
  - **탤리 진동·깜빡임:** Program이 되면 빨간 번쩍 + 진동 두 번, Preview면 초록 + 짧은 진동. 페이지에서 끌 수 있습니다.
  - **화면 꺼짐 방지**를 모든 폰 페이지에.
  - **홈 화면 앱**(안드로이드·아이폰): 주소창 없이 앱처럼 엽니다.
  - **상태 배지:** 지연 ms, 다른 기기 수, "방금 다른 기기에서 조작".
  - **위험 버튼 길게 눌러 실행**(옵션, 기본 꺼짐): REC·STREAM·EXTERNAL·FTB를 1초 길게 누르면 실행.
  - **역할별 페이지:** `/?role=camera`(카메라맨용 큰 탤리), `role=audio`(오디오만), 기본은 연출용 전체 리모트.
  - 웹 페이지 한국어·영어 문구를 다듬었습니다.
- **"탤리"** 표기로 통일.
- 버그 수정(2.8.9 이후):
  - **API 포맷 문자열을 예전 표기로.** XML API·`/companion.json`·웹 리모트의 `format`은 2.8.9 이전처럼 다시 공백이 있는 "1080p 29.97"입니다. 새 필드: 앱 화면과 같은 표기의 `formatLabel`("1080p29.97", "1080i50", `/companion.json`·웹 리모트), `scan`("p" 또는 "i", `/companion.json`).
  - **59.94 테스트 신호 소리 정시.** 59.94·60 fps에서 삑이 한 프레임 늦던 문제를 고쳤습니다(녹화 실측 +16.7 ms → +0.1 ms).
  - **프로그램보다 높은 출력 프레임레이트.** 저장된 출력 프레임레이트가 프로그램보다 높으면 실패하지 않고 프로그램 프레임레이트로 시작합니다. 출력 편집기의 프레임레이트 칸이 비어 보이던 문제도 고쳤습니다.
  - **새 프로젝트도 인터레이스 유지.** 새 프로젝트를 만들어도 주사 방식이 프로그레시브로 돌아가지 않습니다.
  - **숨은 인터레이스 설정 정리.** 인터레이스가 없는 프레임레이트로 바꾸면 인터레이스 설정도 꺼집니다.
  - **인터레이스 위브.** 두 프레임 떨어진 필드를 짝짓지 않습니다.
  - **NDI 인터레이스 플래그**를 스레드에 안전하게 설정합니다.
  - **영어 MultiView 편집기:** 이름표 옵션이 줄바꿈되고, Reset 버튼이 잘리지 않으며, 칸 팝업의 긴 항목도 줄바꿈됩니다.

## 2.8.9 — 녹화 A/V 싱크·인터레이스 출력·출력별 포맷

_출시 2026-12-12 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.9)_

- **녹화 A/V 싱크 수정.** 미디어 파일 소리를 화면에 나온 프레임에 맞춰 섞고(시작·큐·페이드·일시정지 후에도), 테스트 신호 삑도 그 프레임에 나옵니다. 녹화 파일 실측 23.976·25·29.97·50·59.94 fps 모두 ±6 ms 이내(2.8.8: 파일 최대 ±1프레임, 테스트 신호 약 0.2초 늦음). 리플레이 내보내기와 라이브 출력도 같은 믹스를 씁니다.
- **인터레이스 출력.** **설정 › 비디오 › 주사 방식**: 프로그레시브(기본) 또는 1080i50·1080i59.94·1080i60, PAL 576i50, NTSC 480i59.94(NDI만). DeckLink는 카드의 인터레이스 모드, NDI는 interleaved 플래그. 녹화·송출은 프로그레시브 그대로.
- **출력별 포맷.** NDI·DeckLink 출력마다 해상도·p/i·프레임레이트를 따로 정할 수 있습니다(기본: 프로그램과 같게). 크기는 GPU로 바꾸고, 59.94→29.97·50→25 같은 정수 비율은 깔끔하며 그 밖의 변환은 저더 경고가 나옵니다. DeckLink는 카드가 지원하는 모드만 보여 줍니다.
- **프레임레이트 표기 통일.** 어디서나 23.976·24·25·29.97·30·50·59.94·60(23.98 없음), 주사 방식은 해상도에: 1080p23.976, 1080i59.94, 720p50. 설정 메뉴에만 짧은 설명(24p NTSC · 영화, PAL, NTSC, 정수). API·웹·Companion의 포맷 문자열은 공백이 빠집니다: "1080p59.94"(2.9.0에서 되돌림).

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/01-video-settings-ko.png" alt="HongMix 2.8.9 비디오 설정: 프레임레이트 설명과 주사 방식" width="100%"><br><sub>설명이 붙은 프레임레이트와 새 주사 방식(p / i)</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/02-output-format-ko.png" alt="HongMix 2.8.9 출력별 포맷" width="100%"><br><sub>출력별 포맷: 1080p50 프로그램에서 1080p25로</sub></td>
  </tr>
</table>

## 2.8.8 — 테스트 신호 입력

_출시 2026-12-12 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.8)_

- **테스트 신호 입력.** **입력 추가 › Test Signal**은 파일 없이 앱 안에서 만드는 시험 화면입니다. 프로젝트 해상도·fps를 그대로 따릅니다. 패턴: SMPTE 컬러바 75%·100%, 그레이스케일, 검은 화면. 아래 검은 띠에 0–100% 눈금의 스윕 트랙이 있습니다.
- **A/V 싱크 + 좌우 확인.** 흰 바가 좌↔우로 왕복합니다(1·2·4초). 왼쪽 끝에 닿는 프레임에 **L 채널만** 삑 하고, 큰 **L** 상자가 초록으로 켜지고, 화면이 하얗게 번쩍입니다. 오른쪽 끝은 **R**. 삑은 그 프레임의 첫 샘플에서 시작해 한 프레임 동안 납니다. 그래서 받는 쪽(녹화·송출·모니터)에서 번쩍과 삑 사이의 차이가 곧 그 경로의 A/V 어긋남입니다. **스윕만**은 플래시 없이, **플래시만**은 1초마다 흰 화면 1프레임과 삑(좌우 번갈아·양쪽·L만·R만).
- **오디오.** 싱크 삑, 계속 톤, 끔. L·R 각각 켜기, 400 Hz–2 kHz, 레벨 기본 −20 dBFS.
- **카운트다운.** 한 프레임씩 줄어드는 mm:ss:ff. 0이 되면 반복 / 0에서 멈춤 / 검은 화면 / 다른 입력으로 컷(이 입력이 Program에 있을 때만, **처음부터**(Restart)로 다시 준비).
- **화면 표시.** 타임코드(TC·시계 시각·경과 시간), 프레임 번호, 입력 이름·해상도·fps, 문구 한 줄. 각각 켜기/끄기와 위치(위·가운데·아래 왼쪽·아래 오른쪽). 프레임 번호는 출력 프레임 클럭을 따르므로 출력이 한 프레임을 건너뛰면 번호도 건너뜁니다.
- **안전.** 타일에 TEST 표시, Program에 올라가면 빨간 **⚠ TEST SIGNAL**(MultiView의 Program 칸에도). 쓰지 않으면 부하가 없습니다. 이전 버전은 이 입력을 SMPTE 컬러바로 엽니다. API: `AddInput&Value=TestSignal`, `Restart&Input=n`.

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/01-test-signal-ko.png" alt="HongMix 2.8.8 테스트 신호, L 상자 켜짐" width="100%"><br><sub>테스트 신호: 컬러바·스윕·L/R 상자·화면 표시</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/02-test-signal-settings-ko.png" alt="HongMix 2.8.8 테스트 신호 설정" width="100%"><br><sub>패턴·싱크 방식·오디오·카운트다운을 한 화면에서</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.8/03-multiview-warning-ko.png" alt="HongMix 2.8.8 MultiView의 TEST SIGNAL 경고" width="75%"><br><sub>Program 칸의 빨간 ⚠ TEST SIGNAL 경고</sub></td>
  </tr>
</table>

## 2.8.7 — MultiView 스코프와 미터

_출시 2026-12-12 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.7)_

- **MultiView 스코프와 미터.** MultiView의 어떤 칸이든 Program·Preview·입력 하나의 **웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램**으로 쓸 수 있습니다. **오디오 미터** 칸은 Master, 켜진 버스, 소리 있는 입력을 모두 보여 줍니다(−18 dBFS부터 노랑, −6 dBFS부터 빨강). **칸 오른쪽에 오디오 미터**는 입력·Preview·Program 칸 오른쪽에 스테레오 미터를 붙입니다. 그 MultiView가 나가는 곳(모니터, Output 2–4, NDI, 녹화)에 모두 나옵니다. 분석은 10 Hz로 최대 4개 소스를 함께 쓰고, 쓰는 칸이 없으면 아무것도 돌지 않습니다. 이전 버전에서는 빈 칸으로 열립니다.

<table>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-ko.png" alt="HongMix 2.8.7 스코프와 오디오 미터가 있는 MultiView" width="75%"><br><sub>웨이브폼·퍼레이드·벡터스코프·히스토그램·미터 칸</sub></td>
  </tr>
</table>

## 2.8.6 — HyperDeck·Videohub 여러 대

_출시 2026-12-10 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.6)_

HyperDeck과 Videohub를 IP만 다르면 몇 대든 추가하고 이름을 붙일 수 있습니다(설정 › 블랙매직). HyperDeck이 연결된 입력 타일에는 덱 이름, 현재 클립, 남은 시간, ● 녹화 / ⏮ / ▶⏸ / ⏭ 버튼이 나옵니다. 모든 HyperDeck·Videohub API 기능에 `Device=`(번호나 이름) 또는 `Input=`을 붙이고, 없으면 1번 장비입니다. 두 기능 모두 기본은 꺼져 있습니다. 기능을 기여해 주신 [@otiumvisuals](https://github.com/otiumvisuals) 님께 감사드립니다! 렌더 스레드 개선 아이디어는 Reddit의 Hawk_Super 님께 받았습니다.

| English | 한국어 |
|---|---|
| ![Blackmagic device settings](docs/screenshots/2.8.6/01-blackmagic-en.png) | ![블랙매직 장비 설정](docs/screenshots/2.8.6/01-blackmagic-ko.png) |
| ![HyperDeck controls](docs/screenshots/2.8.6/02-hyperdeck-en.png) | ![HyperDeck 제어](docs/screenshots/2.8.6/02-hyperdeck-ko.png) |
| ![Videohub device tabs](docs/screenshots/2.8.6/03-videohub-en.png) | ![Videohub 장비 탭](docs/screenshots/2.8.6/03-videohub-ko.png) |
| ![HyperDeck input tile](docs/screenshots/2.8.6/04-hyperdecktile-en.png) | ![HyperDeck 입력 타일](docs/screenshots/2.8.6/04-hyperdecktile-ko.png) |

## 2.8.5 — 웹 서버와 휴대폰 화면

_출시 2026-12-10 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.5)_

| English / 데스크톱 | 한국어 / 휴대폰 |
|---|---|
| ![Web server settings](docs/screenshots/2.8.5/01-webserver-en.png) | ![웹 서버 설정](docs/screenshots/2.8.5/01-webserver-ko.png) |
| ![Bottom bar](docs/screenshots/2.8.5/02-bottombar-en.png) | ![하단 바](docs/screenshots/2.8.5/02-bottombar-ko.png) |
| ![Talent 휴대폰 화면](docs/screenshots/2.8.5/03-web-talent-phone-ko.png) | ![Talent 전체 화면](docs/screenshots/2.8.5/04-web-talent-fullscreen-phone.png) |
| ![믹서 휴대폰 화면](docs/screenshots/2.8.5/05-web-mixer-phone.png) | ![Video Cue 휴대폰 화면](docs/screenshots/2.8.5/06-web-videocue-phone-ko.png) |
| ![Remote phone page](docs/screenshots/2.8.5/07-web-remote-phone-en.png) | ![리모트 휴대폰 화면](docs/screenshots/2.8.5/07-web-remote-phone-ko.png) |
| ![탤리 휴대폰 화면](docs/screenshots/2.8.5/08-web-tally-phone-en.png) | |

## 2.8.4 — 저장 공간과 자동 복구

_출시 2026-12-10 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.4)_

| English | 한국어 |
|---|---|
| ![Storage settings](docs/screenshots/2.8.4/01-storage-en.png) | ![저장 공간 설정](docs/screenshots/2.8.4/01-storage-ko.png) |
| ![Recordings](docs/screenshots/2.8.4/02-recordings-en.png) | ![녹화 파일](docs/screenshots/2.8.4/02-recordings-ko.png) |
| ![Recovery settings](docs/screenshots/2.8.4/03-recovery-settings-en.png) | ![자동 복구 설정](docs/screenshots/2.8.4/03-recovery-settings-ko.png) |
| ![Recovery banner](docs/screenshots/2.8.4/04-recovery-banner-en.png) | ![복구 안내](docs/screenshots/2.8.4/04-recovery-banner-ko.png) |
| ![Recovery complete](docs/screenshots/2.8.4/05-recovery-done-en.png) | ![복구 완료](docs/screenshots/2.8.4/05-recovery-done-ko.png) |

## 2.8.3 — X-Touch와 믹서 채널

_출시 2026-12-09 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.3)_

| English | 한국어 |
|---|---|
| ![X-Touch and MIDI settings](docs/screenshots/2.8.3/01-xtouch-midi-settings-en.png) | ![X-Touch와 MIDI 설정](docs/screenshots/2.8.3/01-xtouch-midi-settings-ko.png) |
| ![Mixer channel name](docs/screenshots/2.8.3/02-mixer-channel-name-en.png) | ![믹서 채널 이름](docs/screenshots/2.8.3/02-mixer-channel-name-ko.png) |

## 2.8.2 — 스트리밍·리프레임·상세 EQ

_출시 2026-12-09 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v2.8.2)_

| English | 한국어 |
|---|---|
| ![Streaming settings](docs/screenshots/2.8.2/01-stream-settings-en.png) | ![스트리밍 설정](docs/screenshots/2.8.2/01-stream-settings-ko.png) |
| ![Platform recommendations](docs/screenshots/2.8.2/02-platform-list-en.png) | ![플랫폼 권장값](docs/screenshots/2.8.2/02-platform-list-ko.png) |
| ![Detailed EQ and spectrum](docs/screenshots/2.8.2/03-detailed-eq-spectrum-en.png) | ![상세 EQ와 스펙트럼](docs/screenshots/2.8.2/03-detailed-eq-spectrum-ko.png) |
| ![Vertical 9:16 blur](docs/screenshots/2.8.2/04-vertical-9x16-blur-en.png) | ![세로 9:16 블러](docs/screenshots/2.8.2/04-vertical-9x16-blur-ko.png) |

## 1.4.2 — macOS Space에 맞춘 Display 출력과 Monochrome 스킨

_출시 2026-11-07 · [릴리스 노트](https://github.com/HongMix/HongMix/releases/tag/v1.4.2)_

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

## 이전 화면 캡처 (2.0.5–2.8.1)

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
