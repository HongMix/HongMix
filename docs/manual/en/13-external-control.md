<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 13. External control

HongMix connects to Companion, Stream Deck, scripts and other external controllers through its HTTP and TCP API. Turn on remote control first ([Chapter 12](12-web-remote.md#enable-remote-control)).

| Method | Address |
|---|---|
| HTTP Web API | `http://<Mac IP>:8088/api/?Function=Cut` |
| TCP API | Port **8099** (`FUNCTION Cut`) |
| Web remote | `http://<Mac IP>:8088/` |
| Tally | `http://<Mac IP>:8088/tally` |

Every function, with its parameters, is listed in the **[API function reference](../../FUNCTIONS.en.md)**.

## TCP API (port 8099)

The TCP API is a one-line text protocol that controllers use for instant feedback. Each command is one line:

| Command | What it does |
|---|---|
| `FUNCTION Cut` · `FUNCTION PreviewInput Input=2` | Runs a function (same names and parameters as HTTP) |
| `XML` · `XMLTEXT vmix/active` | Returns the full XML status, or one value from it |
| `TALLY` | Returns the tally of every input (0 off · 1 program · 2 preview) |
| `SUBSCRIBE TALLY` · `SUBSCRIBE ACTS` | Sends tally or activator changes as they happen (`UNSUBSCRIBE` stops) |
| `STATE` · `SUBSCRIBE STATE` | The JSON state on one line, or a stream of only what changed (2.9.5, see below) |
| `HELLO` | What this HongMix supports (2.9.5) |
| `VERSION` · `QUIT` | Version, close the connection |

> [!IMPORTANT]
> **With a password set, TCP 8099 works only from this Mac and the listed IPs**, because a TCP client can't be asked for a password. If you turn off **With a password, TCP 8099 only from this Mac and the listed IPs** in **Settings › Web server** (on by default), port 8099 asks for no password and follows only **Allow** and **Only these IPs**. The exception: with **Settings › Network › Require password on TCP too** on, TCP asks for the password itself, so no IP list is needed (if you turned the IP option above on yourself, the list still applies). Setups that already used a password in an earlier version stay open; we recommend turning this on. See [Chapter 12](12-web-remote.md#enable-remote-control).

## Bitfocus Companion / Stream Deck

In Companion, use the **HongMix module** (hongmix-switcher). Every HongMix function is an action, and tally, state, Video Cue progress and the Talent Cue timer show live on the buttons. Buttons (presets) are made for your inputs, cues and scenes automatically.

1. Use Companion 5.1 or later. The HongMix module is not in Companion's built-in list yet, so import `hongmix-switcher-<version>.tgz` from the HongMix release with **Companion › Modules › Import module package**.
2. Add a **HongMix** connection and enter the Mac's IP (`127.0.0.1` on the same Mac), port **8088**, and the password if one is set in HongMix.
3. In HongMix, turn remote control on with **Devices on the network**. **Links only** blocks Companion.
4. Drag buttons from the presets, or pick any function from the action list.

> [!IMPORTANT]
> **Companion on the same Mac as HongMix needs module 0.7.0 (3.0.2).** Commands from an older module are treated as coming from another device: files outside the allowed folders do not open, and changing a stream to a different server address clears the saved stream key.
>
> **0.7.2 (3.0.5):** reconnects by itself, and input numbers follow the project. Install the new module from the release.
>
> **0.9.1 (3.0.9):** words on the ready-made keys are no longer broken, and intercom keys show OFFLINE instead of `$NA` while there are no numbers. The keys that open Macro Panel and Intercom work, and there are new ones for Clip Studio, Telestrator and Mac Link.
>
> **0.9.0 (3.0.8):** adds the Telestrator functions (add a clip, save a moment, clear the drawing, lock the presenter), `ClipMarker` and `VideoCueReady`. Install module 0.9.0 from the release to use them.
>
> **0.8.0 (3.0.7):** adds buttons for the intercom (talk to one number, talk to all, call) and recording pause. Install module 0.8.0 from the release to use them.

> [!NOTE]
> HongMix's HTTP and TCP API also works with tools made for vMix, so Companion and Stream Deck buttons you already have keep working after changing only the IP.

## API examples

```
http://<Mac IP>:8088/api/?Function=PreviewInput&Input=2
http://<Mac IP>:8088/api/?Function=Fade&Duration=1000
http://<Mac IP>:8088/api/?Function=OverlayInput1In&Input=5
http://<Mac IP>:8088/api/?Function=SetText&Input=3&SelectedName=Headline.Text&Value=Hello
http://<Mac IP>:8088/api/?Function=LayerPreset&Input=4&Value=1,Interview
http://<Mac IP>:8088/api/?Function=OpenWindow&Value=replay
http://<Mac IP>:8088/api/?Function=ShowInputProperties&Input=2&Value=3
```

Calling `/api/` with no function returns the XML status. It includes `<inputSrtStats>` for each SRT input, plus `<hmVideoCue>`, `<hmMultiLayout>`, `<hmOutputs>` and HyperDeck and Videohub state, for your own scripts to read. The Companion HongMix module uses the lighter state push (below).

Since 3.0.2, opening these addresses from the browser's address bar or a bookmark is blocked by default. To use it, turn on **Settings › Web server › Allow commands from the browser address bar and bookmarks**.

> [!NOTE]
> **Format string** In the API, Companion and the web remote, `format` is `"1080p 50"` as before (it briefly changed to no space in 2.8.9 and was restored in 2.9.0). The new fields `formatLabel` (`"1080p50"`) and `scan` (`"p"` or `"i"`) are provided alongside.

## HongMix-specific functions (main ones)

| Tool | Functions |
|---|---|
| Layers and position | `SetFitMode`, `SetZoomX` / `SetZoomY`, `LayerLayout`, `SetLayer`, `LayerPreset` / `LayerPresetSave`, `SetLUT` |
| Outputs | `SetOutputSource` (Value=output,source: `Program`, `Clean`, `Preview`, `Output2`–`Output4`, `MultiView`, an input), `SetOutputOverlays`, `SetOutputOrientation`, `SetOutputCrop`, `SetRecordingFormat`, `SetDelay` / `DelayDump` |
| Video Cue | `VideoCueGo`, `VideoCueStop`, `VideoCuePanic`, `VideoCueNext`, `VideoCuePrevious`, `VideoCueSelect`, `VideoCueAdd`, `VideoCueFrame` |
| MultiLayouts | `MultiLayoutScene`, `MultiLayoutNext` / `MultiLayoutPrevious`, `MultiLayoutBoxInput`, `MultiLayoutBoxOn` / `MultiLayoutBoxOff` |
| HyperDeck | `HyperDeckPlay`, `HyperDeckRecordAll`, `HyperDeckStopAll` and more. Pick a unit with `Device=` (number or name) or `Input=`; unit 1 if omitted |
| Videohub | `VideohubRoute` (Value=output,input), `VideohubSetInputLabel`, `VideohubSetOutputLabel`, `Device=` |
| Teleprompter | `PrompterPlayPause`, `PrompterFaster`, `PrompterSlower` and more |
| Remote Studio | `RemoteStudioConnect`, `RemoteStudioDisconnect`, `RemoteStudioToggle` |
| Scripts | `ScriptStart` (Value=name), `ScriptStop`, `ScriptStopAll` |
| Scoreboard | `ScoreboardScore`, `ScoreboardPeriod`, `ScoreboardClock`, `ScoreboardReset` |
| Turn On Features (3.0.1) | `FeaturesWindow` (opens the window), `FeatureOn` (Value = feature id; turns on only), `FeatureOpen` (Value = feature id; turns on and opens its window). There is no API to turn a feature off |
| Other | `RundownNext`, `ClockStart` / `ClockStop` / `ClockReset`, `OpenWindow` / `CloseWindow`, `ShowInputProperties`, `AddInput` (Value=`TestSignal`, `VideoCue`, `MultiLayout` …), audio `SetBusSend`, `PluginOn`, `AudioPlugin*` and ducking functions |

For exact parameters, see the [API function reference](../../FUNCTIONS.en.md).

### Turn On Features API (3.0.1)

Example: `/api/?Function=FeatureOpen&Value=hyperdeck`. `/api/state` has a `features` list of `{id, name, on, locked, window, experimental}`, so you can read what is on and what is locked.

A Labs (experimental) feature can be turned on from the API only after it was turned on once in the Turn On Features window (until then the answer is `experimental`). A window opened from the API doesn't take the keyboard from the window you are working in.

Feature ids: `audiomixer`, `audioplayer`, `audiomatrix`, `avsync`, `ptz`, `virtualptz`, `ccu`, `colormatch`, `replay`, `titledesk`, `rundown`, `datasources`, `prompter`, `talentcue`, `videocue`, `scripts`, `stingers`, `multilayouts`, `me2`, `hyperdeck`, `videohub`, `remoteguests`, `remotestudio`, `auxmatrix`, `toolsmenu`, `toolviewer`, `scopes`, `multiview`, `statistics`, `backstage`, `modules`, `auplugins`, `dlscheduled`, `dlhotplug`, `ndiuyvy`, `framesync`, `singlegpuwait`, `ownclock`, `lipsynccapture`, `adaptivejitter`, `chromiumoop`

Companion module **0.6.2** adds actions for these functions, the feedbacks **Feature on** (green) and **Feature in use (locked)** (orange), and a **Turn On Features** preset page (one button per feature plus the window button). There is no New Project API or Companion action.

## Scripts

<img src="../../screenshots/2.8.1/04-scripts-en.png" width="640" alt="Scripts">

**Window › Scripts**. Make several actions into one named bundle and run it with a single button.

1. Press **Add script** and give it a name.
2. One API function per line (`Function=Cut&Input=1`); to wait, `Sleep 1000` (milliseconds). Lines starting with `'`, `//` or `#` are comments.
3. Test it with **Run**. Stop a running script with **Stop**, or everything with **Stop all**.
4. Start it with `ScriptStart` (Value = name) from a shortcut, MIDI, Companion or a trigger.

```
# Opening
Function=OverlayInput1Out
Function=Fade&Input=Opening Video&Duration=1000
Sleep 12000
Function=Fade&Input=Camera 1&Duration=500
Function=OverlayInput2In&Input=Name Title
```

> [!TIP]
> **Use it when** you have to press several buttons in the same order every time, such as an opening or closing. Put `ScriptStart` on a single Stream Deck button and mistakes go down.

## Macro Panel

<img src="../../screenshots/3.0.2/macro-panel-en.png" width="640" alt="Macro Panel">

**Window › Macro Panel** (3.0.2). A page of buttons you make yourself, like a Stream Deck inside HongMix. No device or Companion is needed. One button can run several actions in a row.

1. Press **Edit**. Add ready-made buttons (switching, inputs, overlays, recording and streaming …) or click an empty place to make your own.
2. In the button editor, choose the text, icon, picture and color, then add actions. Search finds every HongMix function. **Wait first** puts a pause before an action.
3. Each button has three sets of actions: **Press**, **Hold** (kept down for half a second) and **Release**. Example for a camera: Press = start to pan, Release = stop.
4. Press **Done**. While you edit, the buttons do nothing.

- **Lamps**: a button lights up by itself from what its first action does (Program red, Preview green, recording red …). You can add your own conditions too.
- **Live values**: text such as `{rec}` shows the recording time. **Insert live value** lists all of them.
- Up to 50 pages with 16 × 10 buttons each. The buttons are saved in the project. **… › Export** and **Load pages** move them to another project.
- **Stop All** stops every action that is still waiting.
- The panel can also be a column in the lower part of the main window.

> [!IMPORTANT]
> **Recording and streaming stop only when you hold.** The ready-made REC, STREAM and Replay REC buttons start with a short press. To stop, keep the button down for half a second, so one touch by mistake doesn't end your show. If you make such a button yourself, put the stop action under **Hold**.

- **From another device** (Companion on another computer, a tally tablet …) buttons can't be pressed until you turn on **… › Allow Pressing from Other Devices**, because the actions run with this Mac's rights. Companion on the same Mac works right away with module 0.7.0.
- API: `MacroPress`, `MacroHold`, `MacroPanelOn` / `MacroPanelOff`, `MacroPage`, `MacroStopAll`.
- If you save the project in HongMix 3.0.1 or older, the Macro Panel buttons are lost. Keep a copy first.

## MIDI

**Settings › MIDI**:
- Turn on **Use MIDI** and choose the **MIDI port**.
- **Mappings**: pick a function below, press **Learn**, then move the controller to link it. If you choose a T-Bar or volume function for a fader or knob, the value follows the control (leave the value empty).
- **Apply Template**: a default layout for common controllers (nanoKONTROL2 and others).
- **LED tally**: Program = red, Preview = green. On the nanoKONTROL2, set LED Mode to External in KORG KONTROL Editor.
- **Mackie Control (Behringer X-Touch)**: see [Chapter 7](07-audio-mixer.md#x-touch--mackie-control).

Test every assignment before the show.


## HongMix Companion module 0.6.0 (3.0.0)

The HongMix module for Bitfocus Companion: every HongMix function as a button, with button colors and text pushed live from HongMix.

**Step by step**
1. Needs Companion 5.1 or later. Get the module `.tgz` from the HongMix release page, then Companion › **Modules › Import module package**.
2. In Companion, add a **HongMix** connection: the Mac's IP (`127.0.0.1` on the same Mac), port **8088**, and the password if HongMix Remote Control has one. In HongMix, Remote Control must allow **Devices on the network**.
3. Open **Presets** in Companion and drag ready-made buttons onto a page. Each group is a page you can build in a minute:
   - **Switching, Inputs, Overlays, Outputs**: CUT, AUTO, FTB, inputs to Preview, overlays 1–4, record, stream.
   - **ME 2** (32 buttons): ME 2 Preview inputs 1–16, ME 2 keys, both MEs and Master.
   - **CCU Select / Exposure / White & Paint / Tools**: pick a camera, then iris, gain, shutter, ND, white balance, paint, bars, CALL. Buttons grey out when the camera lacks that control.
   - **Virtual PTZ**: each Virtual PTZ to Preview (red = on air), follow on/off (yellow), select (orange), and for the selected one: pan/tilt/zoom, follow person A–D (green), presets 1–4.
   - **Data**: previous / next row, refresh (amber = stale), freeze while on air (red).
   - Video Cue, MultiLayouts, Talent Cue, PTZ.
4. Any other function: add the action named after the API function (for example **VirtualPTZFollowFace**); its fields are typed (dropdowns, numbers).

### Intercom and recording pause buttons (3.0.7)

Drag them from **Presets › Intercom** in Companion. The buttons work by **number**, not by name, so renaming a person changes nothing on them.

| Color and word | Meaning |
|---|---|
| Blue, `TALK` | You are talking to that number |
| Red / green | That number is on air / next |
| Blinking yellow, `CALLING` | That number is calling. Press to answer |
| Dim, `OFFLINE` | Not connected |
| `SPEAKS`, `ON AIR`, `NEXT`, `MIC OFF`, `READY` | Is talking, on Program, on Preview, microphone off, ready |

- **Hold to talk**: only while held. If Companion or the network drops, it closes by itself within 3 seconds. **Talk on / off** stays on until pressed again.
- Also: talk to and call everyone or the directors, answer, clear calls, listen, volume, my microphone, all sound off, the picture for phones, open the Intercom window.
- Variables, for example: `$(hongmix:intercom_2_name)`, `$(hongmix:intercom_2_status)`, `$(hongmix:intercom_2_ping)`, `$(hongmix:intercom_talking_to)`, `$(hongmix:intercom_calls)`.
- Your own tools: send `IntercomTalkHold` every second while the button is down and `IntercomTalkOff` when it is released. To open talk from another computer, HongMix's remote control must have a password.

**Presets › Recording Pause**: pause and resume all recordings, or one MultiCorder input. Orange `PAUSED` = all paused, yellow = some.

**How it works**
- Buttons call the HongMix HTTP API (`/api/?Function=…`). The list of actions is made from HongMix's own `docs/api/functions.json`, so every API function has a button.
- Colors and texts come live over `ws://…:8088/api/ws`: HongMix sends the whole state once, then only what changed. If the link drops it reconnects in 1–10 s and polls meanwhile.
- Variables you can put on a button, for example `$(hongmix:vptz_selected_name)`, `$(hongmix:vptz_3_status)` (`AUTO B` or `2.0x`), `$(hongmix:ccu_iris)`, `$(hongmix:data_1_name)`.

**Options and defaults**
- **Dangerous on air**: functions that can disturb the show (stop stream, close input …) only run when this box is ticked on that button. Off by default.
- **Polling only** (connection setting): off; use it with older HongMix.
- Feedbacks for any value: **Any state value** (a path in `/api/state`) and **Input: a state field is on**.

**Common mistakes**
- *Button does nothing, log says "marked dangerous on air".* Tick **Dangerous on air** on that button, if you really want it.
- *No feedback.* Check the password and that Remote Control allows devices on the network (not **Links only**).
- *Virtual PTZ or CCU buttons do nothing.* Without a camera/input chosen on the button they act on the one selected in HongMix: select it first, or set the option on the button.
- *Data buttons act on the wrong source.* The presets use data source 1; change the name in the button's action.
- *Old buttons after updating the module.* Presets are templates: placed buttons pick up the update. Re-drag only if a button was made before 0.3.0.

> [!WARNING]
> **Experimental (module install and live push) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

---

[← 12. Web remote and Web server](12-web-remote.md) · [Contents](README.md) · [14. HyperDeck and Videohub →](14-hyperdeck-videohub.md)

## TCP sign-in and tokens (2.9.4)
Turn on **Settings › Network › Require password on TCP too** and TCP 8099 clients must send `AUTH <password or token>` as their first line (reply `AUTH OK` / `AUTH ER`). A client that sends nothing within 10 s, or another command first, is disconnected. After 5 wrong tries in a minute, that device waits a minute. This Mac isn't exempt. Also, after 60 wrong tries a minute from all devices together, other devices must wait out that minute. This Mac, devices that signed in before and listed IPs are exempt.
**TCP tokens** can be used instead of the password. A "Switch only" token can cut, run transitions, stingers and overlays, set volume and mute, and go to the next/previous rundown item; files, settings and output start/stop are refused (`FUNCTION ER Not allowed with this token`). "Full" equals the password. A token is shown in full only when it's made, so copy it then.
- Note: TCP tools that can't send AUTH won't connect. Check yours before turning this on. The Companion HongMix module uses HTTP and isn't affected. Off = as before, no sign-in.

## State API and live push (2.9.5)
A Companion module or your own tool can read HongMix's whole state at once and then receive only what changes. Sign-in is as before (the web/HTTP password for HTTP, AUTH for TCP).

| Address / command | What you get |
|---|---|
| `GET /api/state` · TCP `STATE` | The whole state as JSON: everything in `/companion.json` plus input keys, levels (dBFS), outputs and their errors, buses, HyperDeck, Videohub, transitions and stingers |
| `GET /api/info` · TCP `HELLO` | App version, `apiVersion` (now `"1"`), list of capabilities |
| `GET /api/ping-bg` | (3.0.0) Answered off the main thread: `mainHangs` with `count`, `longestMs`, `mainLagMs`, `hungNow`. Tells "the main thread is stuck" from "slow". `/api/state` also has `mainHangs` (`count`, `longestMs`). Each UI hang (no answer for 2 s) leaves an Incidents folder with every thread's stack |
| TCP `SUBSCRIBE STATE` | First `STATE FULL {…}` on one line, then only changed paths: `STATE PATCH {"inputs.2.muted":true}` (at most 15 times a second, levels 10). Removed paths are `null` |
| `ws://<Mac IP>:8088/api/ws` | The same over WebSocket (`{"state":…}`, then `{"patch":…}`). With a password set, use Basic auth or the `X-HongMix-Key` header. Not open in "links only" mode |

- For machines, `docs/api/functions.json` now gives each function's parameters (`args`), `category` (Companion grouping), the state paths that show its result (`state`), and `safe` (`false` = dangerous on air: removing an input, resets, clears… a module should ask first).
- `/companion.json` and the XML status are unchanged. Their values now come from one place, so they can't disagree.
- With no subscriber, the push doesn't run at all.
