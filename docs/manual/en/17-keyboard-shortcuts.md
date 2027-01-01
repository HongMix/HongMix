<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 17. Keyboard shortcuts

Every key HongMix knows, by window. A window's keys work only while that window is in front. If HongMix is not the front app during a show, an orange band warns you ([Chapter 11](11-on-air-safety.md#when-another-app-takes-the-keyboard)).

> [!TIP]
> Any function can also go on a key of your own (**Settings › Shortcuts**), a MIDI controller, or a Companion / Stream Deck button. See [Your own shortcuts and other controllers](#your-own-shortcuts-and-other-controllers) below.

## Main window

| Key | Action |
|---|---|
| Space | **CUT** (Preview to Program) |
| Return | **Quick Play** (runs transition 1) |
| 1 – 9 | Input 1–9 to Preview |
| ⌘1 – ⌘9 | Input 1–9 straight to Program |
| ⌥1 – ⌥4 | Transitions 1–4 |
| ⇧⌘B | **FTB** (Fade To Black), again to come back |
| ⌘I | **Add Input** |

## Menus

| Key | Menu item |
|---|---|
| ⌘, | HongMix › **Settings…** |
| ⌘Q | HongMix › **Quit HongMix**. It asks first while something is streaming or recording, while a monitor or LED wall output or Remote Studio is running, and when quitting would delete Replay footage. Return and Space mean **Cancel**; to quit, click **Quit** (3.0.2) |
| ⌘N | File › **Turn On Features…** (3.0.1) |
| ⌘O | File › **Open Project…** |
| ⌘S | File › **Save Project…** (always asks for a file name, see [Chapter 18](18-projects-and-backups.md#saving-and-opening-a-project)) |
| ⌘W | File › **Close Window**: closes the front tool window or sheet. It never closes the main switcher window or a Display output; there it only beeps. A question box (for example "Stop the stream?") must be answered with a button, so ⌘W beeps there too |
| ⌘+ / ⌘− / ⌘0 | Window › **Zoom In** / **Zoom Out** / **Actual Size** (interface zoom) |
| ⇧⌘T | Tools › **ToolViewer** (only when **Settings › General › Extra features › Tools menu and ToolViewer** is on) |

> [!WARNING]
> **New Project has no shortcut, on purpose**, so it can't be hit by accident. Use the **[New]** button at the top left of the top bar (File › New Project… does the same).
>
> [New] and ⌘O stop every output. Keep **Settings › General › Safety › Ask before New / Open while streaming or recording** on (default).

## Replay

In the **Replay** window ([Chapter 10](10-replay-captions.md#instant-replay)):

| Key | Action |
|---|---|
| ⇧⌘R | **Record** on / off (replay recording) |
| 1 – 4 | Camera angle of the selected channel(s) |
| Space | Play / Pause |
| ← / → | Back 1 frame / Forward 1 frame |
| I | **SET IN** |
| O | **SET OUT / SAVE CLIP** |

While the cursor is in a field (delay time, clip name), these keys type into that field.

## Video Cue

In the **Video Cue** window ([Chapter 3](03-inputs.md#video-cue)):

| Key | Action |
|---|---|
| Space | **GO** (start the next cue) |
| Esc | **STOP** (fade out the current cue) |

While you are typing in a field (a cue name, a number), Space and Esc belong to the field: Esc ends the typing.

## MultiLayouts

In the **MultiLayouts** window ([Chapter 3](03-inputs.md#multilayouts)):

| Key | Action |
|---|---|
| Return / Enter | **TAKE** (the preview scene goes on air) |
| 1 – 9 | Take scene 1–9 |
| ← / → | Previous / next scene |

While you are typing in a field (renaming a scene), the keys go to the field.

## ToolViewer

| Key | Action |
|---|---|
| ⌃⌘F | Full screen |
| ⌘Esc | From a tool shown large, back to the grid |

The tools inside ToolViewer keep their own keys (Video Cue Space / Esc, MultiLayouts 1–9, ← → and Enter).

## PTZ Control

In the **PTZ Control** window ([Chapter 6](06-input-settings.md#ptz)). The keys go by their place on the keyboard, so they also work with a Korean input source.

| Key | Action |
|---|---|
| 1 – 9 | Select PTZ camera 1–9 |
| Tab | Next camera |
| W / A / S / D | Tilt up / pan left / tilt down / pan right (hold) |
| Q / E | Zoom in / out (hold) |
| Z / X | Focus near / far (hold) |
| F | Auto focus |
| U I O · J K L · M , . | Recall presets 1–9 |
| Shift (held) | Faster movement |

Releasing a key stops that movement. When the window loses focus, every movement stops. While you type a preset name, the keys go to the field; Esc or Return leaves the field.

## Teleprompter

In the **Teleprompter** window ([Chapter 9](09-outputs.md#teleprompter)), when you are not editing the script:

| Key | Action |
|---|---|
| Space | Start / pause |
| ← / → | Slower / faster |
| ↑ / ↓ | One line back / one line forward |
| Page Up / Page Down | Previous block / next block |
| B | Black |
| ⌘Return | **Apply** the script changes |
| Esc | Leave the script editor (then the keys above work) |

## Input position and layers editor

In the picture editor of an input's **Position** and **Layers** tabs ([Chapter 6](06-input-settings.md#position)):

| Key | Action |
|---|---|
| ←→↑↓ | Move 1 px (click the picture first; it shows **Arrow keys active**) |
| ⇧ + arrow | Move 10 px |
| ⌘A | Select every layer (Layers tab) |
| ⌘Z | **Undo** the last change |

## Remote Guests chat

In the **Remote Guests** window, **⌘Return** sends the chat message.

## Web Browser inputs and Display output

- **Web Browser input**: while you operate a page with the keyboard, keys go to the page. **Esc** hands the keyboard back to the switcher ([Chapter 3](03-inputs.md#web-browser)).
- **Display output** in full screen: **Esc** closes it (double-click and right-click do too, [Chapter 9](09-outputs.md#display-full-screen-monitor)).

## Dialogs

- **Return** presses the highlighted button (OK, Save, Close).
- When you stop a running recording or stream from the bottom bar, HongMix asks first, and **Return** chooses **Cancel**. To stop, click **Stop recording** / **Stop stream**.

## Your own shortcuts and other controllers

Shortcuts that change the picture, such as cuts, transitions and overlays, run only once while you hold the key. (3.0.2)

**Settings › Shortcuts** ([Chapter 15](15-settings.md#shortcuts)):

1. Click **Add Shortcut**, then press the key (with ⌘ ⌥ ⇧ ⌃ if you like).
2. Choose the function, and if needed an input and a value.
3. Or click **Add the default set (F1–F4 overlays, F5 record, F6 stream, F12 FTB)**.

- Your own shortcut **takes priority** over the built-in keys above (for example, if you put Space on something else, Space no longer cuts).
- They don't fire while you are typing in a text field or a web page.
- In the **Video Cue**, **MultiLayouts** and **ToolViewer** windows, the plain keys those windows use (Space, Esc, 1–9, arrows, Return) stay with the window.
- If a shortcut's function fails, the reason appears at the bottom of the main window (**Shortcut ⌘X: …**).
- Shortcuts belong to this Mac, not to the project ([Chapter 18](18-projects-and-backups.md#what-a-project-holds-and-what-stays-on-the-mac)).

The same functions can be run from **MIDI** (**Settings › MIDI**), **Bitfocus Companion / Stream Deck** and the HTTP / TCP API ([Chapter 13](13-external-control.md)). The full list of function names is in [FUNCTIONS.md](../../FUNCTIONS.en.md).

## Clip Studio (3.0.8)

| Key | Action |
|---|---|
| Space | Play / pause |
| ← / → (with ⇧) | Move 1 s (10 s) |
| , / . | One frame back / forward |
| 1–9 | Marker of that category |
| I / Esc | Clip start / cancel |
| L | To live |

---

[← 16. Troubleshooting and known limits](16-troubleshooting.md) · [Contents](README.md) · [18. Projects and backups →](18-projects-and-backups.md)
