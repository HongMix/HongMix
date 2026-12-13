# CCU — camera control window (design)

A camera control unit in HongMix: see every controllable camera at once, pick one, shade it (iris, gain,
shutter, white balance, black, paint) and move it (PTZ), without leaving the switcher. Research on protocols
and operator conventions: [ccu-camera-control.md](ccu-camera-control.md).

## Who and what

The CCU operator ("shader") matches the cameras to each other and keeps exposure right while the director
cuts. They look at pictures, not at numbers; numbers confirm. They work one camera at a time, switch cameras
dozens of times a minute, and must never surprise the programme.

## Layout (window "CCU", default 1400 × 860, min 1100 × 700)

```
┌ CCU ───────────────────────────────────────────── [Lock all] [⋯ cameras / scenes] ┐
│ ┌ CAM 1 ●REC ─┐ ┌ CAM 2 ──────┐ ┌ CAM 3 ──────┐ │ CAM 2 · FX3 · Sony        PREVIEW │
│ │  picture    │ │  picture    │ │  picture    │ │ ───────────────────────────────── │
│ │             │ │             │ │             │ │  IRIS / M.BLACK pad    GAIN  SHUT │
│ │f2.8 ISO800  │ │f4 0dB 1/50  │ │f5.6 ...     │ │  ┌───────────┐         [▲]   [▲]  │
│ │1/50 5600K ND│ │5600K +2  ND2│ │             │ │  │     ●     │  f4.0   0dB  1/50 │
│ └─────────────┘ └─────────────┘ └─────────────┘ │  └───────────┘  BLK+3  [▼]   [▼]  │
│ ┌ CAM 4 ──────┐ ┌ CAM 5 ──────┐ ┌ CAM 6 ──────┐ │  WB  [AWB] [3200][5600] 5600K ±t  │
│ │             │ │             │ │             │ │  ND  [clear][1/4][1/16][1/64]     │
│ └─────────────┘ └─────────────┘ └─────────────┘ │  PAINT  white R G B · black R G B │
│                                                 │  DETAIL · FOCUS (AF/MF) · ZOOM    │
│                                                 │  PTZ pad · presets 1–8            │
│                                                 │  [REC] [CALL] [Iris lock] [Lock]  │
└─────────────────────────────────────────────────┴───────────────────────────────────┘
```

- **Left: camera wall.** A grid of the inputs that have camera control (2 × 2 up to 4 × 4, chosen by count,
  like MultiView). Each tile is the live picture (the input's preview frame, as in the main window tiles).
- **Right: control panel** (fixed 420 pt) for the *selected* camera. One camera at a time, like an RCP.
- Narrow window: the wall becomes one row of small tiles above the panel.

### A tile

- Border = tally: red when on Program, green on Preview, otherwise none. Selected camera: a thick white
  inner frame (selection never looks like tally).
- Top-left: big camera number + name. Top-right: ● REC (red) when recording; link state dot only when
  something is wrong (grey "not connected", orange "no answer").
- Bottom strip (monospaced, 11 pt, on 60 % black): `f2.8  ISO 800  1/50  5600K +2  ND 1/4  AF`.
  Values the camera can't report are left out, never shown as 0. A value someone else just changed
  (the camera body, another controller) flashes for 1 s.
- Optional per tile (settings): waveform-lite (a luma bar) and zebra marks are **not** in step 1.

### The panel

Order = how often a shader touches it (top = most):

1. **Header**: `CAM 2 · FX3 · Sony`, the protocol, and the tally colour as a full-width bar with
   ON AIR / PREVIEW text. On air, adjustments still work (that is the job) but the bar stays red.
2. **Iris / master black pad**: a square pad. Drag up/down = iris (fine: ⌥), left/right = master black.
   Big f-number (or iris %) and black value next to it. Scroll wheel on the pad = iris. Double-click =
   auto iris toggle, if the camera has it.
3. **Gain / ISO** and **shutter**: steppers with the camera's own list (ISO 100…, dB, 1/50…, angle).
4. **White balance**: AWB (one push), presets 3200 / 4300 / 5600, a K stepper and tint.
5. **ND**: the camera's own steps as segments.
6. **Paint** (folded by default): white R/G/B and black R/G/B, ±; "reset paint".
7. **Detail**, **focus** (AF/MF, push-auto, focus ring), **zoom** — what the camera offers.
8. **PTZ** (only for PTZ cameras): the existing PTZ pad + presets, the same component as the PTZ panel.
9. **Footer**: REC (with confirm when it would stop), CALL (flashes the camera's tally, if it has one),
   **Iris lock** (pad does nothing to iris), **Lock** (whole panel read-only).

A control the camera doesn't have is hidden, not greyed, inside a section; a section with nothing left is
hidden. The panel never shows a control that does nothing.

## Interaction

- **Select a camera**: click a tile, number keys 1–9, ←/→ for the next/previous. "Follow Preview"
  (toggle in the header, off by default): the panel jumps to whatever is on Preview — the camera the
  director cuts to next is the one to check.
- **Steps, not jumps**: every control sends steps; the camera's reply is the truth. The panel shows the
  value the camera reports, not the value we asked for. No reply in 1 s: the value turns orange.
- **Two operators**: a change made elsewhere (camera body, Companion, another HongMix) shows up within a
  second (polling or the camera's push channel).
- **Undo for the last change**: ⌘Z puts the previous value back (one level, per camera).
- **Scenes** (later): save all values of a camera as a scene file, recall on one or all cameras.
- **Keyboard**: 1–9 select, ↑/↓ iris, ⇧↑/↓ master black, G/g gain, S/s shutter, W one-push AWB, L lock.
  Ignored while typing in a field.
- **API / Companion**: `CCUSelect`, `CCUIris`, `CCUGain`, `CCUShutter`, `CCUWhiteBalance`, `CCUND`,
  `CCUBlack`, `CCUAutoWB`, `CCURecord` (Input = camera input, Value = step or absolute), and the values
  in the XML so Companion buttons can show f-stop / ISO.

## Safety

- Nothing changes a camera unless the operator touched that control (no "apply all" by accident;
  scene recall asks first when the camera is on air).
- **Lock on air** (setting, off by default): the panel of the on-air camera is read-only.
- REC stop and scene recall on an on-air camera ask for confirmation.
- A camera that drops off the network keeps its tile with "not connected"; nothing else changes.

## Architecture

- `CameraControl.swift` (pure, tested): the parameter model (`CameraParam` with its value list, step,
  range, what's supported), value formatting (f-stop, ISO, 1/x, K), step logic, and the protocol encoders
  that are pure byte/JSON builders (VISCA CCU commands, Blackmagic camera control messages, Panasonic AW
  query strings).
- `CameraControlBackend` protocol: `connect`, `set(param, value)`, `step(param, ±n)`, `values` publisher.
  Back ends:
  1. **VISCA** — extend the existing PTZ VISCA client with exposure / WB / black / detail commands and
     inquiries (Sony, Panasonic, BirdDog, PTZOptics …). No new hardware for PTZ users.
  2. **Panasonic AW HTTP** — public command spec; push of changes.
  3. **Blackmagic REST** (+ websocket notifications) — public PDF; Pocket / URSA / PYXIS / Studio.
  4. **Blackmagic Bluetooth** — same message encoder.
  5. **Z CAM HTTP**.
  6. **Sony Camera Remote SDK** — needs the owner's decision (private build step; the SDK may not go
     in the public repo).
  7. **Canon** — developer programme; later, if at all.
- Per input: `cameraControl: CameraControlConfig?` (protocol, address, credentials in the keychain).
  The existing PTZ config stays; a PTZ camera with VISCA gets CCU controls without extra setup.
- Window `CCUWindow` (id "ccu"), toolbar button, Window menu, saved layout in the project.

## Build order

1. Model + VISCA CCU + the window (wall, panel, select, tally, info strip) — usable with PTZ cameras today.
2. Blackmagic REST (+ Bluetooth), Panasonic AW.
3. Z CAM, scenes, keyboard/API/Companion.
4. Sony SDK (after the owner's licence decision and with a camera to test).

## Open questions for the owner

- Which cameras are used in practice (brand/model)? That decides the order of step 2.
- Sony: apply for the Camera Remote SDK and keep it in a private build step?
- Test cameras: which can be on the network for testing?
