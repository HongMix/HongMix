# HongMix 2.5.1 — handoff (Claude → GPT)

Date: 2026-11-28 · Repo: local `main` = `271d2e2` = v2.4.3 (published). **2.5.0 was never published.** Its build 209 was replaced by this one, which adds #41 (fixed) and #39.

2.5.1 = **21 community PRs by @otiumvisuals** as merge commits (the contributor's commits keep their author) + one follow-up patch.

## 1. State
| What | Value |
|---|---|
| Version | **2.5.1**, build **210** (208, 209 = test/unused 2.5.0 builds) |
| Installers | `build/dist/HongMix-2.5.1.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | DMG `d2a27b0e5243378451ff2c63cfc4999992b2b7d526a0da51736502f09fbba795` · PKG `cb4be4f8bd4be217988c81f77044979a99876141a5cc38c6fb15e7297f179894` |
| Merge helpers (outside the repo, **don't commit**) | `~/Desktop/HongMix/HongMix 2.5.1 배포/merge/`: `pr30/ControlAPI.swift`, `pr26/en.json`, `pr20/en.json`, `2.5.1.patch` (sha256 `8ad3c547…fc0d`) |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.5.1/*`, `docs/screenshots/2.5.1/*` |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

Rehearsed in a fresh clone against GitHub `main` and the PR heads. The result is identical to the tested tree (`Sources`, `Resources`, `tests`, `scripts`).

## 2. What's in 2.5.1
**Merged (21):**
- **Fixes**
  - #37 MultiLayout box audio. Now an **option, off by default**.
  - #18 HEVC `hvc1` tag.
  - #21 smooth ticker.
  - #22 AI clip "Program busy".
  - #24 Swift 6.2 test.
  - #19 REC asks before stopping.
  - #35 parallel build (4:20 → 1:18).
- **API / tools**
  - #38 Video Cue / MultiLayout XML state.
  - #31 audio-gap diagnostics.
  - #32 stress runner.
- **Features**
  - #25 data sources (Excel, JSON, XML/RSS, text, table field).
  - #29 Video Cue remote link.
  - #30 Audio Mixer link.
  - #23 MultiLayout boxes follow the AUTO duration.
  - #26 B&W skin title-bar tally. **Option, off by default.**
  - #39 Color Adjust: exposure, contrast, highlights/shadows/blacks, temperature/tint, compact tab; number fields can be dragged.
- **Audio / outputs**
  - #40 own send level per input per bus, bus names/colors, plugins on buses/Master.
  - #41 NR noise reduction. **Fixed, see below.**
  - #34 any source per output.
  - #43 per-output overlays.
  - #20 recording resolution / half frame rate.

**Not in 2.5.1.** Comment drafts are in `~/Desktop/HongMix/HongMix 2.5.1 배포/PR-댓글-초안.md`; post only after the operator approves them.
- #42 interface channels: a strip can go silent after a channel change, and nothing recovers it after a sample-rate change.
- #27/#28 Video Call / ToolViewer: they depend on the external vdo.ninja service and need security work. The operator decided to hold them.
- #33 manual: it documents #27/#28 too, so it goes in with them.

**Follow-ups in `2.5.1.patch`:**
- #37: `MultiLayoutSettings.boxAudio` (default false) plus a toggle in the MultiLayouts window (KO/EN).
- #26: `tallyHeader` default false.
- #30:
  - The bus letter is whitelisted before it becomes part of an API function name.
  - Fader commands are throttled to 50 ms.
- Link keys (Talent Cue, Video Cue, Mixer) are compared in constant time.
- #34: removing an input sends outputs that showed it back to Program. Before, they sent black.
- #43: no extra composite while the left-off overlays aren't showing.
- #20:
  - Scaler and divisor are set under the output lock and released on stop.
  - A failed scale skips that frame instead of recording a cropped one.
- #40: `PluginEditor` uses `@ViewState`, because `@State` doesn't build with Command Line Tools.
- #41 NR:
  - Inputs only, never on buses or Master.
  - The floor starts at −60 dBFS, stays between −100 and −40 dBFS, and rises 2 dB/s (6 dB/s while far below the level).
  - Non-finite state is reset at the end of each block.
  - The sample loop works on buffer pointers, so exclusivity checks don't run per sample.
- New EN strings use US spelling (color, gray).
- Version 2.5.1 / 210.

## 3. Verification (operator's project; `docs/test-results/2.5.1/`)
**2.4.3 vs 2.5.x** (`perf.log`):

| | 2.4.3 | 2.5.x |
|---|---|---|
| Speaker opened at launch | 0 | 0 |
| Program drops: steady / 20 fades / 10 cuts | 0 / 0 / 0 | 0 / 0 / 0 (2.5.0 ×2, 2.5.1 release ×1) |
| HongMix GPU | 14.4 % | 14.4 % (2.5.0), 14.6 % (2.5.1) |

- UI-stall spikes appeared in both versions while other apps (Lightroom, Chrome) were open. There is no consistent regression.

**New paths in use** (`feat.sh`, 2.5.0 code; 0 drops in every phase):

| Phase | Result |
|---|---|
| Bus send swept 60× + Master comp/EQ + fades | render ≤ 4 ms |
| REC showing input 5 directly, 720p, half rate | render ≤ 8 ms; file 1280×720 29.97 fps; A/V durations within 0.4 ms |
| REC of Program without overlay 1 (overlay on air) | file 1080p59.94; A/V durations equal |

**NR** (#41), standalone with test signals:

| Signal | Before the fix | After the fix |
|---|---|---|
| Music or a held tone after noise | −12 dB after 15–20 s | −0.0 to +0.9 dB over 60 s |
| Speech-like sound | — | +0.2 dB |
| Noise after 60 s of silence | 0 dB forever | −12 dB again after ~10 s |
| NaN burst | state NaN for good | recovers (−11.3 dB on the following noise) |

- `tests/denoise` passes; cost is 0.18 % of real time.

**Checks:**
- `check-i18n` and the `multilayout`, `videocue`, `multiview`, `denoise` and `datasources` tests pass.
- Release 210: `hdiutil` VALID, codesign OK, CEF bundled, no `/Users/` paths.
- No crash reports.

**Not run:**
- the synthetic HTTP check of the remote link keys
- #39 / #21 / #22 / #23 visually

These were reviewed in code only.

Operator data was restored: project, settings by value (test-created keys removed), incidents and Movies listings. Test recordings were moved to the work folder.

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
M="$HOME/Desktop/HongMix/HongMix 2.5.1 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
for n in 37 18 21 24 22 19 35 38 31 25 29 23 34 43 40 32 30 26 20 41 39; do git fetch origin pull/$n/head:pr$n; done
for n in 37 18 21 24 22 19 35 38 31 25 29 23 34 43 40 32; do git merge --no-ff pr$n -m "Merge PR #$n by @otiumvisuals" || break; done
git merge --no-ff --no-commit pr30; cp "$M/pr30/ControlAPI.swift" Sources/App/Engine/ControlAPI.swift; git add Sources; git commit -m "Merge PR #30 by @otiumvisuals: Audio Mixer link"
git merge --no-ff --no-commit pr26; cp "$M/pr26/en.json" Resources/en.json; git add Resources; git commit -m "Merge PR #26 by @otiumvisuals: title-bar tally (B&W skin)"
git merge --no-ff --no-commit pr20; cp "$M/pr20/en.json" Resources/en.json; git add Resources; git commit -m "Merge PR #20 by @otiumvisuals: recording resolution and half frame rate"
git merge --no-ff pr41 -m "Merge PR #41 by @otiumvisuals: NR noise reduction"
git merge --no-ff pr39 -m "Merge PR #39 by @otiumvisuals: Color Adjust controls"
git apply "$M/2.5.1.patch"; git add Sources Resources tests
git commit -m "HongMix 2.5.1: PR follow-ups (options off by default, NR fixes, remote-link and output safety), build 210"
git add docs/HANDOFF-2.5.1.md docs/test-results/2.5.1 docs/screenshots/2.5.1   # plus notes/manual/README
git commit -m "Release HongMix 2.5.1"
```
- **Stop and ask the operator if any of these happens:**
  - a conflict other than #30 (`ControlAPI.swift`) or #26/#20 (`Resources/en.json`)
  - `git apply` fails
  - a PR head moved. Expected heads:
    - #18 3d51968 · #19 cd431a4 · #20 45d6251 · #21 f021d35 · #22 fa1945c · #23 bdd72a6 · #24 e9b8f7c
    - #25 0927c92 · #26 16ed03e · #29 20086a3 · #30 fffc7cf · #31 52619f4 · #32 0b83703 · #34 fb4d411
    - #35 62aae69 · #37 6014c61 · #38 bdc2bd7 · #39 be7d9d6 · #40 a87409c · #41 eeac3c2 · #43 867563b
- **Check before pushing:**
  - `python3 -I scripts/check-i18n.py`
  - `tests/{multiview,multilayout,videocue,denoise}/run.sh`
  - `git status` shows nothing from the "Don't commit" list.
- **Installers:** use them as is. If you rebuild, use build **211**.
- **Release notes:** `docs/RELEASE-NOTES-2.5.1.md` / `.ko.md` / `-GITHUB.md`
  - Use §5 and add the thanks line.
  - Say that 2.5.0 was skipped.
  - Screenshots: `docs/screenshots/2.5.1/{ko,en}-{main,audio-mixer}.png`.
- **README:** add 2.5.1 to the thanks line.
- **Manuals (KO + EN), version 2.5.1.** Add:
  - bus sends / own level, bus names and colors, plugins on buses and Master, NR (inputs only)
  - per-output source and overlays
  - recording format
  - Video Cue and Mixer links
  - data sources and the table field
  - the Color Adjust controls
  - the two options (#26, #37)
  - the new API rows (the PRs already add them to FUNCTIONS.md)
- **Publish:** push `main`, then `gh release create v2.5.1 --repo HongMix/HongMix --latest`.
- **Don't:** post PR comments before the operator approves them, or post anything on Reddit.

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks**
  - KO: 이번 버전의 기능 대부분은 @otiumvisuals 님이 기여해 주셨습니다. 감사합니다!
  - EN: Most of this release was contributed by @otiumvisuals — thank you!
- **오디오 / Audio**
  - KO: 입력마다 버스별 레벨, 버스 이름·색, 버스·Master 플러그인(Gate·EQ·컴프레서), 입력용 노이즈 감소(지연 없음).
  - EN: Own send level per input per bus, bus names and colors, plugins on buses and Master (Gate, EQ, compressor), noise reduction for inputs (no added delay).
- **출력 / Outputs**
  - KO: 출력마다 소스 직접 선택, 출력마다 오버레이 빼기, 녹화 해상도·절반 프레임레이트.
  - EN: Any source per output, overlays left off per output, recording resolution and half frame rate.
- **색 보정 / Color Adjust**
  - KO: 노출·대비·하이라이트·섀도·블랙·색온도·틴트, 더 작은 탭, 숫자 칸을 끌어서 조정.
  - EN: Exposure, contrast, highlights, shadows, blacks, temperature and tint in a compact tab; drag a number to change it.
- **원격 링크 / Remote links**
  - KO: Video Cue 리모컨, 음향 감독용 믹서 링크(키 보호, 원격 제어가 켜져 있을 때만).
  - EN: Video Cue remote and an Audio Mixer link for the sound engineer (key-protected, only with remote control on).
- **데이터 소스 / Data sources**
  - KO: Excel·JSON·XML/RSS·텍스트, 표 필드.
  - EN: Excel, JSON, XML/RSS and text; table field.
- **수정 / Fixes**
  - KO: HEVC 녹화가 QuickTime에서 열림, 티커가 부드러움, REC를 끄기 전에 확인, 리플레이 AI 대기 표시, MultiLayout이 AUTO 길이를 따름.
  - EN: HEVC recordings open in QuickTime, smooth ticker, REC asks before stopping, Replay shows when AI waits, MultiLayout follows the AUTO duration.
- **새 옵션 (기본 꺼짐) / New options (off by default)**
  - KO: 흑백 스킨 제목줄 탈리, MultiLayout 상자 입력 소리.
  - EN: title-bar tally in the B&W skin, MultiLayout box audio.
- **참고 / Note**
  - KO: 2.5.0은 건너뛰었습니다. 버스 레벨을 쓴 프로젝트를 2.4.3에서 열면 버스가 원래 레벨로 나갑니다.
  - EN: 2.5.0 was skipped. A project that uses bus send levels opened in 2.4.3 sends the buses at full level.
