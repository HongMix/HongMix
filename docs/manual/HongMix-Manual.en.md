# HongMix 2.9.1 Manual

HongMix is a free live production switcher for Apple Silicon Macs. Its screen layout, shortcuts and remote API match vMix, so if you already know vMix, or use Bitfocus Companion or a Stream Deck, you can move over as-is.

This manual covers 2.9.1. Each chapter follows the same pattern: **where it is → what it does → step by step**. Look for the **Use it when** boxes for real-world situations and **Tip / Warning** notes for the details that matter on show day.

> 한국어 버전: [HongMix-Manual.ko.md](HongMix-Manual.ko.md) · Changelog: [CHANGELOG.md](../../CHANGELOG.md) · Function list: [FUNCTIONS.md](../FUNCTIONS.md)

**Conventions**
- **Bold text** is the name exactly as it appears on screen. `›` means "go into this menu or tab, then the next" (for example **Settings › Web server**).
- Open **Settings** with **⌘,** (HongMix menu › Settings…).
- Input type names and window names (Camera, Video Cue, MultiView …) are the same in every language.
- In example addresses, replace `<Mac IP>` with your own Mac's address. The most reliable way is to copy it from **Settings › Web server**.

## Contents

0. [HongMix at a glance](#0-hongmix-at-a-glance)
1. [Installation and first launch](#1-installation-and-first-launch)
    - [First install checklist (2.9.0)](#first-install-checklist-290)
2. [The main window](#2-the-main-window)
3. [Adding inputs](#3-adding-inputs)
    - [NDI input status](#ndi-input-status)
4. [Switching scenes](#4-switching-scenes)
5. [Overlays 1–8](#5-overlays-18)
6. [Input settings (position, layers, color, Key, triggers, PTZ)](#6-input-settings)
7. [Audio mixer, EQ and X-Touch](#7-audio-mixer)
    - [Per-input audio delay](#per-input-audio-delay)
8. [Titles and MultiView](#8-titles-and-multiview)
9. [Outputs (record, stream, NDI, DeckLink, display, formats)](#9-outputs)
    - [A/V Sync Measure (new window)](#av-sync-measure-new-window)
10. [Replay and live captions](#10-replay-and-live-captions)
11. [On-air safety (checks, auto recovery, Backstage, black box)](#11-on-air-safety)
    - [New version notice](#new-version-notice)
12. [Web remote, tally and the Web server tab](#12-web-remote-and-web-server)
    - [Phone and web page features (2.9.0)](#phone-and-web-page-features-290)
13. [External control (Companion, Stream Deck, API, Scripts, MIDI)](#13-external-control)
14. [HyperDeck and Videohub (multiple units)](#14-hyperdeck-and-videohub)
15. [Settings tab by tab](#15-settings-tabs)
16. [Troubleshooting, FAQ and known limits](#16-troubleshooting-and-known-limits)
- [Appendix A. Field checklist](#appendix-a-field-checklist)
- [Appendix B. vMix feature map](#appendix-b-vmix-feature-map)
- [Appendix C. Requirements and credits](#appendix-c-requirements-and-credits)

---

## 0. HongMix at a glance

![HongMix main window](../screenshots/2.9.0/01-main-en.png)

Here is what one HongMix can do, grouped by workflow. Jump to the chapter on the right.

| Flow | What you can do | Chapter |
|---|---|---|
| **Receive** | Cameras and capture cards, screen capture, video, images, PDF, PowerPoint and Keynote, SRT, RTMP, RTSP and HLS, NDI, OMT, web pages, audio interfaces, VDO.Ninja remote guests, test signal, clock, teleprompter | [3](#3-adding-inputs) |
| **Build** | Preview/Program switching, 4 transitions, Stinger, 8 overlay channels, layers and PIP, MultiLayouts, color correction and LUTs, chroma key and AI background removal, AI upscaling | [4](#4-switching-scenes), [5](#5-overlays-18), [6](#6-input-settings) |
| **Sound** | Buses A–G with their own levels, noise reduction, Gate, EQ and compressor, detailed EQ (live spectrum), auto ducking, X-Touch motorized faders | [7](#7-audio-mixer) |
| **Text and monitoring** | Titles, scoreboards, tickers, Data Sources, multiple MultiViews, scope and audio-meter cells | [8](#8-titles-and-multiview) |
| **Output** | Recording (backup disk, continue recording, multitrack), MultiCorder, multiple streams, dual path, broadcast delay, vertical 9:16 simulcast, NDI and DeckLink (Fill & Key), per-output resolution, p/i and frame rate, full-screen monitor | [9](#9-outputs) |
| **Show tools** | Talent Cue (stage timer), Video Cue (cue playback), Teleprompter, Remote Studio (link two Macs), Rundown, Scheduler | [3](#3-adding-inputs), [9](#9-outputs) |
| **Replay and captions** | 4-camera instant replay and AI slow motion, live captions and translation | [10](#10-replay-and-live-captions) |
| **Protect** | Pre-show and pre-flight checks, signal-loss backup, black-box incident log, auto recovery (Backstage), freeze detection, Mac cleanup, storage cleanup | [11](#11-on-air-safety) |
| **Control** | Web remote, tally, phone links, vMix-compatible API, Companion and Stream Deck, Scripts, MIDI and X-Touch, multiple HyperDecks and Videohubs | [12](#12-web-remote-and-web-server), [13](#13-external-control), [14](#14-hyperdeck-and-videohub) |

> **New here? Read in this order.**
> Chapter 1 install → Chapter 2 window layout → add two or three inputs in Chapter 3 → Chapter 4 switching → Chapter 9 recording and streaming → Chapter 11 on-air safety → Appendix A checklist.

---

## 1. Installation and first launch

FFmpeg, SRT, the NDI 6 runtime and the Chromium web engine are built into the app. The only things you may need to install separately are the DeckLink driver and (if you use it) the OMT libraries.

### Option A: PKG installer (recommended)

1. Download the latest **HongMix-2.9.x.pkg** from [Releases](https://github.com/HongMix/HongMix/releases/latest). You can verify the file with the `SHA256.txt` next to it.
2. Double-click the PKG. If you get an "unidentified developer" warning, right-click the file → **Open** → **Open**. (Or use **Open Anyway** in **System Settings › Privacy & Security**.)
3. Click **Continue** → **Install**. HongMix is installed in the **Applications** folder.

### Option B: DMG

1. Open **HongMix-2.9.x.dmg**.
2. Drag **HongMix** into the **Applications** folder.

> **Tip** To replace an installed HongMix, the PKG is the safer choice. Quit HongMix completely with **⌘Q** first. Your settings and projects are kept.

### First launch

HongMix is not notarized by Apple yet, so macOS checks it once.

1. In the **Applications** folder, right-click **HongMix** → **Open**.
2. Click **Open** in the warning dialog. From then on it opens normally.
3. On the first launch the **Pre-show Check** window appears ([Chapter 11](#pre-show-check)). Look over the Mac and network status, then close it.

### Permissions

macOS asks for permission the first time you use a feature. If you clicked **Don't Allow** by mistake, change it in **System Settings › Privacy & Security**.

| Permission | When it is needed |
|---|---|
| Camera | Camera and capture-card inputs |
| Microphone | Microphone and audio inputs, capture-card audio |
| Screen & System Audio Recording | Only for Desktop Capture (screen or window capture) inputs |
| Local Network | NDI and OMT discovery, remote control, Companion, HyperDeck and Videohub |
| Speech Recognition | Only when you start live captions |

### Extra installs and settings

| Feature | What to do | If you skip it |
|---|---|---|
| Camera, SRT/RTMP, NDI, Web Browser, recording and streaming | Nothing | — |
| **Blackmagic DeckLink / UltraStudio** | Install the Blackmagic **Desktop Video** driver | DeckLink devices don't appear |
| **OMT input** | Install the two OMT libraries ([OMT](#omt)) and allow Local Network | Shows that `libomt` cannot be found |
| **Web remote, Companion, Stream Deck, phone links** | **Settings › Web server › Enable remote control** ([Chapter 12](#enable-remote-control)) | Nothing can connect |
| **HyperDeck and Videohub** | Turn them on and add devices in **Settings › Blackmagic** ([Chapter 14](#14-hyperdeck-and-videohub)) | Menus and windows are hidden |
| **Remote Guests (VDO.Ninja)** | Turn on in **Settings › General › Extra features**. Needs internet | The button and input type are hidden |
| **Auto recovery** | Turn on **Settings › General › Crash safety net › Backstage** ([Chapter 11](#auto-recovery-backstage)) | HongMix does not restart after a crash |
| Screen capture | Allow Screen & System Audio Recording, then relaunch | A permission message appears |
| Google Sheets data source | Share as **Anyone with the link** | HTTP 401/403 |

### First install checklist (2.9.0)

HongMix **starts fine with no hardware at all.** A missing prerequisite never blocks the app; only that input type says it can't be found. Prepare only what you use.

| If you use | What you need | Where it lives |
|---|---|---|
| NDI | **Nothing.** The NDI runtime is bundled in the app. Just allow Local Network | Inside the app |
| Blackmagic DeckLink / UltraStudio | Install the Blackmagic **Desktop Video** driver first | Blackmagic's support site |
| OMT | Install two files, **libomt** and **libvmx**, into `/usr/local/lib` ([OMT](#omt)) | `/usr/local/lib` |
| Camera, microphone, screen capture, speech recognition | Allow the macOS permission ([Permissions](#permissions)) | System Settings › Privacy & Security |

1. Install with the PKG (or DMG) and open it once with **right-click › Open**.
2. Each time a permission prompt appears, **Allow** only the features you use. You can change them later in **System Settings › Privacy & Security**.
3. If you use DeckLink, install Desktop Video, then quit HongMix with ⌘Q and reopen it.
4. Open the **Pre-show Check** ([Chapter 11](#pre-show-check)) and make sure nothing is red.

> **Tip** With no equipment, a laptop alone is enough to practice layouts, recording and A/V sync with **Add Input › Test Signal** and file inputs.

---

## 2. The main window

![HongMix main switcher window](../screenshots/2.9.0/01-main-en.png)

The main window has the same layout as vMix.

| Area | Role |
|---|---|
| **PREVIEW** (left monitor) | What goes out next. Get the next scene ready here. |
| **PROGRAM** (right monitor) | What is on air right now. This is what goes to streams, recordings and external outputs. |
| **Transition column** (between the monitors) | **Quick Play**, **CUT**, 4 transition buttons, **OVERLAY 1–8**, Stinger, **T-Bar**, **FTB** |
| **Input tiles** (bottom) | One tile per input. Click one to send it to Preview. |
| **Audio Mixer** (right) | Master, buses, and a channel strip for every input with audio |
| **Bottom bar** | Add input, output buttons, tool-window buttons (table below) |
| **Top bar** | **FPS**, **Render**, **Max**, **Drop**, **Do Not Disturb**, stream and record indicators, warning bands |

### Top bar

![Top bar](../screenshots/2.9.0/topbar-en.png)

- **Render** is the time it took to draw one frame. It is healthy when it is below the frame time (59.94p ≈ 16.7 ms, 50p = 20 ms). **Max** is the slowest recent value and **Drop** is the number of output frames dropped.
- While streaming or recording, the **ON AIR** and **REC** indicators light up. If you turn on **Settings › General › Safety › ON AIR shows the stream connection**, ON AIR turns into an orange **NOT CONNECTED** when streaming is on but every stream connection has dropped.
- Bands can appear across the top:
  - **Orange band — keyboard control is in another app**: during a show, HongMix is not the front app, so shortcuts don't work. Click the band to return to HongMix. Companion, MIDI and the web API keep working.
  - **Display lag / Mac Cleanup band**: see [Mac cleanup in Chapter 11](#mac-cleanup-and-system-health-banner).
  - **Red band — auto recovery in progress**: see [Auto recovery in Chapter 11](#auto-recovery-backstage).

### Bottom bar

![Bottom bar](../screenshots/2.8.5/02-bottombar-en.png)

| Button | What it does |
|---|---|
| **Add Input** | Opens the Add Input window (⌘I) |
| **REC** | Start/stop recording. Gear = Recording Settings |
| **EXTERNAL** | Start/stop NDI and DeckLink output. Gear = External Output Settings |
| **STREAM** | Start/stop streaming. Gear = Streaming Settings |
| **DISPLAY** | Turn full-screen monitor output on/off. Gear = display settings |
| **Replay** | Instant Replay window |
| **Scopes** | Waveform, vectorscope and histogram window |
| **PTZ** | PTZ camera control window |
| **Talent Cue** | Presenter screen (stage timer and messages) window |
| **Video Cue** | Cue-list playback window |
| **MultiLayouts** | Window for 8-box layouts and scenes |
| **Remote Guests** | VDO.Ninja guest window (only when the option is on) |
| **MultiView** | MultiView editor |
| Slider icon | Show/hide the Audio Mixer |
| **⋯ Tools** | **Start MultiCorder**, **MultiCorder Settings…**, **All Outputs…**, **Overlay Settings…**, **Rundown / Cue Sheet**, **Scheduler…**, **Captions…**, **Pre-flight Check…**, **Status Board / Black Box…**, **Save Snapshot** |
| Bar-graph icon (far right) | **Statistics & Monitoring** window (fps per input, late frames, 2-minute graph) |

> **Note** In the default skin, **Black & White**, the output buttons read **REC / EXTERNAL / STREAM / DISPLAY**; in the older **Default** skin they read **Record / External / Stream / Display**. Choose a skin in **Settings › Appearance › Skin**.

### Menu bar

- **HongMix** menu: **Settings…** (⌘,), **Audio Unit plugins…**, **Pre-show Check…**, **Show Log**, **Quit HongMix**.
- **File**: **New Project** (⌘N), **Open Project…** (⌘O), **Save Project…** (⌘S), **Close Window** (⌘W). Projects autosave every 5 seconds and keep the 3 most recent session backups.
- **View › Modules**: add modules when the modules layout is on ([Appearance in Chapter 15](#appearance)).
- **Window**: all the tool windows (Rundown, Data Sources, Audio Mixer, Replay, Scopes, PTZ Control, MultiView, Talent Cue, Remote Studio, Teleprompter, Scripts, Video Cue, MultiLayouts, plus Videohub, HyperDeck and Remote Guests when enabled), and **Zoom In** (⌘+) / **Zoom Out** (⌘−) / **Actual Size** (⌘0) for the interface.
- **Tools**: appears next to Window only when **Settings › General › Extra features › Tools menu and ToolViewer** is on. It gathers the tool windows in one place, and **ToolViewer** (⇧⌘T) shows up to 4 tools on one screen (handy on a second monitor).

> **Use it when — interface zoom**
> Text is too small on a 4K monitor, or tiles overflow on a laptop screen: adjust with ⌘+ / ⌘−. It only zooms as far as fits on the screen.

### Working with input tiles

| Action | Result |
|---|---|
| Click the picture | Send that input to Preview |
| Double-click | Open input settings (connection settings for stream inputs) |
| Right-click the title / ⚙ | Input menu: Properties…, Category, Create Virtual Input, replay source, Create Optimized Media, and more |
| Drag | Reorder |
| **×** | Close the input after confirming. You can bring it back with **Undo** at the top. If you picked **Don't ask again**, turn the prompt back on in **Settings › General › Safety › Ask before closing an input**. |
| ⏮ / ▶ ❚❚ | Back to start, play/pause (media inputs) |
| **Cut** | Send this input straight to Program |
| **Loop** | Turn looping on/off |
| Monitor icon | Open the input monitor window to see it larger |
| Speaker | Mute/unmute the input's sound |
| **1–8** | Add to or remove from overlays 1–8 |

- Video inputs get a transport bar under the monitor: back to start · play/pause · position bar (click or drag to seek) · time. Right-click the position bar to set **Mark In** / **Mark Out**. Click the time to switch between elapsed and remaining; it turns red during the last 10 seconds.
- In the input header or tile right-click menu, turn on **Tile buttons on hover only** to show just the picture and name until the mouse is over a tile (off by default).
- **Category**: color-code inputs with ⚙ › **Category**, then filter by the color tabs on the left of the tiles and search by name or number with the magnifier.
- Since 2.9.1 only the tile that changed redraws (before, every tile redrew up to 10 times a second whenever any file played). Scrolling and dragging stay smooth with many inputs.

---

## 3. Adding inputs

![Add Input window](../screenshots/2.9.0/addinput-en.png)

Open the Add Input window with **Add Input** (⌘I). The list on the left is grouped into **Video · Audio · Media files · Network · Content · Production**. Pick a type, fill in the right side, and click **OK**.

| Group | Types |
|---|---|
| Video | **Camera**, **Desktop Capture** |
| Audio | **Audio Input** |
| Media files | **Video**, **List**, **Image**, **Photos**, **PDF Slides** |
| Network | **NDI**, **OMT**, **Stream / SRT**, **Web Browser**, **Remote Guest** (optional) |
| Content | **Title**, **Colour**, **Test Signal**, **Virtual Set**, **MultiLayout** |
| Production | **Instant Replay**, **Video Cue**, **Clock** |

A teleprompter input is created with **Add as input** in the **Teleprompter** window ([Chapter 9](#teleprompter)).

### Cameras and capture cards

1. Choose **Add Input** › **Camera**.
2. Pick a device. Built-in cameras, iPhones (Continuity Camera), and HDMI/SDI-to-USB/Thunderbolt capture devices (UltraStudio, Magewell, Elgato and others) appear. If one is missing, click Refresh.
3. Choose a **Format (resolution · frame rate)**. **Auto** matches the program frame rate.
4. Pick an **Audio Device**, or leave **Automatically match camera and audio** on.
5. Click **OK**. If asked for camera and microphone access, click **Allow**.

> **Warning — USB 2.0 connection**
> If a capture device connects at USB 2.0 (480 Mb/s), the Pre-show Check warns that it is connected to USB 2.0 and 1080p video will not be smooth. Remove the hub and plug it directly into a USB 3 / Thunderbolt port on the Mac.

### Video, image and slide files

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

> **Use it when — optimized media (ProRes)**
> Files that cannot be decoded in hardware (some MKV and high-resolution codecs) use a lot of CPU and push Render up. For those inputs, the ⚙ menu shows **Create Optimized Media (ProRes) — recommended: CPU decoding**. It makes a ProRes 422 copy and swaps the input over to it. The original stays untouched.

### Stream / SRT (SRT, RTMP, RTSP, HLS)

![SRT input settings — recent and saved SRT list](images/en-03-srt-input.png)

1. Choose **Add Input** › **Stream / SRT**.
2. Pick a type: **SRT (Caller)**, **SRT (Listener)**, **SRT (Rendezvous)**, **RTMP (Server)** for receiving a push, **RTMP / HLS / HTTP (URL)**, RTSP over UDP/TCP, Transport Stream over UDP/TCP.
3. For SRT, enter the host, port and **Latency**, plus a passphrase and Stream ID if needed. When a field encoder connects to HongMix (Caller), HongMix is the **Listener** on that port.
4. Click **OK**.

- **Recent and saved SRT**: the top of the settings shows recent SRT connections (up to 10). Click one to fill in the fields, and use **Save to List…** (or right-click an entry) to save it with a name.
- Set **Latency** equal to the other side, and at least 4 times the round-trip time (RTT). While connected you can see RTT, loss, drops and the recommended latency; **Use Recommended** applies it immediately.
- To change it later, double-click the tile.

> **Use it when**
> Receiving SRT from LiveU, a field encoder, or OBS at another studio. If the sending line is unstable, leave plenty of Latency (for example 1000–2000 ms) and be sure to set a **Backup input** in the input settings ([Signal loss and backup](#signal-loss-and-backup)).

### NDI

1. Choose **Add Input** › **NDI**. HongMix automatically finds NDI sources on the same network.
2. If a source is not listed, click Refresh or type the name yourself (for example `MACHINE (Source)`).
3. Turn on **Low Bandwidth** if needed.
4. For devices on a different subnet, enter the device IP in **Settings › Network › Extra NDI discovery IPs**.

#### NDI input status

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

> **Use it when** Just before going on air, glance over every NDI camera tile for green. If one is yellow, check for wired instead of Wi-Fi, or the sender's settings.

### Desktop Capture (screen and window capture)

1. Choose **Add Input** › **Desktop Capture**.
2. Pick a display or a window. Options: capture sound (for a window, only that app's sound; for a display, all Mac sound except HongMix), show cursor, frame rate.
3. The first time, allow **Screen & System Audio Recording** and relaunch HongMix.

### Web Browser

1. Choose **Add Input** › **Web Browser** and enter an address.
2. It uses the built-in Chromium engine. For pages with no background color, turn on **Transparent** to get alpha.
3. You can operate the page directly in the monitor with the mouse and keyboard. Press **Esc** or click elsewhere to return to the switcher shortcuts.

### Title, Colour and Clock

- **Title**: choose a template from the gallery ([Chapter 8](#8-titles-and-multiview)).
- **Colour**: SMPTE color bars, black, white, **Transparent**, or Custom (with opacity). A transparent Colour is the base you use when building split screens with layers.
- **Clock**: time of day, countdown (by duration or to a specific time; after zero it counts the overrun with a +), count-up, and stopwatch. Show big digits or the **broadcast clock** (a ring of 60 second dots), 24-hour or AM/PM, color, font and size, black or transparent background, and the date. API: `ClockStart`, `ClockStop`, `ClockReset`.
  - A Clock is **not sent to air** by default. It shows only in MultiView and on monitor outputs. You can make any other input behave the same way with **Input settings › General › Not sent to air**.

### Audio Input (audio only)

1. In **Add Input** › **Audio Input**, choose a device (microphone, USB audio interface, Dante/AVB virtual sound card).
2. **Channel**: a stereo pair (**1/2**, **3/4** … **13/14**) or a single channel as mono.
3. For interfaces with many channels, use **Every channel as its own input** to add them all at once as **n × Stereo** or **n × Mono**. Strips are named like "Interface 3/4". 44.1 and 96 kHz devices are converted to 48 kHz.
4. Turn on **Don't show in the input list** to remove the tile and keep the input only in the mixer.

> **Use it when — Don't show in the input list**
> With eight wireless mics, audio would fill up your tile area. Turn this option on for audio inputs, handle them only in the mixer, and keep the tile area for video sources. You can change it later in input settings › Audio.

API: `SetAudioChannels` (Input=…, Value=13/14, 5 or 1/2).

### Test Signal

![Test Signal](../screenshots/2.8.8/01-test-signal-en.png)

**Add Input › Test Signal** is a test picture generated inside the app, with no file needed. It automatically follows the program resolution and fps.

![Test Signal settings](../screenshots/2.8.8/02-test-signal-settings-en.png)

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

> **Use it when — checking lip sync and left/right at a new venue**
> 1. Put the Test Signal in Program.
> 2. Watch the recording file, the receiving end of the stream (such as the YouTube preview), and the venue monitors and speakers.
> 3. Check that the flash and the beep arrive together, and that the left beep arrives with the lit **L** box.
> 4. If they are off, correct it with the equipment on that path or the input **Delay** (Audio Settings).

### Video Cue

![Video Cue window](../screenshots/2.9.0/videocue-en.png)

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

![Video Cue inbox](../screenshots/2.8.1/07-video-cue-inbox-click-ready-en.png)

- **Remote link (browser)**: from a phone or tablet on the same network, see the playing cue, time remaining, the list, and use **GO**, **STOP**, **◀ / ▶** and **PANIC** (confirms first).
- **Editor inbox (receive files from a browser)**: check it to get an **Inbox link (editors send files)**. When an editor uploads a file from a phone or laptop browser, it is saved on this Mac and added to the end of the **Inbox – name** list. **It is not sent to air automatically.**
- Both links have their own key (making a **New link** cuts off the old one), and **Settings › Web server › Remote control** must be on.
- You can also send a replay clip to Video Cue ([Chapter 10](#instant-replay)).

> **Use it when — the inbox**
> The editing room says "the revised version is ready!" right before the event. Send the inbox link to the editor in advance and the new file appears at the end of the cue list, with nobody running over with a USB stick. Check it in the preview, then drag it where you want it.

> **Warning** If you open and save a project with several cue lists in an older HongMix, only the visible list is kept. Keep all production Macs on the same version.

### MultiLayouts

![MultiLayouts window](../screenshots/2.9.0/multilayouts-en.png)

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

> **Use it when** Talk shows with 2 or 3 people, remote-guest grids, presenter plus slides — shows where the scene changes often. Scene-change animation is easier than with layers (Chapter 6).

### Remote Guest (VDO.Ninja remote guests)

This appears only when **Settings › General › Extra features › Remote Guests (VDO.Ninja)** is on (off by default). It uses the external VDO.Ninja service, so you need internet. Guests join from a browser link or QR code, with no app or account.

1. Open the window with **Remote Guests** on the bottom bar.
2. Send the **Guest link** to your guest. The guest enters a name and waits in the waiting room.
3. In the window, **Admit** the guest and drop them onto an input made with **＋ Remote Guest input** (Guest 1, 2 …).
4. Guests get a **Mix-minus (without guests)** return feed. You can send messages such as "On air in 1 minute".

- **Use groups to separate the stage and the green room** (off by default): uses VDO.Ninja groups to split the stage and the green room, so waiting guests can only talk to the host.
- If a guest drops briefly, the input is kept for 30 seconds. If they come back with the same name, the seat is not given up until you confirm **Back again — same person?**.
- **LIVE** can only be turned on for guests who have been placed on an input. When it is on, that guest's sound keeps going out even if the picture is elsewhere.

### Virtual inputs

Use this when you want to use the same source again with a different position or crop, without decoding it twice. Right-click a tile › **Create Virtual Input**. Position, crop and layers are separate; playback and sound follow the original.

### OMT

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

> **Note** The install steps have been verified on an Apple Silicon Mac, but have not yet been tested with a real OMT sender. If you need a verified setup, use the existing vMix module.

### Other types

- **Virtual Set**: a virtual set where you place a foreground image and the presenter.
- **Instant Replay**: the input that carries the replay output ([Chapter 10](#10-replay-and-live-captions)).

### Signal loss and backup

For live inputs (SRT, NDI, camera), set what to show when the signal drops and a **Backup input** under input settings › **General** › **Signal Loss / Failover**. If no frame arrives for 1 second or more, it counts as a drop and switches to the backup; after 2 seconds of stability it returns to the original input. The Pre-flight Check warns about live inputs with no backup.

> **Use it when** The field SRT drops and you want viewers to see a "Please stand by" image or a looping video instead of black.

---

## 4. Switching scenes

The basic idea: prepare in **PREVIEW** and send to **PROGRAM**.

### Basic sequence

1. Click an input tile. It appears in PREVIEW.
2. **CUT** (or **Space**) switches immediately; a transition button switches with an effect.
3. The input that was in Program moves to Preview, so pressing CUT again takes you back.

### Transition column

| Action | Result |
|---|---|
| Transition tab | Chooses the slot used by **AUTO** and the T-Bar. Right-click to change the effect. **⌥1–4** run a slot directly |
| Effect and time | The effect and 0–5 second duration of the selected slot |
| **CUT** | Preview to Program instantly |
| **AUTO** | Transition with the selected effect and time |
| **Quick Play** | Runs transition 1 (default 0.5 s fade). Shortcut **Return** |
| **T-Bar** | Push for a manual transition |
| **OVERLAY 1–8** | Put overlay channels on/off ([Chapter 5](#5-overlays-18)) |
| Stinger | Choose a media input and a cut point, then run. Plays only once even if Loop is on. API: `SetStinger Input=… Value=cut point in ms` |
| **FTB** | Fade To Black (sound too). Press again to come back. |

Turn on **Settings › Appearance › Show the clock above the transition column** to show the current time above the transition column.

### Shortcuts

| Key | Action |
|---|---|
| Space | Cut |
| Return | Quick Play |
| 1 – 9 | Input 1–9 to Preview |
| ⌘1 – ⌘9 | Input 1–9 straight to Program |
| ⌥1 – ⌥4 | Transitions 1–4 |
| ⇧⌘B | FTB |
| ⌘I | Add input |
| ⌘N / ⌘O / ⌘S | New / Open / Save project |
| ⌘W | Close the front tool window or sheet (does not close the main switcher or display output) |
| ⌘+ / ⌘− / ⌘0 | Interface zoom in / out / actual size |

In **Settings › Shortcuts** you can assign any function to any key (a vMix default set is provided).

> **Warning — New project while outputs are running**
> ⌘N or Open stops all outputs. Don't turn off **Settings › General › Safety › Ask before New / Open while streaming or recording** (on by default).

### Direct live / On take

The small button in the Preview monitor's title bar chooses when changes to the position, crop and color of an input that is on air go out.

- **Direct live** (lightning bolt): changes go to air the moment you make them.
- **On take** (hourglass, yellow): changes show only in Preview and go out at the next transition (CUT/AUTO) or when you press the **Send changes (n)** button.

> **Use it when** you need to fine-tune a PIP position or color on air without letting viewers watch you adjust it — set it to **On take**.

---

## 5. Overlays 1–8

Overlays put an input on top of Program, like lower thirds, logos and PIP. There are 8 channels.

### Putting an input on an overlay

1. Press one of the numbers **1–8** on an input tile.
2. The input goes on top of Program on that channel. When the number lights up, it is on air.
3. Press the same number again to take it down.

The **OVERLAY 1–8** buttons in the transition column put the last input used on that channel up or down again. Right-click an overlay button to choose the input for that channel (a channel that is on air cannot be changed).

### Overlay settings

In **⋯ Tools › Overlay Settings…**, set the effect, duration, PIP position and Stinger for each channel.

> **Tip** You can leave some overlays off each output (for example, a recording without the logo and a stream with it). See [Chapter 9](#output-sources-and-leaving-out-overlays). If you need a picture with no overlays, choose **Clean (no overlays)** as the output source.

---

## 6. Input settings

Double-click an input tile, or use the ⚙ menu › **Properties…**. Tabs: **General**, **Color Adjust**, **Key / Fill & Key**, **Position**, **Layers**, **Audio Settings**, and, depending on the input, **Playback**, **List**, **Triggers** and **PTZ**. The edit preview stays fixed on the right while only the settings on the left scroll.

### Position

![Position editing](images/en-04-position.png)

- Drag inside the box to move it, and drag the yellow corners to resize.
- Drag the orange edge handles to crop. **Option**-drag moves the visible part within the cropped area.
- Type into the number fields, or use **↑↓** (one step) and **⇧+↑↓** (ten steps). **Opacity** and **Rotation** work the same way.
- **Fit** (keeps the aspect ratio, black bars), **Fill** (keeps the aspect ratio, overflow is cropped), **Stretch** (ignores the aspect ratio), horizontal and vertical zoom for LED wide screens, **Center**, and **Reset position**.

### Layers (split screens and PIP)

![Layer editing and presets](images/en-05-layers.png)

To build a 4-up split screen:

1. Add **Add Input › Colour › Transparent** (or a background color).
2. Open that input's **Layers** tab.
3. Pick a layout under **Apply Template**: 2-, 3-, 4- (2×2), 9- (3×3) and 16-up, 1+3, 1+5, PIP and more.
4. Pick an input for each cell, or use **Auto-assign Inputs** to fill 1, 2, 3… in order.
5. Set **Fit** / **Fill**, **Gap** and **Border**.
6. Send this input to Program or to an overlay.

- **Select several** (⇧-click, ⌘A), then align, make horizontal/vertical gaps equal, or use **Same Size**.
- **Snap**: sticks to the edges and centers of the screen and of other layers.
- **Trim Transparent Background**: removes empty transparent margins from titles and PNGs so fill is based on the real graphic.
- **Presets**: **Save Current Placement as Preset…**. Reuse them on other inputs and in other projects. API: `LayerPreset`.
- **⌘Z** undoes the last change.

### Color correction and LUTs

- **Light**: exposure (−3 to +3 stops), contrast, highlights, shadows, blacks.
- **Color**: temperature, tint, saturation, hue.
- **Lift / Gamma / Gain**: R, G and B for dark, mid and bright areas. **Reset All**.
- **LUT**: 3D `.cube` files, strength 0–100%. Convert S-Log3, V-Log and C-Log to Rec.709. Processed on the GPU.

### Key

**Key / Fill & Key**: chroma key, alpha, and **AI background removal**, which keeps only the person with no green screen (transparent, blur or image background; Fast, Balanced, Accurate). For 59.94p, Fast is recommended.

- Chroma key **Mode › Advanced**: matte, edge, spill removal, choke, soft edge.
- In a 1080p59.94 test, up to four HD key inputs or two 4K key inputs fit inside a frame. Four 4K inputs exceeded the frame time.

> **Warning** Always test AI background removal and chroma key with the real camera and lighting before the show.

### AI upscaling

On Apple Silicon with macOS 26 or later, this sharpens low-resolution sources (for example a 720p webcam or old footage) in real time. Until the input is in Program, Preview or a layer that is on the stream, it stays idle and uses no GPU.

### Triggers

Runs functions automatically when an input enters or leaves Program, enters or leaves an overlay, finishes playing, or when a countdown reaches 0. "This input" means itself, you can add a delay in ms, and ▶ tests it immediately.

> **Use it when** the opener video ends and you want an automatic Fade to Camera 1, a sound effect when a lower third goes up, or a Script to run when a countdown hits 0 ([Chapter 13](#scripts)).

### PTZ

![PTZ window](../screenshots/2.9.0/ptz-window-en.png)

**Connect**
1. In the input settings **PTZ** tab of a live input (Camera, NDI, SRT, capture card), choose the **Connection**: VISCA (IP address, port, **VISCA address**) or NDI (controls through this input's NDI connection; only for cameras that support NDI PTZ).
2. Click **Connect**.
3. Move the camera to the position you want, type a name and click **+ Save current position** to make a preset. Right-click a preset = **Save current position again** / Delete. For Sony cameras, turn on **Presets start at 0 (Sony)**.
4. **Move to preset when put in Preview**: when you put the input in Preview, the camera pre-moves to the chosen preset. **A camera that is in Program does not move.**

**PTZ Control window** (**PTZ** on the bottom bar)
- **1–9** select a camera, **W A S D** pan/tilt (Shift = faster), **Q / E** zoom, **Z / X** focus, **F** autofocus, **U I O · J K L · M , .** = presets 1–9, **Home**.
- **Follow Preview**: automatically selects the camera you put in Preview.
- **Speed**, **Smooth start / stop**.
- Keys work only while this window is in front, and the camera stops when you release the key or leave the window.

**Person tracking**
1. Click **Track** and click the person to follow on screen ("Tracking: click someone to follow them").
2. Choose the framing under **Shot sizes**: **Close**, **Waist**, **Full**. With **Zoom along** on, it adjusts zoom as the person gets closer or farther.
3. **Pan lock** / **Tilt lock** make it follow in one direction only (for example a presenter walking left and right across a stage).
4. Tracking stops when you press **Track** again or use the joystick, a preset or Home. If it loses the person it waits with "Person lost, waiting...".

- **Control surface look**: shows a joystick ring, zoom fader and knobs (the PTZ joystick in the modules layout looks the same).

> **Use it when — person tracking**
> You need to follow one speaker without a camera operator. Before the show, set it to **Waist** and turn on **Tilt lock** for less shake. If someone else walks into the shot during the show, turn tracking off and go back to a preset.

> **Warning** Tracking is computed on the Mac with Vision. Always test it with the real camera and lighting before the show.

---

## 7. Audio mixer

The slider icon on the bottom bar shows or hides the mixer. The window button turns the **Audio Mixer** into its own window; closing that window returns it to the main screen.

![Audio Mixer window](../screenshots/2.9.0/audiomixer-window-en.png)

### Which channels appear

- **Master** and the buses you use are always visible. Add buses A–G with **+ Bus**.
- A media input gets a strip once an audio track is detected; a live input gets one once real sound arrives.
- The waveform button collapses and expands the meters, and the arrow collapses and expands all input strips. Per input, use **Audio Settings › Visible in Mixer**.
- A **Test Signal** input also gets a strip (fader, mute, FX, delay).

### Channel controls

| Control | Action |
|---|---|
| Fader | Volume |
| Mute | Sound off/on. Click cycles; right-click picks **AUTO** / **ON** / **MUTE** directly |
| **M**, **A**, **B** … | Send to Master or a bus |
| **Solo** (headphones) | Listen to only this channel on the headphones |
| **→** (Audio Auto) | Sound on only while the picture is in Program |
| **FX ▾** | Noise reduction, Gate, EQ, Compressor, Gain (0–24 dB), **Audio delay** |
| ⚙ | Audio Settings: EQ, compressor, gate, delay, channel mode, auto ducking |

The grid icon opens the **Audio Bus Manager** (input × bus routing). Set the headphone volume and press **Monitor** to listen on the Mac's default output.

### Channel names and numbers

![Mixer channel name](../screenshots/2.8.3/02-mixer-channel-name-en.png)

- Right-click an input strip › **Name and Color…**: set a name used only in the mixer (for example "MC wireless 1") and a color. The input tile name stays the same.
- Right-click › **Show input numbers (all channels)**: puts the input number on every strip.
- Bus strips can also be renamed (for example "IEM drums") and colored by double-click or right-click. The letter (**A**) stays so the API is never confused. API: `SetBusName`, `SetBusColor`.

> **Use it when** your audio lead calls "bring up lav 3, please". Matching the input numbers and mixer names to the show's cue sheet makes it fast.

### Per-input audio delay

Delay an input's sound to match its picture. Use it when camera video arrives later than the sound after passing through NDI or a capture card.

| Input | Range | Why |
|---|---|---|
| Live input (camera, NDI, audio devices such as Dante) | **0 to +6000 ms** | Live sound is "now" the moment it arrives, so it can only be delayed, never advanced |
| File input | **−1000 to +6000 ms** | A file's sound is read ahead, so it can also be moved earlier |

**Where to change it (two places)**
1. Input ⚙ › **Audio** › **Audio delay (ms)**: type a number, use the **−** / **+** buttons (one frame per click), drag the slider below (10 ms steps, applied while dragging), press **Reset**, or press **Measure…** on the right to open [A/V Sync Measure](#av-sync-measure-new-window) directly.
2. **FX › Audio delay … ms** on every input channel in the main window and the **Audio Mixer** window: the same value. Changing one changes the other. A delayed channel shows `+120ms` on its FX button.
   It has the same **−** / **+** buttons, the 10 ms slider (applied while dragging, over the input's whole range, for example 0–6000 ms for a live input), **Reset** and **Measure…**. In the **Audio Mixer** window the per-channel value is a read-only badge; change it in the FX menu.

<img src="../screenshots/2.9.0/audiodelay-en.png" alt="Input ⚙ › Audio › Audio delay" width="620">

<img src="../screenshots/2.9.0/audiomixer-window-en.png" alt="Per-channel audio delay in the Audio Mixer window" width="460">

- You can change it on air; a short fade is applied, so there is **no click.**

> **Use it when — Dante**
> For example, a microphone coming in through a Dante virtual sound card has almost no delay, but the NDI camera that films that speaker arrives about 100 ms late. Set that audio input's delay to +100 ms and lips and sound line up. Get the exact value with [A/V Sync Measure](#av-sync-measure-new-window).

> **Warning** A live input whose sound is **later** than its picture can't be fixed with audio delay. Delay the video at the camera or converter, or delay the sound of the other inputs you mix with it.

### Plugins (noise reduction, Gate, EQ, compressor)

Input strips use **Noise reduction**, **Gate**, **EQ** and **Compressor** from **FX ▾**. Noise reduction (3–24 dB) learns constant hiss, hum and fan noise with no added delay, and is for inputs only. Buses and Master use Gate, EQ and Compressor before the fader.

API: `PluginOn` / `PluginOff` / `PluginOnOff`, `SetPlugin` (for example `Value=denoise,amount,12`, `Value=comp,ratio,4`).

### Detailed EQ (live spectrum)

![Detailed EQ](../screenshots/2.8.2/03-detailed-eq-spectrum-en.png)

1. Click **Detailed EQ…** from the settings button next to EQ in the channel's **FX ▾** (or from EQ in Audio Settings). A separate window opens.
2. Turn on **Enable EQ** (when off, it is bypassed).
3. Drag a point to change frequency and gain. **⌥-drag** or scroll = width (Q), double-click = reset the band.
4. Band shapes: **Low shelf**, **Bell**, **High shelf**, and **Low cut** / **High cut** (HP/LP: cut lows or highs, with a **Slope** choice).
5. The blue area is the live sound (spectrum). Compare with **Pre-EQ** / **Post-EQ**. **Reset to default** returns every band to its starting value.

> **Use it when** a lecture-hall mic has a low-end rumble: set the low cut to 80–120 Hz. If a feedback frequency jumps out in the spectrum, cut it with a narrow bell.

### Per-bus own level

When you use buses, **M | A | B …** appears above the mixer. Choose **A** and each input fader sets the level that input sends **only to bus A**, and the strip title gets **→A**. Master stays as it is, so you can change the IEM or stream mix without touching the broadcast mix. Press **M** or an empty area to return.

- **Follows fader** (default): bus level × channel fader.
- **Own level**: independent of the channel fader (Mute and Audio Auto still apply).

API: `SetBusSend`, `SetBusSendFollow` / `SetBusSendOwn`.

### Auto ducking

Input ⚙ › Audio Settings: on the host mic, "when this input talks, lower other sound"; on music, "lower this input". Defaults: −15 dB, detect −38 dB, release 0.9 s.

### Audio Unit plugins (experimental)

Turn on **Settings › General › On-Air Safety › Audio Unit plugins (experimental)** (off by default) to put installed AU effects (for example AUPeakLimiter) on channels, buses and Master. Plugins run in a separate process; if one is slow or hangs, it is skipped and the original sound keeps going out. VST and VST3 are not supported. A warning appears if latency exceeds 5 ms. The management window is **HongMix menu › Audio Unit plugins…**.

### Sharing the mixer with your audio engineer

**Share link** in the Audio Mixer window: a link that lets a phone or tablet on the same network control only the mixer (faders, meters, **M**, **S**, buses). Inputs in Program get a red border. It has its own key, and making a **New link** cuts off the old one. **Settings › Web server › Remote control** must be on.

### X-Touch / Mackie Control

![X-Touch MIDI settings](../screenshots/2.8.3/01-xtouch-midi-settings-en.png)

Plug in a Behringer X-Touch (or a Mackie Control-compatible device) and its motorized faders follow the HongMix mixer.

1. Turn the X-Touch on in **MC mode** (device menu).
2. In **Settings › MIDI › Mackie Control (Behringer X-Touch)**, turn on **Use the X-Touch as a mixer**.
3. Leave the port on **Automatic (X-Touch / Mackie)** or choose one yourself. For a network connection, connect to the X-Touch in macOS **MIDI Network Setup** and then pick that session.
4. If you see "No X-Touch found", check MC mode and the cable and click **Rescan devices**.

| X-Touch | HongMix |
|---|---|
| Faders 1–8 | Audio Mixer input channels (fader 9 = Master) |
| MUTE / SOLO | Mute / Solo |
| SELECT | That input to Preview |
| REC | Audio follows video (Audio Auto) |
| Knob | Balance (press for center) |
| BANK / CHANNEL | Next group of channels |
| Scribble strip | Channel name and number, tally color (Program red, Preview green) |

> **Note** The X-Touch was tested with a simulator, not real hardware. Please try it on a real unit and let us know.

---

## 8. Titles and MultiView

### Adding a title

1. Choose **Add Input › Title**.
2. Pick a template from the gallery (lower third, full screen, LIVE/social/logo, countdown, clock, scoreboard, ticker and more). Designs you made yourself are marked ★.
3. After **OK**, put it on an overlay with **1–8** on the tile.

### Editing text and design

1. In the input's ⚙ menu, choose **Edit Title…**.
2. Type text into the fields. In the large preview, drag text and boxes to change position and size.
3. Color, gradient, shadow, outline, font, and in/out effects (fade, slide, wipe, pop).
4. Add or remove fields.

- **Save current text as a preset**: make one preset per guest and step through them during the show.
- **Save as My Template…** adds it to the Add Input gallery; **Export to File…** shares it with another Mac.
- API example: `SetText Input=3 SelectedName=Headline.Text Value=Hello`

### Countdown titles

A countdown starts running the moment it goes to Program or an overlay. To turn that off, clear **Start automatically when put on Output/an overlay** in the countdown settings. Start, pause and stop also work from the web remote.

### Scoreboard

The **Add Input › Title › Scoreboard** template shows score, period and game clock. Turn on **Settings › Appearance › Modules layout (experimental)** and add the scoreboard module from **View › Modules** to update the score right between the inputs and the mixer. API: `Scoreboard*` functions.

### Data Sources

![Data Sources](../screenshots/2.9.0/datasources-en.png)

In **Window › Data Sources**, read Excel, CSV, JSON, XML/RSS, text and Google Sheets and link them to title fields.

1. Add a source and choose its format.
2. Link a title field to a value or a table column. You can supply text, images (path/URL), colors (#RRGGBB) and visibility values.
3. Read a table by row or by column, and repeat or step forward and back during the show.
4. **All rows (ticker)**: joins every row of one column into a single scrolling ticker.

> **Use it when** you need changing data, such as election results, sports scores or a sponsor list, as a lower-third ticker. A Google Sheet is only readable if it is shared as **Anyone with the link**.

### MultiView

![MultiView editor](../screenshots/2.9.0/multiview-en.png)

MultiView is a monitor picture that gathers several sources on one screen. You can make several and send each to a different monitor or output.

1. Open the editor with **MultiView** on the bottom bar. Make another with **New MultiView**, and use **Duplicate** / **Delete** (the first one can't be deleted; if an output uses it, change that output's source first).
2. Under **Layout**, pick 2+8, 8+2, big left, big right, 2×2, 3×3 or 4×4.
3. Click a cell and in the popup choose what it **Shows** (Preview, Program, an input, scopes · audio and so on) and a **Name** (leave empty for automatic).
4. Place the **Label** **On picture** (bottom left / bottom center) or **Below picture**. Automatic names are **With input name** (default) or just PREVIEW · PROGRAM.
5. **Tally borders (red = on air · green = preview)**.
6. **Send to monitor**: choose a connected monitor and use **Show this MultiView full screen on this monitor**. You can also choose this MultiView in the gear for Output 2–4, NDI and DeckLink outputs, recording, and display output.

Under heavy load, HongMix lowers the MultiView frame rate before it lowers Program.

#### Scope and audio-meter cells

![MultiView cell popup](../screenshots/2.9.0/cellpopup-en.png)

![MultiView scopes and meters](../screenshots/2.8.7/01-multiview-scopes-meters-en.png)

In the cell popup, **Scopes · audio** turns a cell into a measuring instrument.

- **Waveform**, **RGB Parade**, **Vectorscope**, **Histogram**: pick Program, Preview or one input under **What the scope looks at**.
- **Audio meters (Master, buses, inputs)**: shows Master, the buses that are on, and every input with sound (yellow from −18 dBFS, red from −6 dBFS).
- **Audio meter on the right edge**: attaches a stereo meter to the right edge of input, Preview and Program cells (Program and Preview cells show Master and the Preview input).
- It goes out exactly as is to wherever this MultiView goes (monitor, Output 2–4, NDI, recording). Analysis runs at 10 Hz for up to 4 sources. If no cell uses it, nothing runs.
- When a **Test Signal** is in Program, the Program cell shows a red **⚠ TEST SIGNAL** warning.

![MultiView test signal warning](../screenshots/2.8.8/03-multiview-warning-en.png)

> **Use it when — scope cells**
> If your camera shader has no scope hardware, set a cell next to the camera picture to a waveform and send it by NDI to the shader's seat so you can set exposure together. For the audio side, make another MultiView with audio-meter cells and send that.

### Scopes window

![Scopes window](../screenshots/2.9.0/scopes-window-en.png)

**Scopes** on the bottom bar: view the waveform, RGB parade, vectorscope and histogram in a separate window. Open more windows with **+** to watch each camera separately. On the main window's Preview/Program you can turn on **Safe Areas** (90% action safe / 80% title safe / center mark).

---

## 9. Outputs

Each output button on the bottom bar has two parts: the body starts/stops, and the gear opens settings.

### Program format and scan mode

![Settings › Video](../screenshots/2.9.0/videosettings-en.png)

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

> **Use it when — interlaced**
> A broadcaster's SDI router or OB truck accepts only 1080i50 / 1080i59.94. Set the program to 1080i50 and DeckLink goes out as 1080i50 while the recording and YouTube stream go out as 1080p50 at the same time.

### Per-output format (NDI and DeckLink)

![Per-output format](../screenshots/2.9.0/outputformat-en.png)

NDI and DeckLink outputs can each have their own resolution, p/i and frame rate.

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

> **Use it when** you run a 1080p50 show and send 1080p25 (lightweight) by NDI to the video director's laptop and 1080i50 by DeckLink to the OB truck at the same time.

### Recording (REC)

1. Open **Recording Settings** with the gear on **REC**.
2. Choose the **Folder**, **Container** (MP4, MOV, **MPEG-TS (survives interruptions)**), **Video Codec** (H.264, HEVC, ProRes 422), and bitrate. ProRes uses MOV.
3. **Recording resolution** and **Recording frame rate**: you can record smaller than the project (for example 2160p → 1080p, 50p → **Half** 25p). Resizing is on the GPU.
4. **Recording Safety**:
   - **New file every**: a new file every N minutes (0 = off).
   - **Backup recording (second disk)**: writes the same file to two disks at once (encoded once).
   - **Continue on another disk when full**: the next file continues on another disk with no frames lost.
   - **Warn when disk time is low**.
5. **Multitrack Audio**: put buses (mics only, music only …) on separate tracks. Remix them in your editor.
6. **Test disk speed**: writes briefly to the recording folder's disk and tells you whether it is fast enough for this recording (not available while recording).
7. Press **REC**. The estimated recording time left appears at the top.

- Pressing **REC** while recording asks "The recording is running. Are you sure you want to stop it?" and the default button is **Cancel**. **STREAM** works the same way. The API `StopRecording` / `StopStreaming` does not ask.
- If you start two recordings in the same folder in the same second, `_2` is added to the later file.
- **Add Recording** lets you create several recording outputs (for example a ProRes master plus an H.264 proxy).

> **Tip — free disk space**
> Before recording, always check **Disk free** in the **Pre-show Check** and **Recording disk** in the **Pre-flight Check** ("free space … · about … hours of recording"). Format external SSDs as APFS or exFAT. FAT32 stops recording at 4 GB.

> **Warning** HDDs get slower as they fill. Use an SSD for long recordings, and if the disk speed test says "tight", lower the bitrate.

### Streaming (STREAM)

![Streaming settings](../screenshots/2.8.2/01-stream-settings-en.png)

1. Open **Streaming Settings** with the gear on **STREAM**. Click **Add Stream**.
2. Choose YouTube, Twitch or another service under **Platform** and the **Recommended** settings (resolution and bitrate) are filled in. **↺ Use recommended** restores them, and **Official recommended settings** opens the platform's guidance page.
3. Enter the **Server URL** and **Stream Key**. For SRT: **Caller (connect to remote)** or **Listener (wait for caller)**, latency, passphrase, Stream ID.
4. Under **Encoding**: **Video Codec** (H.264 / HEVC), **Video Bitrate**, **Bitrate mode**, **Keyframe interval**, **Audio Bitrate (AAC)**:
   - **VBR**: does not exceed the set value; less on simple pictures.
   - **CBR (constant)**: always at the set value. With SRT, empty data is padded in to keep the transmission rate steady. If the encoder can't do CBR, it sends max-capped VBR and tells you.
5. Press **STREAM**. If a problem is found, the Pre-flight Check appears first and you choose whether to start anyway.

![Platform list](../screenshots/2.8.2/02-platform-list-en.png)

![SRT CBR encoding](../screenshots/2.9.0/encoding-en.png)

- While connecting, reconnecting or in error, **STREAM** blinks orange; once connected it is red. The **Stream monitor** shows the last 60 seconds of bitrate (orange = drops), SRT RTT and loss, and reconnects.
- **Dual Path (Backup Stream)**: makes one more output with the same settings and sends it to a second server (YouTube's backup URL, a second SRT address).
- **Broadcast delay**: 5 seconds to 6 hours. **Delay storage** is Auto (memory up to 1 minute, disk beyond that) / Memory / Disk (SSD). In an emergency, the red **DUMP** at the top throws away the delayed part and jumps to live ("Dump the delayed part?" confirmation).
- **Return feed (SRT, back to the field)**: choose it under Add Output. It sends the program picture back to the field as an SRT listener. It runs independently of STREAM.
- **Mix-minus**: set an output's sound to "Master, without ○○" so the remote site doesn't hear itself.

#### Vertical 9:16 / square 1:1 simulcast

![9:16 blurred background](../screenshots/2.8.2/04-vertical-9x16-blur-en.png)

1. Make one more stream output and choose **Vertical 9:16** or **Square 1:1** under **Output picture › Aspect**.
2. **Fill**: **Crop**, **Fit + blurred background**, **Fit + black**.
3. For Crop, drag the **Crop position**. **You can move it during the show** and it glides to the new position (API: `SetOutputCrop`).
4. With **Show the vertical safe area on Preview** on, Preview draws the vertical frame. A zoomed crop can be sharpened with MetalFX.

> **Use it when** you do an Instagram or TikTok vertical live at the same time as a landscape YouTube show. If the host moves off center, just move the crop position on air.

### EXTERNAL (NDI and DeckLink)

1. Open **External Output Settings (NDI · DeckLink)** with the gear on **EXTERNAL**.
2. Under **Add External Output**, choose NDI or DeckLink (SDI/HDMI). For NDI, set the **NDI Source Name**; for DeckLink, the **Output device**.
3. Set the **Output format** if needed (see above).
4. Press **EXTERNAL**.

- **Fill & Key (transparent background, overlays only)**: on DeckLink cards that support external keying, sends overlays with alpha. Set the video source to Output 2–4 and set that Output to **Overlay alpha**.
- An NDI output with no receivers skips the video and audio work, and when a new receiver connects it sends the picture within about 0.1 second.

### Output sources and leaving out overlays

For each recording, stream, External and display output you can choose a **Video Source**: Program, **Clean (no overlays)**, Preview, Output 2–4, MultiView, or a single input. Per output, turn off the channels you want to leave out under **Overlay**. If you delete the input you chose, the output safely returns to Program.

- **Output 2–4 (Aux)**: choose **Output N (Aux)** as a monitor or display source and that output follows Output N. If you change the source of Output N, every output following it changes too.
- **Rotation and mirroring**: per output, **Rotation** (90° / 270° for a vertical screen) and **Mirror** / **Mirror vertically**. They apply from the next start. SDI has a fixed size, so a vertical picture goes in with side margins.

API: `SetOutputSource`, `SetOutputOverlays`, `SetOutputOrientation`.

### A/V Sync Measure (new window)

It **measures, in ms,** how far sound and picture are apart and puts the result straight into the input's [audio delay](#per-input-audio-delay). There are two modes.

**Where to open it**: bottom bar **⋯ Tools › A/V Sync Measure…**, or **Measure…** next to input ⚙ › **Audio** › **Audio delay (ms)** (that input is preselected).

| Mode | When | What it does |
|---|---|---|
| **Precise (flash + beep)** | You want the exact delay of a camera or capture path | Sends the test signal's flash and beep and compares the picture and sound that come back |
| **Lip Sync Check** | You want to check existing footage or a program as it is | Matches a speaker's lip movement with the sound |

#### Precise (flash + beep)

**Wiring (either one)**
- **Camera filming a monitor:** DeckLink 1 → monitor → Camera 1 films that monitor. The camera must see the **whole** screen, and the microphone must hear the monitor's speaker.
- **Cable loopback:** connect the output cable straight into an input.

**Step by step**
1. Open **A/V Sync Measure…** and choose **Precise (flash + beep)**.
2. In **Link**, pick an unused DeckLink or NDI output for **Send to**, and for **Receive on** the input that gets that picture and sound back (the camera filming the monitor, or the loopback input).
3. Press **Start Measuring**. For about 10 seconds it sends 10 flash + beeps at irregular intervals. **Stop Measuring** stops it at any time.
4. Read the **Result**. The median appears in ms with **sound ahead of picture**, **sound later than picture** or **in sync**.
5. If it looks right, press **Apply** (the button shows the value, for example Apply +80 ms) to put it into that input's audio delay. **Measure Again** repeats it; **Close** finishes.

<img src="../screenshots/2.9.0/avsync-en.png" alt="A/V Sync Measure window — Precise" width="420">

**Reading results and limits**
- If fewer than **7** flash + beep pairs are found, no value is given. Check that the camera sees the whole screen, the mic hears the speaker, and the receiving input is the right one.
- The range is **±1 second**. Beyond that it shows "out of range" instead of a value.
- For a live input whose sound is **late**, you are told audio delay can't fix it (it only goes 0 and up). Delay the video instead.
- **Apply** only changes the value; it doesn't verify itself. Press **Measure Again** afterward. If the input's audio delay changed after measuring, you are asked to measure again.

#### Lip Sync Check

It checks any source: file, camera, NDI or PGM. It uses the Mac's built-in face detection, so **no internet is needed**, and nothing on air is affected (check only).

1. Choose **Lip Sync Check** and pick the **Source to check**: **Chosen input** (or **or PGM**).
2. While the video plays, "Mouth open" and "Sound level" are drawn together over the last 12 seconds, and the result keeps updating. **Check again** restarts it.
3. Trust it when it says **High confidence**. **Low confidence** is only a hint, and when there is nothing to judge it shows the **last value** and how long ago.
4. If you chose an input, **Apply** puts the value into its audio delay (offset for files). PGM is check-only.

<img src="../screenshots/2.9.0/avsync-face-en.png" alt="A/V Sync Measure window — Lip Sync Check" width="420">

**Conditions and limits**
- Only stretches with **exactly one face** on screen, **talking to the camera**, are used, and you need **at least 8 seconds** of them in total.
- Voice-over scenes, table shots, several people, profiles and music-only scenes are skipped automatically.
- Tested on a real 24-minute poker show recording: the original read +10 ms; with the sound pushed +100 ms it read +110 ms; pulled −80 ms it read −70 ms.
- **Keep watching on air** (off by default) only marks the input tile yellow when sound and lips are more than 1 frame apart. It never changes a value by itself. It pauses when there is no render headroom.
- The graphs read like a scope: 1-second ticks, a "now" line and a mirrored sound envelope. The face and mouth boxes come from the same frame as the preview, so they don't lag.

#### Safety

- **It can't start while on air.** PGM can't be used during recording, streaming, external outputs, return feeds, MultiCorder or replay, nor while someone watches the web preview or a guest return is sending PGM. Choose an unused DeckLink or NDI output.
- If **REC, STREAM or an output starts** during a measurement, the **test signal is dropped on that very frame** and measuring stops. Opening a project stops it too.
- The measuring signal goes only to the output you chose.
- **Apply** can be undone with **⌘Z**.

> **Whoa, it can do that**
> Put a long recording, such as a poker show, on an input and switch on **Lip Sync Check**. With no cables and no test signal, it picks out the scenes where the host talks and tells you how many ms the sound is off. You can check whether a file's sound has drifted before editing.

### A/V sync measurements

The sound of a media file is mixed to match the frame shown on screen (also after start, cut, fade and pause). The Test Signal's beep plays on the same frame as its flash. These are values measured on a recording file with flash + beep (+ = sound is late).

| Measurement (recording file) | 2.8.8 | 2.8.9 | 2.9.0 |
|---|---|---|---|
| Media files, all of 23.976–59.94 | up to ±1 frame | within ±6 ms | within ±6 ms |
| 59.94 clip at 59.94 | +50 ms | −1.1 ms | −0.9 ms |
| Test Signal 29.97 | — | +0.1 ms | +0.1 ms |
| Test Signal 59.94 | +148 ms (about 0.15–0.2 s) | +16.7 ms (1 frame late) | **+0.1 ms** |

Replay export and live outputs use the same mix. The delay of external equipment (TVs, projectors, encoders) is not in this table, so check it on site with the [Test Signal](#test-signal).

### DISPLAY (full-screen monitor)

![Display output settings](images/en-07-display-settings.png)

1. Open the display output settings with the gear on **DISPLAY**.
2. For each of the **Monitors**, choose what to show (Program, Preview, MultiView, Talent Display, an input …) or off. **Identify monitors** shows a large number on each monitor for 3 seconds.
3. Optional: **Always on this display** (shows only the output even when you switch desktops), or make a **New output window**, move it to the monitor or desktop you want and then go full screen.
4. Press **DISPLAY** to turn it on and off.

- Close full screen with **Esc**, double-click, or right-click.
- Monitors are remembered by manufacturer and serial. Even if you re-plug a cable or the order changes, the output goes to the same monitor. If a connection drops, the output closes and reopens automatically when it reconnects.
- For each output window: **Choose overlays to leave off on this screen**, **Always on Top**, **Lock 16:9**.

### MultiCorder (ISO recording per input)

1. In **⋯ Tools › MultiCorder Settings…**, choose the inputs to record.
2. **⋯ Tools › Start MultiCorder**. Each input is recorded to its own file.

> **Tip** MultiCorder puts a heavy load on the disk. The disk speed test in Recording Settings counts the checked MultiCorder inputs too.

### Stage and venue tools

#### Talent Cue (stage timer and messages)

![Talent Cue](../screenshots/2.9.0/talentcue-en.png)

**Talent Cue** on the bottom bar. This is the picture for the stage monitor that presenters and hosts see.

1. Countdown or count-up, **Length**, **+1 min** / **−1 min**, **Reset**. Change color **From remaining time** and **Make it stand out (blink)**.
2. **Messages (prepare → show / hide)**: prepare phrases such as "Please wrap up" in advance and press them. You can type your own too.
3. **When there is no message or timer**: logo, background color, background image, 24-hour clock.
4. **Blackout** / **End blackout**.
5. To send to a stage monitor, choose **Talent Display** in the display output ⚙ or in a per-monitor output. To use it as an input, add a Talent Display input.

**Moderator remote (browser link)**: from a phone or laptop on the same network, show/hide messages and control the timer. Anyone with the link can control it, so be careful when sharing. The moderator page has a **Full Screen** button so a tablet can serve as a stage monitor.

> **Use it when** you send a conference speaker the time left and a "One question only" message. With Backstage on, the Talent screen and moderator link (port 8089) stay alive even if HongMix stops ([Chapter 11](#auto-recovery-backstage)).

#### Teleprompter

![Teleprompter](../screenshots/2.8.1/05-teleprompter-en.png)

**Window › Teleprompter**.

1. **Script** tab: paste the script. A line starting with `# Name` begins a new block. Lines inside `[ ]` become colored headings (for example `[VCR 1 (2:31)]`). Press **Apply** (⌘↩) to push it to the prompter; the line you were reading stays in place.
2. **Display profile** tab: text size, line spacing, text width, reading line, colors, **Mirror** / **Mirror vertically** (for glass reflectors), position, scale, rotation, margins. **Add as input** creates a teleprompter input drawn with this profile (connect it to a monitor, display or HDMI output).
3. Controls: **Start / pause (Space)**, **Previous block (Page Up)** / **Next block (Page Down)**, **One line back (↑)**, **Black (B)**. The speed slider changes immediately even while reading.
4. Browser: turn on **Allow viewing / control from a browser** to get a **View link (read-only)** and a **Control link (PIN required)**. Only one browser controls at a time; use **Take control back** to take over. Remote control must be on.

> **Use it when** the script goes up on a monitor in front of the host or on a mirror prompter and the writer adjusts speed from a phone (control link).

#### Remote Studio (linking two Macs)

![Remote Studio](../screenshots/2.8.1/06-remote-studio-en.png)

**Window › Remote Studio**. Exchange video and audio with HongMix at another location over SRT.

1. Click **Add remote studio** and choose the **Connection**: **Direct · call the other studio**, **Direct · this studio listens** (needs UDP port forwarding), or **Via bridge**.
2. Match the address, port, **Latency (ms)** and **SRT passphrase (optional)** with the other side. The window shows the values the other studio should enter.
3. Press **Connect** and the other studio's picture is added as an input, and this side sends its program with **Master without the other studio (mix-minus)**.

Latency must be at least 4 times the RTT to avoid dropouts (orange = too low).

> **Use it when** you link a Seoul studio and a Busan venue so the hosts on both sides talk while seeing each other. Neither hears their own voice coming back.

#### Rundown / Cue Sheet

![Rundown](../screenshots/2.9.0/rundown-window-en.png)

**⋯ Tools › Rundown / Cue Sheet** (or Window › Rundown). Build the running order line by line and step through it with a single **NEXT**.

1. Create a **New Item** and write a title, **Length (s, 0 = not set)**, and **Notes (cues, script …)**.
2. Add functions under **Actions (run top to bottom)** (for example Fade Camera 1 → lower third In → SetText). **Add from Current Screen** turns the current Program and overlay state into functions.
3. During the show, press **NEXT** (API `RundownNext`). Elapsed, remaining and late/early show at the top. You can also choose **Advance automatically when time is up**.

#### Scheduler

**⋯ Tools › Scheduler…**: automatically runs any function, such as stream start, recording or a cut, at a set time and day. Use it to start and stop unattended shows.

#### Snapshot

**⋯ Tools › Save Snapshot**: saves the current Program as a PNG.

---

## 10. Replay and live captions

### Instant Replay

![Replay](../screenshots/2.9.0/replay-en.png)

1. Press **Replay** on the bottom bar and open the replay settings.
2. Choose the replay sources (CAM 1–4, up to 4), the recording format and the storage location. You can also assign them from the input ⚙ menu › replay source.
3. Start recording, mark a moment, and play it back at normal speed or in slow motion.
4. Export: the ⬇ on a clip (Command-click for several). 16:9, 9:16 or 1:1, one angle or all angles, normal, 50% or AI slow motion, 0–2 second handles, H.264, HEVC or ProRes. It is processed in the background. You can also send a clip to Video Cue.

![Replay settings](../screenshots/2.9.0/replaysettings-en.png)

- AI slow motion uses a lot of GPU, so it is off in new projects. When on, it automatically switches to GPU blending when Program is busy and pauses background AI work.
- The replay buffer is a temporary file for replays during the show. You can clean it up with **Settings › Storage › Clear the replay buffer when HongMix quits**. Saved clips and exported files are never deleted.
- Turning on **Settings › Appearance › Input tiles: R chip only on inputs assigned to a Replay CAM** keeps tiles tidy.

> **Warning** If the stream picture stutters, turn off AI slow motion. Auto recovery does not restart replay recording.

### Live captions

1. Open **⋯ Tools › Captions…**.
2. Choose the **Audio source** (Master or buses A–G) and the **Spoken language** (37 languages). Turn on translation if needed.
3. Press **Add Caption Input** and put the live-caption input it creates on an overlay.
4. **Start Captions**. The first time, allow **Speech Recognition**.

- Speech recognition runs on the Mac. macOS 26 or later uses the new on-device engine; earlier versions use the **Classic engine**.
- **Layout** (position and size), text size, color and outline, minimum display time, **Show the sentence being spoken (light blue)**, **Clear after silence**.
- **Caption lines** applies to the original text, and **Translation lines** (1–4, default 2) to the translation below it.
- **Corrections (.csv: original,corrected)** fixes names and terms that are often misheard.
- **Save .srt caption file (~/Movies/HongMix)**.

> **Use it when** you need accessibility for deaf and hard-of-hearing viewers, a lecture by an overseas speaker (an English → Korean translation line), or an SRT for in-house broadcast records.

---

## 11. On-air safety

HongMix's safety features come in four layers: **checks before the show → monitoring during the show → incident records → auto recovery**. Most are off by default, so turn them on in the order below.

### Pre-show Check

![Pre-show Check](../screenshots/2.9.0/startup-en.png)

It opens when the app starts, and you can open it any time from **HongMix menu › Pre-show Check…** (to stop it, clear **Show at every launch** or **Settings › General › On-Air Safety › Show the pre-show check at launch**).

- **This Mac**: CPU and GPU use, free memory, **Disk free**, battery and power adapter, temperature, Do Not Disturb, microphone permission, other programs using lots of CPU.
- **Devices**: monitors, PTZ cameras, capture devices (USB 2.0 warning).
- **Network (all connections)**: the IP assigned to each connection, link speed, and, if selected, the internet (download / upload / latency) and the public IP, plus the **Remote control addresses**.
- **Broadcast Mac setup (once)**: turn off automatic updates, exclude video and recording folders from Spotlight, remove desktop widgets, turn off iPhone live activities, and so on. Each button opens the matching system setting.

The speed test and public IP check connect to Cloudflare's speed test servers. Hotspots are skipped to save data. Turn it off with **Test internet speed in the pre-show check**.

### Pre-flight Check

**⋯ Tools › Pre-flight Check…** (or automatically when you press STREAM and there is a problem): shows the Output picture, live input signals, backup inputs, SRT quality, stream destinations, **Recording disk** (free space and recording time left), audio (silence and clipping), the renderer (drops in the last 5 minutes), FTB and **NDI inputs** (disconnects and recent drops, warning only) in green, yellow and red. Use **Check Again** to recheck.

> **Tip** Run it once 30 minutes before the show and once right before you start. For anything yellow or worse, check the reason before moving on.

### New version notice

HongMix checks **once a day** whether a new version is out and tells you.

- **What it checks:** it fetches **only the latest version number** from GitHub. No server or account is needed, and nothing about your project or Mac is sent.
- **When:** once a day, and only when you are not recording or streaming.
- **Where it shows:** in **Pre-show Check › Network**, as "New version %@ is available · Updating is recommended" with a download link. There is no popup and nothing installs automatically. You can keep using this version, so install after the show.
- **How to turn it off:** turn off **Settings › About › Updates › Check for updates**. Turning off **Test internet speed in the pre-show check** also turns the update check off.

<img src="../screenshots/2.9.0/preflight-update-en.png" alt="New version notice in the Pre-show Check" width="520">

### Do Not Disturb

During a show, calls, texts and notifications can steal the keyboard, mouse or Companion control.

1. In **Settings › General › On-Air Safety**, turn on **Turn on Do Not Disturb when HongMix opens** and **Turn off Do Not Disturb when HongMix quits**.
2. The first time, click **Approve…** to install the Do Not Disturb shortcut.
3. The **Do Not Disturb** button on the top bar shows the state, and clicking it turns it on or off.

### Mac cleanup and system health banner

![Mac Cleanup](../screenshots/2.9.0/cleanup-en.png)

Sometimes macOS widget helpers (live widgets such as deliveries and sports scores) briefly freeze HongMix windows.

- When this is detected, a **Display lag** banner appears at the top ("The Mac is drawing HongMix windows a little late. Output is not affected"). It disappears after a minute without trouble.
- **Clean Up**: restarts only the Mac's widget helper. The Mac relaunches it right away and no settings change.
- In **Mac Cleanup** in the Pre-show Check, you can turn on **Auto cleanup — restart Mac widgets when the display keeps stalling** (for unattended 24-hour shows; each widget at most once every 30 minutes).

![System health banner](../screenshots/2.9.0/healthbanner-en.png)

### Signal loss and failover

Set a **Backup input** for every live input (input settings › General › **Signal Loss / Failover**, [Chapter 3](#signal-loss-and-backup)).

### Incident Log (black box)

If a signal drop, frame drop, silence, SRT loss or output error happens during streaming or recording, HongMix records it together with about 10 seconds of Program picture before and after.

- Location: `~/Movies/HongMix/Incidents` (summary in `incidents.txt`)
- **⋯ Tools › Status Board / Black Box…**: SRT link lights, a 2-minute graph of RTT, loss and send rate, the recommended Latency, and the incident list. **Save Report…**.
- For SRT incidents, each folder gets an `srt.txt` with the previous 30 seconds and a **Verdict**.

| Verdict | Meaning |
|---|---|
| Connection closed | The sender or the network closed the connection |
| No data arriving | The sender stopped or the path is blocked |
| HongMix is reading too slowly | A problem on the HongMix side (please report it) |
| Line problem | Latency is short compared with RTT and loss → raise Latency |
| Dropped by the sender | Lost without retransmission (sender bandwidth limit or overload) |
| Line loss | Retransmission couldn't recover it all → check the line, raise Latency |
| Line loss (recovering) | Recovered by retransmission, no effect on the picture |

Old incident records are removed by **Settings › Storage › Automatic cleanup** ([Chapter 15](#storage)).

### Auto Recovery (Backstage)

![Crash safety net settings](../screenshots/2.8.4/03-recovery-settings-en.png)

**Settings › General › Crash safety net**. **All are off by default**, so you must turn them on yourself on the production Mac.

| Setting | What it does | Default |
|---|---|---|
| **Backstage: keep the Talent Display and moderator link running if HongMix stops, and restart it** | A small helper process keeps drawing the Talent screen and serves the moderator link (port 8089). If HongMix disappears without a normal quit, it relaunches it (up to 3 times in 2 minutes). | Off |
| **After a restart, resume streams, recordings and overlays** | When Backstage relaunches, it restores streams, recordings (as a **new file**), NDI, MultiCorder, overlays and video playback positions that were on before. | Off |
| **Freeze detection: restart when both the window and the picture stop** | Only when both the window and the stream picture have been frozen for longer than the **Freeze timeout** (10, 20 or 30 seconds), it saves a report and restarts. If the window freezes but the picture is still going out, it leaves things alone. | Off |

**Order to turn them on**
1. Turn on **Backstage**. (Alone, this only relaunches: inputs and the project are restored, but streams and recordings start off.)
2. For unattended or long shows, also turn on **After a restart, resume streams, recordings and overlays**.
3. If needed, turn on **Freeze detection**.

**When it restarts**

![Auto recovery in progress](../screenshots/2.9.0/restoring-en.png)

- A red band at the top: **Auto recovery — HongMix quit unexpectedly and was restarted. Streams, recordings and overlays come back in a moment**. If restoring would be wrong in this situation, press **Cancel recovery**.
- When it finishes, a green **Recovered: …** or orange **Partly recovered: …** band appears, and to stop everything again use **Stop those outputs again**.

![Recovery complete](../screenshots/2.9.0/done-en.png)

- A normal quit from the menu restores nothing. Replay recording is not restarted.
- Recording continues in a new file, so in editing just join the two files. In testing it came back about 2 seconds after a forced quit, and the earlier file was fine up to the moment it ended.

> **Use it when** unattended 24-hour streams, or worship and event broadcasts where nobody stays at the desk. Even if HongMix dies, Backstage keeps the moderator link and stage timer alive.

> **Warning** Auto-resume **restarts the stream on its own**. If you worry about the Mac restarting after the show has already ended, leave this option off and turn on only Backstage.

### When another app takes the keyboard

During a show, if HongMix is not the front app, an orange band (**Keyboard control is in another app**) appears at the top. Click it to return to HongMix. Companion, MIDI and web API control keep working.

### Crash reports and logs

- On the next launch HongMix points you to the most recent crash report and shows it in Finder. Please attach the `.ips` / `.crash` file to a GitHub issue.
- **HongMix menu › Show Log**. URLs are logged as scheme and host only, so stream keys, SRT passphrases and link keys are never recorded.

---

## 12. Web remote and Web server

The web remote is the switcher moved into a browser. Use it from a laptop, iPad or phone on the same network. There are also **role-based phone pages** for moderators, Video Cue, the mixer, the teleprompter, the inbox and tally. All pages are gathered on one screen in **Settings › Web server**.

### Enable remote control

![Settings › Web server › Remote control](../screenshots/2.9.0/remote-en.png)

Remote control is **off by default**. While it is off, ports 8088 and 8099 are not opened at all.

1. Open **Settings** (⌘,) › **Web server**. (The **Network** tab only has a note saying "Remote control, web links and ports are in Settings › Web server".)
2. Under **Remote Control (Web Remote · API 8088 · Companion 8099)**, turn on **Enable remote control**.
3. Choose **Allow**:
   - **Devices on the network (Companion · Stream Deck · phones)** — usually this one.
   - **Links only (Talent, Video Cue, Audio Mixer links, tally)** — only links with a key, and tally. The web remote and API are blocked from other devices.
   - **This Mac only** — won't open from phones or other computers.
4. Optional: **Only these IPs (comma-separated, empty = all)** and **Web/HTTP password (empty = none)**. If you set a password, the browser asks for it (any user name). Turn on **With a password, TCP 8099 only from this Mac and the listed IPs** to restrict the TCP API too (off by default).

Changes apply immediately.

> **Warning** Without a password, you get a warning that anyone on the same network can switch the stream. On a network shared by many people, such as venue Wi-Fi, always set a password.

**Web pages may connect (browser on this Mac, password required)**: off by default. Commands that another website sends through a browser are **always blocked**. When you turn this option on, a web page opened in a **browser on this Mac** (for example a webinar platform) is allowed to operate HongMix only when it sends the password in an `X-HongMix-Key` header. Browsers on other devices don't work, and after 5 wrong passwords it is blocked for a minute.

### Web server tab — every page on one screen

![Settings › Web server](../screenshots/2.8.5/01-webserver-en.png)

The **Web features** list shows, for each page, the port, status, **Copy**, **New link**, and an on/off switch.

| Page | Port | For whom | Protection |
|---|---|---|---|
| **Web remote** | 8088 | Preview/Program, CUT and AUTO from a phone or iPad | Password (optional) |
| **HTTP API** | 8088 | vMix-style commands `/api/?Function=…` and the status XML | Password (optional) |
| **TCP API · Companion** | 8099 | Stream Deck, Companion and vMix-compatible equipment | IP restriction |
| **Moderator (Talent Cue)** | 8088 | The moderator sends messages and timers; full-screen button | Link key |
| **Video Cue remote** | 8088 | Cue GO/STOP and thumbnails from another device | Link key |
| **Audio Mixer remote** | 8088 | Faders and mute from a phone | Link key |
| **Teleprompter** | 8088 | Control page (connect with PIN). The view link is in the Teleprompter window | PIN |
| **Video Cue inbox** | 8088 | Others upload video files and add them to the cue list | Link key |
| **Tally** | 8088 | Red/green screen for camera operators, view only, no password | None (IP restriction applies) |
| **Backstage moderator link** | 8089 | Keeps the moderator link alive even if HongMix stops. Turn on or off in **Settings › General › Crash safety net** | Backstage |

- **Copy**: copies that page's exact address (with its key). Use this button rather than typing the address by hand.
- **New link**: makes a new key. The old link stops working (use it if a link leaks).
- **Check all**: opens each page on this Mac through its real link and shows **Working**, **Working · password**, **Off** or **Error**. It changes nothing.

> **Use it when — Check all**
> After arriving at a venue and changing networks, press it once before you send links to moderators and camera operators. If everything is green, just copy and send the links.

### Web remote

Address: the **Copy** button on **Web remote**, or `http://<Mac IP>:8088/`.

**Desktop layout (1100 px wide or more)**

![Web remote in a desktop browser](images/en-09-web-remote-desktop.png)

- **PREVIEW** · middle column · **PROGRAM**. In the middle are **Quick Play**, **CUT**, 4 transition buttons with an effect **▾** and a time (ms), **OVERLAY 1–8**, **T-BAR** and **FTB**.
- A playback bar under **PROGRAM** (click to jump to that position).
- Input tiles: ⏮, ▶/❚❚, **Cut**, **Loop**, speaker, **1–8**.
- On the right, the **Audio Mixer / Title** panel, and below, **REC**, **STREAM** and **EXTERNAL** (always a confirmation when starting or stopping).
- Status at the top: **FPS**, **Render**, **Max**, **Drop**, and RTT and loss for each SRT input.
- **KO / EN** language switch, **?** help.
- **Quality** menu (remembered per device): **Smooth** (15 images per second, about 1–5 Mbps per picture), **Medium** (default, 8 images per second, about 0.6–1.5 Mbps), **Data saver** (2 images per second, about 0.2 Mbps). When the picture isn't visible, video sending stops, and even with several devices watching, HongMix encodes it only once.

**Title panel**: while you edit text, it does not go on air. It goes out only when you press **Apply**, and **Revert** cancels the changes. There is also preset stepping and IN / OUT.

**iPad portrait and small windows (700–1099 px)**

![Web remote on an iPad](images/en-10-web-remote-ipad.png)

**Phone (under 700 px)**

![Web remote on a phone](../screenshots/2.8.5/07-web-remote-phone-en.png)

A small PREVIEW | PROGRAM, a row of **CUT** · transition · **FTB**, and 2-column input tiles. Tabs at the bottom: **Switcher**, **Audio**, **Title**, **More** (overlays, the 4 transitions, T-Bar).

### Role-based phone pages

| Page | Picture | How to use it |
|---|---|---|
| Moderator (Talent Cue) | ![Moderator page](../screenshots/2.8.5/03-web-talent-phone-ko.png) | Send messages, control the timer, and use **Full Screen** to make a tablet act as a stage monitor |
| Video Cue remote | ![Video Cue remote](../screenshots/2.8.5/06-web-videocue-phone-ko.png) | GO / STOP / ◀ ▶ / PANIC, time remaining |
| Audio Mixer remote | — | Faders, M, S, buses |
| Teleprompter control | — | Enter the PIN, then start/pause and speed |
| Video Cue inbox | — | Upload files → added to the end of the Inbox list |

Treat link keys like passwords. Don't post them anywhere public, and don't reuse them as your general remote-control password.

### Camera tally

![Camera tally on a phone](images/en-12-tally.png)

1. Copy the address with **Copy** on **Tally** and open it on the camera operator's phone (`http://<Mac IP>:8088/tally`).
2. Choose that camera's input.
3. If it is in Program, a red screen with **ON AIR**; if in Preview, a green screen with **PREVIEW**. Use **Change input** to pick another input.

Tally is view-only, so it opens without the HTTP password (the IP restriction still applies). It keeps the phone screen from sleeping; if a prompt appears, tap once. To also show red for inputs inside layers and MultiLayout boxes, turn on **Settings › General › On-Air Safety › One tally rule (inputs in layers and MultiLayout boxes light red too)**.

### Phone and web page features (2.9.0)

The web remote, tally and role pages gained the features below. The options are in **Settings › Web server**, and all are **off** by default (the old behavior).

<table>
<tr>
<td align="center"><img src="../screenshots/2.9.0/web-remote-en.png" alt="Web remote" width="260"><br><sub>Web remote</sub></td>
<td align="center"><img src="../screenshots/2.9.0/web-tally-en.png" alt="Tally" width="260"><br><sub>Tally</sub></td>
<td align="center"><img src="../screenshots/2.9.0/web-camera-en.png" alt="Camera role" width="260"><br><sub>Camera role</sub></td>
<td align="center"><img src="../screenshots/2.9.0/web-audio-en.png" alt="Audio role" width="260"><br><sub>Audio role</sub></td>
</tr>
</table>

#### Two options (Settings › Web server)

| Option | When on |
|---|---|
| **Instant updates (push)** | The web remote and tally receive changes at once over one open connection. If it drops, the page notices within 3 seconds and goes back to the old way (asking periodically). Already open pages need a refresh |
| **Run risky buttons by press and hold** | REC · STREAM · EXTERNAL · FTB run only after a **1-second press and hold**, with no confirmation dialog. Let go before the ring fills to cancel. Off keeps the old confirmation dialog. Open pages follow within a few seconds |

#### Tally page

- In Program the **screen flashes red with two vibrations**; in Preview it is **green with a short vibration**. The camera operator can turn this off on the phone with **Vibrate & flash** (vibration works only on devices that support it).
- **Screen wake lock** now applies to every phone page, so the screen doesn't go to sleep.

#### Status badge

At the top of the page: the **latency in ms** (round trip to HongMix), the number of **other devices** controlling too, and **"Just changed on another device"** when another device changed something a moment ago.

#### Add to Home Screen (opens like an app)

It opens with no address bar, so you can't wander off the page by accident.
- **Android (Chrome):** open the page, then ⋮ menu › **Add to Home screen**.
- **iPhone (Safari):** Share button › **Add to Home Screen**.

#### Role pages

Add `?role=` to the address and the page opens straight in that role. The device remembers the last role. You can also change **Role of this device** from **Role · Help** at the top.

| Address | Role | What you see |
|---|---|---|
| `http://<Mac address>:8088/?role=camera` | **Camera (tally)** | A big tally for camera operators |
| `http://<Mac address>:8088/?role=audio` | **Audio** | Only the audio mixer |
| `http://<Mac address>:8088/` or `?role=director` | Director (default) | The full remote |

> **Warning** The web remote still follows the HTTP password and the **Allow** setting. Set a password on shared venue Wi-Fi.

---

## 13. External control

HongMix fully supports the vMix API, so your existing controllers work as they are. Turn on remote control first ([Chapter 12](#enable-remote-control)).

| Method | Address |
|---|---|
| HTTP Web API | `http://<Mac IP>:8088/api/?Function=Cut` |
| TCP API | Port **8099** (`FUNCTION Cut`) |
| Web remote | `http://<Mac IP>:8088/` |
| Tally | `http://<Mac IP>:8088/tally` |

### Bitfocus Companion / Stream Deck

1. In Companion, add the **vMix** module.
2. Enter the Mac's IP and port **8088**. TCP 8099 is also used for status feedback.
3. Use the usual vMix actions (Cut, Fade, overlays, SetText, StartStreaming and so on).

With the existing vMix module there is nothing extra to install. For HongMix-specific functions, use the **Scripting - Run custom command** action and write the function name followed by parameters joined with `&` (for example `VideoCueGo`, `SetOutputSource&Value=NDI 2,Preview`).

The new **HongMix Companion module** (Video Cue progress, Talent Cue timer, MultiLayout scenes, and buttons that follow inputs and cues) is not in the Companion list yet and requires Companion 5.1 or later. Get the `companion-module/` folder, run `npm install` and `npm run package` on Node.js 22, and import the resulting `.tgz` in Companion › Modules. **We have not verified these steps ourselves yet, so if you need a verified environment, use the existing vMix module.**

### API examples

```
http://<Mac IP>:8088/api/?Function=PreviewInput&Input=2
http://<Mac IP>:8088/api/?Function=Fade&Duration=1000
http://<Mac IP>:8088/api/?Function=OverlayInput1In&Input=5
http://<Mac IP>:8088/api/?Function=SetText&Input=3&SelectedName=Headline.Text&Value=Hello
http://<Mac IP>:8088/api/?Function=LayerPreset&Input=4&Value=1,Interview
http://<Mac IP>:8088/api/?Function=OpenWindow&Value=replay
http://<Mac IP>:8088/api/?Function=ShowInputProperties&Input=2&Value=3
```

Calling `/api/` with no function returns the vMix-format XML status. It includes `<inputSrtStats>` for each SRT input, plus `<hmVideoCue>`, `<hmMultiLayout>`, `<hmOutputs>` and HyperDeck and Videohub state. The Companion vMix module does not read these HongMix elements, but modules that parse the XML and your own scripts can.

> **Note — format string** In the API, Companion and the web remote, `format` is `"1080p 50"` as before (it briefly changed to no space in 2.8.9 and was restored in 2.9.0). The new fields `formatLabel` (`"1080p50"`) and `scan` (`"p"` or `"i"`) are provided alongside.

### HongMix-specific functions (main ones)

| Tool | Functions |
|---|---|
| Layers and position | `SetFitMode`, `SetZoomX` / `SetZoomY`, `LayerLayout`, `SetLayer`, `LayerPreset` / `LayerPresetSave`, `SetLUT` |
| Outputs | `SetOutputSource` (Value=output,source: `Program`, `Clean`, `Preview`, `Output2`–`Output4`, `MultiView`, an input), `SetOutputOverlays`, `SetOutputOrientation`, `SetOutputCrop`, `SetRecordingFormat`, `SetDelay` / `DelayDump` |
| Video Cue | `VideoCueGo`, `VideoCueStop`, `VideoCuePanic`, `VideoCueNext`, `VideoCuePrevious`, `VideoCueSelect`, `VideoCueAdd`, `VideoCueFrame` |
| MultiLayouts | `MultiLayoutScene`, `MultiLayoutNext` / `MultiLayoutPrevious`, `MultiLayoutBoxInput`, `MultiLayoutBoxOn` / `MultiLayoutBoxOff` |
| HyperDeck | `HyperDeckPlay`, `HyperDeckRecordAll`, `HyperDeckStopAll` and more. Pick a unit with `Device=` (number or name) or `Input=`; unit 1 if omitted |
| Videohub | `VideohubRoute` (Value=output,input), `VideohubSetInputLabel`, `VideohubSetOutputLabel`, `Device=` |
| Teleprompter | `PrompterPlayPause`, `PrompterFaster`, `PrompterSlower` and more |
| Remote Studio | `RemoteStudioConnect`, `RemoteStudioDisconnect`, `RemoteStudioToggle` |
| Scripts | `ScriptStart` (Value=name), `ScriptStop`, `ScriptStopAll` |
| Scoreboard | `ScoreboardScore`, `ScoreboardPeriod`, `ScoreboardClock`, `ScoreboardReset` |
| Other | `RundownNext`, `ClockStart` / `ClockStop` / `ClockReset`, `OpenWindow` / `CloseWindow`, `ShowInputProperties`, `AddInput` (Value=`TestSignal`, `VideoCue`, `MultiLayout` …), audio `SetBusSend`, `PluginOn`, `AudioPlugin*` and ducking functions |

For exact parameters, see [docs/FUNCTIONS.md](../FUNCTIONS.md).

### Scripts

![Scripts](../screenshots/2.8.1/04-scripts-en.png)

**Window › Scripts**. Make several actions into one named bundle and run it with a single button.

1. Press **Add script** and give it a name.
2. One API function per line (`Function=Cut&Input=1`); to wait, `Sleep 1000` (milliseconds). Lines starting with `'`, `//` or `#` are comments.
3. Test it with **Run**. Stop a running script with **Stop**, or everything with **Stop all**.
4. Start it with `ScriptStart` (Value = name) from a shortcut, MIDI, Companion or a trigger.

```
# Opening
Function=OverlayInput1Out
Function=Fade&Input=Opening Video&Duration=1000
Sleep 12000
Function=Fade&Input=Camera 1&Duration=500
Function=OverlayInput2In&Input=Name Title
```

> **Use it when** you have to press several buttons in the same order every time, such as an opening or closing. Put `ScriptStart` on a single Stream Deck button and mistakes go down.

### MIDI

**Settings › MIDI**:
- Turn on **Use MIDI** and choose the **MIDI port**.
- **Mappings**: pick a function below, press **Learn**, then move the controller to link it. If you choose a T-Bar or volume function for a fader or knob, the value follows the control (leave the value empty).
- **Apply Template**: a default layout for common controllers (nanoKONTROL2 and others).
- **LED tally**: Program = red, Preview = green. On the nanoKONTROL2, set LED Mode to External in KORG KONTROL Editor.
- **Mackie Control (Behringer X-Touch)**: see [Chapter 7](#x-touch--mackie-control).

Test every assignment before the show.

---

## 14. HyperDeck and Videohub

HongMix controls any number of Blackmagic HyperDecks (recorder/players) and Videohubs (routers), as long as each has a different IP. Both features are **off by default**.

### Turning them on and adding devices

![Settings › Blackmagic](../screenshots/2.9.0/blackmagic-en.png)

1. Open **Settings › Blackmagic**. (It is the same switch as **Blackmagic HyperDeck** / **Blackmagic Videohub** in **Settings › General › Extra features**.)
2. Turn on **Use HyperDecks** / **Use Videohub routers**.
3. Click **Add HyperDeck** / **Add Videohub** and enter a **Name** and the **IP address** (the device's IP). HyperDeck uses port 9993 and Videohub uses 9990.
4. Check that the status becomes **Connected**. Turning off a device's switch stops connecting but keeps it in the list. **Remove from the list** (the first device can't be removed).
5. **Record all** / **Stop all**: record or stop every connected HyperDeck at once (`HyperDeckRecordAll` / `HyperDeckStopAll`).

### HyperDeck

![HyperDeck window](../screenshots/2.9.0/hyperdeck-en.png)

**Window › HyperDeck** (Tools › HyperDeck if the Tools menu is on).

1. Pick a device tab, and under **HongMix input** choose the input that receives that HyperDeck's picture (a capture card, DeckLink input and so on).
2. Click a clip in the list to **cue** it (play it from Program or with ▶).
3. **When the connected input goes to Program, the HyperDeck plays.** **When it leaves Program**, choose **Play**, **Stop**, or **Stop, back to the clip start**.
4. Previous clip / next clip, record / stop recording, clip length and time remaining.

![HyperDeck input tile](../screenshots/2.8.6/04-hyperdecktile-en.png)

Under the connected input tile appear the deck name, current clip, time remaining and the **● Record / ⏮ / ▶⏸ / ⏭** buttons. The name you set shows on tiles, tally, MultiView and the web remote.

> **Use it when** you run the broadcaster's way, rolling a VCR stored on a HyperDeck with one cut on the switcher. Put the input in Program and the deck plays by itself; take it out and it stops.

### Videohub

![Videohub window](../screenshots/2.9.0/videohub-en.png)

**Window › Videohub** (Tools › Videohub if the Tools menu is on). Shows the names, connections and locks of Videohubs on the same network in real time.

1. Choose a unit from the tabs at the top.
2. **Panel** view: pick a **Destination (output)**, then **Click = route this source** on a source tile. **Undo** puts the last route back to the previous source.
3. **Matrix** view: connect directly in the output × input grid.
4. **Arrange**: make groups, drag tiles, hide them (no routing happens while arranging). Find names with **Search**.
5. Rename: right-click a tile › **Rename…**. Press Enter to save and it shows on every Videohub panel.

- A destination locked by another panel shows **Locked by another panel** and can't be changed.
- If the connection drops, it reconnects automatically with "Connection lost — reconnecting…".
- API: `VideohubRoute` (Value=output,input), choose a unit with `Device=`.

> **Note** HyperDeck and Videohub were tested with simulated devices. Reports from real hardware are welcome. This feature came in as a community contribution (from otiumvisuals).

---

## 15. Settings tabs

Open **Settings** with **⌘,**. There are 10 tabs: **Video · Network · Web server · Blackmagic · General · Appearance · Storage · About · Shortcuts · MIDI**.

| Tab | What is in it | Details |
|---|---|---|
| **Video** | Program Format: canvas size, frame rate (with descriptions), p/i scan | [Chapter 9](#program-format-and-scan-mode) |
| **Network** | Extra NDI discovery IPs, NDI Runtime, Web Browser Engine and DeckLink status, Web Remote / API status | Below |
| **Web server** | Remote control, the web features list (copy, new link, on/off), Check all | [Chapter 12](#12-web-remote-and-web-server) |
| **Blackmagic** | Turn on HyperDeck and Videohub, device list | [Chapter 14](#14-hyperdeck-and-videohub) |
| **General** | Language, Extra features, Crash safety net, Safety, Playback, On-Air Safety | Below |
| **Appearance** | Skin, hardware look, compact, modules layout, clock | Below |
| **Storage** | Usage by type, Automatic cleanup, Move recordings to the Trash | Below |
| **About** | Version, credits, contact, open-source **View notices** | [Appendix C](#appendix-c-requirements-and-credits) |
| **Shortcuts** | Key ↔ function assignments (vMix default set) | [Chapter 4](#shortcuts) |
| **MIDI** | MIDI mappings, learn, templates, LED tally, Mackie Control (X-Touch) | [Chapter 13](#midi), [Chapter 7](#x-touch--mackie-control) |

### Video

![Settings › Video](../screenshots/2.8.9/01-video-settings-en.png)

You can change it after stopping all outputs. Inputs are scaled to the program format with letterboxing, regardless of their resolution or aspect ratio. See [Chapter 9](#program-format-and-scan-mode) for details.

### Network

- **Extra NDI discovery IPs (comma-separated)**: enter the IPs of NDI devices on other subnets or remote sites to find sources without mDNS.
- Shows the status of **NDI Runtime**, **Web Browser Engine**, **DeckLink** (available / none) and **Web Remote / API**.
- Remote control is not here; it is on the **Web server** tab.

### General

![Settings › General](../screenshots/2.9.0/general-en.png)

| Group | Setting | Description | Default |
|---|---|---|---|
| | **Language** (shown as "언어 / Language") | Korean / English. It changes immediately and streaming and recording continue | Mac setting |
| **Extra features** | **Remote Guests (VDO.Ninja)** | The remote-guest button and input type ([Chapter 3](#remote-guest-vdoninja-remote-guests)) | Off |
| | **Blackmagic Videohub** | Videohub window and API ([Chapter 14](#videohub)) | Off |
| | **Blackmagic HyperDeck** | HyperDeck window, tile and API ([Chapter 14](#hyperdeck)) | Off |
| | **Tools menu and ToolViewer** | A Tools menu next to Window in the menu bar, and ToolViewer (⇧⌘T) for 4 tools on one screen | Off |
| **Crash safety net** | **Backstage …** | Keep the Talent Display and moderator link alive if HongMix stops, and restart automatically ([Chapter 11](#auto-recovery-backstage)) | Off |
| | **After a restart, resume streams, recordings and overlays** | Restore outputs, overlays and playback positions after a restart | Off |
| | **Freeze detection** / **Freeze timeout** | Restart if the window and the picture are frozen for more than 10, 20 or 30 seconds | Off / 10 s |
| **Safety** | **Ask before closing an input** | Ask before closing with ✕ (Undo brings it back) | On |
| | **Ask before New / Open while streaming or recording** | ⌘N and Open stop all outputs, so ask once more | On |
| | **ON AIR shows the stream connection** | ON AIR turns an orange NOT CONNECTED when every stream connection drops | Off |
| | **First click acts in windows in the back** | Buttons in a back window such as Video Cue act on the first click | Off |
| **Playback** | **File frame-rate conform (60 ↔ 59.94)** | Plays a 60.00 file 0.1% slower in a 59.94 program to remove the drop that happened about every 17 seconds (sound is matched too) | |
| | **Input thumbnail smoothness** | Only the small pictures on input tiles run at 6, 15 or 30 fps. Program, stream and recording always run at full speed | |
| | **Loop new video inputs** | The default Loop value for new videos | Off |
| | **Lighten unseen inputs** | Web pages that aren't visible anywhere at 5 fps, AI background removal on 1 frame in 6 | Off |
| **On-Air Safety** | **One tally rule** | Inputs in layers and MultiLayout boxes light red too | Off |
| | **Audio outputs follow the device clock** | Prevents sound drifting or breaking in long shows (up to ±0.5% resampling) | Off |
| | **Audio Unit plugins (experimental)** | Use AU effects ([Chapter 7](#audio-unit-plugins-experimental)) | Off |
| | **Turn on / off Do Not Disturb when HongMix opens / quits**, **Approve…** | [Chapter 11](#do-not-disturb) | |
| | **Show the pre-show check at launch**, **Test internet speed in the pre-show check** | [Chapter 11](#pre-show-check) | |

> **Recommended — production Mac**
> Turn on the **Backstage** crash safety net, turn on both Do Not Disturb options, keep the Safety defaults, and for long shows turn on **Audio outputs follow the device clock**.

### Appearance

| Setting | Description | Default |
|---|---|---|
| **Skin** | **Black & White**: a black-and-white screen with color only where it means something (Program red · Preview green), with glass-style top and bottom bars. **Default**: the older HongMix look (Output green · Preview orange) | Black & White |
| **Hardware look (raised buttons · mixer strips · transition panel)** | Console style. Off gives a flat look | |
| **Brushed-metal background** | A subtle texture on the hardware-look background | Off |
| **Program / Preview color only in the title bar (quiet gray outline)** | In the Black & White skin, colors only the title bar instead of the whole monitor | Off |
| **Input tiles: R chip only on inputs assigned to a Replay CAM, show a properties button** | A properties button in the tile header | Off |
| **Compact look** | Puts the top status row into the window background, makes audio channels smaller, and puts the transition tabs on one line | Off |
| **Modules layout (experimental)** | A quick-control column between the inputs and the Audio Mixer (Video Cue · Talent Cue · Scoreboard · Replay · PTZ). Add modules in **View › Modules** | Off |
| **Show the clock above the transition column** | The current time above the transition column | Off |

> **Use it when — compact look** you want to see more input tiles on one screen of a 13–14 inch laptop.

### Storage

![Settings › Storage](../screenshots/2.8.4/01-storage-en.png)

- **By type**: usage for recordings, the replay buffer (video recorded for replays during the show), incident records, and app caches (slide cache — images converted from PowerPoint and Keynote; browser cache — logins are kept; temporary files made by macOS). **Recalculate**, **Show in Finder**, **Clear now** or **Clear at next launch**.
- **Clear the replay buffer when HongMix quits**: saved clips and exported files are never deleted.
- **Automatic cleanup › Clean up old records automatically**: deletes incident records (black box snapshots and logs) and freeze reports, oldest first, once they pass **Keep for** or exceed **Max size**. It runs quietly 1 minute after you turn it on and every 6 hours after that, with no effect on the show. **Recording files are never deleted automatically.**
- **Move recordings to the Trash › Choose and move to Trash…**: moves the recordings you check in the list to the Trash (**Select older than 30 days**, **Deselect**). You can recover them until you empty the Trash, and a file being recorded right now can't be chosen.

![Move recordings to the Trash](../screenshots/2.8.4/02-recordings-en.png)

> **Tip** After an event, back up your recordings and then clean up here. Plenty of free disk space before the next show is what lets the recording safety features work properly.

### About

Version and build, credits, contact, and open-source **View notices**.

### Shortcuts

Press a key to attach a function. You can also set an input number or name and a value. Some functions, such as **NextPicture** / **PreviousPicture**, control Program (or Preview if there is none) when the input is left empty.

---

## 16. Troubleshooting and known limits

### FAQ

**The app won't open ("unidentified developer").**
In the Applications folder, right-click HongMix → **Open** → **Open** ([Chapter 1](#first-launch)).

**I can't see cameras or microphones.**
Allow HongMix in **System Settings › Privacy & Security › Camera / Microphone**, then click Refresh in **Add Input › Camera**. Plug capture devices directly into a USB 3 port.

**Screen capture is black or slow.**
Allow **Screen & System Audio Recording**, and relaunch HongMix if macOS asks.

**NDI sources don't appear.**
Allow **Local Network**. For another subnet, enter the device IP in **Settings › Network › Extra NDI discovery IPs**.

**The SRT picture breaks up or stutters.**
1. Look at RTT and loss in **⋯ Tools › Status Board / Black Box…** or in the SRT settings (double-click the tile).
2. Set Latency to at least 4 times RTT, the same on both sides. Use **Use Recommended**.
3. If it drops again, check the verdict in `~/Movies/HongMix/Incidents/incidents.txt` and `srt.txt`.

**The web remote, Companion or phone links won't connect.**
1. Is **Enable remote control** on in **Settings › Web server**? Press **Check all** to see which page is blocked.
2. Is **Allow** set to **Devices on the network**? **This Mac only** won't open from other devices, and **Links only** blocks the web remote and API from other devices.
3. Use the address exactly as given by the **Copy** button. It is `http`, not `https`.
4. Is the phone on the **same Wi-Fi** as the Mac? Mobile data, guest Wi-Fi and VPNs won't work.
5. If you entered addresses under **Only these IPs**, the phone's IP must be in the list.
6. Is the page's switch off? After making a **New link**, are you still using the old link?
7. Check the **Local Network** permission and the macOS firewall's incoming connections.

**Render is high or Drop keeps rising.**
- Lower **Input thumbnail smoothness** to 6 fps.
- For AI background removal at 59.94p, use **Fast**, and turn off AI upscaling you don't need.
- For files decoded on the CPU, use **Create Optimized Media (ProRes)**.
- Connect power and check the temperature in the Pre-show Check.
- Look at per-input fps and late frames in the **Statistics & Monitoring** window.
- If the display lag banner appears often, use **Mac Cleanup › Clean Up** ([Chapter 11](#mac-cleanup-and-system-health-banner)).

**The sound in the recording file is out of sync.**
Make sure you're on 2.8.9 or later. Record a Test Signal and compare the flash and the beep ([measurements in Chapter 9](#av-sync-measurements)). If the recording is right but it's off on the TV, the delay is in the TV or projector.

**Interlaced doesn't come out of DeckLink.**
Check that **Settings › Video › Scan** is **Interlaced (i)** and that the card supports that mode. If you set a custom per-output format, its p/i takes priority. Recordings and streams stay progressive by design.

**I can't change an output's frame rate.**
An output rate can only be program rate or lower. An output saved earlier with a higher rate turns on at the program rate.

**HongMix quit unexpectedly.**
On the next launch it points you to the crash report. To have it relaunch automatically from now on, turn on **Settings › General › Crash safety net › Backstage**.

**I closed an input by mistake.**
Bring it back with **Undo** at the top.

**Can I use a 60.00 fps file in a 59.94 program?**
Yes. Turn on **Settings › General › Playback › File frame-rate conform (60 ↔ 59.94)**.

**The API format string changed in 2.8.9 and my Companion buttons no longer match.**
2.9.0 restored the old notation (`1080p 50`). The new notation is in `formatLabel`.

### Known limits

Written honestly. Please check these before a show.

| Item | Details |
|---|---|
| File sync realignment | When the sound of a media file is realigned to the picture frame, a very short tick may be heard. It is planned to be fixed in the next version. |
| Not verified on real hardware | **Real DeckLink output and interlaced on a real screen**, **HyperDeck, Videohub and X-Touch** (tested only with simulators), **OMT senders**, and **HongMix Companion module packaging** have not been verified on real equipment or environments. Reports are welcome. |
| Long runs | Soak tests longer than 8 hours have not been done yet. For a long show, run it for a long time on the same Mac beforehand. |
| Interlaced | Applies only to DeckLink and NDI outputs. Recording, streaming and MultiView are progressive. NTSC 480i is NDI only. |
| Output rate | A per-output frame rate can't be higher than the program. Ratios that aren't whole numbers cause judder. |
| Auto recovery | Backstage, auto-resume and freeze detection are all off by default. Recording continues in a new file, and replay recording is not restarted. |
| Vertical canvas | Experimental. The input position edit box may not match the real picture. (Vertical **outputs** are a full feature.) |
| Remote Guests | Needs the external VDO.Ninja service and internet. |
| AI features | AI upscaling needs macOS 26 or later. AI background removal and slow motion use a lot of GPU. |
| Audio Unit | Experimental. No VST/VST3. Plugin delay is not compensated when switching to the original sound. |
| Notarization | Not notarized by Apple yet, so the first launch needs right-click → Open. |
| Compatibility with older versions | New 2.8.x settings (interlaced, per-output formats, Test Signal, scope cells and so on) are ignored by older versions or open as a default picture. Keep production Macs on the same version. |

---

## Appendix A. Field checklist

Print it and use it.

### Before the show (the day before to 30 minutes before)

- [ ] HongMix is the same version on every production Mac
- [ ] Power adapter connected, lid open, temperature normal (Pre-show Check)
- [ ] Check **Disk free** — at least twice the recording time, and APFS/exFAT for external SSDs
- [ ] Recording settings: folder, codec, **Backup recording** or **Continue on another disk when full**, **Test disk speed**
- [ ] Do Not Disturb on, automatic updates off (Broadcast Mac setup)
- [ ] **Settings › General › Crash safety net › Backstage** on (and auto-resume if unattended)
- [ ] A **Backup input** set for every live input
- [ ] SRT Latency ≥ RTT×4, the same on both sides
- [ ] Check lip sync and L/R on the recording, stream and venue monitors with the **Test Signal**
- [ ] Output formats: program format, scan (p/i) and per-output formats match the receiving equipment
- [ ] **Settings › Web server › Check all** all green → copy and send the links to the moderator, camera operators and audio
- [ ] Press every Companion, Stream Deck, MIDI and X-Touch button once
- [ ] **Pre-flight Check** all green (check the reason for any yellow)
- [ ] The Test Signal is not left in Program (no ⚠ TEST SIGNAL marker)

### During the show

- [ ] Keep an eye on **Render / Drop** at the top
- [ ] STREAM is red (connected) — if it blinks orange, check the Stream monitor
- [ ] The REC indicator and the estimated recording time left
- [ ] If the orange band (keyboard in another app) appears, click it right away to return
- [ ] If something goes wrong, don't panic: backup input, FTB, DUMP (if using delay)

### After the show

- [ ] Stop STREAM first, then REC (confirm in the dialog)
- [ ] Play the recording and check the start, middle and end, and copy it to a backup disk
- [ ] If there were incidents, keep the reports in `~/Movies/HongMix/Incidents` (**Status Board › Save Report…**)
- [ ] If you shared links externally, rotate the keys with **New link**
- [ ] Clean up the replay buffer and old recordings in **Settings › Storage**
- [ ] Confirm Do Not Disturb is off

---

## Appendix B. vMix feature map

A map for people who know vMix. "Close" means the same goal but a different way of doing it.

| vMix | HongMix | Notes |
|---|---|---|
| Preview / Output, Cut, Fade, Quick Play, T-Bar | Same | Shortcuts are the vMix default set too |
| Overlay 1–4 | **Overlays 1–8** | 8 channels |
| Stinger | Stinger | Media input + cut point |
| Inputs (Camera, Video, List, Image, Photos, PowerPoint, Colour, NDI, SRT, Web Browser, Audio, Desktop Capture) | Same | PowerPoint and Keynote without Office |
| Virtual Set | Virtual Set | |
| Multi View (layers of an input) | **Layers** tab, **MultiLayouts** | MultiLayouts adds scenes and animation |
| Multiview output | Several **MultiViews** | Scope and audio-meter cells |
| Title Designer / GT Titles | **Title** + title editor | Gallery and My Template |
| Data Sources | **Data Sources** | Excel, CSV, JSON, XML, Google Sheets, all-rows ticker |
| Audio Mixer, Buses A–G | Same + per-bus own level | Detailed EQ, noise reduction |
| Audio plugins (VST) | **Audio Unit** (experimental) | No VST |
| Recording, MultiCorder | **REC**, **MultiCorder** | Backup disk and continue-on-another-disk |
| Streaming (multiple destinations) | Several **STREAM** outputs + dual path | Vertical 9:16 simulcast, platform recommendations |
| External Output, Fullscreen | **EXTERNAL** (NDI, DeckLink), **DISPLAY** | Per-output formats, interlaced |
| Fill & Key | Fill & Key | DeckLink external key |
| Instant Replay | **Replay** (4 cameras) | AI slow motion, 9:16 export |
| vMix Call | **Remote Guests** (VDO.Ninja) | Close — external service, needs internet |
| Web Controller | **Web remote** | Desktop, iPad and phone layouts |
| Tally (web) | **/tally** | |
| Web API, TCP API | Same (8088 / 8099) | Use the Companion vMix module as is |
| Shortcuts | **Settings › Shortcuts** | |
| Triggers | Input settings › **Triggers** | |
| Scripting (VB.NET) | **Scripts** | Close — one API call per line + Sleep |
| PTZ | **PTZ** | VISCA and NDI, person tracking |
| Video Delay / Stream Delay | **Broadcast delay** + DUMP | Up to 6 hours |
| Colour correction, LUT | Color Adjust, LUT | |
| Chroma key | Chroma key + **AI background removal** | |
| Countdown, Clock | Countdown title, **Clock**, Test Signal countdown | |
| Lists / Playlist | **List**, **Video Cue** | Video Cue runs cues with GO/STOP/PANIC |
| (none) | Talent Cue, Teleprompter, Remote Studio, Rundown, Scheduler | Extra HongMix tools |
| (none) | Black-box incident log, auto recovery, freeze detection, pre-show and pre-flight checks | On-air safety |
| (none) | Multiple HyperDecks and Videohubs, X-Touch | Blackmagic and Mackie control |

---

## Appendix C. Requirements and credits

### Requirements

- An Apple Silicon Mac (M1 or later). Intel Macs are not supported.
- macOS 14 Sonoma or later. Live captions use the new engine on macOS 26 or later, and AI upscaling needs macOS 26 or later.
- NDI: nothing to install (the NDI 6 runtime is built in).
- Optional equipment: Blackmagic DeckLink / UltraStudio (Desktop Video driver), NDI equipment, Blackmagic HyperDeck and Videohub, Behringer X-Touch (Mackie Control), PTZ cameras (VISCA over IP or NDI PTZ), MIDI controllers, Stream Deck (Companion).

### Credits and license

- Made by Hong Seunghoon (홍승훈), Korea.
- Open-source components (FFmpeg, libsrt, the NDI runtime, Chromium and others) and their licenses: **Settings › About › View notices**, and [docs/THIRD-PARTY-NOTICES.txt](../THIRD-PARTY-NOTICES.txt).
- Feedback and bug reports: [github.com/HongMix/HongMix/issues](https://github.com/HongMix/HongMix/issues)

vMix is a trademark of StudioCoast Pty Ltd. HongMix is an independent project and is not affiliated with or endorsed by StudioCoast. NDI® is a registered trademark of Vizrt NDI AB; DeckLink, HyperDeck and Videohub are trademarks of Blackmagic Design Pty Ltd; and X-Touch is a trademark of Behringer.
