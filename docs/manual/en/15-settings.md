<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 15. Settings tabs

Open **Settings** with **⌘,**. There are 10 tabs: **Video · Network · Web server · Blackmagic · General · Appearance · Storage · About · Shortcuts · MIDI**.

| Tab | What is in it | Details |
|---|---|---|
| **Video** | Program Format: canvas size, frame rate (with descriptions), p/i scan | [Chapter 9](09-outputs.md#program-format-and-scan-mode) |
| **Network** | Extra NDI discovery IPs, NDI Runtime, Web Browser Engine and DeckLink status, Web Remote / API status | Below |
| **Web server** | Remote control, the web features list (copy, new link, on/off), Check all | [Chapter 12](12-web-remote.md) |
| **Blackmagic** | Turn on HyperDeck and Videohub, device list | [Chapter 14](14-hyperdeck-videohub.md) |
| **General** | Language, Extra features, Crash safety net, Safety, Playback, On-Air Safety | Below |
| **Appearance** | Skin, hardware look, compact, modules layout, clock | Below |
| **Storage** | Usage by type, Automatic cleanup, Move recordings to the Trash | Below |
| **About** | Version, credits, contact, open-source **View notices** | [Appendix B](16-troubleshooting.md#appendix-b-requirements-and-credits) |
| **Shortcuts** | Key ↔ function assignments (default set) | [Chapter 4](04-switching.md#shortcuts) |
| **MIDI** | MIDI mappings, learn, templates, LED tally, Mackie Control (X-Touch) | [Chapter 13](13-external-control.md#midi), [Chapter 7](07-audio-mixer.md#x-touch--mackie-control) |

## Video

<img src="../../screenshots/2.8.9/01-video-settings-en.png" width="640" alt="Settings › Video">

You can change it after stopping all outputs. Inputs are scaled to the program format with letterboxing, regardless of their resolution or aspect ratio. See [Chapter 9](09-outputs.md#program-format-and-scan-mode) for details.

## Network

- **Extra NDI discovery IPs (comma-separated)**: enter the IPs of NDI devices on other subnets or remote sites to find sources without mDNS.
- Shows the status of **NDI Runtime**, **Web Browser Engine**, **DeckLink** (available / none) and **Web Remote / API**.
- Remote control is not here; it is on the **Web server** tab.

## General

<img src="../../screenshots/2.9.0/general-en.png" width="640" alt="Settings › General">

| Group | Setting | Description | Default |
|---|---|---|---|
| | **Language** (shown as "언어 / Language") | Korean / English / Dutch / French / Spanish / Polish / Hindi. A text that is not translated yet is shown in English. It changes immediately and streaming and recording continue | Mac setting |
| **Extra features** | **Remote Guests (VDO.Ninja)** | The remote-guest button and input type ([Chapter 3](03-inputs.md#remote-guest-vdoninja-remote-guests)) | Off |
| | **Blackmagic Videohub** | Videohub window and API ([Chapter 14](14-hyperdeck-videohub.md#videohub)) | Off |
| | **Blackmagic HyperDeck** | HyperDeck window, tile and API ([Chapter 14](14-hyperdeck-videohub.md#hyperdeck)) | Off |
| | **Tools menu and ToolViewer** | A Tools menu next to Window in the menu bar, and ToolViewer (⇧⌘T) for 4 tools on one screen | Off |
| **Updates** | **Show it in the top bar when a new version is out** (3.0.1) | Shows "Update available · x.y.z" next to the format. Click it for "Don't remind me about this version" or the release page. Hidden while recording or streaming; it never downloads or installs | Off |
| **Crash safety net** | **Backstage …** | Keep the Talent Display and moderator link alive if HongMix stops, and restart automatically ([Chapter 11](11-on-air-safety.md#auto-recovery-backstage)) | Off |
| | **After a restart, resume streams, recordings and overlays** | Restore outputs, overlays and playback positions after a restart | Off |
| | **Freeze detection** / **Freeze timeout** | Restart if the window and the picture are frozen for more than 10, 20 or 30 seconds | Off / 10 s |
| **Safety** | **Ask before closing an input** | Ask before closing with ✕ (Undo brings it back) | On |
| | **Ask before New / Open while streaming or recording** | **[New]** (New Project) and Open stop all outputs, so ask once more | On |
| | **ON AIR shows the stream connection** | ON AIR turns an orange NOT CONNECTED when every stream connection drops | Off |
| | **First click acts in windows in the back** | Buttons in a back window such as Video Cue act on the first click | Off |
| **Playback** | **File frame-rate conform (60 ↔ 59.94)** | Plays a 60.00 file 0.1% slower in a 59.94 program to remove the drop that happened about every 17 seconds (sound is matched too) | |
| | **Input thumbnail smoothness** | Only the small pictures on input tiles run at 6, 15 or 30 fps. Program, stream and recording always run at full speed | |
| | **Pause thumbnails while scrolling** (2.9.5, off) | With many inputs, the small pictures hold still while you scroll the input area and move again about 0.15 s after scrolling stops. Tally and names keep updating. Tiles scrolled out of sight are never drawn, with or without this option, and show their last picture at once when they come back | |
| | **Loop new video inputs** | The default Loop value for new videos | Off |
| | **Lighten unseen inputs** | Web pages that aren't visible anywhere at 5 fps, AI background removal on 1 frame in 6 | Off |
| **On-Air Safety** | **One tally rule** | Inputs in layers and MultiLayout boxes light red too | Off |
| | **Audio outputs follow the device clock** | Prevents sound drifting or breaking in long shows (up to ±0.5% resampling) | Off |
| | **Audio Unit plugins (experimental)** | Use AU effects ([Chapter 7](07-audio-mixer.md#audio-unit-plugins-experimental)) | Off |
| | **Turn on / off Do Not Disturb when HongMix opens / quits**, **Approve…** | [Chapter 11](11-on-air-safety.md#do-not-disturb) | |
| | **Show the pre-show check at launch**, **Test internet speed in the pre-show check** | [Chapter 11](11-on-air-safety.md#pre-show-check) | |

**Top-bar update badge (3.0.1)**

<p align="center"><img src="../../screenshots/3.0.1/update-badge-en.png" width="560" alt="Update badge in the top bar"></p>

Based on PR #141 by Niels Gietelink (@otiumvisuals). Thank you!

> [!IMPORTANT]
> **Production Mac**
> Turn on the **Backstage** crash safety net, turn on both Do Not Disturb options, keep the Safety defaults, and for long shows turn on **Audio outputs follow the device clock**.

## Appearance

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

<p align="center"><img src="../../screenshots/3.0.0/d-tile-options-en.png" width="480" alt="Input tile options"></p>

> [!TIP]
> **Use it when — compact look** you want to see more input tiles on one screen of a 13–14 inch laptop.

## Storage

<img src="../../screenshots/2.8.4/01-storage-en.png" width="640" alt="Settings › Storage">

- **By type**: usage for recordings, the replay buffer (video recorded for replays during the show), incident records, and app caches (slide cache — images converted from PowerPoint and Keynote; browser cache — logins are kept; temporary files made by macOS). **Recalculate**, **Show in Finder**, **Clear now** or **Clear at next launch**.
- **Clear the replay buffer when HongMix quits**: saved clips and exported files are never deleted.
- **Automatic cleanup › Clean up old records automatically**: deletes incident records (black box snapshots and logs) and freeze reports, oldest first, once they pass **Keep for** or exceed **Max size**. It runs quietly 1 minute after you turn it on and every 6 hours after that, with no effect on the show. **Recording files are never deleted automatically.**
- **Move recordings to the Trash › Choose and move to Trash…**: moves the recordings you check in the list to the Trash (**Select older than 30 days**, **Deselect**). You can recover them until you empty the Trash, and a file being recorded right now can't be chosen.

<img src="../../screenshots/2.8.4/02-recordings-en.png" width="640" alt="Move recordings to the Trash">

> [!TIP]
> After an event, back up your recordings and then clean up here. Plenty of free disk space before the next show is what lets the recording safety features work properly.

## Added in 3.0.5

- **Ask before shortcuts for recording, streaming and black (FTB)** (Settings › General, on by default): a shortcut that starts or stops a recording or a stream, or goes to black, asks first. Return and Esc cancel. The API and Companion never ask.
- **Ask before a running output changes from a Delay to another source** (Settings › General, on by default): keeps the live picture from going out at once by mistake.
- **Keys of the tool window in front come first** (shortcut window, off by default): when on, a window like Replay, PTZ or Teleprompter gets the keys it uses while it is in front.
- **Encode outputs with the same settings once** (Settings › Engine › Recording · outputs, on by default): streams that send the same picture with the same settings share one encoder, and so do recordings. An output with another size or bitrate gets its own encoder. If the encoder has a problem, all the outputs that share it can break up for a moment. Applies the next time an output starts.
- **NDI connection** (Settings › Network): if a receiver finds HongMix but stays black, choose **TCP only**. Takes effect the next time HongMix starts.
- **Keep live sound out** (Replay settings › Delay, off by default): while Program shows a Delay, only the Delay's own sound goes out.
- **Low memory warning**: shown at the top right of the main window when the Mac runs short of memory. Close other apps or use fewer inputs.

## Added in 3.0.3

- **Pin tools to the bottom bar**: in **Turn On Features** (⌘N), click **[Pin]** next to a tool to put its button on the main window's bottom bar (blue edge). Click it again (**Pinned**), or right-click the button › **Remove from bar**, to take it off. This is separate from **Show used tools on the bottom bar** (3.0.2): pinned tools show even with that option off.
- **Replay window**: REPLAY SOURCES shows big live pictures, and each CAM has its own sound choice. In CLIP BIN you can edit the name and IN / OUT of a saved clip ([Chapter 10](10-replay-captions.md#the-replay-window)).
- **API functions**: `ReplayTrimIn`, `ReplayTrimOut`, `ReplaySetEventName`, `ReplayCameraSound`.
- **TCP 8099**: with a password set, it works only from this Mac and the listed IPs (default for new setups). There is also a limit on repeated wrong passwords ([Chapter 13](13-external-control.md)).
- **Browser inputs**: one added while HongMix is running opens in Chromium at once (helper program HongMix Web Host).

## Added in 3.0.2

- **Settings › General › Open Turn On Features after [New]** (off by default): opens the [Turn On Features](02-main-window.md#turn-on-features-n) window after a new project. On the very first launch, the start window points to **Turn On Features…**.
- **Tool buttons on the bottom bar** (off by default): turn on **⋯ Tools › Show used tools on the bottom bar** (also in Settings › General), and each tool you open (PTZ, CCU, Talent Cue, Video Cue, H Title Desk, MultiLayouts, Remote Guests) keeps a button. Right-click › **Remove from bar**.
- **Using the control API from scripts:** a script on this Mac that sends commands over HTTP should include the header `X-HongMix-Local: 1`. Without it, the command is treated like one from another device ([Chapter 12](12-web-remote.md#enable-remote-control)).
- **Allow commands from the browser address bar and bookmarks** (Settings › Web server, off by default): when off, a browser can send commands only from the web remote. Companion, Stream Deck and scripts keep working.

### Space Replay keeps free on the disk

So that the program recording can go on when Replay has filled its share, Replay leaves **30 GB** free (it was 5 GB; this applies to existing projects too). It can look back that much less.

- Choose 5, 10, 20, 30, 50 or 100 GB under **Replay settings › Storage › Space to Keep Free**.
- With less than **your choice + 10 GB** available when it starts (40 GB with the default), it keeps **only 5 GB** free this time, records, and tells you.
- If you change the storage folder while recording, the current buffer goes on in the old folder. The new folder is used the next time a new buffer starts.
- With auto-delete off, Replay stops recording when only that much is left (it goes on while a channel is set to Delay).

## About

Version and build, credits, contact, and open-source **View notices**.

## Shortcuts

Press a key to attach a function. You can also set an input number or name and a value. Some functions, such as **NextPicture** / **PreviousPicture**, control Program (or Preview if there is none) when the input is left empty.


## Engine (3.0.0 additions)
- **Fill short audio gaps** and **Adaptive audio buffer for NDI and SRT** (both off, experimental): see [7. Audio mixer](07-audio-mixer.md#audio-dropouts-from-ndi-and-srt-inputs-300).
- **Input tiles**: **AppKit tiles (fast scrolling)** (on; off = the 2.9.5 tile grid) and **Metal tile video (even thumbnails)** (off; thumbnails move evenly with the display, about 8% more GPU). Both apply after a restart; **Restart now** asks first if outputs are running.
- **Chromium in a separate process** (off, experimental): see [19. Performance and diagnostics](19-performance-and-diagnostics.md#chromium-in-a-separate-process-300).
- **Settings › General › Safety** adds **New Teleprompter inputs: Never on air** and **Audio key can mute one bus only** (both off). **Settings › Appearance** adds **Show each output's source in the External Outputs list** (off).

---

[← 14. HyperDeck and Videohub](14-hyperdeck-videohub.md) · [Contents](README.md) · [16. Troubleshooting and known limits →](16-troubleshooting.md)

## Engine (2.9.4)
- **Auto-restart a failed recording into a new file** (on by default): if a disk write error stops a recording, it restarts into a new file after 2, 5 or 10 s (up to 5 times). A recording you stop yourself isn't restarted.
- **DeckLink scheduled playback** (off, untested on hardware): outputs run on the card's clock. Applies when the output restarts.
- **Recover DeckLink outputs when the device is reconnected** (off, untested on hardware): outputs and inputs reopen on the device with the same name.
- **Input frame sync** (off): moves the pick point when input frames land on the tick boundary and repeat or skip. Applies after restarting the app.
- **Audio on its own clock** (off, 2.9.5): the audio mix runs every 10 ms apart from the video render, so output sound keeps going when the render stalls briefly. Replay and ISO sound may be about 10–20 ms late. Applies after restarting the app.
- **One GPU wait** (off, experimental, 2.9.5): Program, Preview, buses and displays wait for the GPU once per frame instead of once per pass. Rendering is a little faster, but in testing sound received back over NDI had more dropouts, so the default stays the 2.9.4 timing. Applies after restarting the app.
- **Always prepare Chromium** (off, 2.9.5): when off, Chromium is prepared at launch only if the last session has a Chromium browser input; a browser input added later opens Chromium in the helper program, HongMix Web Host (Chromium changes how the whole app manages memory, so it is safer not to load it when unused). Applies after restarting the app.
- **Browser popups**: open in this input (default, as before) or block. Applies when the page reopens.
- **Receive NDI as UYVY** (off, experimental, 3.0.0): NDI inputs arrive as UYVY (4:2:2) instead of BGRA, halving the memory and copying per input. Sources with alpha (key/fill) still arrive as BGRA. Color is converted as BT.709 for HD and up, BT.601 for SD, video levels. Applies when the NDI input restarts.
- **Display refresh hint** (3.0.0): when the main display's refresh rate doesn't match the project frame rate (for example a 120 Hz ProMotion or 60 Hz screen with a 59.94 or 50 project), a short note appears at the top of this tab. Setting System Settings › Displays › Refresh Rate to match the project (59.94 Hz, 50 Hz …) makes thumbnails and previews move more smoothly. Outputs are not affected.
