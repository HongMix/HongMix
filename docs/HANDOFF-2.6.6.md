# HongMix 2.6.6 — handoff (Claude → GPT)

Date: 2026-12-05 · Repo: GitHub `main` = `43c30f5` (v2.6.5).

2.6.6 is **6 community PRs by @otiumvisuals** (#86–#91), merged as merge commits, plus one follow-up patch (our fixes to the PRs and 2 bugs the operator ran into). The operator asked for all of them. Visible changes are right-click menus, a Gain entry in the FX menu, and a disk test in the MultiCorder settings; nothing changes what's on air by default.

**For this publish:** version **2.6.6, build 223**. The installers are already built and verified (§3).
1. Check the SHA-256 (§1).
2. Merge (§4). **#90 conflicts in 2 files and #91 in 1**; use the files in `merge/resolved/` (the steps below do it).
3. Write the docs (§4, §6).
4. Publish.

Don't rebuild unless something is wrong; if you must, use build **224** and ask the operator first.

## 1. State
| What | Value |
|---|---|
| Version | **2.6.6**, build **223** |
| Installers | `~/Desktop/HongMix/HongMix 2.6.6 배포/HongMix-2.6.6.dmg` / `.pkg`, ad-hoc signed |
| SHA-256 | `SHA256.txt` in that folder (DMG, PKG, patch, 3 resolved files) |
| Merge helpers (outside the repo, **don't commit**) | `merge/2.6.6.patch`, `merge/resolved/pr90-en.json`, `pr90-SwitcherPanels.swift`, `pr91-en.json` |
| In the working tree (commit in step 3) | this file, `docs/test-results/2.6.6/*` |
| Don't commit | `Blackmagic-settings-backup-2026-11-16/`, `docs/screenshots/2.0.9/*`, `build/`, `HongMIX-signing/`, `ThirdParty/` |

## 2. What's in 2.6.6
| PR | What | Default |
|---|---|---|
| #86 | exFAT/FAT (and some network) volumes reported 0 free bytes → "0 min of recording left" on an external drive with 68 GB free | always |
| #87 | Audio button right-click: AUTO / ON / MUTE (once off AUTO there was no way back) | right-click |
| #88 | Remote Guests: a guest who rejoins takes their place back (after the operator confirms), LIVE only for a guest on an input, fixed id for named invites | option **off** (Remote Guests) |
| #89 | Replay: each finished AI slow-motion clip kept its 32 MB write queue → memory grew ~30 MB per marked event | always |
| #90 | Gain 0–24 dB in the FX menu of input strips (same value as Properties › Audio › Gain) | menu |
| #91 | Right-click: assign an input to an overlay (not on air), put inputs into MultiLayout boxes (tile and Preview picture); box changes wait for the take when "changes on take" is set | right-click |

**Our follow-ups in `2.6.6.patch`:**
- **#86:** two callers ran the slow volume query on the main thread (1 s stats timer while recording; Statistics view body twice per redraw) → `DiskSpace.cachedFreeBytes` (background, ≤ every 3 s; Statistics shows "—" until the first value). `OutputConfig.freeSpace` calls `DiskSpace.freeBytes`. APFS values unchanged.
- **#87:** merged as it is.
- **#88:** the FNV-1a stream id over room|name was computable from the guest link (anyone could join as the same guest, keeping the input and LIVE) → HMAC-SHA256 keyed with the moderator key. Takeover needs a real name and exactly one matching dropped guest, always asks "same person?", stays queued and off the input, inherits neither LIVE nor ready. The original guest returning gets the place back. Names normalized (`GuestCall.nameKey`). Old named invite links get a new id.
- **#89:** `thread_ok` cleared under `q_lock` in seal (data race with flush); seal closes the clip's write files (open files piled up per event); an older bug where changing an event's camera during its AI render lost the cancel and leaked a store → per-event `aiGeneration`. Measured: 10 clips 308.8 MB (flush) vs 33.5 MB (seal).
- **#90:** Gain changes ramp across the audio block (`mixLastTrim`), so dragging on air doesn't click; label "+6dB"/"+13.4dB"; negative values from hand-edited projects are shown, not clamped.
- **#91:** box hit-testing undoes the letterbox for non-16:9 canvases (`MLPick.box`); a moved/cropped MultiLayout lists boxes by number; the box is recomputed when the scene changes; a pick is refused if the MultiLayout left Preview or changed air state while the menu was open (CUT during the menu used to put it straight on Program); "Empty" refused where it would show a different source (`canEmpty`); menus use live input names.
- **Bug: two recordings started together into one folder got the same file name** — one file was lost (the operator's Record + Record 2). Names handed out are now reserved (`OutputModel.reservedPaths`), the second gets `_2`. Reproduced on 2.6.5 (3 of 6 files) and fixed (6 of 6, all playable).
- **Bug: MultiCorder.** The input settings said "start with the MultiCorder button at the bottom", which isn't shown; now points to Tools (⋯) › Start MultiCorder, and the MultiCorder sheet says so too. The MultiCorder sheet has the disk speed test, and the needed rate of every disk test now counts the checked MultiCorder inputs going to that disk.
- Version 2.6.6 / 223.

## 3. Verification (`docs/test-results/2.6.6/`)
2.6.5 = build 222 from /Applications. Measured on release build 223 (`perf223.log`).

| | 2.6.5 | 2.6.6 build 223 |
|---|---|---|
| Operator's project: drops steady / 20 fades / 10 cuts | 0/0/0 | 0/0/0 ×2 |
| Speaker opened at launch | 0 | 0 ×2 |
| HongMix GPU | 6.8 % | 6.7–7.0 % |
| Two record outputs, one folder, 3 × StartRecording | **3 of 6 files** | 6 of 6, all playable |
| CUT during a stinger (3 runs) / plain stinger | — | 3/3 stay / OK |
| "Lighten unseen inputs": CPU off → on, drops | — | 66 % → 51 %, 0 |
| Launch crashes | — | 0/12 |
| Audio Units (7/7, kill -9, SIGSTOP, option off) | — | all pass, 0 drops |
| Bare-`?` API requests | — | 8/8 answer, 0 crashes |
| Soak 5 min defaults | — | 0 drops, render ≤ 14 ms, RSS ~283 MB flat, 0 crashes |
| Soak 5 min all options + Audio Units + Remote Guests + Tools + gain | — | 0 drops, render ≤ 8 ms, RSS ~290 MB flat, 0 crashes |

- **Tests:** 30/30 (`test-all.sh`; extended `guestcall`, `multilayout`, `replay_seal`, `replay_store`); sanitizers (ASan+UBSan, TSan) clean; `check-i18n` passes.
- **Release 223:** `hdiutil` VALID, codesign OK, 2.6.6/223, same Frameworks as 2.6.5, FFmpeg LGPL, no `/Users/` in the main binary.
- **Rehearsal (`scripts/rehearse266.sh`):** §4 on a fresh clone at `43c30f5`: SHA OK, heads as listed, only the expected conflicts, patch applies, tree identical to the tested one.
- **Not run:** checks by eye (the right-click menus, Gain popover, MultiCorder disk test, Statistics "—"); a real exFAT drive; real guests; AI slow-motion in the app (replay recording is never started in tests; #89 measured in C tests).

## 4. How to publish (order matters)
```bash
cd ~/Documents/ChatGPT/HongMIX
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 43c30f5 (= origin/main)
M="$HOME/Desktop/HongMix/HongMix 2.6.6 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)                                  # six lines OK, else stop
for n in 86 87 88 89 90 91; do git fetch origin pull/$n/head:pr$n; done
for n in 86 87 88 89 90 91; do git rev-parse --short pr$n; done            # must print c503b7a 3b1e648 c04e9a6 620d2f4 b0bc632 07275c8
for n in 86 87 88 89; do git merge --no-ff pr$n -m "Merge PR #$n by @otiumvisuals" || { echo "conflict in #$n — stop"; break; }; done
git merge --no-ff pr90 -m "Merge PR #90 by @otiumvisuals"                   # expected: conflicts in 2 files
git diff --name-only --diff-filter=U                                        # must print Resources/en.json and Sources/App/UI/SwitcherPanels.swift, else stop
cp "$M/resolved/pr90-en.json" Resources/en.json; cp "$M/resolved/pr90-SwitcherPanels.swift" Sources/App/UI/SwitcherPanels.swift
git add Resources/en.json Sources/App/UI/SwitcherPanels.swift && git commit --no-edit
git merge --no-ff pr91 -m "Merge PR #91 by @otiumvisuals"                   # expected: conflict in Resources/en.json only, else stop
cp "$M/resolved/pr91-en.json" Resources/en.json; git add Resources/en.json && git commit --no-edit
git apply "$M/2.6.6.patch"; git add Sources Resources tests docs scripts
git commit -m "HongMix 2.6.6: PR follow-ups (guest id, MultiLayout menus, replay seal), record file names, MultiCorder disk test, build 223"
git add docs/HANDOFF-2.6.6.md docs/test-results/2.6.6   # plus release notes / manuals / README
git commit -m "Release HongMix 2.6.6"
```
- **Stop and ask the operator if:** `main` isn't `43c30f5`; a SHA-256 differs; any other conflict; `git apply` fails; a PR head moved (the contributor keeps pushing — don't merge, tell the operator).
- **Check before pushing:** `python3 -I scripts/check-i18n.py`; `bash scripts/test-all.sh` (rerun once if a timing-based test misses).
- **Release notes:** `docs/RELEASE-NOTES-2.6.6.md` / `.ko.md` / `-GITHUB.md`, from §5. **README:** add 2.6.6 to the thanks line. **Manuals (KO + EN, .md and .txt):** §6.
- **Publish:** push `main`, then `gh release create v2.6.6 --repo HongMix/HongMix --latest` with the DMG and PKG.
- **PR comments (operator-approved text):** after the release, check that #86–#91 show as Merged, then:
  ```bash
  cd "$HOME/Desktop/HongMix/HongMix 2.6.6 배포/PR-댓글"
  for n in 86 87 88 89 90 91; do gh pr comment $n --repo HongMix/HongMix --body-file pr$n.md || { echo "#$n failed — stop"; break; }; done
  ```
- **Don't:** reply to issue #45; post on Reddit; close issue #36.

## 5. Release-note bullets (KO / EN)
- **감사 / Thanks** — KO: 이번 버전도 @otiumvisuals 님이 기여해 주셨습니다(6개 PR). 감사합니다! / EN: Again contributed by @otiumvisuals (6 PRs) — thank you!
- **새 기능 / New**
  - KO: 오디오 버튼 우클릭으로 AUTO/ON/MUTE 선택 · 채널 FX 메뉴에 Gain(0~24 dB) · 우클릭으로 오버레이 지정, MultiLayout 박스에 입력 넣기(Preview 화면에서도) · MultiCorder 설정에도 디스크 속도 테스트
  - EN: audio button right-click for AUTO/ON/MUTE · Gain (0–24 dB) in the strip FX menu · right-click to assign overlays and put inputs into MultiLayout boxes (also from the Preview picture) · disk speed test in the MultiCorder settings too
- **고친 것 / Fixed**
  - KO: 녹화 2개를 같은 폴더에 동시에 시작하면 파일 하나가 사라지던 문제 · exFAT 외장하드에서 "녹화 0분 남음"이 뜨던 문제(#86) · 리플레이 AI 슬로모션 이벤트마다 메모리가 약 30 MB씩 늘던 문제(#89) · 디스크 테스트 필요량에 MultiCorder 포함 · 원격 게스트(옵션): 재접속 시 자리 유지, 같은 이름으로 자리를 가로챌 수 없게
  - EN: two recordings started together into one folder lost a file · "0 min of recording left" on exFAT external drives (#86) · memory grew ~30 MB per replay AI slow-motion event (#89) · the disk test's needed rate counts MultiCorder · Remote Guests (option): rejoining keeps the place, and nobody can take a guest's place by using the same name

## 6. Manuals
- Audio button: click cycles as before; right-click picks AUTO / ON / MUTE.
- Gain in the FX menu: 0–24 dB, same as Properties › Audio › Gain; "+6 dB ≈ twice as loud"; the FX button shows "+NdB" when gain isn't 0.
- Right-click on an overlay key (1–8): assign the input to that overlay (refused while that overlay is on air). Right-click on an input tile or the Preview picture with a MultiLayout on Preview: put inputs into boxes. With "changes on take", box changes wait for the take like look changes.
- MultiCorder: start/stop from Tools (⋯) › Start MultiCorder; the settings have "Test disk speed". Every disk test's needed rate counts recordings, backups and checked MultiCorder inputs going to that disk.
- Two recordings into one folder at the same second: the second file gets `_2`.
- Remote Guests: a guest who drops and rejoins with the same name is asked about ("same person?") before getting their place back; LIVE only for a guest on an input.
