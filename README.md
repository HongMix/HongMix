<p align="center">
  <img src="Resources/AppIcon.png" width="140" alt="HongMix icon">
</p>

<h1 align="center">HongMix</h1>

<!-- HongMix 2.5.1 was updated at Vancouver International Airport (YVR). -->

<p align="center">
  <b>A free live streaming &amp; broadcast switcher for Mac. Native on every Apple Silicon Mac (M1 and later). No Windows box required.</b><br>
  vMix-style layout · vMix-compatible API · SRT · RTMP · NDI® · DeckLink
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/tag/v2.8.9"><b>⬇️ Download HongMix 2.8.9</b></a>
  &nbsp;·&nbsp; <a href="README.ko.md">한국어</a>
  &nbsp;·&nbsp; <a href="docs/manual/HongMix-Manual.en.md">Manual</a>
  &nbsp;·&nbsp; <a href="https://github.com/HongMix/HongMix/issues">Feedback</a>
</p>

> **If macOS shows “Move to Trash” or “Cancel” on first launch:** open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Advanced users can instead run `xattr -dr com.apple.quarantine /Applications/HongMix.app`. HongMix is ad-hoc signed and not yet notarized.

### Latest update · 2.8.9
- **Recording A/V sync fixed.** Media-file sound is now mixed in step with the frame on screen (after a start, cue, fade or pause), and Test Signal beeps land on their own frame. Measured in recordings: within ±6 ms at 23.976, 25, 29.97, 50 and 59.94 fps (2.8.8: files up to ±1 frame, Test Signal about 0.2 s late). Replay exports and live outputs use the same mix.
- **Interlaced output.** **Settings › Video › Scan**: progressive (default) or interlaced at 1080i50, 1080i59.94, 1080i60, PAL 576i50 and NTSC 480i59.94 (NDI only). DeckLink uses the card's interlaced mode, NDI the interleaved flag; recording and streams stay progressive.
- **Per-output format.** Each NDI or DeckLink output can send its own resolution, p/i and frame rate (default: same as program). Scaling runs on the GPU; integer ratios such as 59.94→29.97 or 50→25 are clean, other conversions show a judder warning. DeckLink lists only the modes the card supports.
- **One way to write frame rates.** 23.976, 24, 25, 29.97, 30, 50, 59.94, 60 everywhere (no more 23.98), with the scan letter on the resolution: 1080p23.976, 1080i59.94, 720p50. The Settings menu adds short notes (24p NTSC · film, PAL, NTSC, exact). The API/web/Companion format string drops its space: "1080p59.94".

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/01-video-settings-en.png" alt="HongMix 2.8.9 video settings with frame-rate notes and scan" width="100%"><br><sub>Frame rates with notes, and the new Scan (p / i) choice</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/02-output-format-en.png" alt="HongMix 2.8.9 per-output format" width="100%"><br><sub>Per-output format: 1080p25 from a 1080p50 program</sub></td>
  </tr>
</table>

### 2.8.8
- **Test Signal input.** **Add Input › Test Signal** makes a test card inside the app, with no file, at the project's resolution and frame rate. Pattern: SMPTE color bars 75% or 100%, grayscale or black, with a 0–100% sweep track in the black band at the bottom.
- **A/V sync and left/right check.** A white bar runs left ↔ right (round trip 1, 2 or 4 s). On the frame it touches the left end, **only the left channel** beeps, a big **L** box lights green and the frame flashes white; the right end does the same for **R**. Each beep starts on the first sample of its frame and lasts one frame, so the gap between flash and beep at the far end (recording, stream, monitor) is that path's A/V offset. **Sweep only** drops the flash; **Flash only** gives one white frame and a beep every second (alternate L / R, both, L only or R only).
- **Audio.** Sync beeps, a continuous tone or off. L and R each on or off, 400 Hz–2 kHz, level −20 dBFS by default.
- **Countdown.** mm:ss:ff counting down one frame at a time. At zero: loop, hold at 0, black, or cut to another input (only while the test signal is on Program; **Restart** arms it again).
- **On-screen info.** Timecode (TC, time of day or elapsed), frame number, input name · resolution · fps and one line of your own text, each on or off, top / center / bottom left / bottom right. The frame number follows the output frame clock, so a dropped output frame shows as a skipped number.
- **Safety.** A TEST badge on the tile turns into a red **⚠ TEST SIGNAL** on Program and on the MultiView Program cell. An unused test signal costs nothing. Older versions open it as plain SMPTE bars. API: `AddInput&Value=TestSignal`, `Restart&Input=n`.
- **Also new since 2.8.6 (2.8.7): scopes and meters in MultiView.** Any MultiView cell can be a **waveform, RGB parade, vectorscope or histogram** of Program, Preview or one input, or an **audio meter** cell with Master, every enabled bus and every input with sound (yellow from −18 dBFS, red from −6 dBFS). **Audio meter on the right edge** adds a stereo meter to an input, Preview or Program cell. They show wherever that MultiView goes: monitors, Output 2–4, NDI and recording. Analysis is shared at 10 Hz for at most 4 sources, and nothing runs while no cell uses it. Older versions open such a cell as an empty cell.
- See the full [2.8.9](https://github.com/HongMix/HongMix/releases/tag/v2.8.9), [2.8.8](https://github.com/HongMix/HongMix/releases/tag/v2.8.8) and [2.8.7](https://github.com/HongMix/HongMix/releases/tag/v2.8.7) notes.

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/01-test-signal-en.png" alt="HongMix 2.8.8 Test Signal with the L box lit" width="100%"><br><sub>Test Signal: bars, sweep, L/R boxes and stamps</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/02-test-signal-settings-en.png" alt="HongMix 2.8.8 Test Signal settings" width="100%"><br><sub>Pattern, sync mode, audio and countdown in one sheet</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-en.png" alt="HongMix 2.8.7 MultiView with scopes and audio meters" width="75%"><br><sub>MultiView with waveform, parade, vectorscope, histogram and meters</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.8/03-multiview-warning-en.png" alt="HongMix 2.8.8 TEST SIGNAL warning in MultiView" width="75%"><br><sub>Red ⚠ TEST SIGNAL warning on the Program cell</sub></td>
  </tr>
</table>

<details>
<summary><b>All 41 screenshots from 2.8.2–2.8.6</b></summary>

### 2.8.6 · Several HyperDecks and Videohubs

Add as many HyperDecks and Videohubs as you need, each at its own address and with its own name (Settings › Blackmagic). An input linked to a deck shows the deck name, current clip, time left and ● REC / ⏮ / ▶⏸ / ⏭ on its tile. Add `Device=` (number or name) or `Input=` to any HyperDeck or Videohub API function; without it, device 1 is used. Both tools stay off by default. HongMix 2.8.6 includes community contributions from [@otiumvisuals](https://github.com/otiumvisuals) — thank you! Render-thread improvement ideas came from Hawk_Super on Reddit.

| English | 한국어 |
|---|---|
| ![Blackmagic device settings](docs/screenshots/2.8.6/01-blackmagic-en.png) | ![블랙매직 장비 설정](docs/screenshots/2.8.6/01-blackmagic-ko.png) |
| ![HyperDeck controls](docs/screenshots/2.8.6/02-hyperdeck-en.png) | ![HyperDeck 제어](docs/screenshots/2.8.6/02-hyperdeck-ko.png) |
| ![Videohub device tabs](docs/screenshots/2.8.6/03-videohub-en.png) | ![Videohub 장비 탭](docs/screenshots/2.8.6/03-videohub-ko.png) |
| ![HyperDeck input tile](docs/screenshots/2.8.6/04-hyperdecktile-en.png) | ![HyperDeck 입력 타일](docs/screenshots/2.8.6/04-hyperdecktile-ko.png) |

### 2.8.5 · Web server and phone pages

| English / desktop | Korean / phone |
|---|---|
| ![Web server settings](docs/screenshots/2.8.5/01-webserver-en.png) | ![웹 서버 설정](docs/screenshots/2.8.5/01-webserver-ko.png) |
| ![Bottom bar](docs/screenshots/2.8.5/02-bottombar-en.png) | ![하단 바](docs/screenshots/2.8.5/02-bottombar-ko.png) |
| ![Talent phone page](docs/screenshots/2.8.5/03-web-talent-phone-ko.png) | ![Talent full-screen phone page](docs/screenshots/2.8.5/04-web-talent-fullscreen-phone.png) |
| ![Mixer phone page](docs/screenshots/2.8.5/05-web-mixer-phone.png) | ![Video Cue phone page](docs/screenshots/2.8.5/06-web-videocue-phone-ko.png) |
| ![Remote phone page](docs/screenshots/2.8.5/07-web-remote-phone-en.png) | ![리모트 휴대폰 화면](docs/screenshots/2.8.5/07-web-remote-phone-ko.png) |
| ![Tally phone page](docs/screenshots/2.8.5/08-web-tally-phone-en.png) | |

### 2.8.4 · Storage and automatic recovery

| English | 한국어 |
|---|---|
| ![Storage settings](docs/screenshots/2.8.4/01-storage-en.png) | ![저장 공간 설정](docs/screenshots/2.8.4/01-storage-ko.png) |
| ![Recordings](docs/screenshots/2.8.4/02-recordings-en.png) | ![녹화 파일](docs/screenshots/2.8.4/02-recordings-ko.png) |
| ![Recovery settings](docs/screenshots/2.8.4/03-recovery-settings-en.png) | ![자동 복구 설정](docs/screenshots/2.8.4/03-recovery-settings-ko.png) |
| ![Recovery banner](docs/screenshots/2.8.4/04-recovery-banner-en.png) | ![복구 안내](docs/screenshots/2.8.4/04-recovery-banner-ko.png) |
| ![Recovery complete](docs/screenshots/2.8.4/05-recovery-done-en.png) | ![복구 완료](docs/screenshots/2.8.4/05-recovery-done-ko.png) |

### 2.8.3 · X-Touch and mixer channels

| English | 한국어 |
|---|---|
| ![X-Touch and MIDI settings](docs/screenshots/2.8.3/01-xtouch-midi-settings-en.png) | ![X-Touch와 MIDI 설정](docs/screenshots/2.8.3/01-xtouch-midi-settings-ko.png) |
| ![Mixer channel name](docs/screenshots/2.8.3/02-mixer-channel-name-en.png) | ![믹서 채널 이름](docs/screenshots/2.8.3/02-mixer-channel-name-ko.png) |

### 2.8.2 · Streaming, reframing and detailed EQ

| English | 한국어 |
|---|---|
| ![Streaming settings](docs/screenshots/2.8.2/01-stream-settings-en.png) | ![스트리밍 설정](docs/screenshots/2.8.2/01-stream-settings-ko.png) |
| ![Platform recommendations](docs/screenshots/2.8.2/02-platform-list-en.png) | ![플랫폼 권장값](docs/screenshots/2.8.2/02-platform-list-ko.png) |
| ![Detailed EQ and spectrum](docs/screenshots/2.8.2/03-detailed-eq-spectrum-en.png) | ![상세 EQ와 스펙트럼](docs/screenshots/2.8.2/03-detailed-eq-spectrum-ko.png) |
| ![Vertical 9:16 blur](docs/screenshots/2.8.2/04-vertical-9x16-blur-en.png) | ![세로 9:16 블러](docs/screenshots/2.8.2/04-vertical-9x16-blur-ko.png) |

</details>

<details>
<summary>More HongMix interface screenshots</summary>

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/01-extra-features-videohub-hyperdeck-en.png" alt="HongMix 2.8.1 extra features" width="100%"><br><sub>Videohub and HyperDeck options, off by default</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/04-scripts-en.png" alt="HongMix 2.8.1 Scripts" width="100%"><br><sub>Short API sequences with Sleep</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.1/06-remote-studio-en.png" alt="HongMix 2.8.1 Remote Studio" width="75%"><br><sub>Remote Studio SRT link with mix-minus</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/01-파일메뉴-프로젝트저장-PR95-en.png" alt="HongMix 2.7.0 Save Project menu" width="100%"><br><sub>Save Project… is back on macOS 26</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/02-Tools메뉴-PR99-en.png" alt="HongMix 2.7.0 Tools menu" width="100%"><br><sub>Optional standalone Tools menu</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/05-오디오입력-목록숨김-PR96-en.png" alt="HongMix 2.7.0 audio input list option" width="100%"><br><sub>Keep an audio input only in the mixer</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/07-원격제어-웹페이지허용-PR109-en.png" alt="HongMix 2.7.0 X-HongMix-Key guidance" width="100%"><br><sub>X-HongMix-Key guidance and protection</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-main-switcher-test-patterns.png" alt="HongMix 2.0.5 main switcher with generated test patterns" width="100%"><br><sub>Main switcher · generated test patterns</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-ptz-control-test-patterns.png" alt="HongMix 2.0.5 PTZ control window" width="100%"><br><sub>Independent multi-camera PTZ control</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-new-input-types.png" alt="HongMix 2.0.5 new input types" width="100%"><br><sub>Photos, PDF Slides and Virtual Set inputs</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-recording-safety.png" alt="HongMix 2.0.5 recording safety settings" width="100%"><br><sub>Backup recording and disk rollover</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-stream-monitor.png" alt="HongMix 2.0.5 stream monitor" width="100%"><br><sub>Per-destination stream health</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-midi-settings.png" alt="HongMix 2.0.5 MIDI settings" width="100%"><br><sub>MIDI learn, templates and LED tally</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/en-main.png" alt="HongMix main switcher with mixer" width="100%"><br><sub>Main switcher with Preview, Program and the Audio Mixer</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/en-audio-mixer.png" alt="HongMix Audio Mixer" width="100%"><br><sub>Audio Mixer: Master, buses, FX and share link</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.0/en-02-layers-editor.png" alt="HongMix Layers editor" width="100%"><br><sub>Layers editor: up to 10 layers, crop, align and presets</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/en-multiview.png" alt="HongMix MultiView editor" width="100%"><br><sub>MultiView editor: seven layouts, names and tally borders</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/en-videocue.png" alt="HongMix Video Cue" width="100%"><br><sub>Video Cue: GO / STOP / PANIC cue list</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/en-multilayouts.png" alt="HongMix MultiLayouts" width="100%"><br><sub>MultiLayouts: eight-box scenes with animated changes</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/en-talentcue.png" alt="HongMix Talent Cue" width="100%"><br><sub>Talent Cue: stage timer and presenter messages</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/05-teleprompter-en.png" alt="HongMix Teleprompter" width="100%"><br><sub>Teleprompter with display profiles and PIN control</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.6/en-captions.png" alt="HongMix live captions" width="100%"><br><sub>On-device live captions with translation</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.1.1/en-03-preshow-check.png" alt="HongMix Pre-show Check" width="100%"><br><sub>Pre-show Check: Mac, network and devices at launch</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/en-05-web-remote-switcher.png" alt="HongMix web remote on a phone" width="60%"><br><sub>Web remote on a phone</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/en-08-tally.png" alt="HongMix camera tally page" width="60%"><br><sub>Camera tally page</sub></td>
  </tr>
</table>

</details>

### 1.4.2
- **Display output fixed for macOS Spaces:** Output Window and borderless Display Fullscreen stay on the active desktop. The green button fills the current display without creating a stranded black full-screen Space; Esc, double-click or right-click returns to a window.
- **Focused output settings:** Record, External (NDI / DeckLink) and Stream each have their own settings window. External also routes Output 2–4; Stream includes dual-path backup controls.
- **Monochrome operator skin:** a restrained black-and-white skin uses color only for Preview, Program, ON AIR and warnings. The original skin remains available in Settings.
- **Monitoring workflow:** Display settings, Replay and Scopes are now direct bottom-bar controls. Statistics & Monitoring runs in an independent movable window.
- **Validated:** the display regression suite passed 16/16 steps in both normal and macOS full-screen switcher states. Multi-display hardware testing is still pending.
- Public screenshots use generated test patterns only—no people, third-party program footage or stream keys. See the [English release notes](docs/RELEASE-NOTES-1.4.2.md) or [한국어 릴리스 노트](docs/RELEASE-NOTES-1.4.2.ko.md).

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-main-switcher-test-patterns.png" alt="HongMix 1.4.2 Monochrome main switcher with generated test patterns" width="100%"><br><sub>Monochrome switcher · generated 59.94p test patterns</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-display-settings-test-patterns.png" alt="HongMix 1.4.2 Display Output settings" width="100%"><br><sub>Output Window / Display Fullscreen and source selection</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-statistics-monitoring-test-patterns.png" alt="HongMix 1.4.2 Statistics and Monitoring window" width="100%"><br><sub>Independent Statistics &amp; Monitoring window</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-external-output-settings.png" alt="HongMix 1.4.2 External output settings" width="100%"><br><sub>NDI / DeckLink and Output 2–4 routing</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/1.4.2/1.4.2-stream-settings.png" alt="HongMix 1.4.2 Stream settings" width="75%"><br><sub>Dedicated RTMP/SRT settings and dual-path backup stream</sub></td>
  </tr>
</table>


---

## Your MacBook is now a switcher.

For years, the answer to "can I run my live show on a Mac?" was **"get a Windows PC."**

HongMix changes that. It is a live production switcher written from scratch for Apple Silicon:
- Metal for the picture
- VideoToolbox for encoding
- CoreAudio for the sound

No Windows PC. No virtual machine. No Rosetta.

Open the lid. Plug in your camera, your SRT feed and your NDI sources. Go live.

- **1.5 ms** average render per frame at 1080p59.94, **0 dropped frames** on an M‑series Mac
- **Almost zero setup:** FFmpeg, SRT, the NDI® runtime and a Chromium web engine are all inside one installer. Only optional extras need their own install: the OMT library for OMT input, and Blackmagic Desktop Video for DeckLink cards (see "Extra installs").
- **Your muscle memory still works:** the layout, the shortcuts and the HTTP/TCP API follow vMix, so Bitfocus Companion and Stream Deck connect as they are

## Why I built this

Hi, I'm **Hong Seunghoon (홍승훈)**, a broadcast engineer from Korea. I work on live productions, SRT/LiveU remote contribution and the systems behind them.

I love the Mac. And I love **vMix**. For many of us it's the tool that taught us how live production should feel. HongMix is built with deep respect for it: vMix was my reference for the layout, the workflow and the API. I wanted that same experience on the machine I carry every day.

I didn't build this to sell anything. I built it **for broadcast engineers around the world** who have wished, at least once, that their Mac could do the job. Now it's in your hands. Please break it, push it, and tell me what you think.

> I love broadcasting, and I love technology. I respect your opinions. — Hong Seunghoon

<p align="center"><img src="docs/screenshots/hongmix-program.jpg" alt="Program output (1080p59.94)" width="80%"><br><sub>Program output (1080p59.94)</sub></p>

## What's inside

| Area | Features |
|---|---|
| **Inputs** | Cameras & capture cards (FaceTime, iPhone Continuity, USB HDMI), **SRT** listener/caller/rendezvous, **RTMP** server, URL/UDP/HLS, **NDI®**, **Blackmagic DeckLink**, **OMT** (external libomt), media and **List** inputs, images/PDF/slides, titles, **Clock**, **Test Signal** (bars, sweep / flash A/V sync, countdown), screen/window capture, **web browser** (Chromium, with audio), audio devices, per-input **Never on air** |
| **Switching** | Cut, 4 transition slots, T‑bar, stingers, **8 overlay channels**, FTB, **triggers**, **rundown (cue sheet)**, scheduler, scripts, Quick Play, Video Cue lists/groups, MultiLayout scenes |
| **Picture** | Metal GPU compositing, **layers** (2/4/9/16‑split, PIP), MultiLayouts, color correction, classic/advanced chroma key, AI background removal, AI upscaling, **3D LUTs (.cube)**, output rotation/mirroring, **scopes** (window and MultiView cells) |
| **Audio** | Master + buses A–G, per-input bus send levels, bus names/colors, input noise reduction, **detailed parametric EQ + live spectrum**, compressor / gate / delay, experimental **Audio Unit effects**, **auto ducking**, EBU R128 **LUFS**, per-channel interface inputs, **Mackie Control / X-Touch** motor faders and scribble strips, headphone monitor, **MultiView audio meters** |
| **Output** | Per-output source/overlay selection, RTMP / SRT with **dual path** and **return feed**, platform recommendations, **9:16 / 1:1 reframing**, recording (H.264 / HEVC / ProRes) with resolution/half-fps and **multitrack audio**, **broadcast delay + DUMP**, MultiCorder, NDI/DeckLink with **per-output format** (size, p/i, rate), **interlaced output** (1080i50/59.94/60, 576i50, 480i59.94), MultiView/Talent/display windows, independent canvas size and frame rate |
| **Ops tools** | Pre‑flight check, USB speed warning, SRT dashboard, incident blackbox, redacted app log, three session backups, **freeze detection and automatic show recovery**, storage and recording cleanup, live captions/translation, Replay, data sources, Video Cue, Talent Cue, teleprompter, **Test Signal with TEST SIGNAL warnings** |
| **Control** | vMix‑compatible HTTP 8088 / TCP 8099 API, Companion module and `/companion.json`, phone tally, web remote, protected Video Cue/Audio Mixer/Talent links, **one-page web-server controls and self-check**, per-page switches, full-screen moderator page, **37 caption languages**, **access control** (local/network/links-only, IP allow list, password), MIDI, Videohub and HyperDeck (several of each), Remote Studio |
| **Language** | English / 한국어, switchable live |

### Feature guide

What each part does, where to find it and where its limits are. The [user manual](docs/manual/HongMix-Manual.en.md) has every step.

**Inputs**
- **Cameras and capture cards** (Add Input › Camera, ⌘I): built-in and Continuity cameras and UVC capture devices. **Auto** format matches the program frame rate; camera and audio device can be paired automatically.
- **Files**: drag videos, images, a photo folder or a PDF onto the input area. Option-drop several videos for one **List** input. MP4, MOV (incl. ProRes 4444 with alpha), MXF, TS, MKV, AVI, MP3 and WAV. PowerPoint, Keynote and ODP slides are converted with Quick Look (no Office needed; animations are not kept).
- **SRT / RTMP / URL**: SRT caller, listener or rendezvous with passphrase and Stream ID; RTMP server to receive a push; RTMP / HLS / HTTP / RTSP / UDP / TCP URLs. Recent and saved SRT connections; while connected, the settings show RTT, loss and a recommended latency (**Use Recommended**).
- **NDI®** (NDI 6 runtime included) with low-bandwidth mode and extra discovery IPs for other subnets. **OMT** needs two libraries you install yourself (see Extra installs).
- **Desktop / window capture** with app or system audio and cursor; needs Screen & System Audio Recording.
- **Web browser**: built-in Chromium with sound and transparent backgrounds; click and type into the page on a monitor.
- **Color, Clock and Test Signal**: color bars, solid or transparent color; a clock / countdown / stopwatch / studio clock that is **never on air** by default (MultiView and monitors only); the 2.8.8 **Test Signal** described above.
- **Audio Input**: choose a stereo pair or a mono channel of an interface, or add every channel as its own strip. Other rates are converted to 48 kHz.
- **Virtual input**: the same picture as another input with its own position, crop and layers, without decoding it twice.
- **Signal loss / failover**: per live input, a picture to show on loss and a **Backup input** that takes over on air and hands back when the signal returns.

**Switching**
- Prepare in **PREVIEW**, send to **PROGRAM** with **CUT** (Space), **AUTO**, **Quick Play** (Return) or the T‑bar. Four transition slots, 0–5 s each; **⌥1–4** run a slot directly.
- **Stingers** play a media input once with a cut point. **FTB** fades picture and sound.
- **Overlays 1–8**: click 1–8 on a tile to put it over Program (lower thirds, logos, PIP); effect, duration and PIP position per channel in Tools › Overlay Settings.
- **Triggers** run any function when an input goes on or off Program or an overlay, ends, or its countdown reaches 0, with an optional delay.
- **Rundown / Cue Sheet**, **Scheduler** (functions at set times or days) and **Scripts** (one API function per line plus `Sleep`).
- **Video Cue**: cue lists with groups, fades, in/out points, end actions and **GO / STOP / PANIC**; several outputs, per-output frames, background, test card and a protected phone link. **GO never waits** for the media check.
- **MultiLayouts**: up to eight boxes per scene; scenes change with fly-in, grow, fade or cut; **TAKE** puts a prepared scene on air.
- Shortcuts follow vMix and can be changed in Settings › Shortcuts.

**Picture**
- **Position** editor on the picture (drag, resize, crop) with exact pixel values, Fit / Fill / Stretch and separate X / Y zoom.
- **Layers**: up to 10 per input; templates for 2 / 3 / 4 / 9 / 16-split, 1+3, 1+5 and PIP, auto-assign, gap, border, align and distribute, snap, crop, lock and saved placement presets.
- **Color Adjust**: exposure, contrast, highlights, shadows, temperature, tint, saturation, hue and lift / gamma / gain, plus **3D LUT** (`.cube`, 0–100%) for Log cameras.
- **Key**: classic or advanced chroma key and **AI background removal** (transparent, blur or image background). Tested limit at 1080p59.94: four keyed HD or two keyed 4K sources.
- **AI Upscaling** for low-resolution sources (macOS 26 or later); it only works while the input is on Program, Preview or an on-air layer.
- **Canvas**: any size up to the UHD pixel count, 1–120 fps; 9:16 canvases are experimental. Outputs can be rotated or mirrored on their own.
- **Scopes**: waveform, RGB parade, vectorscope and histogram in their own windows (**+** for more), and since 2.8.7 as MultiView cells.

**Audio**
- **Master and buses A–G**; send each input to Master and buses with **M / A / B …**; Solo to headphones; **Audio Auto** follows video.
- **Own level per bus**: pick a bus at the top of the mixer and the input faders set levels into that bus only (for IEM or stream mixes); bus names and colors.
- **FX per strip**: noise reduction (inputs only, 3–24 dB, no added delay), gate, EQ and compressor; the **detailed EQ** has a curve and live spectrum. Gain up to +24 dB.
- **Auto ducking** (presenter mic lowers music; −15 dB by default), **LUFS** metering.
- **Audio Unit effects** (experimental, off by default): Apple's built-in effects and user-installed AU effects run in a separate process; a slow or crashing plugin is skipped. VST / VST3 are not supported.
- **X-Touch / Mackie Control**: motor faders follow the input strips and Master, scribble strips show name, number and tally color, MUTE / SOLO / SELECT / REC with LEDs, bank paging (Settings › MIDI).
- **Share the mixer**: a protected link gives a sound engineer faders, meters, mute, solo and bus keys on a phone or laptop.

**Output**
- **REC**: MP4, MOV or MPEG-TS with H.264, HEVC or ProRes 422; smaller recording size or half frame rate; new file every N minutes; backup recording to a second disk; continue on another disk when full; buses as extra audio tracks; **Test disk speed**. Stopping a running recording or stream asks first.
- **STREAM**: several RTMP / SRT destinations, H.264 or HEVC, VBR or CBR, a platform list with recommended settings, **Dual Path** to a backup server, **broadcast delay** (5 s – 6 h) with **DUMP**, and **9:16 / 1:1 reframed** streams (crop, blur or black fill, live crop position). The stream monitor shows bitrate, drops, SRT RTT / loss and reconnects. A **Return feed** sends Program back to the field as an SRT listener.
- **EXTERNAL**: NDI and DeckLink outputs with optional Fill & Key; each output can carry Program, Preview, a MultiView, Output 2–4 or one input, with chosen overlays left out. Since 2.8.9 each one can send its own resolution, p/i and frame rate, and the project can run interlaced (1080i, 576i, NTSC 480i on NDI).
- **DISPLAY / output windows / MultiViews**: per-monitor source, **Identify monitors**, seven MultiView layouts with labels, scope cells and audio meters; a MultiView lowers its frame rate before Program does under heavy load.
- **MultiCorder** records chosen inputs to separate files.
- **Remote Studio** links two HongMix Macs over SRT, each sending the other a mix-minus.

**Ops tools and safety**
- **Pre-show Check** at launch (Mac load, battery, thermal, network, optional speed test) and **Pre-flight Check** for the show (outputs, backups, SRT quality, disks, silence, clipping) in green / yellow / red.
- **Do Not Disturb** on at open and off at quit, with a top-bar button.
- **Incident black box**: while streaming or recording, signal loss, drops, silence, SRT loss and output errors are saved with Program pictures from about 10 s around them, plus an SRT verdict (`~/Movies/HongMix/Incidents`).
- **Crash safety net (Backstage)** relaunches HongMix after a crash, keeps the moderator link alive and, with **auto recovery**, brings back streams, recordings (in a new file), NDI / DeckLink outputs, MultiCorder and overlays; **freeze detection** restarts HongMix when window and picture stop for 10–30 s. Off by default.
- **Storage** settings: space used, automatic incident-record cleanup, cache clearing, replay buffer cleared on quit; recordings are never deleted automatically.
- **Instant Replay**: up to four sources, marks, slow motion and AI slow motion (off by default, GPU-heavy), export in 16:9, 9:16 or 1:1.
- **Live captions** on the Mac (Speech Recognition): 37 spoken languages, 18 translation targets, styles, an `.srt` file per session.
- **Talent Cue**, **Teleprompter** and **Data Sources** (Excel, JSON, XML/RSS, text, Google Sheets) for titles and tickers.

**Control**
- **HTTP 8088 / TCP 8099** follow the vMix API, so the Companion vMix module and Stream Deck work by pointing them at the Mac. HongMix-only functions are listed in [docs/FUNCTIONS.md](docs/FUNCTIONS.md); the XML state adds Video Cue, MultiLayout, output, HyperDeck and Videohub blocks for feedback.
- **Settings › Web server** lists every web page and port (web remote, API, TCP, moderator, Video Cue, mixer, teleprompter, inbox, tally, Backstage link) with copy / new link, an on/off switch each and **Check all**.
- **Web remote** works on a laptop, iPad or phone; **tally** pages show red / green per camera and cannot switch anything.
- **MIDI**: learn mode, templates and LED tally. **Videohub** routing and **HyperDeck** transport (several of each, off by default).

## Tested so far

Confirmed working on Apple Silicon:
- SRT in/out
- RTMP in/out
- NDI® send/receive (NDI 6)
- Built-in FaceTime camera, iPhone camera and a low-cost **USB HDMI capture card** are detected
- **Blackmagic DeckLink:** SDK build integration and input/output configuration are implemented; physical hardware validation is pending
- Web browser input with audio
- Media and list playback
- H.264 recording with multitrack audio
- Layers and LUTs
- Broadcast delay
- vMix-compatible API with Companion-style clients
- Recording A/V sync (2.8.9): media files and Test Signal within ±6 ms at 23.976–59.94 fps
- Test Signal: frame-exact countdown and same-sample beeps in recordings at 23.976, 25, 29.97, 50 and 59.94 fps

Known limits:
- HyperDeck, Videohub and X-Touch support was tested with simulated devices; reports from real hardware are welcome.

**Please help test.** It's a beta, and I can only test what's on my desk:
- Your capture cards and cameras
- Real-world SRT / RTMP / NDI links (LiveU, OBS, other switchers)
- Companion / Stream Deck
- Multi‑hour shows
- Other Mac models

"It works on my M2 Air with an Elgato" is a great report too. → **[Open an issue](https://github.com/HongMix/HongMix/issues/new/choose)**

## FAQ

**I use vMix on Windows. Can I work the same way on a Mac?**
HongMix borrows vMix's layout and API with deep respect, so the workflow feels familiar on a Mac. It isn't meant to replace vMix, which is an excellent product. It's for the times when all you have is a MacBook.

**Is there a free live switcher for MacBook with SRT and NDI?**
Yes, that's exactly what HongMix is:
- SRT listener/caller in and out, with link stats
- NDI® in/out
- RTMP in/out
- Recording
- All in one free installer

**Does it work with Bitfocus Companion and Stream Deck?**
Yes. HongMix speaks the vMix HTTP (8088) and TCP (8099) API, so the Companion vMix module connects by pointing it at your Mac's IP.

**Can I use LiveU / SRT feeds, capture cards, DeckLink or an iPhone as a camera?**
- SRT feeds (e.g. LiveU): connect as caller or listener.
- Blackmagic DeckLink: SDK integration and input/output configuration are implemented; physical hardware validation is pending.
- USB HDMI capture cards: standard (UVC) cards show up as cameras. A low-cost USB card has been confirmed; Elgato, Magewell and others should work the same way, and reports are welcome.
- iPhone: works via Continuity Camera.

**How do I check lip sync and left/right on a new setup?**
Add a **Test Signal** (2.8.8), put it on Program and look at the far end: the white flash and the beep should arrive together, and the left beep should come with the lit **L** box. The gap between them is the A/V offset of that path.

**Is it OBS?**
No. OBS is a great streaming encoder. HongMix is a production switcher in the vMix tradition: Preview/Program, transitions, overlays, multi-bus audio, titles and a control API.

**Which Macs?** Any Apple Silicon Mac on macOS 14 or later. Intel Macs are not supported.

## Install

### Requirements

| | Needed |
|---|---|
| **Mac** | Apple Silicon (M1 or later). Intel Macs are not supported. |
| **macOS** | 14 Sonoma or later. Live captions use a newer engine on macOS 26; AI Upscaling needs macOS 26. |
| **NDI®** | Nothing to install: the NDI 6 runtime is inside the app (2.8.x ships NDI 6.4). NDI Tools are optional, for testing. |
| **DeckLink / UltraStudio** | Blackmagic **Desktop Video** driver. |
| **OMT input** | `libomt.dylib` and `libvmx.dylib` (v1.0.0.19) in `/usr/local/lib`, see the [manual](docs/manual/HongMix-Manual.en.md#omt). |
| **Live captions** | Speech Recognition permission. Recognition runs on the Mac. |
| **Remote Guests** | Internet (it uses the external VDO.Ninja service). Off by default. |

1. Download the latest **HongMix DMG or PKG** from [Releases](https://github.com/HongMix/HongMix/releases/latest). Requires macOS 14+ and an Apple Silicon Mac. The PKG is recommended; it installs into Applications.
2. Double‑click it and install.
3. The first time you open HongMix, right‑click it in Applications → **Open** → **Open**. It isn't notarized by Apple yet, so macOS asks once.

Manuals: [English](docs/manual/HongMix-Manual.en.md) · [한국어](docs/manual/HongMix-Manual.ko.md) (plain-text copies: `docs/HongMix-Manual-EN.txt`, `docs/HongMix-설명서.txt`)

### Extra installs and setup

| You want to use | What to do | Otherwise |
|---|---|---|
| Everything basic (cameras, SRT/RTMP, NDI, web browser, recording, streaming, Test Signal) | Nothing. It's all in the installer | — |
| **OMT input** | Install `libomt.dylib` and `libvmx.dylib` as described in the [English manual](docs/manual/HongMix-Manual.en.md#omt); allow Local Network | Add Input › OMT says the library was not found |
| **Blackmagic DeckLink cards** | Install Blackmagic **Desktop Video** from Blackmagic Support | No DeckLink devices listed |
| **Companion / Stream Deck** | **Settings › Web server**: remote control on; allow **Devices on the network**. The vMix module works as before | No connection; **Links only** does not permit Companion |
| **HongMix Companion module** | Companion 5.1+, Node.js 22 and a locally packaged module; see the manual. This install path has **not yet been verified by us** | Use the existing vMix module instead |
| **Web remote, Talent / Video Cue / Mixer links** | Remote control on in **Settings › Web server**; choose **Links only** if only protected links should open | Links do not open |
| **HyperDeck / Videohub** | Settings › Blackmagic: turn on **Use HyperDecks** / **Use Videohub routers**, then add each device by address (ports 9993 / 9990) | Tools stay hidden |
| **X-Touch / Mackie Control** | Settings › MIDI: turn on Mackie Control and pick the port | Faders do not move |
| **Desktop Capture** | Allow Screen & System Audio Recording, then reopen HongMix | Screen Recording permission warning |
| **Google Sheets data source** | Share the sheet as **Anyone with the link** | HTTP 401/403 |

## macOS permissions

HongMix asks macOS the first time you use each feature (System Settings › Privacy & Security):

| Feature | Permission |
|---|---|
| Desktop Capture input, system audio | **Screen & System Audio Recording** |
| Camera / capture-card input | Camera |
| Audio Input (microphone, interface), capture-card audio | Microphone |
| NDI and OMT discovery, SRT/RTMP receive, remote control, Companion | Local Network |
| Live captions | Speech Recognition |
| Do Not Disturb on open/quit (optional) | Approve the HongMix shortcut once (Shortcuts) |

HongMix does not use Accessibility permission. After switching a permission on, **quit and reopen HongMix**; macOS applies screen recording only when an app starts.

**Desktop Capture says "Screen Recording permission needed" although HongMix is switched on?**
macOS ties the permission to the app's signature. Releases are ad-hoc signed (not notarized yet), so after an update
macOS may treat HongMix as a new app while System Settings still shows the old "HongMix" switched on. Fix it once per update:

1. Quit HongMix.
2. In Terminal: `tccutil reset ScreenCapture com.hongseunghoon.HongMix` (clears HongMix's entry only).
3. Open HongMix, add **Desktop Capture**, choose **Open System Settings** and switch HongMix on.
4. Quit and reopen HongMix.

## Build from source

### Prerequisites

| | Version / source |
|---|---|
| Mac | Apple Silicon, macOS 14 or later (the app targets macOS 14.0, arm64 only) |
| Toolchain | Apple Command Line Tools with a Swift 6 compiler (built in Swift 5 language mode; tested with Swift 6.4). Full Xcode is not required. |
| Homebrew | `pkgconf srt dav1d opus libvpx openssl@3` (installed by `build-ffmpeg-lgpl.sh`), `cmake` (CEF), `dylibbundler` and `xcodegen` (installed by `make-dmg.sh`) |
| FFmpeg | LGPL build from source, `scripts/build-ffmpeg-lgpl.sh` → `build/ffmpeg-lgpl` (FFmpeg 8.0 by default, or `FFMPEG_VERSION`) |
| CEF | `scripts/fetch-cef.sh` → `ThirdParty/cef` (current stable macOS arm64 minimal build). Without it the browser input is missing. |
| NDI SDK for Apple | 6.4.0 or newer in `/Library/NDI SDK for Apple`. `make-dmg.sh` bundles its runtime and stops if it is older. |
| DeckLink SDK | Desktop Video SDK (16.0 tested), `Mac/include` copied to `ThirdParty/DeckLinkSDK/include` |
| OMT | Optional, `scripts/fetch-omt.sh`; public releases do not bundle it |

A fresh clone still builds without CEF, the DeckLink SDK or `build/ffmpeg-lgpl`, but the app then silently lacks the browser input or DeckLink. Check the build log before you ship a build.

```bash
xcode-select --install                 # Command Line Tools (Xcode not required)
./scripts/build-ffmpeg-lgpl.sh         # LGPL FFmpeg → build/ffmpeg-lgpl (once)
./scripts/fetch-cef.sh                 # Chromium Embedded Framework → ThirdParty/cef (once)
./scripts/build-cli.sh                 # → build/cli/HongMix.app
./scripts/make-dmg.sh                  # → build/dist/HongMix-<version>.dmg / .pkg
brew install ffmpeg srt pkgconf        # needed by scripts/test-all.sh
bash scripts/test-all.sh               # CI runs the same app-free tests
HONGMIX_SIGN_ID="Apple Development: …" ./scripts/build-cli.sh  # optional fixed signing identity
./scripts/fetch-omt.sh                 # optional OMT libraries for your own build
```

`make-dmg.sh` signs ad-hoc by default. To keep macOS permissions across your own local builds, create a code-signing
certificate, set it to *Always Trust for code signing* in Keychain Access and build with `SIGN_ID="<certificate name>"`.
Don't use a self-signed certificate for public releases: Macs that don't trust it won't apply Screen Recording permission.

Optional SDKs (not included in this repository):
- [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/): accept its license yourself. `make-dmg.sh` bundles
  the installed runtime and stops if it is older than 6.4.
- Blackmagic DeckLink SDK: see `ThirdParty/DeckLinkSDK/README.md`
- CEF for the web browser input: `scripts/fetch-cef.sh`

Public releases do not bundle the OMT libraries; users install them themselves (see **Extra installs**).

## Remote control & security

Remote control is **off by default**. Enable it in **Settings › Web server** if you use Companion, Stream Deck or the web remote. When enabled, use its security settings to limit HTTP 8088 / TCP 8099:
- Network / this Mac only
- IP allow list
- Web/HTTP password
- **Links only**: other devices reach only the key-protected Talent Cue, Video Cue and Audio Mixer links, plus tally. Companion, Stream Deck and the web remote from another device require **Devices on the network**.
- Each web page has its own on/off switch; **New link** makes a new key and the old link stops working.
- Optional: with a password set, restrict TCP 8099 to this Mac and the listed IPs. This is off by default so an existing Companion on another Mac keeps working.

Cross‑site requests from other websites in a browser are always blocked.

## Feedback

Bugs, ideas, "this is awkward", "this saved my show": everything is welcome in **[Issues](https://github.com/HongMix/HongMix/issues)**. My e‑mail isn't published here to avoid spam.

## License & notices

- Third‑party components: [`docs/THIRD-PARTY-NOTICES.txt`](docs/THIRD-PARTY-NOTICES.txt)
- FFmpeg is built as **LGPL v3** (no GPL parts) and dynamically linked.
- NDI® is a registered trademark of Vizrt NDI AB. HongMix is not a product of NDI.
- DeckLink is a trademark of Blackmagic Design Pty Ltd.
- vMix is a trademark of StudioCoast Pty Ltd. HongMix is an independent project, made out of respect for vMix, and is not affiliated with or endorsed by StudioCoast. No vMix code or assets are used.
