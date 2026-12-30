<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 5. Overlays 1–8

Overlays put an input on top of Program, like lower thirds, logos, bugs and PIP. There are **8 channels**. Each channel holds one input, has its own color and its own transition, and goes on and off independently of CUT and AUTO.

## How overlays sit on the picture

- **Stacking order**: Program at the bottom, then Overlay 1, 2 … 8 on top (8 is the highest). A Stinger is drawn above all of them.
- **Independent of switching**: an overlay stays on air through CUT, AUTO and every transition until you take it off. Changing Preview never changes what a channel holds.
- **Preview shows no overlays**: the Preview monitor shows the next input on its own. Overlays are added only to Program (and to the outputs that take Program).
- **Sound**: an input on an overlay is heard in the program mix as it fades in, just like an input on Program.
- An input set to **Not sent to air** (for example a Clock) can't be put on an overlay.

## Putting an input on an overlay

1. Press one of the numbers **1–8** on an input tile.
2. The input goes on top of Program on that channel, with the channel's transition. When the number lights up, it is on air.
3. Press the same number again to take it off.

If another input is already on that channel, pressing a new input's number replaces it.

### The overlay keys in the transition column

The **Overlay** block in the transition column has round keys **1–8** in each channel's color, filled when that channel is on air.

- A key puts the **last input used on that channel** on or off. Hover over it to see which input it holds.
- A key is dimmed until the channel has an input. Assign one from a tile first.

### Assigning without going on air

Right-click a tile › **Assign to overlay (not on air)** › **Overlay N** stores that input on the channel without showing it. Later the channel's key, a shortcut or Companion brings it in. A channel that is on air can't be changed this way (that would change the picture).

> [!TIP]
> **Use it when** you prepare the show: assign the logo to Overlay 1, the name strap to Overlay 2 and the sponsor bug to Overlay 3 before air. During the show you only press the round keys 1, 2, 3.

## Overlay settings

Open **⋯ Tools › Overlay Settings…** and choose the channel at the top (**Overlay 1–8** or **Stinger 1**).

| Setting | What it does |
|---|---|
| **Type** | **Full Screen** (the input as it is, with its own position) or **Picture In Picture** |
| **Transition Effect** | **Cut**, **Fade**, **Zoom** or **Slide** for this channel, in and out |
| **Effect Duration** | 0–5000 ms |
| **Duration** | Takes the overlay off by itself after this many seconds (0 = stays on) |
| **Picture-in-Picture Position** | For PIP: **Zoom**, **Pan X**, **Pan Y**, and **Top left / Top right / Bottom left / Bottom right** |

- **Stinger 1**: a media input (for example a ProRes 4444 MOV with alpha) and its **Cut Point** in ms. See [Chapter 4](04-switching.md).

> [!TIP]
> **Use it when — Duration** A lower third that should stay up for 8 seconds: set **Duration** to 8 on its channel. Press the key once and it leaves by itself, even if you are busy with cameras.

## Keyboard, MIDI and API

- **Shortcuts**: in **Settings › Shortcuts**, **Add the default set** puts Overlay 1–4 on F1–F4. Choose the **Input** for each overlay shortcut (`OverlayInputN` needs one). You can also assign `OverlayInputNIn`, `OverlayInputNOut` and `OverlayInputAllOff`.
- **MIDI**: map any overlay function to a button with **Learn** ([Chapter 13](13-external-control.md#midi)).
- **API** (N = 1–8):

| Function | Action |
|---|---|
| `OverlayInputN` (Input=) | On if off or a different input, off if that input is on |
| `OverlayInputNIn` (Input=) | On with the channel's transition |
| `OverlayInputNOut` | Off with the channel's transition |
| `OverlayInputNOff` | Off at once, with no transition |
| `OverlayInputNLast` | Brings the channel's last input back on |
| `OverlayInputAllOff` | Takes every channel off |

The XML status (`/api`) lists the on-air input of each channel under `<overlays>`.

## Tally and MultiView

- An input on an overlay that is on counts as **on air**: its tile, the MultiView border, the camera tally page, NDI tally and MIDI LEDs show it red, the same as Program.
- With **One tally rule** on ([Chapter 15](15-settings.md)), inputs shown inside layers and MultiLayout boxes of an overlay light red too.
- During a transition, the input coming in is **on air** (red) too, as soon as AUTO starts or the T-bar moves. With a stinger it turns red at the cut point. (3.0.2)

## Leaving overlays off an output

You can leave some overlays off each output (for example, a recording without the logo and a stream with it). See [Chapter 9](09-outputs.md#output-sources-and-leaving-out-overlays). If you need a picture with no overlays at all, choose **Clean (no overlays)** as the output source. For an external keyer, **Overlay alpha** sends only the overlays with transparency ([Chapter 9](09-outputs.md#external-ndi-omt-and-decklink)).

---

[← 4. Switching scenes](04-switching.md) · [Contents](README.md) · [6. Input settings →](06-input-settings.md)
