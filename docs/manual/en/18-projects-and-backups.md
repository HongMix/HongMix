<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 18. Projects and backups

A **project** (`.bmix` file) is one show: inputs, outputs, overlays, MultiViews and so on. Things that belong to the Mac rather than to one show (language, shortcuts, MIDI, presets, web server) are **app settings** and are not in the project. HongMix also saves the current session on its own every few seconds, so you rarely lose work.

## Saving and opening a project

**File** menu:

| Item | What it does |
|---|---|
| **New Project…** (no shortcut) | Starts an empty project. The program format and scan (p/i) stay as they were. The bottom-bar layout is the one you saved with **Use this layout for new projects** |
| **Open Project…** (⌘O) | Opens a `.bmix` file (a `.json` project works too) |
| **Save Project…** (⌘S) | Saves everything to a `.bmix` file. It **asks for a name and place every time** (suggested name `HongMix Project.bmix`); there is no separate Save As |

**New Project has no shortcut.** Click the **[New]** button right after the "HongMix" name in the top bar (File › New Project… does the same).

<p align="center"><img src="../../screenshots/3.0.1/new-button-en.png" width="520" alt="The New button in the top bar"></p>

**New Project always asks first** (3.0.1). If there is any input, you see "Start a new project?": "The current setup (N inputs) will be cleared. The session before that can be brought back from the start window (Restore a Previous Session)."

<p align="center"><img src="../../screenshots/3.0.1/new-project-ask-en.png" width="520" alt="New Project question"></p>

| Button | What it does |
|---|---|
| **Save and New** | Saves the current project, then starts fresh |
| **New Without Saving** | Starts fresh without saving (a session backup is still kept) |
| **Cancel** (default, Return) | Does nothing. Pressing Enter by mistake never erases anything |

If outputs are running, a red **⚠** warning says all outputs will stop.

<p align="center"><img src="../../screenshots/3.0.1/new-project-onair-en.png" width="520" alt="New Project warning while on air"></p>

> There is no API or Companion action for New Project. There never was; a person has to press it on purpose so nothing is erased by accident.

> [!NOTE]
> This question (and every "outputs are running" confirmation: opening a project, restoring a session, stopping a recording or stream) doesn't stop anything while it waits. The API, Companion buttons, tally and rendering keep running, and a recording keeps going. Opening a project while on air: Return = Cancel.

<p align="center"><img src="../../screenshots/3.0.1/open-onair-en.png" width="520" alt="Open Project question while recording"></p>

The Save and Open file panels no longer block the API either.

- New Project and Open Project **stop every output**. While anything is streaming or recording, HongMix asks first (**Opening another project stops all outputs.**) as long as **Settings › General › Safety › Ask before New / Open while streaming or recording** is on (default).
- Before New or Open replaces the current session, HongMix saves it and keeps a backup ([below](#session-backups)).
- To keep versions of a show, save under a new name each time (for example `Sunday-v2.bmix`).
- The project name follows the file name. A file you renamed or duplicated in Finder offers that name when you save. (3.0.2)
- Monitor and LED wall outputs stay on when you open another project, and show the new one. (3.0.2)

> [!WARNING]
> A project file holds **stream keys** and **SRT passphrases** in plain text. Don't post a `.bmix` file publicly or attach it to an issue without removing them.

## Autosave and the last session

- HongMix saves the current session **every 5 seconds** (only when something changed), and again when it quits or is stopped by a script.
- File: `~/Library/Application Support/HongMix/last-session.bmix`
- At launch HongMix **opens the last session automatically**, so after a crash or a power cut you lose at most a few seconds of changes.
- If the last session can't be read (for example, it was written by a newer HongMix), HongMix starts empty and says **The last session could not be opened**. The file is kept as `last-session.unreadable-<date and time>.bmix` in the same folder (**Show in Finder**) and is never overwritten.

To bring back streams, recordings and overlays automatically after a crash, use **Auto Recovery (Backstage)** ([Chapter 11](11-on-air-safety.md#auto-recovery-backstage)).

## Session backups

In the same folder HongMix keeps the **three previous sessions**:

| File | When it is made |
|---|---|
| `last-session.1.bmix` | Newest backup |
| `last-session.2.bmix` | The one before |
| `last-session.3.bmix` | Oldest (removed when a new one comes in) |

A backup is made at every launch (before the last session is opened) and before **New Project** or **Open Project…**. If the session hasn't changed since the last backup, no new one is made, so a crash loop can't push out the good ones.

**Restore from the start window (3.0.1)**

<p align="center"><img src="../../screenshots/3.0.1/restore-session-en.png" width="560" alt="Restore a previous session"></p>

**Restore a previous session** on the start window lists the three kept sessions with date and input count. Click **[Restore]** on the one you want. These are the backups made automatically before a new project or opening another.

**Restoring by hand**
1. In Finder, **Go › Go to Folder…** (⇧⌘G), type `~/Library/Application Support/HongMix` and press Return.
2. Copy the backup you want (for example `last-session.1.bmix`) to the Desktop. The names shift at the next backup, so work on a copy.
3. In HongMix, **File › Open Project…** and choose the copy.

## What a project holds and what stays on the Mac

| In the project (`.bmix`) | On this Mac only (app settings) |
|---|---|
| Program format and scan (p/i) | Language, skin and the other **Settings** options (everything except the program format) |
| Inputs with all their settings: position, layers, color and LUT path, key, audio (EQ, delay, plugins and their state), triggers, PTZ connection and presets, backup input | **Settings › Shortcuts** and **Settings › MIDI** |
| Program and Preview, transitions 1–4, Stinger, overlay settings | Web server and remote control (including the HTTP password) |
| Outputs: recording, stream (with keys), External (NDI · OMT · DeckLink), Output 2–4 sources | Display output monitors and output windows |
| Audio: master volume, buses, ducking | Layer presets, recent and saved SRT, MultiLayout library layouts |
| MultiViews, MultiCorder settings | Caption settings, Talent Cue, Remote Studio links |
| Data Sources, Scheduler, Rundown | HyperDeck and Videohub devices |
| Replay settings, Video Cue lists and players, Remote Guests room, Teleprompter script and display profiles | Replay export options |
| Modules layout of the bottom bar | Title templates you saved, slide cache, web-page logins (files in `~/Library/Application Support/HongMix`) |

App settings are stored in the macOS settings domain `com.hongseunghoon.HongMix`. **HongMix Backstage** (auto recovery) has its own domain, `com.hongseunghoon.HongMix.backstage`.

> [!TIP]
> **Back up app settings** before reinstalling the Mac or moving to another one. Quit HongMix, then in Terminal:
> ```bash
> defaults export com.hongseunghoon.HongMix ~/Desktop/HongMix-settings.plist
> ```
> Bring them back on the other Mac (HongMix quit) with `defaults import com.hongseunghoon.HongMix ~/Desktop/HongMix-settings.plist`. The file contains your web server password, so keep it private.

## Moving a project to another Mac

1. On the old Mac, **File › Save Project…**. Copy the `.bmix` file **and every media file** (videos, images, slides, LUTs, Stinger) to the new Mac.
2. Put the media at **the same paths** if you can. The project stores full file paths, so a file in another place can't play; open that input's settings and choose it again with **Browse…**.
3. On the new Mac, **File › Open Project…**.
4. Check each input:
   - **Cameras, capture devices, audio devices and screens** are remembered by this Mac's device IDs. If one shows nothing, choose the device again in the input settings.
   - **NDI, SRT and stream** inputs connect by name or address, so check they are reachable from the new network.
5. Check the **recording folder** of each output. A folder on an external disk that isn't connected won't work.
6. Open the **Pre-show Check** ([Chapter 11](11-on-air-safety.md#pre-show-check)). If a channel uses an **Audio Unit** plugin that isn't installed on this Mac, it says so (**Audio Unit '…' is not on this Mac — this strip plays without it**). If AU plugins are off in **Settings › General** on this Mac, it says that too. Install the plugin or turn the option on.
7. App settings (shortcuts, MIDI, presets, web server) don't come with the project. Set them again, or move them with `defaults export` / `import` (above).

> [!TIP]
> **Video Cue** lists can be packed with their media: right-click a list tab › **Make a Package (List + Media)…**. When you open a list whose media isn't found, HongMix offers **Choose folder…** and finds the files by name ([Chapter 3](03-inputs.md#video-cue)).

> [!WARNING]
> Use the same HongMix version on both Macs. Older versions ignore newer settings or open them with defaults ([Known limits](16-troubleshooting.md#known-limits)).

---

[← 17. Keyboard shortcuts](17-keyboard-shortcuts.md) · [Contents](README.md) · [19. Performance and diagnostics →](19-performance-and-diagnostics.md)
