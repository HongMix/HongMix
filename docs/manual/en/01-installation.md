<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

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

## Try a demo project (3.0.1, new shows in 3.0.7)

<img src="../../screenshots/3.0.1/demo-window-en.png" width="560" alt="Try a Demo Project window">

You can try HongMix right away without any cameras.

1. Open **Help › Try a Demo Project…**.
2. Pick a show. Each opens with a shot in Program, the next one in Preview and its titles already on air:

   | Show | What you can try | Download |
   |---|---|---|
   | **News** | Breaking news strap, ticker and weather table from a data source, clock, anchor with a footage box over the shoulder, reporter 2-box | about 53 MB |
   | **Talk Show** | Four angles from two cameras (Virtual PTZ), face follow, 2-box, opening title, name titles, break screen with countdown | about 13 MB |
   | **Sports** | Four cameras, Replay A and B, scoreboard with a running clock, player title, half-time screen | about 44 MB |
   | **Concert** | Five cameras, 3×3 MultiView with waveform and audio meters, song title, lyrics, ME 2 for a stage LED screen | about 45 MB |
   | **Basic (offline)** | Test signal, opening title, lower third, LIVE logo | none |

3. Click **Start Demo**. The free Pexels clips are downloaded once to `~/Movies/HongMix/Demo`. If a clip can't be downloaded, Basic still works.
4. The top bar shows **● Demo**. When you're done, click **Back to My Project**.

- **Try this:** News: AUTO brings in the reporter 2-box. Talk Show: overlay 3 and 4 are the guest's and host's names. Sports: start REC in the Replay window, then overlay 4 shows the REPLAY tag. Concert: overlay 3 is the lyrics; the next text preset is the next line.
- The names, teams, towns and songs are made up.
- A demo can't start while on air or recording. Streaming, recording, NDI, OMT and DeckLink outputs are all off in the demo.
- Your project is saved first and comes back exactly as it was. If you create or open another project during the demo, the saved one is kept as `demo-return-<time>.bmix`.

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

## Uninstall or reset to defaults

### Reset the settings only

The app stays; all app settings (language, every Settings option, shortcuts, MIDI, presets, web server) go back to their defaults. Your project files and recordings are not touched.

1. Save the project (**File › Save Project…**). To keep shortcuts, MIDI and presets, back them up first with `defaults export` ([Chapter 18](18-projects-and-backups.md#what-a-project-holds-and-what-stays-on-the-mac)).
2. Quit HongMix with **⌘Q**.
3. In Terminal:
   ```bash
   defaults delete com.hongseunghoon.HongMix
   defaults delete com.hongseunghoon.HongMix.backstage
   ```
   The second line may say the domain doesn't exist if you never used Backstage. That is fine.
4. HongMix reopens the last session at launch. To start with an empty project as well, move `~/Library/Application Support/HongMix/last-session.bmix` out of that folder (for example to the Desktop).

### Uninstall

1. Quit HongMix with **⌘Q**. A normal quit also stops **HongMix Backstage**.
2. Move **HongMix** from the **Applications** folder to the Trash. The Backstage helper is inside the app, so it goes with it.
3. Delete the settings with the two `defaults delete` lines above.
4. In Finder, **Go › Go to Folder…** (⇧⌘G) and move these folders to the Trash:

| Folder | What's inside |
|---|---|
| `~/Library/Application Support/HongMix` | Last session and session backups, saved title templates, slide cache, web-page logins, auto-recovery state |
| `~/Library/Caches/com.hongseunghoon.HongMix` | App cache |
| `~/Library/Caches/HongMix` | Disk buffer for broadcast delay (only if you used it) |
| `~/Library/Logs/HongMix` | Log files |

5. **Your own data: keep or remove it on purpose.** Uninstalling doesn't touch these:
   - `~/Movies/HongMix`: recordings, replay buffer (`Replay`), MultiCorder takes, black box records (`Incidents`), Video Cue inbox, caption SRT files
   - `~/Movies/HongMix Highlights`: exported replay clips
   - Any other recording or replay folder you chose, and your `.bmix` project files

6. Optional:
   - OMT libraries, if you installed them only for HongMix: see [OMT](03-inputs.md#omt) for the remove command.
   - If you approved the Do Not Disturb shortcut, delete **HongMix Focus** in the Shortcuts app.
   - Forget the PKG install record: `pkgutil --forget com.hongseunghoon.HongMix.pkg` (may need `sudo`).
   - Reset the macOS permissions you gave HongMix: `tccutil reset All com.hongseunghoon.HongMix`.

---

[← 0. HongMix at a glance](00-at-a-glance.md) · [Contents](README.md) · [2. The main window →](02-main-window.md)
