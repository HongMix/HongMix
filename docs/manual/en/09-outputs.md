<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 9. Outputs

Each output button on the bottom bar has two parts: the body starts/stops, and the gear opens settings.

## Program format and scan mode

<img src="../../screenshots/2.9.0/videosettings-en.png" width="640" alt="Settings › Video">

In **Settings › Video**, set the **Program Format** for the whole project. You can change it only after stopping all outputs.

1. **Canvas size**: 1080p, 720p, 2160p and so on, or **Custom…** (even pixel counts, each side 160–7680, total pixels no more than UHD). Vertical canvases are **experimental**.
2. **Frame rate**: 23.976, 24, 25, 29.97, 30, 50, 59.94, 60. Each menu item has a short description — 23.976 (24p NTSC · film), 24 (24p whole number), 25 · 50 (PAL), 29.97 · 59.94 (NTSC), 30 · 60 (whole numbers).
3. **Scan**: **Progressive (p)** (default) or **Interlaced (i)**. Interlaced can be chosen only for 1080 (50 · 59.94 · 60), PAL 720×576 (50), and NTSC 720×480 (59.94, NDI only).

**Notation**: everywhere, the resolution is written with its scan mode — 1080p23.976, 1080i59.94, 720p50 (never 23.98). For interlaced, the frame rate is the **field rate** (1080i50 = 50 fields per second = 25 frames).

**Where interlaced actually applies**

| Output | When set to interlaced |
|---|---|
| **DeckLink** | The card's interlaced mode (for example 1080i50). HD and PAL are upper field first |
| **NDI** | Interleaved flag, always upper (even-line) field first |
| Recording, stream, MultiView, display monitor | **Stay progressive** (same rate; for example, 1080i50 gives 50p) |

HongMix renders progressive frames at the field rate, and only the DeckLink and NDI outputs weave two consecutive frames into one interlaced frame. Countdown, Test Signal and Replay stay frame-accurate at the field rate. This setting is saved with the project and kept when you make a new project (2.9.0). If you change to a frame rate with no interlaced mode (for example 25), the interlaced setting turns off too. Older versions ignore this setting and open it as progressive.

> [!TIP]
> **Use it when — interlaced**
> A broadcaster's SDI router or OB truck accepts only 1080i50 / 1080i59.94. Set the program to 1080i50 and DeckLink goes out as 1080i50 while the recording and YouTube stream go out as 1080p50 at the same time.

## Per-output format (NDI and DeckLink)

<img src="../../screenshots/2.9.0/outputformat-en.png" width="640" alt="Per-output format">

NDI and DeckLink outputs can each have their own resolution, p/i and frame rate. OMT outputs can too, progressive only.

1. Click the gear on **EXTERNAL** › choose an output.
2. Under **Output format**, choose **Same as program** (default) or **Custom**.
3. For Custom, pick the resolution, **Scan** and **Frame rate**. The result is shown on the line below (for example "1080i50 · converted from program 1080p50 · no frames lost").

- Resizing is done on the GPU. For the rate you can choose only **program rate or lower**, and it is made by dropping frames.
  - Whole-number ratios (59.94→29.97, 50→25) are clean.
  - If the ratio is not a whole number, or you convert between NTSC (÷1.001) and whole-number rates, a yellow **judder warning** appears.
- **If a rate higher than the program is saved** (for example, an output set to 50p and later turned on in a 25p program), it does not fail: it **turns on at the program rate** (2.9.0).
- The DeckLink menu lists only the modes that card supports (NTSC 486-line SDI excluded). Sound goes out aligned with the output frames.
- If every output is **Same as program**, there is no extra work.
- Recording and streaming use their own recording resolution/frame rate and stream resolution settings.

> [!TIP]
> **Use it when** you run a 1080p50 show and send 1080p25 (lightweight) by NDI to the video director's laptop and 1080i50 by DeckLink to the OB truck at the same time.

## Recording (REC)

1. Open **Recording Settings** with the gear on **REC**.
2. Choose the **Folder**, **Container** (MP4, MOV, **MPEG-TS (survives interruptions)**), **Video Codec** (H.264, HEVC, ProRes 422), and bitrate. ProRes uses MOV.
3. **Recording resolution** and **Recording frame rate**: you can record smaller than the project (for example 2160p → 1080p, 50p → **Half** 25p). Resizing is on the GPU.
4. **New file every**: a new file every N minutes (0 = off). The cut happens with no frames lost.
5. **Recording Safety** and **Multitrack Audio**: see below.
6. **Test disk speed**: writes briefly to the recording folder's disk and tells you whether it is fast enough for this recording (not available while recording).
7. Press **REC**. The estimated recording time left appears at the top.

- Pressing **REC** while recording opens a box right above the button: pause, end or keep recording ([Pausing a recording](#pausing-a-recording-307)). Ending asks once more. Stopping a **STREAM** asks too. The API `StopRecording` / `StopStreaming` does not ask.
- If you start two recordings in the same folder in the same second, `_2` is added to the later file.
- **Add Recording** lets you create several recording outputs (for example a ProRes master plus an H.264 proxy).
- A running output can't be removed. Stop it first, then right-click › **Delete**. (3.0.2)
- **New defaults (3.0.2):** a newly added recording is **H.264, MP4**, and MultiCorder in a new project is **HEVC, MP4** (both were H.264, MOV). Projects you already have keep their settings. **[New]** keeps a MultiCorder format you chose yourself, but H.264 + MOV, the same as the old default, becomes HEVC + MP4.
- **Quality (3.0.2):** H.264 and HEVC recordings and MultiCorder now reach the bitrate you set. Files can be up to about 1.4 times larger than before, so plan the space or lower the bitrate.

> [!TIP]
> **Free disk space**
> Before recording, always check **Disk free** in the **Pre-show Check** and **Recording disk** in the **Pre-flight Check** ("free space … · about … hours of recording"). Format external SSDs as APFS or exFAT. FAT32 stops recording at 4 GB.

> [!WARNING]
> HDDs get slower as they fill. Use an SSD for long recordings, and if the disk speed test says "tight", lower the bitrate.

### Encoding Test and load warning (3.0.2)

Measures in about 40 seconds how much video this Mac can encode at once. It runs once by itself the first time you open 3.0.2 (in a hurry, press **I need to go live now**; it measures next time).

1. Open **Pre-show Check…** and press **Open** next to **Encoding Test**.
2. If there is no result yet, press **Start Test**. Do it while nothing is streaming or recording.
3. Pick the number of streams, recordings, camera recordings and Replay cameras, with codec, size and frame rate. Nothing is really started.
4. Up to **85%** is the stable range, up to **100%** works with little room left, above that frames are lost. **Copy Result** copies the figures.

- **It asks before you go over:** when the recording, stream, MultiCorder or Replay you click would pass 100%, choose **Cancel** or **Start Anyway**. **Use HEVC** also appears when it helps (this time only; your saved setting stays).
- Closing or minimizing the window with the question starts nothing.
- Only clicks ask. Shortcuts, the API and Companion start right away.
- It covers encoding only. Check disk space and upload speed in the [Pre-show Check](11-on-air-safety.md#pre-show-check). Limits differ from Mac to Mac.

### Pausing a recording (3.0.7)

<img src="../../screenshots/3.0.7/recpause-en.png" width="420" alt="Recording box">

Leaves breaks out and keeps one file. Picture and sound during the pause are not in the file, and the recording goes on without a gap.

1. Press **REC** while recording.
2. With one recording, choose **Pause**, **End recording** or **Keep recording**. With several, **Recordings** and **Input recordings (MultiCorder)** are listed apart: handle them one by one or with **Pause all** / **Resume all**.
3. While paused, the REC button blinks orange and shows how long it has been paused. With one recording, one press resumes into the same file. With several, the box opens.

- Streams, Replay and the other recordings go on.
- With **Show Lock** on, pausing and ending need a 2-second hold. Resuming does not.
- Everything up to the pause is saved to the file as you pause. If you pause before anything was recorded and then end it, no empty file is left.
- After 10 minutes of pause HongMix reminds you once. Change the time under **Recording Safety**, **Remind me when a recording stays paused**.
- Timecode counts on from the start of the file, so after a pause it differs from the time of day by the length of the pause.
- API: `PauseRecording`, `ResumeRecording`, `PauseResumeRecording`, `PauseMultiCorder`, `ResumeMultiCorder`, `PauseResumeMultiCorder` (Input = that input only).

### Recording Safety (backup disk and spill)

| Setting | What it does |
|---|---|
| **Warn when disk time is low** | Off, or a warning at N minutes of recording left |
| **Remind me when a recording stays paused** | One reminder after N minutes of pause (10 by default), or off |
| **Backup recording (second disk)** | Choose a folder on a second disk. The same file is written to both disks at once (encoded once) |
| **Continue on another disk when full** | When the recording disk fills up, the next file starts on the backup disk with no frames lost |
| **Continue in folder (empty = backup folder)** | Where that next file goes, if not the backup folder |

While recording, the section shows **Time left on this disk** and the backup file name.

- If the backup disk fails, you see **Backup recording failed — the main recording continues.**
- If the main disk fails, recording goes on on the backup disk (**The main disk failed — recording on the backup disk.**).
- The XML API reports `backupFile`, `backupState`, `mainDiskFailed`, `spills` and `remaining` per output in `<outputStats>`.

> [!TIP]
> **Use it when** a long conference is recorded to one SSD: put the backup on a second SSD and turn on **Continue on another disk when full**. A pulled cable or a full disk no longer ends the recording.

### Multitrack audio

**Track 1** is the output's own audio (Master or the bus chosen under **Audio Bus**). Under **· extra tracks**, click **M** and bus letters **A–G** to add more tracks. The line below shows the result, for example "The file gets 3 audio tracks: 1 = Master, 2 = A, 3 = B".

- Use buses such as "mics only" and "music only" and remix them in your editor. MOV, MP4 and TS all support it.

## Streaming (STREAM)

<img src="../../screenshots/2.8.2/01-stream-settings-en.png" width="640" alt="Streaming settings">

<p align="center"><img src="../../screenshots/3.0.0/d-rtmps-target-en.png" width="480" alt="Verify TLS certificate"></p>

1. Open **Streaming Settings** with the gear on **STREAM**. Click **Add Stream**.
2. Choose YouTube, Twitch or another service under **Platform** and the **Recommended** settings (resolution and bitrate) are filled in. **↺ Use recommended** restores them, and **Official recommended settings** opens the platform's guidance page.
3. Enter the **Server URL** and **Stream Key**. For SRT: **Caller (connect to remote)** or **Listener (wait for caller)**, latency, passphrase, Stream ID.
4. Under **Encoding**: **Video Codec** (H.264 / HEVC), **Video Bitrate**, **Bitrate mode**, **Keyframe interval**, **Audio Bitrate (AAC)**:
   - **VBR**: aims at the bitrate you set. The quality can go down when the internet gets slower. UDP streams and streams delayed by more than 30 seconds are not lowered. To turn this off: Settings › Engine › Recording · outputs.
   - **CBR (constant)**: the bitrate you set is never lowered, also when the internet gets slower. If the encoder can't do CBR, it sends max-capped VBR and tells you.
5. Press **STREAM**. If a problem is found, the Pre-flight Check appears first and you choose whether to start anyway.

<img src="../../screenshots/2.8.2/02-platform-list-en.png" width="640" alt="Platform list">

<img src="../../screenshots/2.9.0/encoding-en.png" width="640" alt="SRT CBR encoding">

- While connecting, reconnecting or in error, **STREAM** blinks orange; once connected it is red. A failed connection says why: the server refused the stream key (expired or single-use key, or the live isn't set up, e.g. Facebook Live Producer), the secure connection (RTMPS) failed, the server address can't be found, or the server can't be reached (port/firewall). FFmpeg's own message is on the line below and on hover. The **Stream monitor** shows the last 60 seconds of bitrate (orange = drops), SRT RTT and loss, and reconnects.
- **Dual Path (Backup Stream)**: makes one more output with the same settings and sends it to a second server (YouTube's backup URL, a second SRT address).
- **Broadcast delay**: see [Broadcast delay and DUMP](#broadcast-delay-and-dump).
- **Return feed (SRT, back to the field)**: choose it under Add Output. It sends the program picture back to the field as an SRT listener. It runs independently of STREAM.
- **Mix-minus**: set an output's sound to "Master, without ○○" so the remote site doesn't hear itself.

### Vertical 9:16 / square 1:1 simulcast

<img src="../../screenshots/2.8.2/04-vertical-9x16-blur-en.png" width="640" alt="9:16 blurred background">

1. Make one more stream output and choose **Vertical 9:16** or **Square 1:1** under **Output picture › Aspect**.
2. **Fill**: **Crop**, **Fit + blurred background**, **Fit + black**.
3. For Crop, set the **Crop position** with **Left / Center / Right** or the slider. **You can move it during the show** and it glides to the new position.
4. With **Show the vertical safe area on Preview** on, Preview draws the vertical frame. A zoomed crop can be sharpened with MetalFX.

- Recording outputs have the same **Output picture** section, so you can record a vertical copy at the same time.
- API: `SetOutputCrop` with `Value=output,position`, where output is the output's name or number and position is `left`, `center`, `right` or a number from 0 to 1. Example: `SetOutputCrop&Value=Vertical,0.3`.

> [!TIP]
> **Use it when** you do an Instagram or TikTok vertical live at the same time as a landscape YouTube show. If the host moves off center, just move the crop position on air.

### Broadcast delay and DUMP

Stream and recording outputs can go out late by a fixed time, so you have time to react before something reaches viewers.

1. In the output's settings, choose **Broadcast delay**: **Off (live)** or 5 seconds to 6 hours.
2. Choose **Delay storage**: **Auto (memory up to 1 min, disk above)**, **Memory**, or **Disk (SSD)**. For disk, pick a folder or keep **Default (cache folder)**. The line below shows how much memory or disk the delay needs, and warns if there is not enough space.
3. Start the output. A purple **DELAY** badge with the time appears at the top.

- The encoded picture is held back, so there is no quality loss. Disk storage keeps 1-minute chunk files and deletes each one once it is sent. If the disk fills during the show, the rest continues in memory.
- **DUMP** (red, next to the badge) throws away the delayed part and goes live at once, after the **Dump the delayed part?** confirmation. Scenes that were not out yet never reach viewers. The badge then reads **DELAY off (live)**.
- The delay can't be changed while the output runs.
- API: `SetDelay` (Value = seconds; sets every stream and recording output, applied at the next start), `DelayDump` (dumps every running delayed output).

> [!TIP]
> **Use it when** a live call-in or audience Q&A could go wrong. With 30 seconds of delay, DUMP removes the bad moment before anyone sees it.

## EXTERNAL (NDI, OMT and DeckLink)

1. Open **External Output Settings (NDI · OMT · DeckLink)** with the gear on **EXTERNAL**.
2. Under **Add External Output**, choose NDI, OMT or DeckLink (SDI/HDMI). For NDI, set the **NDI Source Name**; for OMT, the **Name other computers see** and **Quality**; for DeckLink, the **Output device**.
3. Set the **Output format** if needed (see above).
4. Press **EXTERNAL**.

- **Fill & Key (transparent background, overlays only)**: on DeckLink cards that support external keying, sends overlays with alpha. Set the video source to Output 2–4 and set that Output to **Overlay alpha**.
- An NDI output with no receivers skips the video and audio work, and when a new receiver connects it sends the picture within about 0.1 second.

### OMT output

<img src="../../screenshots/3.0.7/omt-en.png" width="480" alt="OMT output settings">

Sends picture and sound to other computers over OMT (Open Media Transport). HongMix does not include the OMT library, so [install OMT](03-inputs.md#omt) once first. Without it, the output settings show the same guide and the output does not start.

- **Quality**: High, Medium (default) or Low. The OMT project's estimates at 1080p60 are about 260, 200 and 86 Mbps. A wired gigabit network is recommended.
- Video source (Program, Preview, Output 2–4, MultiView, an input) and audio bus are chosen as for NDI. OMT goes out progressive only.
- Alpha (Fill & Key) is sent when the Output chosen as video source is **Overlay alpha** at the moment the output starts. After changing it, stop and start the output.
- The output's row shows the number of receivers, their tally and dropped pictures. With no receiver, nothing is compressed.

A project with an OMT output still opens in 3.0.6 and earlier, without that output; saving it there removes the output from the file.

> [!NOTE]
> Not yet tested against a real OMT receiver. Use NDI where you need a proven setup.

## Output sources and leaving out overlays

For each recording, stream, External and display output you can choose a **Video Source**: Program, **Clean (no overlays)**, Preview, Output 2–4, MultiView, or a single input. Per output, turn off the channels you want to leave out under **Overlay**. If you delete the input you chose, the output safely returns to Program.

- **Output 2–4 (Aux)**: choose **Output N (Aux)** as a monitor or display source and that output follows Output N. If you change the source of Output N, every output following it changes too.
- **Rotation and mirroring**: per output, **Rotation** (90° / 270° for a vertical screen) and **Mirror** / **Mirror vertically**. They apply from the next start. SDI has a fixed size, so a vertical picture goes in with side margins.

API:
- `SetOutputSource` (Value=output,source).
- `SetOutputOverlays` (Value=output[,overlays left off]; for example `Stream,2,3` leaves off overlays 2 and 3, `Stream` turns all back on). Only for outputs that show Program.
- `SetOutputOrientation` (Value=output,0|90|180|270[,h][,v]; `h` = mirror, `v` = mirror vertically). For example `Record,90` or `NDI 1,0,h`.

## A/V Sync Measure (new window)

It **measures, in ms,** how far sound and picture are apart and puts the result straight into the input's [audio delay](07-audio-mixer.md#per-input-audio-delay). There are two modes.

**Where to open it**: bottom bar **⋯ Tools › A/V Sync Measure…**, or **Measure…** next to input ⚙ › **Audio** › **Audio delay (ms)** (that input is preselected).

| Mode | When | What it does |
|---|---|---|
| **Precise (flash + beep)** | You want the exact delay of a camera or capture path | Sends the test signal's flash and beep and compares the picture and sound that come back |
| **Lip Sync Check** | You want to check existing footage or a program as it is | Matches a speaker's lip movement with the sound |

### Precise (flash + beep)

**Wiring (either one)**
- **Camera filming a monitor:** DeckLink 1 → monitor → Camera 1 films that monitor. The camera must see the **whole** screen, and the microphone must hear the monitor's speaker.
- **Cable loopback:** connect the output cable straight into an input.

**Step by step**
1. Open **A/V Sync Measure…** and choose **Precise (flash + beep)**.
2. In **Link**, pick an unused DeckLink or NDI output for **Send to**, and for **Receive on** the input that gets that picture and sound back (the camera filming the monitor, or the loopback input).
3. Press **Start Measuring**. For about 10 seconds it sends 10 flash + beeps at irregular intervals. **Stop Measuring** stops it at any time.
4. Read the **Result**. The median appears in ms with **sound ahead of picture**, **sound later than picture** or **in sync**.
5. If it looks right, press **Apply** (the button shows the value, for example Apply +80 ms) to put it into that input's audio delay. **Measure Again** repeats it; **Close** finishes.

<img src="../../screenshots/2.9.0/avsync-en.png" width="640" alt="A/V Sync Measure window — Precise">

**Reading results and limits**
- If fewer than **7** flash + beep pairs are found, no value is given. Check that the camera sees the whole screen, the mic hears the speaker, and the receiving input is the right one.
- The range is **±1 second**. Beyond that it shows "out of range" instead of a value.
- For a live input whose sound is **late**, you are told audio delay can't fix it (it only goes 0 and up). Delay the video instead.
- **Apply** only changes the value; it doesn't verify itself. Press **Measure Again** afterward. If the input's audio delay changed after measuring, you are asked to measure again.

### Lip Sync Check

It checks any source: file, camera, NDI or PGM. It uses the Mac's built-in face detection, so **no internet is needed**, and nothing on air is affected (check only).

1. Choose **Lip Sync Check** and pick the **Source to check**: **Chosen input** (or **or PGM**).
2. While the video plays, "Mouth open" and "Sound level" scroll smoothly together over the last 12 seconds, and the result keeps updating. The big number is the median of the last 3 results, eased so it doesn't jump. **Check again** restarts it.
3. Trust it when it says **High confidence**. **Apply** becomes available once the number has settled. **Low confidence** is only a hint, and when there is nothing to judge it shows the **last value** and how long ago.
4. If you chose an input, **Apply** puts the value into its audio delay (offset for files). PGM is check-only.

<img src="../../screenshots/2.9.0/avsync-face-en.png" width="640" alt="A/V Sync Measure window — Lip Sync Check">

**Conditions and limits**
- Only stretches with **exactly one face** on screen, **talking to the camera**, are used, and you need **at least 8 seconds** of them in total.
- Voice-over scenes, table shots, several people, profiles and music-only scenes are skipped automatically.
- Tested on a real 24-minute poker show recording: the original read +10 ms; with the sound pushed +100 ms it read +110 ms; pulled −80 ms it read −70 ms.
- **Keep watching on air** (off by default) only marks the input tile yellow when sound and lips are more than 1 frame apart. It never changes a value by itself. It pauses when there is no render headroom.
- The graphs read like a scope: 1-second ticks, a "now" line and a mirrored sound envelope. The face and mouth boxes come from the same frame as the preview, so they don't lag.

### Safety

- **It can't start while on air.** PGM can't be used during recording, streaming, external outputs, return feeds, MultiCorder or replay, nor while someone watches the web preview or a guest return is sending PGM. Choose an unused DeckLink or NDI output.
- If **REC, STREAM or an output starts** during a measurement, the **test signal is dropped on that very frame** and measuring stops. Opening a project stops it too.
- The measuring signal goes only to the output you chose.
- **Apply** can be undone with **⌘Z**.

> [!TIP]
> **Whoa, it can do that**
> Put a long recording, such as a poker show, on an input and switch on **Lip Sync Check**. With no cables and no test signal, it picks out the scenes where the host talks and tells you how many ms the sound is off. You can check whether a file's sound has drifted before editing.

## A/V sync measurements

The sound of a media file is mixed to match the frame shown on screen (also after start, cut, fade and pause). The Test Signal's beep plays on the same frame as its flash. These are values measured on a recording file with flash + beep (+ = sound is late).

| Measurement (recording file) | 2.8.8 | 2.8.9 | 2.9.0 |
|---|---|---|---|
| Media files, all of 23.976–59.94 | up to ±1 frame | within ±6 ms | within ±6 ms |
| 59.94 clip at 59.94 | +50 ms | −1.1 ms | −0.9 ms |
| Test Signal 29.97 | — | +0.1 ms | +0.1 ms |
| Test Signal 59.94 | +148 ms (about 0.15–0.2 s) | +16.7 ms (1 frame late) | **+0.1 ms** |

Replay export and live outputs use the same mix. The delay of external equipment (TVs, projectors, encoders) is not in this table, so check it on site with the [Test Signal](03-inputs.md#test-signal).

## DISPLAY (full-screen monitor)

<img src="../images/en-07-display-settings.png" width="640" alt="Display output settings">

1. Open the display output settings with the gear on **DISPLAY**.
2. For each of the **Monitors**, choose what to show (Program, Preview, MultiView, Talent Display, an input …) or off. **Identify monitors** shows a large number on each monitor for 3 seconds.
3. Optional: **Always on this display** (shows only the output even when you switch desktops), or make a **New output window**, move it to the monitor or desktop you want and then go full screen.
4. Press **DISPLAY** to turn it on and off.

- Close full screen with **Esc**, double-click, or right-click.
- Monitors are remembered by manufacturer and serial. Even if you re-plug a cable or the order changes, the output goes to the same monitor. If a connection drops, the output closes and reopens automatically when it reconnects.
- For each output window: **Choose overlays to leave off on this screen**, **Always on Top**, **Lock 16:9**.

## MultiCorder (ISO recording per input)

MultiCorder records each chosen input to its own file, showing that input's own picture. Run it next to the program recording to re-edit the show afterward.

1. Open **⋯ Tools › MultiCorder Settings…**.
2. Under **Save**, choose the **Folder**, **Codec** (H.264, HEVC, ProRes 422), **Container** (MOV, MP4, MPEG-TS; ProRes always uses MOV) and **Bitrate** (2000–150000 kbps). The disk speed test is here too.
3. Under **Inputs to Record**, tick the inputs. You can also tick **Record this input with MultiCorder** in an input's settings.
4. **⋯ Tools › Start MultiCorder**. Stop it from the same menu.

- Files are named `<input number>_<input name>_<date_time>`, at the program resolution and frame rate.
- The audio in each file is that input's pre-fader signal.
- An input whose sound starts later (for example a paused clip) is recorded with silence until then, so sound and picture match. (3.0.2)
- Settings can't be changed while MultiCorder records.
- API: `StartMultiCorder`, `StopMultiCorder`, `StartStopMultiCorder`, `SetMultiCorder` (Input=…, Value=on/off).

> [!TIP]
> MultiCorder puts a heavy load on the disk. The disk speed test in Recording Settings counts the checked MultiCorder inputs too.

## Stage and venue tools

### Talent Cue (stage timer and messages)

<img src="../../screenshots/2.9.0/talentcue-en.png" width="640" alt="Talent Cue">

**⋯ Tools › Talent Cue** on the bottom bar. This is the picture for the stage monitor that presenters and hosts see.

1. Countdown or count-up, **Length**, **+1 min** / **−1 min**, **Reset**. Change color **From remaining time** and **Make it stand out (blink)**.
2. **Messages (prepare → show / hide)**: prepare phrases such as "Please wrap up" in advance and press them. You can type your own too.
3. **When there is no message or timer**: logo, background color, background image, 24-hour clock.
4. **Blackout** / **End blackout**.
5. To send to a stage monitor, choose **Talent Display** in the display output ⚙ or in a per-monitor output. To use it as an input, add a Talent Display input.

**Moderator remote (browser link)**: from a phone or laptop on the same network, show/hide messages and control the timer. Anyone with the link can control it, so be careful when sharing. The moderator page has a **Full Screen** button so a tablet can serve as a stage monitor.

> [!TIP]
> **Use it when** you send a conference speaker the time left and a "One question only" message. With Backstage on, the Talent screen and moderator link (port 8089) stay alive even if HongMix stops ([Chapter 11](11-on-air-safety.md#auto-recovery-backstage)).

### Teleprompter

<img src="../../screenshots/2.8.1/05-teleprompter-en.png" width="640" alt="Teleprompter">

**Window › Teleprompter**.

1. **Script** tab: paste the script. A line starting with `# Name` begins a new block. Lines inside `[ ]` become colored headings (for example `[VCR 1 (2:31)]`). Press **Apply** (⌘↩) to push it to the prompter; the line you were reading stays in place.
2. **Display profile** tab: text size, line spacing, text width, reading line, colors, **Mirror** / **Mirror vertically** (for glass reflectors), position, scale, rotation, margins. **Add as input** creates a teleprompter input drawn with this profile (connect it to a monitor, display or HDMI output).
3. Controls: **Start / pause (Space)**, **Previous block (Page Up)** / **Next block (Page Down)**, **One line back (↑)**, **Black (B)**. The speed slider changes immediately even while reading.
4. Browser: turn on **Allow viewing / control from a browser** to get a **View link (read-only)** and a **Control link (PIN required)**. Only one browser controls at a time; use **Take control back** to take over. Remote control must be on.

> [!TIP]
> **Use it when** the script goes up on a monitor in front of the host or on a mirror prompter and the writer adjusts speed from a phone (control link).

### Remote Studio (linking two Macs)

<img src="../../screenshots/2.8.1/06-remote-studio-en.png" width="640" alt="Remote Studio">

**Window › Remote Studio**. Exchange video and audio with HongMix at another location over SRT.

1. Click **Add remote studio** and choose the **Connection**: **Direct · call the other studio**, **Direct · this studio listens** (needs UDP port forwarding), or **Via bridge**.
2. Match the address, port, **Latency (ms)** and **SRT passphrase (optional)** with the other side. The window shows the values the other studio should enter.
3. Press **Connect** and the other studio's picture is added as an input, and this side sends its program with **Master without the other studio (mix-minus)**.

Latency must be at least 4 times the RTT to avoid dropouts (orange = too low).

> [!TIP]
> **Use it when** you link a Seoul studio and a Busan venue so the hosts on both sides talk while seeing each other. Neither hears their own voice coming back.

### Rundown / Cue Sheet

<img src="../../screenshots/2.9.0/rundown-window-en.png" width="640" alt="Rundown">

**⋯ Tools › Rundown / Cue Sheet** (or Window › Rundown). Build the running order line by line and step through it with a single **NEXT**.

1. Create a **New Item** and write a title, **Length (s, 0 = not set)**, and **Notes (cues, script …)**.
2. Add functions under **Actions (run top to bottom)** (for example Fade Camera 1 → lower third In → SetText). **Add from Current Screen** turns the current Program and overlay state into functions.
3. During the show, press **NEXT** (API `RundownNext`). Elapsed, remaining and late/early show at the top. You can also choose **Advance automatically when time is up**.

### Scheduler

**⋯ Tools › Scheduler…**: automatically runs any function, such as stream start, recording or a cut, at a set time and day. Use it to start and stop unattended shows.

### Snapshot

**⋯ Tools › Save Snapshot**: saves the current Program as a PNG.


## NDI output names and output sources (3.0.0)

Every NDI output gets its own name, and the External Outputs list can show what each output sends.

**Step by step**
1. **EXTERNAL**'s gear › External Output Settings › add an NDI output: it takes the first free name ("HongMix Program 2", "… 3").
2. To see each output's source in the list, turn on **Settings › Appearance › Show each output's source in the External Outputs list**. Each row then shows "→ Program", "→ Output 2: Preview" or "→ 3. Camera" after its name.

**Options and defaults**: source display **off** (list as before). Unique NDI names are always on.

**Common mistakes**
- *"NDI name '…' is already used by output '…'. Choose another name."* Two outputs can't send under the same NDI name: rename one and start it again.
- *An old project had two outputs with the same name.* It still opens; the later ones are renamed "Name (2)", "Name (3)". Update the receivers (other switchers, OBS, monitors) to the new names.

---

[← 8. Titles and MultiView](08-titles-multiview.md) · [Contents](README.md) · [10. Replay and live captions →](10-replay-captions.md)

## AUX video matrix (2.9.4)
**Tools › AUX Video Matrix (⌥⌘A)**: each Output 2–4 row has PGM / CLEAN / PVW / MV / input keys; a press switches that output's source at once. The source going out is orange and an output on air shows ON AIR. A locked row needs a second press within 2 s. **Always on top** keeps the window above the others.
