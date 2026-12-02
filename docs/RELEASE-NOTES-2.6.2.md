# HongMix 2.6.2 (build 216)

Again, most of this release was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in 26 pull requests — thank you!

> **Before you update:** the basics need nothing but the installer.
> - The new **OMT input** needs the OMT library installed once (Manual › Extra installs › OMT, four lines in Terminal).
> - **DeckLink cards** need Blackmagic Desktop Video.
> - For **Companion**, turn on Settings › Network › Remote control and allow **Devices on the network**. The new HongMix module packaging/import procedure has not yet been verified; the existing vMix module remains the confirmed option.
> - On first launch, macOS may require **Open Anyway** in System Settings › Privacy & Security because this release is not notarized.

Versions 2.6.0 and 2.6.1 were not published. Their work is included in 2.6.2.

## New inputs and picture control

- **Clock:** time, countdown, count-up, stopwatch and studio-clock faces.
- **OMT:** receive an OMT source when compatible `libomt` and `libvmx` are installed separately. The libraries are not bundled. Installation: Manual › OMT.
- **Never on air:** keep any input available to MultiView and monitors while preventing it from reaching Preview, Program, overlays or layers.
- Choose canvas size and frame rate separately, including experimental vertical 9:16 within the UHD pixel cap. Rotate or mirror outputs, monitors and windows.

## Video Cue, data and integration

- Video Cue now supports several lists, groups, pause, drag and drop, save/load and out-of-process media checks. GO never waits for a check.
- Data sources add explicit formats, looping, table fields and rows/columns direction.
- Remote control adds a **Links only** mode. A separate Companion module, `/companion.json` state and Talent Cue API functions are included.

## Stability and safety

- Fixed a rare launch crash when a project contained both Browser and Video Cue inputs by preloading CEF before decoder work starts. The same ordering protects adding a Browser input during a show.
- Improved NDI reconnect, decoder locking, List tail seek/restart, texture cleanup and full-disk recording finalization.
- Fixed key/fill stinger handling, invalid API numbers, Companion state serialization and several preload/input-switch races.
- HongMix now keeps three session backups and provides **HongMix › Show Log**. Stream keys, SRT passphrases and protected-link keys are redacted.

## Options and defaults

**Ask before New / Open while live** is on by default. The following remain off by default to preserve the previous behavior: first click acts in background windows, MultiView labels at bottom center, TCP password rule, audio follows the device clock, one unified tally rule, and held changes go on air with the next take.

## Verification and limits

- Build 216: Program drops 0/0/0 in two regression runs, launch pop 0, GPU 13.7–16.0% versus 15.5–16.0% for 2.5.1.
- 24 repeated launches and 10 Browser-add rounds while four clips decoded produced no crash. The complete 21-test suite and contributor Clock, Canvas, Video Cue and data-source app tests passed.
- DMG verification and strict app signatures passed; CEF is bundled and no private build paths were found.
- Not tested in this pass: a real OMT sender, the Companion module itself, the new options enabled on air, or new screenshots. One API request paused for 10 seconds on the first run after restoring state; the next five runs passed and the cause was not confirmed.
