<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

# 10. Replay and live captions

## Instant Replay

<img src="../../screenshots/2.9.0/replay-en.png" width="640" alt="Replay">

1. Press **Replay** on the bottom bar and open the replay settings.
2. Choose the replay sources (CAM 1–4, up to 4), the recording format and the storage location. You can also assign them from the input ⚙ menu › replay source.
3. Start recording, mark a moment, and play it back at normal speed or in slow motion.
4. Export: the ⬇ on a clip (Command-click for several). 16:9, 9:16 or 1:1, one angle or all angles, normal, 50% or AI slow motion, 0–2 second handles, H.264, HEVC or ProRes. It is processed in the background. You can also send a clip to Video Cue.

<img src="../../screenshots/2.9.0/replaysettings-en.png" width="640" alt="Replay settings">

- AI slow motion uses a lot of GPU, so it is off in new projects. When on, it automatically switches to GPU blending when Program is busy and pauses background AI work.
- The replay buffer is a temporary file for replays during the show. You can clean it up with **Settings › Storage › Clear the replay buffer when HongMix quits**. Saved clips and exported files are never deleted.
- Turning on **Settings › Appearance › Input tiles: R chip only on inputs assigned to a Replay CAM** keeps tiles tidy.

> [!WARNING]
> If the stream picture stutters, turn off AI slow motion. Auto recovery does not restart replay recording.

## Live captions

1. Open **⋯ Tools › Captions…**.
2. Choose the **Audio source** (Master or buses A–G) and the **Spoken language** (37 languages). Turn on translation if needed.
3. Press **Add Caption Input** and put the live-caption input it creates on an overlay.
4. **Start Captions**. The first time, allow **Speech Recognition**.

- Speech recognition runs on the Mac. macOS 26 or later uses the new on-device engine; earlier versions use the **Classic engine**.
- **Layout** (position and size), text size, color and outline, minimum display time, **Show the sentence being spoken (light blue)**, **Clear after silence**.
- **Caption lines** applies to the original text, and **Translation lines** (1–4, default 2) to the translation below it.
- **Corrections (.csv: original,corrected)** fixes names and terms that are often misheard.
- **Save .srt caption file (~/Movies/HongMix)**.

> [!TIP]
> **Use it when** you need accessibility for deaf and hard-of-hearing viewers, a lecture by an overseas speaker (an English → Korean translation line), or an SRT for in-house broadcast records.

---

[← 9. Outputs](09-outputs.md) · [Contents](README.md) · [11. On-air safety →](11-on-air-safety.md)
