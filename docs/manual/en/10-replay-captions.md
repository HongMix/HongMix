<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 10. Replay and live captions

## Instant Replay

<img src="../../screenshots/2.9.0/replay-en.png" width="640" alt="Replay">

1. Press **Replay** on the bottom bar and open the replay settings.
2. Choose the replay sources (CAM 1–4, up to 4), the recording format and the storage location. You can also assign them from the input ⚙ menu › replay source.
3. Start recording, mark a moment, and play it back at normal speed or in slow motion.
4. Export: **⋯** on a clip row › **Export this clip (MP4 · horizontal/vertical)**. For several, Command-click them, then press **Export N selected clips**. 16:9, 9:16 or 1:1, one angle or all angles, normal, 50% or AI slow motion, 0–2 second handles, H.264, HEVC or ProRes. It is processed in the background. You can also send a clip to Video Cue.

<img src="../../screenshots/2.9.0/replaysettings-en.png" width="640" alt="Replay settings">

- AI slow motion uses a lot of GPU, so it is off in new projects. When on, it automatically switches to GPU blending when Program is busy and pauses background AI work.
- The replay buffer is a temporary file for replays during the show. You can clean it up with **Settings › Storage › Clear the replay buffer when HongMix quits**. Saved clips and exported files are never deleted.
- Replay records up to 1080p, at the program's frame rate. With a larger program (4K, for example) the cameras are scaled down for recording, and Replay and Delay scale them back up; the LIVE picture stays full size. 4K on several cameras at once is more than the Mac's video encoder can keep up with reliably.
- If you change the program format, the next Replay recording starts a new buffer. **The old footage and events are deleted without asking**, so export the clips you need first.
- Replay keeps 30 GB free on its disk: [chapter 15](15-settings.md#space-replay-keeps-free-on-the-disk).
- Turning on **Settings › Appearance › Input tiles: R chip only on inputs assigned to a Replay CAM** keeps tiles tidy.

> [!WARNING]
> If the stream picture stutters, turn off AI slow motion. Auto recovery does not restart replay recording.

### The Replay window

| Area | What it holds |
|---|---|
| Header | **Record** / **REC** (start and stop replay recording), status, disk time, **REC TC** |
| **DECK A** / **DECK B** | Two playback decks. Badges show **LIVE** / **PLAY** / **PAUSE**, the angle (**CAM n**) and the slow-motion mode (**AI**, **AI RT**, **BLEND**). Click a deck's picture to select it. **LIVE** on a deck returns it to live |
| **REPLAY SOURCES** | Big live pictures of CAM 1–4. Click a picture (or press 1–4) to change the angle of the selected deck. Under each picture, choose the input in **Picture** and the sound recorded with it in **Sound** (see [Camera sound](#camera-sound-303) below). An empty CAM is a **+** (**Choose source**) box |
| Transport | **Back 5 s**, **Back 1 frame**, play/pause, **Forward 1 frame**, **Forward 5 s**, speed **25% · 50% · 75% · 100% · 200%** and a slider (5–200%), **Reverse**, **LIVE (selected channels)** |
| Marks | **SET IN**, **SET OUT / SAVE CLIP**, **QUICK 5s / 10s / 20s** (save the last 5, 10 or 20 seconds as an event), **▶ Last clip**, **TAKE clip** |
| **CLIP BIN** | Saved clips: picture of the first frame, name, **IN**, **OUT**, **Length**, **Angle**. Double-click a clip to load it into a deck (Deck A, or B while A runs a Delay). The **A** / **B** buttons play it on that deck. **⋯** (or right-click) menu: **Edit Name and IN / OUT…**, **Angle**, export, add to the Video Cue list, **Delete Clip** |

##### Camera sound (3.0.3)

In **Sound**, choose what is recorded with each CAM: **This camera's own sound (default)**, the sound of another input, **Master**, bus A–G, or **No sound**. A change applies to what is recorded from then on. A bus that carries the replay's own sound is marked ⚠︎, because that sound is recorded again.

##### Edit a saved clip (3.0.3)

Double-click the IN or OUT time of a clip, or choose **⋯** › **Edit Name and IN / OUT…**. Type a name, and type a time, or seconds such as +2 or -1.5 to move it. There are also **−1s / −1f / +1f / +1s** and **Use Selected Deck's Position**. Nothing changes until you press **Apply**. Both points must be recorded, and OUT must be after IN. In a narrow window IN / OUT share one column, and you change the angle in the **⋯** menu.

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

## Delay (3.0.2)

Sends a camera out seconds, minutes or hours late. It plays Replay's own recording at "now minus the time you set". Channels A and B are separate, so two tables or two stages can run side by side. This is not the [broadcast delay](09-outputs.md#broadcast-delay-and-dump) of stream and recording outputs.

### Turning it on
1. In the **Replay** window, pick your cameras under **REPLAY SOURCES**.
2. On **DECK A** or **DECK B**, switch **Replay** to **Delay**. Each channel has its own switch.
3. Type a number next to **Delay**, choose **Seconds · Minutes · Hours**, and press **Apply**. **max** beside it is the longest time the disk can hold now.
4. Press **Start Replay Recording**.
5. Send the **Replay A** or **Replay B** input to Program or an output. No input yet? Use **Add Input › Instant Replay**.

> [!WARNING]
> **Until the delay has filled, the picture is black and there is no sound.** (If you switch Delay on while the channel is already on air, the picture of that moment stands still instead.) With a 30-minute delay that takes 30 minutes. Take the channel to air after its badge changes from **BUILDING** to **DELAY**. If you start recording at least as long before the show as your delay, there is no wait. If you make the delay longer while it is on air, the picture stands still until the new delay has filled.

> [!WARNING]
> **Do not open a project that uses Delay in 3.0.1.** 3.0.1 has no Delay, so the live picture goes out.

### Controls on air

| Button | What it does |
|---|---|
| **⏸ Hold** / **▶ Resume** | Freezes the picture and lets the delay grow. Resume plays on from where it stopped |
| **−10 s** / **+10 s** | 10 s less delay (skips ahead) or more (as far back as the recording goes) |
| **LIVE** | Drops the delay and goes live. Asks first when the channel is on an output |
| **CAM 1–4** | Buttons under the picture. Change that channel's camera only |
| **🔒 Lock** | Keeps the delay from being changed by accident |

- On an output, changing the time or switching Replay ↔ Delay makes the picture jump, so HongMix asks first. It also asks before stopping the Replay recording or deleting all footage.
- The **Monitor** tab (next to **Decks A·B**) shows both channels' incoming and outgoing pictures and has **Apply the same delay to both**.
- Footage that has not gone out yet is never deleted automatically. If disk space runs low, the window warns you: shorten the delay or free up space.

### Output sound, and closing the input
- If an output's **Video Source** is **Replay A** or **Replay B** and its **Audio Bus** is **Master**, the delayed picture's own sound goes out instead of the live Master. The output settings say **Sound: Master is live, so this delayed picture's own sound goes out instead.** This sound does not follow the mixer's mute and fader. To send other sound, choose another bus.
- Such an output gets no [closed captions](#closed-captions-cea-608-302), because they would run ahead of the picture.
- A Delay input that is set on an output can't be closed. Choose another picture for that output first.
- The camera, the delay time and the Replay / Delay switch of each channel are saved with the project. After a restart the delay fills again from the start.

### Delay Lock
- You cannot change that channel's delay time, Hold, ±10 s, LIVE, the Replay / Delay switch or the camera buttons.
- Stopping the Replay recording and deleting its footage are refused too, because the delay plays from that recording.
- Opening another project and changing the program format are not blocked. Lock is not saved with the project.

### Clips and TAKE while delaying
- **Mark In** / **Mark Out** on a Delay deck mark a clip at the Delay position. Clips go to the **CLIP BIN**.
- A channel that is delaying is never used to play clips. **TAKE clip** plays on a channel in **Replay** mode (A first), so that channel needs its Replay input.
- If both channels are set to Delay, clips cannot play. Switch one to **Replay**.

> [!TIP]
> **When to use it** Coverage where results must be held back for a while: air channel A with a delay and keep channel B on Replay for clips.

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
## Closed captions, CEA-608 (3.0.2)

Puts Live Captions inside the video, so viewers turn them on and off with the player's CC button. The picture stays clean. Works in **H.264** streams and recordings, is **off by default**, and is set for each output.

1. Start Live Captions in **⋯ Tools › Captions…**.
2. In a stream's or recording's settings, under **Closed Captions**, turn on **Embed closed captions (CC)**.
3. Under **Captions to send**, choose **Original** or **Translation**.
4. On YouTube, set **Stream settings › Captions** to **Embedded 608/708**.

<img src="../../screenshots/3.0.2/cc-stream-en.png" width="520" alt="Closed Captions (CC) in the stream settings">

- Only finished lines are sent. They go out even without captions on Program.
- An output whose video source is a Delay channel gets no captions.
- **Language limits:** CEA-608 has English and Western European letters only. For Korean, Japanese, Chinese or Cyrillic speech, turn on translation (for example English) and send **Translation**. HongMix warns you when a language can't be sent.
- HEVC and ProRes outputs cannot carry them. CEA-708 is not supported.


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

## Clip Studio (3.0.8)

While a recording runs (or afterwards), scrub the recording file, mark moments and export clips. It only reads the file, so Program and the recording are not touched. Open it from **Window › Clip Studio** in the menu bar (or **File › Turn On Features…**).

1. In **Choose File**, pick a file under **Recording now**, or **Open Recording…**. MOV and MP4 only: TS recordings don't open.
2. While watching, mark with **number keys 1–9** (or the category buttons). Press **I** (clip start), then a number key, to make a clip from the start to now. Change the categories with **Edit Categories**.
3. Tick markers in the list and add notes. **Play All** plays them one after another in this window.
4. Export: **As recorded** (not re-encoded) or **9:16**, with the seconds before and after each marker. Clips go to the `Clips` folder next to the recording.

- **9:16** uses this Mac's video encoder. It asks first while a stream, recording or Replay runs.
- **Markers for Editing**: Final Cut Pro (FCPXML), Premiere Pro / DaVinci Resolve (XML).
- **To Item…**: makes the clips an item in the Video Cue input **Clip Studio**. Nothing goes on air by itself. Choose **When switched to Program** or **Operator presses GO**.
- Another Mac can open the recording folder over the network. Turn on **Receive from Other Mac** on the Mac that records, and items sent to it go into its Video Cue. With [Mac Link](22-mac-link.md#clip-studio-on-the-sub-mac) that key is not needed and the recording opens by itself.
- Sound is heard only on the audio mixer's **Headphones** output.
- Markers are saved in `<file>.markers.json`. For a Stream Deck button use the API function `ClipMarker`.

## Replay with two Macs (3.0.8)

Another Mac can operate Replay, or do the recording. See [chapter 22, Mac Link](22-mac-link.md#sharing-replay).

---

[← 9. Outputs](09-outputs.md) · [Contents](README.md) · [11. On-air safety →](11-on-air-safety.md)
