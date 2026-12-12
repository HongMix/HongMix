<sub>HongMix 2.9.1 설명서 · [목차](README.md)</sub>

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

---

[← 0. HongMix 한눈에 보기](00-at-a-glance.md) · [목차](README.md) · [2. 화면 구성 →](02-main-window.md)
