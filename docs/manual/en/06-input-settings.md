<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 6. Input settings

Double-click an input tile, or use the ⚙ menu › **Properties…**. Tabs: **General**, **Color Adjust**, **Key / Fill & Key**, **Position**, **Layers**, **Audio Settings**, and, depending on the input, **Playback**, **List**, **Triggers** and **PTZ**. The edit preview stays fixed on the right while only the settings on the left scroll.

## Position

<img src="../images/en-04-position.png" width="640" alt="Position editing">

- Drag inside the box to move it, and drag the yellow corners to resize.
- Drag the orange edge handles to crop. **Option**-drag moves the visible part within the cropped area.
- Type into the number fields, or use **↑↓** (one step) and **⇧+↑↓** (ten steps). **Opacity** and **Rotation** work the same way.
- **Fit** (keeps the aspect ratio, black bars), **Fill** (keeps the aspect ratio, overflow is cropped), **Stretch** (ignores the aspect ratio), horizontal and vertical zoom for LED wide screens, **Center**, and **Reset position**.

## Layers (split screens and PIP)

<img src="../images/en-05-layers.png" width="640" alt="Layer editing and presets">

To build a 4-up split screen:

1. Add **Add Input › Colour › Transparent** (or a background color).
2. Open that input's **Layers** tab.
3. Pick a layout under **Apply Template**: 2-, 3-, 4- (2×2), 9- (3×3) and 16-up, 1+3, 1+5, PIP and more.
4. Pick an input for each cell, or use **Auto-assign Inputs** to fill 1, 2, 3… in order.
5. Set **Fit** / **Fill**, **Gap** and **Border**.
6. Send this input to Program or to an overlay.

- **Select several** (⇧-click, ⌘A), then align, make horizontal/vertical gaps equal, or use **Same Size**.
- **Snap**: sticks to the edges and centers of the screen and of other layers.
- **Trim Transparent Background**: removes empty transparent margins from titles and PNGs so fill is based on the real graphic.
- **Presets**: **Save Current Placement as Preset…**. Reuse them on other inputs and in other projects. API: `LayerPreset`.
- **⌘Z** undoes the last change.

## Color correction and LUTs

- **Light**: exposure (−3 to +3 stops), contrast, highlights, shadows, blacks.
- **Color**: temperature, tint, saturation, hue.
- **Lift / Gamma / Gain**: R, G and B for dark, mid and bright areas. **Reset All**.
- **LUT**: 3D `.cube` files, strength 0–100%. Convert S-Log3, V-Log and C-Log to Rec.709. Processed on the GPU.

## Key

**Key / Fill & Key**: chroma key, alpha, and **AI background removal**, which keeps only the person with no green screen (transparent, blur or image background; Fast, Balanced, Accurate). For 59.94p, Fast is recommended.

- Chroma key **Mode › Advanced**: matte, edge, spill removal, choke, soft edge.
- In a 1080p59.94 test, up to four HD key inputs or two 4K key inputs fit inside a frame. Four 4K inputs exceeded the frame time.

> [!WARNING]
> Always test AI background removal and chroma key with the real camera and lighting before the show.

## AI upscaling

On Apple Silicon with macOS 26 or later, this sharpens low-resolution sources (for example a 720p webcam or old footage) in real time. Until the input is in Program, Preview or a layer that is on the stream, it stays idle and uses no GPU.

## Triggers

Runs functions automatically when an input enters or leaves Program, enters or leaves an overlay, finishes playing, or when a countdown reaches 0. "This input" means itself, you can add a delay in ms, and ▶ tests it immediately.

> [!TIP]
> **Use it when** the opener video ends and you want an automatic Fade to Camera 1, a sound effect when a lower third goes up, or a Script to run when a countdown hits 0 ([Chapter 13](13-external-control.md#scripts)).

## PTZ

<img src="../../screenshots/2.9.0/ptz-window-en.png" width="640" alt="PTZ window">

**Connect**
1. In the input settings **PTZ** tab of a live input (Camera, NDI, SRT, capture card), choose the **Connection**: VISCA (IP address, port, **VISCA address**) or NDI (controls through this input's NDI connection; only for cameras that support NDI PTZ).
2. Click **Connect**.
3. Move the camera to the position you want, type a name and click **+ Save current position** to make a preset. Right-click a preset = **Save current position again** / Delete. For Sony cameras, turn on **Presets start at 0 (Sony)**.
4. **Move to preset when put in Preview**: when you put the input in Preview, the camera pre-moves to the chosen preset. **A camera that is on air does not move.** That includes a camera on an overlay, in a layer, on ME 2 or coming in with a transition (3.0.2).

**PTZ Control window** (**⋯ Tools › PTZ** on the bottom bar)
- **1–9** select a camera, **W A S D** pan/tilt (Shift = faster), **Q / E** zoom, **Z / X** focus, **F** autofocus, **U I O · J K L · M , .** = presets 1–9, **Home**.
- **Follow Preview**: automatically selects the camera you put in Preview.
- **Speed**, **Smooth start / stop**.
- Keys work only while this window is in front, and the camera stops when you release the key or leave the window.

**Person tracking**
1. Click **Track** and click the person to follow on screen ("Tracking: click someone to follow them").
2. Choose the framing under **Shot sizes**: **Close**, **Waist**, **Full**. With **Zoom along** on, it adjusts zoom as the person gets closer or farther.
3. **Pan lock** / **Tilt lock** make it follow in one direction only (for example a presenter walking left and right across a stage).
4. Tracking stops when you press **Track** again or use the joystick, a preset or Home. If it loses the person it waits with "Person lost, waiting...".

- **Control surface look**: shows a joystick ring, zoom fader and knobs (the PTZ joystick in the modules layout looks the same).

> [!TIP]
> **Use it when — person tracking**
> You need to follow one speaker without a camera operator. Before the show, set it to **Waist** and turn on **Tilt lock** for less shake. If someone else walks into the shot during the show, turn tracking off and go back to a preset.

> [!WARNING]
> Tracking is computed on the Mac with Vision. Always test it with the real camera and lighting before the show.


## Camera Control (CCU) (3.0.0)

<img src="../../screenshots/3.0.0/04-ccu-panel-en.png" width="640" alt="Camera Control — one-camera RCP panel">

<p align="center"><img src="../../screenshots/3.0.0/d-ccu-controls-en.png" width="420" alt="CCU controls"> <img src="../../screenshots/3.0.0/d-ccu-scopes-en.png" width="420" alt="CCU scopes"></p>

The **Camera Control** window adjusts the camera's own picture (exposure and white balance) for all your cameras from one wall, like a broadcast CCU / RCP.

**How it differs from PTZ**: the **PTZ** window *moves* cameras (pan, tilt, zoom, presets, person tracking). **Camera Control** changes *how the picture looks*: iris, gain, shutter, white balance in the camera, plus **HongMix Correction** (HongMix's own color correction of that input). PTZ cameras also get a joystick, zoom and presets in the panel, so you rarely need both windows.

**Step by step**
1. Open it: **⋯ Tools › Camera Control (CCU)** on the bottom bar, or **Tools › Camera Control** in the menu bar.
2. The wall shows Camera, NDI, DeckLink and stream inputs, and inputs with PTZ, with tally borders (red on Program, green on Preview). Click a tile or press **1–9** to select a camera; its panel opens on the right (or at the bottom).
3. In the panel, pick the **Camera type** (protocol). **VISCA** cameras work now: set the camera's IP and VISCA in the input's **⚙ › PTZ** first. Other types (Blackmagic, Panasonic AW, LUMIX, Canon, Z CAM) are saved now and connect in a later version.
4. **Camera Control** tab: **Exposure** (Auto / Manual / Iris Pri. / Shutter Pri.), iris fader, gain and shutter; **White Balance** mode, **One Push** (fill the picture with white paper, then press), R / B gain. **HongMix Correction** tab: lift / gamma / gain per R G B, the same as the input's **⚙ › Colour**.
5. Keys while the window is in front: **1–9** select, **← →** previous / next, **Space** Big (selected camera only), **C** Compare (selected and previous side by side), **Esc** back to the wall. Drag a tile onto another to swap places.

**Options and defaults**
- 4 tiles by default; the tile menu picks which camera each tile shows.
- Panel on the right or at the bottom.
- The scroll wheel never changes a value (scrolling the panel must not change exposure on air).
- Hidden or minimized, the window stops its live tiles and camera polling.

**Common mistakes**
- *"No camera inputs."* Add a camera first (**Add Input › Camera**, NDI or DeckLink).
- *Values are grey / "No camera control".* The camera type is not set, or the camera is not VISCA yet. NDI-only cameras show "PTZ · NDI (no exposure / white balance control)".
- *Changes appear on air.* The panel says **ON AIR** when the selected camera is on Program: every change shows at once. Adjust on Preview when you can.
- *Sony control is missing.* Sony Alpha / Cinema Line control needs Sony's Camera Remote SDK at build time; release builds don't include it.

> [!WARNING]
> **Experimental (camera types other than VISCA, Sony control) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

## AR follow (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/ar-follow-demo.gif" width="560" alt="AR follow demo"><br><sub>Video: Artem Podrez / Pexels</sub></p>

A graphic (for example a name title) sticks above or below a person, horse or car in one camera and follows it.

**Step by step**
1. Right-click the camera's tile › **AR: follow with a graphic…**.
2. Choose the **Graphic**: an input with a transparent background (a Title works well).
3. Click a yellow box (person, horse, car), or drag a box around what to follow. **Follow the biggest** picks the biggest person.
4. Put the graphic on air with its overlay button as usual. It shows only while this camera is on Program and fades with a mix.
5. **Stop** ends the follow.

**Options and defaults**
- Tracking runs **only while the camera is on Preview or Program** (status **Waiting** otherwise: no load). On Preview it locks on before the cut, so the graphic is already in place.
- Tracking looks at a small copy of the picture (≤ 640 px); the picture on air is never changed.

**Common mistakes**
- *Graphic doesn't show.* The camera isn't on Program, or the overlay is off, or the object is lost ("Lost, looking again..."). The graphic comes back when it is found.
- *Graphic has a black box around it.* The graphic input has no transparency; use a Title or a PNG/ProRes 4444 with alpha.
- *Status stays "Waiting".* Put the camera on Preview or Program.

> [!WARNING]
> **Experimental — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**

---

[← 5. Overlays 1–8](05-overlays.md) · [Contents](README.md) · [7. Audio mixer →](07-audio-mixer.md)

## Camera color match (2.9.4)
**Tools › Camera Color Match (⌥⌘C)**: choose the **reference camera** and the **cameras to match**, pick a method (color chart, same scene or skin tones) and **Measure**. The reference is on the left; on the right, drag the line to compare the target before / after (live). In the scopes below (RGB parade, vectorscope, waveform) the target's original is grey and the match is in color. It shows ΔE average and largest, a verdict and the table of values (temp/tint, gain, gamma, lift, saturation).
**Apply** shows the change in Preview and this window first by default, then takes it on air over one second. **Original** or ⌘Z puts it back. Optionally save a .cube LUT.

**Safe matching (2.9.5).** Cameras set up once are usually close already, so color match never pushes big changes on its own. Nothing is applied automatically: **Apply** always needs a click.
- It analyses about one second (6 frames) and averages them. Clipped highlights and crushed blacks are left out of the fit.
- Limits: lift ±0.05, gamma 0.8–1.25, temperature ±40 (every method).
- **Already close — no change needed**: shown when the ΔE average before matching is under 3; Apply is not highlighted then.
- When the fit is uncertain (verdict "check the scene/chart", a value at its limit, some of the warnings below) it matches **white balance (temp/tint) and gain only, at reduced strength** and says "Scenes differ: matched white balance and gain only". Lift, gamma and saturation stay as they are. The menu beside it, **Match again with a color chart or skin tones**, switches the method. Such a result asks once more before it is applied.
- The vectorscope shows the skin-tone line in every method.

**Checks before matching (2.9.5).** It looks first, as a broadcast engineer would, and shows each finding as a warning line ("Reference:" / "Target:" says which camera).
- **Highlights are clipped (fix iris/exposure first)**: about 2 % or more of the picture is at the top. Clipped pixels are left out of the fit.
- **Blacks are crushed (fix iris/exposure first)**: the same at the bottom.
- **Large exposure gap — match iris/ND on the camera first**: the two pictures' median brightness differs by more than one stop. It matches color only and does not use gain to make up the brightness.
- **Looks like log footage — apply a conversion LUT first**: very low contrast with no blacks or whites. It does not fit.
- **Range mismatch (Legal/Full)**: one picture's blacks sit near 16 (16–235), the other's near 0 (0–255). Set the camera's or input's range first.
- **Color cast: warm (orange) / cool (blue) / green / magenta (pink)**: judged from the near-grey parts of the picture.
- **Mixed lighting**: the light on the left and right of the picture differs in color. It matches white balance and gain only.
- **Flicker (shutter / light frequency)**: brightness swings during the one-second analysis. Set the shutter to the mains frequency (50/60 Hz).
- **Framing or scene differs** (same-scene method): the two pictures show different framing or content, so a scene comparison is not reliable. It matches white balance and gain only.
- **Chart not found / too small**, **The chart is at an angle** (chart method): show the chart large and square to the camera.
- **No face found** (skin-tone method): with no face in either picture it does not fit.
The analysis runs in the background of the color match window only; with the window closed it costs the render nothing.
