<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 2. The main window

<img src="../../screenshots/2.9.0/01-main-en.png" width="640" alt="HongMix main switcher window">

The main window has the layout broadcast switchers use: PREVIEW and PROGRAM on top, the transition buttons between them, and the input tiles and audio mixer below.

| Area | Role |
|---|---|
| **PREVIEW** (left monitor) | What goes out next. Get the next scene ready here. |
| **PROGRAM** (right monitor) | What is on air right now. This is what goes to streams, recordings and external outputs. |
| **Transition column** (between the monitors) | **Quick Play**, **CUT**, 4 transition buttons, **OVERLAY 1–8**, Stinger, **T-Bar**, **FTB** |
| **Input tiles** (bottom) | One tile per input. Click one to send it to Preview. |
| **Audio Mixer** (right) | Master, buses, and a channel strip for every input with audio |
| **Bottom bar** | Add input, output buttons, tool-window buttons (table below) |
| **Top bar** | **FPS**, **Render**, **Max**, **Drop**, **Do Not Disturb**, stream and record indicators, warning bands |

## Top bar

<img src="../../screenshots/2.9.0/topbar-en.png" width="640" alt="Top bar">

- **Render** is the time it took to draw one frame. It is healthy when it is below the frame time (59.94p ≈ 16.7 ms, 50p = 20 ms). **Max** is the slowest recent value and **Drop** is the number of output frames dropped.
- While streaming or recording, the **ON AIR** and **REC** indicators light up. If you turn on **Settings › General › Safety › ON AIR shows the stream connection**, ON AIR turns into an orange **NOT CONNECTED** when streaming is on but every stream connection has dropped.
- Bands can appear across the top:
  - **Orange band — keyboard control is in another app**: during a show, HongMix is not the front app, so shortcuts don't work. Click the band to return to HongMix. Companion, MIDI and the web API keep working.
  - **Display lag / Mac Cleanup band**: see [Mac cleanup in Chapter 11](11-on-air-safety.md#mac-cleanup-and-system-health-banner).
  - **Red band — auto recovery in progress**: see [Auto recovery in Chapter 11](11-on-air-safety.md#auto-recovery-backstage).

## Bottom bar

<img src="../../screenshots/2.8.5/02-bottombar-en.png" width="640" alt="Bottom bar">

| Button | What it does |
|---|---|
| **Add Input** | Opens the Add Input window (⌘I) |
| **REC** | Start/stop recording. Gear = Recording Settings |
| **EXTERNAL** | Start/stop NDI, OMT and DeckLink output. Gear = External Output Settings |
| **STREAM** | Start/stop streaming. Gear = Streaming Settings |
| **DISPLAY** | Turn full-screen monitor output on/off. Gear = display settings |
| **Replay** | Instant Replay window |
| **Scopes** | Waveform, vectorscope and histogram window |
| **MultiView** | MultiView editor |
| Slider icon (right end) | Show/hide the Audio Mixer |
| **⋯ Tools** (far right) | **Start MultiCorder**, **MultiCorder Settings…**, **All Outputs…**, the windows **PTZ**, **Camera Control (CCU)**, **Talent Cue**, **Video Cue**, **H Title Desk**, **MultiLayouts** and **Remote Guests** (only when the option is on), **Overlay Settings…**, **Rundown / Cue Sheet**, **Scheduler…**, **Captions…**, **Pre-flight Check…**, **Status Board / Black Box…**, **Save Snapshot** |
| Bar-graph icon (far left) | **Statistics & Monitoring** window (fps per input, late frames, 2-minute graph) |

> [!NOTE]
> In the default skin, **Black & White**, the output buttons read **REC / EXTERNAL / STREAM / DISPLAY**; in the older **Default** skin they read **Record / External / Stream / Display**. Choose a skin in **Settings › Appearance › Skin**.

## Menu bar

- **HongMix** menu: **Settings…** (⌘,), **Audio Unit plugins…**, **Pre-show Check…**, **Show Log**, **Quit HongMix**.
- **File**: **Turn On Features…** (⌘N, 3.0.1), **New Project…** (no shortcut, 3.0.1, asks first; same as the **[New]** button at the top left of the top bar), **Open Project…** (⌘O), **Open Recent** (last 10, 3.0.1), **Save Project…** (⌘S), **Close Window** (⌘W). Projects autosave every 5 seconds and keep the 3 most recent session backups.
- **The switcher window's red close button** (3.0.1): by default it only hides the window; outputs, recording and streaming go on. Click the Dock icon or choose **Window › HongMix** to bring it back. Turn on **Settings › General › Red close button quits HongMix** to make it quit like ⌘Q (asks while outputs run, the session is saved).
- **View › Modules**: add modules when the modules layout is on ([Appearance in Chapter 15](15-settings.md#appearance)).
- **Window**: all the tool windows (Rundown, Data Sources, Audio Mixer, Replay, Scopes, PTZ Control, MultiView, Talent Cue, Remote Studio, Teleprompter, Scripts, Video Cue, MultiLayouts, plus Videohub, HyperDeck and Remote Guests when enabled), and **Zoom In** (⌘+) / **Zoom Out** (⌘−) / **Actual Size** (⌘0) for the interface.
- **Tools**: appears next to Window only when **Settings › General › Extra features › Tools menu and ToolViewer** is on. It gathers the tool windows in one place, and **ToolViewer** (⇧⌘T) shows up to 4 tools on one screen (handy on a second monitor).

<p align="center"><img src="../../screenshots/3.0.0/d-toolviewer-en.png" width="760" alt="ToolViewer"></p>

> [!TIP]
> **Use it when — interface zoom**
> Text is too small on a 4K monitor, or tiles overflow on a laptop screen: adjust with ⌘+ / ⌘−. It only zooms as far as fits on the screen.

## Turn On Features (⌘N)

<p align="center"><img src="../../screenshots/3.0.1/features-en.png" width="760" alt="Turn On Features window"></p>

Turn on the features you want in one place. Open it with **File › Turn On Features…** (⌘N), the top of the Tools menu, or the **[Turn On Features…]** button on the start window. This window never changes the project, outputs or recording.

**Example: to use a HyperDeck**
1. Press ⌘N.
2. On the HyperDeck row, click **[Turn On & Open]**.
3. The HyperDeck window opens. From then on, **[Open]** brings it up directly.

<p align="center"><img src="../../screenshots/3.0.1/features-turn-on-open-ko.gif" width="760" alt="Turn On & Open in action"></p>

- 41 features are grouped as **Audio / Cameras / Graphics & Show / Devices & Links / Monitoring / Labs**. Use the search field at the top; the badge at the top right shows whether you are on air.
- Each row has an icon, a name, a status line (for example "Recording 3 · Connected 4", "In a call: 2", "Not in use") and one button.

| State | Button |
|---|---|
| Off | **[Turn On & Open]** (turns it on and opens its window) |
| Feature without a window | **[Turn On]** → shows "On" |
| On | **[Open]**, or **[Forward]** if its window is already open |

- To turn one off, use the row's **…** menu › **[Turn Off…]**. It asks "Turn it off?" once. Tool windows (the Tools-menu tools) have no off; the ✕ on a window only closes the window.
- Module features have a row option **Attach below the main window** (off by default).
- **Labs** features carry a yellow **experimental** badge and ask once on first enable: "This is an experimental feature. Try it before you go on air." They share one setting with the matching Settings switch, and rows marked "needs restart" apply after a restart.

<p align="center"><img src="../../screenshots/3.0.1/features-labs-en.png" width="760" alt="Labs features"></p>

### Why can't I turn it off?

While a feature is in use, its row shows a **🔒** and the reason, and turning it off is blocked. This protects your show.

<p align="center"><img src="../../screenshots/3.0.1/features-locks-en.png" width="760" alt="Locked features"></p>

| Locked when | Reason |
|---|---|
| HyperDeck | Recording or playing |
| Videohub | Routing in use |
| Remote Guests | A guest is in a call |
| ME 2 | Used on air |
| Replay | Replay is recording |
| Audio player, Video Cue | Playing on PGM |

- With **Lock all turning off while on air** (bottom of the window, on by default), every feature's off is locked while you stream or record.
- The off switches in Settings (Remote Guests, Videohub, HyperDeck, ME 2) follow the same locks.
- The lock lifts when you stop using it (for example, stop the recording).

> Turn On Features is based on PR #142 by Niels Gietelink (@otiumvisuals), reshaped for HongMix. Thank you!

## Working with input tiles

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


## Bottom bar in 3.0.0

The Audio Mixer toggle and the **⋯ Tools** menu sit together at the **right end** of the bottom bar, so the output buttons stay in one row on the left.

**Step by step**
1. Show or hide the mixer: click the slider icon at the right end (second from the right).
2. Open a tool window: click **⋯ Tools** (far right) › **Camera Control (CCU)**, **H Title Desk**, **PTZ**, **Talent Cue**, **Video Cue**, **MultiLayouts** … The **Audio Player** opens from the menu bar: **Tools › Audio Player**.

**Options and defaults**: none; the position is fixed.

**Common mistakes**
- *"The mixer button is gone."* It moved to the right end, next to **⋯ Tools**.
- *"H Title Desk / Camera Control is not in ⋯ Tools."* Check you are on 3.0.0 (**Settings › About**). Both are also in the menu bar under **Tools**.

---

[← 1. Installation and first launch](01-installation.md) · [Contents](README.md) · [3. Adding inputs →](03-inputs.md)
