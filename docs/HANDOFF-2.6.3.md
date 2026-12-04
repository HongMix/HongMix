# HongMix 2.6.3 — handoff (Claude → GPT)

Date: 2026-12-03 · Repo: GitHub `main` = `73bb587` (v2.6.2, published 2026-12-02).

2.6.3 is **9 community PRs by @otiumvisuals** (#74, #75, #76, #77, #78, #79, #57, #80, #81), merged as merge commits so the contributor's commits keep their author, plus one follow-up patch. The operator chose 2.6.3. Everything new is an option that keeps the 2.6.2 behavior by default.

**For this publish:** the version is **2.6.3, build 219** (217 and 218 were local test builds). The installers are already built and verified (§3).
1. Check their SHA-256 against §1.
2. Merge (§4).
3. Write the docs (§4, §6).
4. Publish.

Don't rebuild unless something is wrong; if you must, use build **220** and ask the operator first.

## 1. State
| What | Value |
|---|---|
| Version | **2.6.3**, build **219** |
| Installers | `~/Desktop/HongMix/HongMix 2.6.3 배포/HongMix-2.6.3.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | see `SHA256.txt` in that folder (DMG, PKG, patch) |
| Merge helpers (outside the repo, **don't commit**) | `…/HongMix 2.6.3 배포/merge/`: `pr79/`, `pr76/`, `pr77/`, `pr78/`, `pr75/`, `pr57/`, `pr80/`, `pr81/` (resolved files), `2.6.3.patch` |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.6.3/*` |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

## 2. What's in 2.6.3
**Merged (9). Each one is an option, and its default keeps 2.6.2 behavior:**

| PR | What | Default | Where |
|---|---|---|---|
| #74 | Input tiles: R chip only on inputs assigned to a Replay CAM, properties button; "Replay source" submenu in the tile ⚙ menu | off | Settings › General |
| #79 | Talent Cue display: strip with the video on air and its time left | off | Talent Cue settings |
| #76 | ON AIR chip (and Companion STREAM key) show a lost stream connection | off | Settings › General |
| #77 | Window › Zoom In / Out / Actual Size (⌘+ / ⌘− / ⌘0) for the main window | 100 % | Window menu |
| #78 | Compact look: top bar without band, hardware strips at clean sizes, segmented transition tabs | off | Settings › General |
| #75 | Advanced chroma key per input (matte, edges, despill, choke, soft edge) | classic key | Input properties › Key |
| #57 | Modules column between the inputs and the audio mixer: Video Cue, Talent Cue, scoreboard, PTZ (with an overview of every camera's presets) … | off ("experimental") | Settings › General |
| #80 | Clock above the transition column | off | Settings › General |
| #81 | MultiLayout: slide the picture inside a Fill box ("Move picture" grip), editor preview as on air, background "None (transparent)" | older boxes as before | MultiLayouts window |

**Not in 2.6.3. These comments are approved by the operator; post them with the others in §4:**
- **#55 Audio Units, reworked:** off by default, out-of-process, watchdog. Off, it's safe. On, 5 problems remain: an autosave UI freeze when the plugin process stalls, double rendering on a chain swap, no fade on wet→dry, a lost pending chain, and in-process loading only logged. We ask the contributor to fix them. Comment only: **don't close it**.
- **#33 Manual:** it describes a menu-bar "Tools › Video Cue / MultiLayouts" menu that doesn't exist, and it overlaps the 2.6.2 manual §3. We ask for changes. Comment only: **don't close it**.
- **Held since 2.5.1:** #42, #27/#28. No comment. (#27 was reworked as "Remote Guests", but it still uses an external service, so it stays held by the operator's decision.)

**Follow-ups in `2.6.3.patch`:**
- **#74:** the setting text says "assigned to a Replay CAM", which is what the code does. It used to say "while recording".
- **#79:** a paused, stopped or reversed media file shows no time left. A negative rate gave a huge number.
- **#76:** `/companion.json` `streamConnected` follows the app option. Before, new STREAM keys turned orange even with the option off.
- **#77:**
  - Monitors (Program, Preview, tiles) size their Metal drawable for the on-screen size, so they're sharp when zoomed. Before, they were 2/3 resolution at 150 %. `setFrameSize` re-sizes the drawable when only the zoom changes.
  - The #57 divider drag is divided by the zoom.
  - Browser clicks were checked with an AppKit test and are already right; there was no change.
- **#75:**
  - No per-frame work when no input uses the advanced key. The edit/air pair is precomputed when the look changes, and a plain flag lets the render thread skip both passes. Before, each input took a lock and copied a struct, twice per frame.
  - Choke and feather are clamped. NaN or a huge value would trap the render thread.
  - All keyed inputs are committed first, then one GPU wait per frame instead of one per input: with 4 keyed 4K inputs the render max went from 27 ms to 21 ms.
- **#81:**
  - A new `MLBox.panFill` field: boxes from older projects read it as off, so a pan they already had keeps its old on-air look. New boxes have it on, and so do boxes where the "Move picture" grip is used.
  - Test added in `tests/multilayout`.
- **#57:**
  - ContentView and BottomBar read a `layoutMixerVisible` flag instead of `bottomLayout`. Before, every layout write re-rendered the whole main window.
  - The scoreboard "+ buttons" field commits on Return.
  - EN copy fix.
- Version 2.6.3 / 219.

## 3. Verification (`docs/test-results/2.6.3/`)
See `verification.md` and `perf.log` there.

| | 2.6.2 | 2.6.3 (219) |
|---|---|---|
| Program drops: steady / 20 fades / 10 cuts | 0/0/0 ×3 | 0/0/0 ×4 |
| Speaker opened at launch | 0 | 0 |
| HongMix GPU | 12.4–13.9 % | 12.7–14.1 % |
| Launch crashes | 0/12 | 0/24 |
| Browser added while 4 clips decode | — | 0/10 |
| Soak, a switch every 3 s | — | defaults 10 min: 0 drops, RSS flat at ~765 MB, 0 crashes · all new options on 5 min: 0 drops, ~755 MB, 0 crashes |

- **Advanced key:** 4 HD keyed sources 10–15 ms, 2 4K keyed sources 14–16 ms, 4 4K keyed sources 21–22 ms (over 16.7 ms), all with 0 drops.
- **Tests:** 23/23 pass (`test-all.sh`), plus `check-i18n`.
- **Release:** `hdiutil` VALID, codesign OK, CEF bundled, no `/Users/` beyond libndi and CEF.
- **Not run:**
  - zoom / modules / compact checked on screen by eye
  - screenshots

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 73bb587 (= origin/main)
M="$HOME/Desktop/HongMix/HongMix 2.6.3 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)                                  # three lines OK, else stop
for n in 74 79 76 77 78 75 57 80 81; do git fetch origin pull/$n/head:pr$n; done
res() { git merge --no-ff --no-commit pr$1; }                              # conflicts expected; files copied next
git merge --no-ff pr74 -m "Merge PR #74 by @otiumvisuals"
for n in 79 76 77; do res $n; cp "$M"/pr$n/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #$n by @otiumvisuals"; done
res 78; cp "$M"/pr78/en.json Resources/; cp "$M"/pr78/AboutView.swift Sources/App/UI/
git add Resources/en.json Sources/App/UI/AboutView.swift; git commit -m "Merge PR #78 by @otiumvisuals"
res 75; cp "$M"/pr75/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #75 by @otiumvisuals"
res 57; cp "$M"/pr57/en.json Resources/; cp "$M"/pr57/AboutView.swift Sources/App/UI/; cp "$M"/pr57/HongMixApp.swift Sources/App/
git add Resources/en.json Sources/App/UI/AboutView.swift Sources/App/HongMixApp.swift; git commit -m "Merge PR #57 by @otiumvisuals"
res 80; cp "$M"/pr80/en.json Resources/; cp "$M"/pr80/AboutView.swift Sources/App/UI/
git add Resources/en.json Sources/App/UI/AboutView.swift; git commit -m "Merge PR #80 by @otiumvisuals"
res 81; cp "$M"/pr81/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #81 by @otiumvisuals"
git apply "$M/2.6.3.patch"; git add Sources Resources tests
git commit -m "HongMix 2.6.3: PR follow-ups (no per-frame cost when off, sharp zoomed monitors, safety fixes), build 219"
git add docs/HANDOFF-2.6.3.md docs/test-results/2.6.3   # plus release notes / manuals / README
git commit -m "Release HongMix 2.6.3"
```
- **Merge order matters:** 74 → 79 → 76 → 77 → 78 → 75 → 57 → 80 → 81, exactly as above. The resolved files in `merge/` were made in this order and only fit it.
- **Stop and ask the operator if any of these happens:**
  - `main` isn't `73bb587`, or `git status` shows anything outside the "Don't commit" list
  - a SHA-256 differs
  - a merge conflicts somewhere else than: #79 #76 #77 #75 #81 (en.json), #78 #80 (en.json, AboutView.swift), #57 (en.json, AboutView.swift, HongMixApp.swift). #74 merges cleanly.
  - `git diff --name-only --diff-filter=U` is not empty before a commit
  - `git apply` fails
  - a PR head moved. Expected heads:
    - #74 73639c8 · #79 6e636e2 · #76 607b90d · #77 aa61730
    - #78 7f386b9 · #75 f323df8 · #57 55f8f3e · #80 8565ed8 · #81 1c37996
- **Check before pushing:**
  - `python3 -I scripts/check-i18n.py`
  - `bash scripts/test-all.sh` (needs `brew install ffmpeg srt pkgconf`). `replay_store` and `mediaprobe` are timing-based: rerun once if one misses.
- **Release notes:** `docs/RELEASE-NOTES-2.6.3.md` / `.ko.md` / `-GITHUB.md`, from §5 plus the thanks line.
- **README:** add 2.6.3 to the thanks line.
- **Manuals (KO + EN, .md and .txt), version 2.6.3.** Add the §6 items.
- **Publish:** push `main`, then `gh release create v2.6.3 --repo HongMix/HongMix --latest` with the DMG and PKG from the delivery folder.
- **PR comments (approved by the operator):** after the release, post `…/HongMix 2.6.3 배포/PR-댓글/prNN.md` as they are.
  ```bash
  cd "$HOME/Desktop/HongMix/HongMix 2.6.3 배포/PR-댓글"
  for n in 74 79 76 77 78 75 57 80 81 55 33; do gh pr comment $n --repo HongMix/HongMix --body-file pr$n.md || { echo "#$n failed — stop"; break; }; done
  ```
  - Before posting, check that #74 #79 #76 #77 #78 #75 #57 #80 #81 show as Merged. If one is still Open, don't post on it and tell the operator.
  - #55 and #33 get a comment only: don't close them.
  - When rerunning after a failure, leave out the ones already posted.
- **Don't:**
  - reply to issue #45
  - post on Reddit
  - comment on #42, #27, #28 or the closed #58

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks**
  - KO: 이번 버전도 @otiumvisuals 님이 기여해 주셨습니다(9개 PR). 감사합니다!
  - EN: Again contributed by @otiumvisuals (9 PRs) — thank you!
- **새 옵션 (모두 기본은 이전 버전과 같음) / New options (all keep the previous behavior by default)**
  - KO:
    - 고급 크로마키(입력 속성 › 키 › 방식)
    - 메인 창 확대·축소(윈도우 메뉴, ⌘+ / ⌘− / ⌘0)
    - 간결한 모습
    - 모듈 열(실험적): 입력과 믹서 사이에 Video Cue·Talent Cue·스코어보드·PTZ
    - ON AIR 표시에 송출 끊김 표시
    - Talent Cue 화면에 방송 중 영상과 남은 시간
    - 입력 타일 R 칩은 리플레이 CAM으로 지정된 입력에만, 속성 버튼
    - 트랜지션 열 위에 시계
    - MultiLayout: Fill 상자 안에서 영상 밀기, 투명 배경
  - EN:
    - Advanced chroma key (Input properties › Key › Mode)
    - main-window zoom (Window menu, ⌘+ / ⌘− / ⌘0)
    - compact look
    - Modules column (experimental): Video Cue, Talent Cue, scoreboard and PTZ between the inputs and the mixer
    - ON AIR chip shows a lost stream connection
    - Talent Cue display strip with the video on air and its time left
    - input-tile R chip only for inputs assigned to a Replay CAM, and a properties button
    - a clock above the transition column
    - MultiLayout: slide the picture inside a Fill box, transparent background
- **참고 / Note**
  - KO: 고급 크로마키를 쓴 프로젝트를 2.6.2 이하에서 열면 기존 키로 돌아갑니다(같은 키 색).
  - EN: A project that uses the advanced chroma key opens in 2.6.2 or earlier with the classic key (same key color).

## 6. What users must install or set up
**Nothing new to install in 2.6.3.** The 2.6.2 list still applies (README "Extra installs"): OMT library, Blackmagic Desktop Video, Remote control for Companion.

Document these in the manuals:
- **Where each new option is (§2 table) and its default**
- **Advanced chroma key**
  - Input properties › Key › Mode "Advanced" (classic stays the default).
  - Each keyed input costs GPU while the key is on.
  - Measured at 1080p59.94, all keyed inputs playing and visible, 0 drops in every 30 s run. Render max: 4 keyed 1080p 10–15 ms, 2 keyed 4K 14–16 ms (about the limit), 4 keyed 4K 21–22 ms, which is over the 16.7 ms frame time. Put that in the manual: up to 4 keyed HD sources or 2 keyed 4K sources. Figures: `docs/test-results/2.6.3/verification.md`.
- **Window zoom:** ⌘+ / ⌘− / ⌘0. The largest step is capped to what fits the screen.
- **Modules layout (experimental)**
  - It changes the bottom row.
  - Turn it off to get the 2.6.2 layout back.
