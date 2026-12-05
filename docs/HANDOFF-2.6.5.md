# HongMix 2.6.5 — handoff (Claude → GPT)

Date: 2026-12-04 · Repo: GitHub `main` = `069151c` (v2.6.4).

2.6.5 is **5 community PRs by @otiumvisuals** (#84, #85, #42, #28, #27), merged as merge commits so the contributor's commits keep their author, plus one follow-up patch (our fixes to the PRs, and Phase 1 of issue #36). The operator chose 2.6.5 and asked for all of them. Everything that changes what the operator sees or hears is an option, off by default, or a button that does nothing until pressed.

**For this publish:** version **2.6.5, build 222**. The installers are already built and verified (§3).
1. Check the SHA-256 (§1).
2. Merge (§4). **#28 conflicts in two files**; use the resolved files from `merge/resolved/` (the steps below do it).
3. Write the docs (§4, §6).
4. Publish.

Don't rebuild unless something is wrong; if you must, use build **223** and ask the operator first.

## 1. State
| What | Value |
|---|---|
| Version | **2.6.5**, build **222** |
| Installers | `~/Desktop/HongMix/HongMix 2.6.5 배포/HongMix-2.6.5.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | `SHA256.txt` in that folder (DMG, PKG, patch, 2 resolved files) |
| Merge helpers (outside the repo, **don't commit**) | `…/HongMix 2.6.5 배포/merge/2.6.5.patch`, `merge/resolved/en.json`, `merge/resolved/CaptureInputs.swift` |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.6.5/*` |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

## 2. What's in 2.6.5
| PR | What | Default | Where |
|---|---|---|---|
| #84 | Fix: a CUT during a stinger was swapped back at the stinger's cut point | always | — |
| #85 | **Recording disk speed test**: writes up to 6 s to the record folder's disk and compares with what this recording needs (SSD/HDD, connection, file system, FAT32/exFAT warnings) | button | REC ⚙ › under the folder |
| #42 | **Audio interface channels**: choose channels of a multichannel interface for an audio input, or add every channel as its own strip | used only when chosen | Add Input › Audio, input settings |
| #27 | **Remote Guests** through VDO.Ninja (browser link + QR, return feed with mix-minus) | option **off** | Settings › General |
| #28 | Tools submenu + ToolViewer | option **off** | Settings › General |
| #36 (issue) | Phase 1: sanitizer CI job, `ARCHITECTURE.md`, `AGENTS.md`, `CLAUDE.md` | — | repo |

**Our follow-ups in `2.6.5.patch`:**
- **#84:** merged as it is. Reproduced on 2.6.4 first (2 of 3 CUTs during a stinger swapped back; afterwards a plain stinger ended on the wrong source).
- **#85:**
  - `@State` → `@ViewState`.
  - Replay recording counts as recording too.
  - The test stops after the current chunk if a recording / MultiCorder / Replay recording starts or the sheet closes (`DiskSpeed.measure(stop:)`).
  - The needed-rate lookup (volume ids; slow on network disks) moved out of the view body into the background test.
  - A result is shown only for its own folder.
  - Test added for `stop`.
- **#42:**
  - **The channel-change cutout the operator reported:** strips subscribed to `AudioDeviceHub` under the input id. `replaceInput` keeps that id and stops the old source while the new one starts, so the old source's `stop()` could remove the new subscription (running, no sound). Each subscription now has its own id. `tests/audiohub` reproduces and checks it.
  - The I/O thread try-locked the whole subscriber table, so every add/remove/re-pick dropped a buffer for all strips on the interface; routes are now an immutable list swapped by pointer (`AudioHubRoutes.swift`), freed off the I/O thread.
  - Failed reopen no longer drops strips silently; a device that stops calling back for 3 s is reopened; device buffers larger than the unit's slice are handled; the editor no longer calls CoreAudio on every redraw.
- **#27 / #28:**
  - With the option off nothing runs (timers, per-block mix-minus clear, API `<guestCall>`, `AddInput VideoCall` / `OpenWindow videocall` refused). Turning it off ends a call.
  - A saved Remote Guest input no longer reopens the guest link (with the room password) on project load.
  - Return-feed server: async start (no main-thread wait), tested parser, full request reads ≤ 8 KB, idle timeout 10 s, ≤ 32 connections, local peers only, `stop()` closes all, one audio listener, send queue capped at 1 s, no-referrer, restart on listener failure.
  - On air: a dropped guest keeps their input 30 s; hang-up removes at once; director page reloads after 30 s without answer; return page retries every 20 s; duplicate guests merged.
  - #28's new top-level Tools menu became an option (Window › Tools submenu); ToolViewer hides Remote Guests while that option is off.
  - Merge resolution: `BrowserInput.setFrameRate` sets a fixed rate that wins over 2.6.4's "Lighten unseen inputs" rate (`merge/resolved/CaptureInputs.swift`); `en.json` keeps both sides.
  - #27's latest commit (`2503cbb`) is not inside #28, so it is merged after #28 (clean); the patch already contains the final `GuestReturn.swift`.
- **#36:** `scripts/test-sanitizers.sh` (C-core tests under ASan+UBSan and TSan, all clean) and a `sanitizers` job in `.github/workflows/ci.yml`; `ARCHITECTURE.md`, `AGENTS.md`, `CLAUDE.md` (pointer).
- Version 2.6.5 / 222.

## 3. Verification (`docs/test-results/2.6.5/`)
2.6.4 = build 221 from /Applications. Measured on the release build 222.

| | 2.6.4 | 2.6.5 build 222 |
|---|---|---|
| Operator's project: drops steady / 20 fades / 10 cuts | 0/0/0 | 0/0/0 ×2 |
| Speaker opened at launch | 0 | 0 ×2 |
| HongMix GPU (operator's project) | 9.7 % | 9.3–9.6 % |
| CUT during a stinger (3 runs) | **2/3 swapped back**; plain stinger afterwards wrong | 3/3 stay; plain stinger OK |
| "Lighten unseen inputs" (3 web pages + NDI, no receiver): CPU | — | off 62 % · on 41 %, 0 drops |
| Launch crashes | — | 0/12 |
| Audio Units (app test 7/7, kill -9, SIGSTOP, option off) | — | all pass, 0 drops |
| Bare-`?` API requests (8 forms) | — | all answer, 0 crashes |
| Soak 5 min, defaults (fade or cut every 3 s) | — | 0 drops, render ≤ 8 ms, RSS ~430 MB flat, 0 crashes |
| Soak 5 min, all options + Audio Units + Remote Guests + Tools on | — | 0 drops, render ≤ 12 ms, RSS ~438 MB flat, 0 crashes |

- **Tests:** 29/29 (`test-all.sh`, new `audiohub`; `diskspeed`, `guestcall`, `audiochannels`, `resampler` extended); `check-i18n` passes; sanitizers 6/6 clean.
- **Release 222:** `hdiutil` VALID, codesign OK, version 2.6.5/222, same Frameworks as 2.6.4, FFmpeg LGPL, `/Users/` only in libndi (and CEF).
- **Rehearsal (`scripts/rehearse265.sh`):** the exact §4 commands on a fresh clone at `069151c`: SHA OK, heads as listed, #28 conflicts only in the two expected files, patch applies, tree identical to the tested one.
- All runs with the Mac kept awake (`caffeinate`); no sleep during the tests.
- **Not run:** checks by eye on screen; a real multichannel interface (#42); a real guest / vdo.ninja (#27); the disk test button in the running app (the logic is tested in `tests/diskspeed`).

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 069151c (= origin/main)
M="$HOME/Desktop/HongMix/HongMix 2.6.5 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)                                  # five lines OK, else stop
for n in 84 85 42 28 27; do git fetch origin pull/$n/head:pr$n; done
for n in 84 85 42 28 27; do git rev-parse --short pr$n; done               # must print 415de7b 4d31b76 451044e e7415ad 2503cbb
for n in 84 85 42; do git merge --no-ff pr$n -m "Merge PR #$n by @otiumvisuals" || { echo "conflict in #$n — stop"; break; }; done
git merge --no-ff pr28 -m "Merge PR #28 (with #27) by @otiumvisuals"      # expected: conflicts in exactly 2 files
git diff --name-only --diff-filter=U                                        # must print Resources/en.json and Sources/App/Engine/CaptureInputs.swift, else stop
cp "$M/resolved/en.json" Resources/en.json; cp "$M/resolved/CaptureInputs.swift" Sources/App/Engine/CaptureInputs.swift
git add Resources/en.json Sources/App/Engine/CaptureInputs.swift && git commit --no-edit
git merge --no-ff pr27 -m "Merge PR #27 by @otiumvisuals"                   # clean
git apply "$M/2.6.5.patch"
git add Sources Resources tests docs scripts .github AGENTS.md ARCHITECTURE.md CLAUDE.md
git commit -m "HongMix 2.6.5: PR follow-ups (channel-change cutout, guest safety, disk test), CI sanitizers, build 222"
git add docs/HANDOFF-2.6.5.md docs/test-results/2.6.5   # plus release notes / manuals / README
git commit -m "Release HongMix 2.6.5"
```
- **Merge order:** 84 → 85 → 42 → 28 → 27. The patch was made on that tree.
- **Stop and ask the operator if:**
  - `main` isn't `069151c`, or `git status` shows anything outside the "Don't commit" list (apart from this file and `docs/test-results/2.6.5`)
  - a SHA-256 differs
  - a merge conflicts other than #28's two files
  - `git apply` fails
  - a PR head moved (expected above). The contributor keeps pushing; if one moved, don't merge, tell the operator.
- **Check before pushing:** `python3 -I scripts/check-i18n.py`; `bash scripts/test-all.sh` (`replay_store` and `mediaprobe` are timing-based, rerun once if one misses).
- **Release notes:** `docs/RELEASE-NOTES-2.6.5.md` / `.ko.md` / `-GITHUB.md`, from §5.
- **README:** add 2.6.5 to the thanks line.
- **Manuals (KO + EN, .md and .txt), version 2.6.5:** add the §6 items (the PRs already add some manual text; check it matches the option names).
- **Publish:** push `main`, then `gh release create v2.6.5 --repo HongMix/HongMix --latest` with the DMG and PKG from the delivery folder.
- **PR comments (operator-approved text):** after the release, check that #84, #85, #42, #28, #27 show as Merged, then:
  ```bash
  cd "$HOME/Desktop/HongMix/HongMix 2.6.5 배포/PR-댓글"
  for n in 84 85 42 27 28; do gh pr comment $n --repo HongMix/HongMix --body-file pr$n.md || { echo "#$n failed — stop"; break; }; done
  gh issue comment 36 --repo HongMix/HongMix --body-file issue36.md
  ```
  When rerunning after a failure, leave out the ones already posted. Don't close issue #36 (Phase 2 continues).
- **Don't:** reply to issue #45; post on Reddit.

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks**
  - KO: 이번 버전도 @otiumvisuals 님이 기여해 주셨습니다(5개 PR). 감사합니다!
  - EN: Again contributed by @otiumvisuals (5 PRs) — thank you!
- **새 기능 / New**
  - KO:
    - 녹화 디스크 속도 테스트: REC ⚙에서 녹화 폴더 디스크에 몇 초 써 보고, 이 녹화에 충분한지 알려 줍니다(외장 HDD/SSD, 연결 방식, FAT32·exFAT 경고)
    - 오디오 인터페이스 채널 선택: 멀티채널 인터페이스의 원하는 채널을 오디오 입력으로, 또는 모든 채널을 각각 채널 스트립으로 추가
    - 원격 게스트 (옵션, 기본 꺼짐): 브라우저 링크·QR로 게스트를 받습니다(VDO.Ninja, 무료, 앱·계정 필요 없음), 게스트에게 리턴 피드 전송
    - 창 › 도구 메뉴와 ToolViewer (옵션, 기본 꺼짐)
  - EN:
    - Recording disk speed test: REC ⚙ writes to the record folder's disk for a few seconds and tells you whether it can take this recording (external HDD/SSD, connection, FAT32/exFAT warnings)
    - Audio interface channels: pick any channels of a multichannel interface for an audio input, or add every channel as its own strip
    - Remote Guests (option, off by default): bring guests in through a browser link or QR (VDO.Ninja, free, no app or account), with a return feed
    - Window › Tools menu and ToolViewer (option, off by default)
- **고친 것 / Fixed**
  - KO:
    - 스팅어 중에 CUT하면 스팅어의 컷 지점에서 원래대로 돌아가던 문제(#84)
    - 오디오 인터페이스 채널을 바꾸면 소리가 끊기던 문제, 채널을 바꿀 때 같은 인터페이스의 다른 채널에 잡음이 나던 문제(#42 작업 중)
  - EN:
    - a CUT during a stinger was swapped back at the stinger's cut point (#84)
    - sound cut out after changing an audio interface's channels, and other channels on the same interface clicked while re-picking (found while reviewing #42)
- **개발 / Development:** CI에서 C 코어를 메모리·스레드 검사기로 시험, 코드 구조 문서(ARCHITECTURE.md)와 기여 규칙(AGENTS.md) / CI runs the C core under memory and thread sanitizers; code map (ARCHITECTURE.md) and contributor rules (AGENTS.md)

## 6. What users must install or set up
**Nothing new to install in 2.6.5.** The 2.6.2 list still applies (README "Extra installs").

Document these in the manuals:
- **Disk speed test** (REC ⚙ › under the record folder): writes up to 4 GB for up to 6 s (never into the last 2 GB free) and deletes the file; doesn't run while recording, MultiCorder or Replay recording is on, and stops if one starts. It's a short test: HDDs slow down as they fill, and some SSDs slow down after tens of GB. MultiCorder ISO isn't counted in the needed rate.
- **Audio interface channels:** in the audio input's settings pick channels (mono or pair) of the interface; "add every channel" makes one strip per channel. Channels 1/2 work as before. A saved pick stays when the interface is unplugged and comes back when it returns. If the interface changes sample rate or stops, the strip shows an error and reopens by itself.
- **Remote Guests** (Settings › General, off by default): uses the free external service VDO.Ninja through the built-in browser — needs internet; guests open a link or scan a QR. With the option off nothing of it runs or shows. A guest who drops briefly keeps their input for 30 s. API: `AddInput VideoCall`, `OpenWindow videocall` (only with the option on).
- **Tools menu** (Settings › General, off by default): Window › Tools submenu and ToolViewer (⇧⌘T). The tool windows stay in the Window menu either way.
