<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 4. Switching scenes

The basic idea: prepare in **PREVIEW** and send to **PROGRAM**.

## Basic sequence

1. Click an input tile. It appears in PREVIEW.
2. **CUT** (or **Space**) switches immediately; a transition button switches with an effect.
3. The input that was in Program moves to Preview, so pressing CUT again takes you back.

## Transition column

| Action | Result |
|---|---|
| Transition tab | Chooses the slot used by **AUTO** and the T-Bar. Right-click to change the effect. **⌥1–4** run a slot directly |
| Effect and time | The effect and 0–5 second duration of the selected slot |
| **CUT** | Preview to Program instantly |
| **AUTO** | Transition with the selected effect and time |
| **Quick Play** | Runs transition 1 (default 0.5 s fade). Shortcut **Return** |
| **T-Bar** | Push for a manual transition |
| **OVERLAY 1–8** | Put overlay channels on/off ([Chapter 5](05-overlays.md)) |
| Stinger | Choose a media input and a cut point, then run. Plays only once even if Loop is on. API: `SetStinger Input=… Value=cut point in ms` |
| **FTB** | Fade To Black (sound too). Press again to come back. |

Turn on **Settings › Appearance › Show the clock above the transition column** to show the current time above the transition column.

## Shortcuts

| Key | Action |
|---|---|
| Space | Cut |
| Return | Quick Play |
| 1 – 9 | Input 1–9 to Preview |
| ⌘1 – ⌘9 | Input 1–9 straight to Program |
| ⌥1 – ⌥4 | Transitions 1–4 |
| ⇧⌘B | FTB |
| ⌘I | Add input |
| ⌘O / ⌘S | Open / Save project (New Project has no shortcut: use the **[New]** button at the top left) |
| ⌘W | Close the front tool window or sheet (does not close the main switcher or display output) |
| ⌘+ / ⌘− / ⌘0 | Interface zoom in / out / actual size |

In **Settings › Shortcuts** you can assign any function to any key (a default set is provided).

> [!WARNING]
> **New project while outputs are running**
> **[New]** (New Project) or Open stops all outputs. Don't turn off **Settings › General › Safety › Ask before New / Open while streaming or recording** (on by default).

## Direct live / On take

The small button in the Preview monitor's title bar chooses when changes to the position, crop and color of an input that is on air go out.

- **Direct live** (lightning bolt): changes go to air the moment you make them.
- **On take** (hourglass, yellow): changes show only in Preview and go out at the next transition (CUT/AUTO) or when you press the **Send changes (n)** button.

> [!TIP]
> **Use it when** you need to fine-tune a PIP position or color on air without letting viewers watch you adjust it — set it to **On take**.

---

[← 3. Adding inputs](03-inputs.md) · [Contents](README.md) · [5. Overlays 1–8 →](05-overlays.md)

## Stinger 1–4 (2.9.4)
Pick **Stinger 1–4** by name in the transition column's Stinger picker and run it with **STINGER**. **⌃⌥1–4** run each stinger directly (⌥1–4 pick transitions 1–4).
**Tools › Stinger Settings (⌥⌘S)**: for each tab 1–4 set the name, media (codec, alpha), length, a 12-frame filmstrip with how much each frame covers, **Find automatically** (cut point), sound and level, and "program −10 dB during the stinger". **Play in Preview** plays it in Preview only and puts the previous Preview back when it ends (not on air).
- Tip: the level and −10 dB affect Audio Auto (AFV) channels only.
