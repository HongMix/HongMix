<sub>HongMix 3.0.0 Manual · [Contents](README.md)</sub>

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

### The Replay window

| Area | What it holds |
|---|---|
| Header | **Record** / **REC** (start and stop replay recording), status, disk time, **REC TC** |
| **DECK A** / **DECK B** | Two playback decks. Badges show **LIVE** / **PLAY** / **PAUSE**, the angle (**CAM n**) and the slow-motion mode (**AI**, **AI RT**, **BLEND**). Click a deck's picture to select it. **LIVE** on a deck returns it to live |
| **REPLAY SOURCES** | CAM 1–4. Click (or press 1–4) to switch the selected deck's angle; **▾** chooses the input |
| Transport | **Back 5 s**, **Back 1 frame**, play/pause, **Forward 1 frame**, **Forward 5 s**, speed **25% · 50% · 75% · 100% · 200%** and a slider (5–200%), **Reverse**, **LIVE (selected channels)** |
| Marks | **SET IN**, **SET OUT / SAVE CLIP**, **QUICK 5s / 10s / 20s** (save the last 5, 10 or 20 seconds as an event), **▶ Last clip**, **TAKE clip** |
| **CLIP BIN** | Saved events with IN/OUT timecode and time of day, duration and angle. Double-click a clip to load it into Deck A. Export (⬇) and send to Video Cue from each row |

**TAKE clip** plays the last event on Replay A, puts Replay A on air, and cuts back to the previous input when it ends. It needs a Replay A input (**Add Input › Instant Replay**).

### Keyboard keys (Replay window)

| Key | Action |
|---|---|
| **⇧⌘R** | Start / stop replay recording |
| **I** | SET IN (press again to move the IN point) |
| **O** | SET OUT / SAVE CLIP. With no IN point, saves the last 5 seconds |
| **Space** | Play / pause the selected deck |
| **← / →** | Back / forward 1 frame |
| **1–4** | Angle (CAM 1–4) of the selected deck |

These keys work while the Replay window is in front. A key you also assigned in **Settings › Shortcuts** runs that shortcut instead.

### Typical workflow

1. Before the show, set the sources (CAM 1–4) and add a **Replay A** input (and **Replay B** for a second angle).
2. Press **Record** (⇧⌘R). It keeps recording the sources until you stop it.
3. Something happens: press **QUICK 10s**, or **I** at the start and **O** at the end.
4. Select a deck, double-click the clip, and check it with **Space**, **← / →**, the speed buttons and **1–4** for the best angle.
5. On air: **TAKE clip** for the last event, or put the Replay A input on Program yourself and play the deck. Press **LIVE** to return a deck to live afterward.

## Live captions

1. Open **⋯ Tools › Captions…**.
2. Choose the **Audio source** (Master or buses A–G) and the **Spoken language** (37 languages). Turn on translation if needed.
3. Press **Add Caption Input** and put the live-caption input it creates on an overlay.
4. **Start Captions**. The first time, allow **Speech Recognition**.

- Speech recognition runs on the Mac. macOS 26 or later uses the new on-device engine; earlier versions use the **Classic engine**.
- **Layout** (position and size), text size, color and outline, minimum display time, **Show the sentence being spoken (light blue)**, **Clear after silence**.
- **Caption lines** applies to the original text, and **Translation lines** (1–4, default 2) to the translation below it.
- **Corrections (.csv: original,corrected)** fixes names and terms that are often misheard.
  - **Edit corrections… (3.0.1)**: edit "heard as → write as" right in the window, no CSV needed. **Save and apply** uses it from the next line (captions already on air stay as they are).
  - **Recent captions (3.0.1)**: the last 20 lines with their time. Click **Add correction** on a misheard line and the corrections list opens with that sentence filled in.
- **Save .srt caption file (~/Movies/HongMix)**.

> [!TIP]
> **Use it when** you need accessibility for deaf and hard-of-hearing viewers, a lecture by an overseas speaker (an English → Korean translation line), or an SRT for in-house broadcast records.


## Replay → Program transitions (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/d-replay-to-program-en.png" width="480" alt="Replay → Program"></p>

Choose how a replay goes to Program and how it comes back: Cut, Mix, Wipe or one of Stinger 1–4.

**Step by step**
1. Press **Replay** on the bottom bar and open the replay settings › **Playback**.
2. **REPLAY → PROGRAM: going in**: Cut, Mix, Wipe or Stinger 1–4 (Mix / Wipe with a duration).
3. **Coming back**: the same choices; used when **REPLAY → PROGRAM: cut back to the previous input when the event ends** is on.
4. Send a replay to Program as before. With Mix, Wipe or a Stinger the replay waits on its first frame and starts playing as it goes out (at the stinger's cut point), so no action is missed.

**Options and defaults**: **Cut** both ways (as before). Your Preview is put back after the take.

**Common mistakes**
- *It cut instead.* Another transition or the T-bar was already moving ("Another transition was running, so it cut instead"), or the stinger has no media ("no media" next to it). Load the stinger in Tools › Stinger Settings.
- *Your own CUT / AUTO is never cancelled by a replay arriving*: the replay waits until your take finishes.

---

[← 9. Outputs](09-outputs.md) · [Contents](README.md) · [11. On-air safety →](11-on-air-safety.md)
