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
  <a href="https://github.com/HongMix/HongMix/releases/tag/v2.8.5"><b>⬇️ Download HongMix 2.8.5</b></a>
  &nbsp;·&nbsp; <a href="README.ko.md">한국어</a>
  &nbsp;·&nbsp; <a href="https://github.com/HongMix/HongMix/issues">Feedback</a>
</p>

> **If macOS shows “Move to Trash” or “Cancel” on first launch:** open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Advanced users can instead run `xattr -dr com.apple.quarantine /Applications/HongMix.app`. HongMix is ad-hoc signed and not yet notarized.

### Latest update · 2.8.5
- **Web server:** every web page and port in one settings page, with its own switch, copy/new-link controls and self-check.
- **Web pages:** full-screen moderator view, phone layouts for Mixer, Video Cue, Remote and Tally, and captions in 37 languages.
- **2.8.4 Recovery & Storage:** restore outputs and overlays after a Backstage restart, detect freezes, manage storage and move selected recordings to Trash.
- **2.8.3 Mixer & X-Touch:** Mackie Control motor faders, scribble strips and tally; add audio channels separately; rename mixer strips and show input numbers.
- **2.8.2 Streaming & EQ:** platform recommendations, one-window streaming settings, 9:16 / 1:1 reframing, detailed parametric EQ and a live spectrum.
- See the [full 2.8.5 notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.5).

HongMix 2.8.5 includes community contributions from [@otiumvisuals](https://github.com/otiumvisuals), plus review and live-safety fixes — thank you! Render-thread improvement ideas came from Hawk_Super on Reddit.

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.5/01-webserver-en.png" alt="HongMix 2.8.5 Web server settings" width="100%"><br><sub>Every web page and port in one place</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.5/02-bottombar-en.png" alt="HongMix 2.8.5 bottom bar" width="100%"><br><sub>Cleaner bottom bar</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.4/01-storage-en.png" alt="HongMix 2.8.4 storage settings" width="100%"><br><sub>Storage and recording cleanup</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.4/03-recovery-settings-en.png" alt="HongMix 2.8.4 recovery settings" width="100%"><br><sub>Automatic show recovery</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.3/01-xtouch-midi-settings-en.png" alt="HongMix 2.8.3 X-Touch settings" width="100%"><br><sub>Mackie Control / X-Touch mixer</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.3/02-mixer-channel-name-en.png" alt="HongMix 2.8.3 mixer channel name" width="100%"><br><sub>Mixer strip names and input numbers</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.2/01-stream-settings-en.png" alt="HongMix 2.8.2 streaming settings" width="100%"><br><sub>One-window streaming settings</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.2/03-detailed-eq-spectrum-en.png" alt="HongMix 2.8.2 detailed EQ" width="100%"><br><sub>Detailed EQ and live spectrum</sub></td>
  </tr>
</table>

<details>
<summary><b>All 33 screenshots from 2.8.2–2.8.5</b></summary>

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
</table>

</details>

### 1.4.2
- **Display output fixed for macOS Spaces:** Output Window and borderless Display Fullscreen stay on the active desktop. The green button fills the current display without creating a stranded black full-screen Space; Esc, double-click or right-click returns to a window.
- **Focused output settings:** Record, External (NDI / DeckLink) and Stream each have their own settings window. External also routes Output 2–4; Stream includes dual-path backup controls.
- **Monochrome operator skin:** a restrained black-and-white skin uses colour only for Preview, Program, ON AIR and warnings. The original skin remains available in Settings.
- **Monitoring workflow:** Display settings, Replay and Scopes are now direct bottom-bar controls. Statistics & Monitoring runs in an independent movable window.
- **Validated:** the display regression suite passed 16/16 steps in both normal and macOS full-screen switcher states. Multi-display hardware testing is still pending.
- Public screenshots use generated test patterns only—no people, third-party programme footage or stream keys. See the [English release notes](docs/RELEASE-NOTES-1.4.2.md) or [한국어 릴리스 노트](docs/RELEASE-NOTES-1.4.2.ko.md).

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
| **Inputs** | Cameras & capture cards (FaceTime, iPhone Continuity, USB HDMI), **SRT** listener/caller/rendezvous, **RTMP** server, URL/UDP/HLS, **NDI®**, **Blackmagic DeckLink**, **OMT** (external libomt), media and **List** inputs, images/PDF, titles, **Clock**, screen/window capture, **web browser** (Chromium, with audio), audio devices, per-input **Never on air** |
| **Switching** | Cut, 4 transition slots, T‑bar, stingers, **8 overlay channels**, FTB, **triggers**, **rundown (cue sheet)**, scheduler, Quick Play, Video Cue lists/groups |
| **Picture** | Metal GPU compositing, **layers** (2/4/9/16‑split, PIP), MultiLayouts, color correction, classic/advanced chroma key, AI background removal, **3D LUTs (.cube)**, output rotation/mirroring, **scopes** |
| **Audio** | Master + buses A–G, per-input bus send levels, bus names/colors, input noise reduction, **detailed parametric EQ + live spectrum**, compressor / gate / delay, experimental **Audio Unit effects**, **auto ducking**, EBU R128 **LUFS**, per-channel interface inputs, **Mackie Control / X-Touch** motor faders and scribble strips, headphone monitor |
| **Output** | Per-output source/overlay selection, RTMP / SRT with **dual path** and **return feed**, platform recommendations, **9:16 / 1:1 reframing**, recording (H.264 / HEVC / ProRes) with resolution/half-fps and **multitrack audio**, **broadcast delay + DUMP**, MultiCorder, NDI/DeckLink, MultiView/Talent/display windows, independent canvas size and frame rate |
| **Ops tools** | Pre‑flight check, USB speed warning, SRT dashboard, incident blackbox, redacted app log, three session backups, **freeze detection and automatic show recovery**, storage and recording cleanup, live captions/translation, Replay, data sources, Video Cue, Talent Cue |
| **Control** | vMix‑compatible HTTP 8088 / TCP 8099 API, Companion module and `/companion.json`, phone tally, web remote, protected Video Cue/Audio Mixer/Talent links, **one-page web-server controls and self-check**, per-page switches, full-screen moderator page, **37 caption languages**, **access control** (local/network/links-only, IP allow list, password) |
| **Language** | English / 한국어, switchable live |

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

**Is it OBS?**
No. OBS is a great streaming encoder. HongMix is a production switcher in the vMix tradition: Preview/Program, transitions, overlays, multi-bus audio, titles and a control API.

**Which Macs?** Any Apple Silicon Mac on macOS 14 or later. Intel Macs are not supported.

## Install

1. Download the latest **HongMix DMG or PKG** from [Releases](https://github.com/HongMix/HongMix/releases/latest). Requires macOS 14+ and an Apple Silicon Mac.
2. Double‑click it and install.
3. The first time you open HongMix, right‑click it in Applications → **Open** → **Open**. It isn't notarized by Apple yet, so macOS asks once.

Manuals: `docs/HongMix-Manual-EN.txt` (English) · `docs/HongMix-설명서.txt` (Korean)

### Extra installs and setup

| You want to use | What to do | Otherwise |
|---|---|---|
| Everything basic (cameras, SRT/RTMP, NDI, web browser, recording, streaming) | Nothing. It's all in the installer | — |
| **OMT input** | Install `libomt.dylib` and `libvmx.dylib` as described in the [English manual](docs/manual/HongMix-Manual.en.md#omt); allow Local Network | Add Input › OMT says the library was not found |
| **Blackmagic DeckLink cards** | Install Blackmagic **Desktop Video** from Blackmagic Support | No DeckLink devices listed |
| **Companion / Stream Deck** | Settings › Network › Remote control on; allow **Devices on the network**. The vMix module works as before | No connection; **Links only** does not permit Companion |
| **HongMix Companion module** | Companion 5.1+ and a locally packaged module; see the manual. This install path has **not yet been verified by us** | Use the existing vMix module instead |
| **Web remote, Talent / Video Cue / Mixer links** | Remote control on; choose **Links only** if only protected links should open | Links do not open |
| **Desktop Capture** | Allow Screen & System Audio Recording, then reopen HongMix | Screen Recording permission warning |
| **Google Sheets data source** | Share the sheet as **Anyone with the link** | HTTP 401/403 |

## macOS permissions

HongMix asks macOS the first time you use each feature (System Settings › Privacy & Security):

| Feature | Permission |
|---|---|
| Desktop Capture input, system audio | **Screen & System Audio Recording** |
| Camera / capture-card input | Camera |
| Audio Input (microphone, interface) | Microphone |
| NDI and OMT discovery, remote control, Companion | Local Network |

After switching a permission on, **quit and reopen HongMix**; macOS applies screen recording only when an app starts.

**Desktop Capture says "Screen Recording permission needed" although HongMix is switched on?**
macOS ties the permission to the app's signature. Releases are ad-hoc signed (not notarised yet), so after an update
macOS may treat HongMix as a new app while System Settings still shows the old "HongMix" switched on. Fix it once per update:

1. Quit HongMix.
2. In Terminal: `tccutil reset ScreenCapture com.hongseunghoon.HongMix` (clears HongMix's entry only).
3. Open HongMix, add **Desktop Capture**, choose **Open System Settings** and switch HongMix on.
4. Quit and reopen HongMix.

## Build from source

```bash
xcode-select --install                 # Command Line Tools (Xcode not required)
./scripts/build-ffmpeg-lgpl.sh         # LGPL FFmpeg → build/ffmpeg-lgpl (once)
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

Remote control is **off by default**. Enable it in **Settings › Network › Remote Control** if you use Companion, Stream Deck or the web remote. When enabled, use its security settings to limit HTTP 8088 / TCP 8099:
- Network / this Mac only
- IP allow list
- Web/HTTP password
- **Links only**: other devices reach only the key-protected Talent Cue, Video Cue and Audio Mixer links, plus tally. Companion, Stream Deck and the web remote from another device require **Devices on the network**.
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
