# HongMix 2.6.5 (build 222)

HongMix 2.6.5 was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in five pull requests — thank you!

## New

- Recording disk speed test in REC settings, with disk/connection/file-system guidance
- Multichannel audio-interface channel selection and Add every channel
- Optional Remote Guests through VDO.Ninja with browser link/QR and return feed (off by default)
- Optional Window › Tools submenu and ToolViewer (off by default)

## Fixed

- CUT during a stinger could be swapped back at the stinger cut point.
- Changing audio-interface channels could leave a running strip with no sound; re-picking could click on other channels of the interface.
- Disk testing now stops for recording, MultiCorder or Replay recording and avoids blocking network-volume lookups in the view.
- Remote Guest processing is fully inactive while disabled; saved guest links no longer reopen on project load, and return-feed handling has stricter local-only limits and recovery.

## Development and verification

- CI now runs C-core tests under memory and thread sanitizers; `ARCHITECTURE.md` and `AGENTS.md` document the code and contribution rules.
- Build 222 passed 29 tests, sanitizer checks 6/6, 12 launch checks, Audio Unit/API regressions and two five-minute stability runs with zero Program drops or crashes.
- Not tested in this cycle: a real multichannel interface, a real VDO.Ninja guest, or pressing the disk-test button in the running app. The underlying disk logic was covered automatically.
