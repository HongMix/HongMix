# AR graphics for HongMix (virtual boards + object-following titles): research notes

Researched 2026-12-13. Every claim cites a primary source (vendor docs/manuals/datasheets, Apple docs, papers, license files). Vendor marketing pages are primary for "what the vendor says it does", not for independent performance. Anything not confirmed in a primary source is marked **UNVERIFIED**. "Measured" means I ran it on this Mac (M4 Pro, macOS 26.5) with a throwaway script.

Two features in scope:

1. **World-locked boards**: a virtual scoreboard or ad board drawn in perspective on or along a field/arena. It stays fixed in the world while the camera pans, tilts and zooms, and riders/players pass in front of it.
2. **Object-following title**: a floating lower third that follows a tracked rider, car or person, placed above or below it, toggled in/out by the operator.

---

## Summary

- **Broadcast AR uses two tracking families.**
  - *Image-based ("keyless", through-the-lens)*: Viz Arena, Chyron Virtual Placement, Pixotope Fly. Field graphics are locked from the video alone.
  - *Sensor/encoder-based*: Mo-Sys StarTracker, stYpe RedSpy, Zero Density Traxis, and PTZ heads emitting **FreeD**. These feed studio engines.

  For field graphics, players pass in front of the ad because a **keyer works against the field color** (Viz Arena 6 uses a per-sport "AI keyer").
- **FreeD D1** is a 29-byte packet: pan/tilt/roll in 1/32768°, X/Y/Z in 1/64 mm, and zoom/focus as raw 24-bit encoder counts that you must calibrate to field of view yourself. Cameras send it over UDP; Unreal's default port is 40000. These PTZ cameras output it: Panasonic AW-UE160/150/100/80, Sony BRC-AM7 and FR7, BirdDog P110/P120/P240/XL Ultra, Canon CR-N500/N300 (fw 1.2.0), and PTZOptics (newer firmware).
- **No hardware is needed for a pan/tilt/zoom-only camera.** A camera rotating about its optical center maps every frame to a reference frame by a homography **H = K R K⁻¹**. You can get H in two ways:
  - **(a)** from PTZ readback (VISCA inquiry / FreeD) plus a zoom→focal-length table;
  - **(b)** optically, from Apple Vision `VNHomographicImageRegistrationRequest` / `VNTrackHomographicImageRegistrationRequest`. Measured: 4.8 ms at 480×270 and 14 ms at 1080p.

  Optical frame-to-frame chaining drifts, so it needs re-anchoring to a keyframe.
- **NDI cannot read back PTZ position.** NDI PTZ is command-only; there is no position report.
- **Object following on Apple:**
  - People are well covered: human rectangles, body pose, person segmentation.
  - Horses and cars have **no Apple bounding-box detector**. `VNRecognizeAnimalsRequest` covers only Cat and Dog (measured). `VNClassifyImageRequest` knows "horse", "car" and "equestrian" but gives no boxes.
  - The practical path: an operator click seeds `VNTrackObjectRequest` (up to 32 trackers, measured), plus a class-agnostic subject mask (`VNGenerateForegroundInstanceMaskRequest`, macOS 14+) and/or a permissively licensed COCO detector.
  - **Do not use Ultralytics YOLO.** It is AGPL-3.0 and HongMix is MIT.
- **Smoothing**: the One Euro filter (Casiez et al., CHI 2012) is the standard for jitter-free UI following.

---

## A. How broadcast products do it

| Product | Tracking method | Occlusion / keying | Source |
| --- | --- | --- | --- |
| **Vizrt Viz Arena** | "an image-based solution. It does not require specialized mechanical tracking hardware". Viz Arena 6 adds AI auto-calibration that "work[s] on any center of action, from soccer fields with grids/lines to non-grid events like motosports, golf and aerial races" | "Sports Intelligent AI Keyer … trained on each of these sports", which handles sun/shadow color conflicts. Result: "tied-to-field virtual ads, logos and cam carpets" | [Viz Arena Solution Brief, Sep 2025 (PDF)](https://www.vizrt.com/wp-content/uploads/2025/09/Viz-Arena-Solution-Brief-Sep-2025.pdf) |
| **Chyron (ex-ChyronHego) Virtual Placement** | Optical/image-based scene tracking, sold as needing no camera sensors. v8.1 notes cover chroma keying, camera calibration and line-tracking stabilization | Chroma keying (on the field) | [Virtual Placement product page](https://chyron.com/products/virtual-augmented-reality/375/); [Scene Tracking & Virtual Placement white paper (SVG)](https://www.sportsvideo.org/2017/06/23/chyronhego-white-paper-scene-tracking-and-virtual-placement-increasing-viewer-engagement-and-revenue-streams/). Help-center camera article returned 403 to me |
| **Pixotope Fly / Pixotope Tracking** | Markerless through-the-lens CV tracking. Finds natural anchor points (rocks, trees, buildings) in the onboard camera video; zoom support added Dec 2023 | n/a (AR on top) | [Pixotope launch note](https://www.pixotope.com/news/-pixotope-launches-drone-camera-tracking-system); [zoom update (SVG)](https://www.sportsvideo.org/2023/12/14/pixotope-fly-unlocks-industry-first-zoom-capabilities-for-tracking-augmented-reality-extended-reality-and-virtual-studio-workflows-2/) |
| **Mo-Sys StarTracker** | Optical *hardware*: a sensor looks at retro-reflective "stars" on the ceiling, walls or floor and computes 6-axis pose plus zoom/focus. **StarTracker PTZ** takes "FreeD over IP from the PTZ head", fuses it with its own X/Y/Z/roll, and outputs "Mo-Sys F4 / FreeD / OpenTrackIO" | n/a (studio) | [StarTracker Max](https://mo-sys.com/products/startracker-max/); [StarTracker PTZ](https://mo-sys.com/products/startracker-ptz-generic/) |
| **stYpe** | RedSpy / Follower: optical trackers using retro-reflective markers. Also mechanical (StypeKit, PTZ FluidHead). Data over the stYpe HF protocol | n/a | [smode partner page](https://www.smode.io/en/tech-partners/stype-redspy-and-follower); [TouchDesigner Stype CHOP](https://docs.derivative.ca/Stype) |
| **Zero Density (Traxis)** | Traxis camera tracker (vendor: 0.2 mm, ~6 ms) and markerless stereo *talent* tracking. Integrates with "any FreeD compatible platform" | Talent position for shadows/reflections | Trade press quoting the vendor: [SVG IBC 2023](https://www.sportsvideo.org/2023/08/31/ibc-2023-zero-density-releases-tracking-platform-for-virtual-production/), [Traxis talentS](https://www.svgeurope.org/blog/news-roundup/zero-density-releases-traxis-talents-ai-powered-talent-tracking-system/) (**vendor docs not checked**) |
| **Brainstorm InfinitySet** | Supports tracked, trackless or mixed cameras. "TrackFree" is its patented tracking-independent mode. Direct Sony BRC integration (2021) | Chroma (virtual studio) | [InfinitySet brochure 2019 (PDF)](https://www.brainstorm3d.com/wp-content/uploads/2020/08/infinityset_brochure_2019.pdf); [SVG on Sony BRC integration](https://www.sportsvideo.org/2021/02/22/sony-integrates-brainstorms-infinityset-within-brc-cameras/). Specific protocol list **UNVERIFIED** |
| **vMix** | **No camera tracking.** A Virtual Set is "a chroma keyed live camera … into a real-time 3D rendered virtual set" that "can then be smoothly zoomed and panned" with *virtual* camera moves. PTZ "Virtual Inputs" only recall stored positions. FreeD input is a user feature request on the forum, with no sign it shipped | Chroma key | [vMix Help: Virtual Set](http://www.vmix.com/help29/VirtualSet.html); [PTZ control using Virtual Inputs](http://www.vmix.com/help29/PTZControlVirtualInputs.html); [forum request](https://forums.vmix.com/posts/t24367-Virtual-Studio-Tracking) |

**Takeaway.** Field/arena ad insertion (our feature 1) uses **image-based tracking plus a keyer on the field color**. Studio AR uses hardware trackers or PTZ FreeD. For HongMix, the PTZ-FreeD/VISCA route and the image-based route are both feasible; marker or star hardware is not relevant.

### FreeD: who outputs it

| Camera | FreeD | Source |
| --- | --- | --- |
| Panasonic AW-UE160 / UE150 / UE100 / UE80 | "output Pan / Tilt / Zoom / Iris information via Serial (RS 422) and IP (UDP)". Tracking data "in-sync with genlock input" | [Panasonic AR/VR PTZ page](https://connect.na.panasonic.com/av/video/software/ar-vr-xr-ptz-video-production) |
| Sony BRC-AM7 (also ILME-FR7 and the ILC-2240 help guide) | "outputs the industry-standard free-d protocol … Type D1". IPv4, up to 4 destinations, configurable port, camera ID. Output is "synchronized to a sync signal" with a constant delay relative to genlock | [BRC-AM7 Help Guide: Outputting Tracking Data](https://helpguide.sony.net/rc/brc-am7/v1/en/contents/outputting_tracking_data_free-d.html) |
| BirdDog P110 / P120 / P240 / XL Ultra | "FreeD output for AR/VR workflows". XL Ultra: "FreeD Protocol Supported - UDP / NDI Embedded" | [P110/P120 overview](https://birddog.tv/p110p120-overview/); [XL Ultra User Guide (PDF)](https://birddog.tv/wp-content/uploads/2026/02/BirdDog_XL-Ultra_User-Guide_12FEB2026.pdf) |
| Canon CR-N500 / CR-N300 | Firmware 1.2.0 "Adds support for free-d protocol" | [Canon firmware notice CR-N500 1.2.0](https://www.usa.canon.com/support/canon-product-advisories/Firmware-Notice-CR-N500-Firmware-Version-1-2-0); [Canon newsroom 2022](https://www.usa.canon.com/newsroom/2022/20220412-solution) |
| PTZOptics Link 4K / Move 4K | Link 4K changelog: FreeD output "verified with Unreal Engine's LiveLink plugin", but the stream must be started manually with hex `D0 01 01 D2` | [Link 4K 20X changelog](https://firmware.ptzoptics.com/changelog/link-4k-20x) |

### FreeD D1 packet

Layout, from the Vinten Radamec free-d manual, [p.30](https://www.manualsdir.com/manuals/641433/vinten-radamec-free-d.html?page=30):

| Byte | Field | Encoding (Appendix B) |
| --- | --- | --- |
| 0 | `0xD1` message type | |
| 1 | camera ID | |
| 2–4 | pan | 24-bit two's complement, **1/32768°**, ±180° ([p.40](https://www.manualsdir.com/manuals/641433/vinten-radamec-free-d.html?page=40)) |
| 5–7 | tilt | same, ±90° (p.40) |
| 8–10 | roll | same format (p.40) |
| 11–13, 14–16, 17–19 | X, Y, Z (height) | 24-bit two's complement, **1/64 mm**, ±131 m ([p.41](https://www.manualsdir.com/manuals/641433/vinten-radamec-free-d.html?page=41)) |
| 20–22 | zoom | 24-bit unsigned, "arbitrary units" of lens ring rotation; the host must convert ([p.42](https://www.manualsdir.com/manuals/641433/vinten-radamec-free-d.html?page=42)) |
| 23–25 | focus | same (p.42) |
| 26–27 | spare / user (often iris) | |
| 28 | checksum | Covers the first 28 bytes (per open implementations, e.g. [FreeDPacket.cs](https://gitea.dsv.su.se/luva3178/se.su.dsv.mediastudio.livelinkunity/src/branch/main/Runtime/Unity.FreeD/FreeDPacket.cs)). Exact formula not seen in the manual pages I read: **UNVERIFIED**. The common implementation is `0x40 − sum(bytes) mod 256` |

- **Transport.** Cameras send it over UDP (Panasonic above). Unreal Live Link FreeD defaults to **port 40000** and auto-ranges zoom/focus encoders. You "must calibrate the encoder by forcing the camera to reach its min and max values" ([Unreal: Live Link FreeD](https://dev.epicgames.com/documentation/unreal-engine/live-link-freed--in-unreal-engine)).
- **Rate.** Not fixed by the pages I read. Sony and Panasonic tie it to genlock, i.e. once per video field/frame.
- **Tilt range.** Panasonic notes that free-d limits tilt to ±90° even though its head goes further ([AW-UE100 manual excerpt via search](https://manualshive.com/ru/manual/panasonic/aw-ue100/277296?page=64); the page blocked my fetch, **UNVERIFIED**).

---

## B. Camera tracking without hardware trackers

### B.0 The geometry

A camera that only pans, tilts and zooms (rotation about its optical center) maps image points between any two frames by a homography:

`H_ij = K_i R_i R_jᵀ K_j⁻¹`, with `K = diag(f, f, 1)`

This is eq. (1)–(2) in [Brown & Lowe, "Automatic Panoramic Image Stitching using Invariant Features", IJCV 74(1), 2007](https://doi.org/10.1007/s11263-006-0002-3). The same result is in Hartley & Zisserman, *Multiple View Geometry* 2nd ed. ([book page](https://www.robots.ox.ac.uk/~vgg/hzbook/)), and in the rotational-panorama section of Szeliski, *Computer Vision: Algorithms and Applications* 2nd ed., 2022 ([free PDF](https://szeliski.org/Book/)). Exact section numbers in those two books are not re-verified here.

Consequences for HongMix:

- A board defined once, as 4 corners in a **reference frame** (the operator places it at a known pan/tilt/zoom), can be drawn in any later frame by `H_now←ref`. No 3D model or field survey is needed.
- PTZ heads are close to, but not exactly, rotation about the optical center. Parallax from the nodal offset grows for objects near the camera. For a board on the far side of an arena this is small (**needs real-world testing**).
- Lens distortion breaks the pure homography at wide zoom. Budget for a radial-distortion term, or accept small edge error.

### B.1 Optical (image-based) registration on Apple

| API | Returns | Availability | Source |
| --- | --- | --- | --- |
| `VNHomographicImageRegistrationRequest(targetedCGImage:)` | `VNImageHomographicAlignmentObservation.warpTransform` (`matrix_float3x3`), the "perspective warp matrix necessary to align the content of two images" | macOS 10.13+ | [Apple docs](https://developer.apple.com/documentation/vision/vnhomographicimageregistrationrequest) |
| `VNTrackHomographicImageRegistrationRequest` | Same observation. A `VNStatefulRequest` that "automatically computes the registration against the previous frame" | **macOS 14+** | [Apple docs](https://developer.apple.com/documentation/vision/vntrackhomographicimageregistrationrequest) |
| `VNTranslationalImageRegistrationRequest` / `VNTrackTranslationalImageRegistrationRequest` | `alignmentTransform` (CGAffineTransform, translation only) | 10.13+ / 14+ | [Apple docs](https://developer.apple.com/documentation/vision/vntranslationalimageregistrationrequest) |

HongMix already uses `VNTranslationalImageRegistrationRequest` in `Sources/App/Engine/PTZTracker.swift:70` (camera-motion compensation for PTZ tracking).

**Measured** on M4 Pro, synthetic noise texture, average of 5 runs after warm-up:

| Resolution | Homographic | Translational |
| --- | --- | --- |
| 480×270 | 4.8 ms | 1.1 ms |
| 960×540 | 8.6 ms | 1.9 ms |
| 1920×1080 | 14.3 ms | 5.0 ms |

Translational results came back in whole pixels. Treat these numbers as indicative only. Real grass or sand texture, motion blur and moving riders will behave differently (**needs real-world testing**). Apple documents no robustness, outlier handling or accuracy figures for these requests.

**Drift and re-anchoring.** Chaining frame-to-frame homographies (`H_0←n = H_0←1 · … · H_n-1←n`) accumulates error without bound. This is the standard motivation for global alignment / bundle adjustment in stitching ([Brown & Lowe 2007](https://doi.org/10.1007/s11263-006-0002-3)). The practical pattern:

- Keep one or a few **keyframes** with known `H_key←ref`.
- Register the current frame against the nearest keyframe, not just the previous frame (Vision's non-stateful request takes any target image).
- Use frame-to-frame registration only to predict between keyframe registrations.
- Mask out moving foreground (riders, players) before registration, so their motion does not drag the board.

**Alternative: OpenCV.** ORB features ([Rublee et al., ICCV 2011](https://doi.org/10.1109/ICCV.2011.6126544)) plus `findHomography` with RANSAC ([OpenCV calib3d docs](https://docs.opencv.org/4.x/d9/d0c/group__calib3d.html)). OpenCV 4.5+ is **Apache-2.0** ([LICENSE](https://github.com/opencv/opencv/blob/4.x/LICENSE)), which is MIT-compatible. It gives explicit control of inliers and the RANSAC threshold, but adds a large C++ dependency. Try Vision first.

**Constrained model.** With PTZ, H has only ~3–4 degrees of freedom (pan, tilt, roll≈0, f), not 8. Fitting `R` and `f` to the Vision H (or to feature matches) rejects implausible warps and limits drift. This is an engineering inference from Brown & Lowe's 4-parameter camera model.

### B.2 PTZ position feedback

**VISCA inquiry.** Sony ILME-FR7 VISCA command list ([PDF](https://www.sony.jp/ls-camera/download/pdf/FR7/ILME-FR7_VISCA_command_list.pdf)):

| Inquiry | Send | Reply |
| --- | --- | --- |
| Pan-tilt position | `8x 09 06 12 FF` | `y0 50 0p 0p 0p 0p 0p 0t 0t 0t 0t 0t FF` (5 nibbles pan, 5 nibbles tilt) |
| Zoom position | `8x 09 04 47 FF` | `y0 50 0z 0z 0z 0z FF` (FR7: 0000–6000) |
| Focus position | `8x 09 04 48 FF` | `y0 50 0p 0p 0p 0p FF` |

- **VISCA over IP** uses **UDP port 52381**. Delivery is not guaranteed, so "acknowledgement and retransmission must be done by the application" (same PDF, transport section).
- Nibble widths and scales are model-specific. For example, the SRG-A12 uses the same `8x 09 06 12 FF` ([SRG-A12 technical manual](https://www.manualowl.com/m/Sony/SRG-A12/Manual/703535)). Calibrate per model.
- HongMix already speaks VISCA-over-IP (`Sources/App/Engine/PTZ.swift`: inquiry framing at L318/L642; only a power inquiry exists today).
- Polling is request/response. Each reply's age is unknown (camera processing plus network), so readback lags the video by an unknown, variable amount. Polling at the frame rate costs one UDP round-trip per frame per camera (**needs testing for jitter**).

**NDI.** The PTZ elements are `ntk_ptz_zoom`, `_zoom_speed`, `_pan_tilt`, `_pan_tilt_speed`, `_focus`, `_recall_preset`, `_store_preset`, `_white_balance` and `_exposure`. All are "sent via SDK API calls, received as metadata frames". **There is no position-report message** ([NDI docs: PTZ and control messages](https://docs.ndi.video/all/developing-with-ndi/ndi-metadata/ptz-and-control-messages)). BirdDog XL Ultra can embed FreeD in NDI (table above), but that is vendor-specific.

**FreeD** (section A) is the best readback: it is pushed, genlock-synchronized, and has a constant delay (Sony, Panasonic). You set one delay offset to line it up with the video.

**Lens calibration (zoom encoder → focal length).**

- FreeD zoom is "arbitrary units" (Vinten p.42), and VISCA zoom is a model-specific 0–N range. Neither is linear in field of view.
- Calibrate once per camera model: at ~8–12 zoom steps, measure f (pixels). One way is to pan by a known Δ angle and measure image shift, since shift ≈ f·tan Δ. Another is to fit f from a Vision homography between two pan positions using `H = K R K⁻¹`.
- Interpolate with a monotone spline. Unreal's FreeD plugin only maps encoder min/max to focal-length min/max ([Unreal docs](https://dev.epicgames.com/documentation/unreal-engine/live-link-freed--in-unreal-engine)), which is too crude for locked graphics.

**Sync.** PTZ data and video arrive by different paths: UDP data versus NDI/SDI/SRT video with encode and decode delay. Sony states its FreeD output has a constant delay relative to genlock ([BRC-AM7 guide](https://helpguide.sony.net/rc/brc-am7/v1/en/contents/outputting_tracking_data_free-d.html)). For IP/NDI video without genlock, plan a per-camera **data delay** in frames, set by eye during a pan (board must not "swim"). Better still, refine each frame's PTZ-predicted H with a short optical registration. That hybrid is what makes it robust.

---

## C. Object tracking on Apple

| API | What it gives | Notes | Source |
| --- | --- | --- | --- |
| `VNTrackObjectRequest(detectedObjectObservation:)` | Box per frame, seeded by a `VNDetectedObjectObservation` (any box, e.g. an operator click) | `trackingLevel` `.fast` / `.accurate`. `supportedNumber(ofTrackers…)` returned **32** here (measured). Apple documents no drift or occlusion behavior: re-seed from a detector periodically | [VNTrackObjectRequest](https://developer.apple.com/documentation/vision/vntrackobjectrequest), [VNTrackingRequest](https://developer.apple.com/documentation/vision/vntrackingrequest) |
| `VNDetectHumanRectanglesRequest` | Person boxes. `upperBodyOnly` = "requires detecting a full body or upper body only" | macOS 10.15+. 2 revisions on this Mac | [docs](https://developer.apple.com/documentation/vision/vndetecthumanrectanglesrequest) |
| `VNDetectHumanBodyPoseRequest` | 2D joints | Already used by HongMix PTZ tracking (`PTZTracker.swift:32`). Gives the head position, useful for "label above head". Riders on horses are a partly occluded pose (**test**) | [docs](https://developer.apple.com/documentation/vision/vndetecthumanbodyposerequest) |
| `VNRecognizeAnimalsRequest` | Animal boxes | **Only `Cat` and `Dog`** (measured via `supportedIdentifiers()`). No horses | [docs](https://developer.apple.com/documentation/vision/vnrecognizeanimalsrequest) |
| `VNClassifyImageRequest` | Whole-image labels | Includes `horse`, `jockey_horse`, `equestrian`, `car`, `automobile` (measured). No boxes; usable as a sanity check only | [docs](https://developer.apple.com/documentation/vision/vnclassifyimagerequest) |
| `VNGenerateForegroundInstanceMaskRequest` | Class-agnostic instance masks of salient subjects | macOS 14+. WWDC23: "Any foreground object, regardless of its semantic class … picks up the car in addition to the people". Mask is at input resolution. "Resource intensive … best deferred to a background thread", so not marketed as real-time | [docs](https://developer.apple.com/documentation/vision/vngenerateforegroundinstancemaskrequest); [WWDC23 10176](https://developer.apple.com/videos/play/wwdc2023/10176/) |
| `VNGeneratePersonSegmentationRequest` | Person matte (`qualityLevel` fast / balanced / accurate) | macOS 12+. Already used for HongMix background removal (`BackgroundRemoval.swift:53`) | [docs](https://developer.apple.com/documentation/vision/vngeneratepersonsegmentationrequest) |

**Horse and car boxes need a Core ML detector.** COCO's 80 classes include person, horse and car. License check:

| Model | License | OK for MIT HongMix? | Source |
| --- | --- | --- | --- |
| Ultralytics YOLOv8/YOLO11 | **AGPL-3.0**. "All Ultralytics YOLO trained models fall under the AGPL-3.0 License by default". Using them means open-sourcing the "entire project" under AGPL or buying an Enterprise License | **No.** Shipping it would force the distributed app under AGPL | [LICENSE](https://github.com/ultralytics/ultralytics/blob/main/LICENSE), [ultralytics.com/license](https://www.ultralytics.com/license) |
| YOLOX (Megvii) | Apache-2.0 | Yes | [repo](https://github.com/Megvii-BaseDetection/YOLOX) |
| RT-DETR (lyuwenyu) | Apache-2.0 | Yes (transformer; heavier) | [repo](https://github.com/lyuwenyu/RT-DETR) |
| YOLOv3 / YOLOv3-Tiny (Apple Core ML gallery) | Darknet: "Darknet is public domain" | Yes; ready-made `.mlmodel`, older/less accurate | [Apple models](https://developer.apple.com/machine-learning/models/), [darknet LICENSE](https://github.com/pjreddie/darknet/blob/master/LICENSE) |
| Create ML object detector | Your own training data, your model | Yes; needs labeled horse/rider/car images | [Create ML](https://developer.apple.com/machine-learning/create-ml/) |

Dataset licenses (e.g. COCO images) are a separate question from code/weight licenses. **UNVERIFIED** here: check before redistributing fine-tuned weights.

---

## D. Occlusion for virtual boards

- **Keying against the playing surface** is the broadcast norm: Viz Arena's AI keyer is trained per sport, and Chyron v8.1 lists chroma-keying work ([Viz brief](https://www.vizrt.com/wp-content/uploads/2025/09/Viz-Arena-Solution-Brief-Sep-2025.pdf); [Chyron](https://chyron.com/products/virtual-augmented-reality/375/)). The rule: draw the board only where the pixel *looks like the surface* (grass/sand/hall floor). Anything else (rider, horse, ball, car) shows through. HongMix already has a chroma keyer (`Sources/App/Engine/ChromaKey.swift`). A "surface key" is the same idea, limited to the board's quad and sampled from the surface color under the board.
- **Weakness**: sun/shade changes, dirt and wet sand, horses close in color to sand (bays and chestnuts on arena sand). Viz names exactly the sun/shadow color conflict as the reason for its AI keyer.
- **Segmentation masks** as a second matte:
  - `VNGeneratePersonSegmentationRequest` (people, already running in HongMix);
  - `VNGenerateForegroundInstanceMaskRequest` (any salient subject, macOS 14+; real-time speed not promised by Apple, **measure**).

  Combine: `boardAlpha = surfaceKey × (1 − foregroundMask)`. Run masks at reduced resolution and frame rate, and upsample. Mask lag versus video shows up as a halo on fast horses, so delay the video or board by the mask latency if needed.

---

## E. Smoothing, prediction, latency

- **One Euro filter**: Casiez, Roussel, Vogel, "1€ Filter: A Simple Speed-based Low-pass Filter for Noisy Input in Interactive Systems", CHI 2012, pp. 2527–2530 ([DOI](https://doi.org/10.1145/2207676.2208639); [author page](https://gery.casiez.net/1euro/)). It is an adaptive low-pass filter: the cutoff rises with speed. Tuning from the author: "beta is set to 0 and fcmin … 1 Hz". Hold still and lower `mincutoff` until the jitter is gone, then move fast and raise `beta` (start at 0.001–0.0001, ×10 steps) until the lag is acceptable. Use it on the label anchor (x, y) and box height. It is ideal for a title following a box.
- **Kalman filter** ([Kalman 1960, J. Basic Eng.](https://doi.org/10.1115/1.3662552)): a constant-velocity model gives *prediction*. That fills frames between detections and bridges short occlusions (a rider behind a fence). Use it for the tracker state, and One Euro for the drawn label. For the board homography, filter PTZ angles and focal length, not the 9 matrix entries.
- **Budget**: 50 fps gives 20 ms per frame, 60 fps gives 16.7 ms. Measured Vision registration at ≤960×540 (2–9 ms) fits on a background queue. A detector (YOLOX-s / RT-DETR class) will likely not run per frame on every camera: run detection at 5–10 Hz, `VNTrackObjectRequest` per frame, and re-seed when detector and tracker IoU diverges. Draw with the last result plus a Kalman prediction, so the compositor never waits on Vision. This is the standard detect-then-track split; numbers are **to be measured** on target Macs.

---

## Recommendation for HongMix

**Phase 1: object-following title (most value, least risk).**

- **Seed.** The operator clicks or drags a box on the multiview to seed `VNTrackObjectRequest` (`.accurate`). Auto-seed people from `VNDetectHumanRectanglesRequest`.
- **Re-seed / confirm.** For people use the `VNDetectHumanBodyPoseRequest` head joint (label above the head). For horses and cars, re-seed from a `VNGenerateForegroundInstanceMaskRequest` instance that overlaps the tracked box, then refit the box. This needs no third-party model.
- **Draw.** Kalman for prediction, One Euro on the drawn anchor. The label clamps to the screen edges and flips above/below the subject. Toggle with a fade in/out, and auto-hide when tracker confidence drops.
- Works on any camera (PTZ or not); no calibration.

**Phase 2: world-locked board on a PTZ camera via readback.**

- **Pose.** FreeD UDP listener (D1 parse, per-camera port/ID, a "data delay N frames" setting) where available. VISCA-over-IP `8x 09 06 12 FF` / `8x 09 04 47 FF` polling as the fallback. The existing PTZ.swift VISCA stack is reused.
- **Geometry.** Per-model zoom→f table (calibration wizard), then `H = K R K⁻¹` against the reference pose where the operator placed the 4 corners. Warp the board texture in the Metal compositor.
- **Occlusion.** Surface key inside the quad, multiplied by the person matte.

**Phase 3: optical refinement / non-PTZ cameras.**

- Run `VNHomographicImageRegistrationRequest` at ~480×270 against keyframes, with foreground masked out.
- With PTZ data: correct its residual error and latency.
- Without PTZ data (handheld on tripod, non-FreeD PTZ): track optically from the operator-placed reference, re-anchored on keyframes.
- Add the foreground-instance matte for horses and cars.

**Phase 4 (optional): detector.** Add a COCO detector (YOLOX or RT-DETR, Apache-2.0, converted with coremltools) for automatic horse/car/person boxes and auto-labelling. **Never Ultralytics** (AGPL) unless HongMix is relicensed or a commercial license is bought.

**Main risks**

- PTZ readback latency and jitter versus video over NDI/IP: the board "swims".
- Non-linear zoom calibration per model.
- Nodal-offset parallax and lens distortion at wide zoom.
- Keyer failures on sand-colored horses and sun/shade.
- Optical drift when the frame is mostly moving riders or featureless sand.
- `VNTrackObjectRequest` losing a rider behind fences/jumps, with undocumented drift.
- Foreground-mask throughput with several cameras.

**Needs real-world testing**

1. FreeD and VISCA readback rate and delay on the actual cameras (Panasonic/Sony/BirdDog/PTZOptics), over NDI.
2. Zoom→f curves.
3. Vision homography on grass/sand at events, and drift over a 2-minute round.
4. Surface key on arena sand and grass under changing light.
5. Tracker persistence on horse+rider through jumps and on cars at speed.
6. `VNGenerateForegroundInstanceMaskRequest` latency at 540p on the target Macs.
