<sub>HongMix 3.0.0 Manual · [Contents](README.md)</sub>

# 16. Troubleshooting and known limits

## FAQ

**The app won't open ("unidentified developer").**
In the Applications folder, right-click HongMix → **Open** → **Open** ([Chapter 1](01-installation.md#first-launch)).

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
- If the display lag banner appears often, use **Mac Cleanup › Clean Up** ([Chapter 11](11-on-air-safety.md#mac-cleanup-and-system-health-banner)).

**The sound in the recording file is out of sync.**
Make sure you're on 2.8.9 or later. Record a Test Signal and compare the flash and the beep ([measurements in Chapter 9](09-outputs.md#av-sync-measurements)). If the recording is right but it's off on the TV, the delay is in the TV or projector.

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

## Known limits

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

# Appendix A. Field checklist

Print it and use it.

## Before the show (the day before to 30 minutes before)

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

## During the show

- [ ] Keep an eye on **Render / Drop** at the top
- [ ] STREAM is red (connected) — if it blinks orange, check the Stream monitor
- [ ] The REC indicator and the estimated recording time left
- [ ] If the orange band (keyboard in another app) appears, click it right away to return
- [ ] If something goes wrong, don't panic: backup input, FTB, DUMP (if using delay)

## After the show

- [ ] Stop STREAM first, then REC (confirm in the dialog)
- [ ] Play the recording and check the start, middle and end, and copy it to a backup disk
- [ ] If there were incidents, keep the reports in `~/Movies/HongMix/Incidents` (**Status Board › Save Report…**)
- [ ] If you shared links externally, rotate the keys with **New link**
- [ ] Clean up the replay buffer and old recordings in **Settings › Storage**
- [ ] Confirm Do Not Disturb is off

# Appendix B. vMix feature map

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

# Appendix C. Requirements and credits

## Requirements

- An Apple Silicon Mac (M1 or later). Intel Macs are not supported.
- macOS 14 Sonoma or later. Live captions use the new engine on macOS 26 or later, and AI upscaling needs macOS 26 or later.
- NDI: nothing to install (the NDI 6 runtime is built in).
- Optional equipment: Blackmagic DeckLink / UltraStudio (Desktop Video driver), NDI equipment, Blackmagic HyperDeck and Videohub, Behringer X-Touch (Mackie Control), PTZ cameras (VISCA over IP or NDI PTZ), MIDI controllers, Stream Deck (Companion).

## Credits and license

- Made by Hong Seunghoon (홍승훈), Korea.
- Open-source components (FFmpeg, libsrt, the NDI runtime, Chromium and others) and their licenses: **Settings › About › View notices**, and [docs/THIRD-PARTY-NOTICES.txt](../../THIRD-PARTY-NOTICES.txt).
- Feedback and bug reports: [github.com/HongMix/HongMix/issues](https://github.com/HongMix/HongMix/issues)

vMix is a trademark of StudioCoast Pty Ltd. HongMix is an independent project and is not affiliated with or endorsed by StudioCoast. NDI® is a registered trademark of Vizrt NDI AB; DeckLink, HyperDeck and Videohub are trademarks of Blackmagic Design Pty Ltd; and X-Touch is a trademark of Behringer.

---

[← 15. Settings tabs](15-settings.md) · [Contents](README.md) · [17. Keyboard shortcuts →](17-keyboard-shortcuts.md)
