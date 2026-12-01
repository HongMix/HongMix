# HongMix 2.5.1 (build 210)

Most of this release was contributed by [@otiumvisuals](https://github.com/otiumvisuals) — thank you!

Version 2.5.0 was not released. Its work is included here with the additional noise-reduction and Color Adjust changes.

## What's new

- **Audio:** own send level per input per bus, bus names and colors, input-only noise reduction with no added delay, and Gate/EQ/Compressor plugins on buses and Master.
- **Outputs:** select any source per output, omit selected overlays per output, and choose recording resolution and half frame rate.
- **Color Adjust:** exposure, contrast, highlights, shadows, blacks, temperature and tint in a compact tab; drag a number to adjust it.
- **Remote links:** a Video Cue remote and a key-protected Audio Mixer link for the sound engineer. They work only while remote control is enabled.
- **Data sources:** Excel, JSON, XML/RSS and text sources, including table fields.
- **Companion and diagnostics:** expanded status API and stress/diagnostic tools.

## Fixes

- HEVC recordings open in QuickTime.
- Tickers move more smoothly, REC asks before stopping, Replay shows when AI is waiting, and MultiLayout scene changes follow the AUTO duration.
- Noise reduction no longer learns sustained music as noise, recovers from invalid samples, and is not offered on buses or Master.
- Removed output sources safely fall back to Program; disabled overlay composition and failed recording scaling are handled safely.
- Remote-link keys use constant-time comparison, mixer bus names are validated, and rapid fader commands are limited.

## New options

The following options are off by default: title-bar tally in the B&W skin and MultiLayout box audio.

## Compatibility and verification

- A project that uses bus send levels opened in HongMix 2.4.3 sends those buses at full level.
- Build 210 passed translation, core, MultiView, MultiLayout, Video Cue, noise-reduction, installer and signing checks. Program drops were 0/0/0 and launch pop count was 0; measured GPU use was within noise of 2.4.3.
- Remote links were reviewed in code but were not directly exercised over HTTP. The Color Adjust screen and the visual results of the ticker, Replay AI wait, and MultiLayout timing changes were not visually confirmed in this release pass.

![HongMix 2.5.1](screenshots/2.5.1/en-main.png)

![HongMix 2.5.1 Audio Mixer](screenshots/2.5.1/en-audio-mixer.png)
