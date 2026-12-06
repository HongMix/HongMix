# HongMix 2.6.6 (build 223)

HongMix 2.6.6 was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in six pull requests — thank you!

## New

- Audio-button right-click for AUTO / ON / MUTE and Gain (0–24 dB) in the strip FX menu
- Right-click to assign overlays and put inputs into MultiLayout boxes, including from Preview
- Disk speed test in MultiCorder settings, with MultiCorder included in the required-rate estimate

## Fixed

- Two recordings started together in one folder could lose a file; later names now receive `_2`.
- exFAT external drives could show “0 min of recording left.” Slow disk-space queries no longer run in frequently redrawn UI paths.
- Replay AI slow-motion events leaked about 30 MB each; 10 clips measured 308.8 MB before and 33.5 MB after sealing.
- Remote Guest invite ids are no longer predictable from a guest link, and a same-name takeover always waits for operator confirmation.
- MultiLayout right-click menus now account for non-16:9 canvases, refuse stale live changes, and do not reveal a fallback source when Empty is unsafe.
- On-air Gain changes ramp across the audio block to avoid zipper clicks.

## Verification limits

Build 223 passed 30 tests, sanitizer checks, 12 launches, recording/stinger/API/Audio Unit regressions and two five-minute stability runs with zero Program drops or crashes. Not tested in this cycle: visual clicking of the new menus, a real exFAT drive, a real guest, or AI slow motion in the running app; the replay fix was verified in the C-core tests.
