<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

# 1. Installation and first launch

FFmpeg, SRT, the NDI 6 runtime and the Chromium web engine are built into the app. The only things you may need to install separately are the DeckLink driver and (if you use it) the OMT libraries.

## Option A: PKG installer (recommended)

1. Download the latest **HongMix-2.9.x.pkg** from [Releases](https://github.com/HongMix/HongMix/releases/latest). You can verify the file with the `SHA256.txt` next to it.
2. Double-click the PKG. If you get an "unidentified developer" warning, right-click the file → **Open** → **Open**. (Or use **Open Anyway** in **System Settings › Privacy & Security**.)
3. Click **Continue** → **Install**. HongMix is installed in the **Applications** folder.

## Option B: DMG

1. Open **HongMix-2.9.x.dmg**.
2. Drag **HongMix** into the **Applications** folder.

> [!TIP]
> To replace an installed HongMix, the PKG is the safer choice. Quit HongMix completely with **⌘Q** first. Your settings and projects are kept.

## First launch

HongMix is not notarized by Apple yet, so macOS checks it once.

1. In the **Applications** folder, right-click **HongMix** → **Open**.
2. Click **Open** in the warning dialog. From then on it opens normally.
3. On the first launch the **Pre-show Check** window appears ([Chapter 11](11-on-air-safety.md#pre-show-check)). Look over the Mac and network status, then close it.

## Permissions

macOS asks for permission the first time you use a feature. If you clicked **Don't Allow** by mistake, change it in **System Settings › Privacy & Security**.

| Permission | When it is needed |
|---|---|
| Camera | Camera and capture-card inputs |
| Microphone | Microphone and audio inputs, capture-card audio |
| Screen & System Audio Recording | Only for Desktop Capture (screen or window capture) inputs |
| Local Network | NDI and OMT discovery, remote control, Companion, HyperDeck and Videohub |
| Speech Recognition | Only when you start live captions |

## Extra installs and settings

| Feature | What to do | If you skip it |
|---|---|---|
| Camera, SRT/RTMP, NDI, Web Browser, recording and streaming | Nothing | — |
| **Blackmagic DeckLink / UltraStudio** | Install the Blackmagic **Desktop Video** driver | DeckLink devices don't appear |
| **OMT input** | Install the two OMT libraries ([OMT](03-inputs.md#omt)) and allow Local Network | Shows that `libomt` cannot be found |
| **Web remote, Companion, Stream Deck, phone links** | **Settings › Web server › Enable remote control** ([Chapter 12](12-web-remote.md#enable-remote-control)) | Nothing can connect |
| **HyperDeck and Videohub** | Turn them on and add devices in **Settings › Blackmagic** ([Chapter 14](14-hyperdeck-videohub.md)) | Menus and windows are hidden |
| **Remote Guests (VDO.Ninja)** | Turn on in **Settings › General › Extra features**. Needs internet | The button and input type are hidden |
| **Auto recovery** | Turn on **Settings › General › Crash safety net › Backstage** ([Chapter 11](11-on-air-safety.md#auto-recovery-backstage)) | HongMix does not restart after a crash |
| Screen capture | Allow Screen & System Audio Recording, then relaunch | A permission message appears |
| Google Sheets data source | Share as **Anyone with the link** | HTTP 401/403 |

## First install checklist (2.9.0)

HongMix **starts fine with no hardware at all.** A missing prerequisite never blocks the app; only that input type says it can't be found. Prepare only what you use.

| If you use | What you need | Where it lives |
|---|---|---|
| NDI | **Nothing.** The NDI runtime is bundled in the app. Just allow Local Network | Inside the app |
| Blackmagic DeckLink / UltraStudio | Install the Blackmagic **Desktop Video** driver first | Blackmagic's support site |
| OMT | Install two files, **libomt** and **libvmx**, into `/usr/local/lib` ([OMT](03-inputs.md#omt)) | `/usr/local/lib` |
| Camera, microphone, screen capture, speech recognition | Allow the macOS permission ([Permissions](#permissions)) | System Settings › Privacy & Security |

1. Install with the PKG (or DMG) and open it once with **right-click › Open**.
2. Each time a permission prompt appears, **Allow** only the features you use. You can change them later in **System Settings › Privacy & Security**.
3. If you use DeckLink, install Desktop Video, then quit HongMix with ⌘Q and reopen it.
4. Open the **Pre-show Check** ([Chapter 11](11-on-air-safety.md#pre-show-check)) and make sure nothing is red.

> [!TIP]
> With no equipment, a laptop alone is enough to practice layouts, recording and A/V sync with **Add Input › Test Signal** and file inputs.

---

[← 0. HongMix at a glance](00-at-a-glance.md) · [Contents](README.md) · [2. The main window →](02-main-window.md)
