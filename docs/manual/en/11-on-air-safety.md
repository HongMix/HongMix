<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 11. On-air safety

HongMix's safety features come in four layers: **checks before the show → monitoring during the show → incident records → auto recovery**. Most are off by default, so turn them on in the order below.

## Status Light (3.0.7)

One light in the top bar watches streams, recordings, sound, inputs and the Mac together, once a second.

<img src="../../screenshots/3.0.7/status-en.png" width="640" alt="Status Light: all OK, look soon, act now">

| Light | Meaning |
|---|---|
| Green dot | All OK. Nothing to do. |
| Orange dot | HongMix is working on it, or it needs a look soon. Example: **Twitch disconnected · Reconnecting · nothing to do** |
| Red square | You need to do something now. Example: **Recording stopped · Disk full · Click for details** |

- With several problems at once it shows the most urgent one and **+N more**. Click it for the full list.
- A stream that is not back for good after 30 seconds turns into a red square. HongMix goes on reconnecting. (An SRT stream in listener mode stays orange: it waits for the receiver to connect.)
- **Backup** recording on, but only one of the two disks is written: orange, so you can look at the other disk while the recording goes on.
- The light only tells you. It never changes an output.

## Show Lock (3.0.7)

Protects a running show from a wrong click. Click **[Lock]** beside the Status Light to turn it on; hold **[LOCKED]** for 2 seconds to turn it off.

<img src="../../screenshots/3.0.7/lock-en.png" width="640" alt="Show Lock: hold for 2 seconds">

| Works as usual while locked | Needs a 2-second hold |
|---|---|
| Cuts, fades, stingers | Pausing or ending a recording, stopping a stream, External or display output |
| Titles, overlays, sound | Closing an input (it also says when the input is on air) |
| Replay playback, overlay settings | Opening settings (HongMix, outputs, Display, MultiCorder, Replay) |
| Starting recordings and streams | A HyperDeck that is recording: stop, play, change clip |
| | New project, opening a project, quitting HongMix |

- **STREAM** and **EXTERNAL**: hold the button itself for 2 seconds. Let go early and nothing happens.
- **REC** opens the recording box. Pausing and ending need the 2-second hold, resuming does not.
- Everything else opens a small window. Hold its button for 2 seconds. Esc closes it, and it closes by itself after 12 seconds. Your cut shortcuts keep working while it is open.
- It holds the mouse and keyboard of this Mac only. **Companion, the web remote, MIDI, macros and the API are not locked.**
- HongMix always starts unlocked.

**Where to show them:** in the **⋯ Tools** menu on the bottom bar, choose **Show Status Light & Lock in the Top Bar** (on by default) and **Show Status Light & Lock on the Bottom Bar** (off by default). With both off you can still lock and unlock from ⋯ Tools.

## Pre-show Check

<img src="../../screenshots/2.9.0/startup-en.png" width="640" alt="Pre-show Check">

It opens when the app starts, and you can open it any time from **HongMix menu › Pre-show Check…** (to stop it, clear **Show at every launch** or **Settings › General › On-Air Safety › Show the pre-show check at launch**).

- **Recent Projects** (3.0.1, right column — a strip on top when the window is narrow): **Continue last session** (autosave time, input and output counts) and the 10 latest projects (a thumbnail of the program when it was saved, when you last opened it, input and output counts). Click the pin to keep one on top. If a file is gone (external drive unplugged?) it says File not found (external drive?) with **Find…**. Double-click or **Open** to open; with outputs running, it asks first.
- **This Mac**: CPU and GPU use, free memory, **Disk free**, battery and power adapter, temperature, Do Not Disturb, microphone permission, other programs using lots of CPU.
- **Devices**: monitors, PTZ cameras, capture devices (USB 2.0 warning).
- **Network (all connections)**: the IP assigned to each connection, link speed, and, if selected, the internet (download / upload / latency) and the public IP, plus the **Remote control addresses**.
- **Broadcast Mac setup (once)**: turn off automatic updates, exclude video and recording folders from Spotlight, remove desktop widgets, turn off iPhone live activities, and so on. Each button opens the matching system setting.

The speed test and public IP check connect to Cloudflare's speed test servers. Hotspots are skipped to save data. Turn it off with **Test internet speed in the pre-show check**.

## Pre-flight Check

**⋯ Tools › Pre-flight Check…** (or automatically when you press STREAM and there is a problem): shows the Output picture, live input signals, backup inputs, SRT quality, stream destinations, **Recording disk** (free space and recording time left), audio (silence and clipping), the renderer (drops in the last 5 minutes), FTB and **NDI inputs** (disconnects and recent drops, warning only) in green, yellow and red. Use **Check Again** to recheck.

> [!TIP]
> Run it once 30 minutes before the show and once right before you start. For anything yellow or worse, check the reason before moving on.

## New version notice

HongMix checks at every launch whether a new version is out and tells you.

- **What it checks:** it fetches **only the latest version number** from GitHub. No server or account is needed, and nothing about your project or Mac is sent.
- **When:** at every launch and on **Check again** in the Pre-show Check, only when you are not recording or streaming. With no internet it says "No internet connection — can't check for updates" and checks once more when the connection comes back.
- **Where it shows:** as a yellow bar at the top of the **Pre-show Check**. There is no popup, and nothing is downloaded or installed before you click.
- **Right after an update:** if a still newer version is out, its notice now shows together with the “Updated to …” bar (3.0.8).
- **How to turn it off:** ✕ on the bar turns off the notice for this version only. Turn off **Settings › About › Updates › Check for updates** to stop checking. Turning off **Test internet speed** in the pre-show check also stops it.

**Update Now**

1. Click **Update Now** at the top of the Pre-show Check. You can keep using HongMix while it downloads, and **Cancel** stops it at any time.
2. The file is checked when it has arrived. A file without the HongMix maintainer's signature, or one that was changed, is deleted and never installed.
3. Click **Install and Restart**. HongMix quits, opens as the new version and brings back your project. **Later** keeps the download ready.

- Nothing is downloaded or installed while recording, streaming or recording replay. A recording that starts during the download stops it at once.
- If the new version does not start, the previous version and its settings come back by themselves.
- **Going back:** click Go Back on the green bar after an update, or in **Settings › About › Updates**. One previous version is kept; you can delete it in Settings › About.
- Settings and projects are backed up before each update in `~/Library/Application Support/HongMix/Updates/Settings Backup` (the last three).
- macOS may ask again for Screen Recording, Camera and Microphone after an update. Don't update right before a show.
- If it says HongMix can't be replaced where it is, install the PKG yourself once. Versions that only show **Open Download Page** are also installed by hand.

<img src="../../screenshots/2.9.0/preflight-update-en.png" width="640" alt="New version notice in the Pre-show Check">

## Do Not Disturb

During a show, calls, texts and notifications can steal the keyboard, mouse or Companion control.

1. In **Settings › General › On-Air Safety**, turn on **Turn on Do Not Disturb when HongMix opens** and **Turn off Do Not Disturb when HongMix quits**.
2. The first time, click **Approve…** to install the Do Not Disturb shortcut.
3. The **Do Not Disturb** button on the top bar shows the state, and clicking it turns it on or off.

## Mac cleanup and system health banner

<img src="../../screenshots/2.9.0/cleanup-en.png" width="640" alt="Mac Cleanup">

Sometimes macOS widget helpers (live widgets such as deliveries and sports scores) briefly freeze HongMix windows.

- When this is detected, a **Display lag** banner appears at the top ("The Mac is drawing HongMix windows a little late. Output is not affected"). It disappears after a minute without trouble.
- **Clean Up**: restarts only the Mac's widget helper. The Mac relaunches it right away and no settings change.
- In **Mac Cleanup** in the Pre-show Check, you can turn on **Auto cleanup — restart Mac widgets when the display keeps stalling** (for unattended 24-hour shows; each widget at most once every 30 minutes).

<img src="../../screenshots/2.9.0/healthbanner-en.png" width="640" alt="System health banner">

## Keep the Mac's appearance on Dark

**Why:** when the Mac changes between light and dark, it redraws every open window at once, and 1–4 pictures on air can come late. With the appearance on **Auto** this happens at sunrise and sunset, also during a show.

1. Look at **Settings › Engine › Mac appearance** for the present state.
2. If it says Auto, click **Open Settings** and choose **Dark** in macOS Appearance.

- On Auto, the **Pre-flight Check** shows it as a warning too. If nothing else is wrong, it opens for it only once after HongMix starts.
- HongMix's own windows are always dark, whatever the Mac uses. HongMix never changes the Mac's setting.

## Signal loss and failover

Set a **Backup input** for every live input (input settings › General › **Signal Loss / Failover**, [Chapter 3](03-inputs.md#signal-loss-and-backup)).

## Frames lost and recording stopped notices (3.0.2)

They appear only in the top bar of your screen, never on Program or in a file.

### Frames lost · N
It reads **Frames lost** while frames are being lost and **Lost earlier** after it stops. Click it to see which output lost how many, and whether the program picture is OK. **OK** clears the notice.

What to do:
- **The Mac is asked to compress more than it can** → turn off a recording you don't need. Run the [Encoding Test](09-outputs.md#encoding-test-and-load-warning-302) before the show.
- **The disk is writing slowly** → record to another disk.

### ⚠ REC STOPPED
Appears when a recording, MultiCorder or Replay should be recording and isn't. Click it for the **Recording stopped** panel, which gives the reason when it is known (disk not found, no space left, can't write).

What to do:
1. Check the disk connection and its free space.
2. For a recording or MultiCorder, press **Record to Another Folder** to carry on. It applies to this recording only; your saved setting stays.
3. The files up to the stop are still on that disk. Check them after the show.

## Incident Log (black box)

If a signal drop, frame drop, silence, SRT loss or output error happens during streaming or recording, HongMix records it together with about 10 seconds of Program picture before and after.

- Location: `~/Movies/HongMix/Incidents` (summary in `incidents.txt`)
- **⋯ Tools › Status Board / Black Box…**: SRT link lights, a 2-minute graph of RTT, loss and send rate, the recommended Latency, and the incident list. **Save Report…**.
- For SRT incidents, each folder gets an `srt.txt` with the previous 30 seconds and a **Verdict**.

| Verdict | Meaning |
|---|---|
| Connection closed | The sender or the network closed the connection |
| No data arriving | The sender stopped or the path is blocked |
| HongMix is reading too slowly | A problem on the HongMix side (please report it) |
| Line problem | Latency is short compared with RTT and loss → raise Latency |
| Dropped by the sender | Lost without retransmission (sender bandwidth limit or overload) |
| Line loss | Retransmission couldn't recover it all → check the line, raise Latency |
| Line loss (recovering) | Recovered by retransmission, no effect on the picture |

Old incident records are removed by **Settings › Storage › Automatic cleanup** ([Chapter 15](15-settings.md#storage)).

## Auto Recovery (Backstage)

<img src="../../screenshots/2.8.4/03-recovery-settings-en.png" width="640" alt="Crash safety net settings">

**Settings › General › Crash safety net**. **All are off by default**, so you must turn them on yourself on the production Mac.

| Setting | What it does | Default |
|---|---|---|
| **Backstage: keep the Talent Display and moderator link running if HongMix stops, and restart it** | A small helper process keeps drawing the Talent screen and serves the moderator link (port 8089). If HongMix disappears without a normal quit, it relaunches it (up to 3 times in 2 minutes). | Off |
| **After a restart, resume streams, recordings and overlays** | When Backstage relaunches, it restores streams, recordings (as a **new file**), NDI, MultiCorder, overlays and video playback positions that were on before. | Off |
| **Freeze detection: restart when both the window and the picture stop** | Only when both the window and the stream picture have been frozen for longer than the **Freeze timeout** (10, 20 or 30 seconds), it saves a report and restarts. If the window freezes but the picture is still going out, it leaves things alone. | Off |

**Order to turn them on**
1. Turn on **Backstage**. (Alone, this only relaunches: inputs and the project are restored, but streams and recordings start off.)
2. For unattended or long shows, also turn on **After a restart, resume streams, recordings and overlays**.
3. If needed, turn on **Freeze detection**.

**When it restarts**

<img src="../../screenshots/2.9.0/restoring-en.png" width="640" alt="Auto recovery in progress">

- A red band at the top: **Auto recovery — HongMix quit unexpectedly and was restarted. Streams, recordings and overlays come back in a moment**. If restoring would be wrong in this situation, press **Cancel recovery**.
- When it finishes, a green **Recovered: …** or orange **Partly recovered: …** band appears, and to stop everything again use **Stop those outputs again**.

<img src="../../screenshots/2.9.0/done-en.png" width="640" alt="Recovery complete">

- A normal quit from the menu restores nothing. Replay recording is not restarted.
- Recording continues in a new file, so in editing just join the two files. In testing it came back about 2 seconds after a forced quit, and the earlier file was fine up to the moment it ended.
- **Safe start after a crash loop:** if HongMix is restarted twice within 30 seconds, NDI inputs connect one at a time, 1 second apart, and the Incident Log records a "Crash loop" entry.

> [!TIP]
> **Use it when** unattended 24-hour streams, or worship and event broadcasts where nobody stays at the desk. Even if HongMix dies, Backstage keeps the moderator link and stage timer alive.

> [!WARNING]
> Auto-resume **restarts the stream on its own**. If you worry about the Mac restarting after the show has already ended, leave this option off and turn on only Backstage.

## When another app takes the keyboard

During a show, if HongMix is not the front app, an orange band (**Keyboard control is in another app**) appears at the top. Click it to return to HongMix. Companion, MIDI and web API control keep working.

## Crash reports and logs

- On the next launch HongMix points you to the most recent crash report and shows it in Finder. Please attach the `.ips` / `.crash` file to a GitHub issue.
- **HongMix menu › Show Log**. URLs are logged as scheme and host only, so stream keys, SRT passphrases and link keys are never recorded.

---

[← 10. Replay and live captions](10-replay-captions.md) · [Contents](README.md) · [12. Web remote and Web server →](12-web-remote.md)
