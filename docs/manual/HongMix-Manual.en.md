# HongMix 2.6.6 User Manual

HongMix is a live production switcher for Apple Silicon Macs. Its layout, keyboard shortcuts and remote API follow vMix, so vMix operators, Bitfocus Companion and Stream Deck setups feel at home.

> Korean version: [HongMix-Manual.ko.md](HongMix-Manual.ko.md)

## Contents

1. [Install](#1-install)
2. [Screen tour](#2-screen-tour)
3. [Adding inputs](#3-adding-inputs)
4. [Switching](#4-switching)
5. [Overlays 1–8](#5-overlays-18)
6. [Input settings](#6-input-settings)
7. [Audio Mixer](#7-audio-mixer)
8. [Titles](#8-titles)
9. [Outputs](#9-outputs)
10. [Replay and live captions](#10-replay-and-live-captions)
11. [Broadcast safety](#11-broadcast-safety)
12. [Web remote and tally](#12-web-remote-and-tally)
13. [Companion, Stream Deck and API](#13-companion-stream-deck-and-api)
14. [General settings](#14-general-settings)
15. [Troubleshooting and FAQ](#15-troubleshooting-and-faq)
16. [System requirements and credits](#16-system-requirements-and-credits)

---

## 1. Install

Everything basic (FFmpeg, SRT, the NDI runtime and the Chromium web engine) is inside the app. Optional OMT input and DeckLink hardware need the extra installs below.

### Option A: PKG installer (recommended)

1. Double-click **HongMix-2.6.6.pkg**.
2. If macOS says the file is from an **unidentified developer**, right-click the file and choose **Open**, then **Open** again. (Alternatively: **System Settings › Privacy & Security**, then **Open Anyway**.)
3. Click **Continue**, then **Install**. HongMix is installed in **Applications**.

### Option B: DMG

1. Open **HongMix-2.6.6.dmg**.
2. Drag **HongMix** into the **Applications** folder.

### First launch

HongMix is not notarized by Apple yet, so macOS asks once.

1. In **Applications**, right-click **HongMix** and choose **Open**.
2. Click **Open** in the warning. Later launches open normally.

### Permissions

macOS asks for these the first time a feature needs them. If you clicked **Don't Allow** by mistake, change it in **System Settings › Privacy & Security**.

| Permission | Needed for |
|---|---|
| Camera | Camera and capture-card inputs |
| Microphone | Microphone and audio inputs, capture-card audio |
| Screen & System Audio Recording | Desktop and window capture inputs only |
| Local Network | Finding NDI and OMT sources, remote control and Companion |
| Speech Recognition | Live captions (only when you start them) |

### Extra installs and setup

| You want to use | What to do | Otherwise |
|---|---|---|
| Basic cameras, SRT/RTMP, NDI, Browser, recording and streaming | Nothing | — |
| **OMT input** | Install the two OMT libraries ([OMT](#omt)) and allow Local Network | OMT reports that `libomt` was not found |
| **Blackmagic DeckLink** | Install Blackmagic **Desktop Video** | No DeckLink device appears |
| **Companion / Stream Deck** | Remote control on; allow **Devices on the network**. The existing vMix module needs no install | No connection; **Links only** blocks it |
| **HongMix Companion module** | Companion 5.1+, Node.js 22 and a locally built package ([chapter 13](#bitfocus-companion--stream-deck)); this path is **not yet verified by us** | Use the vMix module |
| Protected web links | Remote control on; choose **Links only** if only Talent, Video Cue and Mixer links should open | Links do not open |
| Desktop Capture | Screen & System Audio Recording, then restart HongMix | Permission warning |
| Google Sheets data source | Share as **Anyone with the link** | HTTP 401/403 |

---

## 2. Screen tour

![HongMix main switcher window](images/en-01-main.png)

The main window follows the vMix layout.

| Area | What it does |
|---|---|
| **PREVIEW** (left monitor) | What goes on air next. Prepare the next shot here. |
| **PROGRAM** (right monitor) | What is on air now, the picture that is streamed, recorded and sent out. |
| **Transition column** (between the monitors) | **Quick Play**, **CUT**, four transition buttons, **OVERLAY 1–8**, Stinger buttons, **T-bar** and **FTB**. |
| **Input tiles** (below) | One tile per input. Click a tile to put it in Preview. |
| **Audio Mixer** (right) | Master, buses and one strip per input with audio. |
| **Bottom bar** | **Add Input**, **REC**, **EXTERNAL**, **STREAM**, **DISPLAY**, **Replay**, **Scopes**, **PTZ**, the Audio Mixer toggle, **Tools**, and Statistics. |
| **Top status** | **FPS**, **Render**, **Max**, **Drop**, the **Do Not Disturb** button, and live/recording indicators. |

Notes:
- The default skin is **Black & White**: PROGRAM is red, PREVIEW is green, and color is used only where it means something. The classic look (**Default**: Output green, Preview orange, buttons labeled Record / External / Stream / Display) can be chosen in **Settings › General › Appearance › Skin**.
- **Render** is the time needed to draw one frame. It is fine while it stays below the frame time (about 16.7 ms at 59.94p). **Drop** counts dropped output frames.
- Under each monitor, video inputs show a playback bar: restart, play/pause, position bar (click or drag to seek) and time. Right-click the bar for **Mark In** / **Mark Out**. Click the time to switch between elapsed and remaining; it turns red in the last 10 seconds.

### Input tile controls

| Control | Action |
|---|---|
| Click the picture | Put the input in Preview |
| Double-click | Open the input's settings (for a stream input: its connection settings) |
| Right-click the title | Fold / unfold the tile; more options in the menu |
| Drag | Reorder |
| **×** | Ask before closing the input (press **Undo** at the top to restore it). Choose **Don't ask again**, or turn the question back on in **Settings › General › Safety**. |
| ⏮ / ▶ ❚❚ | Restart, play / pause (media inputs) |
| **Cut** | Send this input straight to Program |
| **Loop** | Loop playback on/off |
| Monitor icon | Show the input in its own window |
| Speaker | Mute / unmute the input |
| **1–8** | Put the input on overlay 1–8, or take it off |

Turn on **Tile buttons on hover only** with the cursor icon beside **Expand tile** in the Inputs header, or from a tile's right-click menu. Tiles then show only picture and name until the pointer is over them; mute and loop remain visible as small badges. The option is off by default.

### Bottom bar **Tools** menu

**MultiCorder** start/stop and settings, **All Outputs…**, **Overlay Settings…**, **Rundown / Cue Sheet**, **Scheduler…**, **Captions…**, **Pre-flight Check…**, **Status Board / Black Box…**, **Save Snapshot**.

---

## 3. Adding inputs

Open the Add Input window with **Add Input** in the bottom bar or **⌘I**. Choose a category on the left, fill in the options on the right, and click **OK**. Category names are shown in English in both languages.

### Camera or capture card

![Add Input, camera settings](images/en-02-add-camera.png)

1. Click **Add Input** and choose **Camera**.
2. Pick the device. Built-in cameras and HDMI/SDI → USB/Thunderbolt capture devices (UltraStudio, Magewell, Elgato …) are listed. If a device is missing, click the refresh button.
3. Choose **Format (resolution · frame rate)**. **Auto** matches the program frame rate; or pick an exact mode the device offers.
4. Choose the **Audio Device**, or leave **Automatically match camera and audio** on.
5. Click **OK**. If macOS asks for camera or microphone access, click **Allow**.

If you see "Camera permission denied", allow HongMix in **System Settings › Privacy & Security › Camera**.

### Video, image and audio files

The quickest way is to drag files from the Finder:

1. Drag one or more video files, images, a photo folder or a PDF onto the input area. Each becomes a new input.
2. Hold **Option** while dropping several videos to make one **List** input that plays them in order.
3. Hold **Command** and drop a file on an existing tile to replace its file (you are asked to confirm).

Or use Add Input:

- **Video**: one file per input. Options: **Loop**, Auto Play, Auto Pause, Auto Restart, hardware decoding (VideoToolbox).
- **List**: select several files; they play from top to bottom in one input. Manage them later in the input's **List** tab (add, remove, reorder, shuffle, double-click to play an item, loop the list).
- **Image**: PNG (with transparency), JPG and others. Transparent PNGs work well as logos on overlays.
- **Photos**, **PDF and PowerPoint Slides**: add PDF, PPT, PPTX, Keynote or ODP files directly. HongMix converts presentation files with macOS Quick Look, so Office or Keynote is not required. Hidden slides are skipped; animations and transitions are not kept. Use the controls below Preview / Program, the **‹ n / N ›** strip on the input tile, the web remote, or **NextPicture** / **PreviousPicture** shortcuts. Leave the shortcut **Input** empty to control Program, falling back to Preview.

Supported formats include MP4, MOV (including ProRes 4444 with alpha), MXF, TS, MKV, AVI, MP3 and WAV. A file extension alone does not guarantee that every codec inside it is supported. New video inputs start with **Loop** off (change the default in **Settings › General › Playback › Loop new video inputs**).

### SRT, RTMP and other stream inputs

![SRT input settings with the recent and saved list](images/en-03-srt-input.png)

1. Click **Add Input** and choose **Stream / SRT**.
2. Choose the type: **SRT (Caller)**, **SRT (Listener)**, **SRT (Rendezvous)**, **RTMP (Server)** to receive a push, **RTMP / HLS / HTTP (URL)**, RTSP over UDP/TCP, or Transport Stream over UDP/TCP.
3. For SRT, fill in host, port, **Latency**, and if used the passphrase and Stream ID. Example: a field encoder connects as caller to `srt://192.0.2.10:9000`, so HongMix is the listener on port 9000.
4. Click **OK**.

**Recent and saved SRT**: the top of the SRT settings lists the last SRT connections you used. Click an entry to fill in the fields. Click **Save to List…** (or right-click an entry) to keep a connection under a name.

**Latency advice**: use the same latency as the other side, roughly 4× the round-trip time (ping) or more. While the input is connected, the settings show RTT, loss, recently dropped packets and a recommended latency. Click **Use Recommended** to apply it.

**Edit later**: double-click a stream input's tile to open its connection settings directly (address, port, mode, latency, passphrase).

### NDI

1. Click **Add Input** and choose **NDI / Desktop Capture**.
2. NDI sources on the network are found automatically. Click refresh if needed, or type a name manually (for example `MACHINE (Source)`).
3. Optionally turn on **Low Bandwidth**.
4. Sources on another subnet: add their IPs in **Settings › Network › Extra NDI discovery IPs**.

### Desktop and window capture

1. Click **Add Input** and choose **NDI / Desktop Capture**, then **Desktop Capture**.
2. Pick a display or a window. Options: **Capture audio** (a window captures only that app's sound; a display captures all Mac sound except HongMix), **Show cursor**, frame rate.
3. The first time, allow **Screen & System Audio Recording** in System Settings.

### Web browser

1. Click **Add Input** and choose **Web Browser**, then enter the address.
2. The built-in Chromium engine is used. Turn on **Transparent background** for pages without a background color to get alpha.
3. You can click and type into the page directly on a monitor. Press **Esc** or click elsewhere to return to the switcher shortcuts.

### Title

Click **Add Input** and choose **Title** to see all templates with a live preview (see [chapter 8](#8-titles)).

### Color

Click **Add Input** and choose **Colour**: SMPTE color bars, black, white, **Transparent**, or a custom color with opacity. A transparent color input is the usual base for split screens built with Layers.

### Audio only

Click **Add Input** and choose **Audio Input**, then select the device (microphone, audio interface).

**Channels:** choose a stereo pair (**1/2**, **3/4** … **13/14**) or one channel as mono (it plays on left and right). For example, take only the master of a USB mixer on 13/14. With an interface of more than two channels, **Every channel as its own input** adds all of them at once: **n × stereo** (1/2, 3/4, 5/6; an odd last channel becomes mono) or **n × mono**. Each pair or channel is its own strip with its own fader, plugins, buses and mute, named "Interface 3/4". The interface is opened only once and shared; an interface at 44.1 or 96 kHz is converted to 48 kHz. API: `SetAudioChannels` (Input=…, Value=13/14, 5 or 1/2).

### Virtual input

A virtual input shows the same picture as another input without decoding it again. Its position, crop and layers are its own; playback and sound follow the original.

1. Right-click the input tile.
2. Choose **Create Virtual Input**.

### Clock

**Add Input › Clock** adds a clock for a MultiView or a monitor: the time, a countdown (from a duration or to a time of day; past zero it counts the overtime with a +), count up or a stopwatch. Choose large digits or a **studio clock** (a ring of 60 second dots), 24 hours or AM/PM (it starts like your Mac), seconds, color (red by default), font, size (75% of the picture by default), black or transparent background, and the date in a notation of your choice. Start / Stop / Reset are in its settings and in the API (`ClockStart`, `ClockStop`, `ClockReset`).

A clock is **never on air** by default: it can't go to Preview, Program, an overlay or a layer, but shows in a MultiView and on monitor outputs. Any input can be set like that in **Input settings › General › Never on air**.

### Test Signal (2.8.8)

**Add Input › Test Signal** is a test card made inside the app (no file), at the canvas resolution and frame rate. Everything is on one screen:

- **Pattern**: SMPTE color bars 75% / 100%, grayscale or black. The bottom 30% is a black band holding the sweep track (0, 25, 50, 75 and 100% marks, green at the ends).
- **Sync**: **Sweep + flash** (default): a white bar runs left ↔ right (round trip 1, 2 or 4 s). On the frame it touches the left end, **only the left channel** beeps, the L box lights green and the frame flashes white; the right end does the same for R. **Sweep only** has no flash. **Flash only** gives one white frame and a beep every second (alternate L / R, both, L only or R only).
- Each beep starts on the **first sample** of its frame and lasts one frame. Picture and sound are made from the same frame number, so the time between flash and beep wherever you receive it (recording, stream, monitor) is that path's A/V sync error.
- **Audio**: sync beeps, continuous tone or off. L and R each on/off, frequency (400 Hz–2 kHz) and level (default −20 dBFS). The L / R box lights green on the frames that channel sounds, so you can see and hear whether the channels are swapped.
- **Countdown**: set a length in seconds; the middle box counts mm:ss:ff down one frame at a time. When it ends: loop, hold at 0, black, or cut to another input (only while this input is on Program, once; **Restart** arms it again).
- **On-screen info**: timecode (TC, time of day or elapsed time), frame number, input name · resolution · fps, and one line of your own text — each on or off, at the top, center, bottom left or bottom right.
- The frame number follows the output frame clock: if the output skips a frame, the number skips too, so a drop shows on screen.
- **Safety**: a TEST badge on the input tile; on Program it turns into a red **⚠ TEST SIGNAL**, also on the MultiView's Program cell. Unused, it costs nothing. It is saved as a color-bars input, so older versions open it as SMPTE bars.
- API: `AddInput&Value=TestSignal` (or `TestSignal|{"countdown":true,"seconds":30}` as JSON), `Restart&Input=n`.

### OMT

HongMix does not bundle the OMT libraries. Install the official v1.0.0.19 binaries once in Terminal:

```bash
cd ~/Downloads && curl -fL -o omt.zip https://github.com/openmediatransport/libomtnet/releases/download/v1.0.0.19/OpenMediaTransport.Binaries.Release.v1.0.0.19.zip
echo "c62460174499dabe703e3e57372daf5f1dd95f890355d11e30052b9ed35bdac4  omt.zip" | shasum -a 256 -c -
unzip -q omt.zip 'Libraries/MacOS/*' -d omt
sudo mkdir -p /usr/local/lib && sudo cp omt/Libraries/MacOS/libomt.dylib omt/Libraries/MacOS/libvmx.dylib /usr/local/lib/
```

The checksum command must print `omt.zip: OK`; otherwise stop. At `Password:`, enter your Mac login password (nothing appears while typing). Quit HongMix with ⌘Q and reopen it, then **Add Input › OMT › Refresh**. On the first search, allow Local Network; if previously denied, enable HongMix in **System Settings › Privacy & Security › Local Network**. You can enter `omt://sender-IP:6400` manually. OMT uses TCP 6400–6600 and Bonjour UDP 5353. Keep both libraries in the same folder. To uninstall:

```bash
sudo rm /usr/local/lib/libomt.dylib /usr/local/lib/libvmx.dylib
```

The install steps were verified on the operator's Apple Silicon Mac. A real OMT sender was not tested for this release.

### Video Cue and MultiLayouts

- **Video Cue**: build a cue list and run it with **GO**, **STOP** and **PANIC**. Set fades, route the cue output to monitors, and choose a background or test card. Its audio follows Program like any other input.
  - **Cue lists** are tabs above the list (**+** = new, right-click = rename / save as file / delete; the folder key opens a saved list, for example from another production — the media files stay where they are). GO plays from the list shown; a cue from another list keeps playing until it ends or you press STOP.
  - **Groups**: **Add group**, then drag cues onto the group or right-click a cue › **New group with this cue**. With **Play through** one GO (or the group's ▶) plays its cues one after another; the last one follows its own end action.
  - **Drag and drop** files or a folder from Finder onto a cue (they go before it) or onto a group; drag cues to reorder them.
  - The **▶** key of the playing cue becomes **⏸** (pause / play). The **↗ ↘** chip in each row sets the fade in and fade out.
  - **When it goes to Program / When it leaves Program** above the list set every cue at once (start the next cue; do nothing, pause and play on when back, or stop and get the next cue ready). A cue can still differ in its own settings.
  - Media is checked in a separate process. **GO never waits** for that check. An unusable cue beeps and stays put when the operator presses GO; automatic play-through skips it. Still images are not probed.
  - An older HongMix opening a project with several cue lists sees only the list that was shown; if it saves, the other lists and the groups are gone. Keep every Mac on the same version.
- **MultiLayout**: arrange up to eight source boxes, save scenes and change scenes with fly-in, grow or fade effects and optional rounded corners. Drag an input from the list onto the required box. **Animate when going on air** is off by default, so CUT stays instant.

Both have their own windows and can also be added through the API with `AddInput Value=VideoCue` or `AddInput Value=MultiLayout`. Projects containing either input require HongMix 2.4.3 or newer and do not open in 2.4.1 or older.

Open them with the **Video Cue** and **MultiLayouts** buttons in the bottom bar.

#### Video Cue: cue settings, outputs and remote

- **Add Input › Video Cue** makes the first Video Cue input; every Video Cue input is one output (**+** under **Outputs**, for example one for Program and one for a stage screen). Per output: **Screen** (full screen on a display, **Identify monitors**), **Test card** (colour bars on this output only), delete (asks first; the last output stays).
- Click a cue to set it on the right: the outputs it shows on (keys **1**, **2**, … with more than one output), **Name**, **In** / **Out** (Out 0 = end of file), **Show for** for stills (0 = until the next GO), **Fade in** / **Fade out**, **At the end** (hold last frame, go to black, loop or start the next cue), the picture (**Fit**, **Fill (crop)**, **Stretch**, zoom, pan) and **Crop %**. Picture changes on a playing cue apply at once; in, out and fade changes from the next GO. Number fields can be dragged left or right (higher up = bigger steps).
- **Frame per output**: the dotted square next to an output › **Choose frame… (transparent PNG)**. HongMix finds the transparent opening and scales the media into it; **Media fills the whole picture** lays the frame over it instead. PANIC and the test card hide the frame.
- **Background** (above the list): what shows when no cue plays — nothing (the HongMix logo), a colour, a still or a silent looping video.
- **Remote link (browser)**: a link for a phone or tablet on the same network with the playing cue, time left, the list and **GO**, **STOP**, **◀ / ▶** and **PANIC** (asks first). It has its own key (**New link** stops the old one) and needs **Settings › Network › Remote control**.
- API: see [docs/FUNCTIONS.md](../FUNCTIONS.md); `VideoCueFrame` (Value = output,path or output,none) sets a frame.

#### MultiLayouts: editing and going on air

- **New MultiLayout** starts with four scenes (side by side, full, PIP, quad). Drag boxes to move, corners to resize; they snap to each other and the edges. The layout bar has ready-made layouts and your own (**Save as my layout**).
- Per box: border, rounded corners, zoom, pan, crop and visible in this scene. **Apply this box's look to all boxes** copies the look, not the inputs. In a **Fill** box the **Move picture** grip slides the picture inside the box.
- Per scene: **Fly in**, **Grow**, **Fade** or **Cut** with a duration, and the crossfade time when a box changes input.
- Clicking a scene only prepares it (nothing changes on air); **▶** or **TAKE** (Enter) puts it on air. Keys **1–9** choose a scene, **← / →** the previous / next.
- With **Animate when going on air**, the box with the camera that was on Program starts full screen and moves into the layout (and back when you switch away); with **AUTO** it takes the transition time.
- Scene buttons also appear on the MultiLayout tile and under Preview / Program. **Background** can be a colour, still, input or **None (transparent)** (to use the MultiLayout as an overlay or layer); a **Foreground** PNG goes on top.

### Other categories

**Virtual Set** (presenter in a set with a foreground image) and **Instant Replay** are also in Add Input.

### Signal loss and backup

For live inputs (SRT, NDI, camera), open the input's settings, **General** tab, **Signal Loss / Failover**: choose the picture to show when the signal is lost and a **Backup input**. If the input drops while on air, HongMix switches to the backup and returns when the signal comes back.

---

## 4. Switching

The basic idea: prepare in **PREVIEW**, then send to **PROGRAM**.

### Basic steps

1. Click an input tile. It appears in PREVIEW.
2. Click **CUT** (or press **Space**) for an instant switch, or a transition button for an effect.
3. The old Program input moves to Preview, so pressing CUT again switches back.

### Transition column

| Control | Action |
|---|---|
| Transition tabs | Select the slot used by **AUTO** and the T-bar; right-click to change its effect. **⌥1–4** still run a slot directly. |
| Effect and duration | Choose the selected slot's effect and set 0–5 seconds with the slider. |
| **CUT** | Instant switch from Preview to Program. |
| **AUTO** | Switch with the selected effect and duration, shown on the second line. |
| **Quick Play** | Runs transition 1 (a 0.5 s fade by default). Shortcut **Return**. |
| Horizontal **T-bar** | Push right for a manual switch with the selected transition. |
| **OVERLAY 1–8** | Round keys toggle each overlay channel (see [chapter 5](#5-overlays-18)). |
| Stinger | Choose a media input and cut point, then run it. The clip always plays once, even if Loop is enabled, and clears at its real end. API: `SetStinger Input=… Value=cut-point-ms`. |
| **FTB** | Fade To Black (audio fades too). Press again to come back. |

### Keyboard shortcuts

| Key | Action |
|---|---|
| Space | Cut |
| Return | Quick Play |
| 1 – 9 | Input 1–9 to Preview |
| ⌘1 – ⌘9 | Input 1–9 straight to Program (Cut) |
| ⌥1 – ⌥4 | Transition buttons 1–4 |
| ⇧⌘B | FTB |
| ⌘I | Add Input |
| ⌘N / ⌘O / ⌘S | New / Open / Save project (autosaves every 5 s) |
| ⌘W | Close the current tool window or sheet (never the switcher or the Display output) |

Change any shortcut in **Settings › Shortcuts** (a vMix default set is included).

---

## 5. Overlays 1–8

Overlays put an input on top of Program, for example a lower third, a logo or a picture-in-picture. There are eight overlay channels.

### Put an input on an overlay

1. On the input's tile, click a number **1–8**.
2. The input fades onto Program on that channel. A lit number means that channel is on air with this input.
3. Click the same number again to take it off.

### OVERLAY 1–8 in the transition column

Each button puts the input you last assigned to that channel back on, or takes it off. Assign an input first with the tile buttons.

### Overlay settings

**Tools › Overlay Settings…** sets the effect, duration and picture-in-picture position for each channel, and the Stinger settings.

---

## 6. Input settings

Double-click an input tile (or use the ⚙ menu, **Properties…**) to open its settings. Tabs: **General**, **Color Adjust**, **Key / Fill & Key**, **Position**, **Layers**, **Audio Settings**, and depending on the input **Playback**, **List**, **Triggers** and **PTZ**. A live preview sits beside Color Adjust, Key, Playback and List, and the Program-matching position/layer editor stays fixed on the right while the controls scroll on the left.

### Position

![Position editor](images/en-04-position.png)

Edit position directly on the picture:

- Drag inside the box to move it. Drag the yellow corners to resize.
- Drag the orange edge handles to crop. **Option**-drag slides the visible part inside the crop.
- The gray margin around the frame keeps boxes and handles reachable even when they are outside the frame.

Enter exact values:

1. Type a number in any field; it applies as you type. Values are in output pixels.
2. Use **−** / **+** next to the field, or the arrow keys: **↑↓** = one step, **⇧+↑↓** = ten steps.
3. Set **Opacity** and **Rotation** the same way.

Other controls: **Fit** (keep the whole source), **Fill** (cover the frame, cropping the edges), **Stretch** (fill without keeping the aspect ratio), separate X/Y zoom for wide LED walls, **Center**, **Fit to Screen**, and **Reset Position**.

The project **canvas size and frame rate** can be chosen separately in Video settings. Frame rate accepts 1–120 fps and the canvas is capped at the pixel count of UHD. Vertical 9:16 canvases are marked experimental. Output windows, displays and other outputs can be rotated or mirrored independently.

**Frame-rate labels (2.8.9)**: HongMix writes rates as 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 everywhere (never 23.98). The scan letter goes with the resolution: 1080p23.976, 1080i59.94, 720p50. The Settings menu adds a short note: 23.976 (24p NTSC · film), 24 (exact 24p), 25 and 50 (PAL), 29.97 and 59.94 (NTSC), 30 and 60 (exact).

**Scan p / i (2.8.9)**: **Video settings › Scan** chooses progressive (default) or interlaced. Interlaced is offered at 1080i50, 1080i59.94, 1080i60, PAL 576i50 and NTSC 480i59.94 (NDI only). The frame rate above is the field rate (1080i50 = 50 fields = 25 frames per second).
- HongMix renders progressive at the field rate; only the **DeckLink and NDI outputs** weave two consecutive frames into one interlaced frame, upper field first (DeckLink HD/PAL; NDI always, by its interleaved convention, 480i included). DeckLink uses the device's interlaced mode (for example 1080i50); NDI frames carry the interleaved flag.
- Recording, streams, the MultiView and display monitors stay progressive at the same rate (50p for a 1080i50 setting).
- Countdown, Test Signal and replay stay frame-exact at the field rate.
- It can't be changed while outputs run. It is saved in the project; older versions ignore it and open the project as progressive.

**Per-output format (2.8.9)**: in an NDI or DeckLink output's settings, **Output format** is **Same as program** (default, as before) or **Custom**. Custom sets the resolution, p/i and frame rate (with notes) for that output and shows the result underneath, e.g. "1080i50 · converted from program 1080p50 · no frames lost".
- Scaling runs on the GPU. Rates can't exceed the program's; frames are dropped: integer ratios (59.94→29.97, 50→25) are clean, other ratios and conversions between NTSC (÷1.001) and exact rates show a yellow judder warning.
- DeckLink menus list only the modes the card supports (NTSC 486-line SDI excluded). Interlaced fields are woven per output. The sound follows each output frame.
- Recording and streams keep their existing resolution and (half) frame-rate settings.
- With every output on Same as program, there is no extra work. Older versions ignore the new keys and send the program format.

**A/V sync (2.8.9)**: media-file sound is mixed in step with the frame on screen (after a start, cut, fade or pause too), and Test Signal beeps come out on their own frame. Measured in recordings: within ±6 ms at every rate from 23.976 to 59.94 (2.8.8: files up to ±1 frame, Test Signal +170–230 ms).

**AI Upscaling**: enlarges low-resolution sources with Apple's real-time super-resolution model on Apple Silicon with macOS 26 or later. It waits ("Starts when the input is on air or in Preview") until the input is in Program, Preview or an on-air layer, so it does not use the GPU for inputs that are not shown.

### Layers (split screens and picture-in-picture)

![Layers editor with presets](images/en-05-layers.png)

Build a 4-split screen:

1. Click **Add Input**, choose **Colour**, then **Transparent** (or a background color).
2. Open that input's settings and choose the **Layers** tab.
3. Click **Apply Template** and choose a layout: 2-split, 3-split, 4-split (2×2), 9-split (3×3), 16-split, 1+3, 1+5, PIP and more.
4. Choose an input for each box, or click **Auto-assign Inputs** to fill empty boxes with inputs 1, 2, 3 … in order.
5. Set **Fit** / **Fill**, **Gap** and **Border**.
6. Fine-tune by dragging boxes in the preview, then send this input to Program or an overlay.

Editing layers:

- **Select several**: **⇧**-click layers or press **⌘A**. Then align (left, right, top, bottom edges, horizontal or vertical centers), **Space Evenly Across** / **Space Evenly Down**, or **Same Size** (width only, height only, or both), aligned to the frame, the selected boxes or the first selected box.
- **Snap**: moving layers snap to the frame and to the edges and centers of other visible layers.
- **Crop**: switch to Crop mode, or use the edge handles and per-edge sliders. Cropping a rotated layer moves that edge of its box like an unrotated layer.
- **Fit in Frame**, **Center**, **Source Aspect**, **Full Screen**, **Copy Position** / **Paste**, **Lock**, **Opacity**, **Rotation**.
- **Trim Transparent Background**: removes empty transparent margins around title and PNG layers, so Fill uses the visible graphic. Sources it cannot work on show the reason inline.
- **Presets**: click **Save Current Placement as Preset…** to store position, size, crop, rotation, opacity, border and Fit/Fill (not the source input). Apply a preset to any layer in any project.
- **Undo** (⌘Z) undoes the last change.

### Color Adjust

Three compact blocks, each row with a slider, a number field (↑↓ one step, ⇧↑↓ ten) and a reset arrow:

- **Light:** Exposure (stops, −3 to +3), Contrast, Highlights, Shadows and Blacks (−100 to +100). Highlights, Shadows and Blacks only move that brightness range and keep the colour.
- **Color:** Temperature (+ warmer, − cooler), Tint (+ magenta, − green), Saturation and Hue.
- **Lift / Gamma / Gain:** R, G and B per row for shadows, midtones and highlights. **Reset All** puts every colour setting back.

Also **LUT** (3D `.cube` file, strength 0–100 %) to convert Log cameras (S-Log3, V-Log, C-Log …) to Rec.709 or apply a look. Processing runs on the GPU.

### Key

**Key / Fill & Key**: chroma key, alpha handling, and **AI background removal**, which keeps people without a green screen. Choose a transparent, blurred or image background and Fast, Balanced or Accurate quality. Fast is recommended for 59.94p. Always test with the real camera and lighting before air.

For chroma key, **Mode › Advanced** adds matte, edge, despill, choke and soft-edge controls; Classic remains the default. Each input costs GPU only while its key is on. At 1080p59.94, testing stayed within one frame with up to four keyed HD sources or two keyed 4K sources. Four keyed 4K sources took 21–22 ms, over the 16.7 ms frame time, so use no more than four HD or two 4K keyed sources for a 59.94p show. A project opened in 2.6.2 or earlier falls back to the classic key with the same key color.

### Triggers

Run functions automatically when the input goes to or leaves Program, goes to or leaves an overlay, finishes playing, or when a countdown reaches 0. Example: when the opener ends, Fade to Camera 1. Choose "This input" to target the input itself, add a delay in ms, and press ▶ to test.

### PTZ

For live inputs, the **PTZ** tab sets the camera's IP and presets. The **PTZ** button in the bottom bar opens a control window: **1–9** select a camera, **W/A/S/D** pan/tilt, **Q/E** zoom, **Z/X** focus, **F** autofocus, plus the preset keys shown in the window. Movement stops when you release a key or the window loses focus.

### Categories

Assign an input to a color category from its ⚙ menu (**Category**). The color tabs left of the input tiles filter by category; right-click a tab to rename it; the magnifier searches by name or number.

---

## 7. Audio Mixer

Show or hide the mixer with the slider button in the bottom bar. Use its window button to move the Audio Mixer into a separate window; close that window to return it to the main switcher.

### What is shown

- **Master** and the buses in use are always shown. Click **+ Bus** to add buses A–G.
- Media inputs show their strip as soon as an audio track is detected. Inputs without audio stay hidden. Live inputs appear when audio arrives.
- The waveform button beside the mixer title shows/hides the level meters. The arrow folds/unfolds all input strips. Per input: **Audio Settings › Visible in Mixer**.

### Per channel

| Control | Action |
|---|---|
| Fader | Volume |
| Mute | Audio off/on (also the speaker button on the tile) |
| **M**, **A**, **B** … | Send to Master and buses |
| **Solo** (headphones) | Listen to this channel alone in the headphones |
| **→** (**Audio Auto**) | Audio on only while the video is in Program |
| ⚙ | Audio settings: EQ, compressor, gate, delay, channel mode, auto ducking |

The grid icon opens the **Audio Bus Manager** (every input × every bus on one screen). Set the headphone volume and click **Monitor** to listen on the Mac's default output; with Solo on you hear the Solo signal.

### Plugins (Noise reduction, Gate, EQ, Compressor)

Input strips offer **Noise reduction**, **Gate**, **EQ** and **Compressor** under **FX ▾**. Noise reduction (3–24 dB) learns steady hiss, hum and fan noise without adding delay; it is available on inputs only, never on a bus or Master. Bus and Master strips offer Gate, EQ and Compressor, applied to that mix before its fader. The slider button opens each plugin's settings. API: `PluginOn` / `PluginOff` / `PluginOnOff` (Input=… Value=denoise or eq, or Value=A,comp / Master,gate), `SetPlugin` (Value=denoise,amount,12 · [bus,]eq,low,-3 · comp,threshold,-20 · comp,ratio,4 · gate,threshold,-50).

### Own level per bus

With buses in use, **M | A | B …** appears at the top of the mixer. **M** (default): the input faders are the channel faders, as always. Choose a bus with these buttons or by clicking its name on the bus strip, for example **A**: every input fader now sets that input's level **into bus A only**, and the strip title shows **→A**. Master is not touched, so you can turn the music down for an IEM or a stream mix while it stays the same on air. Only the inputs on that bus are shown, and the strips take the bus colour, so you always see which mix you are on. Click **M**, the **Master** name or an empty part of the mixer to return to all channels.

**Name and colour:** double-click or right-click a bus strip to give it a name (for example "IEM drums") and a colour. The letter stays on the strip (**A**) so routing and the API stay clear. API: `SetBusName` (Value=bus,name), `SetBusColor` (Value=bus,#RRGGBB).

Per input and bus, the button under the fader chooses:

- **Follows fader** (default): bus level × the channel fader, so turning the channel down also turns it down on this bus.
- **Own level**: independent of the channel fader (Mute and Audio Auto still apply).

The levels are saved with the input. API: `SetBusSend` (Input, Value=bus,0–100), `SetBusSendFollow` / `SetBusSendOwn` (Input, Value=bus).

**Auto ducking** (input ⚙ › Audio Settings): on the presenter mic, enable "lower the others when this input speaks"; on music, enable "lower this input". Defaults: amount −15 dB, threshold −38 dB, release 0.9 s.

### Share the mixer with a sound engineer

In the separate Audio Mixer window, click **Share link**. The link opens on a phone, tablet or laptop on the same network and shows only the mixer: a fader, meter, **M** (mute), **S** (solo) and bus keys per input, and the Master and bus faders. The input on Program has a red outline.

The link has its own secret key and controls the audio mixer only. **New link** makes a new key; the old link stops working. Remote control must be on (**Settings › Network › Remote control**).

---

## 8. Titles

### Add a title

1. Click **Add Input** and choose **Title**.
2. Pick a template from the gallery (lower thirds, full screen, LIVE/social/logo, countdown, clock, scoreboard, tickers and more). Your own designs are marked with ★.
3. Click **OK**, then put the title on an overlay with the tile's **1–8** buttons.

### Edit text and design

1. Open the input's ⚙ menu and choose **Edit Title…**.
2. Type the text in the fields. Drag text and boxes in the large preview to move or resize them.
3. Change color, gradient, shadow, outline, font and the in/out animation (fade, slide, wipe, pop).
4. Add or remove fields as needed.

### Presets

Save the current text as a preset (**Save current text as a preset**) and step through presets during the show, for example one preset per guest.

### Share designs

**Save as My Template…** adds your design to the Add Input gallery. **Export to File…** shares it with other Macs.

### Countdown

Countdown titles start counting as soon as they go to Program or an overlay (a finished countdown starts over). Turn this off in the title editor: Countdown, **Start automatically when put on Output/an overlay**. Start, pause and stop are also available from the web remote.

API example: `SetText Input=3 SelectedName=Headline.Text Value=Hello`

---

## 9. Outputs

Each output button in the bottom bar has two parts: the main part starts/stops it, and the gear opens its settings.

### Recording (REC)

1. Click the gear on **REC** to open **Recording Settings**.
2. Choose the folder, container (MP4, MOV or MPEG-TS), codec (H.264, HEVC or ProRes 422), bitrate, recording resolution and optionally half frame rate. ProRes uses MOV.
3. Optional: a new file every N minutes, **Backup recording (second disk)**, continue on another disk when the first is full, multitrack audio (buses as extra tracks).
4. Click **REC** to start. The top bar shows the estimated recording time left.
5. **Recording resolution** and **Recording frame rate**: record smaller than the project, for example 1080p from a 2160p project, or at half the frame rate (50p → 25p). Scaling happens on the GPU. Only sizes smaller than the project are offered.

Clicking a running **REC** asks first: "The recording is running. Are you sure you want to stop it?" **Cancel** is the default, so Return or Esc never stops a recording by accident. A running **STREAM** asks the same ("The stream is live. Are you sure you want to stop it?"). `StopRecording` / `StopStreaming` from the API or Companion stop without asking. HEVC recordings in MP4 and MOV open in QuickTime, Finder and other Apple apps.

### Streaming (STREAM)

![Stream settings](images/en-06-stream-settings.png)

1. Click the gear on **STREAM**.
2. Add a destination: RTMP (YouTube, Twitch …: server URL and stream key), SRT (Caller or Listener), or a custom URL.
3. Under encoding, set the video codec (H.264 or HEVC), **Video Bitrate** and **Bitrate mode**:
   - **VBR**: never exceeds the bitrate; simple pictures use less.
   - **CBR (constant)**: always sends the set bitrate. For SRT, padding keeps the rate constant. If the encoder cannot do CBR, HongMix streams as capped VBR and tells you.
4. Optional: **Dual Path (Backup Stream)** sends the same program to a second server; **Broadcast delay** (5 s – 6 h) with a **DUMP** button to drop the delayed part in an emergency.
5. Click **STREAM**. If something looks wrong, the Pre-flight Check opens first and you can choose to start anyway.

While connecting, reconnecting or in error, **STREAM** blinks orange; it turns red once connected. The **Stream monitor** next to it shows bitrate, drops, SRT RTT/loss and reconnects.

A **Return feed** (Add Output › Return feed) sends the program back to the field as an SRT listener (port 9998). It runs independently of STREAM.

### EXTERNAL (NDI and DeckLink)

1. Click the gear on **EXTERNAL** to open **External Output Settings (NDI · DeckLink)**.
2. Click **Add External Output** and choose NDI (program over the network) or DeckLink (SDI/HDMI on a Blackmagic card). **Fill & Key** is available for overlays.
3. Click **EXTERNAL** to start.

Each external, recording and stream output can use Program or a selected input as its source. Selected overlays can be left out per output. If a selected input is removed, the output safely returns to Program.

### DISPLAY (full screen and monitors)

![Display settings](images/en-07-display-settings.png)

1. Click the gear on **DISPLAY** to open the display output settings.
2. Under **Monitor outputs**, choose what each connected display shows (Program, Preview, multiview …) or **Off**. **Identify monitors** shows a large number on every display for 3 seconds.
3. Optional: **Always on this display**, or use the **Output Window** to move it to another display or desktop and make it full screen with the green button.
4. Click **DISPLAY** to turn the display outputs on or off.

To close a full-screen output: **Esc**, double-click or right-click. If a display is unplugged, its output closes and reopens automatically when the display comes back.

### Multiple MultiViews

1. Open **Tools › All Outputs…**, add a MultiView and open its editor.
2. Choose one of seven layouts: 2+8, 8+2, large left, large right, 2×2, 3×3 or 4×4.
3. Choose what each cell shows, give it an optional name, and show labels **On picture** or **Below picture**. Automatic labels can use **With input name** (default) or only **PREVIEW · PROGRAM**.
4. Route a MultiView to Output 2–4, an NDI/DeckLink output, a display monitor or an output window. Under heavy load, MultiView lowers its frame rate before Program does.

### Talent Cue (stage timer)

Open **Tools › Talent Cue…** to run a countdown or count-up clock, choose color phases, send prepared or typed messages, blink a message, show the idle screen or black out the presenter display. Add a **Talent Display** input when the presenter screen is needed as a source.

For a moderator, copy the protected phone link shown in Talent Cue. It has its own secret key and controls Talent Cue only. Do not publish or reuse the link as a general remote-control password.

### Output windows

**Tools › All Outputs…** lists connected monitors and all output windows. Add and rename windows, choose Program, Preview, a MultiView, an input or Talent Display for each, then move them to the required desktop or monitor.

### MultiCorder (ISO recording)

1. Open **Tools › MultiCorder Settings…** and choose the inputs to record (or turn on **Record this input with MultiCorder** for an input).
2. Choose **Tools › Start MultiCorder**. Each input is recorded to its own file.

### Other tools

- **Tools › Video Cue…**: edit and operate the cue list with GO / STOP / PANIC, fades, monitor outputs, background and test card.
- **Tools › MultiLayouts…**: edit eight-box layouts and scenes, assign inputs by dragging them onto boxes and choose scene-change effects.
- **Tools › Scheduler…**: run any function (start streaming, record, cut …) at set times or days.
- **Tools › Rundown / Cue Sheet**: the show's running order with actions per item; **NEXT** runs the next item.
- **Tools › Save Snapshot**: saves the current Program as PNG.
- **Scopes** (bottom bar): waveform, RGB parade, vectorscope and histogram. Use **+** to open another Scopes window, for example one per camera.

Video Cue can create a key-protected phone link for a cue operator. The Audio Mixer can create a separate mixer link for a sound engineer. Both links work only while remote control is enabled; treat their keys like passwords.

**Data sources:** add Excel, JSON, XML/RSS or text data, choose its format, then bind title fields to a value or a table field. Table data can be read as rows or columns, looped and stepped during a show. Refresh the source when the file or feed changes.

---

## 10. Replay and live captions

### Instant Replay

1. Click **Replay** in the bottom bar and open the replay settings.
2. Choose up to four replay sources (CAM 1–4), the recording format and the storage location.
3. Start recording. Mark moments, and play them back at normal speed or in slow motion.
4. Export: press ⬇ on a clip (Command-click to select several). Choose 16:9, 9:16 or 1:1, one or all angles, normal / 50 % / AI slow motion, 0–2 s handles and H.264, HEVC or ProRes. Exports run in the background.

AI slow motion is off by default in new projects because it uses substantial GPU resources. If enabled, HongMix automatically switches to GPU blending and pauses background AI work whenever Program is busy. Turn AI slow motion off if you still see on-air stutter on your Mac.

### Live captions

1. Choose **Tools › Captions…**.
2. Choose the audio source (Master or a bus A–G) and the **Spoken language**. Optionally enable translation.
3. Click **Add Caption Input** and put the new **Live Captions** input on an overlay.
4. Click **Start Captions**. Allow **Speech Recognition** the first time.

Recognition runs on the Mac. Choose a caption style (right column, cinema, band or custom) and minimum line time. **Caption lines** sets the number of original-language rows and **Translation lines** (1–4, default 2) sets the translated rows below them. The original and translation change together; if the configured rows do not fit, the caption area grows upward. An `.srt` file is saved to `~/Movies/HongMix`. On macOS 26 or later, a newer on-device engine is used.

---

## 11. Broadcast safety

### Pre-show Check

![Pre-show Check](images/en-08-startup-check.png)

The Pre-show Check opens at launch (turn it off in **Settings › General › On-Air Safety › Show the pre-show check at launch**). It shows:

- **This Mac**: CPU and GPU load, free memory and disk, battery and power adapter, thermal state, Do Not Disturb.
- **Network (all connections)**: each connection, assigned IP, link speed, and optionally an internet speed test (down / up / latency) and public IP.

The speed test and public IP use Cloudflare's speed test servers; hotspots are skipped to save data. Turn the test off with **Test internet speed in the pre-show check**. Click **Check again** to refresh.

The separate **Pre-flight Check** (**Tools › Pre-flight Check…**) checks the show itself: output signal, live inputs, backups, SRT quality, destinations, recording disk, audio (silence, clipping), renderer and FTB, in green / yellow / red.

### Do Not Disturb

Calls, messages and notifications can steal the keyboard, mouse or Companion control during a show.

1. In **Settings › General › On-Air Safety**, turn on **Turn on Do Not Disturb when HongMix opens** and **Turn off Do Not Disturb when HongMix quits**.
2. The first time, click **Approve…** to install the Do Not Disturb shortcut.
3. The **Do Not Disturb** button in the top bar shows the state and switches it.

HongMix checks the state at launch, when you use the button, and when you switch back to HongMix (not periodically).

### Signal-loss failover

Set a **Backup input** for each live input (input settings › **General** › **Signal Loss / Failover**, see [chapter 3](#signal-loss-and-backup)). The Pre-flight Check warns about live inputs without a backup.

### Incident log (black box)

While streaming or recording, HongMix records signal loss, frame drops, silence, SRT loss and output errors, with Program pictures from about 10 seconds before and after.

- Location: `~/Movies/HongMix/Incidents` (the summary is `incidents.txt`).
- Open **Tools › Status Board / Black Box…** to see SRT link lights, 2-minute RTT/loss/rate graphs, recommended latency and the incident list. Click **Save Report…** for a text report.
- For SRT incidents, each incident folder has `srt.txt` with the link's last 30 seconds (buffer, latency, RTT, loss, drops, retransmissions, Mbps, fps) and a **verdict**:

| Verdict | Meaning |
|---|---|
| Disconnected | The sender or the network closed the connection |
| No data arriving | The sender stopped or the path is blocked |
| HongMix reading too slowly | A HongMix-side problem; please report it |
| Network problem | Latency too short for this RTT / loss: raise the latency |
| Dropped by the sender | Packets missing without retransmission (sender bandwidth limit or overload) |
| Network loss | Retransmission could not recover everything: check the line; a higher latency helps |
| Network loss, being recovered | Loss recovered by retransmission, no visible effect |

---

## 12. Web remote and tally

New in 2.2.5–2.2.6: the web remote is the switcher moved into a browser, with the same layout and labels as the app. It works on a laptop, an iPad or a phone on the same network.

### Turn on remote control

![Settings, Network, Remote Control](images/en-13-remote-settings.png)

Remote control is **off by default**. While it is off, ports 8088 and 8099 stay closed.

1. Open **Settings** (⌘,) and choose **Network**.
2. Under **Remote Control (Web Remote · API 8088 · Companion 8099)**, turn on **Enable remote control**.
3. Under **Allow**, choose **Devices on the network (Companion · Stream Deck · phones)**, **Links only** (protected Video Cue, Mixer and Talent links without the general remote/API), or **This Mac only**.
4. Optional: **Only these IPs** (comma-separated, empty = all) and **Web/HTTP password** (empty = none). With a password, the browser asks for it; any user name works.

Changes apply immediately. Commands sent by other websites through a browser are always blocked.

### Open the web remote

1. Find the Mac's IP address (the **Remote control addresses** in Settings, or the Pre-show Check).
2. On the other device, open `http://<Mac IP>:8088/`, for example `http://192.0.2.10:8088/`.

### Desktop layout (1100 px and wider: laptop, desktop, iPad landscape)

![Web remote on a desktop browser](images/en-09-web-remote-desktop.png)

The page looks like the app:

- **PREVIEW** · center column · **PROGRAM**. The center column has **Quick Play**, **CUT**, four transition buttons with effect **▾** and duration (ms), the **OVERLAY 1–8** bank, **T-BAR** and **FTB**.
- **PROGRAM** has a playback bar for media on air: tap the bar to seek.
- **Input tiles** with ⏮, ▶/❚❚, **Cut**, **Loop**, a speaker (mute) button and overlay buttons **1–8**.
- **Audio Mixer / Titles** panel on the right.
- **REC**, **STREAM** and **EXTERNAL** at the bottom.
- Top status: **FPS**, **Render**, **Max**, **Drop**, and one item per SRT input (RTT, loss, dropped packets).
- **한 / EN** switches the language (remembered per device). **?** opens the help.
- The **Quality** menu (top) sets how smoothly PREVIEW and PROGRAM move and how much network they use (remembered per device):
  - **Smooth** — 15 frames per second, about 1–5 Mbps per picture. For a few devices on the same Wi-Fi.
  - **Medium** (default) — 8 frames per second, about 0.6–1.5 Mbps.
  - **Data saver** — 2 frames per second, about 0.2 Mbps. For weak Wi-Fi or mobile data.
  - When the pictures aren't on screen (Audio or Title tab on a phone, another app in front), the page stops the video to save network and HongMix work. Many devices watching the same picture cost HongMix one encoder, not one per device.

### Using it

| Action | Result |
|---|---|
| Tap a tile | The input goes to PREVIEW |
| **Cut** on a tile | The input goes straight to PROGRAM |
| **1–8** on a tile | Puts the input on that overlay; tap again to take it off. A lit number is on air. |
| **OVERLAY 1–8** (center) | Puts the input last used on that overlay back on, or takes it off |
| **CUT** | Switches PREVIEW to PROGRAM |
| Transition button | Runs the effect and duration chosen beside it |
| **T-BAR** | Drag to the end to complete the transition |
| ⏮ / ▶❚❚ / **Loop** / speaker | Restart, play/pause, loop, mute |
| **REC** / **STREAM** / **EXTERNAL** | Always ask for confirmation before starting or stopping |

**Audio Mixer**: volume slider, mute and level meter for Master and each input with audio. Countdown titles can be started, paused and stopped here.

**Titles**: choose a title input and edit its text boxes. Typing does not go on air. Tap **Apply** to send the changes, or **Revert** to discard them. You can also step through presets and play IN / OUT.

### iPad portrait and small windows (700–1099 px)

![Web remote on an iPad](images/en-10-web-remote-ipad.png)

PREVIEW | PROGRAM side by side, a transition strip, then the input tiles. Audio Mixer and Titles open from the bottom tabs.

### Phone (narrower than 700 px)

![Web remote on a phone](images/en-11-web-remote-phone.png)

Small PREVIEW | PROGRAM monitors, a **CUT** · transition · **FTB** strip, and input tiles in two columns. Bottom tabs: **Switcher**, **Audio**, **Title**, **More** (overlay bank, four transitions, T-Bar). Buttons are finger-sized on touch screens.

### Camera tally

![Camera tally on a phone](images/en-12-tally.png)

1. On the camera operator's phone, open `http://<Mac IP>:8088/tally`.
2. Choose the camera's input.
3. The screen turns red with **ON AIR** when the input is on Program, and green with **PREVIEW** when it is in Preview. Tap **Change input** to pick another.

The tally is view-only: it cannot switch anything, so it opens without the HTTP password (the IP rules still apply). It keeps the phone screen on; if asked, tap once to keep the screen on.

---

## 13. Companion, Stream Deck and API

HongMix speaks the vMix API, so existing controllers work as they are. Turn on remote control first ([chapter 12](#turn-on-remote-control)).

| Interface | Address |
|---|---|
| HTTP Web API | `http://<Mac IP>:8088/api/?Function=Cut` |
| TCP API | port **8099** (`FUNCTION Cut`) |
| Web remote | `http://<Mac IP>:8088/` |
| Tally | `http://<Mac IP>:8088/tally` |

### Bitfocus Companion / Stream Deck

1. In Companion, add the **vMix** module.
2. Enter the Mac's IP (for example `192.0.2.10`) and port **8088**. Companion also uses TCP 8099 for feedback.
3. Use vMix actions as usual (Cut, Fade, overlays, SetText, StartStreaming …).

The existing vMix module remains supported and needs no extra install. The new HongMix module adds Video Cue progress, Talent Cue timer, MultiLayout scenes and buttons that follow inputs and cues. It is not yet in Companion's module list and requires Companion 5.1+. To try it, get `companion-module/`, use Node.js 22 to run `npm install` and `npm run package`, then import the resulting `.tgz` in Companion › Modules. Connect to the HongMix Mac on port 8088 and enter its HTTP password if set. **We have not yet verified this packaging/import procedure; keep using the vMix module for a confirmed setup.**

By default TCP 8099 keeps the earlier IP-only behavior. The optional **Require the HTTP password for TCP** rule is off by default.

### Examples

```
http://192.0.2.10:8088/api/?Function=PreviewInput&Input=2
http://192.0.2.10:8088/api/?Function=Fade&Duration=1000
http://192.0.2.10:8088/api/?Function=OverlayInput1In&Input=5
http://192.0.2.10:8088/api/?Function=SetText&Input=3&SelectedName=Headline.Text&Value=Hello
http://192.0.2.10:8088/api/?Function=LayerPreset&Input=4&Value=1,Interview
http://192.0.2.10:8088/api/?Function=OpenWindow&Value=replay
http://192.0.2.10:8088/api/?Function=CloseWindow&Value=Replay
http://192.0.2.10:8088/api/?Function=ShowInputProperties&Input=2&Value=3
```

HongMix-specific functions include `SetFitMode`, `SetZoomX` / `SetZoomY`, `LayerLayout`, `SetLayer`, `LayerPreset` / `LayerPresetSave`, `SetLUT`, `SetDelay` / `DelayDump`, `RundownNext`, `OpenWindow`, `CloseWindow`, `ShowInputProperties`, the Video Cue and MultiLayout functions, and the ducking functions. `ShowInputProperties` opens the selected input's settings at tab 0–9. Calling `/api/` without a function returns the vMix-style XML state, including `<inputSrtStats>` per SRT input.

Full list: [docs/FUNCTIONS.md](../FUNCTIONS.md).

### New tools from Companion

The HongMix functions below are not separate buttons in the Companion vMix module. Use the action **Scripting - Run custom command** and type the function name, then the parameters joined with `&`, for example `VideoCueGo` or `SetOutputSource Value=NDI 2,Preview`. Any HTTP tool works too: `http://<Mac IP>:8088/api/?Function=VideoCueGo`. The HongMix Companion module has ready-made actions for Video Cue and MultiLayouts; see [Bitfocus Companion / Stream Deck](#bitfocus-companion--stream-deck).

| Tool | Functions |
|---|---|
| Video Cue | `VideoCueGo`, `VideoCueStop`, `VideoCuePanic`, `VideoCueNext`, `VideoCuePrevious`, `VideoCueSelect` (Value=cue), `VideoCueAdd` (Value=file) |
| MultiLayouts | `MultiLayoutScene` (Value=number or name), `MultiLayoutNext` / `MultiLayoutPrevious`, `MultiLayoutBoxInput` (Value=box,input), `MultiLayoutBoxOn` / `MultiLayoutBoxOff` (Value=box) |
| Outputs | `SetOutputSource` (Value=output name or number,source). Source: `Program`, `Output2`–`Output4` (a bus), `Preview`, `Clean`, `MultiView`, `MultiView2` … or a MultiView name, or an input by name or number |
| Recording | `SetRecordingFormat` (Value=`Project`, `1080p`, `720p`, `1080p25` …; optionally the recording's name first: `Record 2,720p`). Only smaller than the project; frame rate is the project's or half of it (from 50p). Applies from the next start |
| Windows | `OpenWindow` / `CloseWindow` also take `videocue`, `multilayouts` and `audiomixer` |

**Feedback.** The XML state (`/api/` without a function) reports what is on air, so a controller that reads it can light up buttons: `<hmVideoCue>` with the selected and live cue and one `<cue>` per cue, `<hmMultiLayout>` per MultiLayout input with the scene on air and the visible boxes, and `<hmOutputs>` with every output and its source. The Companion vMix module does not read these HongMix elements; a module that polls HTTP and reads XML (or your own script) can.

**MIDI**: **Settings › MIDI** offers learn mode, controller templates and LED tally. Test every assigned control before air.

---

## 14. General settings

### 2.6.6 live controls and recording safety

- The audio button still cycles as before when clicked; right-click it to choose **AUTO**, **ON** or **MUTE** directly.
- The strip FX menu has **Gain** from 0 to 24 dB, matching Properties › Audio › Gain. +6 dB is about twice the level; the FX button shows **+N dB** whenever gain is not zero.
- Right-click an overlay key (1–8) to assign an input; assignment is refused while that overlay is on air. Right-click an input tile, or the Preview picture while a MultiLayout is on Preview, to put inputs into boxes. With **changes on take**, box changes wait for the take like look changes.
- Start/stop MultiCorder from Tools (⋯) › Start MultiCorder. Its settings also have **Test disk speed**. Required disk speed includes recordings, backups and checked MultiCorder inputs that use that disk.
- If two recordings start into the same folder in the same second, the later file gets `_2` instead of replacing a file.
- A Remote Guest who drops and rejoins with the same name is always held for the operator's **same person?** confirmation before taking the place back. LIVE is available only while the guest is on an input.

### 2.6.5 recording, audio and guest options

- **REC ⚙ › Test disk speed** writes up to 4 GB for at most 6 seconds to the recording folder's disk, never using the last 2 GB free, then deletes its test file. It does not run while recording, MultiCorder or Replay recording is active, and stops if one starts. It is a short test: HDDs can slow as they fill and some SSDs slow after tens of GB; MultiCorder ISO load is not included in the required-rate estimate.
- In an audio input's settings, choose a mono channel or pair from a multichannel interface, or use **Add every channel** to create one strip per channel. Channels 1/2 work as before. A saved choice remains while unplugged and returns with the interface; sample-rate changes or a stopped device show an error and reopen automatically.
- **Settings › General › Remote Guests** is off by default. It uses the external VDO.Ninja service and needs internet; guests open a browser link or QR and receive a return feed. With the option off nothing runs or appears. A brief disconnect keeps the input for 30 seconds. API: `AddInput VideoCall`, `OpenWindow videocall` (only while enabled).
- **Settings › General › Window › Tools menu and ToolViewer** is off by default. When enabled it adds the Window › Tools submenu and ToolViewer (⇧⌘T); tool windows remain in the Window menu either way.

### 2.6.4 performance and Audio Unit options

- **Settings › Playback › Lighten unseen inputs** is off by default. When on, a web page nobody sees runs at 5 fps and AI background removal processes one frame in six. MultiView tiles can look choppy, and cutting directly to an input without first putting it in Preview can briefly show a picture up to 0.2 seconds old. It is not used while MultiView is routed to an output or MultiCorder is running.
- An NDI output with no receiver skips video and audio work. A receiver that connects gets pictures within about 0.1 seconds.
- **Settings › On-Air Safety › Audio Unit plugins (experimental)** is off by default. With it off, no plugin loads and strips behave as in 2.6.3.
- Apple's built-in effects such as AUPeakLimiter, AUDelay and AULowpass are available. Other effects must be Audio Unit (AU) effects installed by the user, normally in `/Library/Audio/Plug-Ins/Components` or `~/Library/Audio/Plug-Ins/Components`. VST and VST3 are not supported; HongMix does not install or download plugins.
- Plugins run in a separate macOS process. In-process-only plugins are refused. If a plugin is slow, stops or crashes, it is skipped and the strip continues with dry sound; use **Reload** in its slot menu to try again.
- More than 5 ms of plugin latency shows a warning because the delay is not compensated when switching to dry sound. Test every plugin before a show, especially a heavy Master chain.
- If a project contains plugins while the option is off, they remain saved but are not used; **AU n** is greyed and the pre-show check lists them.

The API functions are `AudioPluginAdd`, `AudioPluginRemove`, `AudioPluginBypass`, `AudioPluginParam`, `AudioPluginShow` and `AudioPluginManager`; see `docs/FUNCTIONS.md` for formats.

### 2.6.3 display and layout options

- **Window › Zoom In / Zoom Out / Actual Size** uses ⌘+ / ⌘− / ⌘0. The largest step is limited to what fits on screen.
- **Settings › General** contains Compact look, Modules column (experimental), ON AIR stream-loss status, Replay CAM tile controls and the transition-column clock. These options are off by default.
- The experimental **Modules column** changes the bottom row and places Video Cue, Talent Cue, scoreboard and PTZ between inputs and the mixer. Turn it off to restore the 2.6.2 layout.
- Talent Cue's on-air strip is enabled in Talent Cue settings. MultiLayout's Move picture grip and transparent background are in the MultiLayouts window.

The following 2.6.2 options keep the earlier behavior by default: first click acts in a window behind HongMix (off), MultiView labels at bottom center (off), TCP password rule (off), audio output follows the device clock (off), one unified tally rule (off), and held changes go on air with the next take (off). **Ask before New / Open while live** is on by default. Earlier off-by-default options such as B&W title-bar tally and MultiLayout box audio remain optional.

![Settings, General](images/en-14-general-settings.png)

Open **Settings** with **⌘,**. Tabs: **Video**, **Network**, **General**, **About**, **Shortcuts**, **MIDI**.

### General

| Setting | Description |
|---|---|
| **언어 / Language** | 한국어 or English. The window switches right away; streaming and recording keep running. |
| **Appearance › Skin** | **Black & White** (default) or **Default** (classic HongMix look). |
| **Appearance › Hardware look** | Console-style mixer strips and raised controls. Turn it off for the previous flat look. |
| **Appearance › Brushed-metal background** | Adds a subtle metal texture behind the hardware look. Off by default. |
| **Playback › File frame-rate conform (60 ↔ 59.94)** | Plays 60.00 fps files 0.1 % slower in a 59.94 program, removing a frame drop about every 17 s. Audio is conformed too. |
| **Playback › Input thumbnail smoothness** | 6, 15 or 30 fps for the small tile pictures only. Program, Preview, streaming and recording always run at the full rate. |
| **Playback › Loop new video inputs** | Default Loop state for newly added videos. |
| **Safety › Ask before closing an input** | Asks before the tile **×** or menu closes an input. Turn this on again after choosing **Don't ask again**. |
| **On-Air Safety** | Do Not Disturb at open/quit, Pre-show Check at launch, internet speed test. |
| **Safety › Ask before New / Open while live** | On by default. Prevents replacing the current project by mistake during an output. |
| **Backstage** | Off by default. When enabled, a helper keeps Talent Display available and relaunches HongMix after a crash or Force Quit (up to 3 times in 2 minutes). It does not protect streaming or recording. |

HongMix keeps the three most recent session backups. Choose **HongMix › Show Log** to open the app log; URLs are reduced to scheme and host so stream keys, SRT passphrases and link keys are not written there.

### Video

**Program Format** (resolution and frame rate). Stop all outputs before changing it. Inputs of any resolution or aspect ratio are scaled to fit the program format.

### Network

Extra NDI discovery IPs, NDI runtime, web browser engine and DeckLink status, and **Remote Control** ([chapter 12](#turn-on-remote-control)).

---

## 15. Troubleshooting and FAQ

**HongMix won't open ("unidentified developer").**
Right-click HongMix in Applications, choose **Open**, then **Open** ([chapter 1](#first-launch)).

**No camera or microphone.**
**System Settings › Privacy & Security › Camera / Microphone**: allow HongMix. Then click refresh in Add Input › Camera.

**Desktop capture is black or slow.**
Allow **Screen & System Audio Recording** for HongMix and restart HongMix if macOS asks.

**No NDI sources.**
Allow **Local Network** for HongMix. For another subnet, add the source IPs in **Settings › Network**.

**The SRT picture breaks up or drops out.**
1. Check RTT and loss in **Tools › Status Board / Black Box…** or in the SRT settings (double-click the tile).
2. Set latency to at least 4× the RTT, and the same on both sides. Click **Use Recommended**.
3. If it drops again, read the verdict in `~/Movies/HongMix/Incidents/incidents.txt` and `srt.txt`.
4. Make sure you are on 2.2.3 or later: earlier versions could drop SRT inputs after a few minutes at 60 fps.

**A receiver shows 58.94 instead of 59.94.**
Update to HongMix 2.3.0 or later. H.264 streams and recordings now carry their frame rate in the stream header.

**The web remote or Companion doesn't connect.**
If the web remote doesn't open on a phone or iPad, check in this order:
1. Is **Settings › Network › Enable remote control** on?
2. Is **Allow** set to **Devices on the network**? With **This Mac only**, neither a phone nor a browser on the same Mac can open a `192.168…` address, and the status line shows `localhost · This Mac only`.
3. Type the address exactly as the **Status** line shows it (for example `http://192.0.2.10:8088`) — `http`, not `https`.
4. Is the phone on the **same Wi-Fi** as the Mac? Mobile data, guest Wi-Fi or a VPN won't work.
5. If you filled in **Only these IPs**, the phone's IP must be in the list.
6. With a password set, the browser asks for it (any user name). The tally (`/tally`) opens without it.
7. Allow **Local Network** for HongMix; if the macOS firewall is on, allow incoming connections for HongMix.

**Render is high or Drop increases.**
- Lower **Input thumbnail smoothness** to 6 fps.
- Use **Fast** quality for AI background removal at 59.94p; turn off AI Upscaling where not needed.
- For files decoded on the CPU, create optimized media (ProRes) when offered.
- Keep the Mac on power and watch the thermal state in the Pre-show Check.
- Open **Statistics** (chart icon in the bottom bar) to see per-input fps, late frames and 2-minute health graphs.

**A menu bar icon flickers.**
Fixed in 2.2.0: the Do Not Disturb state is no longer checked periodically.

**I closed an input by mistake.**
Closing from the tile **×** or menu asks first. Click **Undo** at the top to restore the last closed input. If you chose **Don't ask again**, turn the question back on in **Settings › General › Safety**.

**HongMix quit unexpectedly. Where is the crash report?**
On the next launch, HongMix offers the newest report and can reveal it in Finder. Attach that `.ips` or `.crash` file to your GitHub issue.

**Can I use 60.00 fps files in a 59.94 program?**
Yes. Turn on **File frame-rate conform** in Settings › General › Playback.

---

## 16. System requirements and credits

### Requirements

- Apple Silicon Mac (M1 or later)
- macOS 14 or later (live captions use a newer engine on macOS 26 or later; AI Upscaling requires macOS 26 or later and Apple Silicon)
- Optional: Blackmagic DeckLink / UltraStudio for SDI/HDMI, NDI devices on the network

### Credits and license

- Made by Hong Seunghoon (홍승훈), Korea.
- Open-source components (FFmpeg, libsrt, NDI runtime, Chromium and others) and their licenses: **Settings › About › View notices**, and [docs/THIRD-PARTY-NOTICES.txt](../THIRD-PARTY-NOTICES.txt).
- Feedback and bug reports: [github.com/HongMix/HongMix/issues](https://github.com/HongMix/HongMix/issues)

vMix is a trademark of StudioCoast Pty Ltd. HongMix is an independent project and is not affiliated with or endorsed by StudioCoast. NDI® is a registered trademark of Vizrt NDI AB. DeckLink is a trademark of Blackmagic Design Pty Ltd.
