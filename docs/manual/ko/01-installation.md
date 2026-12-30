<sub>HongMix 3.0.2 설명서 · [목차](README.md)</sub>

# 1. 설치와 첫 실행

기본 기능에 필요한 FFmpeg, SRT, NDI 6 런타임, Chromium 웹 엔진은 앱 안에 들어 있습니다. 따로 설치할 것은 DeckLink 드라이버와(쓰는 경우) OMT 라이브러리뿐입니다.

## 방법 A: PKG 설치 파일 (권장)

1. [Releases](https://github.com/HongMix/HongMix/releases/latest)에서 최신 **HongMix-2.9.x.pkg**를 받습니다. 함께 있는 `SHA256.txt`로 파일이 온전한지 확인할 수 있습니다.
2. PKG를 더블클릭합니다. "확인되지 않은 개발자" 경고가 뜨면 파일을 우클릭 → **열기** → **열기**를 누릅니다. (또는 **시스템 설정 › 개인정보 보호 및 보안**에서 **그래도 열기**)
3. **계속** → **설치**를 누릅니다. **응용 프로그램** 폴더에 HongMix가 설치됩니다.

## 방법 B: DMG

1. **HongMix-2.9.x.dmg**를 엽니다.
2. **HongMix**를 **Applications** 폴더로 끌어 놓습니다.

> [!TIP]
> 이미 설치된 HongMix를 바꿀 때는 PKG가 더 확실합니다. 바꾸기 전에 HongMix를 **⌘Q**로 완전히 끄세요. 설정과 프로젝트는 그대로 남습니다.

## 처음 실행

HongMix는 아직 Apple 공증을 받지 않아 macOS가 한 번 확인합니다.

1. **응용 프로그램** 폴더에서 **HongMix**를 우클릭 → **열기**를 누릅니다.
2. 경고 창에서 **열기**를 누릅니다. 다음부터는 그냥 열립니다.
3. 처음 켜면 **시작 전 점검** 창이 뜹니다 ([11장](11-on-air-safety.md#시작-전-점검)). 맥 상태와 네트워크를 훑어보고 닫으면 됩니다.

## 체험 프로젝트 (3.0.1, 3.0.7에서 새 프로그램)

<img src="../../screenshots/3.0.1/demo-window-ko.png" width="560" alt="체험 프로젝트 창">

카메라가 없어도 HongMix를 바로 써 볼 수 있습니다.

1. **도움말 › 체험 프로젝트…**를 엽니다.
2. 프로그램을 고릅니다. 프로그램마다 Program에 첫 화면, Preview에 다음 화면이 있고 자막도 이미 올라가 있습니다.

   | 프로그램 | 해 볼 수 있는 것 | 내려받기 |
   |---|---|---|
   | **뉴스** | 속보 자막, 데이터 소스로 만든 티커와 날씨 표, 시계, 앵커와 어깨 위 자료 화면, 기자 2분할 | 약 53 MB |
   | **토크쇼** | 카메라 2대로 만든 앵글 4개(가상 PTZ), 얼굴 따라가기, 2분할, 오프닝 타이틀, 이름 자막, 카운트다운 화면 | 약 13 MB |
   | **스포츠** | 카메라 4대, 리플레이 A · B, 시계가 도는 스코어보드, 선수 소개, 하프타임 화면 | 약 44 MB |
   | **콘서트** | 카메라 5대, 3×3 멀티뷰(파형 · 오디오 미터), 곡명, 가사, 무대 LED 화면용 ME 2 | 약 45 MB |
   | **기본 (오프라인)** | 테스트 신호, 오프닝 타이틀, 하단 자막, LIVE 로고 | 없음 |

3. **체험 시작**을 누릅니다. Pexels 무료 영상을 처음 한 번만 `~/Movies/HongMix/Demo`에 내려받습니다. 내려받지 못해도 기본은 됩니다.
4. 위 막대에 **● 체험 중**이 보입니다. 끝나면 **원래 프로젝트로 돌아가기**를 누릅니다.

- **이렇게 해 보세요:** 뉴스는 AUTO를 누르면 기자 2분할로 넘어갑니다. 토크쇼는 오버레이 3과 4가 게스트와 진행자 이름입니다. 스포츠는 리플레이 창에서 REC를 켜고, 오버레이 4로 REPLAY 표시를 올립니다. 콘서트는 오버레이 3이 가사이고, 다음 텍스트 프리셋이 다음 줄입니다.
- 이름, 팀, 지역, 노래는 모두 지어낸 것입니다.
- ON AIR나 녹화 중에는 시작할 수 없습니다. 송출·녹화·NDI·OMT·DeckLink 출력은 모두 꺼진 채로 열립니다.
- 체험 전 프로젝트는 저장해 두었다가 그대로 되돌립니다. 체험 중에 다른 프로젝트를 새로 만들거나 열면 저장해 둔 프로젝트는 `demo-return-<시각>.bmix`로 보관됩니다.

## 권한

기능을 처음 쓸 때 macOS가 권한을 묻습니다. 실수로 **허용 안 함**을 눌렀다면 **시스템 설정 › 개인정보 보호 및 보안**에서 바꾸세요.

| 권한 | 필요한 경우 |
|---|---|
| 카메라 | 카메라·캡처 카드 입력 |
| 마이크 | 마이크·오디오 입력, 캡처 카드 오디오 |
| 화면 및 시스템 오디오 녹음 | Desktop Capture(화면·창 캡처) 입력에서만 |
| 로컬 네트워크 | NDI·OMT 소스 검색, 원격 제어, Companion, HyperDeck·Videohub |
| 음성 인식 | 실시간 자막을 시작할 때만 |

## 추가 설치와 설정

| 쓰려는 기능 | 따로 할 일 | 안 하면 |
|---|---|---|
| 카메라, SRT/RTMP, NDI, Web Browser, 녹화·송출 | 없음 | — |
| **Blackmagic DeckLink / UltraStudio** | Blackmagic **Desktop Video** 드라이버 설치 | DeckLink 장치가 안 보임 |
| **OMT 입력** | OMT 라이브러리 2개 설치([OMT](03-inputs.md#omt)), 로컬 네트워크 허용 | `libomt`를 찾을 수 없다고 표시 |
| **웹 리모트·Companion·Stream Deck·휴대폰 링크** | **설정 › 웹 서버 › 원격 제어 켜기** ([12장](12-web-remote.md#원격-제어-켜기)) | 연결 안 됨 |
| **HyperDeck·Videohub** | **설정 › 블랙매직**에서 켜고 장비 추가 ([14장](14-hyperdeck-videohub.md)) | 메뉴·창이 안 보임 |
| **Remote Guests (VDO.Ninja)** | **설정 › 일반 › 추가 기능**에서 켜기. 인터넷 필요 | 버튼·입력 종류가 안 보임 |
| **자동 복구** | **설정 › 일반 › 충돌 안전망 › Backstage** 켜기 ([11장](11-on-air-safety.md#자동-복구-backstage)) | 충돌해도 다시 켜지지 않음 |
| 화면 캡처 | 화면 및 시스템 오디오 녹음 허용 후 재실행 | 권한 안내 |
| Google 시트 데이터 소스 | **링크가 있는 모든 사용자**로 공유 | HTTP 401/403 |

## 처음 설치할 때 (2.9.0 점검표)

HongMix는 **장비가 하나도 없어도 정상적으로 켜집니다.** 쓰지 않는 기능의 준비물이 없어도 오류 창이 뜨지 않고, 해당 입력 종류만 "찾을 수 없음"이라고 알려 줍니다. 쓰는 것만 준비하세요.

| 쓰려는 것 | 준비물 | 어디에 있나 |
|---|---|---|
| NDI | **없음.** NDI 런타임이 앱 안에 들어 있습니다. 로컬 네트워크 권한만 허용 | 앱 번들 |
| Blackmagic DeckLink / UltraStudio | Blackmagic **Desktop Video** 드라이버를 먼저 설치 | Blackmagic 지원 사이트 |
| OMT | **libomt**와 **libvmx** 두 파일을 `/usr/local/lib`에 설치 ([OMT](03-inputs.md#omt)) | `/usr/local/lib` |
| 카메라·마이크·화면 캡처·음성 인식 | macOS 권한 허용 ([권한](#권한)) | 시스템 설정 › 개인정보 보호 및 보안 |

1. PKG(또는 DMG)로 설치하고 **우클릭 › 열기**로 처음 한 번 엽니다.
2. 권한 창이 뜰 때마다 쓰는 기능만 **허용**합니다. 나중에 **시스템 설정 › 개인정보 보호 및 보안**에서 바꿀 수 있습니다.
3. DeckLink를 쓴다면 Desktop Video를 설치한 뒤 HongMix를 ⌘Q로 끄고 다시 켭니다.
4. **시작 전 점검**([11장](11-on-air-safety.md#시작-전-점검))을 열어 빨강 항목이 없는지 봅니다.

> [!TIP]
> 장비 없이 노트북만으로도 **입력 추가 › Test Signal**과 파일 입력으로 화면 구성·녹화·A/V 싱크 연습을 모두 해 볼 수 있습니다.

## 지우기와 기본값으로 되돌리기

### 설정만 기본값으로

앱은 그대로 두고 앱 설정(언어, 모든 설정 옵션, 단축키, MIDI, 프리셋, 웹 서버)만 기본값으로 돌아갑니다. 프로젝트 파일과 녹화 파일은 건드리지 않습니다.

1. 프로젝트를 저장합니다 (**파일 › 프로젝트 저장…**). 단축키·MIDI·프리셋을 남기려면 먼저 `defaults export`로 백업하세요 ([18장](18-projects-and-backups.md#프로젝트에-들어가는-것과-맥에-남는-것)).
2. HongMix를 **⌘Q**로 끕니다.
3. 터미널에서:
   ```bash
   defaults delete com.hongseunghoon.HongMix
   defaults delete com.hongseunghoon.HongMix.backstage
   ```
   Backstage를 쓴 적이 없으면 두 번째 줄은 도메인이 없다고 나올 수 있습니다. 괜찮습니다.
4. HongMix는 켤 때 마지막 세션을 다시 엽니다. 빈 프로젝트로 시작하려면 `~/Library/Application Support/HongMix/last-session.bmix`를 그 폴더 밖(예: 데스크탑)으로 옮기세요.

### 지우기

1. HongMix를 **⌘Q**로 끕니다. 정상 종료하면 **HongMix Backstage**도 함께 멈춥니다.
2. **응용 프로그램** 폴더의 **HongMix**를 휴지통으로 옮깁니다. Backstage 도우미는 앱 안에 들어 있어 함께 지워집니다.
3. 위의 `defaults delete` 두 줄로 설정을 지웁니다.
4. Finder에서 **이동 › 폴더로 이동…**(⇧⌘G)으로 아래 폴더를 찾아 휴지통으로 옮깁니다:

| 폴더 | 들어 있는 것 |
|---|---|
| `~/Library/Application Support/HongMix` | 마지막 세션과 세션 백업, 저장한 타이틀 템플릿, 슬라이드 캐시, 웹 페이지 로그인, 자동 복구 상태 |
| `~/Library/Caches/com.hongseunghoon.HongMix` | 앱 캐시 |
| `~/Library/Caches/HongMix` | 방송 지연용 디스크 버퍼 (썼을 때만) |
| `~/Library/Logs/HongMix` | 로그 파일 |

5. **내 데이터는 일부러 정해서 남기거나 지우세요.** 앱을 지워도 이 파일들은 그대로 남습니다:
   - `~/Movies/HongMix`: 녹화 파일, 리플레이 버퍼(`Replay`), MultiCorder 파일, 블랙박스 기록(`Incidents`), Video Cue 받은함, 자막 SRT 파일
   - `~/Movies/HongMix Highlights`: 내보낸 리플레이 클립
   - 직접 고른 다른 녹화·리플레이 폴더, `.bmix` 프로젝트 파일

6. 필요하면:
   - HongMix 때문에만 OMT 라이브러리를 설치했다면 [OMT](03-inputs.md#omt)의 삭제 명령을 씁니다.
   - 방해 금지 단축어를 승인했다면 단축어 앱에서 **HongMix Focus**를 지웁니다.
   - PKG 설치 기록 지우기: `pkgutil --forget com.hongseunghoon.HongMix.pkg` (`sudo`가 필요할 수 있음).
   - HongMix에 준 macOS 권한 되돌리기: `tccutil reset All com.hongseunghoon.HongMix`.

---

[← 0. HongMix 한눈에 보기](00-at-a-glance.md) · [목차](README.md) · [2. 화면 구성 →](02-main-window.md)
