<sub>HongMix 3.0.2 설명서 · [목차](README.md)</sub>

# 14. HyperDeck과 Videohub

Blackmagic HyperDeck(녹화·재생기)과 Videohub(라우터)를 IP만 다르면 몇 대든 HongMix에서 다룹니다. 두 기능 모두 **기본 꺼짐**입니다.

## 켜고 장비 추가하기

<img src="../../screenshots/2.9.0/blackmagic-ko.png" width="640" alt="설정 › 블랙매직">

1. **설정 › 블랙매직**을 엽니다. (**설정 › 일반 › 추가 기능**의 **Blackmagic HyperDeck** / **Blackmagic Videohub**와 같은 스위치입니다.)
2. **HyperDeck 사용** / **Videohub 라우터 사용**을 켭니다.
3. **HyperDeck 추가** / **Videohub 추가**를 누르고 **이름**과 **IP 주소**(장비 IP)를 넣습니다. HyperDeck은 포트 9993, Videohub는 9990을 씁니다.
4. 상태가 **연결됨**이 되는지 봅니다. 장비별 스위치를 끄면 연결하지 않고 목록에는 남습니다. **목록에서 빼기**(첫 장비는 뺄 수 없음).
5. **전체 녹화** / **전체 정지**: 연결된 모든 HyperDeck을 한 번에 녹화/정지(`HyperDeckRecordAll` / `HyperDeckStopAll`).

## HyperDeck

<img src="../../screenshots/2.9.0/hyperdeck-ko.png" width="640" alt="HyperDeck 창">

**윈도우 › HyperDeck**(Tools 메뉴를 켰다면 Tools › HyperDeck).

1. 장비 탭을 고르고 **HongMix 입력**에서 그 HyperDeck 화면을 받는 입력(캡처 카드·DeckLink 입력 등)을 고릅니다.
2. 클립 목록에서 클립을 클릭하면 **준비**합니다(재생은 Program 또는 ▶).
3. **연결한 입력이 Program에 오르면 HyperDeck이 재생**합니다. **Program에서 내려가면**: **계속 재생**, **정지**, **정지하고 클립 처음으로** 중 고릅니다.
4. 이전 클립 / 다음 클립, 녹화 / 녹화 정지, 클립 길이·남은 시간.

덱이 녹화 중이면 연결한 입력이 Program에서 내려가도 녹화를 멈추지 않습니다. (3.0.2)

<img src="../../screenshots/2.8.6/04-hyperdecktile-ko.png" width="504" alt="HyperDeck 입력 타일">

연결된 입력 타일 아래에 덱 이름, 현재 클립, 남은 시간과 **● 녹화 / ⏮ / ▶⏸ / ⏭** 버튼이 나옵니다. 타일·탤리·MultiView·웹 리모트에는 지정한 이름이 나옵니다.

> [!TIP]
> **이럴 때 쓰세요** HyperDeck에 담아 둔 VCR을 스위처 컷 한 번으로 트는 방송국식 운영. 입력을 Program에 올리면 덱이 알아서 재생하고, 내리면 멈춥니다.

## Videohub

<img src="../../screenshots/2.9.0/videohub-ko.png" width="640" alt="Videohub 창">

**윈도우 › Videohub**(Tools 메뉴를 켰다면 Tools › Videohub). 같은 네트워크의 Videohub의 이름, 연결, 잠금을 실시간으로 보여 줍니다.

1. 위쪽 탭에서 장비를 고릅니다.
2. **패널** 보기: **대상 (출력)**을 고른 뒤 소스 타일을 **클릭 = 이 소스로 전환**. **되돌리기**는 마지막 전환을 이전 소스로 돌립니다.
3. **매트릭스** 보기: 출력 × 입력 격자에서 바로 연결.
4. **정리**: 그룹 만들기, 타일 끌어 옮기기, 숨기기(정리 중에는 전환되지 않음). **검색**으로 이름 찾기.
5. 이름 바꾸기: 타일 우클릭 › **이름 바꾸기…**. Enter로 저장하면 Videohub의 모든 패널에 보입니다.

- 다른 패널이 잠근 대상은 **다른 패널이 잠갔습니다**로 표시되고 바꿀 수 없습니다.
- 연결이 끊기면 "연결이 끊겼습니다 — 다시 연결하는 중…"으로 자동 재연결합니다.
- API: `VideohubRoute` (Value=출력,입력), `Device=`로 장비 지정.

> [!NOTE]
> HyperDeck·Videohub는 시뮬레이터 장비로 시험했습니다. 실제 장비 제보를 기다립니다. 이 기능은 커뮤니티 기여(otiumvisuals 님)로 들어왔습니다.

---

[← 13. 외부 제어](13-external-control.md) · [목차](README.md) · [15. 설정 탭별 안내 →](15-settings.md)
