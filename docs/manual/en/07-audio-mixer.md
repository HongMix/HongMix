<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 7. Audio mixer

The slider icon on the bottom bar shows or hides the mixer. The window button turns the **Audio Mixer** into its own window; closing that window returns it to the main screen.

<img src="../../screenshots/2.9.0/audiomixer-window-en.png" width="640" alt="Audio Mixer window">

## Which channels appear

- **Master** and the buses you use are always visible. Add buses A–G with **+ Bus**.
- A media input gets a strip once an audio track is detected; a live input gets one once real sound arrives.
- The waveform button collapses and expands the meters, and the arrow collapses and expands all input strips. Per input, use **Audio Settings › Visible in Mixer**.
- A **Test Signal** input also gets a strip (fader, mute, FX, delay).

## Channel controls

| Control | Action |
|---|---|
| Fader | Volume |
| Mute | Sound off/on. Click cycles; right-click picks **AUTO** / **ON** / **MUTE** directly |
| **M**, **A**, **B** … | Send to Master or a bus |
| **Solo** (headphones) | Listen to only this channel on the headphones |
| **→** (Audio Auto) | Sound on only while the picture is in Program |
| **FX ▾** | Noise reduction, Gate, EQ, Compressor, Gain (0–24 dB), **Audio delay** |
| ⚙ | Audio Settings: EQ, compressor, gate, delay, channel mode, auto ducking |

The grid icon opens the **Audio Bus Manager** (input × bus routing). Set the headphone volume and press **Monitor** to listen on the Mac's default output.

## Channel names and numbers

<img src="../../screenshots/2.8.3/02-mixer-channel-name-en.png" width="640" alt="Mixer channel name">

- Right-click an input strip › **Name and Color…**: set a name used only in the mixer (for example "MC wireless 1") and a color. The input tile name stays the same.
- Right-click › **Show input numbers (all channels)**: puts the input number on every strip.
- Bus strips can also be renamed (for example "IEM drums") and colored by double-click or right-click. The letter (**A**) stays so the API is never confused. API: `SetBusName`, `SetBusColor`.

> [!TIP]
> **Use it when** your audio lead calls "bring up lav 3, please". Matching the input numbers and mixer names to the show's cue sheet makes it fast.

## Per-input audio delay

Delay an input's sound to match its picture. Use it when camera video arrives later than the sound after passing through NDI or a capture card.

| Input | Range | Why |
|---|---|---|
| Live input (camera, NDI, audio devices such as Dante) | **0 to +6000 ms** | Live sound is "now" the moment it arrives, so it can only be delayed, never advanced |
| File input | **−1000 to +6000 ms** | A file's sound is read ahead, so it can also be moved earlier |

**Where to change it (two places)**
1. Input ⚙ › **Audio** › **Audio delay (ms)**: type a number, use the **−** / **+** buttons (one frame per click), drag the slider below (10 ms steps, applied while dragging), press **Reset**, or press **Measure…** on the right to open [A/V Sync Measure](09-outputs.md#av-sync-measure-new-window) directly.
2. **FX › Audio delay … ms** on every input channel in the main window and the **Audio Mixer** window: the same value. Changing one changes the other. A delayed channel shows `+120ms` on its FX button.
   It has the same **−** / **+** buttons, the 10 ms slider (applied while dragging, over the input's whole range, for example 0–6000 ms for a live input), **Reset** and **Measure…**. In the **Audio Mixer** window the per-channel value is a read-only badge; change it in the FX menu.

<img src="../../screenshots/2.9.0/audiodelay-en.png" width="640" alt="Input ⚙ › Audio › Audio delay">

- You can change it on air; a short fade is applied, so there is **no click.**

> [!TIP]
> **Use it when — Dante**
> For example, a microphone coming in through a Dante virtual sound card has almost no delay, but the NDI camera that films that speaker arrives about 100 ms late. Set that audio input's delay to +100 ms and lips and sound line up. Get the exact value with [A/V Sync Measure](09-outputs.md#av-sync-measure-new-window).

> [!WARNING]
> A live input whose sound is **later** than its picture can't be fixed with audio delay. Delay the video at the camera or converter, or delay the sound of the other inputs you mix with it.

## Plugins (noise reduction, Gate, EQ, compressor)

Input strips use **Noise reduction**, **Gate**, **EQ** and **Compressor** from **FX ▾**. Noise reduction (3–24 dB) learns constant hiss, hum and fan noise with no added delay, and is for inputs only. Buses and Master use Gate, EQ and Compressor before the fader.

API: `PluginOn` / `PluginOff` / `PluginOnOff`, `SetPlugin` (for example `Value=denoise,amount,12`, `Value=comp,ratio,4`).

## Detailed EQ (live spectrum)

<img src="../../screenshots/2.8.2/03-detailed-eq-spectrum-en.png" width="640" alt="Detailed EQ">

1. Click **Detailed EQ…** from the settings button next to EQ in the channel's **FX ▾** (or from EQ in Audio Settings). A separate window opens.
2. Turn on **Enable EQ** (when off, it is bypassed).
3. Drag a point to change frequency and gain. **⌥-drag** or scroll = width (Q), double-click = reset the band.
4. Band shapes: **Low shelf**, **Bell**, **High shelf**, and **Low cut** / **High cut** (HP/LP: cut lows or highs, with a **Slope** choice).
5. The blue area is the live sound (spectrum). Compare with **Pre-EQ** / **Post-EQ**. **Reset to default** returns every band to its starting value.

> [!TIP]
> **Use it when** a lecture-hall mic has a low-end rumble: set the low cut to 80–120 Hz. If a feedback frequency jumps out in the spectrum, cut it with a narrow bell.

## Per-bus own level

When you use buses, **M | A | B …** appears above the mixer. Choose **A** and each input fader sets the level that input sends **only to bus A**, and the strip title gets **→A**. Master stays as it is, so you can change the IEM or stream mix without touching the broadcast mix. Press **M** or an empty area to return.

- **Follows fader** (default): bus level × channel fader.
- **Own level**: independent of the channel fader (Mute and Audio Auto still apply).

API: `SetBusSend`, `SetBusSendFollow` / `SetBusSendOwn`.

## Auto ducking

Input ⚙ › Audio Settings: on the host mic, "when this input talks, lower other sound"; on music, "lower this input". Defaults: −15 dB, detect −38 dB, release 0.9 s.

## Audio Unit plugins (experimental)

Turn on **Settings › General › On-Air Safety › Audio Unit plugins (experimental)** (off by default) to put installed AU effects (for example AUPeakLimiter) on channels, buses and Master. Plugins run in a separate process; if one is slow or hangs, it is skipped and the original sound keeps going out. VST and VST3 are not supported. A warning appears if latency exceeds 5 ms. The management window is **HongMix menu › Audio Unit plugins…**.

## Sharing the mixer with your audio engineer

**Share link** in the Audio Mixer window: a link that lets a phone or tablet on the same network control only the mixer (faders, meters, **M**, **S**, buses). Inputs in Program get a red border. It has its own key, and making a **New link** cuts off the old one. **Settings › Web server › Remote control** must be on.

## X-Touch / Mackie Control

<img src="../../screenshots/2.8.3/01-xtouch-midi-settings-en.png" width="640" alt="X-Touch MIDI settings">

Plug in a Behringer X-Touch (or a Mackie Control-compatible device) and its motorized faders follow the HongMix mixer.

1. Turn the X-Touch on in **MC mode** (device menu).
2. In **Settings › MIDI › Mackie Control (Behringer X-Touch)**, turn on **Use the X-Touch as a mixer**.
3. Leave the port on **Automatic (X-Touch / Mackie)** or choose one yourself. For a network connection, connect to the X-Touch in macOS **MIDI Network Setup** and then pick that session. **How to connect over the network** (3.0.2) on the same screen lists every step.
4. If you see "No X-Touch found", check MC mode and the cable and click **Rescan devices**.

| X-Touch | HongMix |
|---|---|
| Faders 1–8 | Audio Mixer input channels (fader 9 = Master) |
| MUTE / SOLO | Mute / Solo |
| SELECT | That input to Preview |
| REC | Audio follows video (Audio Auto) |
| Knob | Balance (press for center) |
| BANK / CHANNEL | Next group of channels |
| Scribble strip | Channel name and number, tally color (Program red, Preview green) |

> [!NOTE]
> The X-Touch was tested with a simulator, not real hardware. Please try it on a real unit and let us know.


## Audio Player (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/d-audio-player-controls-en.png" width="480" alt="Audio Player"></p>

A music player for walk-in music, breaks and stings, with playlists, shuffle, repeat and crossfade; its sound is one channel in the Audio Mixer.

**Step by step**
1. Open it: **Tools › Audio Player** in the menu bar (with the modules column on, also **View › Modules**).
2. Drag music files or folders into the track list, or click **Add Files…**. Make more lists with **+** (**New playlist**); right-click a playlist tab to rename, save or delete it.
3. Double-click a track (or right-click › **Play now**) or press **▶** (**Space**). The first track you play adds the **Audio Player** channel to the Audio Mixer (or add it yourself: **Add Input › Audio › Audio Player**).
4. **Raise the Audio Player fader.** A new Audio Player channel starts at **−∞ (silent)** on purpose, so music never jumps on air by surprise. The window shows a reminder while the fader is down.
5. **⏮** previous (after 3 s: back to the start of the track), **⏹** stop with a short fade-out, **⏭** next with a crossfade.

**Options and defaults**
- **Shuffle**: off. **Repeat**: off → whole list → one track (click to step through).
- **Crossfade**: Cut (none) or a number of seconds the next track overlaps.
- The channel is not "audio follows video": it always goes to its buses, like a mic. Volume, mute and buses are set on the channel in the mixer.
- Nothing plays when a project opens. There is only one Audio Player input ("Already added").

**Common mistakes**
- *"It plays but I hear nothing."* The fader is at −∞. Raise the **Audio Player** channel in the Audio Mixer.
- *Music also goes to an IFB / mix-minus bus.* Turn that bus off on the Audio Player channel.
- *"File not found" on a track.* The file moved or the disk is unplugged; add it again.

## Mute on one bus only, and POST / PRE labels (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/d-safety-options-en.png" width="560" alt="Safety options"></p>

Lets the audio key mute an input on one bus (or on Master only) while the other buses still get it, for example a host mic muted on the stream but kept in the IFB.

**Step by step**
1. Turn on **Settings › General › Safety › Audio key can mute one bus only**.
2. To mute on one bus: choose the bus view at the top of the mixer (**A**, **B** …), then press the input's audio key. It shows an orange **MUTE A**: muted on bus A only; Master and the other buses still get it.
3. To mute on Master only: in the Master view, right-click the audio key › **MUTE Master only**. The buses still get it; mix-minus feeds follow the Master mute.
4. Press the key again to un-mute.
- In a bus view, each strip shows **POST** (green: the bus follows the channel fader) or **PRE** (blue: the bus has its own level). Click it to switch. The labels are always shown; no option needed.

**Options and defaults**: the one-bus mute is **off** (the audio key always mutes everywhere, as before). A one-bus mute never adds or removes a bus routing, so **AUTO / ON** can't put a mic on a bus it didn't feed.

**Common mistakes**
- *Orange MUTE A, but the audience still hears it.* It's muted on bus A only. Use the Master view key (or **MUTE (everywhere)** in the right-click menu) to mute it everywhere.
- *Option off, but an old project had bus mutes.* With the option off they are ignored and the key mutes everywhere.

## Fader dB scale selects the strip (3.0.0)

A click on a fader's dB scale, or on the empty sides of a strip, selects that strip (Master or a bus) instead of moving the fader. Only the fader groove and the fader cap move the level, so a stray click no longer changes a level on air. Nothing to set.

## Audio dropouts from NDI and SRT inputs (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/d-lipsync-audio-en.png" width="480" alt="Lip sync and gap filling"></p>

Tells HongMix's own audio gaps apart from the source's, and can hide very short gaps.

**Reading it**: **Statistics & Monitoring** (bar-graph icon, far left of the bottom bar) shows the underrun count with **(starved / silent)** after it.
- **Ring starved** (red): the sound arrived, late, but HongMix's buffer ran dry: a HongMix-side problem. Please report it.
- **Source silent**: the source sent nothing for that time (sender stall, network loss). Check the sender and the network.

**Options** (both in **Settings › Engine › Advanced (engine)**, **off** by default, take effect at once)
1. **Fill short audio gaps**: when an input briefly drops out, the last 10 ms is continued and faded out within 40 ms instead of a hard click.
2. **Adaptive audio buffer for NDI and SRT**: when sound from an NDI or network stream input arrives late and its buffer runs dry, the buffer grows, **never by more than one frame** (to keep lip sync), and shrinks slowly after 20 s without trouble. Statistics shows the added time in parentheses (+n ms).

**Common mistakes**
- *Many "source silent" counts.* Not fixed by these options: the sender or the network is losing sound.
- *Lip sync looks off with the adaptive buffer.* It adds at most one frame; turn it off and tell us.

> [!WARNING]
> **Experimental (Fill short audio gaps, Adaptive audio buffer) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

## Operating the mixer from another Mac (3.0.8)

With two Macs linked, the sub Mac's Audio Mixer window can operate the main Mac's mixer. See [chapter 22, Mac Link](22-mac-link.md).

---

[← 6. Input settings](06-input-settings.md) · [Contents](README.md) · [8. Titles and MultiView →](08-titles-multiview.md)

## Audio matrix (2.9.4)
**Tools › Audio Matrix (⌥⌘U)**: inputs × Master and buses A–G. Click a cell to turn a send on/off, drag up/down for the send level (dB), ⌥-click for Pre (blue, ignores the fader) / Post (green, follows the fader). Bus names (editable) and bus meters are at the top; "Always in the mixer" and the bus each output carries (mix-minus for stream outputs) are at the bottom. With many inputs only the input rows scroll.
