# AR graphics for HongMix: plan

Background and sources: [ar-graphics.md](ar-graphics.md). Code map: see "Where it plugs in" below.

## Decisions so far (user, 13-12-2026)

- Cameras: fixed, PTZ and a camera operator who zooms. PTZ brand unknown, so no FreeD/VISCA position readback yet.
- Who the title follows: both. HongMix suggests (person / horse / car), the operator confirms or picks with a click.
- Occlusion (people in front of a virtual board): later, not in the first version.
- One general feature ("AR"), not a horse-sport module: same tools for korfball, football, cars, presentations.

## Phases

| # | What | Works with | Main risk |
|---|------|-----------|-----------|
| 1 | **Following title**: a title (overlay) sits above or below a tracked object and moves with it; In/Out like any overlay | every camera, no calibration | tracker loses a rider behind a jump; lag on fast cars |
| 2 | **Corner-pin board**: any input (scoreboard title, sponsor image/video, List for rotation) warped onto 4 points in the picture | fixed camera | none to speak of |
| 3 | **Board stays put while the camera moves**: image-based camera tracking (Vision homographic registration against keyframes) moves the 4 points | camera operator, PTZ | drift on long shots, plain grass/sand with little texture, zoom far in |
| 4 | **Occlusion**: key on the field colour × the person mask HongMix already makes | 2 + 3 | sand-coloured horses, sun/shade |
| 5 | **PTZ readback** (FreeD over UDP, or VISCA position inquiry) + zoom curve per camera model, for a rock-steady board | FreeD/VISCA PTZ | per-camera delay and calibration |
| 6 | **Data**: GPS / scoring data into the title fields (Data Sources already does the binding) | 1 | data source specific |

Phase 1 and 2 are independent and small; 3 builds on 2.

## Phase 1: following title

Operator flow (matches the user's own concept, "HongMix_Tracking_en_AR.pdf"):
1. Right-click a camera tile › **Follow with a title…**, or Overlay settings › **AR: follow an object** (per overlay channel). Choose the camera, the title, anchor (above / below / left / right), gap, optional **leader line** to the object, optional "scale with object".
2. On that camera (Preview, MultiView cell or input monitor) HongMix shows boxes around people, horses and cars it finds. Click one (or drag a box around anything) = follow it.
3. Overlay In/Out as always (button, shortcut, Companion, API). The title only shows while its camera is on Program; it fades out when the object is lost and back in when it is found again.

Engine:
- `ARTracker` per tracked camera, like `PTZTracker`: newest frame at ~960×540, own queue, never blocks the render thread.
  - Follow: `VNTrackObjectRequest` seeded with the clicked box, every frame it gets (target 25 Hz).
  - Suggest / re-find: `VNDetectHumanRectanglesRequest` (people) and `VNGenerateForegroundInstanceMaskRequest` (any subject: horse, car), a few times a second. Apple has no horse or car detector; a box detector (YOLOX / RT-DETR, Apache-2.0, never Ultralytics/AGPL) is a later option.
- `ARTrack.swift` (pure, tested): box smoothing (One Euro), prediction to the frame being rendered (the box is ~100 ms old), anchor above/below with gap, kept inside the picture, lost after N ms → fade, re-acquire when a suggestion overlaps the last known box.
- Render: `overlayLayer()` already runs per frame; the AR overlay gets a pan offset from the predicted anchor (`panX = (cx-0.5)*2`, `panY = -(cy-0.5)*2`). In/out effects, Stream Deck and API stay as they are.
- Several at once: one overlay channel per followed object (two riders = two channels, each its own title).
- API: `ARFollow Input=cam Value=x,y,w,h` (normalised), `ARFollowAuto`, `ARStop`, overlay channel via `Value2`/settings; XML `<hmAR>` with state for Companion.

## Phase 2: corner-pin board

- Layers get optional 4 corners. `composeFragment` maps pixels back through an inverse 3×3 homography instead of the cos/sin rotation (rotation becomes the special case), viewport = the quad's bounding box. Small change in `Mixer.metal` / `MetalMixer.swift`.
- `Homography.swift` (pure, tested): 4 points → H (and its inverse), checks for crossed/degenerate quads.
- UI: in the position editor, drag the 4 corners over the camera picture. API `SetLayerCorners Input, Value=layer,x1,y1,…,x4,y4`.

## Why Apple Vision, not OpenCV

The concept PDF suggests OpenCV (optical flow, ORB/AKAZE, homography). Apple Vision covers the same steps on this Mac (object tracking, homographic image registration, person and subject masks) with no new dependency and on the Neural Engine/GPU. OpenCV stays the fallback if Vision's registration proves too weak in phase 3; its licence (Apache-2.0) would allow it.

## Where it plugs in (code)

- Program mix: `Shaders/Mixer.metal` `mixKernel` (13 slots), overlays only zoom/pan; layers: `composeFragment` + `ComposeParams` (`MetalMixer.swift`).
- Per-frame overlay position: `SwitcherEngine.overlayLayer()`; layers: `composeLayers`.
- Existing Vision: `PTZTracker.swift` (body pose + translational registration, 10 Hz), `BackgroundRemoval.swift` (person segmentation).
- Titles: `TitleInput` renders on CPU into a 1920×1080 buffer; scoreboard = title template + Data Sources.

## Tests (seams)

1. `tests/artrack`: smoothing, prediction, anchor/clamp, lost/re-acquire — fed with box sequences, no Vision.
2. `tests/homography`: known quads → known H; inverse; degenerate quads refused.
3. Vision and rendering checked live (recorded clips of a rider and a car, played as an input).

## Needs real-world footage

Eventing round on grass (camera operator zooming), sports hall, a car pass. Used for: tracker hold, lag, drift of phase 3.
