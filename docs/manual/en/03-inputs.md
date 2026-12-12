<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

# 3. Adding inputs

<img src="../../screenshots/2.9.0/addinput-en.png" width="640" alt="Add Input window">

Open the Add Input window with **Add Input** (⌘I). The list on the left is grouped into **Video · Audio · Media files · Network · Content · Production**. Pick a type, fill in the right side, and click **OK**.

| Group | Types |
|---|---|
| Video | **Camera**, **Desktop Capture** |
| Audio | **Audio Input** |
| Media files | **Video**, **List**, **Image**, **Photos**, **PDF Slides** |
| Network | **NDI**, **OMT**, **Stream / SRT**, **Web Browser**, **Remote Guest** (optional) |
| Content | **Title**, **Colour**, **Test Signal**, **Virtual Set**, **MultiLayout** |
| Production | **Instant Replay**, **Video Cue**, **Clock** |

A teleprompter input is created with **Add as input** in the **Teleprompter** window ([Chapter 9](09-outputs.md#teleprompter)).

## Cameras and capture cards

1. Choose **Add Input** › **Camera**.
2. Pick a device. Built-in cameras, iPhones (Continuity Camera), and HDMI/SDI-to-USB/Thunderbolt capture devices (UltraStudio, Magewell, Elgato and others) appear. If one is missing, click Refresh.
3. Choose a **Format (resolution · frame rate)**. **Auto** matches the program frame rate.
4. Pick an **Audio Device**, or leave **Automatically match camera and audio** on.
5. Click **OK**. If asked for camera and microphone access, click **Allow**.

> [!WARNING]
> **USB 2.0 connection**
> If a capture device connects at USB 2.0 (480 Mb/s), the Pre-show Check warns that it is connected to USB 2.0 and 1080p video will not be smooth. Remove the hub and plug it directly into a USB 3 / Thunderbolt port on the Mac.

## Video, image and slide files

Dragging from Finder is the fastest way.

1. Drop videos, images, photo folders, and PDF, PowerPoint or Keynote files onto the input area. Each file becomes a new input.
2. Hold **Option** while dropping several videos to make a single **List** input that plays them in order.
3. Hold **Command** while dropping onto an existing tile to replace that input's file (after a confirmation).

You can also choose them in the Add Input window.

- **Video**: one file. Options: Loop, Auto Play, Auto Pause, Auto Restart, hardware decoder (VideoToolbox). New videos start with **Loop off** (**Settings › General › Playback › Loop new video inputs**).
- **List**: several files, played top to bottom. You can add, delete, reorder, shuffle or loop the list later in the input settings **List** tab.
- **Image**: PNG (with transparency), JPG and more. A transparent PNG makes a good logo overlay.
- **Photos**: a slideshow of a photo folder.
- **PDF Slides**: add PDF, PPT, PPTX, Keynote or ODP as-is. HongMix converts them with macOS Preview, so you **don't need Office or Keynote**. Hidden slides are skipped, and there are no animations or transitions. Advance with the buttons under Preview and Program, the **‹ n / N ›** on the tile, the web remote, or the **NextPicture** / **PreviousPicture** shortcuts.

MP4, MOV (including ProRes 4444 with alpha), MXF, TS, MKV, AVI, MP3, WAV and more are supported. A file extension alone does not guarantee that the codec inside is supported.

> [!TIP]
> **Use it when — optimized media (ProRes)**
> Files that cannot be decoded in hardware (some MKV and high-resolution codecs) use a lot of CPU and push Render up. For those inputs, the ⚙ menu shows **Create Optimized Media (ProRes) — recommended: CPU decoding**. It makes a ProRes 422 copy and swaps the input over to it. The original stays untouched.

## Stream / SRT (SRT, RTMP, RTSP, HLS)

<img src="../images/en-03-srt-input.png" width="640" alt="SRT input settings — recent and saved SRT list">

1. Choose **Add Input** › **Stream / SRT**.
2. Pick a type: **SRT (Caller)**, **SRT (Listener)**, **SRT (Rendezvous)**, **RTMP (Server)** for receiving a push, **RTMP / HLS / HTTP (URL)**, RTSP over UDP/TCP, Transport Stream over UDP/TCP.
3. For SRT, enter the host, port and **Latency**, plus a passphrase and Stream ID if needed. When a field encoder connects to HongMix (Caller), HongMix is the **Listener** on that port.
4. Click **OK**.

- **Recent and saved SRT**: the top of the settings shows recent SRT connections (up to 10). Click one to fill in the fields, and use **Save to List…** (or right-click an entry) to save it with a name.
- Set **Latency** equal to the other side, and at least 4 times the round-trip time (RTT). While connected you can see RTT, loss, drops and the recommended latency; **Use Recommended** applies it immediately.
- To change it later, double-click the tile.

> [!TIP]
> **Use it when**
> Receiving SRT from LiveU, a field encoder, or OBS at another studio. If the sending line is unstable, leave plenty of Latency (for example 1000–2000 ms) and be sure to set a **Backup input** in the input settings ([Signal loss and backup](#signal-loss-and-backup)).

## NDI

1. Choose **Add Input** › **NDI**. HongMix automatically finds NDI sources on the same network.
2. If a source is not listed, click Refresh or type the name yourself (for example `MACHINE (Source)`).
3. Turn on **Low Bandwidth** if needed.
4. For devices on a different subnet, enter the device IP in **Settings › Network › Extra NDI discovery IPs**.

### NDI input status

NDI input tiles carry a small **NDI** badge whose color shows the receive state. Hover over it for the numbers.

| Color | Meaning |
|---|---|
| **Green** | Healthy. Connected and frames arrive on time |
| **Yellow** | Drops in the last 10 s, a frame more than 2 frames late, or no new frame for over 1 s (screen-capture senders only send when the screen changes, so they can show yellow) |
| **Red** | Disconnected, or no frame has arrived yet |
| Gray | NDI receive is off |

- In the **Statistics & Monitoring** window, the **Network** section shows, for each NDI input, the resolution and fps, video and audio frames and drops, the queue, and how many ms ago the last frame arrived.
- **Pre-flight Check** gets an **NDI inputs** line that lists, in yellow, inputs that are disconnected or had recent drops. It only warns; it never blocks a stream.
- The XML API (`/api`) adds `<ndiStats input="…" connected="…" connections="…" fps="…" width="…" height="…" dropped="…" queued="…" ageMs="…" health="…" />` (read-only). `health` is 0 ok · 1 warning · 2 bad.

> [!TIP]
> **Use it when** Just before going on air, glance over every NDI camera tile for green. If one is yellow, check for wired instead of Wi-Fi, or the sender's settings.

## Desktop Capture (screen and window capture)

1. Choose **Add Input** › **Desktop Capture**.
2. Pick a display or a window. Options: capture sound (for a window, only that app's sound; for a display, all Mac sound except HongMix), show cursor, frame rate.
3. The first time, allow **Screen & System Audio Recording** and relaunch HongMix.

## Web Browser

1. Choose **Add Input** › **Web Browser** and enter an address.
2. It uses the built-in Chromium engine. For pages with no background color, turn on **Transparent** to get alpha.
3. You can operate the page directly in the monitor with the mouse and keyboard. Press **Esc** or click elsewhere to return to the switcher shortcuts.

## Title, Colour and Clock

- **Title**: choose a template from the gallery ([Chapter 8](08-titles-multiview.md)).
- **Colour**: SMPTE color bars, black, white, **Transparent**, or Custom (with opacity). A transparent Colour is the base you use when building split screens with layers.
- **Clock**: time of day, countdown (by duration or to a specific time; after zero it counts the overrun with a +), count-up, and stopwatch. Show big digits or the **broadcast clock** (a ring of 60 second dots), 24-hour or AM/PM, color, font and size, black or transparent background, and the date. API: `ClockStart`, `ClockStop`, `ClockReset`.
  - A Clock is **not sent to air** by default. It shows only in MultiView and on monitor outputs. You can make any other input behave the same way with **Input settings › General › Not sent to air**.

## Audio Input (audio only)

1. In **Add Input** › **Audio Input**, choose a device (microphone, USB audio interface, Dante/AVB virtual sound card).
2. **Channel**: a stereo pair (**1/2**, **3/4** … **13/14**) or a single channel as mono.
3. For interfaces with many channels, use **Every channel as its own input** to add them all at once as **n × Stereo** or **n × Mono**. Strips are named like "Interface 3/4". 44.1 and 96 kHz devices are converted to 48 kHz.
4. Turn on **Don't show in the input list** to remove the tile and keep the input only in the mixer.

> [!TIP]
> **Use it when — Don't show in the input list**
> With eight wireless mics, audio would fill up your tile area. Turn this option on for audio inputs, handle them only in the mixer, and keep the tile area for video sources. You can change it later in input settings › Audio.

API: `SetAudioChannels` (Input=…, Value=13/14, 5 or 1/2).

## Test Signal

<img src="../../screenshots/2.8.8/01-test-signal-en.png" width="640" alt="Test Signal">

**Add Input › Test Signal** is a test picture generated inside the app, with no file needed. It automatically follows the program resolution and fps.

<img src="../../screenshots/2.8.8/02-test-signal-settings-en.png" width="640" alt="Test Signal settings">

- **Pattern**: SMPTE color bars 75% / 100%, grayscale, black screen. The bottom 30% is a black strip containing a sweep track (with 0, 25, 50, 75 and 100% marks).
- **Sync**: **Sweep + flash** (default) — a white bar sweeps back and forth (1, 2 or 4 seconds). On the frame where it touches the left end, a beep plays on the **L channel only**, the **L** box lights green and the screen flashes white. The right end does the same with R. **Sweep only** has no flash, and **Flash only** gives a white frame plus a beep once a second (alternating left/right, both, L only, or R only).
- The beep starts on the **first sample** of that frame and lasts one frame. On the receiving side (recording, stream, monitor), **the time difference between the flash and the beep is the A/V sync error of that path**.
- **Audio**: sync beep / continuous tone / off. Turn L and R on separately, 400 Hz–2 kHz, level (default −20 dBFS).
- **Countdown**: mm:ss:ff, one frame less on every frame. When it ends: repeat / stop at 0 / black screen / cut to another input (once, when this input is in Program; use **Restart** to arm it again).
- **On-screen info**: timecode (TC / time of day / elapsed time), frame number, input name, resolution and fps, one line of text — each can be turned on or off and positioned.
- The frame number follows the output frame clock. If the output skips a frame, the number skips too, so you can see it directly.
- **Safety**: the tile shows TEST, and when it goes to Program a red **⚠ TEST SIGNAL** and a warning on the MultiView Program cell appear. It costs no load when unused. Opened in an older version, it shows as SMPTE color bars.
- API: `AddInput&Value=TestSignal` (or `TestSignal|{"countdown":true,"seconds":30}`), `Restart&Input=n`.
- **Mixer channel**: a Test Signal input gets its own audio mixer strip with fader, mute, **FX** and delay (2.9.1).

> [!TIP]
> **Use it when — checking lip sync and left/right at a new venue**
> 1. Put the Test Signal in Program.
> 2. Watch the recording file, the receiving end of the stream (such as the YouTube preview), and the venue monitors and speakers.
> 3. Check that the flash and the beep arrive together, and that the left beep arrives with the lit **L** box.
> 4. If they are off, correct it with the equipment on that path or the input **Delay** (Audio Settings).

## Video Cue

<img src="../../screenshots/2.9.0/videocue-en.png" width="640" alt="Video Cue window">

**Video Cue** is an input that turns videos and images into a list of cues you play with **GO / STOP / PANIC**. It is made for award shows and corporate events where VCRs roll in a set order.

**Build it**
1. Create your first Video Cue input with **Add Input › Video Cue**. Open the window with the **Video Cue** button on the bottom bar.
2. Drag files or folders from Finder onto a cue (they go in before it) or onto a group. Drag cues to reorder them.
3. Click a cue and set it in the inspector on the right: the output it **Shows** on, **Name**, **Start** / **End** (End 0 = end of file), image **Length** (0 = until the next GO), **Fade in** / **Fade out**, **At the end** (hold the last frame, black, loop, or auto-start the next cue), picture (**Fit**, **Fill (crop)**, **Stretch**, zoom, move), **Crop %**, and a per-cue **Gain**. In the inspector preview, **Listen on the headphones output** lets you audition the sound.

**Run it**
- **GO** plays the selected cue. While a cue is playing, its ▶ becomes ⏸ (pause / continue). Set fades with the **↗ ↘** on each row.
- **Cue lists** are the tabs above the list (**+** = new list, right-click = rename / save to file / delete).
- **Groups**: click **Add group** and drag cues in, or right-click a cue › **New group with this cue**. Turn on **Play through** to play a group in order with a single GO.
- **When it goes to Program / leaves Program**: applied to all cues at once (start the next cue · do nothing, pause and continue when it comes back, stop and ready the next cue). You can also set it per cue.
- Media inspection runs in a separate process, and **GO does not wait for inspection**. If you press GO on an unusable cue, you only hear a beep and nothing else happens.

**Multiple outputs (players)**
- One Video Cue input is one output. Add more with the **+** under **Outputs** (for example one for Program and one for a stage screen). For each output you can set the **Frame** (full screen on a display, **Identify monitors**), a **Test card**, or delete it.
- With two or more outputs, choose which output each cue shows on with the **1**, **2** … keys.
- **Per-output frame**: dotted rectangle next to an output › **Choose frame… (transparent PNG)**. HongMix finds the transparent hole and fits the video inside.
- **Background**: the picture shown when no cue is playing (HongMix logo, a color, an image, or a silent looping video).

**Remote link and inbox**

<img src="../../screenshots/2.8.1/07-video-cue-inbox-click-ready-en.png" width="640" alt="Video Cue inbox">

- **Remote link (browser)**: from a phone or tablet on the same network, see the playing cue, time remaining, the list, and use **GO**, **STOP**, **◀ / ▶** and **PANIC** (confirms first).
- **Editor inbox (receive files from a browser)**: check it to get an **Inbox link (editors send files)**. When an editor uploads a file from a phone or laptop browser, it is saved on this Mac and added to the end of the **Inbox – name** list. **It is not sent to air automatically.**
- Both links have their own key (making a **New link** cuts off the old one), and **Settings › Web server › Remote control** must be on.
- You can also send a replay clip to Video Cue ([Chapter 10](10-replay-captions.md#instant-replay)).

> [!TIP]
> **Use it when — the inbox**
> The editing room says "the revised version is ready!" right before the event. Send the inbox link to the editor in advance and the new file appears at the end of the cue list, with nobody running over with a USB stick. Check it in the preview, then drag it where you want it.

> [!WARNING]
> If you open and save a project with several cue lists in an older HongMix, only the visible list is kept. Keep all production Macs on the same version.

## MultiLayouts

<img src="../../screenshots/2.9.0/multilayouts-en.png" width="640" alt="MultiLayouts window">

A **MultiLayout** is an input where you arrange up to 8 source boxes, save them as scenes, and switch with fly-in, grow or fade (similar to SuperSource on ATEM).

1. Add **Add Input › MultiLayout**. It starts with four scenes (side by side, full, PIP, 4-up).
2. Open the window with **MultiLayouts** on the bottom bar. Drag inputs from the input list onto a box to choose its source.
3. Drag boxes to move them and the corners to resize. Boxes snap to each other and to the edges.
4. The inspector on the right is split into a **Box** tab (border, rounded corners, zoom, move, crop, visible in this scene) and a **Whole layout** tab (background, foreground, scene change). **Apply this box's look to all boxes** copies only the look.
5. For each scene, choose **Fly in**, **Grow**, **Fade** or **Cut** and the duration.
6. Clicking a scene only gets it ready. Send it to air with **▶** or **TAKE** (Enter). **1–9** picks a scene, **← / →** go to the previous/next one.

- With **Animate when going on air** on (off by default), a camera box that was in Program animates from full screen into the layout. When it is off, CUT is instant.
- **Background**: a color, an image, an input, or **None (transparent)** (when used as an overlay or layer). **Foreground (transparent PNG)** sits on top.
- Scene buttons also appear on the MultiLayout tile and under Preview / Program.

> [!TIP]
> **Use it when** Talk shows with 2 or 3 people, remote-guest grids, presenter plus slides — shows where the scene changes often. Scene-change animation is easier than with layers (Chapter 6).

## Remote Guest (VDO.Ninja remote guests)

This appears only when **Settings › General › Extra features › Remote Guests (VDO.Ninja)** is on (off by default). It uses the external VDO.Ninja service, so you need internet. Guests join from a browser link or QR code, with no app or account.

1. Open the window with **Remote Guests** on the bottom bar.
2. Send the **Guest link** to your guest. The guest enters a name and waits in the waiting room.
3. In the window, **Admit** the guest and drop them onto an input made with **＋ Remote Guest input** (Guest 1, 2 …).
4. Guests get a **Mix-minus (without guests)** return feed. You can send messages such as "On air in 1 minute".

- **Use groups to separate the stage and the green room** (off by default): uses VDO.Ninja groups to split the stage and the green room, so waiting guests can only talk to the host.
- If a guest drops briefly, the input is kept for 30 seconds. If they come back with the same name, the seat is not given up until you confirm **Back again — same person?**.
- **LIVE** can only be turned on for guests who have been placed on an input. When it is on, that guest's sound keeps going out even if the picture is elsewhere.

## Virtual inputs

Use this when you want to use the same source again with a different position or crop, without decoding it twice. Right-click a tile › **Create Virtual Input**. Position, crop and layers are separate; playback and sound follow the original.

## OMT

HongMix does not include the OMT libraries. Install the official v1.0.0.19 files once from Terminal.

```bash
cd ~/Downloads && curl -fL -o omt.zip https://github.com/openmediatransport/libomtnet/releases/download/v1.0.0.19/OpenMediaTransport.Binaries.Release.v1.0.0.19.zip
echo "c62460174499dabe703e3e57372daf5f1dd95f890355d11e30052b9ed35bdac4  omt.zip" | shasum -a 256 -c -
unzip -q omt.zip 'Libraries/MacOS/*' -d omt
sudo mkdir -p /usr/local/lib && sudo cp omt/Libraries/MacOS/libomt.dylib omt/Libraries/MacOS/libvmx.dylib /usr/local/lib/
```

The checksum line must print `omt.zip: OK`. If it doesn't, stop. At `Password:`, enter your Mac login password (nothing appears on screen; that is normal). Quit HongMix with ⌘Q, reopen it, then **Add Input › OMT › Refresh**. You can also type `omt://<sender IP>:6400` directly. OMT uses TCP 6400–6600 and Bonjour UDP 5353. To remove it:

```bash
sudo rm /usr/local/lib/libomt.dylib /usr/local/lib/libvmx.dylib
```

> [!NOTE]
> The install steps have been verified on an Apple Silicon Mac, but have not yet been tested with a real OMT sender. If you need a verified setup, use the existing vMix module.

## Other types

- **Virtual Set**: a virtual set where you place a foreground image and the presenter.
- **Instant Replay**: the input that carries the replay output ([Chapter 10](10-replay-captions.md)).

## Signal loss and backup

For live inputs (SRT, NDI, camera), set what to show when the signal drops and a **Backup input** under input settings › **General** › **Signal Loss / Failover**. If no frame arrives for 1 second or more, it counts as a drop and switches to the backup; after 2 seconds of stability it returns to the original input. The Pre-flight Check warns about live inputs with no backup.

> [!TIP]
> **Use it when** The field SRT drops and you want viewers to see a "Please stand by" image or a looping video instead of black.

---

[← 2. The main window](02-main-window.md) · [Contents](README.md) · [4. Switching scenes →](04-switching.md)
