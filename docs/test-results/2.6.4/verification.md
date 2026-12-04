# HongMix 2.6.4 — verification

- **Release build:** **221**, ad-hoc signed.
  - It is build 220 plus #83.
  - Build 220 was measured in full (sections below) and never published.
  - Earlier builds of this work were local test builds that loaded Homebrew FFmpeg and were never distributed.
- **Source:** PR heads #82 `16bec3f`, #33 `51abd11`, #55 `0af0219` and #83 `1a8ce6c`, merged on `18469ac`, plus `2.6.4.patch`. This is identical to the rehearsal tree (`rehearse264.sh`).

## Build 221 (final): repeated checks (`perf221.log`)
- **Operator's project:** 0/0/0 drops in both runs, GPU 8.2–8.7 %, no speaker opened at launch.
- **#82 unseen inputs:** CPU 63 % with the option off and 40 % with it on; 0 drops, also when cutting straight to a page.
- **Launches:** 12, with 0 crashes.
- **Audio Units:**
  - `app_test.py` 7 / 7.
  - `kill -9` of the plugin host: the sound goes on dry, 0 drops.
  - `SIGSTOP` of the plugin host: the API answers in 19 ms, 0 drops.
  - With the option off, no plugin host starts.
- **#83 (`bareq.sh`, raw requests through `nc`):**
  - **2.6.3:** one raw `GET /api/?` crashed the app (EXC_BREAKPOINT in Swift `Substring` code on the main queue).
  - **221:** `/api/?`, `/api?`, `/?`, `/thumb?`, `/stream.mjpg?`, `/videocue/thumb?`, `/api/?Function=` and `/api/?&&=&` all answer, with 0 crashes.
  - curl strips a trailing `?`, so the test has to use raw requests.
- **Soaks, with sleep blocked:**
  - Defaults, 5 min: 0 drops, render ≤ 7 ms, RSS 720 → 722 MB, 0 crashes.
  - All options plus Audio Units, 5 min: 0 drops, render ≤ 5 ms, RSS 719 → 721 MB, 0 crashes.
- **Tests and release:**
  - `test-all.sh` 24 / 24.
  - `hdiutil` VALID and codesign OK.
  - The libraries are the same as in 2.6.3, and FFmpeg is LGPL.

# Build 220 (full measurement series)

## Regression on the operator's project (`perf264.log`)
2.6.3 is build 219 from /Applications; 2.6.4 is the release DMG 220.

| | 2.6.3 | 2.6.4 |
|---|---|---|
| Program drops: 30 s steady / 20 fades / 10 cuts | 0 / 0 / 0 (×2) | 0 / 0 / 0 (×2) |
| Speaker opened at launch | 0 | 0 |
| HongMix GPU | 8.9–9.0 % | 8.9–9.0 % |
| Launch crashes | — | 0 / 24 |
| Web Browser input added while 4 clips decode | — | 0 / 10 |
| Advanced key, 4 × 1080p keyed, 30 s | render max 11 ms, 0 drops, GPU 23 % | render max 11 ms, 0 drops, GPU 25 % |

- **UI stall** (mute, cut, preview, fade, overlay, opening windows): within the same range as 2.6.3. The largest single value was opening the audio mixer: 189 ms on 2.6.4 and 159 ms on 2.6.3.

## #82: unseen inputs (`light.sh`)
Test setup:
- A clip is on Program.
- 3 animated web pages (`anim.html`: canvas and CSS, rAF) are on no output.
- The NDI output is started with no receiver on the network.

Each run measures 20 s of CPU for HongMix and its helpers, plus GPU.

| | CPU | GPU | Drops | Cut straight to a page and back |
|---|---|---|---|---|
| 2.6.3 | 60–66 % | 7.8–8.0 % | 0 | 0 drops |
| 2.6.4, option off | 60–62 % | 8.4–9.9 % | 0 | 0 drops |
| 2.6.4, "Lighten unseen inputs" on | **40–41 %** | 7.7–7.9 % | 0 | 0 drops |

- **First attempt:** the numbers in `light-noisy.log` were invalid. The CPU filter also counted compiler processes, because their paths contained "HongMix". The filter now matches only `HongMix.app/`.

## #55 Audio Units (`au.sh`, `au.log`)
Test setup:
- A 1 kHz tone file is on Program.
- The input carries AUDelay, and Master carries AUPeakLimiter (Apple units, out of process).

| Step | Result |
|---|---|
| Contributor's `tests/audiounits/app_test.py` | 7 / 7 |
| 20 s with plugins | 0 drops |
| `kill -9` of the plugin host | sound goes on dry, app alive, 0 drops, UI stall 3 ms |
| `SIGSTOP` of the plugin host | API answered in 25 ms, sound goes on; after 7 s (autosave) app alive, 0 drops, UI stall 4 ms |
| Add a plugin while the host is frozen | API answered right away; the next API call took 38 ms |
| Option off, project with 4 plugins | no plugin host started |

## Soak (`soak.sh`, operator's project, release 220, sleep blocked with `caffeinate`)
A fade or a cut every 3 s.

| Run | Switches | Drops | Render max | UI stall max | Memory (RSS) | Crashes |
|---|---|---|---|---|---|---|
| Defaults, 10 min | 200 | 0 | ≤ 16 ms | ≤ 102 ms | 693 MB start, 719 → 726 MB | 0 |
| All options on + Audio Units, 5 min | 100 | 0 | ≤ 7 ms | ≤ 85 ms | 687 MB start, 712 → 706 MB | 0 |

- **Options on in the second run:**
  - lighten unseen inputs
  - Audio Units, with AUPeakLimiter on Master and AUDelay on the program input
  - modules layout
  - compact look
  - zoom 125 %
  - transition clock
  - ON AIR connection
  - tidy tiles
  - Talent strip
- **First soak attempt (`soak264-lidclosed.log`):** the Mac lid was closed during it, so the Mac slept for 1130 s. That run showed 690 ms stalls and missing API answers and is not valid. The rerun above was done with the lid open and sleep blocked. The 2.6.3 measurements had the same kind of interruption, noted in the 2.6.3 verification.
- **"Frozen clip on air" warnings** (playhead stuck 1.5 s, resumed) appeared during the soak on the operator's clips. The operator's own 2.6.3 log has the same warnings (60 of them before these tests), so this is not new in 2.6.4.

## Unit tests
- **`scripts/test-all.sh`:** 24 / 24 pass, including the new `audiounits`.
- **`tests/clock`:** a countdown or count-up with inf, NaN or 1e20 doesn't trap.
- **`tests/modules`:** score add without overflow, and the clock-time limits.
- **`check-i18n`:** passes.

## Release
- `hdiutil verify` VALID; `codesign --verify --deep --strict` OK (ad-hoc).
- **Libraries:** the same set as 2.6.3. CEF and NDI are bundled; OMT is not.
- **FFmpeg:** 9.0.2, LGPL v3, the same local build as 2.6.3.
- **`/Users/`:** appears only in `libndi.dylib` (and CEF), as before.

## Rehearsal
- **Steps:** the exact HANDOFF §4 commands on a fresh clone at `18469ac`, with the PR heads fetched from GitHub.
- **Result:** SHA check OK; #82, #33 and #55 merge without conflicts; the patch applies. Sources, Resources, tests, scripts, docs, companion-module and .github are identical to the tested tree.

## Not done
- Checks by eye on screen, and screenshots of the new options.
- A third-party (non-Apple) Audio Unit.
- A real NDI receiver connecting to a sender that had none. The code path is covered by review: the count is re-read every 6th frame.

## Operator data
Restored byte-identically:
- the project and its three session backups
- both defaults domains (the 9 keys the tests added were deleted)
- `Incidents/incidents.txt`, the Incidents folder (the 15 test incidents were moved out), and the app log

The CEF Browser profile files were restored from the backup copy.
