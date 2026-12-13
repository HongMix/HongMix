# eng/gpu — notes and patches for files this branch may not edit

## B-1 GPU waits — what changed, and the SwitcherEngine patch

### In this branch (MetalMixer.swift)
- Every pass now goes through one `submit(cmd, keep:, wait:)` helper.
- New opt-in **deferred mode**: `beginDeferredWaits()` / `endDeferredWaits()`. In deferred mode, passes are
  committed to the mixer's single queue without a CPU wait. `endDeferredWaits()` (also `finishChromaKeys()`,
  `flushCache()`, any waiting call) waits once for all of them. Same queue plus Metal hazard tracking, so a pass that reads an
  earlier pass's output runs after it. The CVMetalTextures stay alive through a completion handler.
- **Default is off.** Without the patch below, every public call waits exactly as before (one wait per call),
  so the branch is safe to merge on its own.
- `applyChromaKey(wait:false)` now uses the same pending list (it used to keep only the last buffer), so
  `finishChromaKeys()` waits on each buffer in turn and doesn't assume they finish in order.
- `renderTiles` waits regardless of mode if any label must be drawn on the CPU.

### Why not "one wait per tick" now
In renderTick, frames go to other threads **right after each render**. Examples:
- `programSlot.store(program)` right after `render`
- `i.composed = …` right after `compose` (the UI reads it: `monitorFrame()`, PlacementEditor, ChromaKeyPreview)
- `i.chromaRaw`
- preview/bus/display slots right after each `frame(for:)`
- outputs pushed in step 5

With a single wait at the end, the UI or an encoder could read a frame the GPU hasn't finished. One wait per tick
needs renderTick to encode everything first, wait once, and only then publish and push. That restructure is larger
than a 1–3 line change, so it isn't proposed blind.

### Patch to apply (SwitcherEngine.swift, `composeLayers`) — 2 lines
This covers the stretch where every consumer is a later GPU pass of the same mixer. Steps 1 and 1b, the LUT and
alpha/fill-key pre-passes, go from up to 2×N waits (N = inputs with a LUT or key) to **one**:

```swift
        func source(_ i: InputSource) -> CVPixelBuffer? { upscaled[i.id] ?? i.video.latestForRender() }
+       mixer.beginDeferredWaits()     // B-1: LUT + alpha-key pre-passes commit back to back, one wait below
        // 1. LUT pre-pass (only inputs with a loaded LUT; reused while the source frame is unchanged)
        ...
        // 1b2. Advanced chroma key: ...
+       mixer.endDeferredWaits()       // before anything another thread can see (chromaRaw, composed, Vision)
        let anyAdvancedKey = ins.contains { $0.usesAdvancedKey }
```

Why it is safe: between the two calls, outputs only reach these places:
- the local `lutOut`
- `i.lutCacheOut` / `i.keyCacheOut` (render thread only)
- later passes on the mixer's queue (alpha key reading a LUT output)

`chromaRaw`, `composed` and BackgroundRemover (Vision on its own queue) all come after `endDeferredWaits()`.
`composeLayers` has no early return between the two lines (only `continue` inside loops). If one is ever added,
mode stays on until the next waiting call: `render()` still waits for itself and everything pending, but in
deferred mode it would not wait. So keep the pair adjacent, or use `defer { mixer.endDeferredWaits() }`.

### OutputReframe.swift:228 (SpatialUpscaler) — wait kept on purpose
`dst` is returned and pushed to the encoder (VideoToolbox) at once, and VideoToolbox doesn't wait on Metal work. So the
upscaler pass must finish before `apply` returns. Removing this wait needs the encoder push to happen from a
completion handler (Outputs.swift — not in scope). It runs only for reframed outputs with the experimental MetalFX
option.

## Item 2 — CEF frame copy without blocking main: NOT done (unsafe)
The CEF 156 header (`cef_render_handler.h`, OnAcceleratedPaint) says:
- the IOSurface "cannot be accessed outside of this callback"
- its contents "will be released back to the pool after this callback returns"

`IOSurfaceIncrementUseCount` / CFRetain keep the object alive but don't stop Chromium from rendering the next frame
into it. Chromium's capture pool recycles on CEF's own release signal, not on IOSurfaceIsInUse. A blit still
running after the callback returns could copy a half-painted next frame, which is a torn frame on air. The wait
(one small blit, about 0.1–0.5 ms at 1080p) stays inside the callback.
What changed here: the per-paint `MTLTextureDescriptor` + `makeTexture(iosurface:)` is gone. Textures are cached
per pooled surface, and the pixels are still read only inside the callback.
The only safe way to take the copy off main is an off-main paint thread in Chromium (not available with
external_message_pump on macOS) or a CEF that hands out a release callback. Revisit if CEF adds one.

## Item 3 — done
`avLock` (NSLock) became `OSAllocatedUnfairLock<AVState>`, and the CEF source textures are cached (see above).

## Item 4 — pump: done, with one deviation
- One reusable `CFRunLoopTimer`; `OnScheduleMessagePumpWork` moves its fire date. That follows the CEF contract
  ("any currently pending scheduled call should be cancelled").
- Immediate requests queue at most one block.
- Re-entrancy guard, as in cefclient.
- The 60 Hz NSTimer became a **250 ms watchdog** that pumps only if no slice ran for 250 ms.
- **Deviation:** after each slice, if no timer is armed, the next slice is armed at 33 ms (CEF's cefclient
  `kMaxTimerDelay`). Without it, any wake-up Chromium doesn't re-request would wait up to 250 ms, a visible stall of
  a Browser input on air. Net effect: the idle pump is ≤30 Hz instead of 60 Hz plus a new timer per request.
- Verify on the app (not done here, no app launch): a YouTube / animated-graphics Browser input should still give
  full fps (the 2.3.x note: 25/30 fps when timers were coalesced). Compare drops with the previous build.

## Item 5 — popups: done (engine side)
- `mc_web_open(..., int popups, cb)`: `MC_WEB_POPUPS_SAME_INPUT` (0, default = old behaviour) or
  `MC_WEB_POPUPS_BLOCK` (1).
- CaptureInputs reads the app-wide UserDefaults key `browserPopupMode` (Int, 0/1) when the page opens. Try it with
  `defaults write <bundle id> browserPopupMode -int 1`.

Suggested per-input field (InputModel.swift / UI / en.json, not in scope):
```swift
// InputConfig
var browserPopups: Int = 0          // 0 same input (vMix), 1 block
// decode: browserPopups = try c.decodeIfPresent(Int.self, forKey: .browserPopups) ?? 0
```
- CaptureInputs: `let popups: Int32 = config.browserPopups == 1 ? 1 : (UserDefaults… == 1 ? 1 : 0)`.
- UI: a Picker in the Browser input properties, "팝업: 같은 입력에서 열기 / 막기".
- en.json strings at the end: "Popups", "Open in this input", "Block". The setting applies when the page reopens
  (restart the input).

## Item 6 — external BeginFrame: skipped (recommendation)
With `external_begin_frame_enabled`, Chromium paints only when `SendExternalBeginFrame()` is called. If the
program clock stalls or stops (format change, render thread hitch, input off air, app nap), the page stops
animating and JS timers tied to rAF freeze. Also, the call must happen on the CEF UI thread, which is the main
thread here, so every program tick would add a main-thread hop. That is the jitter source this work is trying to
remove.

Recommendation, if wanted later, behind an option that defaults off:
- drive it from a main-thread CADisplayLink / CVDisplayLink at program rate, not from the render thread
- keep a fallback: if no BeginFrame was sent for 2 frame durations, send one from the pump watchdog
- measure first: the current windowless_frame_rate already paints at program rate (5 fps off air)
