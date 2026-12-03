# HongMix 2.6.3 — verification

- **Release build:** 219, ad-hoc signed.
- **Local test builds 217 and 218:** never distributed.
  - 218 still waited for the GPU once per keyed input.
  - 217 did not have #80, #81 or the #57 PTZ-overview commit.
- **Source:** the 9 PR heads + `2.6.3.patch`, identical to the rehearsal tree.

## Regression on the operator's project (`perf.log`)
2.6.2 is build 216 from /Applications. 2.6.3 is the release DMG 219, plus a first run on 217.

| | 2.6.2 | 2.6.3 |
|---|---|---|
| Program drops: 30 s steady / 20 fades / 10 cuts | 0 / 0 / 0 (×3) | 0 / 0 / 0 (×4) |
| Speaker opened at launch | 0 | 0 |
| HongMix GPU | 12.4–13.9 % | 12.7–14.1 % |
| Launch crashes | 0 / 12 | 0 / 24 (217) and 0 / 24 (219) |
| Web Browser input added while 4 clips decode | — | 0 / 10 (217), 0 / 10 (219) |

- **UI stall** (mute, cut, preview, fade, overlay, opening windows): same range. One spike on opening the audio mixer (322 ms on 219; 177 ms on 2.6.2 and on 217).

## Soak (`soak.sh`, operator's project, release 219)
A fade or a cut every 3 s.

| Run | Switches | Drops | Render max | UI stall max | Memory (RSS) | CPU | Crashes |
|---|---|---|---|---|---|---|---|
| Defaults, 10 min | 200 | 0 | ≤ 10 ms | ≤ 198 ms | 729 MB start, 746 → 766 MB (flat after minute 3) | 42–66 % | 0 |
| All new options on, 5 min | 100 | 0 | ≤ 7 ms | ≤ 101 ms | 733 MB start, 754 → 757 MB | 52–60 % | 0 |

- **Options on in the second run:** modules layout, compact look, window zoom 125 %, transition clock, ON AIR connection, tidy input tiles, Talent strip.

## Advanced chroma key (#75), `key4.sh`
4 × green-screen clips playing, all visible: input 1 on Program, input 2 on Preview, inputs 3 and 4 as overlays. 1080p59.94 canvas (16.7 ms per frame), 30 s each.

| Keying | Render max | HongMix GPU | Drops |
|---|---|---|---|
| off | 3–4 ms | 9 % | 0 |
| classic key on all 4 | 4 ms | 9–10 % | 0 |
| advanced on 4 × 1080p | 10–15 ms | 16–24 % | 0 |
| advanced on 2 × 4K (2 others off) | 14–16 ms | 31–34 % | 0 |
| advanced on 4 × 4K | 21–22 ms (one wait per input before our change: 27 ms) | 43–45 % (55 %) | 0 in 30 s, but over the frame time |

- **Manual limit:** up to 4 keyed HD sources or 2 keyed 4K sources at 59.94.

## Window zoom (#77)
A small AppKit test checked how SwiftUI applies the zoom.
- SwiftUI `scaleEffect` scales an NSView's frame but not its bounds.
- **AppKit coordinates:** `convert(locationInWindow, from: nil)` already gives the right point. Web Browser clicks need no change.
- **Monitors:** the Metal drawable must be sized from the on-screen size; that is fixed. This was checked in code only, not on a zoomed screen.

## Unit tests
- **`scripts/test-all.sh`:** 23 of 23 pass on 219, including the new `keyer` (#75) and `modules` (#57) tests.
- **`tests/multilayout`:** gained the #81 `panFill` checks.
- **`check-i18n`:** passes.
- **Timing-based tests:** `mediaprobe` failed once while all tests ran together and passed 3 + 3 times alone (2.6.2 and 2.6.3). Its code is unchanged since 2.6.2.

## Release
- `hdiutil verify` VALID.
- `codesign --verify --deep --strict` OK (ad-hoc).
- CEF and NDI are bundled. OMT is not bundled.
- `/Users/` appears only in `libndi.dylib` and the CEF framework, as in 2.6.2.
- FFmpeg 9.0.2 LGPL v3 was rebuilt from the repo's source tarball, with no local paths.

## Rehearsal
- **Steps:** the exact HANDOFF §4 commands on a clone at `73bb587`, with the PR heads fetched from GitHub.
- **Result:** SHA check OK, 8 expected conflicts, tree identical to the tested one (Sources, Resources, tests, scripts, docs, companion-module, .github).

## Not done
- Window zoom checked on screen by eye (code and AppKit test only).
- Modules layout and compact look checked by eye beyond the soak.
- #81 Fill pan checked by eye in the editor (the unit test covers the old / new box rule).
- Screenshots of the new options.

## Notes from the test window
- **Incidents written during the tests:** moved to the work folder, then `incidents.txt` restored.
  - 12:39 Mac cleanup
  - 15:01 Hagibis capture signal lost
  - 15:02 "the Mac went to sleep (lid closed), 68 s"
- **Chroma runs:** those around 15:02 were re-run afterwards, with the same results.

## Operator data
Restored byte-identically:
- project and the three session backups
- both defaults domains; `defaults import` merges, so the 9 keys the tests added were deleted
- `incidents.txt`, the app log, and the Application Support, Movies, Incidents and Logs listings

The CEF cache folder changes whenever HongMix runs and was not restored.
