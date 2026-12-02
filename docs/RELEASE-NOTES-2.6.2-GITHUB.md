# HongMix 2.6.2 · build 216

Again, most of this release was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in 26 PRs — thank you!

> **Before you update:** the basics need nothing but the installer.
> - OMT input needs `libomt` and `libvmx` installed once; see the full manual.
> - DeckLink cards need Blackmagic Desktop Video.
> - Companion needs Remote control enabled with **Devices on the network**. The existing vMix module is the verified option; the new HongMix module packaging/import procedure has not yet been verified.
> - macOS may require **Open Anyway** on first launch because the app is not notarized yet.

2.6.0 and 2.6.1 were not published; all of their work is included here.

- Clock and OMT inputs, per-input **Never on air**
- Independent canvas size/frame rate, experimental vertical 9:16, output rotation and mirroring
- Video Cue lists, groups, pause, drag/drop, save/load and non-blocking media checks
- **Links only** remote access, Companion module, `/companion.json` and Talent Cue API
- Fixed a rare Browser + Video Cue launch crash, NDI reconnect, full-disk recording, List tail seek and several API/decoder races
- Three session backups and a secret-redacted app log

Build 216 passed the complete 21-test suite, contributor app tests, 24 repeated launches, Browser-add stress, DMG and signature checks. Program drops were 0/0/0. A real OMT sender, the Companion module itself and the new options enabled on air were not tested in this pass.

Full notes: [English](https://github.com/HongMix/HongMix/blob/main/docs/RELEASE-NOTES-2.6.2.md) · [한국어](https://github.com/HongMix/HongMix/blob/main/docs/RELEASE-NOTES-2.6.2.ko.md)
