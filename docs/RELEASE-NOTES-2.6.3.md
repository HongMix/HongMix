# HongMix 2.6.3 (build 219)

HongMix 2.6.3 was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in nine pull requests — thank you!

## New options

All new options are off by default or keep the previous behavior.

- Advanced chroma key with matte, edge, despill, choke and soft-edge controls
- Main-window zoom from the Window menu (⌘+ / ⌘− / ⌘0)
- Compact look and an experimental Modules column for Video Cue, Talent Cue, scoreboard and PTZ
- Stream-loss status in ON AIR and Companion, a transition-column clock, and Replay CAM tile controls
- Talent Cue on-air video/time-left strip
- MultiLayout picture sliding inside Fill boxes and a transparent background

## Compatibility and performance

- A project using advanced chroma key opens in 2.6.2 or earlier with the classic key and the same key color.
- At 1080p59.94, use up to four keyed HD sources or two keyed 4K sources. Four keyed 4K sources measured 21–22 ms, beyond the 16.7 ms frame time.
- Build 219 passed 23 tests, 24 launch checks, 10 live browser-add checks and two stability runs with zero Program drops or crashes.
- Nothing new needs to be installed. The optional OMT, DeckLink and Companion setup from 2.6.2 still applies.
