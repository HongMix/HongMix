# HongMix 2.6.4 — handoff (Claude → GPT)

Date: 2026-12-04 · Repo: GitHub `main` = `18469ac` (v2.6.3, published 2026-12-03).

2.6.4 is **4 community PRs by @otiumvisuals** (#82, #33, #55, #83), merged as merge commits so the contributor's commits keep their author, plus one follow-up patch (our fixes to the PRs and 6 bug fixes found in a review of 2.6.3). The operator chose 2.6.4. Everything that changes what the operator sees or hears is an option that keeps the 2.6.3 behavior by default.

**For this publish:** the version is **2.6.4, build 221**. Build 220 was made before #83 arrived and is not published; its files are kept in `…/HongMix 2.6.4 배포/이전 빌드 220 (배포 안 함, 221로 대체)/`, so don't upload them. The installers are already built and verified (§3).
1. Check their SHA-256 (§1).
2. Merge (§4). All four PRs merge **without conflicts**, so there are no resolved files this time, only the patch.
3. Write the docs (§4, §6).
4. Publish.

Don't rebuild unless something is wrong; if you must, use build **222** and ask the operator first.

## 1. State
| What | Value |
|---|---|
| Version | **2.6.4**, build **221** |
| Installers | `~/Desktop/HongMix/HongMix 2.6.4 배포/HongMix-2.6.4.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | `SHA256.txt` in that folder (DMG, PKG, patch) |
| Merge helper (outside the repo, **don't commit**) | `…/HongMix 2.6.4 배포/merge/2.6.4.patch` |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.6.4/*` |
| Don't upload | the build 220 subfolder |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

## 2. What's in 2.6.4
| PR | What | Default | Where |
|---|---|---|---|
| #82 | Performance. Main window: `Ticker` instead of `TimelineView`, so the window is no longer re-laid out 60×/s (always on, no visible change). Video Cue / Talent timers don't tick while nothing runs (always on). NDI output with no receiver skips the copy (always on). **"Lighten unseen inputs"**: web pages at 5 fps and AI background removal on 1 frame in 6 for inputs nobody sees | option **off** | Settings › Playback |
| #33 | Manual (EN + KO): Video Cue and MultiLayouts details in §3, recording resolution / frame rate, stop questions, sharing the audio mixer, new API functions for Companion; FUNCTIONS.md | — | docs |
| #83 | Fix: a control-API request ending in a bare `?` (e.g. `GET /api/?`) crashed the app — anyone on the network could take it down. Same fix in `/stream.mjpg`, `/videocue/thumb`, `/thumb` | always | — |
| #55 | **Audio Unit plugins** on input strips, buses and Master, hosted out of process with a watchdog | option **off** ("experimental") | Settings › On-Air Safety |

**Our follow-ups in `2.6.4.patch`:**
- **#82**
  - The web-page and background-removal parts are behind the option (off): their MultiView tiles look choppy, and a direct cut without Preview can show a picture up to 0.2 s old.
  - Background removal decided "seen" from Program/Preview/overlays only. An input sent straight to an output bus, shown in an input monitor, or inside a virtual input / MultiLayout on air would have gone out at 1/6 rate. It now uses the same rule as titles (`syncTitleUse`), and nothing is lightened while MultiView goes to an output or MultiCorder is on.
  - A page back in use repaints at once (`mc_web_set_fps` invalidates when the rate goes up).
  - NDI without receivers: audio is skipped too (before, up to 1 s of old audio went out with the first frame after a receiver connected). The receiver count is re-read every 6th frame while it is 0, so a new receiver gets pictures in ~0.1 s (was up to 1 s).
  - `Ticker` uses `@ViewState` (`@State` doesn't build with the Command Line Tools on the macOS 27 SDK) and ticks on the period boundary.
- **#33:** `CloseWindow` also takes the `OpenWindow` ids (`videocue`, `multilayouts`, `audiomixer`), as the new manual table says. FUNCTIONS.md updated.
- **#55 (16 fixes + 1, after fault-injection tests):**
  - `AUAudioUnit.instantiate` off main (it blocks while the host is frozen); 15 s "not responding — reload".
  - A frozen host can be recovered: per-strip worker context, Reload abandons a stuck worker (Master too).
  - NaN/Inf from a plugin is never copied into the mix; non-noErr render results are counted and shown.
  - Settings made during the show survive a dropped unit (crash, trip, reload, option off→on). Opening a project starts from the file (`AUHost.projectWillLoad`).
  - Virtual inputs don't copy plugin slot ids (two strips sharing one unit); a replaced input's old box can't run the same unit.
  - Master has its own deadline; off-air inputs fade back in; latency > 5 ms warning; state read only when it changed; reorder fade, retired chains and bypass-at-load fixes.
  - Option off: units released for every strip, "AU n" greyed with a tooltip, pre-show check lists strips with plugins that are off, `au` written only when a strip has plugins (projects without plugins are byte-for-byte as in 2.6.3).
- **Bug fixes from a review of 2.6.3:**
  - **Crash:** `SetClockCountdown` with `inf`, `nan` or a huge value (API/Companion) trapped the Clock input on the next frame. Values are limited to 0…100 h, and the clock face never traps on a bad saved value.
  - **Crash:** scoreboard score / clock with huge API values overflowed (`ScoreboardScore Value=A,+9223372036854775807`).
  - Scoreboard game clock froze while a menu was open or a fader/divider was dragged (timer in `.common` mode now).
  - Input Settings preview applied the advanced chroma key twice (choke/feather doubled; "Show matte" didn't match the air); it now keys the frame before the on-air key.
  - On take, a waiting advanced-key change dropped the input's layers / AI background removal / virtual-set foreground in Preview; the waiting key is shown only when the keyed camera is the whole picture.
  - The advanced key kept its source texture alive until the GPU had read it (Metal rule; before it was released right after commit).
  - The chroma-key preview frees its frames and pool (~100 MB at 4K) when Input Settings closes.
  - Tests added in `tests/clock` and `tests/modules`.
- **#83:** merged as it is. We searched for the same `split(…)[1]` pattern elsewhere (none) and reproduced the crash on 2.6.3 with one raw `GET /api/?`.
- Version 2.6.4 / 221.

**Not in 2.6.4 (no comment):** #42, #27, #28 — held by the operator's decision. #42 (d3d53c5) is only a merge of main; the reason it was held (sound cut after changing channels) is not addressed.

## 3. Verification (`docs/test-results/2.6.4/`)
2.6.3 = build 219 from /Applications. 2.6.4 was measured on release build 220, then the main checks were repeated on the final build **221** (= 220 + #83). See `verification.md`, `perf264.log` (220), `perf221.log` (221), `soak264.log`, `au.log`.

| | 2.6.3 | 2.6.4 build 220 | 2.6.4 build **221** |
|---|---|---|---|
| Operator's project: drops steady / 20 fades / 10 cuts | 0/0/0 ×2 | 0/0/0 ×2 | 0/0/0 ×2 |
| Speaker opened at launch | 0 | 0 | 0 |
| HongMix GPU (operator's project) | 8.9–9.0 % | 8.9–9.0 % | 8.2–8.7 % |
| 3 animated web pages off air + NDI out, no receiver: CPU (HongMix + helpers) | 60–66 % | option off 60–62 % · **on 40–41 %** | off 63 % · **on 40 %** |
| Same, drops / cut straight to a page | 0 / 0 | 0 / 0 | 0 / 0 |
| Advanced key, 4 × 1080p keyed | render 11 ms, 0 drops | render 11 ms, 0 drops | — |
| Launch crashes | — | 0/24 | 0/12 |
| Browser added while 4 clips decode | — | 0/10 | — |
| Raw `GET /api/?` (and 7 other bare-`?` forms) | **crash** (EXC_BREAKPOINT) | — | all answer, 0 crashes |
| Soak, a fade or cut every 3 s, defaults | — | 10 min: 0 drops, render ≤ 16 ms, RSS ~724 MB flat, 0 crashes | 5 min: 0 drops, render ≤ 7 ms, ~722 MB, 0 crashes |
| Soak, all options + Audio Units (Master limiter, delay on program input) | — | 5 min: 0 drops, render ≤ 7 ms, ~710 MB, 0 crashes | 5 min: 0 drops, render ≤ 5 ms, ~721 MB, 0 crashes |

**Audio Units (`au.log` on 220, repeated in `perf221.log` on 221):** the contributor's `app_test.py` 7/7. `kill -9` of the plugin host: sound goes on dry, app alive, 0 drops. `SIGSTOP`: API answers in 19–25 ms, autosave and adding a plugin while frozen don't block, 0 drops. Option off with 4 plugins in the project: no plugin host starts.

- **Tests:** 24/24 (`test-all.sh`, new `audiounits`), `check-i18n` passes.
- **Release 221:** `hdiutil` VALID, codesign OK, CEF bundled, same libraries as 2.6.3, FFmpeg LGPL, `/Users/` only in libndi (and CEF).
- **Rehearsal:** the exact §4 commands on a fresh clone at `18469ac` with PR heads from GitHub: SHA OK, heads as listed, 4 clean merges, patch applies, tree identical to the tested one.
- **Soak note:** a first soak on 220 was spoiled by the Mac sleeping with the lid closed (`soak264-lidclosed.log`); all soaks above ran with sleep blocked.
- **Not run:** checks by eye on screen, screenshots, a third-party (non-Apple) Audio Unit, a real NDI receiver connecting later.

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 18469ac (= origin/main)
M="$HOME/Desktop/HongMix/HongMix 2.6.4 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)                                  # three lines OK, else stop
for n in 82 33 55 83; do git fetch origin pull/$n/head:pr$n; done
for n in 82 33 55 83; do git rev-parse --short pr$n; done                   # must print 16bec3f 51abd11 0af0219 1a8ce6c
for n in 82 33 55 83; do git merge --no-ff pr$n -m "Merge PR #$n by @otiumvisuals" || { echo "conflict in #$n — stop"; break; }; done
git apply "$M/2.6.4.patch"; git add Sources Resources tests docs
git commit -m "HongMix 2.6.4: PR follow-ups (unseen-input option, NDI audio, Audio Unit recovery, crash fixes), build 221"
git add docs/HANDOFF-2.6.4.md docs/test-results/2.6.4   # plus release notes / manuals / README
git commit -m "Release HongMix 2.6.4"
```
- **Merge order:** 82 → 33 → 55 → 83. The patch was made on that tree.
- **Stop and ask the operator if:**
  - `main` isn't `18469ac`, or `git status` shows anything outside the "Don't commit" list (apart from this file and `docs/test-results/2.6.4`)
  - a SHA-256 differs
  - any merge conflicts (none is expected)
  - `git apply` fails
  - a PR head moved (expected: #82 `16bec3f`, #33 `51abd11`, #55 `0af0219`, #83 `1a8ce6c`). The contributor keeps pushing; if one moved, don't merge, tell the operator.
- **Check before pushing:** `python3 -I scripts/check-i18n.py`; `bash scripts/test-all.sh` (needs `brew install ffmpeg srt pkgconf`; `replay_store` and `mediaprobe` are timing-based, rerun once if one misses).
- **Release notes:** `docs/RELEASE-NOTES-2.6.4.md` / `.ko.md` / `-GITHUB.md`, from §5.
- **README:** add 2.6.4 to the thanks line.
- **Manuals (KO + EN, .md and .txt), version 2.6.4:** add the §6 items. #33 already adds its sections to the .md manuals; regenerate / update the .txt manuals to match.
- **Publish:** push `main`, then `gh release create v2.6.4 --repo HongMix/HongMix --latest` with the DMG and PKG from the delivery folder.
- **PR comments (operator-approved text):** after the release, check that #82, #33, #55, #83 show as Merged, then:
  ```bash
  cd "$HOME/Desktop/HongMix/HongMix 2.6.4 배포/PR-댓글"
  for n in 82 33 55 83; do gh pr comment $n --repo HongMix/HongMix --body-file pr$n.md || { echo "#$n failed — stop"; break; }; done
  ```
  When rerunning after a failure, leave out the ones already posted.
- **Don't:** reply to issue #45; post on Reddit; comment on #42, #27, #28.

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks**
  - KO: 이번 버전도 @otiumvisuals 님이 기여해 주셨습니다(4개 PR). 감사합니다!
  - EN: Again contributed by @otiumvisuals (4 PRs) — thank you!
- **새 기능 (옵션, 기본 꺼짐) / New (options, off by default)**
  - KO:
    - Audio Unit 플러그인 (실험적): 입력·버스·Master 채널에 macOS Audio Unit 효과를 겁니다. 플러그인은 HongMix 밖의 별도 프로세스에서 돌고, 느리거나 멈춘 플러그인은 원음으로 건너뜁니다(설정 › 방송 안전).
    - 안 보이는 입력은 가볍게: 어디에도 안 보이는 웹 페이지는 5 fps, AI 배경 제거는 6장에 1번(설정 › 재생 설정)
  - EN:
    - Audio Unit plugins (experimental): macOS Audio Unit effects on input strips, buses and Master, hosted in a separate process; a slow or stuck plugin is skipped and the sound goes on dry (Settings › On-Air Safety)
    - Lighten unseen inputs: web pages nobody sees at 5 fps, AI background removal on 1 frame in 6 (Settings › Playback)
- **빨라진 것 (항상) / Faster (always)**
  - KO: 메인 창이 초당 60번 다시 그려지지 않음, 수신자 없는 NDI 출력은 복사하지 않음, 멈춘 타이머는 다시 그리지 않음
  - EN: the main window is no longer re-laid out 60 times a second; an NDI output with no receiver isn't copied; stopped timers don't redraw
- **고친 것 / Fixed**
  - KO:
    - 끝이 `?`로 끝나는 API 요청 하나로 앱이 꺼지던 문제(#83, 같은 네트워크의 누구나 가능)
    - API로 시계 카운트다운에 비정상 값을 보내면 앱이 꺼지던 문제
    - 스코어보드 점수·시계에 아주 큰 값을 보내면 앱이 꺼지던 문제
    - 메뉴를 열거나 페이더를 끄는 동안 스코어보드 시계가 멈추던 문제
    - 입력 설정 미리보기에서 고급 크로마키가 두 번 적용되던 문제
    - 고급 키 변경 대기 중 Preview에서 레이어·배경 제거가 빠지던 문제
    - NDI 수신자가 새로 붙을 때 묵은 소리가 나가던 문제(#82 작업 중 발견)
    - `CloseWindow`가 `videocue` 같은 창 id를 받지 않던 문제
  - EN:
    - one API request ending in a bare `?` crashed the app (#83; anyone on the network could do it)
    - a bad clock countdown value from the API crashed the app
    - huge scoreboard score / clock values crashed the app
    - the scoreboard clock froze while a menu was open or a fader was dragged
    - the Input Settings preview applied the advanced chroma key twice
    - a waiting advanced-key change dropped layers / background removal in Preview
    - old audio when an NDI receiver connects (found while reviewing #82)
    - `CloseWindow` didn't take window ids such as `videocue`
- **설명서 / Manual:** Video Cue·MultiLayouts 상세, 녹화 해상도·프레임레이트, 믹서 공유 링크, Companion용 새 API 함수 / Video Cue and MultiLayouts details, recording resolution and frame rate, mixer share link, new API functions for Companion

## 6. What users must install or set up
**Nothing new to install in 2.6.4.** The 2.6.2 list still applies (README "Extra installs"): OMT library, Blackmagic Desktop Video, Remote control for Companion.

Document these in the manuals:
- **Audio Unit plugins (experimental)**
  - Turn on: Settings › On-Air Safety › "Audio Unit plugins (experimental)". Off (default) = no plugins are loaded at all, as in 2.6.3.
  - Plugins: Apple's built-in effects (AUPeakLimiter, AUDelay, AULowpass …) are always there. Other plugins must be **Audio Unit (AU) effects installed on the Mac by the user** (usually in `/Library/Audio/Plug-Ins/Components` or `~/Library/Audio/Plug-Ins/Components`); VST/VST3 are not supported. HongMix does not install or download any plugin.
  - Plugins run in a separate macOS process. A plugin that only loads inside the app (in-process) is refused.
  - A plugin that is too slow, stops, or crashes is skipped and the channel goes on with the dry sound; the slot menu shows it, and "Reload" tries again.
  - Plugins with more than 5 ms latency show a warning: their delay isn't compensated when HongMix switches to the dry sound.
  - A project with plugins opened with the option off: the plugins stay in the project but are not used ("AU n" greyed), and the pre-show check lists them.
  - Test every plugin before a show; a heavy plugin chain on Master uses part of each audio block's time.
  - API: #55 didn't document its functions. Add an "Audio Unit" table to `docs/FUNCTIONS.md` and take `AudioPluginShow` out of the "not implemented yet" list (line ~255). Formats, from `APIFunctions.swift`. Use `Input=…` for an input, or start `Value` with a bus (`Master`, `A`…`G`):
    - `AudioPluginAdd Input=2 Value=aufx:lmtr:appl`. The plugin's name also works, for example `Value=Master,AUPeakLimiter`. At most 8 per strip.
    - `AudioPluginRemove Value=Master,1`: removes slot 1.
    - `AudioPluginBypass Input=2 Value=1[,on|off]`: toggles when no state is given.
    - `AudioPluginParam Input=2 Value=1,cutoff,200`: slot, parameter, value.
    - `AudioPluginShow Input=2 Value=1`: the plugin's own window.
    - `AudioPluginManager`: opens the plugin manager.
- **Lighten unseen inputs** (Settings › Playback, off): what it does and the two side effects (choppy MultiView tiles; a direct cut without Preview can show a picture up to 0.2 s old). Not used while MultiView goes to an output or MultiCorder is on.
- **NDI output:** with no receiver nothing is sent; a receiver that connects gets pictures within about 0.1 s.
- **`CloseWindow`** takes the window title or the `OpenWindow` id.
