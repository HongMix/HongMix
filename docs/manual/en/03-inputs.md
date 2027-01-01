<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 3. Adding inputs

<img src="../../screenshots/2.9.0/addinput-en.png" width="640" alt="Add Input window">

An **input** is anything HongMix can show or hear: a camera, a file, a network feed, a web page, a generated picture. This chapter has one section per input type, in the order of the Add Input list. Each section says what the type is, how to add it, its main settings, and its tips and limits.

| Group | Types |
|---|---|
| Video | [Camera](#camera-and-capture-cards) (also [DeckLink](#decklink-sdi--hdmi-capture)), [Desktop Capture](#desktop-capture-screen-and-window-capture) |
| Audio | [Audio Input](#audio-input-audio-only) |
| Media files | [Video](#video), [List](#list), [Image](#image), [Photos](#photos), [PDF Slides](#pdf-slides-pdf-powerpoint-keynote) |
| Network | [NDI](#ndi), [OMT](#omt), [Stream / SRT](#stream--srt-srt-rtmp-rtsp-hls), [Web Browser](#web-browser), [Remote Guest](#remote-guest-vdoninja-remote-guests) (optional) |
| Content | [Title](#title), [Colour](#colour), [Test Signal](#test-signal), [Virtual Set](#virtual-set), [MultiLayout](#multilayouts) |
| Production | [Instant Replay](#instant-replay), [Video Cue](#video-cue), [Clock](#clock), [Teleprompter](#teleprompter) |

## Adding and changing inputs

- **Add Input** (⌘I) opens the window above. Pick a type on the left, fill in the right side, check the **Name** at the bottom, and click **OK**.
- **Drag from Finder** is the fastest way for files. Videos, images, photo folders, and PDF, PowerPoint or Keynote files each become a new input.
  - Hold **Option** while dropping several videos to make a single **List** input that plays them in order.
  - Hold **Command** while dropping onto an existing tile to replace that input's file (after a confirmation).
- **Change the source later**: double-click the tile. The type list is locked while editing. Changing the source keeps position, color correction and audio settings.

## Camera and capture cards

**What it is**: a camera or capture device that macOS sees: built-in cameras, iPhones (Continuity Camera), and HDMI/SDI-to-USB/Thunderbolt capture devices (UltraStudio, Magewell, Elgato and others).

1. Choose **Add Input** › **Camera**.
2. Pick a device. If one is missing, click **Refresh camera and capture-device list**.
3. Choose a **Format (resolution · frame rate)**. **Auto** matches the program rate (for example 29.97 → the camera at 30) and locks it so the camera doesn't slow down in low light.
4. Pick an **Audio Device**, or click **Automatically match camera and audio**.
5. Click **OK**. If asked for camera and microphone access, click **Allow**.

- Built-in Mac cameras usually top out at 30 fps.
- Blackmagic DeckLink cards appear in the same list with **(DeckLink)** after the name. See [DeckLink](#decklink-sdi--hdmi-capture).

> [!WARNING]
> **USB 2.0 connection**
> If a capture device connects at USB 2.0 (480 Mb/s), the Pre-show Check warns that it is connected to USB 2.0 and 1080p video will not be smooth. Remove the hub and plug it directly into a USB 3 / Thunderbolt port on the Mac.

## DeckLink (SDI / HDMI capture)

**What it is**: an input port on a Blackmagic DeckLink or UltraStudio card driven through the Desktop Video driver.

1. Choose **Add Input** › **Camera**.
2. Pick the entry that ends in **(DeckLink)**, and click **OK**.

- The input format is detected automatically, and 2 channels of embedded audio come with it. There is no format or audio device to choose.
- If the card is missing, check that Blackmagic Desktop Video is installed, then click **Refresh camera and capture-device list**.

## Desktop Capture (screen and window capture)

**What it is**: a whole display or a single app window of this Mac.

1. Choose **Add Input** › **Desktop Capture**.
2. Pick a display under **Display**, or an app window under **Window**.
3. Options: **Capture audio** (for a window, only that app's sound; for a display, all Mac sound except HongMix), **Show cursor**, frame rate (5–60 fps).
4. The first time, allow **Screen & System Audio Recording** and relaunch HongMix.

- **Chromium browsers (Chrome, Edge …)**: a browser window on another desktop stops drawing. When you pick such a window, **Keep (browser) drawing when hidden** appears with a **Relaunch (browser)** button. It reopens the browser in keep-drawing mode; tabs restore, and the browser asks first if a page has unsaved input.
- **When the chosen window or display is not there (3.0.2)**: HongMix never sends another screen instead. It shows **Can't find the screen/window to capture** and looks again every few seconds. Restarting the app or the Mac makes a new window, so you may have to choose it again.

> [!TIP]
> To show a web page, a [Web Browser](#web-browser) input is lighter and needs no permission. Use Desktop Capture for apps (Keynote presenter view, a remote-desktop window, a spreadsheet).

## Audio Input (audio only)

**What it is**: a sound-only input from a microphone, USB audio interface, or Dante/AVB virtual sound card.

1. In **Add Input** › **Audio Input**, choose a device.
2. **Channel**: a stereo pair (**1/2**, **3/4** … **13/14**) or a single channel as mono.
3. For interfaces with many channels:
   - **Every channel as its own input**: **n × Stereo** or **n × Mono** adds them all at once. Strips are named like "Interface 3/4".
   - **Or pick channels**: tick the channels you want. Neighbours like 1/2, 3/4 become one stereo input; turn on **All as mono** to keep each one separate. Then click **Add selected channels (n)**.
4. Turn on **Don't show in the input list** to remove the tile and keep the input only in the mixer.

- 44.1 and 96 kHz devices are converted to 48 kHz.
- API: `SetAudioChannels` (Input=…, Value=13/14, 5 or 1/2).

> [!TIP]
> **Use it when — Don't show in the input list**
> With eight wireless mics, audio would fill up your tile area. Turn this option on for audio inputs, handle them only in the mixer, and keep the tile area for video sources. You can change it later in input settings › Audio.

## Video

**What it is**: one video (or audio) file.

1. Drag the file onto the input area, or choose **Add Input** › **Video** › **Browse…**.
2. Set the options and click **OK**.

| Option | What it does |
|---|---|
| **Loop** | Starts again at the end. New videos start with Loop off (**Settings › General › Playback › Loop new video inputs**) |
| **Auto Play** | Plays when the input goes to Output |
| **Auto Pause** | Pauses when it leaves Output |
| **Auto Restart** | Goes back to the start when it leaves Output |
| **Use hardware decoder (VideoToolbox)** | Decodes on the Mac's media engine |

- Formats: MP4, MOV (including ProRes 4444 with alpha), MXF, TS, MKV, AVI, MP3, WAV and more (anything FFmpeg reads). A file extension alone does not guarantee that the codec inside is supported.
- One Video input holds one file. For several files in a row, use [List](#list).

> [!TIP]
> **Use it when — optimized media (ProRes)**
> Files that cannot be decoded in hardware (some MKV and high-resolution codecs) use a lot of CPU and push Render up. For those inputs, the ⚙ menu shows **Create Optimized Media (ProRes) — recommended: CPU decoding**. It makes a ProRes 422 copy and swaps the input over to it. The original stays untouched.

## List

**What it is**: several files played top to bottom in one input.

1. Choose **Add Input** › **List** › **Choose video files…** (or drop several videos with **Option**).
2. Reorder with the arrows, remove with ⊖. Options: **Loop list**, auto play, auto pause, hardware decoder.

- Later, in the input settings **List** tab, you can add, delete, reorder, shuffle and loop, and see which item is playing.

## Image

**What it is**: a still picture: PNG (with transparency), JPG, TIFF, GIF and others.

- Drag it in, or **Add Input** › **Image** › **Browse…**.
- A transparent PNG makes a good logo or lower-third on an [overlay](05-overlays.md).

## Photos

**What it is**: a slideshow of every picture in a folder.

1. Choose **Add Input** › **Photos** and pick a **Folder**.
2. Set **Time per photo** (1–120 s), **Transition** (Cut, Fade, FadeToBlack, Wipe, Slide) and its **Transition time** (0–5000 ms), **Fit** (**Fill (crop)** or **Fit (black bars)**), and **Shuffle**.

- Shows JPG, PNG, HEIC, TIFF and WebP in name order, and follows photos added to or removed from the folder during the show.
- Play/pause and loop use the input's play button. Step with the `NextPicture` / `PreviousPicture` API or MIDI.

## PDF Slides (PDF, PowerPoint, Keynote)

**What it is**: a slide deck shown one page at a time.

1. Drag the file in, or choose **Add Input** › **PDF Slides** › **Browse…**. PDF, PPT, PPTX, Keynote and ODP work as they are.
2. Check the thumbnails, then set **Transition**, **Transition time** and **Fit** as for Photos.

- PowerPoint and Keynote files are converted to PDF with macOS (Quick Look), so you **don't need Office or Keynote**. Animations and slide transitions are not kept.
- Saving the original again updates the slides and keeps the current page.
- Change slides with the **‹ Previous · Next ›** buttons under Preview and Program, the **‹ n / N ›** on the tile, the web remote, the **NextPicture** / **PreviousPicture** shortcuts, MIDI or the API.
- For Google Slides, download the deck as PDF or PPTX.

## NDI

**What it is**: a video source sent over the network with NDI (another computer, a PTZ camera, a converter).

1. Choose **Add Input** › **NDI**. HongMix automatically finds NDI sources on the same network.
2. If a source is not listed, click **Refresh** or type the name yourself (for example `MACHINE (Source)`).
3. Turn on **Low Bandwidth** if needed.
4. For devices on a different subnet, enter the device IP in **Settings › Network › Extra NDI discovery IPs**.

- If "NDI runtime not found" appears, install NDI Tools or the NDI SDK for Apple.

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

## OMT

**What it is**: Open Media Transport, an open network video protocol (an alternative to NDI).

<p align="center"><img src="../../screenshots/3.0.0/d-omt-hint-en.png" width="480" alt="OMT hint"></p>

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
> The install steps have been verified on an Apple Silicon Mac, but have not yet been tested with a real OMT sender. If you need a verified setup, use an NDI or SRT input.

## Stream / SRT (SRT, RTMP, RTSP, HLS)

<img src="../images/en-03-srt-input.png" width="640" alt="SRT input settings — recent and saved SRT list">

**What it is**: a compressed video stream received over the network: a field encoder, LiveU, another studio's OBS, an IP camera.

1. Choose **Add Input** › **Stream / SRT**.
2. Pick a **Stream Type**:

| Type | Use it for |
|---|---|
| **SRT (Listener)** | HongMix waits on a port; the sender connects to it (most field encoders) |
| **SRT (Caller)** | HongMix connects to a sender that is listening (enter the host name and port) |
| **SRT (Rendezvous)** | Both sides connect to each other on the same port |
| **RTMP (Server)** | Receive an RTMP push (see [RTMP in](#rtmp-in-receive-a-push)) |
| **RTMP / HLS / HTTP (URL)** | Pull a URL: `rtmp://`, `https://…m3u8`, `udp://`, `rtp://` |
| **RTSP over UDP / TCP** | IP cameras (`rtsp://…`) |
| **Transport Stream over UDP / TCP (Server) / TCP Pull** | MPEG-TS from encoders and broadcast gear |

3. For SRT, enter the port, **Latency**, plus a passphrase and Stream ID if needed. With **SRT (Listener)** HongMix waits on that port on every network adapter, and the sender connects as Caller to `srt://<Mac IP>:<port>`.
4. Options: **Use Hardware Decoder**, **Low Latency Mode**. Click **OK**.

- **Recent and saved SRT**: the top of the settings shows recent SRT connections (up to 10). Click one to fill in the fields, and use **Save to List…** (or right-click an entry) to save it with a name.
- Set **Latency** equal to the other side, and at least 4 times the round-trip time (RTT). While connected you can see RTT, loss, drops and the recommended latency; **Use Recommended** applies it immediately.
- To change it later, double-click the tile.

### RTMP in (receive a push)

1. Choose **Stream Type** › **RTMP (Server)**.
2. Set the **Port** and the **App / Stream Key path** (default `live/stream`).
3. The line below shows the **Sender URL** (`rtmp://<Mac IP>:<port>/<path>`). Enter it as the server in OBS, a phone app or a hardware encoder.

> [!TIP]
> **Use it when**
> Receiving SRT from LiveU, a field encoder, or OBS at another studio. If the sending line is unstable, leave plenty of Latency (for example 1000–2000 ms) and be sure to set a **Backup input** in the input settings ([Signal loss and backup](#signal-loss-and-backup)).

## Web Browser

**What it is**: a live web page: graphics from a web service, a chat widget you host, a scoreboard page, a dashboard.

1. Choose **Add Input** › **Web Browser** and enter the **URL**.
2. Set **Width** and **Height** (320×180 to 3840×2160) and the frame rate (5–60 fps).
3. For pages with no background color, turn on **Transparent background** to get alpha (use it as an overlay).
4. Choose the **Engine**.

| Engine | Notes |
|---|---|
| **Chromium (built-in, recommended)** | 60 fps with no permissions, and the page's sound goes to the audio mixer. H.264/AAC video on some sites does not play |
| **Safari / WebKit** | Plays H.264/AAC video. Needs the Screen Recording permission. Used automatically if a build has no built-in Chromium |

A browser input added while HongMix is running also opens in Chromium at once. If Chromium wasn't prepared at launch, it opens in the helper program **HongMix Web Host** (3.0.3).

- If the page is smaller than the output, it is shown centered at that size. Move it in input settings › Position.
- You can operate the page directly in the Preview or Output monitor with the mouse and keyboard (click, scroll, type). Press **Esc** or click elsewhere to return to the switcher shortcuts.
- **Back**, **Forward** and **Refresh** (3.0.2) are in the title bar of Preview and Program while a web page is on that monitor. They are only in HongMix's window, never in the picture you send. On Program the picture on air changes at once.
- If the Chromium page process stops (a heavy or broken page), the input shows **The web page process stopped — reloading (1/3)** and reloads by itself after 1, 2 and 4 seconds. After more than 3 stops in a minute it gives up and asks you to restart the input, so a broken page can't keep loading the Mac.

## Remote Guest (VDO.Ninja remote guests)

**What it is**: one guest who joins from a browser link or QR code through the external VDO.Ninja service, with no app or account.

This appears only when **Settings › General › Extra features › Remote Guests (VDO.Ninja)** is on (off by default). It needs internet.

1. Open the window with **⋯ Tools › Remote Guests** on the bottom bar.
2. Send the **Guest link** to your guest. The guest enters a name and waits in the waiting room.
3. In the window, **Admit** the guest and drop them onto an input made with **＋ Remote Guest input** (Guest 1, 2 …). In **Add Input › Remote Guest**, the **Guest slot** (1–16) chooses which seat the input shows.
4. Guests get a **Mix-minus (without guests)** return feed. You can send messages such as "On air in 1 minute".

- **Use groups to separate the stage and the green room** (off by default): uses VDO.Ninja groups to split the stage and the green room, so waiting guests can only talk to the host.
- If a guest drops briefly, the input is kept for 30 seconds. If they come back with the same name, the seat is not given up until you confirm **Back again — same person?**.
- **LIVE** can only be turned on for guests who have been placed on an input. When it is on, that guest's sound keeps going out even if the picture is elsewhere.
- **Return feed: hardware H.264 (experimental)** (3.0.2, off by default): sends the picture to the guest as hardware H.264 and uses less CPU. It cannot be changed during a call, and if it keeps stopping, that call goes back to the standard feed by itself.

## Title

**What it is**: a graphic with editable text: lower thirds, name straps, full-screen text, countdowns, a scoreboard.

1. Choose **Add Input** › **Title** and pick a template from the gallery.
2. After adding, use the input's ⚙ menu › **H Title Editor…** to change text, colors, position (drag), animation and presets.

- Text can come from the API (`SetText` …) or from a spreadsheet or feed with [Data Sources](08-titles-multiview.md#data-sources). See [Chapter 8](08-titles-multiview.md).

## Colour

**What it is**: a solid picture made in the app.

- **Type**: SMPTE color bars, black, white, **Transparent**, or Custom (with opacity).
- A **Transparent** Colour is a blank canvas: the base for split screens with Layers (⚙ › Layers: 4-split, 9-split …) or an empty overlay.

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

## Virtual Set

**What it is**: a presenter keyed in front of a background, with an optional foreground (a desk) on top: a simple virtual studio in one input.

1. First make the presenter camera keyable: in that input's settings, turn on **Color Key** (green or blue screen).
2. Choose **Add Input** › **Virtual Set**.
3. **Background image** (Browse…), **or background input** (any other input, such as a looping video).
4. **Presenter (keyed)**: the camera input.
5. **Presenter position**: Center, Left third, Right third or Full; fine-tune with **Size**.
6. **Foreground image**: optional transparent PNG (a desk) drawn over the presenter.

- If the presenter's Color Key is off, an orange warning reminds you that the background will not be removed.

## MultiLayouts

<img src="../../screenshots/2.9.0/multilayouts-en.png" width="640" alt="MultiLayouts window">

A **MultiLayout** is an input where you arrange up to 8 source boxes, save them as scenes, and switch with fly-in, grow or fade (similar to SuperSource on ATEM).

1. Add **Add Input › MultiLayout**. It starts with four scenes (side by side, full, PIP, 4-up).
2. Open the window with **⋯ Tools › MultiLayouts** on the bottom bar. Drag inputs from the input list onto a box to choose its source.
3. Drag boxes to move them and the corners to resize. Boxes snap to each other and to the edges.
4. The inspector on the right is split into a **Box** tab (border, rounded corners, zoom, move, crop, visible in this scene) and a **Whole layout** tab (background, foreground, scene change). **Apply this box's look to all boxes** copies only the look.
5. For each scene, choose **Fly in**, **Grow**, **Fade** or **Cut** and the duration.
6. Clicking a scene only gets it ready. Send it to air with **▶** or **TAKE** (Enter). **1–9** picks a scene, **← / →** go to the previous/next one.

- With **Animate when going on air** on (off by default), a camera box that was in Program animates from full screen into the layout. When it is off, CUT is instant.
- **Background**: a color, an image, an input, or **None (transparent)** (when used as an overlay or layer). **Foreground (transparent PNG)** sits on top.
- Scene buttons also appear on the MultiLayout tile and under Preview / Program.

> [!TIP]
> **Use it when** Talk shows with 2 or 3 people, remote-guest grids, presenter plus slides — shows where the scene changes often. Scene-change animation is easier than with layers (Chapter 6).

## Instant Replay

**What it is**: the playback channel of the replay system. **Replay A** and **Replay B** are two separate channels.

1. Choose **Add Input** › **Instant Replay** and pick **Replay A** or **Replay B**.
2. Cameras, quality and storage are set in the **Replay** window (⟲ on the bottom bar).

- Add both A and B to play two angles at once.
- **Clip TAKE** in the Replay window needs a Replay A input. See [Chapter 10](10-replay-captions.md#instant-replay).

## Video Cue

<img src="../../screenshots/2.9.0/videocue-en.png" width="640" alt="Video Cue window">

**Video Cue** is an input that turns videos and images into a list of cues you play with **GO / STOP / PANIC**. It is made for award shows and corporate events where VCRs roll in a set order.

In **Add Input › Video Cue**, the **Player** picker chooses an existing player or makes a new one (up to 8; each has its own cue lists). Its sound is a channel in the audio mixer, so you can send it to a bus and a separate output.

**Build it**
1. Create your first Video Cue input with **Add Input › Video Cue**. Open the window with **⋯ Tools › Video Cue** on the bottom bar.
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

## Clock

**What it is**: a clock or timer drawn by the app.

- **Type**: time of day, countdown, count-up, stopwatch.
- **Countdown**: by duration, **or until this time of day** (HH:mm). After zero it counts the overrun with a **+**.
- **Style**: big digits or the **Studio clock (60 second dots)**; 24-hour or AM/PM; seconds and tenths; color (and the 5-second dot color); font (including **LED (7 segments)**); size; black or transparent background; the date.
- API: `ClockStart`, `ClockStop`, `ClockReset`.
- A Clock is **not sent to air** by default. It shows only in MultiView and on monitor outputs. You can make any other input behave the same way with **Input settings › General › Not sent to air**.

> [!TIP]
> **Use it when** you want a big time-of-day and a countdown to the next segment in the MultiView for the director, without any risk of it reaching air.

## Teleprompter

**What it is**: the teleprompter script as an input, for a monitor, a prompter glass, or MultiView.

- Make it with **Add as input** in the **Teleprompter** window, or **Add Input › Teleprompter**, and choose a **Display profile**.
- Script, playback and profiles are in the Teleprompter window. Each profile shows the same script its own way (for example a mirrored glass and a straight control view). See [Chapter 9](09-outputs.md#teleprompter).

## Virtual inputs

Use this when you want to use the same source again with a different position or crop, without decoding it twice. Right-click a tile › **Create Virtual Input**. Position, crop and layers are separate; playback and sound follow the original.

## Virtual PTZ (3.0.0)

<img src="../../screenshots/3.0.0/09-vptz-editor-en.png" width="640" alt="Virtual PTZ window — shot boxes over the source and each input">

<p align="center"><img src="../../screenshots/3.0.0/vptz-demo-en.gif" width="860" alt="Virtual PTZ demo"><br><sub>Left: one camera with the Virtual PTZ boxes (red = on air, green = next) · right: the main Program cutting (video: Artem Podrez / Pexels)</sub></p>

<p align="center"><img src="../../screenshots/3.0.0/d-vptz-people-en.png" width="520" alt="People A, B and the red box"> <img src="../../screenshots/3.0.0/d-vptz-follow-en.png" width="300" alt="Auto-follow"> <img src="../../screenshots/3.0.0/d-vptz-create-en.png" width="300" alt="Create Virtual PTZ"></p>

One camera, several shots. A Virtual PTZ input shows a moving part of another input's picture, so one wide camera (4K is best) can give you a **Host**, a **Guest** and a **Two-shot** at once. Each one is a normal input: Preview, Program, CUT/AUTO, MultiView, tally and recording all work.

**Step by step**
1. Open **Tools › Virtual PTZ** (menu bar) and click **+ Create input source**. You can also right-click a camera tile › **Create virtual input (Virtual PTZ)…**, or use **Add Input › Virtual PTZ**.
2. Pick the **Source input**, type the **Names (one input each)**: for example Host, Guest, Two-shot. Choose a **Start position**: center, whole picture, or **Find people (AR)** (the people found go to the names from the left; a name left over becomes a two-shot of everyone).
3. Click **Create**. The new inputs appear as tiles with a ⤢ mark.
4. In the **Edit** tab you see the whole source picture. The **red box** is what this input sends out. Drag it to move, drag a corner to resize, drag an empty area to draw a new box. The **Output** picture on the right shows the result; **To Preview** puts it on Preview.
5. Manual moves: the joystick, **Zoom in / Zoom out**, **Full Screen**, arrow keys, **+ / −** or the scroll wheel.
6. Presets 1–8: click an empty slot to save the current framing; click a saved slot to go there; right-click to overwrite or delete.
7. Auto-follow: click a person (letters **A–D** on the picture) or pick **Person** and turn on **Follow the chosen person (zoom stays)**. The box keeps **your** size and only moves with the person.
8. The **Overview** tab shows every box on one source picture, colored by tally (red = Program, green = Preview), with each output's mode underneath.

**Options and defaults**
- **Headroom** (space above the head), **Position** (Left / Center / Right), **Speed** (smooth ↔ fast), **Deadzone** (ignore small moves).
- **Go wide when the person is lost**: off. Off = hold the last framing.
- **Camera mode**: **Separate camera (cut)** (default) switches like any input. **One camera that moves**: going from another Virtual PTZ of the same source glides the box over instead of cutting.
- **MultiCorder ISO recording (the cropped picture)**: off when created.
- Moving a box that is on air shows a red line ("on air — moving the box moves the Program picture at once").

**How it works**
- The source is decoded **once**. Each Virtual PTZ only crops and scales that picture on the GPU, so four of them cost about as much as one 2× zoom (measured: 4K source 2.2 ms → 3.7 ms render with four boxes, no drops).
- People are found with Apple's Vision (upper body) about 3–5 times a second, away from the render thread. Each person keeps a letter A–D while visible; a lost letter is kept for 10 seconds.
- Follow never zooms: it only moves your box, eased so the shot doesn't shake.
- API (Companion buttons): `VirtualPTZCreate`, `VirtualPTZSelect`, `VirtualPTZPan`, `VirtualPTZTilt`, `VirtualPTZZoom`, `VirtualPTZSetBox`, `VirtualPTZSavePreset`, `VirtualPTZRecallPreset`, `VirtualPTZFollowOn` / `Off` / `OnOff`, `VirtualPTZFollowFace`, `VirtualPTZSpeed`, `VirtualPTZMode`. Without `Input=` they act on the Virtual PTZ selected in the window.

**Common mistakes**
- *The picture is soft.* A 1080p source zoomed more than 1.5× loses detail (the editor warns). Use a 4K source or a wider box.
- *Follow jumps to someone else after a cut.* Pick the person again (click the letter). In a wide shot with four people, one can be missed now and then.
- *Mirror or crop does nothing.* They are off for a Virtual PTZ; the red box is the crop.
- *A Virtual PTZ shows "No signal".* Its source input was removed or has no picture. Virtual PTZ inputs need their source: remove them before you remove the camera input.

> [!WARNING]
> **Experimental (auto-follow) — tested on recorded show footage, not yet in a live show. Please tell us how it works with a GitHub issue.**

### Moving a virtual PTZ from PTZ Control (3.0.1)

Virtual PTZ inputs appear under **Virtual PTZ** in the camera list of **Tools › PTZ Control**. Pick one and drive it with the joystick like a real PTZ.
- **Joystick**: drag to move in that direction, let go to stop. **Zoom − / +** keep going while held.
- **All**: back to the whole source picture.
- **Presets 1–8**: click to recall, or to save the current shot into an empty one. Right-click to overwrite or delete.
- The small monitor's border is red when on air and green when in Preview. Move slowly while on air.
- For detailed box editing, use **Open Virtual PTZ window…**.


## Signal loss and backup

For live inputs (SRT, NDI, camera), set what to show when the signal drops and a **Backup input** under input settings › **General** › **Signal Loss / Failover**. If no frame arrives for 1 second or more, it counts as a drop and switches to the backup; after 2 seconds of stability it returns to the original input. The Pre-flight Check warns about live inputs with no backup.

> [!TIP]
> **Use it when** The field SRT drops and you want viewers to see a "Please stand by" image or a looping video instead of black.


## NDI: Reconnect and UYVY receive (3.0.0)

**Reconnect NDI** restarts one NDI input's receiver right away, without waiting for the automatic retry.

**Step by step**
1. Right-click the NDI input's tile › **Reconnect NDI**.
2. If the input is on air, HongMix asks first ("This NDI input is on air. Reconnect it?"). Choose **Reconnect** only if the picture is already frozen or wrong.
3. The last picture holds still for a moment, then the live picture comes back. The input, its tally and its settings stay as they are.
- API: `NDIReconnect` with `Input=` (number or name), so a Companion button can do it.

**Receive NDI as UYVY** (Settings › Engine › Advanced (engine), **off** by default) receives NDI video as 4:2:2 instead of BGRA: half the memory and copying per input. Sources with alpha (key/fill) still arrive as BGRA. Applies when the NDI input restarts (use **Reconnect NDI**).

**Common mistakes**
- *Reconnect did nothing.* The sender is really gone: check the sender's PC and the network. The status line under the tile says "reconnecting NDI" while it tries.
- *Colors look slightly different with UYVY.* Turn the option off and reconnect; tell us with a GitHub issue which sender it was.

> [!WARNING]
> **Experimental (Receive NDI as UYVY) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

## Teleprompter: Never on air for new inputs (3.0.0)

Makes every **new** Teleprompter input start with **Never on air** on, so a presenter's script can't be cut to Program by mistake.

**Step by step**
1. **Settings › General › Safety › New Teleprompter inputs: Never on air**: turn it on.
2. Add a Teleprompter input as usual (**Add Input › Teleprompter**). It starts with Never on air on; send it to a display or output for the presenter.
3. To put one Teleprompter input on air anyway, turn **Never on air** off in that input's settings.

**Options and defaults**: off (as before). Existing inputs and saved projects are not changed.

**Common mistakes**
- *"An old Teleprompter still goes on air."* The option only affects new inputs. Turn Never on air on in the old input's settings.

## New in Video Cue (3.0.8)

- **Video Cue controls under the monitors** (checkbox in the Video Cue window, off by default): while a Video Cue input is in Preview or Output, buttons appear under the monitor: **Restart**, play/pause, clip before/after, item picker, position bar and time left (red in the last 10 seconds). What one GO plays (a group that plays through, or one cue) is handled as one video. **It changes a video that is on air right away.**
- **Start on Program** per group: on, it starts when the input goes on Program; off, it waits for GO.
- Clips sent from [Clip Studio](10-replay-captions.md#clip-studio-308) arrive as items in the **Clip Studio** list.
- A player's tab follows its input's name. Right-click › **Rename** also renames the switcher input.
- API `VideoCueReady`: puts a group next without starting it.

## Telestrator (3.0.8)

A presenter plays clips and draws on them on a tablet or touch screen, and it shows in a HongMix input.

**Set up**
1. Open **Window › Telestrator** in the menu bar (or **File › Turn On Features…**).
2. Click **Add as input**. You can also pick Telestrator in **Add Input**.
3. If remote control is off, click **Enable remote control**.
4. On the tablet, open the QR code or link in the window. **New link** breaks the old one.

**Making clips**
- Drop video files on the window or click **Add Files…**.
- **Last 10 s**: cut from the running recording (REC; MOV or MP4, not TS). On the tablet's **Match** screen, choose the last 10, 20, 30 or 60 seconds and press **Save moment**. The 3 seconds that follow are included, and moments can be saved 3 seconds apart.
- A clip is 3 minutes at most. Clips are kept in `Movies/HongMix/Telestrator`; removing one leaves the original file. The tablet can't remove a clip that is on air.
- **Waiting, the show comes first…**: the encoders are full or pictures were lost, so making the clip waits and goes on by itself.

**On the tablet**: pen, arrow, line, circle, spotlight, pointer, undo, clear, **Stays on**, speed (1×, ½, ¼), one frame back and forward, **Side by side** (two clips).

**Operator**: **Clear Drawing**, **Lock Presenter** (drawing and playback stop, the picture stays). **AI slow motion** makes in-between frames for slow playback in the background (on supported Macs).

A project with a Telestrator input does not open in HongMix 3.0.7 or older.

API: `TelestratorAdd`, `TelestratorMoment`, `TelestratorClear`, `TelestratorLock`.

---

[← 2. The main window](02-main-window.md) · [Contents](README.md) · [4. Switching scenes →](04-switching.md)
