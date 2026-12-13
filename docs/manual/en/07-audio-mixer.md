<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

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
3. Leave the port on **Automatic (X-Touch / Mackie)** or choose one yourself. For a network connection, connect to the X-Touch in macOS **MIDI Network Setup** and then pick that session.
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

---

[← 6. Input settings](06-input-settings.md) · [Contents](README.md) · [8. Titles and MultiView →](08-titles-multiview.md)

## Audio matrix (2.9.4)
**Tools › Audio Matrix (⌥⌘U)**: inputs × Master and buses A–G. Click a cell to turn a send on/off, drag up/down for the send level (dB), ⌥-click for Pre (blue, ignores the fader) / Post (green, follows the fader). Bus names (editable) and bus meters are at the top; "Always in the mixer" and the bus each output carries (mix-minus for stream outputs) are at the bottom. With many inputs only the input rows scroll.
