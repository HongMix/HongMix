<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

# 20. Glossary

Words that appear on HongMix's screens and in this manual, in short. The link after each term goes to the chapter that explains it.

## Switching

| Term | Meaning |
|---|---|
| **Program (PGM)** | What goes to air: the stream, the recording and the outputs. In output source lists it is called **Output (Program)**. Red in the Black & White skin ([Chapter 4](04-switching.md)) |
| **Preview (PVW)** | The next shot, prepared out of sight. Green in the Black & White skin |
| **Cut** | Preview goes to Program instantly. Key **Space** |
| **Transition** | A change with an effect (Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom …). **AUTO** runs the selected one, **Quick Play** runs transition 1, the **T-Bar** does it by hand ([Chapter 4](04-switching.md#transition-column)) |
| **Take** | Sending what is ready to air. **On take** holds changes in Preview until the next transition; **TAKE** in MultiLayouts sends the preview scene ([Chapter 4](04-switching.md#direct-live--on-take)) |
| **Stinger** | A transition that plays a media clip (ideally with transparency) over the cut. The **cut point** is when Program changes underneath |
| **FTB** | Fade To Black: picture and sound fade to black. Press again to come back |
| **Overlay channel (1–8)** | Eight layers on top of Program for logos, lower thirds and PIPs, each switched on and off on its own ([Chapter 5](05-overlays.md)) |
| **Clean (no overlays)** | Program without the overlay channels, as an output source ([Chapter 9](09-outputs.md#output-sources-and-leaving-out-overlays)) |
| **Layers / PIP** | Several inputs placed inside one input (split screens, picture-in-picture) ([Chapter 6](06-input-settings.md#layers-split-screens-and-pip)) |
| **MultiLayout** | An input with up to 8 boxes and saved scenes that animate from one to the next ([Chapter 3](03-inputs.md#multilayouts)) |
| **Virtual input** | A second copy of an input with its own position and crop, without decoding it twice ([Chapter 3](03-inputs.md#virtual-inputs)) |
| **Tally** | The on-air light: red = in Program, green = in Preview. Shown on the tally web page, MIDI LEDs and in MultiView ([Chapter 12](12-web-remote.md#camera-tally)) |

## Picture and formats

| Term | Meaning |
|---|---|
| **Program format** | Size, frame rate and scan of the whole project (**Settings › Video**). Inputs are scaled into it ([Chapter 9](09-outputs.md#program-format-and-scan-mode)) |
| **59.94 vs 60** | 59.94 (exactly 60000/1001) is the NTSC-family rate; 60 is the whole number. The same goes for 29.97 / 30 and 23.976 / 24. 25 and 50 are the PAL rates. HongMix always writes 23.976, never 23.98 |
| **p / i** | **Progressive** (whole frames) or **interlaced** (two half-frames, called fields). For interlaced the number is the field rate: 1080i50 = 50 fields = 25 frames a second. Interlaced goes out only on DeckLink and NDI |
| **Frame budget** | Time one frame may take to draw: 1000 ÷ frame rate (59.94p ≈ 16.7 ms). Compare it with **Render** in the top bar ([Chapter 19](19-performance-and-diagnostics.md#reading-the-top-bar)) |
| **Drop** | A frame the renderer skipped because it was late. Should stay 0 |
| **Frame-rate conform (60 ↔ 59.94)** | Plays a 60.00 file 0.1% slower in a 59.94 program so no frame is dropped about every 17 seconds (**Settings › General › Playback**) |
| **LUT** | A `.cube` color table that turns camera Log footage (S-Log3, V-Log, C-Log …) into Rec.709 or applies a look ([Chapter 6](06-input-settings.md#color-correction-and-luts)) |
| **Key / chroma key** | Makes part of a picture transparent: a color (green screen), the file's own alpha, or AI background removal ([Chapter 6](06-input-settings.md#key)) |
| **Alpha / Fill & Key** | Transparency. **Overlay alpha** outputs send the overlays on a transparent background; on DeckLink cards with external keying they go out as fill + key ([Chapter 9](09-outputs.md#external-ndi-and-decklink)) |
| **MultiView** | One monitor picture made of several sources, with labels, tally borders, and scope and meter cells ([Chapter 8](08-titles-multiview.md#multiview)) |
| **Scopes** | Picture measurements (waveform, RGB parade, vectorscope, histogram) in the Scopes window and in MultiView cells ([Chapter 8](08-titles-multiview.md#scopes-window)) |
| **Test Signal** | A built-in test picture: color bars, a sweep with flash and beep for A/V sync, tone and countdown, for checking outputs without a camera ([Chapter 3](03-inputs.md#test-signal)) |

## Sound

| Term | Meaning |
|---|---|
| **Master** | The main mix that goes to Program, the stream and the recording |
| **Bus (A–G)** | Extra mixes beside Master, for example in-ear monitors or a stream without the room mics. Each input chooses which buses it feeds ([Chapter 7](07-audio-mixer.md)) |
| **Ducking** | Lowers other sound automatically while a chosen input (the host mic) talks ([Chapter 7](07-audio-mixer.md#auto-ducking)) |
| **Audio delay** | Delays an input's sound to match a late picture ([Chapter 7](07-audio-mixer.md#per-input-audio-delay)) |
| **Audio Unit (AU)** | macOS audio plugin format. HongMix can run AU effects (experimental); VST is not supported |
| **Device clock** | Every audio device runs on its own clock. **Audio outputs follow the device clock** resamples very slightly so long shows don't drift (**Settings › General**) |
| **A/V sync** | Picture and sound arriving together. Measure it with **A/V Sync Measure** ([Chapter 9](09-outputs.md#av-sync-measure-new-window)) |

## Signals and connections

| Term | Meaning |
|---|---|
| **NDI** | Video over the local network (NDI 6 runtime built in). Sources are found automatically ([Chapter 3](03-inputs.md#ndi)) |
| **OMT** | Open Media Transport, another open network video format. Needs two extra libraries ([Chapter 3](03-inputs.md#omt)) |
| **SRT** | Secure Reliable Transport: video over the internet that resends lost packets. **Caller** dials, **Listener** waits, **Rendezvous** both dial ([Chapter 3](03-inputs.md#stream--srt-srt-rtmp-rtsp-hls)) |
| **Latency (SRT)** | How long SRT waits for resent packets. Set at least 4 × RTT, the same on both ends |
| **RTT** | Round-trip time: how long a packet takes there and back |
| **Loss / drop (SRT)** | Loss = packets that went missing (often recovered by resending); drop = packets given up on, which breaks the picture |
| **RTMP / RTSP / HLS** | Other stream protocols. RTMP is what most streaming sites take; HongMix can also receive an RTMP push |
| **DeckLink / UltraStudio** | Blackmagic SDI / HDMI cards and boxes. Need the **Desktop Video** driver ([Chapter 1](01-installation.md#extra-installs-and-settings)) |
| **HyperDeck / Videohub** | Blackmagic recorders and video routers that HongMix can control ([Chapter 14](14-hyperdeck-videohub.md)) |
| **Companion / Stream Deck** | Button controllers that drive HongMix through its vMix-compatible API ([Chapter 13](13-external-control.md)) |
| **API** | Remote commands: HTTP on port 8088, TCP on port 8099. Function names are in [FUNCTIONS.md](../../FUNCTIONS.en.md) |

## Outputs and recording

| Term | Meaning |
|---|---|
| **REC / STREAM / EXTERNAL / DISPLAY** | The four output buttons on the bottom bar: recording, streaming, NDI and DeckLink, full-screen monitors ([Chapter 9](09-outputs.md)) |
| **Output 2–4 (Aux)** | Extra output buses with their own source. Monitors and displays can follow one, so changing it changes all of them |
| **ISO / MultiCorder** | Recording each input to its own file at the same time ([Chapter 9](09-outputs.md#multicorder-iso-recording-per-input)) |
| **Instant Replay** | Recording up to 4 cameras so a moment can be played back right away, in slow motion too. **IN / OUT** mark the clip ([Chapter 10](10-replay-captions.md#instant-replay)) |
| **Snapshot** | The current Program saved as a PNG (**⋯ Tools › Save Snapshot**) |

## Show tools and safety

| Term | Meaning |
|---|---|
| **Pre-show Check / Pre-flight Check** | Checks of the Mac and network at launch, and of the show right before going live ([Chapter 11](11-on-air-safety.md#pre-show-check)) |
| **Black box / incident** | A record of a problem on air with the output pictures from before and after ([Chapter 19](19-performance-and-diagnostics.md#black-box-and-incident-records)) |
| **Backstage** | A small helper that keeps the Talent Display alive and restarts HongMix if it stops (auto recovery) ([Chapter 11](11-on-air-safety.md#auto-recovery-backstage)) |
| **Failover / backup input** | The input that takes over automatically when a live input loses its signal ([Chapter 3](03-inputs.md#signal-loss-and-backup)) |
| **Video Cue** | A playlist player that runs clips one by one with **GO** ([Chapter 3](03-inputs.md#video-cue)) |
| **Rundown** | The cue sheet of the show, item by item ([Chapter 9](09-outputs.md#rundown--cue-sheet)) |
| **Data Source** | A spreadsheet, CSV, JSON or similar whose values fill title fields ([Chapter 8](08-titles-multiview.md#data-sources)) |
| **Talent Cue** | Stage timer and messages for the people on stage ([Chapter 9](09-outputs.md#talent-cue-stage-timer-and-messages)) |
| **Project / session** | A project is a saved `.bmix` file; the session is what is open now, saved automatically ([Chapter 18](18-projects-and-backups.md)) |

---

[← 19. Performance and diagnostics](19-performance-and-diagnostics.md) · [Contents](README.md)
