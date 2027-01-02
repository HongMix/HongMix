<p align="center">
  <img src="Resources/AppIcon.png" width="140" alt="HongMix 아이콘">
</p>

<h1 align="center">HongMix</h1>

<!-- HongMix 2.5.1은 밴쿠버 국제공항(YVR)에서 업데이트했습니다. -->

<p align="center">
  <b>맥용 무료 라이브 프로덕션 스위처. 맥북(Apple Silicon) 한 대가 부조정실이 됩니다.</b><br>
  방송 스위처 화면 · HTTP / TCP 제어 API · SRT · RTMP · NDI® · DeckLink · 한국어 / English / Nederlands / Français / Español / Polski / हिन्दी
</p>

<p align="center">
  🎉 <b>새해 복 많이 받으세요!</b> Happy New Year 2027
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/latest"><b>⬇️ 최신 버전 다운로드</b></a>
  &nbsp;·&nbsp; <a href="docs/manual/ko/README.md">설명서</a>
  &nbsp;·&nbsp; <a href="CHANGELOG.ko.md">변경 내역</a>
  &nbsp;·&nbsp; <a href="https://github.com/HongMix/HongMix/issues">의견 남기기</a>
  &nbsp;·&nbsp; <a href="#wanted">🎁 장비 구합니다</a>
  &nbsp;·&nbsp; <a href="README.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/download/v3.0.8/HongMix-intro.mp4"><img src="docs/screenshots/3.0.8/intro.gif" width="720" alt="13초로 보는 HongMix: 전환, MultiView, 점수판, 리플레이, 맥 연결, Telestrator"></a><br>
  <a href="https://github.com/HongMix/HongMix/releases/download/v3.0.8/HongMix-intro.mp4"><b>▶️ 소개 영상 보기 (94초, 소리 있음, 영어)</b></a>
</p>

> [!NOTE]
> **HongMix 3.0.9 (2027-01-02)**: 전체 화면 **타이틀을 컷으로 내도 검은 화면이 없습니다**. 서브 맥에서 **메인 맥의 플러그인**을 다룹니다. [변경 내역](CHANGELOG.ko.md)
>
> **HongMix 3.0.8 (2027-01-01)**: **맥 연결**(맥 두 대를 핀 번호로 이어 리플레이·오디오·프롬프터를 나눠 맡기), **Clip Studio**(녹화 중에 클립 만들기), **Telestrator**(태블릿으로 화면에 그리기). [새 기능](CHANGELOG.ko.md)
>
> **HongMix 3.0.7 (2026-12-31)**: **폰 인터컴**(앱 설치 없이 링크로 말하기·호출·탈리·방송 화면), **녹화 일시정지**, **OMT 보내기**, **상태등**과 **방송 잠금**, 새 체험 프로그램 네 가지. [새 기능](CHANGELOG.ko.md)
>
> **HongMix 3.0.6 (2026-12-29)**: RTMP와 SRT 스트림이 설정한 비트레이트를 다 쓰고, 회선이 느리면 VBR 스트림은 화면을 건너뛰는 대신 화질을 낮춥니다. SRT 입력에서 가끔 화면이 반복되던 문제를 고쳤고, USB로 고르지 않게 들어오는 카메라 화면을 순서대로 보여 줍니다(실제 카메라로는 아직 재지 못함). [새 기능](CHANGELOG.ko.md)
>
> **HongMix 3.0.5 (2026-12-27)**: 안정성, 타이틀, 소리를 고친 버전입니다. USB 카메라가 검게 남던 문제, 디스크가 느릴 때 그림이 빠지던 문제, 네트워크 소스의 소리 밀림을 고쳤습니다. 같은 설정의 송출과 녹화는 한 번만 압축합니다. 3.0.1~3.0.4 다운로드에서 빠졌던 DeckLink·UltraStudio 지원도 돌아왔습니다(**실제 장비로는 아직 시험하지 못함**). [변경 내역](CHANGELOG.ko.md)
>
> **HongMix 3.0.4 (2026-12-25), 핫픽스**: **지금 업데이트**로 HongMix 안에서 새 버전을 설치합니다. 시작 전 점검이 예전 결과로 "최신입니다"라고 하던 문제도 고쳤습니다. 3.0.4는 한 번 직접 설치하세요. 그다음 버전부터 안에서 업데이트할 수 있습니다.
>
> **HongMix 3.0.3 (2026-12-25)**: 새 리플레이 창, 카메라마다 고르는 소리, 저장한 클립의 IN · OUT 고치기, 아래 바에 도구 고정, 브라우저 입력과 보안 수정.
>
> **🆕 HongMix 3.0.2 출시 (2026-12-24)**: **리플레이의 딜레이**(채널 A·B를 몇 초, 몇 분, 몇 시간 늦게 내보내기), **인코딩 테스트**(이 맥이 영상을 얼마나 인코딩할 수 있는지 재고, 너무 많이 켜기 전에 물음), **숨김 자막(CEA-608)**, **PTZ 조종 창에서 가상 PTZ**, 프레임이 빠지거나 반복되던 문제 수정. [새 기능](CHANGELOG.ko.md)
>
> **업데이트 전에:** 녹화 파일이 최대 약 1.4배 커질 수 있고, 리플레이가 디스크에 30 GB를 남겨 두며, 이 맥에서 Companion을 함께 쓰면 모듈 0.7.0이 필요합니다.
>
> **다운로드:** [PKG 설치 파일 (권장)](https://github.com/HongMix/HongMix/releases/download/v3.0.9/HongMix-3.0.9.pkg) · [DMG](https://github.com/HongMix/HongMix/releases/download/v3.0.9/HongMix-3.0.9.dmg) · [SHA256](https://github.com/HongMix/HongMix/releases/download/v3.0.9/SHA256SUMS.txt) · [Companion 모듈](https://github.com/HongMix/HongMix/releases/download/v3.0.9/hongmix-switcher-0.9.1.tgz)

## 3.0.9: 검은 화면 없는 타이틀 컷

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/title-cut-ko.png" width="420" alt="컷으로 낼 때의 방식"><br><b>컷으로 낼 때</b><br>전체 화면 타이틀을 컷하면 검은 그림이 2~4장 먼저 나왔습니다. 이제 설정하지 않아도 나오지 않고, 타이틀마다 방식을 고를 수 있습니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/plugin-ko.png" width="420" alt="서브 맥의 플러그인 설정"><br><b>서브 맥에서 메인 맥의 플러그인</b><br>플러그인 설정, 플러그인 관리, 오디오 매트릭스를 서브 맥의 Audio Mixer에서 엽니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/clip-ko.png" width="420" alt="서브 맥의 Clip Studio"><br><b>서브 맥에서 클립 만들기</b><br>메인 맥이 녹화 중인 파일이 저절로 열리고, 만든 항목은 메인 맥의 Video Cue로 갑니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/intercom-sound-ko.png" width="420" alt="인터컴 소리와 화면"><br><b>인터컴 소리 고르기</b><br>오디오 인터페이스의 채널, 말할 버스, 폰에서 들을 버스를 고릅니다.</td>
  </tr>
</table>

서브 맥의 Clip Studio와 인터컴 소리 고르기는 [@otiumvisuals](https://github.com/otiumvisuals)(Niels) 님이 만들어 주셨습니다. 고맙습니다.

[타이틀](docs/manual/ko/08-titles-multiview.md) · [맥 연결](docs/manual/ko/22-mac-link.md) · [3.0.9 변경 내역](CHANGELOG.ko.md)

## 3.0.8: 맥 두 대로 나눠 하는 방송

### 맥 연결

HongMix를 켠 맥 두 대를 **핀 번호**로 잇습니다. 메인 맥은 스위칭만 하고, 옆 사람이 서브 맥에서 리플레이, 오디오 믹서, 프롬프터, 출연자 메시지, Video Cue를 맡습니다. 같은 창을 그대로 쓰니 새로 배울 것이 없습니다.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.8/maclink-main-ko.png" width="420" alt="메인 맥"><br><b>메인 맥</b><br><b>⋯ 도구 › 맥 연결…</b>에서 <b>이 맥이 메인</b>을 고르면 핀 번호가 나옵니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.8/maclink-sub-ko.png" width="420" alt="서브 맥"><br><b>서브 맥</b><br>핀 번호를 넣고, 창마다 <b>이 맥</b>과 <b>메인 맥</b> 중 어디를 조작할지 고릅니다.</td>
  </tr>
</table>

1. 두 맥에 같은 버전의 HongMix를 켜고 같은 네트워크에 연결합니다. 유선을 권장합니다.
2. 메인 맥에서 **이 맥이 메인**, 서브 맥에서 **이 맥이 서브**를 고릅니다.
3. 서브 맥에 핀 번호를 넣으면 끝입니다. 다음부터는 저절로 이어집니다.

<p align="center"><img src="docs/screenshots/3.0.8/replay-sub-ko.png" width="100%" alt="서브 맥의 리플레이 창"></p>

<p align="center"><img src="docs/screenshots/3.0.8/videocue-sub-ko.png" width="100%" alt="서브 맥의 Video Cue 창"></p>

- 컷, 송출, 녹화는 **각 맥에서 따로** 합니다.
- 연결이 끊기면 창이 바로 알려 줍니다. 끊긴 동안 누른 버튼이 나중에 한꺼번에 실행되지 않습니다.
- 리플레이는 녹화할 맥을 고를 수 있고, 서브 맥에서 만든 클립이 메인 맥의 클립 목록으로 복사됩니다.

### Clip Studio

<p align="center"><img src="docs/screenshots/3.0.8/clipstudio-ko.png" width="100%" alt="Clip Studio"></p>

녹화를 멈추지 않고 되감아 보면서 마커를 찍고, 바로 클립으로 내보냅니다. 세로 영상(9:16)과 편집 프로그램용 마커도 됩니다.

### Telestrator

<p align="center"><img src="docs/screenshots/3.0.8/telestrator-ko.png" width="100%" alt="Telestrator"></p>

해설자가 태블릿으로 장면을 틀고 화면에 그리면 그대로 방송에 나갑니다. **윈도우 › Telestrator**에서 QR을 비추면 시작합니다.

### 얼마나 시험했나요

녹화, 3분 딜레이, 리플레이 카메라 3대, 송출 4개, 폰 인터컴 2대, 맥 연결을 **한꺼번에 켜고 2시간** 돌렸습니다.

| 2시간 동안 | 결과 |
|---|---|
| 방송 화면, 녹화, 딜레이에서 빠진 그림 | **0장** |
| 서브 쪽에서 보낸 조작 12,232번 | **실패 0** (가장 느린 응답 0.1초) |
| 맥 연결을 일부러 끊은 22번 | **모두 다시 연결** |

M1 Max 맥북 프로 한 대에서 HongMix 두 개를 이어 잰 결과입니다. macOS 가상 맥과도 네트워크로 이어 NDI와 OMT를 확인했습니다. 실제 맥 두 대로는 아직 시험하지 못했으니 방송 전에 꼭 리허설해 주세요.

Clip Studio, Telestrator, Video Cue 추가 기능과 맥 연결의 페어링 아이디어는 [@otiumvisuals](https://github.com/otiumvisuals)(Niels) 님이 보내 주셨습니다. 고맙습니다.

[맥 연결](docs/manual/ko/22-mac-link.md) · [Clip Studio](docs/manual/ko/10-replay-captions.md) · [Telestrator](docs/manual/ko/03-inputs.md) · [3.0.8 변경 내역](CHANGELOG.ko.md)

## 3.0.7: 폰 인터컴과 더 안심되는 방송

### 폰 인터컴

카메라맨의 폰이 인터컴이 됩니다. **앱 설치 없이** 링크나 QR로 들어와 감독과 말하고, 호출하고, 자기 번호의 탈리와 방송 화면을 봅니다.

<p align="center"><img src="docs/screenshots/3.0.7/intercom-steps-ko.png" width="100%" alt="링크를 열고, 번호를 고르면 카메라맨 화면과 감독 화면이 나옵니다"></p>

<table>
  <tr>
    <td width="25%" align="center">① 링크를 열고 시작</td>
    <td width="25%" align="center">② 내 번호 고르기</td>
    <td width="25%" align="center">③ 카메라맨: 탈리와 말하기</td>
    <td width="25%" align="center">④ 감독: 모두와 말하기</td>
  </tr>
</table>

1. **도구 › 인터컴**에서 번호를 만들고 **인터컴 시작**을 누릅니다.
2. **카메라 모두** 링크를 팀에, **감독** 링크는 감독에게만 보냅니다.
3. 폰에서 **시작**을 누르고 번호를 고르면 바로 말할 수 있습니다.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-mac-ko.png" width="420" alt="맥의 인터컴 창"><br><b>맥의 인터컴 창</b><br>번호마다 듣기, 볼륨, 호출, 말하기. Companion 버튼도 있습니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-director-ko.png" width="420" alt="감독 화면 (태블릿)"><br><b>감독 화면 (태블릿)</b><br>방송 화면을 보면서 번호를 골라 말하고, 호출에 응답합니다.</td>
  </tr>
</table>

**맥에서는 네 단계로 준비합니다.**

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-numbers-ko.png" width="420" alt="① 번호와 역할"><br><b>① 번호와 역할</b><br>번호마다 역할과 이름을 정합니다. 입력에서 한꺼번에 만들 수도 있습니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-tally-ko.png" width="420" alt="② 탈리"><br><b>② 탈리</b><br>번호마다 HongMix, ATEM, TSL 중에 골라 섞어 씁니다. ATEM과 TSL은 가짜 장비로만 시험했습니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-sound-ko.png" width="420" alt="③ 소리와 화면"><br><b>③ 소리와 화면</b><br>마이크와 이어폰을 고르고, 폰으로 보낼 화질을 정합니다. 인터컴 소리는 방송과 녹화에 안 들어갑니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-invite-ko.png" width="420" alt="④ 시작과 초대"><br><b>④ 시작과 초대</b><br>QR을 비추거나 링크를 보냅니다. 사진의 QR은 예시라서 HongMix GitHub로 열립니다.</td>
  </tr>
</table>

**LTE와 5G에서도 됩니다.** 다른 네트워크의 폰은 먼저 바로 연결해 보고, 안 되면 무료 중계 서버를 씁니다. 이때는 소리가 1~2초 늦을 수 있습니다.

<p align="center"><img src="docs/screenshots/3.0.7/intercom-direct-ko.png" width="100%" alt="다른 네트워크의 폰과 직접 연결하기"></p>

> 인터넷이 필요하고 무료 공개 서비스(GitHub Pages, VDO.Ninja, Cloudflare)를 씁니다. 저희가 운영하는 서비스가 아니라서 언제나 된다고 약속할 수 없습니다. 방송 전에 모든 폰으로 시험하세요.

### 방송을 지켜 주는 기능

<p align="center"><img src="docs/screenshots/3.0.7/status-ko.png" width="100%" alt="상태등"></p>

**상태등:** 맨 위 줄의 등 하나가 스트림, 녹화, 소리, 입력, 맥을 살펴보고 할 일을 알려 줍니다.

<p align="center"><img src="docs/screenshots/3.0.7/lock-ko.png" width="100%" alt="방송 잠금"></p>

**방송 잠금:** 켜 두면 녹화·스트림 멈추기 같은 위험한 버튼은 2초 눌러야 됩니다. 컷과 자막은 그대로입니다.

### 녹화와 출력

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/recpause-ko.png" width="420" alt="녹화 일시정지"><br><b>녹화 일시정지</b><br>쉬는 시간은 빼고 한 파일로. <b>REC › 일시정지</b>, 다시 <b>재개</b>.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/omt-ko.png" width="300" alt="OMT 보내기"><br><b>OMT 보내기</b><br><b>외부 출력 추가 › OMT</b>. OMT 라이브러리를 먼저 한 번 설치합니다.</td>
  </tr>
</table>

### 더 안정적인 녹화와 리플레이

녹화, 리플레이, 1시간 딜레이, 송출 4개, 폰 인터컴 2대를 **한꺼번에 켜고 2시간** 돌렸습니다.

| 2시간 동안 | 빠진 그림 |
|---|---|
| 방송 화면과 녹화 | **0장** |
| 리플레이 카메라 3대 (ProRes) | **0장** |
| 1시간 딜레이 | **0장** |

- 리플레이 녹화를 켜는 순간 방송 화면이 몇 장 빠지던 문제를 고쳤습니다.
- 녹화 파일 맨 끝의 아주 짧은 소리까지 남습니다.
- 앱이 비정상 종료된 뒤, 켜 둔 설정대로 녹화와 스트림을 다시 시작합니다(녹화로 확인했고, 스트림은 아직 시험 전). @otiumvisuals 님이 찾아서 고쳐 주셨습니다.

M1 Max 맥북 프로 한 대, 최종 빌드와 거의 같은 빌드의 결과입니다. 최종 빌드는 같은 구성(딜레이만 2분)으로 30분 돌렸고, 여기서도 0장이었습니다.

### 바로 해 보는 체험 프로그램

<p align="center"><img src="docs/screenshots/3.0.7/demo-shows-ko.png" width="100%" alt="바로 해 보는 체험 프로그램"></p>

<b>도움말 › 체험 프로젝트…</b>에서 **뉴스, 토크쇼, 스포츠, 콘서트**를 골라 바로 스위칭해 보세요.

[인터컴](docs/manual/ko/12-web-remote.md) · [녹화와 OMT](docs/manual/ko/09-outputs.md) · [방송 안전](docs/manual/ko/11-on-air-safety.md) · [3.0.7 변경 내역](CHANGELOG.ko.md)

<a id="wanted"></a>

## 🎁 구합니다: 블랙매직 장비 (한국, 상태 안 봄)

HongMix는 한국에서 혼자 만들고 있습니다. DeckLink 코드는 있습니다. **DeckLink가 없습니다.** 😅

| 구하는 물건 | 지금 형편 | 받으면 하는 일 |
|---|---|---|
| **DeckLink** | 코드만 있고 카드는 없음. 악보만 있고 피아노가 없는 상태 | 입력, 출력, 1080i, Fill & Key 시험 |
| **UltraStudio** | 이름은 외웠음 | 맥북에 꽂고 하루 종일 켜 두기 |
| **SDI·HDMI 캡처 카드** | 종류마다 성격이 다르다고 들음 | 하나씩 만나 보고 친해지기 |
| **ATEM 스위처** | 가짜 ATEM을 만들어 시험함. 가짜는 늘 친절함 | 진짜에게 탈리 받아 보기 |
| **HyperDeck** | 시뮬레이터와만 대화 중 | 진짜 데크의 REC 불 켜 보기 |

- **상태:** 먼지 환영, 흠집 환영. 전원만 들어오면 됩니다.
- **사례:** 밤샘 시험, 고친 버그, 그리고 변경 내역에 남는 감사 인사.
- **연락:** [이슈](https://github.com/HongMix/HongMix/issues)에 "서랍에 하나 있어요"라고 남겨 주세요. 주소와 전화번호는 적지 마세요. 모두가 볼 수 있습니다.

반은 농담이니 부담 갖지 마세요. 가지고 계신 장비로 HongMix를 한번 써 보고 <b>[어땠는지 알려 주시는 것](https://github.com/HongMix/HongMix/issues/159)</b>이 가장 큰 선물입니다. 안 됐다는 소식도 반갑습니다.

## 3.0.4: 버튼으로 업데이트

<p align="center"><img src="docs/screenshots/3.0.4/update-ko.png" width="760" alt="지금 업데이트, 받는 중, 설치 준비, 업데이트 완료"></p>

1. **시작 전 점검**을 열고 맨 위의 **지금 업데이트**를 누릅니다. 받는 동안 그대로 쓸 수 있습니다.
2. 준비가 되면 **설치하고 다시 켜기**를 누릅니다. 하던 프로젝트가 다시 열립니다.
3. 문제가 있으면 **되돌리기**를 누릅니다. 새 버전이 켜지지 않으면 이전 버전이 저절로 돌아옵니다.

녹화, 송출, 리플레이 녹화 중에는 받지도 설치하지도 않습니다.

[설명서](docs/manual/ko/11-on-air-safety.md) · [3.0.4 변경 내역](CHANGELOG.ko.md)

## 3.0.3: 리플레이 창

<p align="center"><img src="docs/screenshots/3.0.3/replay-ko.png" width="860" alt="3.0.3 리플레이 창"></p>

1. **소스 고르기**: 카메라 그림 아래 **화면**에서 입력을 고릅니다. 그림을 클릭하면(또는 1–4 키) 선택한 덱의 앵글이 바뀝니다.
2. **소리 고르기**: **소리**에서 그 카메라와 함께 녹화할 소리를 고릅니다. 그대로 두면 카메라 자기 소리입니다. 바꾸면 그때부터 녹화되는 장면에 적용됩니다.
3. **클립 만들기**: **녹화 시작**을 누른 뒤 **SET IN**과 **SET OUT**, 또는 **QUICK 5s / 10s / 20s**를 누릅니다. **A** / **B**로 재생합니다.
4. **IN · OUT 고치기**: 클립의 IN이나 OUT 시각을 더블클릭하고, 시각이나 +2, -1.5 같은 초를 쓴 뒤 **적용**을 누릅니다.

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/camera-sound-ko.png" width="280" alt="카메라마다 소리 고르기"><br><b>카메라마다 소리 고르기</b></td>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/clip-edit-ko.png" width="280" alt="클립의 IN · OUT 고치기"><br><b>클립의 IN · OUT 고치기</b></td>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/pin-tools-ko.png" width="280" alt="아래 바에 도구 고정"><br><b>아래 바에 도구 고정</b></td>
  </tr>
</table>

[리플레이 설명서](docs/manual/ko/10-replay-captions.md#replay-창) · [3.0.3 변경 내역](CHANGELOG.ko.md)

## 3.0.2 새 기능

> **만든 사람이 드리는 글**
>
> 이번 3.0.2에서는 미디어 인코딩 구조를 고치느라 애를 많이 먹었습니다. 바하마, 캐나다, 한국을 오가며 사흘째 밤을 새워 작업했습니다. 솔직히 힘든 부분도 있었지만, 라이브 방송에서 믿고 쓸 수 있도록 끝까지 확인하고 있습니다.
>
> 리플레이 안의 딜레이는 PokerGO의 Doug 덕분에 만들었습니다. Doug은 저의 정말 친한 동료이고, 화면을 정한 시간만큼 늦게 내보내자는 아이디어를 실제로 준 사람입니다. Doug, 고맙습니다.
>
> 보내 주신 PR과 의견에는 최대한 답변을 남기고 있습니다. 답이 늦더라도 너그럽게 기다려 주시면 감사하겠습니다. 좋은 의견을 정중하게 보내 주신 모든 분께 진심으로 감사드립니다.
>
> — 홍승훈

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/delay-deck-ko.png" width="420" alt="딜레이 모드의 리플레이 채널 A"><br><b>리플레이의 딜레이</b><br>리플레이 채널(A / B)을 <b>리플레이</b>에서 <b>딜레이</b>로 바꾸면, 리플레이 녹화를 실시간보다 몇 초, 몇 분, 몇 시간 늦게 같은 Replay A / B 입력으로 내보냅니다. 채널마다 딜레이 시간, <b>멈춤</b>, <b>−10초</b> / <b>+10초</b>, <b>LIVE</b>(방송에 나가는 중이면 먼저 물음), <b>잠금</b>이 따로 있습니다. 딜레이가 다 쌓일 때까지는 검은 화면이고 소리도 없으니 리플레이 녹화를 미리 켜 두세요. 아이디어: PokerGO의 Doug. <a href="docs/manual/ko/10-replay-captions.md#딜레이-302">사용법</a></td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/delay-monitor-ko.png" width="420" alt="두 채널이 보이는 모니터 탭"><br><b>모니터 탭과 한 번에 앵글 바꾸기</b><br><b>모니터</b> 탭에서 두 채널을 한눈에 보고, <b>두 채널에 같은 딜레이 적용</b>으로 함께 맞춥니다. 채널마다 화면 아래에 소스 이름이 붙은 <b>CAM 1–4</b> 버튼이 있어, 한 번 누르면 그 채널의 앵글이 바뀝니다. 리플레이와 딜레이 모드에서 모두 됩니다. 위쪽 [A] / [B]와 1–4 키도 그대로 됩니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/encoding-test-ko.png" width="420" alt="인코딩 테스트"><br><b>인코딩 테스트: 방송 전에 한계를 압니다</b><br>이 맥이 영상을 얼마나 압축할 수 있는지 약 40초 동안 재고, 송출·녹화·리플레이 카메라가 얼마나 쓸지 보여 줍니다. 누른 것이 100%를 넘기게 되면 먼저 묻습니다: <b>취소</b>, <b>그래도 켜기</b>, 도움이 될 때는 <b>HEVC로 켜기</b>. <b>시작 전 점검…</b>에서 엽니다. <a href="docs/manual/ko/09-outputs.md#인코딩-테스트와-한도-경고-302">자세히</a></td>
    <td width="50%" valign="top"><b>빠지거나 멈추면 바로 보입니다</b><br>위쪽 막대의 <b>프레임 빠짐</b>이 어느 출력인지와 할 일을 알려 줍니다. 녹화, MultiCorder, 리플레이가 녹화되어야 하는데 안 되면 <b>REC 멈춤</b>이 뜨고, <b>다른 폴더에 녹화</b>로 이어 갈 수 있습니다. 운영자 화면에만 나오고 Program에는 나오지 않습니다. <a href="docs/manual/ko/11-on-air-safety.md#프레임-빠짐과-녹화-멈춤-알림-302">자세히</a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/cc-record-ko.png" width="420" alt="출력 편집의 숨김 자막 섹션(녹화)"><br><b>스트림과 녹화에 숨김 자막(CC)</b><br>출력마다 <b>숨김 자막(CC) 넣기</b>를 켜면 실시간 자막의 다 말한 문장을 H.264 영상 안에 CEA-608로 넣습니다. 시청자는 플레이어의 CC 버튼으로 켭니다. RTMP / SRT 스트림과 MOV / MP4 / TS 녹화에서 되고, 원문과 번역 중에 고르며, Program에 화면 자막이 없어도 나갑니다. 기본은 꺼짐. basvcds 님이 요청해 주셨습니다 (#143).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/cc-korean-warning-ko.png" width="420" alt="한국어는 CEA-608로 보낼 수 없다는 경고"><br><b>보낼 수 없는 언어는 미리 알려 줌</b><br>CEA-608은 영어와 서유럽 글자만 담습니다. 한국어·일본어·중국어·키릴 문자 음성이면 출력에서 이를 알리고, 번역을 보내라고 안내합니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/macro-panel-ko.png" width="420" alt="매크로 패널"><br><b>매크로 패널: 나만의 버튼판</b><br>HongMix 안의 Stream Deck 같은 버튼판을 직접 만듭니다. 버튼 하나로 여러 동작을 실행하고, 탤리에 맞춰 불이 켜지고, 실시간 값도 보여 줍니다. REC와 STREAM은 길게 눌러야만 멈춥니다. <b>@otiumvisuals</b> 님이 만들어 주셨습니다 (#158).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/browser-nav-ko.png" width="420" alt="Preview 제목 줄의 뒤로, 앞으로, 새로 고침"><br><b>웹 페이지 뒤로·앞으로·새로 고침</b><br>Web Browser 입력이 Preview나 Program에 있으면 제목 줄에 나옵니다. 내보내는 화면에는 나오지 않습니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/vptz-surface-ko.png" width="420" alt="가상 PTZ 입력의 PTZ Control: 조이스틱, 줌 페이더, 속도·부드럽게 노브, 프리셋"><br><b>PTZ Control에서 가상 PTZ</b><br>가상 PTZ 입력도 PTZ 카메라와 같은 조종판을 씁니다(포커스 제외): 조이스틱과 홈, 줌 페이더, <b>속도</b>·<b>부드럽게</b>(입력마다 저장), 프리셋 1–8, W A S D · Q E 키. angeloruggieri 님 감사합니다 (#150).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/tool-bar-ko.png" width="420" alt="도구 버튼이 고정된 아래 막대"><br><b>아래 막대의 도구 버튼</b><br>옵션(<b>⋯ 도구 › 사용한 도구를 아래 바에 표시</b>, 기본 꺼짐): 연 도구가 버튼으로 남고, 오른쪽 클릭 › <b>바에서 제거</b>로 뺍니다. 창이 좁으면 아이콘으로 바뀝니다. otiumvisuals 님 감사합니다 (#147).</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/features-hint-ko.png" width="420" alt="시작 창의 기능 켜기 첫 실행 안내"><br><b>처음 실행할 때 기능 켜기 안내</b><br>맨 처음 한 번만 시작 창이 <b>기능 켜기…</b>를 가리키고, 그 뒤로는 나오지 않습니다. <b>설정 › 일반 › [새로 만들기] 후 기능 켜기 창 열기</b>(기본 꺼짐)를 켜면 새 프로젝트마다 그 창이 열립니다 (#142).</td>
    <td width="50%" valign="top"><b>탤리와 Companion</b><br><b>탤리</b>는 그 카메라로 가는 전환이 시작될 때 바로 빨강이 됩니다. 전에는 끝날 때까지 초록이었습니다. <b>HongMix Companion 모듈 0.7.0</b>에는 딜레이, 알림, 자막, 가상 PTZ 조작이 들어 있습니다. <b>Companion 5.1 이상</b>이 필요하고, HongMix와 같은 맥에서 Companion을 쓰면 꼭 이 버전이어야 합니다. <a href="docs/manual/ko/13-external-control.md">외부 제어</a></td>
  </tr>
</table>

3.0.2에는 이것도 있습니다: 정한 비트레이트를 제대로 채우는 녹화 · 새 녹화는 **MP4** · 리플레이가 디스크에 **30 GB**를 남겨 둠 · **원격 게스트 리턴 피드 하드웨어 H.264**(옵션, 실험, #144) · 가상 복사본을 거치는 MultiLayout **방송에 나갈 때 애니메이션**(#145) · 시계 안쪽 타이머 단순화(#146) · 설정 › MIDI의 X-Touch 네트워크 연결 안내(#148) · 화면 배율 80%에서 입력 타일 클릭 수정(#149). otiumvisuals, basvcds, angeloruggieri 님 감사합니다. 바뀐 것 전부: [CHANGELOG.ko.md](CHANGELOG.ko.md).

> [!IMPORTANT]
> **업데이트 전에:** 프로그램 포맷을 바꾸면 다음 리플레이 녹화 때 예전 리플레이 영상이 지워집니다. 브라우저 주소창이나 즐겨찾기로 보내는 명령은 허용하기 전에는 막혀 있습니다. 딜레이를 쓰는 프로젝트를 3.0.1에서 열지 마세요. 실시간 화면이 그대로 나갑니다.
>
> **녹화나 송출 중에는 아이패드를 맥의 화면(Sidecar)으로 쓰지 마세요.** 프레임이 빠질 수 있습니다. 유선 모니터를 쓰세요. 아이패드의 브라우저로 웹 리모트를 쓰는 것은 괜찮습니다.

### 얼마나 시험했나요

12월 21일부터 기록한 시험만 **200번이 넘고, 합쳐서 약 30시간**입니다. 문제가 나온 시험도 많았고, 고친 뒤 다시 시험했습니다. 아래는 게시하는 빌드(299)의 결과입니다. 맥은 M1 Max 맥북 프로 한 대, 포맷은 1080p59.94입니다.

| 시험 | 결과 |
|---|---|
| 1시간 종합: 웹캠 2대, 송출 2개(1080p + 720p), 녹화 3개, 리플레이, 30분에서 40분으로 바꾼 딜레이 2개를 한꺼번에 | 파일 5개마다 약 21만 5,800프레임, **빠진 프레임 0** |
| 출력 크기마다 소리와 화면 맞춤 (59.94, 50, 29.97, 25fps) | 1 ms 이내 |
| 매크로 패널 (한국어, 영어) | 각각 29개 중 29개 통과 |
| SRT 48 Mb/s로 받기 | 8,175프레임, 빠짐·반복·건너뜀 0 |
| 앱 10번 켜기 | 10번 모두 빠진 프레임 0 |
| Companion 5.2.0과 모듈 0.7.0 | 49개 중 49개 통과. 버튼을 무작위로 약 2,800번 눌러 멈춤 없음, 프레임 1개가 한 번 빠짐 |
| 다른 컴퓨터에서 접속과 비밀번호 | 7개 중 7개 통과 |

**솔직하게:** 최종 빌드의 1시간 종합 시험은 한 번 했습니다. 이전 빌드에서는 이 시험에서 프로그램 프레임 4개가 빠진 적이 있고, 원인은 아직 확정하지 못했습니다. 다른 이전 빌드에서는 화면으로 쓰던 아이패드가 끊겼다 다시 붙는 순간 16개가 빠졌습니다. 그래서 위에서 아이패드를 쓰지 말라고 했습니다. 다른 맥, DeckLink 실제 출력, 40분보다 긴 딜레이는 시험하지 못했습니다. 중요한 방송 전에는 쓰시는 맥에서 먼저 시험해 보시고, 이상한 점은 [Issues](https://github.com/HongMix/HongMix/issues)로 알려 주세요.

## 기존 기능도 그대로 있습니다

<p align="center">
  <img src="docs/screenshots/3.0.0/vptz-demo-ko.gif" width="100%" alt="가상 PTZ 데모"><br>
  <sub>가상 PTZ: 카메라 1대에서 진행자·게스트 샷을 잘라 내고 사람을 따라갑니다 (영상: Artem Podrez / Pexels)</sub>
</p>

<table>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/titles-import-report-ko.png" width="100%" alt="H 타이틀 가져오기"><br><b>H 타이틀</b><br><sub>PSD·AI·Lottie·AE 파일을 끌어 놓으면 방송용 타이틀</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/start-recent-ko.png" width="60%" alt="최근 프로젝트"><br><b>최근 프로젝트</b><br><sub>시작 창에서 썸네일 보고 바로 열기</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/ptz-joystick-ko.png" width="100%" alt="가상 PTZ 조이스틱"><br><b>가상 PTZ 조이스틱</b><br><sub>가상 카메라도 조이스틱·프리셋으로</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/features-ko.png" width="100%" alt="기능 켜기"><br><b>기능 켜기 (⌘N)</b><br><sub>쓸 기능만 켜고 바로 열기. 방송 중엔 잠금</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/new-project-ask-ko.png" width="100%" alt="새 프로젝트 확인"><br><b>새 프로젝트는 먼저 묻기</b><br><sub>Enter = 취소라서 실수로 안 지워짐</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/restore-session-ko.png" width="100%" alt="이전 세션 되살리기"><br><b>이전 세션 되살리기</b><br><sub>시작 창에서 자동 백업 3개 중 골라 복구</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/update-badge-ko.png" width="100%" alt="업데이트 표시"><br><b>업데이트 표시</b><br><sub>위쪽 막대에 새 버전 알림 (옵션, 기본 꺼짐)</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/new-button-ko.png" width="100%" alt="새로 만들기 버튼"></td>
    <td width="33%"></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-vptz-ko.png" width="100%" alt="가상 PTZ"><br><b>가상 PTZ</b><br><sub>카메라 1대로 여러 샷, 사람 자동 추적</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ai-background.png" width="100%" alt="AI 배경 제거"><br><b>AI 배경 제거</b><br><sub>그린스크린 없이 사람만 남김</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-captions-ko.png" width="100%" alt="실시간 AI 자막 · 번역"><br><b>실시간 AI 자막 · 번역</b><br><sub>Mac 안에서 음성 인식, 37개 언어</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-test-signal-ko.png" width="100%" alt="립싱크 측정"><br><b>립싱크 측정</b><br><sub>테스트 신호로 A/V 어긋남을 프레임 단위로</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-scopes-ko.png" width="100%" alt="웨이브폼 · 스코프"><br><b>웨이브폼 · 스코프</b><br><sub>웨이브폼, 퍼레이드, 벡터스코프, 히스토그램</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ccu-controls-ko.png" width="100%" alt="카메라 컨트롤 (CCU)"><br><b>카메라 컨트롤 (CCU)</b><br><sub>RCP처럼 색·노출 조정</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-me2-controls-ko.png" width="100%" alt="ME 2"><br><b>ME 2</b><br><sub>두 번째 M/E 뱅크</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-title-desk-take-bar-ko.png" width="100%" alt="H 타이틀 데스크"><br><b>H 타이틀 데스크</b><br><sub>데이터 타이틀 TAKE / NEXT</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ar-follow.gif" width="100%" alt="AR 따라가기"><br><b>AR 따라가기</b><br><sub>그래픽이 사람을 따라감</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-lipsync-audio-ko.png" width="100%" alt="NDI · OMT · SRT 립싱크"><br><b>NDI · OMT · SRT 립싱크</b><br><sub>입력별 지연, 끊김 메우기</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-replay-ko.png" width="100%" alt="인스턴트 리플레이"><br><b>인스턴트 리플레이</b><br><sub>리플레이 → Program 전환</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-toolviewer-ko.png" width="100%" alt="ToolViewer"><br><b>ToolViewer</b><br><sub>도구 4개를 한 화면에</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-ko.png" width="100%" alt="MultiView"><br>
  <sub>멀티뷰: 카메라, 웨이브폼 · RGB 퍼레이드 · 벡터스코프 · 히스토그램, 오디오 미터를 한 화면에 (영상: Pexels)</sub>
</p>

<p align="center">
  <img src="docs/screenshots/3.0.0/main-ko.png" alt="HongMix 메인 스위처: 입력, Preview, Program, 전환, 오디오 믹서" width="100%">
</p>

- ✔ **들어오고 나가는 길은 거의 다:** SRT, RTMP, NDI® 6, DeckLink, USB 캡처, 웹 페이지, 파일·슬라이드. 무료 설치 파일 하나에
- ✔ **방송 포맷:** DeckLink·NDI로 1080i50 / 59.94 / 60, 출력마다 다른 해상도·주사 방식·프레임레이트
- ✔ **블랙매직 장비 여러 대:** HyperDeck·Videohub 여러 대, X-Touch / Mackie Control 모터 페이더
- ✔ **"방송은 안 끊긴다"가 기준:** 송출 전 점검, 사고 블랙박스, 먹통 감지, 충돌 자동 복구(Backstage)
- ✔ **감으로 말고 숫자로:** 내장 테스트 신호로 어느 경로든 A/V 어긋남과 좌우 채널을 프레임 단위로 확인
- ✔ **손에 익은 그대로:** 익숙한 스위처 화면·단축키, HTTP / TCP API와 전용 Companion 모듈

## 이런 것도 됩니다

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/addinput-ko.png" width="420" alt="입력 추가 목록"><br><b>어떤 소스든 한 목록에서</b><br>카메라·USB/UVC 캡처, SRT 콜러·리스너·랑데부(RTT·손실·권장 지연을 실시간 표시), 푸시를 받는 RTMP 서버, NDI® 6, DeckLink, OMT, 소리 나는 Chromium 브라우저, 화면 캡처, PDF, 오피스 없이 PowerPoint·Keynote. 송출 중 신호가 끊기면 <b>백업 입력</b>이 대신 나가고, 돌아오면 되돌립니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/multiview-ko.png" width="420" alt="스코프·미터 칸이 있는 MultiView 편집기"><br><b>MultiView 안에 스코프와 미터</b><br>MultiView 칸 하나하나를 Program·Preview·입력의 웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램으로, 또는 Master·모든 버스·소리 있는 모든 입력의 오디오 미터 벽으로 바꿉니다(−18 dBFS부터 노랑, −6부터 빨강). MultiView가 모니터·Output 2–4·NDI·녹화로 나가면 스코프도 함께 나갑니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/outputformat-ko.png" width="420" alt="NDI 출력의 출력별 포맷"><br><b>쇼는 하나, 포맷은 출력마다</b><br>1080p50으로 운영하면서 DeckLink 카드로는 1080i50, NDI로는 1080p25를 동시에 내보냅니다. 크기 변환은 GPU로, 59.94→29.97·50→25 같은 깔끔한 비율은 그렇다고 표시하고 저더가 생길 변환은 미리 경고합니다. DeckLink는 카드가 실제로 지원하는 모드만 보여 줍니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.8.8/01-test-signal-ko.png" width="420" alt="L 상자가 켜진 테스트 신호"><br><b>A/V 싱크와 좌우를 프레임 단위로</b><br>입력 추가 › Test Signal: SMPTE 컬러바, 스윕 바, 프레임 단위 카운트다운. 바가 왼쪽 끝에 닿으면 왼쪽 채널만 삑, <b>L</b> 상자가 켜지고 화면이 번쩍입니다. 받는 쪽에서 번쩍과 삑 사이의 차이가 곧 그 경로의 A/V 어긋남입니다. 녹화든, 송출이든, 행사장 모니터든.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/audiomixer-window-ko.png" width="420" alt="오디오 믹서 창"><br><b>볼륨 슬라이더가 아니라 진짜 믹서</b><br>Master + 버스 A~G와 버스별 센드 레벨(IEM·송출용 믹스), 지연 없는 노이즈 감소, 게이트, 컴프, 실시간 스펙트럼 위에서 끌어 맞추는 파라메트릭 EQ, 자동 더킹, EBU R128 LUFS. X-Touch를 꽂으면 모터 페이더가 움직이고 스크리블 스트립에 이름과 탤리 색이 뜹니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/encoding-ko.png" width="420" alt="CBR 인코딩의 SRT 송출 출력"><br><b>사고를 전제로 한 송출</b><br>RTMP·SRT 목적지 여러 개, H.264·HEVC, CBR·VBR, 플랫폼 권장값, 백업 서버로 <b>이중 경로</b>, 현장으로 돌려보내는 SRT <b>리턴 피드</b>. 최대 6시간 방송 딜레이와 빨간 <b>DUMP</b> 한 번으로 실시간 복귀. 가로 방송 옆에 9:16·1:1 세로 송출을 동시에, 크롭 위치는 생방송 중에도 옮깁니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/replay-ko.png" width="420" alt="인스턴트 리플레이 창"><br><b>SNS까지 생각한 리플레이</b><br>리플레이 소스 최대 4개, 마크, 슬로 모션과 선택형 AI 슬로 모션, 16:9·9:16·1:1로 바로 내보내기. 녹화는 디스크가 차면 다른 디스크로 이어 쓰고, 두 번째 디스크에 백업을 남기고, 버스마다 따로 오디오 트랙을 만들 수 있습니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/hyperdeck-ko.png" width="420" alt="HyperDeck 창"><br><b>블랙매직 데크와 라우터를 한 앱에서</b><br>HyperDeck(포트 9993)과 Videohub(포트 9990)를 필요한 만큼 추가합니다. 데크에 연결한 입력 타일에는 데크 이름, 지금 클립, 남은 시간, REC / ⏮ / ▶⏸ / ⏭가 뜨고, Program에 오르면 재생합니다. HyperDeck·Videohub API마다 <code>Device=</code>로 장비를 고릅니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/ptz-window-ko.png" width="420" alt="PTZ 조작 창"><br><b>사람을 따라가는 PTZ 카메라</b><br>VISCA over IP(Sony, UDP 52381), VISCA TCP(PTZOptics, 5678), VISCA UDP(1259), NDI PTZ. 프리셋과 조이스틱. <b>추적</b>을 누르면 맥 안의 Vision으로 화면 가운데에 가까운 사람을 따라가고, 줌으로 크기를 맞추거나 팬·틸트를 잠글 수 있습니다. 조이스틱·프리셋·홈을 건드리는 순간 멈춥니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/restoring-ko.png" width="420" alt="쇼를 되살리는 중인 복구 배너"><br><b>앱이 죽어도 2초면 다시</b><br>Backstage 충돌 안전망을 켜 두면 충돌 뒤 HongMix가 스스로 다시 켜지고(<code>kill -9</code> 뒤 약 2초 실측), 사회자 링크는 한 번도 끊기지 않습니다. <b>이어가기</b>를 켜면 송출, 녹화(새 파일), NDI·DeckLink 출력, MultiCorder, 오버레이, 영상 재생 위치까지 되살립니다. 선택형 먹통 감지는 창과 그림이 모두 10–30초 멈추면 다시 켭니다.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/healthbanner-ko.png" width="420" alt="위쪽 바의 시스템 건강 배너"><br><b>쇼만이 아니라 맥까지 지켜봅니다</b><br>실행할 때 시작 전 점검(부하·배터리·발열·네트워크), 온에어 전에 송출 전 점검(출력·백업·SRT 품질·디스크·무음·클리핑). macOS 위젯이 창을 멈추게 하면 배너가 원인을 알려 주고, 맥 정리는 위젯 도우미만 다시 띄웁니다. 사고 블랙박스는 드롭·끊김마다 앞뒤 약 10초 Program 화면과 SRT 판정을 남깁니다.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/remote-ko.png" width="420" alt="원격 제어 설정"><br><b>무엇으로든 조작</b><br>HTTP 8088 / TCP 8099 API와 HongMix Companion 모듈로 Stream Deck을 바로 연결합니다. MIDI 학습과 LED 탤리. 휴대폰에는 웹 리모트, 빨강·초록 탤리 화면, 무대 타이머·메시지용 사회자 화면, 음향 감독용 믹서 화면, 편집자가 영상을 올리는 Video Cue 받은 편지함. 페이지마다 따로 켜고 끄고 키를 바꿉니다.</td>
  </tr>
</table>

<details>
<summary><b>화면 더 보기</b></summary>

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videosettings-ko.png" width="420" alt="프레임레이트 설명과 주사 방식이 있는 비디오 설정"><br>설정 › 비디오: 설명이 붙은 프레임레이트와 주사 방식(p / i)</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/cellpopup-ko.png" width="420" alt="MultiView 칸 팝업"><br>MultiView 칸 팝업: 칸마다 소스·스코프·미터 선택</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/blackmagic-ko.png" width="420" alt="블랙매직 장비 설정"><br>설정 › 블랙매직: HyperDeck·Videohub 여러 대</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videohub-ko.png" width="420" alt="Videohub 라우터 창"><br>Videohub 라우팅, 라우터마다 탭</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/talentcue-ko.png" width="420" alt="Talent Cue 창"><br>Talent Cue: 무대 타이머와 출연자 메시지</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videocue-ko.png" width="420" alt="Video Cue 창"><br>Video Cue: GO / STOP / PANIC 큐 목록</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/multilayouts-ko.png" width="420" alt="MultiLayouts 창"><br>MultiLayouts: 8칸 장면과 움직이는 장면 전환</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/rundown-window-ko.png" width="420" alt="런다운 창"><br>런다운 / 큐시트</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/datasources-ko.png" width="420" alt="데이터 소스 창"><br>데이터 소스: Excel, JSON, XML/RSS, 텍스트, Google 시트</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/scopes-window-ko.png" width="420" alt="스코프 창"><br>스코프 창: 웨이브폼·퍼레이드·벡터스코프·히스토그램</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/cleanup-ko.png" width="420" alt="맥 정리 패널"><br>맥 정리: 화면을 멈추게 하는 위젯 도우미를 찾아 다시 띄우기</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/done-ko.png" width="420" alt="복구 완료 배너"><br>쇼가 돌아온 뒤의 복구 배너</td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><img src="docs/screenshots/2.9.0/topbar-ko.png" width="100%" alt="위쪽 바"><br>위쪽 바</td>
  </tr>
</table>

</details>

## 들어 있는 기능

| 구분 | 기능 |
|---|---|
| **입력** | 카메라·캡처카드(FaceTime, 아이폰 연속성, USB HDMI), **SRT**, **RTMP** 수신, URL/UDP/HLS, **NDI®**, **Blackmagic DeckLink**, **OMT**(외부 libomt), 미디어·**List**, 이미지/PDF/슬라이드, 타이틀, **시계**, **테스트 신호**(컬러바, 스윕·플래시 A/V 싱크, 카운트다운), 화면·창 캡처, **웹 브라우저**(소리 포함), 오디오 장치, **원격 게스트**(VDO.Ninja, 대기실, 무대·대기실 그룹, 기본 꺼짐), 가상 입력, 신호 끊김 시 백업 입력, 입력별 **방송 금지** |
| **스위칭** | Cut, 전환 4슬롯, T‑바, 스팅어, **오버레이 8채널**, FTB, **트리거**, **런다운(큐시트)**, 스케줄러, 스크립트, Quick Play, Video Cue 목록·그룹, MultiLayout 장면, **ME 2**(Master Overlay가 있는 두 번째 믹스/이펙트, 기본 꺼짐) |
| **화면·타이틀** | Metal GPU 합성, **레이어**(2·4·9·16분할, PIP), MultiLayouts, 색 보정, 크로마키, AI 배경 제거, AI 업스케일, **3D LUT(.cube)**, 출력 회전·반전, **스코프**(창·MultiView 칸), 타이틀, **스코어보드**(점수·피리어드·게임 시계), 데이터 소스 티커, **H 타이틀 데스크**(TAKE / OUT / NEXT), **데이터 연결 타이틀**, **vMix GT 타이틀 가져오기**(실험) |
| **오디오** | Master + 버스 A~G, 입력별 버스 레벨, 버스 이름·색, 입력용 노이즈 감소, **상세 파라메트릭 EQ·실시간 스펙트럼**, 컴프·게이트·딜레이, 실험적 **Audio Unit 효과**, **자동 더킹**, EBU R128 **LUFS**, 인터페이스 채널별 입력, **Mackie Control·X-Touch** 모터 페이더·스크리블, 헤드폰 모니터, **MultiView 오디오 미터** |
| **출력** | 출력별 소스·오버레이 선택, RTMP·SRT(**이중 경로**, **리턴 피드**), 플랫폼 권장값, **9:16·1:1 리프레임**, 해상도·절반 fps·**멀티트랙 오디오** 녹화, **숨김 자막**(CEA-608, H.264), **방송 딜레이 + DUMP**, MultiCorder, NDI/OMT/DeckLink **출력별 포맷**(크기·p/i·레이트, OMT는 프로그레시브), **인터레이스 출력**(1080i50/59.94/60, 576i50, 480i59.94), Output 2–4를 따라가는 **Aux** 출력, MultiView·Talent·디스플레이 창, 독립 캔버스 크기·프레임레이트 |
| **인터컴·방송 안전** | 폰 인터컴(말하기·호출·탈리·방송 화면, ATEM·TSL 탈리 읽기), 녹화 일시정지, 상태등, 방송 잠금 |
| **PTZ** | VISCA over IP(Sony), VISCA TCP(PTZOptics), VISCA UDP, NDI PTZ, 가상 PTZ 입력. 프리셋, 조이스틱, 맥 안 Vision으로 **사람 추적**(크기 유지, 팬·틸트 잠금), 컨트롤 서피스 모양 |
| **카메라 컨트롤** | RCP 같은 **CCU** 패널(Blackmagic, VISCA·소니 FR7 / BRC 페인트, 파나소닉 AW, 캐논 PTZ), 카메라 월, HongMix 보정. **가상 PTZ**: 카메라 한 대 화면에서 입력 여러 개, 사람 A–D 따라가기 |
| **운영 도구** | 시작 전·송출 전 점검, **인코딩 테스트**, **프레임 빠짐**·**REC 멈춤** 알림, USB 속도 경고, SRT 상황판, 사고 블랙박스, 비밀값을 가리는 앱 로그, 세션 백업 3개, **먹통 감지·방송 자동 복구**(Backstage), 맥 정리·시스템 건강 배너, 저장 공간·녹화 파일 정리, 실시간 자막·번역, 채널별 **딜레이**가 있는 Replay, 데이터 소스, Video Cue, Talent Cue, 텔레프롬프터, **TEST SIGNAL 경고가 붙는 테스트 신호** |
| **제어** | HTTP 8088 / TCP 8099 API, HongMix Companion 모듈(Companion 5.1 이상)·`/companion.json`, 휴대폰 탤리, 웹 리모트, 보호된 Video Cue·Audio Mixer·Talent 링크, **한 화면 웹 서버 제어·자체 점검**, 웹페이지별 스위치, 사회자 전체 화면, **37개 자막 언어**, **접근 제어**(로컬/네트워크/링크만, IP 제한·비밀번호, 이 맥의 웹페이지용 `X-HongMix-Key`는 선택), MIDI, Videohub·HyperDeck(여러 대), Remote Studio |
| **언어** | 한국어 / English / Nederlands / Français / Español / Polski / हिन्दी (설정에서 바로 전환) |

<details>
<summary><b>기능 안내</b>: 기능마다 무엇을 하는지, 어디에 있는지, 한계는 무엇인지</summary>

**입력**
- **카메라·캡처카드**(입력 추가 › Camera, ⌘I): 내장·연속성 카메라와 UVC 캡처 장치. **Auto** 형식은 프로젝트 프레임레이트에 맞추고, 카메라와 오디오 장치를 자동으로 짝지을 수 있습니다.
- **파일**: 영상, 이미지, 사진 폴더, PDF를 입력 영역에 끌어 놓습니다. 여러 영상을 Option을 누른 채 놓으면 **List** 입력 하나가 됩니다. MP4, MOV(알파 있는 ProRes 4444 포함), MXF, TS, MKV, AVI, MP3, WAV. PowerPoint·Keynote·ODP 슬라이드는 Quick Look으로 변환합니다(오피스 불필요, 애니메이션은 빠짐).
- **SRT / RTMP / URL**: SRT 콜러·리스너·랑데부(암호, Stream ID), 푸시를 받는 RTMP 서버, RTMP / HLS / HTTP / RTSP / UDP / TCP 주소. 최근·저장한 SRT 연결 목록, 연결 중에는 RTT·손실과 권장 지연을 보여 주고 **권장값 넣기**로 바로 적용합니다.
- **NDI®**(NDI 6 런타임 내장): 저대역폭 모드, 다른 서브넷용 추가 검색 IP. 수신 장비가 HongMix를 찾는데 화면이 검으면 **설정 › 네트워크 › NDI 연결 방식**에서 **TCP만**을 고릅니다(기본은 자동 선택, 다음에 켤 때부터 적용, 내 NDI 설정 파일은 바꾸지 않음). **OMT**는 라이브러리 두 개를 직접 설치해야 합니다(“추가 설치” 참고).
- **화면·창 캡처**: 앱 소리나 시스템 소리, 마우스 포인터 포함. 화면 및 시스템 오디오 녹음 권한이 필요합니다.
- **웹 브라우저**: 내장 Chromium, 소리와 투명 배경 지원. 모니터에서 페이지를 바로 클릭하고 입력할 수 있습니다.
- **색·시계·테스트 신호**: 컬러바, 단색, 투명. 시계·카운트다운·스톱워치·스튜디오 시계는 기본으로 **방송 금지**(MultiView와 모니터에만 표시). **테스트 신호**(컬러바, 스윕·플래시 A/V 싱크와 L/R, 카운트다운).
- **오디오 입력**: 인터페이스의 스테레오 쌍이나 모노 채널을 고르거나, 채널마다 입력을 하나씩 추가합니다. 다른 샘플레이트는 48 kHz로 바꿉니다.
- **가상 입력**: 다른 입력과 같은 화면을 다시 디코딩하지 않고 쓰면서 위치·자르기·레이어는 따로 둡니다.
- **원격 게스트**(기본 꺼짐): 게스트가 링크로 VDO.Ninja에 들어와 대기실에서 기다리고, 게스트 입력에 올립니다. 그룹으로 무대와 대기실을 나눌 수 있습니다. 인터넷이 필요합니다.
- **신호 끊김 대비**: 라이브 입력마다 끊겼을 때 보여 줄 화면과 **백업 입력**을 정합니다. 송출 중 끊기면 백업으로 바꾸고 신호가 돌아오면 되돌립니다.

**스위칭**
- **PREVIEW**에서 준비하고 **CUT**(Space), **AUTO**, **Quick Play**(Return), T‑바로 **PROGRAM**에 보냅니다. 전환 슬롯 4개, 각 0–5초, **⌥1–4**로 바로 실행.
- **스팅어**는 미디어 입력을 컷 지점과 함께 한 번 재생합니다. **FTB**는 화면과 소리를 함께 줄입니다.
- **오버레이 1–8**: 타일의 1–8을 누르면 Program 위에 올라갑니다(하단 자막, 로고, PIP). 채널별 효과·시간·PIP 위치는 도구 › 오버레이 설정.
- **트리거**: 입력이 Program·오버레이에 오르내릴 때, 재생이 끝날 때, 카운트다운이 0일 때 함수를 실행합니다(지연 가능).
- **런다운 / 큐시트**, **스케줄러**(정한 시각·요일에 함수 실행), **스크립트**(한 줄에 API 함수 하나와 `Sleep`).
- **Video Cue**: 그룹, 페이드, 시작·끝 지점, 끝난 뒤 동작이 있는 큐 목록과 **GO / STOP / PANIC**. 출력 여러 개, 출력별 프레임, 배경, 테스트 카드, 보호된 휴대폰 링크. **GO는 미디어 검사를 기다리지 않습니다.**
- **MultiLayouts**: 장면마다 최대 8칸, 날아오기·커지기·페이드·컷으로 장면 전환, **TAKE**로 준비한 장면을 송출.
- **스코어보드**: 점수·피리어드·게임 시계가 있는 스코어보드 타이틀. 모듈 열이나 `Scoreboard*` API로 조작합니다.
- 단축키는 익숙한 스위처 키이고 설정 › 단축키에서 바꿀 수 있습니다.

**화면**
- **위치** 편집: 화면에서 끌어 옮기고 크기·자르기, 픽셀 값 입력, 맞춤·채우기·늘이기, 가로·세로 따로 확대.
- **레이어**: 입력마다 최대 10개. 2·3·4·9·16분할, 1+3, 1+5, PIP 템플릿, 자동 배정, 간격, 테두리, 정렬·균등 배치, 자석 맞춤, 자르기, 잠금, 배치 프리셋.
- **색 보정**: 노출, 대비, 하이라이트, 그림자, 색온도, 틴트, 채도, 색조, 리프트·감마·게인. Log 카메라용 **3D LUT**(`.cube`, 0–100%).
- **키**: 기본·고급 크로마키와 **AI 배경 제거**(투명·블러·이미지 배경). 1080p59.94 시험 기준 한계: 키를 켠 HD 4개 또는 4K 2개.
- **AI 업스케일**: 저해상도 소스 확대(macOS 26 이상). 입력이 Program·Preview·송출 중 레이어에 있을 때만 작동합니다.
- **캔버스**: UHD 픽셀 수 이내의 아무 크기, 1–120 fps. 세로 9:16은 실험 기능. 출력마다 회전·반전.
- **스코프**: 웨이브폼, RGB 퍼레이드, 벡터스코프, 히스토그램을 별도 창(<b>+</b>로 추가)과 2.8.7부터 MultiView 칸에서.

**오디오**
- **Master와 버스 A~G**. <b>M / A / B …</b>로 입력을 Master와 버스에 보내고, Solo는 헤드폰으로, **Audio Auto**는 화면을 따라갑니다.
- **버스별 레벨**: 믹서 위에서 버스를 고르면 입력 페이더가 그 버스로 가는 레벨만 바꿉니다(IEM·송출용 믹스). 버스 이름·색.
- **채널 FX**: 노이즈 감소(입력만, 3–24 dB, 지연 없음), 게이트, EQ, 컴프. **상세 EQ**는 커브와 실시간 스펙트럼. 게인 최대 +24 dB.
- **자동 더킹**(사회자 마이크가 말하면 음악을 줄임, 기본 −15 dB), **LUFS** 미터.
- **Audio Unit 효과**(실험, 기본 꺼짐): Apple 내장 효과와 직접 설치한 AU 효과를 별도 프로세스에서 실행합니다. 느리거나 멈춘 플러그인은 건너뜁니다. VST·VST3는 지원하지 않습니다.
- **X-Touch / Mackie Control**: 모터 페이더가 입력 채널과 Master를 따르고, 스크리블에 이름·번호·탤리 색, MUTE·SOLO·SELECT·REC LED, 뱅크 이동(설정 › MIDI).
- **믹서 공유**: 보호된 링크로 음향 감독이 휴대폰·노트북에서 페이더·미터·뮤트·솔로·버스 키를 씁니다.

**출력**
- **녹화(REC)**: MP4·MOV·MPEG-TS, H.264·HEVC·ProRes 422. 더 작은 해상도나 절반 프레임레이트, N분마다 새 파일, 두 번째 디스크 백업 녹화, 디스크가 차면 다른 디스크로 이어 쓰기, 버스를 별도 오디오 트랙으로, **디스크 속도 테스트**. 새 녹화는 따로 바꾸지 않으면 MP4입니다. 진행 중인 녹화·송출을 멈출 때는 먼저 묻습니다.
- **송출(STREAM)**: RTMP·SRT 목적지 여러 개, H.264·HEVC, VBR·CBR, 플랫폼 권장값, 백업 서버로 **이중 경로**, **방송 딜레이**(5초–6시간)와 **DUMP**, **9:16·1:1 리프레임** 송출(자르기·블러·검정 채움, 크롭 위치 실시간 조정). 송출 모니터는 비트레이트, 드롭, SRT RTT·손실, 재연결을 보여 줍니다. **리턴 피드**는 Program을 SRT 리스너로 현장에 돌려보냅니다.
- **EXTERNAL**: NDI·DeckLink 출력, Fill & Key 선택. 출력마다 Program, Preview, MultiView, Output 2–4, 입력 하나를 고르고 오버레이를 뺄 수 있습니다. 2.8.9부터 출력마다 해상도·p/i·프레임레이트를 따로 정할 수 있고, 프로젝트를 인터레이스(1080i, 576i, NDI의 NTSC 480i)로 낼 수 있습니다.
- **DISPLAY·출력 창·MultiView**: 모니터별 소스, **모니터 번호 표시**, 7가지 MultiView 배치, 라벨, 스코프 칸, 오디오 미터. 부하가 크면 Program보다 MultiView가 먼저 프레임레이트를 낮춥니다.
- **Aux**: “Output N (Aux)”로 정한 출력·모니터는 Output 2–4를 따라갑니다. Output N의 소스를 바꾸면 같이 바뀝니다.
- **MultiCorder**: 고른 입력을 각각 따로 녹화합니다(새 프로젝트는 HEVC + MP4).
- **Remote Studio**: HongMix 두 대를 SRT로 잇고 서로 믹스마이너스를 보냅니다.

**운영 도구와 안전**
- 실행할 때 **시작 전 점검**(맥 부하, 배터리, 발열, 네트워크, 선택 속도 측정)과 쇼를 점검하는 **송출 전 점검**(출력, 백업, SRT 품질, 디스크, 무음, 클리핑)을 초록·노랑·빨강으로.
- **방해 금지 모드**: 열 때 켜고 끝낼 때 끄기, 위쪽 버튼.
- **인코딩 테스트**(시작 전 점검… › **열기**): 이 맥이 얼마나 압축할 수 있는지, 계획한 방송이 얼마나 쓸지 보여 줍니다. 100%를 넘기 전 질문은 마우스로 누를 때만 나오고, 단축키·API·Companion은 바로 시작합니다.
- **종료하기 전에 묻기**: 녹화, 송출, 모니터·LED 월 출력, Remote Studio가 켜져 있거나 끄면 지워질 리플레이 영상이 있으면 먼저 묻습니다. Return과 Space는 취소입니다.
- **사고 기록(블랙박스)**: 송출·녹화 중 신호 끊김, 드롭, 무음, SRT 손실, 출력 오류를 앞뒤 약 10초 Program 화면과 SRT 판정과 함께 저장합니다(`~/Movies/HongMix/Incidents`).
- **충돌 안전망(Backstage)**: 충돌 뒤 HongMix를 다시 열고 사회자 링크를 유지합니다. **자동 복구**를 켜면 송출, 녹화(새 파일), NDI·DeckLink 출력, MultiCorder, 오버레이를 되살립니다. **먹통 감지**는 창과 화면이 10–30초 멈추면 다시 시작합니다. 기본은 꺼져 있습니다.
- **저장 공간** 설정: 사용량, 사고 기록 자동 정리, 캐시 비우기, 끝낼 때 리플레이 버퍼 비우기. 녹화 파일은 자동으로 지우지 않습니다.
- **인스턴트 리플레이**: 소스 최대 4개, 마크, 슬로 모션과 AI 슬로 모션(기본 꺼짐, GPU 많이 씀), 16:9·9:16·1:1 내보내기. 최대 1080p로 녹화합니다. 디스크에 얼마나 남길지는 리플레이 설정 › 저장 위치 › **디스크에 남겨 둘 공간**에서 고릅니다.
- **딜레이**: 리플레이 채널 A나 B가 리플레이 녹화를 실시간보다 늦게 내보냅니다. 가장 긴 딜레이는 디스크 공간에 따라 다르며 **최대**로 표시됩니다.
- **실시간 자막**(맥 안에서 음성 인식): 37개 언어, 번역 18개 언어, 스타일, 세션마다 `.srt` 파일.
- 타이틀·티커용 **Talent Cue**, **텔레프롬프터**, **데이터 소스**(Excel, JSON, XML/RSS, 텍스트, Google 시트).

**제어**
- **HTTP 8088 / TCP 8099**: HongMix Companion 모듈과 Stream Deck은 IP만 이 맥으로 넣으면 됩니다. 모든 함수는 [docs/FUNCTIONS.md](docs/FUNCTIONS.md)에 있고, XML 상태에 Video Cue·MultiLayout·출력·HyperDeck·Videohub 피드백이 들어 있습니다.
- **설정 › 웹 서버**: 웹 리모트, API, TCP, 사회자, Video Cue, 믹서, 텔레프롬프터, 받은 편지함, 탤리, Backstage 링크를 포트별로 모아 복사·새 링크·켜기/끄기와 **전체 점검**을 제공합니다.
- **웹 리모트**는 노트북·아이패드·휴대폰에서, **탤리** 화면은 카메라별 빨강·초록 표시만 하고(전환이 시작될 때부터 빨강) 아무것도 바꾸지 못합니다.
- **PTZ**: VISCA over IP(Sony, UDP 52381), VISCA TCP(PTZOptics, 5678), VISCA UDP(1259), NDI PTZ. 프리셋, 조이스틱, 컨트롤 서피스 모양, **사람 추적**(화면 가운데에 가까운 사람을 따라감, 줌으로 크기 유지·팬/틸트 잠금 선택, 조이스틱·프리셋·홈으로 멈춤).
- **MIDI**: 학습 모드, 템플릿, LED 탤리. **Videohub** 라우팅과 **HyperDeck** 조작(여러 대, 기본 꺼짐).

</details>

## 5분 시작하기

1. **설치.** [Releases](https://github.com/HongMix/HongMix/releases/latest)에서 PKG를 받아 엽니다. 처음에 macOS가 막으면 **시스템 설정 › 개인정보 보호 및 보안 › 그래도 열기**를 누르세요([설치](#설치) 참고).
   - **카메라가 아직 없나요?** <b>도움말 › 체험 프로젝트…</b>에서 뉴스·토크쇼·스포츠·콘서트·기본 프로그램을 출력이 모두 꺼진 채로 열고, **원래 프로젝트로 돌아가기**로 내 프로젝트를 그대로 되돌립니다.
2. **입력 추가.** **입력 추가**(⌘I): 카메라, SRT·NDI 피드, 파일, 웹 페이지, **테스트 신호**. 파일은 입력 영역에 바로 끌어 놓아도 됩니다.
3. **출력 설정.** **STREAM ⚙**(플랫폼을 고르면 권장값 자동 입력), **REC**, **EXTERNAL**(NDI·DeckLink), 모니터는 **DISPLAY**. **송출 전 점검**을 돌려 빨간 항목을 고칩니다.
4. **온에어.** 타일을 눌러 Preview에 올리고 **Space**로 CUT(Return은 Quick Play), STREAM·REC 시작. 자동 복구를 쓰려면 <b>설정 › 일반 › 충돌 안전망(Backstage)</b>을 켜세요.

## 약속이 아니라 측정값

Apple Silicon 맥북에서 직접 돌린 시험 결과입니다. 맥·소스·네트워크에 따라 다를 수 있습니다. 여러분의 숫자도 알려 주세요.

| 시험 | 결과 |
|---|---|
| 15분 부하 시험 (2.8.8, 2.8.9) | Program 프레임 드롭 **0** |
| 1080p59.94 렌더 시간 | 프레임당 평균 약 **1.5 ms** |
| 녹화 A/V 싱크, 테스트 신호 29.97·59.94 fps (2.9.0) | **+0.1 ms** (2.8.8: +148 ms / +50 ms) |
| 녹화 A/V 싱크, 59.94 미디어 클립 (2.9.0) | **−0.9 ms** |
| 충돌 복구 (`kill -9`, Backstage 켬) | 약 **2초** 만에 HongMix가 다시 켜지고 쇼 복구 |
| 충돌 순간의 녹화 | 충돌 약 **2초** 전까지 파일 온전. 이어가기를 켜면 새 파일로 녹화 계속 |

## 알려진 제한

- **폰 인터컴**은 인터넷과 외부 무료 서비스가 있어야 합니다. 16대까지이고, 10대가 넘으면 소리가 끊길 수 있습니다. 실제 아이폰, Wi-Fi와 모바일 데이터 전환, 블루투스 이어폰, 실제 ATEM·TSL 스위처로는 아직 확인하지 못했습니다.
- **OMT 보내기**는 유선 네트워크와 다른 회사의 OMT 제품으로 아직 확인하지 못했습니다.
- **숨김 자막은 CEA-608만**(영어·서유럽 글자) 되고, H.264 스트림·녹화에서만 됩니다. NDI·DeckLink·HEVC·ProRes와 딜레이 채널을 내보내는 출력에는 들어가지 않습니다. 녹화본과 로컬 RTMP / SRT 루프백에서 다시 읽어 확인했고, YouTube나 실제 플레이어에서는 아직 확인하지 않았습니다.
- **얼마나 압축할 수 있는지는 맥마다 다릅니다.** 지금까지 잰 맥은 M1 Max, 32 GB 맥북 프로 한 대입니다. 쓰시는 맥에서 인코딩 테스트를 해 보세요.
- **딜레이는 리플레이 녹화가 켜져 있어야 합니다.** 앱을 다시 켜면 딜레이가 처음부터 다시 쌓입니다.
- **Companion 모듈 0.7.0**은 Companion 5.1 이상이 필요하고, 실제 Stream Deck에서는 아직 시험하지 않았습니다.
- **인터레이스는 DeckLink·NDI 출력만.** 녹화·송출·MultiView는 같은 레이트의 프로그레시브입니다.
- **자동 복구는 Backstage가 필요**하고 기본은 꺼져 있습니다(**설정 › 일반 › 충돌 안전망**). 다시 켜진 뒤 송출·녹화를 되살리는 것은 별도 스위치(**다시 켜지면 송출·녹화·오버레이 이어가기**)이며 이것도 기본 꺼짐입니다. 메뉴로 종료하면 아무것도 되살리지 않고, 리플레이 녹화는 다시 켜지 않습니다.
- **이번 회차에서 실제 DeckLink 카드로 인터레이스 출력은 아직 확인하지 못했습니다.** HyperDeck·Videohub·X-Touch는 시뮬레이터 장비로 시험했습니다. 실제 장비 제보를 환영합니다.
- **미디어 파일: 소리를 화면에 다시 맞출 때 짧은 틱 소리가 날 수 있습니다.** 고칠 예정입니다.
- 임시(ad-hoc) 서명이고 아직 공증 전이라 처음 실행할 때 macOS가 한 번 확인합니다.
- **3.0.0 새 기능 중 실장비로 아직 확인하지 못한 것:** 실제 카메라와 CCU(가짜 카메라로 시험), 생방송에서 가상 PTZ 따라가기(녹화 영상으로 시험, 와이드에서 4명 중 1명을 가끔 놓침), 많은 실제 vMix GT 타이틀. 소니 Alpha / Cinema Line 제어는 다운로드에 들어 있지 않습니다(소니 SDK 배포 불가).

## 최신 버전

> **3.0.7**(최신 릴리스): 폰 인터컴, 녹화 일시정지, OMT 보내기, 상태등, 방송 잠금, 새 체험 프로그램 네 가지.<br>
> **3.0.6**: 회선이 느리면 VBR 스트림은 화면을 건너뛰는 대신 화질을 낮춤, SRT 입력과 고르지 않은 카메라 화면 개선.<br>
> **3.0.5**: 안정성, 타이틀, 소리 수정, 같은 설정의 출력은 한 번만 압축, DeckLink·UltraStudio 지원 복구(실제 장비 시험 전), Companion 모듈 0.7.2.<br>
> **3.0.4**(핫픽스): HongMix 안에서 버튼 한 번으로 업데이트, 켠 직후 잘못 나오던 "최신입니다" 수정.<br>
> **3.0.3**: 새 리플레이 창, 카메라별 소리, 클립 IN · OUT 고치기, 아래 바 도구 고정, 브라우저 입력과 보안 수정.<br>
> **3.0.2**: 리플레이 딜레이(채널별, PokerGO의 Doug 아이디어)와 채널별 CAM 버튼, 인코딩 테스트와 넘기 전 질문, 프레임 빠짐·REC 멈춤 알림, 스트림·녹화 출력마다 숨김 자막(CEA-608), 첫 실행 때 기능 켜기 안내, [새로 만들기] 뒤 기능 켜기 창 열기 옵션, PTZ Control의 가상 PTZ, 아래 막대 도구 버튼, 원격 게스트 하드웨어 H.264 리턴, Companion 모듈 0.7.0.<br>
> **3.0.1**: H 타이틀(PSD / AI / Lottie / AE 가져오기), 체험 프로젝트, 데이터 소스 경로 찾기, 가상 PTZ 조이스틱, 최근 프로젝트, 이전 세션 되살리기, 기능 켜기(⌘N), 먼저 묻는 [새로 만들기] 버튼, 안정성 수정.<br>
> **3.0.0**(게시하지 않은 2.9.6 포함): ME 2, 카메라 컨트롤(CCU), 가상 PTZ, H 타이틀 데스크, 데이터 타이틀, vMix GT 가져오기, RTMPS 인증서 확인, 네트워크 입력 립싱크, Audio Player, 스팅어 리플레이, 더 부드러운 타일.<br>
> **2.9.1**(2.9.0 포함): A/V 싱크 측정(번쩍+삐 정밀 측정, 얼굴로 보는 싱크 검사), 입력별 오디오 지연 최대 6초(슬라이더), NDI 상태, 폰 페이지(푸시·탤리 진동·홈 화면 앱·역할별 페이지), 새 버전 알림, 가벼워진 입력 타일(같은 15분 부하 시험에서 드롭 34 → 0).<br>
> **2.8.9**: 녹화 A/V 싱크 수정, DeckLink·NDI 인터레이스 출력, 출력별 해상도·주사 방식·프레임레이트.<br>
> 모든 버전과 스크린샷: **[CHANGELOG.ko.md](CHANGELOG.ko.md)** · [Releases](https://github.com/HongMix/HongMix/releases)

## 이제 맥북이 스위처입니다.

"맥으로 라이브 방송 할 수 있어요?" 이 질문에 대한 답은 오랫동안 <b>"윈도우 PC 하나 사세요"</b>였습니다.

HongMix는 그 답을 바꾸려고 만든 프로그램입니다. Apple Silicon용으로 처음부터 새로 짠 라이브 프로덕션 스위처입니다.
- 화면은 Metal로 처리합니다.
- 인코딩은 VideoToolbox를 씁니다.
- 소리는 CoreAudio로 다룹니다.

윈도우 PC도, 가상머신도, Rosetta도 필요 없습니다.

뚜껑을 열고 카메라, SRT, NDI를 꽂으면 바로 온에어입니다.

- **프레임당 평균 1.5ms 렌더**: 1080p59.94에서 M 시리즈 맥 기준 **프레임 드롭 0**
- **설치 거의 한 번으로 끝**: FFmpeg, SRT, NDI® 런타임, Chromium 웹 엔진이 설치 파일 하나에 다 들어 있습니다. 따로 설치하는 것은 선택 기능뿐입니다: OMT용 라이브러리, DeckLink 카드용 Blackmagic Desktop Video(“추가 설치” 참고).
- **손에 익은 그대로**: 익숙한 스위처 화면 구성·단축키에 HTTP/TCP API가 있어 Companion이나 Stream Deck으로 바로 조작합니다.

## 만든 이유

안녕하세요. 한국에서 조그맣게 방송 기술을 하고 있는 **홍승훈**입니다. 라이브 프로덕션과 SRT·LiveU 원격 송출, 그리고 그 뒤의 시스템을 다룹니다.

저는 맥을 사랑합니다. 그리고 **vMix**도 사랑합니다. vMix는 많은 방송인에게 라이브 프로덕션이 어떠해야 하는지 알려 준 프로그램입니다. HongMix는 vMix를 **레퍼런스로 삼아, 존경하는 마음으로** 만들었습니다. 화면 구성도, 운영 흐름도, API도 vMix를 기준으로 했습니다. 그 경험을 제가 매일 들고 다니는 맥에서도 누리고 싶었습니다.

팔려고 만든 프로그램이 아닙니다. "내 맥으로도 이게 됐으면…" 하고 한 번쯤 생각해 본 **전 세계의 방송 기술자들을 위해** 만들었습니다. 이제 여러분 손에 드립니다. 마음껏 써 보시고, 부숴 보시고, 의견을 들려주세요.

> 나는 방송을 사랑하고, 기술을 사랑합니다. 당신들의 의견을 존중합니다. — 홍승훈

<p align="center"><img src="docs/screenshots/hongmix-program.jpg" alt="프로그램 출력 (1080p59.94)" width="80%"><br><sub>프로그램 출력 (1080p59.94)</sub></p>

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
- HTTP/TCP 제어 API와 Companion 모듈
- 녹화 A/V 싱크(2.8.9): 미디어 파일·테스트 신호 모두 23.976–59.94 fps에서 ±6 ms 이내
- 테스트 신호 소리 29.97·59.94 fps(2.9.0): 녹화에서 +0.1 ms
- 테스트 신호: 23.976·25·29.97·50·59.94 fps 녹화에서 카운트다운 프레임 정확, 삑 위치 샘플 단위 일정

실제 장비로 아직 확인하지 못한 것: [알려진 제한](#알려진-제한) 참고.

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
됩니다. Companion 5.1 이상에서 HongMix Companion 모듈(HTTP 8088, 실시간 피드백)을 쓰세요. HongMix 3.0.2와 같은 맥에서 Companion을 쓰면 모듈 0.7.0이 필요합니다. API는 vMix용 도구와도 호환되어, 예전에 만든 버튼도 IP만 바꾸면 그대로 됩니다.

**LiveU·SRT 피드, 캡처카드, DeckLink, 아이폰 카메라도 되나요?**
- SRT 피드(LiveU 등): 콜러·리스너로 연결됩니다.
- Blackmagic DeckLink: SDK 연동과 입출력 설정은 구현됐으며 실제 장비 검증 전입니다.
- USB HDMI 캡처카드: 표준(UVC) 캡처카드는 카메라처럼 잡힙니다. 하기비전 캡처카드로 확인했고, 엘가토·매그웰 등도 같은 방식이라 될 것으로 보입니다(제보 부탁드립니다).
- 아이폰: 연속성 카메라로 바로 쓸 수 있습니다.

**새 현장에서 립싱크와 좌우 채널은 어떻게 확인하나요?**
**테스트 신호**(2.8.8)를 Program에 올리고 받는 쪽을 보세요. 흰 번쩍임과 삑이 같이 와야 하고, 왼쪽 삑은 켜진 **L** 상자와 함께 와야 합니다. 둘 사이의 차이가 그 경로의 A/V 어긋남입니다.

**OBS랑 뭐가 달라요?**
OBS는 훌륭한 송출 프로그램입니다. HongMix는 전통적인 프로덕션 스위처입니다. Preview/Program, 전환, 오버레이, 멀티 버스 오디오, 자막, 제어 API 중심이라 쓰는 방식이 다릅니다.

**어떤 맥에서 되나요?** macOS 14 이상의 Apple Silicon 맥(M1 이후 전 모델)입니다. 인텔 맥은 지원하지 않습니다.


## 설치

> **처음 설치하는 분께 — 장비별로 따로 깔아야 할 수 있는 것**
> - **NDI®**: 설치할 것 없음. 런타임이 앱 안에 들어 있습니다.
> - **Blackmagic DeckLink / UltraStudio**: Blackmagic **Desktop Video** 드라이버를 먼저 설치하세요. 없으면 DeckLink가 목록에 안 나옵니다.
> - **OMT(Open Media Transport)**: `libomt.dylib`·`libvmx.dylib`를 `/usr/local/lib`에 직접 넣어야 합니다([설명서](docs/manual/HongMix-Manual.ko.md#omt)).
> - **macOS 권한**: 카메라·마이크·화면 녹음·로컬 네트워크를 처음 쓸 때 허용을 묻습니다. 거절했다면 시스템 설정 › 개인정보 보호 및 보안에서 켜고 HongMix를 다시 여세요.
> - 장비가 없어도 HongMix는 정상으로 켜집니다. 필요한 기능만 그때 설치하면 됩니다.

### 필요한 것

| | 필요 |
|---|---|
| **맥** | Apple Silicon(M1 이후). 인텔 맥은 지원하지 않습니다. |
| **macOS** | 14 Sonoma 이상. 실시간 자막은 macOS 26에서 새 엔진을 쓰고, AI 업스케일은 macOS 26이 필요합니다. |
| **NDI®** | 따로 설치할 것 없음. NDI 6 런타임이 앱에 들어 있습니다(2.8.x는 NDI 6.4). NDI Tools는 시험용으로 선택. |
| **DeckLink / UltraStudio** | Blackmagic **Desktop Video** 드라이버 |
| **OMT 입력·출력** | `libomt.dylib`, `libvmx.dylib`(v1.0.0.19)를 `/usr/local/lib`에. [설명서](docs/manual/HongMix-Manual.ko.md#omt) 참고 |
| **폰 인터컴** | 인터넷, 외부 무료 서비스(GitHub Pages, VDO.Ninja, Cloudflare). 맥과 폰에 이어폰 권장. |
| **실시간 자막** | 음성 인식 권한. 인식은 맥 안에서 합니다. |
| **원격 게스트** | 인터넷(외부 VDO.Ninja 서비스 사용). 기본 꺼짐. |

1. [Releases](https://github.com/HongMix/HongMix/releases/latest)에서 최신 **HongMix DMG 또는 PKG**를 받습니다. macOS 14 이상, Apple Silicon 맥이 필요합니다. 응용 프로그램 폴더에 설치하는 PKG를 권장합니다.
2. 더블클릭해서 설치합니다.
3. 처음 열 때 macOS가 “열지 않음” 또는 “휴지통으로 이동”만 보여 줄 수 있습니다. HongMix는 공개용 임시 서명이며 아직 Apple 공증 전이기 때문입니다. **시스템 설정 › 개인정보 보호 및 보안**의 아래쪽에서 **그래도 열기**를 누르세요. 고급 사용자는 `xattr -dr com.apple.quarantine /Applications/HongMix.app`을 실행해도 됩니다.

설명서: [한국어](docs/manual/HongMix-Manual.ko.md) · [English](docs/manual/HongMix-Manual.en.md) (텍스트판: `docs/HongMix-설명서.txt`, `docs/HongMix-Manual-EN.txt`)

### 추가 설치와 설정

| 쓰려는 기능 | 따로 할 일 | 안 하면 |
|---|---|---|
| 기본 기능(카메라, SRT/RTMP, NDI, 웹 브라우저, 녹화·송출, 테스트 신호) | 없음. 설치 파일에 들어 있습니다 | — |
| **OMT 입력·출력** | [한국어 설명서](docs/manual/HongMix-Manual.ko.md#omt)에 따라 `libomt.dylib`와 `libvmx.dylib` 설치, 로컬 네트워크 허용 | 라이브러리를 찾을 수 없다고 표시되고 켜지지 않음 |
| **Blackmagic DeckLink 카드** | Blackmagic 지원 사이트에서 **Desktop Video** 설치 | DeckLink 장치가 목록에 안 나옴 |
| **Companion / Stream Deck** | **설정 › 웹 서버**에서 원격 제어 켜기, **같은 네트워크의 장비** 허용. HongMix 모듈 사용 | 연결 안 됨. **링크만** 모드에서도 안 됨 |
| **HongMix Companion 모듈** | Companion 5.1 이상, 릴리스의 `hongmix-switcher-<버전>.tgz`(HongMix 3.0.2는 0.7.0)를 Modules › Import module package로 가져오기. 설명서 참고 | IP·포트 8088·비밀번호 확인 |
| **웹 리모트·사회자·Video Cue·믹서 링크** | **설정 › 웹 서버**에서 원격 제어 켜기. 링크만 열려면 **링크만** 선택 | 링크가 안 열림 |
| **HyperDeck / Videohub** | 설정 › 블랙매직에서 **HyperDeck 사용** / **Videohub 라우터 사용**을 켜고 장비를 주소로 추가(포트 9993 / 9990) | 도구가 안 보임 |
| **X-Touch / Mackie Control** | 설정 › MIDI에서 Mackie Control을 켜고 포트 선택 | 페이더가 안 움직임 |
| **화면 캡처** | 화면 및 시스템 오디오 녹음 허용 후 HongMix 다시 실행 | 화면 녹음 권한 안내 |
| **A/V 싱크 측정 (정밀)** | 테스트 신호를 보낼 출력(DeckLink·NDI) 하나와, 그 화면·소리를 다시 받는 입력 하나(모니터를 찍는 카메라 또는 케이블 루프백) | 측정 시작이 안 됨(이유 표시) |
| **A/V 싱크 측정 (얼굴)** | 없음. 맥 기본 얼굴 인식을 씁니다. 정면 원샷으로 말하는 장면이 8초 이상 필요 | "판단 불가" 표시 |
| **폰 홈 화면 앱·푸시·길게 눌러 실행** | 설정 › 웹 서버에서 원격 제어를 켠 뒤, 폰 브라우저의 **홈 화면에 추가**. 푸시와 길게 누르기는 같은 화면의 옵션(기본 꺼짐) | 기존처럼 브라우저 페이지로 동작 |
| **Google 시트 데이터 소스** | 시트를 **링크가 있는 모든 사용자**로 공유 | HTTP 401/403 |


## macOS 권한

각 기능을 처음 쓸 때 macOS가 허용을 묻습니다 (시스템 설정 › 개인정보 보호 및 보안):

| 기능 | 권한 |
|---|---|
| Desktop Capture 입력, 시스템 오디오 | **화면 및 시스템 오디오 녹음** |
| 카메라 / 캡처 카드 입력 | 카메라 |
| Audio Input (마이크, 오디오 인터페이스), 캡처카드 소리, 폰 인터컴의 맥 마이크 | 마이크 |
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
| cloudflared | `scripts/cloudflared.sh get` → `ThirdParty/cloudflared`(정해진 버전, 검사함). 폰 인터컴의 임시 웹 주소를 만듭니다. 없으면 `make-dmg.sh`가 멈춥니다. |
| OMT | 선택, `scripts/fetch-omt.sh`. 공개 배포판에는 넣지 않습니다. |

새로 받은 저장소는 CEF, DeckLink SDK, `build/ffmpeg-lgpl` 없이도 빌드는 되지만, 그 앱에는 웹 브라우저 입력이나 DeckLink가 조용히 빠져 있습니다. 배포 전에 빌드 로그를 확인하세요.

```bash
xcode-select --install                 # Command Line Tools (Xcode 없어도 됨)
./scripts/build-ffmpeg-lgpl.sh         # LGPL FFmpeg → build/ffmpeg-lgpl (한 번만)
./scripts/fetch-cef.sh                 # Chromium Embedded Framework → ThirdParty/cef (한 번만)
./scripts/cloudflared.sh get           # 폰 인터컴 도우미 → ThirdParty/cloudflared (한 번만)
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
- **링크만**: 다른 기기는 키가 있는 Talent Cue·Video Cue·Audio Mixer 링크와 탤리만 열 수 있습니다. 다른 기기의 Companion·Stream Deck·웹 리모트는 **같은 네트워크의 장비**를 골라야 합니다.
- 웹 페이지마다 켜기/끄기가 있고, **새 링크**를 만들면 예전 링크는 더 이상 작동하지 않습니다.
- 선택: 비밀번호를 정하면 TCP 8099도 이 맥과 허용 IP에서만 받습니다. 새로 설정하면 기본으로 켜지고(3.0.3), 전부터 비밀번호를 쓰던 설정은 그대로라 다른 맥의 기존 Companion도 계속 동작합니다.

다른 웹사이트가 브라우저를 통해 보내는 명령은 차단됩니다. 3.0.2부터는 브라우저 주소창에 넣거나 즐겨찾기로 여는 명령도 막습니다. 쓰고 있었다면 **설정 › 웹 서버 › 브라우저 주소창·즐겨찾기로 보낸 명령 허용**(기본 꺼짐)을 켜세요. 웹 리모트와 Companion은 그대로입니다.

다른 웹사이트의 명령에 대한 예외는 하나, 직접 켜는 <b>웹페이지 연결 허용 (이 맥의 브라우저, 비밀번호 필요)</b>입니다. 켜면 이 맥의 브라우저에서 연 웹페이지(예: 웨비나 플랫폼)가 비밀번호를 `X-HongMix-Key` 헤더로 보내 조작할 수 있습니다. 다른 기기의 브라우저는 안 되고, 비밀번호가 5번 틀리면 1분 동안 막습니다. 기본은 꺼져 있습니다.


## 의견 보내기

버그, 아이디어, "이건 불편해요", "덕분에 방송 살렸어요", 무엇이든 <b>[Issues](https://github.com/HongMix/HongMix/issues)</b>에 남겨 주세요. 메일 주소는 스팸 방지를 위해 공개하지 않습니다.

## 라이선스와 고지

- 서드파티 고지: [`docs/THIRD-PARTY-NOTICES.txt`](docs/THIRD-PARTY-NOTICES.txt)
- FFmpeg는 GPL 부품 없는 **LGPL v3**로 빌드해 동적 링크합니다.
- NDI®는 Vizrt NDI AB의 등록 상표입니다. HongMix는 NDI의 제품이 아닙니다.
- DeckLink는 Blackmagic Design Pty Ltd의 상표입니다.
- vMix는 StudioCoast Pty Ltd의 상표입니다. HongMix는 vMix를 존경하는 마음으로 만든 독립 프로젝트로, StudioCoast와 관계가 없으며 승인이나 후원을 받지 않았습니다. vMix의 코드나 자산은 사용하지 않았습니다.
