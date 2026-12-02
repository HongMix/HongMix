# HongMix 2.6.2 — handoff (Claude → GPT)

Date: 2026-12-01 · Repo: GitHub `main` = `794a340` = v2.5.1 (published).

2.6.2 is **26 community PRs by @otiumvisuals**, merged as merge commits so the contributor's commits keep their author, plus one follow-up patch. The operator chose the version number. 2.6.0 and 2.6.1 were prepared but never published; 2.6.2 contains both. Builds 211–215 were local test builds.

**For this publish:** the version is **2.6.2, build 216**, and it doesn't change. The installers are already built and verified (§3).
1. Check their SHA-256 against §1.
2. Merge (§4).
3. Write the docs (§4, §6).
4. Publish.

Don't rebuild unless something is wrong.

## 1. State
| What | Value |
|---|---|
| Version | **2.6.2**, build **216** |
| Installers | `~/Desktop/HongMix/HongMix 2.6.2 배포/HongMix-2.6.2.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | DMG `df8263b3114ce67216d4457cb1661e0a871661417a20cb4f22c78e97416b20d8` · PKG `a7e84aa10976b927c7b9ceb4bc8ecf9ed9da44bfa997973284c55624ce7022e0` |
| Merge helpers (outside the repo, **don't commit**) | `~/Desktop/HongMix/HongMix 2.6.2 배포/merge/`: `pr52/`, `pr53/`, `pr64/`, `pr68/`, `pr70/` (resolved files), `2.6.2.patch` (sha256 `b1722990…a231a7af`) |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.6.2/*` |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

Rehearsed (`docs/test-results/2.6.2/rehearse262.sh`) on a clone at `794a340` with the PR heads fetched from GitHub. The result is identical to the tested tree: Sources, Resources, tests, scripts, docs, companion-module, .github.

## 2. What's in 2.6.2
**Merged (26):**
- **Fixes**
  - #44 key/fill leaves out the stinger
  - #60 crash fixes: preload use-after-free, List switch, NaN API numbers
  - #67 disk full with no backup: the file ends at its last good fragment
  - #71 NDI reconnect, decoder lock, tail seek, texture memory
  - #62 MultiView name race, upscaler teardown
  - #66 images load off the main thread
- **Inputs**
  - #48 Clock input and "never on air"
  - #53 OMT input (libomt not bundled)
  - #50 Add Input by category
  - #69 USB 2.0 warning in the pre-show check
- **Outputs / canvas**
  - #51 rotation and mirroring
  - #52 canvas size and frame rate (vertical is "experimental"; capped at UHD pixels)
- **Video Cue**
  - #46 lists, groups, pause, drag and drop, save / load
  - #68 media check in a separate process
- **Data / look**
  - #54 data sources
  - #49 MultiView labels
  - #56 hardware look for Talent Cue and MultiView
- **Safety / control**
  - #59 session backups and the ⌘N / Open confirmation
  - #61 API security
  - #65 app log
  - #72 `/companion.json` and Talent API
  - #73 Companion module (separate folder)
- **Tooling:** #64 CI and `scripts/test-all.sh`.
- **Options (old behaviour by default):**

  | Option | Default |
  |---|---|
  | #47 first click acts | off |
  | #49 labels bottom center | off |
  | #61 TCP password rule | off |
  | #62 audio follows device clock | off |
  | #63 one tally rule | off |
  | #70 changes on take | off (default stays direct live) |
  | #59 confirm ⌘N / Open while live | **on** (operator's decision) |

**Not in 2.6.2.** Post nothing until the operator approves the drafts.
- #55 Audio Units: plugins run in-process on the mixer thread (on-air crash risk). It needs out-of-process hosting, auto-bypass, glitch-free chain swaps, a missing-plugin warning and an experimental label. Its new commit 8e68e08 is safe, but none of these points is done.
- #57 Modules column: it changes the default look and redraws the whole main window.
- #42, #27/#28, #33: held since 2.5.1.
- #58 Virtual Camera: **closed by its author on 2026-11-30 without merging**. Not merged; nothing posted.
- #53 commit `c96f881`'s make-dmg download is not used: its line sits above `#!/bin/bash`, and we don't bundle libomt/libvmx. It is merged with the PR but reverted in the patch.

**Follow-ups in `2.6.2.patch`, by PR:**
- **#54:** the selected row is clamped after the header or rows↔columns toggles.
- **#48:**
  - The countdown field no longer reformats while typing.
  - A never-on-air input can't land in Preview after a transition.
  - "color".
- **#50:** Clock and OMT get their categories.
- **#49:** "Bottom left / Bottom center" option.
- **#56:** prominent keys only in the hardware look.
- **#47:** option.
- **#51:** rotated output window 1 reopens at 9:16; no per-frame dictionary write when nothing is rotated.
- **#46:**
  - The drop half uses the measured row height.
  - A gap drop doesn't move cues.
  - Folder and list loading happen off the main thread.
- **#52:** UHD pixel cap, fps 1–120 (API and project ids), "experimental" label for vertical.
- **#53:**
  - MIT notice.
  - Resampler state carried across packets (44.1 kHz).
  - Unsupported-codec status.
  - 40 ms receive wait; retry wait in 40 ms steps.
- **#59:** no backup rotation when the session is unchanged; the confirmation is an option (on).
- **#65:**
  - URLs redacted to scheme + host (stream keys, SRT passphrases, link keys).
  - FFmpeg lines get their own 3/s budget.
  - Show Log opens the folder when no file exists yet.
- **#66:** Video Cue decks, frames and backgrounds load stills synchronously.
- **#61:** TCP rule option (off); the link buttons keep the mode ("lan"); remote snapshots overwrite in ~/Pictures/HongMix.
- **#62:** device clock option (off); target = cushion + 2048 frames.
- **#63:**
  - Tally option (off).
  - The on-air set is computed outside the render lock, lazily.
- **#64:** conflict only.
- **#68:** ported onto #46.
  - GO never waits for a check.
  - Stills aren't checked.
  - The operator's GO on an unusable cue does nothing (beep + log); only auto-next skips.
  - Timeouts aren't cached.
  - One probe at a time, background QoS; no file access on the GO path.
- **#69:** warn only for USB 3-capable devices (bcdUSB ≥ 3.0) running at USB 2.0.
- **#70:**
  - Applying held changes ends a running AUTO slide (no frozen look).
  - Timer in common run-loop modes.
  - Only Program and overlay roots hold changes.
  - "color".
- **#71:** a List seek or restart in the tail doesn't advance the item in Swift (1.5 s hold); NDI reconnect backs off 5→10→20→40 s.
- **#72:** every number finite-checked plus `isValidJSONObject` (a NaN crashed JSONSerialization); adapted to #46 decks.
- **#73:** password field `secret-text`; HELP names the "Devices on the network" mode.

**Ours (pre-existing bug):**
- Launch crash about 1 in 12 with a browser input and Video Cue, EXC_BREAKPOINT inside CEF.
- Fix: the CEF framework is loaded at app start (`mc_web_preload`, before any engine thread), and project load initialises CEF before Video Cue starts its decoders.

New EN strings use US spelling. The option captions say "as before" (2.6.0 was never published). Version 2.6.2 / 216.

## 3. Verification (`docs/test-results/2.6.2/`)
| | 2.5.1 | 2.6.0 cand. | 2.6.2 (216) |
|---|---|---|---|
| Program drops: steady / 20 fades / 10 cuts | 0/0/0 ×2 | 0/0/0 ×2 | 0/0/0 ×2 |
| Speaker opened at launch | 0 | 0 | 0 |
| HongMix GPU | 15.5–16.0 % | 15.9 % | 13.7–16.0 % |
| Launch crashes (operator project) | 0/12 | 1/12 | 0/24 (also 0/24 on 215) |
| Browser added while 4 clips decode | — | 0/15 | 0/10 (0/15 on 215) |

- UI stall is the same across the three.
- **Tests:**
  - `scripts/test-all.sh`: 21/21 pass, plus tail_seek and rec_safety.
  - Contributor app tests pass: clock, canvas, videocue, datasources.
- **Release 216:** `hdiutil` VALID, codesign OK, CEF bundled, no `/Users/` paths beyond libndi and CEF (as in 2.5.1).
- **Not run:**
  - OMT with a real sender
  - the Companion module itself
  - the new options turned on, measured on air
  - screenshots
- Operator data was restored byte-identically.

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 794a340
M="$HOME/Desktop/HongMix/HongMix 2.6.2 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
for n in 44 54 48 50 49 56 47 51 46 52 53 60 67 64 59 65 66 61 62 63 69 71 73 72 70 68; do git fetch origin pull/$n/head:pr$n; done
mrg() { git merge --no-ff pr$1 -m "Merge PR #$1 by @otiumvisuals"; }
res() { git merge --no-ff --no-commit pr$1; }                              # conflicts expected; files copied next
for n in 44 54 48 50 49 56 47 51 46; do mrg $n || break; done
res 52; cp "$M"/pr52/APIFunctions.swift Sources/App/Engine/; cp "$M"/pr52/OutputsSheet.swift Sources/App/UI/
git add Sources/App/Engine/APIFunctions.swift Sources/App/UI/OutputsSheet.swift; git commit -m "Merge PR #52 by @otiumvisuals"
res 53; cp "$M"/pr53/AudioMixer.swift "$M"/pr53/InputModel.swift Sources/App/Engine/; cp "$M"/pr53/InputEditorSheet.swift Sources/App/UI/
git add Sources/App/Engine/AudioMixer.swift Sources/App/Engine/InputModel.swift Sources/App/UI/InputEditorSheet.swift; git commit -m "Merge PR #53 by @otiumvisuals"
for n in 60 67; do mrg $n || break; done
res 64; cp "$M"/pr64/build-cli.sh scripts/; git add scripts/build-cli.sh; git commit -m "Merge PR #64 by @otiumvisuals"
for n in 59 65 66 61 62 63 69 71 73 72; do mrg $n || break; done
res 70; cp "$M"/pr70/APIFunctions.swift Sources/App/Engine/; git add Sources/App/Engine/APIFunctions.swift; git commit -m "Merge PR #70 by @otiumvisuals"
res 68; cp "$M"/pr68/VideoCue.swift "$M"/pr68/VideoCueLogic.swift Sources/App/Engine/; cp "$M"/pr68/VideoCueWindow.swift Sources/App/UI/; cp "$M"/pr68/en.json Resources/
git add Sources/App/Engine/VideoCue.swift Sources/App/Engine/VideoCueLogic.swift Sources/App/UI/VideoCueWindow.swift Resources/en.json
git commit -m "Merge PR #68 by @otiumvisuals"
git apply "$M/2.6.2.patch"; git add Sources Resources scripts tests companion-module docs/THIRD-PARTY-NOTICES.txt docs/manual
git commit -m "HongMix 2.6.2: PR follow-ups (options keep the old behavior by default, safety fixes, launch crash fix), build 216"
git add docs/HANDOFF-2.6.2.md docs/test-results/2.6.2   # plus release notes / manuals / README
git commit -m "Release HongMix 2.6.2"
```
- **Stop and ask the operator if any of these happens:**
  - `main` isn't `794a340`, or `git status` shows anything outside the "Don't commit" list
  - a merge conflicts other than #52 #53 #64 #70 #68
  - `git diff --name-only --diff-filter=U` is not empty before a commit
  - `git apply` fails
  - a PR head moved. Expected heads:
    - #44 17f2254 · #54 a991b6e · #48 c2e05f8 · #50 28133cc · #49 42ccc87 · #56 5e006e2 · #47 e96b9bd
    - #51 f693aa3 · #46 8d3f072 · #52 b897778 · #53 7084907 · #60 ffbd2ca · #67 a5fbcf3
    - #64 6b6c14a · #59 7011d86 · #65 2dd0b5b · #66 0c9af8b · #61 9c1a19b · #62 d832cb1 · #63 b7cfc45
    - #69 049ef0a · #71 4c6fde4 · #73 77c1dc4 · #72 3f6d8eb · #70 4d1d821 · #68 eea6922
- **Check before pushing:**
  - `python3 -I scripts/check-i18n.py`
  - `bash scripts/test-all.sh`. `replay_store` is timing-based: rerun it once if it misses its 1 ms bound.
  - `git status` shows nothing from the "Don't commit" list.
- **Installers:** use them as they are. If you rebuild, use build **217**.
- **Release notes:** `docs/RELEASE-NOTES-2.6.2.md` / `.ko.md` / `-GITHUB.md`, from §5 plus the thanks line. Under the thanks line, put the "Before you update" box from §6. Say that 2.6.0 and 2.6.1 were never published.
- **README:** add 2.6.2 to the thanks line, and make the README changes in §6 (the "Zero setup" line is no longer true).
- **Manuals (KO + EN), version 2.6.2.** Add:
  - the new inputs (Clock, OMT), never on air, canvas and frame rate, rotation
  - **OMT install steps:** paste the KO / EN text from `~/Desktop/HongMix/HongMix 2.6.2 배포/OMT-설치-안내.md` into the OMT section of each manual. Users must install libomt themselves; the app only says "not found".
  - Video Cue lists, groups and media check
  - data-source format, loop, rows ↔ columns
  - app log (HongMix › Show Log), session backups
  - remote control "links only" mode and the TCP option
  - the options listed in §2 with their defaults
  - Companion module (`companion-module/README.md`)
- **Publish:** push `main`, then `gh release create v2.6.2 --repo HongMix/HongMix --latest`.
- **Don't:**
  - post PR comments before the operator approves them (drafts: `HongMix 2.6.2 배포/PR-댓글-초안.md`)
  - reply to issue #45 (the operator handles it by email)
  - post on Reddit

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks**
  - KO: 이번 버전도 대부분 @otiumvisuals 님이 기여해 주셨습니다(26개 PR). 감사합니다!
  - EN: Again, most of this release was contributed by @otiumvisuals (26 PRs) — thank you!
- **새 입력 / New inputs**
  - KO: 시계(시각·카운트다운·스톱워치·방송용 시계), OMT(libomt 설치 필요 — 설치 방법: 설명서 › OMT 입력), 입력마다 "방송 금지".
  - EN: Clock (time, countdown, stopwatch, studio clock), OMT (needs libomt installed — how to install: Manual › OMT input), "never on air" per input.
- **캔버스·출력 / Canvas & outputs**
  - KO: 해상도와 프레임레이트 따로 선택, 세로 9:16(실험적), 출력·모니터·창 회전과 반전.
  - EN: Canvas size and frame rate chosen separately, vertical 9:16 (experimental), rotate and mirror any output, monitor or window.
- **Video Cue**
  - KO: 목록 여러 개, 그룹, 일시정지, 끌어 놓기, 저장·불러오기, 별도 프로세스로 미디어 검사.
  - EN: Several lists, groups, pause, drag and drop, save / load, media check in a separate process.
- **원격·연동 / Remote & integrations**
  - KO: '링크만' 접근 모드, Companion 모듈과 /companion.json, Talent Cue API.
  - EN: "Links only" access mode, a Companion module and /companion.json, Talent Cue API functions.
- **안정성 / Stability**
  - KO: 시작 시 드물게 나던 크래시 수정(브라우저 입력과 Video Cue), NDI 재연결, 디스크 가득 참 처리, 크래시 여러 건 수정, 앱 로그(HongMix › 로그 보기, 비밀값은 가림), 세션 백업 3개.
  - EN: Fixed a rare launch crash (browser input with Video Cue), NDI reconnect, disk-full handling, several crash fixes, an app log (HongMix › Show Log, secrets redacted), three session backups.
- **새 옵션 / New options**
  - KO: 출력 중 ⌘N·열기 전에 확인(기본 켜짐). 기본 꺼짐: 뒤 창 첫 클릭 동작, MultiView 이름표 가운데, TCP 비밀번호 규칙, 오디오 장치 클럭 따라가기, 탈리 규칙 하나로, 변경 사항을 다음 전환 때 송출.
  - EN: Ask before New / Open while live (on by default). Off by default: first click acts in windows in the back, MultiView labels at the bottom center, TCP password rule, audio outputs follow the device clock, one tally rule, changes go on air with the next take.
- **참고 / Note**
  - KO: 2.6.0·2.6.1은 배포하지 않고 2.6.2에 합쳤습니다.
  - EN: 2.6.0 and 2.6.1 were not published; they are part of 2.6.2.

## 6. What users must install or set up (put this in README, manuals and release notes)
Ready-to-paste KO / EN text: `~/Desktop/HongMix/HongMix 2.6.2 배포/사용자-준비물-안내.md` (§A README, §B manuals, §C release notes) and `OMT-설치-안내.md`. Summary:

| Feature | Users must | Bundled? |
|---|---|---|
| Basics (cameras, SRT/RTMP, NDI, web browser, recording, streaming) | nothing | yes: FFmpeg, SRT, NDI runtime, CEF |
| **OMT input (#53)** | install `libomt.dylib` + `libvmx.dylib` into `/usr/local/lib` (4 Terminal lines, admin password; verified on the operator's Mac 2026-12-01), restart HongMix, allow Local Network | **no** (operator decision); the app only says "not found" |
| DeckLink cards | install Blackmagic Desktop Video | no (Blackmagic's driver) |
| Companion / Stream Deck | Remote control on, allowed "Devices on the network" ("Links only" blocks them). The vMix module keeps working | — |
| New HongMix Companion module (#73) | Companion 5.1+; not in the module store yet. `npm install` + `npm run package` (Node 22) → import the `.tgz` in Companion. **Not verified by us**: keep the "not yet verified" wording | not in the DMG (repo folder) |
| Remote links (Talent / Video Cue / Mixer) | Remote control on ("Links only" is enough) | — |
| Desktop Capture | Screen & System Audio Recording permission, reopen HongMix | — |
| Google Sheets data source | share as "Anyone with the link" | — |
| First launch | System Settings › Privacy & Security › Open Anyway (ad-hoc, not notarized) | — |

Also document:
- the new settings and their defaults (guide §B-4);
- where the app log and session backups are, the struck-through Video Cue rows, and the USB warning (guide §B-5);
- for developers: `brew install ffmpeg srt pkgconf` for `scripts/test-all.sh`, `HONGMIX_SIGN_ID`, and `scripts/fetch-omt.sh` (guide §A-5).
