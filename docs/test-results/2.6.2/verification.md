# HongMix 2.6.2 — verification

- **Release build:** 216 (ad-hoc).
- **Unused numbers:** 211–215 were local test builds and were never distributed. 215 still had PR #58, which its author closed. 216 is 215 without #58 and with "as before" in the option captions. 2.6.0 and 2.6.1 were prepared but never published; 2.6.2 contains both.

## Regression on the operator's project (`perf.log`)
- **Builds compared:** 2.5.1 (the last published build), the 2.6.0 candidate, and the 2.6.2 release DMG (215, then 216 again; see `perf.log`).
- **Program drops:** 0 / 0 / 0 (30 s steady / 20 fades / 10 cuts), 2 runs each.
- **Speaker opened at launch:** 0 in every run.
- **HongMix GPU:** 2.5.1 15.5–16.0 %, 2.6.0 15.9 %, 2.6.2 build 215 15.9 % and build 216 13.7 / 16.0 %.
- **UI stall** (mute, cut, preview, fade, overlay, opening windows): about the same across the three versions. Single spikes appear in all of them.

## Launch crash found and fixed (it was already in 2.6.0)
- **Symptom:** on a project with a Web Browser input and Video Cue, about 1 launch in 12 crashed with EXC_BREAKPOINT inside the Chromium Embedded Framework.
  - Each time, the main thread was in dyld loading CEF.
  - Another thread was freeing memory: FFmpeg `input_thread` → `av_free`, libavcodec, or libc.
- **Cause:**
  - CEF's static initialisers hook malloc.
  - #46 made `VideoCueEngine.load` start the cue background and deck decoders *before* the existing "load Chromium before inputs" step in `SwitcherEngine.load(project:)`.
  - A browser input added during a show has the same race, because CEF loads then while every input decodes.
- **Fix:**
  - `mc_web_preload()` loads the CEF framework only (no CefInitialize, no helper processes) at app start, before any engine thread exists. It is called in `HongMixMain`.
  - The project-load step now runs first in `load(project:)`.
- **Result:**

  | Build | Test | Crashes |
  |---|---|---|
  | 2.5.1 | 12 launches | 0 |
  | 2.6.0 | 12 launches | 1 |
  | 2.6.2 build 213 (before the fix) | about 14 launches | 2 |
  | 2.6.2 build 214 (reorder only) | 24 launches | 0 |
  | 2.6.2 build 215 | 24 launches | 0 |
  | 2.6.2 build 215 | 15 rounds of adding a browser while 4 clips decode | 0 |
  | 2.6.2 build 216 (release) | 24 launches | 0 |
  | 2.6.2 build 216 (release) | 10 rounds of adding a browser while 4 clips decode | 0 |

  For comparison, 2.6.0 had 0 crashes in 15 add-a-browser rounds: that race is rare.
- **Who notices:** for projects with a browser input, the framework was already loaded at launch. Projects without one now map it at launch too. This costs no helper processes; the web engine itself still starts only with the first browser input.

## Unit tests
- **`scripts/test-all.sh`:** all 21 pass, on 215 and again on 216 (i18n, audio ring, audio drift, replay store, apirules, canvas, clock, datasources, denoise, mediaprobe, midi, multilayout, multiview, orientation, ptz, talentcue, usbspeed, videocue, core, loop gap, split).
- **`replay_store` is timing-based** (enqueue under about 1 ms). It failed in 4 of 6 runs on the 2.6.1 tree and passed later. Its source and test are identical to 2.6.0, so it is machine load, not a regression.
- **Also pass:** `tests/tail_seek_test.sh` (#71) and `tests/rec_safety_test.sh` (#67, including its new "disk full, nothing to take over" case).
- **Earlier `rec_safety` failures:** it failed twice during the first review of #59–#67, in the "spill onto the backup disk" case (file not found). It passed in every run since, on 2.6.0 and 2.6.2. It is RAM-disk timing, not something these PRs touch.

## Contributor app tests against the 2.6.2 release app (build 215, empty project)
- **clock, canvas, videocue, datasources:** all pass.
  - The very first clock run, right after the operator state was restored, hit one 10 s API timeout after QuickPlay.
  - 5 later clock runs passed 11 of 11 each.
  - The cause was not found. No crash, and the app answered again.
- **Rotation (#51):** a 90° record output gave a 1080×1920 file with 0 drops (2.6.0 candidate, `feat` in the 2.6.0 notes).
- **Vertical, UHD and capped canvases:** 0 drops on the 2.6.0 candidate. The canvas code is unchanged since.

## Release
- `hdiutil verify` VALID; `codesign --verify --deep --strict` OK (ad-hoc).
- CEF and NDI bundled. OMT libraries not bundled (operator decision). The OMT MIT notice is in the app.
- `/Users/` appears only in `libndi.dylib` and the CEF framework, as in 2.5.1.

## Rehearsal (`rehearse262.sh`)
- **Steps:** the exact commands of HANDOFF §4 on a clone at `main` (794a340), the 26 PR heads fetched from GitHub with their SHAs checked, merges in the handoff order, the resolved files from `merge/prNN/` copied in, then `2.6.2.patch`.
- **Result:** identical to the tested tree (Sources, Resources, tests, scripts, docs, companion-module, .github, .gitignore, project.yml).

## Not done
- **OMT with a real sender:** libomt isn't installed here.
- **Companion module (#73):** not run (no Companion installed). The `/companion.json` code path was reviewed, and its NaN crash was fixed.
- **Options turned on** (#61 TCP rule, #62 device clock, #63 one tally rule, #70 On take): built and reviewed. With them on, they were only spot-checked in code, not measured on air.
- **Screenshots of the new options.**

## Operator data
- **Restored byte-identically:** project, both defaults domains, `incidents.txt`, and the Application Support, Movies, Incidents and MultiCorder listings.
- **Cleaned up after the tests:**
  - 2 "Mac cleanup" incidents (HongMix restarted the Live Activities widget) and their lines in `incidents.txt`: moved to the work folder.
  - The `last-session.1.bmix` backup that 2.6.2 made during the tests: deleted.
  - The new `~/Library/Logs/HongMix` folder: deleted.
- The CEF cache folder changes whenever HongMix runs and was not restored.
