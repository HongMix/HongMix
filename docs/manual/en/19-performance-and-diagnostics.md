<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 19. Performance and diagnostics

How to tell whether the Mac keeps up, where HongMix writes down what went wrong, and what to send when you report a problem.

## Reading the top bar

<img src="../../screenshots/2.9.0/topbar-en.png" width="640" alt="Top bar">

The numbers refresh once a second.

| Chip | Meaning | Orange when |
|---|---|---|
| **FPS** | Program frame rate (for example 59.94) | — |
| **Render** | Average time to draw one frame over the last second | Above 80% of the frame budget |
| **Max** | Slowest frame in the last second | Above the frame budget |
| **Drop** | Frames the renderer skipped because it was late, since launch. **Click it to reset to 0** | Above 0 |
| **CPU** · **GPU** · **RAM** | Use of the whole Mac (not only HongMix). Hover over RAM to see how much HongMix uses | CPU above 80%, GPU above 85%, RAM above 90% |
| **Display lag** | The Mac is drawing HongMix windows late. Output is not affected. Click it to open the Pre-show Check ([Mac cleanup](11-on-air-safety.md#mac-cleanup-and-system-health-banner)) | Grey chip, shown only when it happens |

The **frame budget** is the time one frame may take: 1000 ÷ frame rate (59.94p ≈ 16.7 ms, 50p = 20 ms, 29.97p ≈ 33.4 ms). Render well under the budget and Drop staying at 0 is what you want.

One stall counts once, even if the renderer needs a few quick frames to catch up (from 2.9.2). The XML API `<renderStats>` keeps the older catch-up count as `droppedRaw` next to `dropped`.

> [!TIP]
> Click **Drop** right before the show starts. Any number you see afterwards happened during the show.

## Statistics & Monitoring window

Open it with the chart button at the right end of the bottom bar. It is a separate window, so you can move it to another display or desktop. It has five tabs:

| Tab | What's inside |
|---|---|
| **Overview** | **Pre-flight Checklist** with **Run Full Check** and **Save Diagnostic Report…**, and Preview / Program confidence monitors |
| **Inputs & Devices** | **Connected Broadcast Devices** (inputs, DeckLink, NDI Runtime), per-input diagnostics, the **Final CoreAudio output ring** |
| **Network** | **Network Summary** (SRT links, worst RTT and loss, running streams), each SRT link, NDI inputs |
| **Outputs** | Every output with its encoder and bitrate |
| **Diagnostics** | The **Renderer** box, the **Health Graphs**, and the per-input, audio, SRT, NDI and output details |

**Renderer** box (Diagnostics tab): **Average**, **Max (1 s)**, **Frame budget**, **Renderer Dropped**, **UI response delay (max / 1 s)** and the **Output monitor** fps.

- **UI response delay** is how late the window's own 20 ms timer ran. A high value means the window was slow to react; **on its own it does not mean the output dropped**. Check **Renderer Dropped** and the real recording or receiver too.
- Per input: **Late frames** count frames that arrived more than 1.5 frames late. Steady arrival intervals (about 33 ms for 30p, 17 ms for 59.94p) are normal; jumpy values point to the source (camera or network).
- **Reset** (top right) sets the frame-delay, mixer and CoreAudio underrun counters back to 0. Recording and output are not affected. Reset, play the problem part again, and compare.

### Health Graphs

**Health Graphs (last 2 min)** on the Diagnostics tab keep the last 120 seconds, so you can see a hiccup that happened while you were looking elsewhere:

- **Render time (max)** with the frame budget as a dashed line
- **Dropped frames / s**
- **Stream bitrate (total)**
- **SRT RTT (worst link)** and **SRT loss (worst link)**
- **UI response delay (max / 1 s)**

Below them: **Last frame drop**, **Last signal loss** and **Last SRT loss**, each with how many seconds ago (red under 10 seconds, orange after that, green when none).

## Black box and incident records

When something goes wrong, HongMix saves a record. While **any output is running** (stream, recording, External, Display …) or MultiCorder is on, it also keeps a small picture of the output every second and adds the pictures from before and after to the record.

| Kind | When |
|---|---|
| Signal lost | An input in Program or on an overlay loses its signal |
| Frame drop | The renderer dropped frames while an output was running, or a video on air stopped moving (HongMix restarts it) |
| Silence | Master silent for over 5 s (only while an output runs) |
| SRT loss | Loss or dropped packets on an SRT link |
| Output error | An output reports an error |
| Mac sleep | The Mac went to sleep and woke up (for example, the lid was closed) |
| Mac Cleanup | The widget helper was restarted by Mac Cleanup |

- Folder: `~/Movies/HongMix/Incidents/<date>_<time>_<kind>/` with about 12 pictures before (`before_01.jpg` …) and 10 after (`after_01.jpg` …). SRT records also get `srt.txt`.
- Summary of every record: `~/Movies/HongMix/Incidents/incidents.txt`. Past 5 MB it rolls over to `incidents.1.txt`.
- The same kind is recorded at most once every 10 seconds.
- **⋯ Tools › Status Board / Black Box…** lists this session's records and saves them with **Save Report…**. Verdicts for SRT are explained in [Chapter 11](11-on-air-safety.md#incident-log-black-box).
- Old records are removed by **Settings › Storage › Automatic cleanup** ([Chapter 15](15-settings.md#storage)).

HongMix keeps the Mac and its displays from going to sleep on their own while it runs. Closing a MacBook lid still puts it to sleep, and that shows up as a **Mac sleep** record.

## MultiView under load

When rendering gets tight, MultiViews give up frames first so Program and the other live outputs keep full rate.

- If frames drop, or the average render time goes above 70% of the frame budget, MultiViews are drawn on every 2nd frame, then every 4th, up to every 8th. The last MultiView picture is repeated in between.
- After 5 calm seconds (render under 40% of the budget) it steps back up.
- The bottom bar shows **High render load: MultiView lowered to … fps (protecting live outputs)**, and later **MultiView back to full frame rate**. The MultiView editor shows the current rate too.
- A MultiView costs nothing while it isn't on a monitor, window or output.

## What lowers the load

Start with the biggest:

| What | Where |
|---|---|
| AI features: background removal (use **Fast** at 59.94p), AI upscaling (only on inputs that need it), AI slow motion in Replay | Input settings › Key, AI upscaling ([Chapter 6](06-input-settings.md#key)); Replay settings ([Chapter 10](10-replay-captions.md#instant-replay)) |
| Files decoded on the CPU | Input ⚙ › **Create Optimized Media (ProRes)** ([Chapter 3](03-inputs.md#video)) |
| Web pages and AI background removal on inputs nobody sees | **Settings › General › Playback › Lighten unseen inputs** |
| Web Browser inputs | Lower the frame rate of pages that barely move (input settings) |
| Input tile thumbnails | **Settings › General › Playback › Input thumbnail smoothness** (6 fps is lightest; Program, stream and recording stay at full rate) |
| MultiViews | Only send them to monitors and outputs you actually watch |
| The Mac itself | Power adapter connected, other CPU-heavy apps closed, temperature normal (all shown in the **Pre-show Check**) |

> [!NOTE]
> A 1080p59.94 test fitted four HD key inputs or two 4K key inputs inside one frame ([Chapter 6](06-input-settings.md#key)). Measure your own show the same way, with the real inputs.

## Log files

| File | What |
|---|---|
| `~/Library/Logs/HongMix/hongmix.log` | Inputs and outputs changing state, black box records, project open / save problems, FFmpeg errors. Past 5 MB it becomes `hongmix.1.log`. Open with **HongMix menu › Show Log** |
| `~/Library/Logs/DiagnosticReports/HongMix-….ips` | macOS crash reports. HongMix points to the newest one at the next launch |
| `~/Movies/HongMix/Incidents/` | Black box records (above) |

The log writes addresses as scheme and host only, so stream keys, SRT passphrases and link keys are not in it. **The host part can still be an IP address.**

## A long test run before the show

Do this on the show Mac, with the real inputs and settings, a day before if you can.

1. Connect power. Open the show project and put up the inputs and overlays you will use.
2. Start a **recording** to a test folder (so the black box is active), plus the stream or External outputs you will use. Stream to a private or unlisted destination.
3. Open **Statistics & Monitoring › Diagnostics** and click **Drop** in the top bar to reset it.
4. Run the show's workload for at least as long as the show: switch, run transitions, play videos, open the MultiViews.
5. Afterwards check:
   - **Drop** is still 0 (or very low), and **Health Graphs** show no spikes.
   - `~/Movies/HongMix/Incidents/incidents.txt` has no new lines.
   - The recording plays cleanly to the end and its sound is in sync.
   - **Pre-flight Check** is green ([Chapter 11](11-on-air-safety.md#pre-flight-check)).
6. Delete the test recording.

## Sending a problem report

Report problems as a GitHub issue. Include:

- HongMix version and build (**Settings › About**), Mac model and macOS version.
- What you did, what you expected and what happened, and whether you can make it happen again.
- **Statistics & Monitoring › Overview › Save Diagnostic Report…** (a text file with the renderer figures, I/O counts, SRT, DeckLink, NDI, free disk and the check results).
- The matching part of `hongmix.log`, and `incidents.txt` plus the incident folder if there is one.
- After a crash, the `.ips` file HongMix pointed you to.

> [!WARNING]
> **Read every file before you send it.** Never send passwords, stream keys or `.bmix` project files as they are, and replace IP addresses and device names with placeholders such as `<IP>`. The log and the diagnostic report can contain IP addresses.


## Display refresh hint (3.0.0)

When the main display's refresh rate doesn't fit the project frame rate (for example a 120 Hz or 60 Hz screen with a 59.94 or 50 project), **Settings › Engine** shows a note at the top. Set **System Settings › Displays › Refresh Rate** to the suggested value (59.94 Hz, 50 Hz …) and thumbnails and previews move more evenly. Outputs and recordings are not affected. The note is gone once the rates fit.

## Chromium in a separate process (3.0.0)

Runs the built-in Chromium (browser inputs) in a small helper app, **HongMix Web Host**, instead of inside HongMix, so Chromium can't change how the whole app manages memory, which is safer next to many NDI inputs.

**Step by step**
1. **Settings › Engine › Advanced (engine) › Chromium in a separate process**: turn it on.
2. Quit and restart HongMix.
3. Browser inputs work as before. If the helper stops, browser inputs reopen after 1, 2 and 4 s (after more than 3 stops in a minute it gives up; reopen the input).

**Options and defaults**: **off** (Chromium inside HongMix, as in 2.9.5). Pages arrive with one extra GPU copy. Even when off, a browser input added while Chromium wasn't prepared at launch opens in the helper (3.0.3).

**Common mistakes**
- *No change after turning it on.* Restart HongMix.
- *A browser input is black.* Check Activity Monitor for "HongMix Web Host"; turn the option off and restart if it keeps stopping, and tell us.

> [!WARNING]
> **Experimental (Chromium in a separate process) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

## Smoothness options (3.0.0)

Options for a smoother main window with many inputs. Most have no switch in Settings yet: set them in Terminal, then restart HongMix. Program and outputs are not affected by any of them.

| Option | Default | What it does |
|---|---|---|
| `statsChipsIsolated` | **on** | The FPS / Render / CPU chips update on their own, so they no longer make the input grid lay out again while you scroll. |
| `tileMetalGrid` | off | One Metal layer draws every tile's panel and picture (experimental). |
| `tileLayerThumbs` | off | Tiles show a picture the display thread draws, never waiting on the screen (A/B: no gain, more GPU). |
| `tileGridEager` | off | Every tile is made once, so scrolling only moves them (experimental). |

**Step by step** (example: turn the Metal tile grid on)
1. Quit HongMix.
2. In Terminal: `defaults write com.hongseunghoon.HongMix tileMetalGrid -bool true`
3. Start HongMix and compare scrolling and the **Statistics** figures.
4. To go back: the same command with `-bool false` (for `statsChipsIsolated`, `false` turns it off = 2.9.5 behavior).

**Common mistakes**
- *No change.* The options are read at launch: restart HongMix.
- *Tiles look wrong or flicker.* Set the option back to `false` and restart.

> [!WARNING]
> **Experimental (tileMetalGrid, tileGridEager) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

---

[← 18. Projects and backups](18-projects-and-backups.md) · [Contents](README.md) · [20. Glossary →](20-glossary.md)
