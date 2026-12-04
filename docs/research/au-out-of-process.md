# Audio Unit plugins out of process: research for HongMix

Date: 2026-12-02. Machine: Apple M4 Pro, macOS 26.5, Xcode 26.5 / MacOSX 26.5 SDK.
Scope: the AU-on-strips feature in `Sources/App/Engine/AUPlugins.swift` (branch `otium/audio-units`).
Upstream merge conditions: crash boundary, automatic bypass of a too-slow plugin, click-free chain changes,
warning for a missing saved plugin, labelled experimental.

Notation: `$SDK` = `xcrun --show-sdk-path`. `AudioToolbox/X.h` = `$SDK/System/Library/Frameworks/AudioToolbox.framework/Headers/X.h`.
"Measured here" = my own test on this Mac (method in the appendix), not a vendor claim.
**Unconfirmed** = I could not find it in a primary source.

## Current HongMix design (what the findings apply to)

- `AUAudioUnit.instantiate(with:options: [])`: no options, so AUv2 `.component` plugins load **in process**
  and AUv3 extensions load out of process by default (see 1.1). (`AUPlugins.swift`, `AUHost.instantiate`)
- The render block is called from `AudioMixer.mix`, which runs inside the **video render tick**
  (`SwitcherEngine.swift` ~line 2273) on a thread with `THREAD_TIME_CONSTRAINT_POLICY` (period = one video frame,
  ~line 1720). Frames per tick = 48000 / fps: 800 at 60 fps (16.7 ms), 1600 at 30 fps (33.3 ms).
  **A plugin that is slow or hangs delays the video tick too, not only audio.**
- Chain swap: `AUChainBox.process` only *tries* the lock. If the main thread holds it, that strip skips **all** its
  plugins for one tick (a hard wet/dry jump, so an audible click). Bypass flips `u.bypass` with no ramp (also a click).
- Per-unit load is measured (`busySeconds/busyFrames`) and shown in the UI, but nothing acts on it.

## 1. `.loadOutOfProcess` on macOS

### 1.1 Which plugin types honour it

| Claim | Source |
|---|---|
| "Most component instances are loaded into the calling process. A version 3 audio unit, however, can be loaded into a separate extension service process, and this is the default behavior for these components." Options "are just requests to the implementation. It may fail and fall back to the default." | `AudioToolbox/AudioComponent.h`, `AudioComponentInstantiationOptions` doc comment |
| `kAudioComponentInstantiation_LoadOutOfProcess = 1` (macOS 10.11+), `kAudioComponentInstantiation_LoadInProcess = 2` (macOS only). | `AudioToolbox/AudioComponent.h` |
| `kAudioComponentFlag_CanLoadInProcess`: "always true for V2 audio units; it depends on the packaging in the case of a V3 audio unit." | `AudioToolbox/AudioComponent.h`, `AudioComponentFlags` |
| "AUv2 audio units are loaded into the host's process, whereas AUv3 audio units are loaded out-of-process by default. In macOS only, if supported by the AUv3 audio unit, you can request loading it in-process…" | Apple, *Migrating your audio unit host to the AUv3 API*, https://developer.apple.com/documentation/audiotoolbox/migrating-your-audio-unit-host-to-the-auv3-api |
| "**Beginning with macOS 11, the system loads audio units into a separate process that depends on the architecture or host preference.** This increases stability and security by isolating audio units from their host app, and allows loading x86 audio units into an Apple silicon host app." | Apple, *Debugging Out-of-Process Audio Units on Apple Silicon*, https://developer.apple.com/documentation/audiotoolbox/debugging-out-of-process-audio-units-on-apple-silicon |
| "If your Audio Unit contains code for both arm64 and x86_64 architectures, a host app can load your Audio Unit either in-process or out-of-process. The ability to load Audio Units in-process is still important for some apps, such as those that require minimal latency." | Apple, *Porting your audio code to Apple silicon*, https://developer.apple.com/documentation/apple-silicon/porting-your-audio-code-to-apple-silicon |
| `AUAudioUnit.isLoadedInProcess` tells whether the unit really runs in process. "If the audio unit is loaded in-process then rendering is done in the host process." | `AudioToolbox/AUAudioUnit.h`, `isLoadedInProcess` |
| WWDC15 (2015, before macOS 11): "v2 AU's: Always in Host's Process"; "v3 AU's: Default to Separate Process"; in-process v3 on OS X needs both host opt-in (`LoadInProcess`) and plugin packaging (`AudioComponentBundle` plist key). | WWDC15 session 508 *Audio Unit Extensions*, slides https://devstreaming-cdn.apple.com/videos/wwdc/2015/508691kyzp/508/508_audio_unit_extensions.pdf and transcript https://nonstrict.eu/wwdcindex/wwdc2015/508/ (third-party transcript mirror of Apple's video) |

**Measured here (macOS 26.5):** `AUAudioUnit.instantiate(with:options: .loadOutOfProcess)` on two **AUv2**
`.component` plugins (Apple `aufx:lmtr:appl` AUPeakLimiter, Waves `aufx:ANSS:ksWV` NS1 stereo) returned units with
`isLoadedInProcess == false`. Rendering ran in
`/System/Library/Frameworks/AudioToolbox.framework/XPCServices/AUHostingServiceXPC_arrow.xpc` (arm64e). Without the
option, both had `isLoadedInProcess == true`. **So on current macOS, AUv2 honours `.loadOutOfProcess` too**; the
older header text only describes the default.

**Measured here:** three out-of-process units in one host (2x Apple, 1x Waves) all ran in **one shared**
`AUHostingServiceXPC_arrow` process. A crash in one plugin therefore takes down every out-of-process plugin of
that host (compare REAPER "Separate process" and Bitwig "Together" in section 3). Unconfirmed whether macOS ever
splits them per plugin or per vendor; Apple documents no option for that.

Naming note: Apple's doc says `AUHostingServiceXPC_arrow` is for Rosetta and `AUHostingServiceXPC` for native, and
that the names "may change". On this Mac it is the other way round: `lipo -archs` shows `_arrow` = arm64e and
`AUHostingServiceXPC` = x86_64. Don't rely on the process names.

### 1.2 What happens when the out-of-process plugin crashes

| Claim | Source |
|---|---|
| `kAudioComponentInstanceInvalidationNotification`: "generated when the connection to an audio unit extension process is invalidated… for instance the connection being invalidated or the process abnormally ending. There can be multiple notifications for the same event." `object` = the `AUAudioUnit` (or observe with nil). userInfo may hold `audioUnit`, `Service PID`, `Host PID`, `Executable Path`, `Descriptions` (the components that may be responsible). | `AudioToolbox/AUComponent.h`, `kAudioComponentInstanceInvalidationNotification` |
| `kAudioComponentErr_InstanceInvalidated` (-66749): "The component instance's implementation is not available, most likely because the process that published it is no longer running." | `AudioToolbox/AUComponent.h` |
| `kAudioUnitErr_RenderTimeout` (-66745): "The audio unit did not satisfy the render request in time." `kAudioComponentErr_InstanceTimedOut` (-66754) also exists (no doc text). | `AudioToolbox/AUComponent.h` |
| Apple demo: the AUv3 extension process was force-quit in Activity Monitor; in Logic "the view went blank but the music kept playing." | WWDC15 session 508 transcript |
| Logic Pro 12: the plugin loads in `AUHostingServiceXPC`; if init takes 20 to 30 s, **Logic** crashes while the service survives (so the host still has to handle timeouts itself). | Developer report, Apple Developer Forums thread 835717 (no Apple answer), https://developer.apple.com/forums/thread/835717 |

**Measured here (AUv2 AUPeakLimiter out of process, 800-frame render loop, `kill -9` on the service):**
- The host process **survived**.
- Every later `renderBlock` call returned **-66749** right away (about 2 to 3 µs, no hang, no `RenderTimeout`),
  with the output buffer unchanged. The current HongMix code skips the copy-back when `status != noErr`, so the
  strip would pass dry audio.
- `kAudioComponentInstanceInvalidationNotification` arrived on the main run loop with userInfo keys `AUAudioUnit`,
  `Host PID`, `Service PID`, `audioUnit`.

**Measured here: hang behaviour (important).** After `kill -STOP` on the service for 3 s and then 15 s, the host's
`renderBlock` call **blocked for the whole stop** (max 3.0 s and 15.06 s), with no error and no `RenderTimeout`.
Apple's out-of-process loading is a **crash** boundary, **not a hang/too-slow boundary**. I could not confirm a
primary source for when `kAudioUnitErr_RenderTimeout` is returned. One developer saw it once before
`InstanceInvalidated` with an x86 AUv2 under Rosetta (forum thread 805894, no Apple reply,
https://developer.apple.com/forums/thread/805894).

**Detect and reload** (from the header symbols above): observe `kAudioComponentInstanceInvalidationNotification`
(object nil, map `note.object` to the slot). On the render thread, treat `-66749` from `renderBlock` as "dead" and
set an atomic flag. Never reload on the render thread: on main, drop the dead `AUHostedUnit`, call
`AUAudioUnit.instantiate` again, restore `fullState` from the last saved state, `allocateRenderResources`, and build
a new chain (section 5). Rate-limit reloads (unconfirmed policy; Bitwig instead makes reload a user action, see
section 3).

### 1.3 Per-render overhead reported by Apple

| Claim | Source |
|---|---|
| Out-of-process overhead "on the order of 40 microseconds per render cycle… if you are rendering at a very low latency of 32 frames, that's a 1 millisecond render interval, so overhead of 40 microseconds could be significant at 5.5 percent." (2015 hardware, the transcript garbles it as "40 seconds microseconds") | WWDC15 session 508 transcript |
| Out-of-process units are rendered "serially, using two inter-process calls" per cycle for two units (one IPC per unit per cycle). No numbers given. | WWDC20 session 10224 *Meet Audio Workgroups*, https://developer.apple.com/videos/play/wwdc2020/10224/ |

**Measured here** (2000 calls, first 100 dropped, 48 kHz stereo, plain thread **without** real-time priority, so
tails are pessimistic):

| Plugin | frames | in process median / p99 / max | out of process median / p99 / max |
|---|---|---|---|
| Apple AUPeakLimiter (v2) | 128 | 1.0 / 12 / 73 µs | 7.5 / 55 / 434 µs |
| Apple AUPeakLimiter (v2) | 800 | 6.5 / 37 / 706 µs | 17.7 / 195 / 6957 µs |
| Waves NS1 stereo (v2) | 128 | 24.8 / 83 / 595 µs | 30.6 / 98 / 261 µs |
| Waves NS1 stereo (v2) | 800 | 159 / 697 / 3066 µs | 178 / 1019 / 7083 µs |

Added median cost ≈ **6 to 18 µs per plugin per render call** (lower than Apple's 2015 figure of 40 µs). The tails
matter more: p99 adds up to about 0.3 ms, and single calls took up to about 7 ms.

## 2. Can AUv2 run out of process?

- **Yes, through Apple's own service, macOS 11+.** Apple: "Beginning with macOS 11, the system loads audio units
  into a separate process that depends on the architecture or host preference… allows loading x86 audio units into
  an Apple silicon host app" (debugging article, above). Measured here: native arm64 AUv2 plugins honour
  `.loadOutOfProcess` (section 1.1). No own helper process is needed for crash isolation.
- **Rosetta:** Apple Support: Logic Pro / Final Cut Pro "support most Audio Units v2 and Audio Units v3 plug-ins on
  Mac computers with Apple silicon", and an Intel-only plugin is recognised "only when Rosetta has been installed".
  https://support.apple.com/en-us/102082 . The x86 service binary is `AUHostingServiceXPC.xpc` (x86_64, measured
  here). Unconfirmed: whether a native host *must* pass `.loadOutOfProcess` for x86-only AUv2 or whether the
  system does it by itself. HongMix's library flags nothing, and `AVAudioUnitComponent.availableArchitectures`
  (`AVFAudio/AVAudioUnitComponent.h`) could be used to label Intel-only plugins.
- **Limit:** "Because an audio unit and its host app operate within separate processes, you can't create custom
  properties that share pointers to objects." (debugging article). HongMix only uses `fullState`, parameters,
  render and `requestViewController`, all bridged by the framework.
- **Logic Pro:** on Apple silicon, Logic loads AUv3 out of process with no in-process option. Apple's answer was
  relayed secondhand as "functioning as intended" (forum thread 766503, accepted answer is not from Apple,
  https://developer.apple.com/forums/thread/766503). Unconfirmed in Apple's Logic Pro User Guide. **MainStage:** no
  primary source found on its plugin process model (unconfirmed).

## 3. Own helper process: IPC options and what other hosts do

### Real-time-safe IPC building blocks (Apple primary)

| Building block | Source |
|---|---|
| Render-thread rules: no memory allocation ("shouldn't even be calling dispatch async"), "can't make any call at all which might block, for example, taking a mutex or waiting on a semaphore", no Objective-C or Swift runtime. | WWDC15 session 508 transcript |
| `renderBlock`: fetch and cache it; "The block can then be called from a realtime context without the possibility of blocking" (in-process promise; out-of-process it blocks while the service is stalled, measured above). | `AudioToolbox/AUAudioUnit.h`, `renderBlock` |
| Cross-process wait/wake on shared memory: `os_sync_wait_on_address(..., OS_SYNC_WAIT_ON_ADDRESS_SHARED)` / `os_sync_wake_by_address_any(..., OS_SYNC_WAKE_BY_ADDRESS_SHARED)`, plus `os_sync_wait_on_address_with_timeout` (macOS 14.4+). Meant for semaphores and condition variables and "does not provide priority inversion avoidance". | `$SDK/usr/include/os/os_sync_wait_on_address.h` |
| Pass a workgroup to another process: `os_workgroup_copy_port` → send the Mach port → `os_workgroup_create_with_port` in the helper; helper RT thread calls `os_workgroup_join`. | `$SDK/usr/include/os/workgroup_object.h` |
| "The master thread might signal and wait for other threads that are part of the workgroup and those threads might be in other processes." "All audio threads should be joined to workgroups." Missing the deadline: "we get an overload. The user hears this as a discontinuity, or a glitch." | WWDC20 session 10224 |
| Own deadline: `AudioWorkIntervalCreate` + `os_workgroup_interval_start/finish`. | `AudioToolbox/AudioWorkInterval.h`; Apple porting article |

XPC: I found no Apple primary statement that XPC messages are real-time-safe. Apple's own hosting service is an
XPC service (`AudioToolbox.framework/XPCServices/*.xpc`, `Info.plist` `XPCService`), but its render path is private.
Common practice, **unconfirmed by a primary source**: use XPC (or a Mach port) only for control (load, state, UI)
and shared memory plus a futex-style wait (`os_sync_*`) and a joined workgroup for per-buffer audio.

### What other hosts document

| Host | Model | Source |
|---|---|---|
| **REAPER 7.86** | Per plugin "Run as": *Automatic* (default), *Separate process* ("all bridged plugins… in a single process… if one plugin crashes the bridge process, all the other bridged plugins will die too"), *Dedicated process* ("each bridged plugin into a separate bridge process… downside of increasing the overall CPU load"), *Native only*. Bridging a 64-bit plugin "has the effect of firewalling REAPER against any adverse effects… from a buggy 64-bit plug-in." Heading says "VST Plug-in Run Mode"; the guide doesn't say whether this covers AU on macOS (unconfirmed). Also "Anticipative FX processing" (render FX ahead, asynchronously) and a "Force auto-bypass on silence" option (silence-based, not CPU-based). | *Up and Running: A REAPER User Guide v7.86*, §16.18 p. 339, FX browser "Run as" table, Performance Meter p. 453, https://www.reaper.fm/userguide/ReaperUserGuide786c.pdf |
| **Bitwig Studio** | "Plug-in Hosting Mode": *Within Bitwig* (crash takes the audio engine down), *Together* (default; separate from the engine, a crash takes the other plugins down), *By manufacturer*, *By plug-in*, *Individually* ("full isolation… a plug-in crash should not affect anything beyond itself… more computing resources"). Per-plugin override to Individually. On crash "its interface in the Device Panel will be replaced with a notification", with **Reload Plug-in** / **Reload All Plug-ins** buttons; audio keeps playing. Mode changes need a project reopen or engine reload. | Bitwig User Guide, *Plug-in Handling and Options*, https://www.bitwig.com/userguide/latest/vst_plug-in_handling_and_options |
| **Logic Pro** | Uses Apple's AUHostingService (process names in Apple's debugging article). Apple Support confirms AUv2/v3 and Intel (Rosetta) plugins in native Logic. In-process AUv3 not offered on Apple silicon (forum, secondhand). | sources in section 2 |
| **MainStage** | No primary source found (unconfirmed). | — |

None of these vendor documents describe **automatic CPU-based bypass** of a slow plugin (searched REAPER 7.86 guide,
Bitwig guide; Logic/MainStage not found). That part of the upstream requirement has no vendor precedent I could
cite.

## 4. Detecting a too-slow plugin

- Apple defines failure as missing the deadline ("overload… discontinuity, or a glitch", WWDC20 10224) and gives
  `kAudioUnitErr_RenderTimeout` for "did not satisfy the render request in time" (`AUComponent.h`). Apple gives no
  host-side per-plugin budget (unconfirmed / not found).
- Timing on the render thread: `CACurrentMediaTime()` / `mach_absolute_time()` are fine there. WWDC20 10224: use
  `mach_timebase_info`, don't assume nanoseconds. HongMix already measures each call (`AUChain.run`).
- **You can't time out a blocked call.** Measured here, an out-of-process `renderBlock` blocks for as long as the
  service is stalled, and an in-process plugin can't be stopped at all. So "too slow → bypass" only works if the
  call runs on a thread that **the mixer doesn't wait on without limit**.
- Bypass policy (recommendation, no vendor source):
  - Budget per strip = a share of the tick (for example 25 % of frames/48000 s).
  - **Hard trip:** one call over 100 % of the tick, or the worker misses its deadline → bypass now (dry, with a
    ramp) and mark "auto-bypassed: too slow".
  - **Soft trip:** over budget in N of the last M ticks (for example 3 of 10) → same action.
  - Re-enable only by hand (a live show prefers a stable sound over oscillation). Keep the plugin loaded so it
    can be re-enabled without re-instantiating.
  - Keep using the existing 1 s load meter for the UI.

## 5. Click-free chain changes

Primary-source support:
- Prepare everything off the render thread: no allocation or blocking on it (WWDC15 508). `maximumFramesToRender`
  "must be set by the host before render resources are allocated" and `allocateRenderResources` must be called
  "before beginning to render" (`AUAudioUnit.h`). So instantiate + format + state + `allocateRenderResources` on
  the main thread, as HongMix already does.
- `reset()`: "at the point of a discontinuity in the input stream… clear delay lines, filters" (`AUAudioUnit.h`).
  Call it (off the render thread) on a unit that rejoins after a bypass or reload.
- `latency` should be fixed, and "a latency that varies with parameter settings, including bypass, is generally
  not useful to hosts" (`AUAudioUnit.h`, `latency`). `tailTime` = how long the output keeps ringing after the input
  goes silent (`AUAudioUnit.h`, `tailTime`).

Design (recommendation; I found no vendor manual describing its own crossfade method, unconfirmed):
1. Swap with an atomic pointer instead of `trylock`. The current trylock miss drops **all** plugins for one tick,
   which is itself a click. Release the old chain on main later, as `AUChainBox.retired` already does.
2. During a change, run **old and new chains in parallel** for one tick (800 to 1600 frames ≈ 17 to 33 ms) and
   equal-power crossfade old→new. This costs double CPU for one tick only.
3. Removing a plugin with a tail (reverb, delay): keep the old chain running on the dry input for
   `min(tailTime, ~2 s)` and fade it out, or accept that the tail is cut (pick one; the crossfade covers the click).
4. Bypass, auto-bypass and crash fallback all use the same ramp (dry↔wet over one tick) instead of flipping
   `u.bypass`.
5. Latency: HongMix doesn't compensate plugin latency (the UI already says so). Crossfading two chains of
   different latency gives a brief comb/flam, which the short crossfade keeps tolerable. Full compensation is out
   of scope.

## 6. Missing saved plugin (supporting facts)

- `kAudioComponentRegistrationsChangedNotification`: "generated when the set of available AudioComponents changes"
  (`AudioToolbox/AUComponent.h`). Use it to retry missing slots and refresh `AUPluginLibrary`.
- `kAudioUnitErr_ExtensionNotFound` (-66744): "The specified identifier did not match any Audio Unit Extensions"
  (`AUComponent.h`). AUv2 not found → `instantiate` completes with an error / nil unit.
- HongMix already keeps the slot and its `state` when instantiation fails (`errors[s.id]`, `withStates` keeps old
  data). What's missing is a visible project-load warning listing the missing plugins (no Apple guidance; product
  decision).

## Implications for HongMix

**Recommended crash boundary (in order of effort):**
1. **Use Apple's out-of-process loading for every plugin:** `options: .loadOutOfProcess`, check
   `isLoadedInProcess == false`, and warn/refuse if not. It works for AUv2 and AUv3 on macOS 11+ (measured on
   26.5). That covers *crash* isolation with almost no new code. Handle `-66749` on the render thread (fall back to
   dry), and `kAudioComponentInstanceInvalidationNotification` on main (mark the slot "crashed", offer
   **Reload**, Bitwig-style).
2. **Add a hang boundary**, which Apple's service doesn't provide. Take plugin rendering off the video tick thread:
   one AU worker thread per strip with plugins (real-time, joined to an own `AudioWorkIntervalCreate` workgroup).
   The tick hands it the buffer and waits with a **timeout** (`os_sync_wait_on_address_with_timeout`, macOS 14.4+,
   or a spin-then-wait) equal to the strip budget. On timeout, the tick uses dry audio (ramped) and the strip
   auto-bypasses. A stuck worker stays stuck inside `renderBlock`. That strip's plugins are abandoned until the
   service recovers or is invalidated, and the other strips keep going. Alternative without waiting: pipeline by
   one tick, which adds 17 to 33 ms of audio delay against the video, so it's worse for A/V sync.
3. **Own helper process per plugin** (REAPER "Dedicated process" / Bitwig "Individually"): only needed if
   per-plugin crash isolation is required, because Apple's service shares one process for all plugins (measured).
   This is a large build: helper app, shared-memory rings, `os_sync_*` SHARED waits, workgroup port hand-over,
   XPC control channel, UI remoting. Not recommended for the first experimental version.

**Per-render IPC cost estimate at 48 kHz** (measured above, M4 Pro, per plugin per call, non-RT test thread):

| Buffer | Period | Added median | Added p99 | Share of period (median / p99) |
|---|---|---|---|---|
| 128 frames | 2.67 ms | ~6 µs | ~15 to 45 µs | 0.2 % / ≤1.7 % |
| 800 frames (60 fps tick) | 16.7 ms | ~11 to 18 µs | ~160 to 320 µs | 0.1 % / ≤1.9 % |
| 1600 frames (30 fps tick) | 33.3 ms | not measured; expect ~15 to 30 µs | not measured | ≈0.1 % / ~1 % |

With 10 out-of-process plugins in series on one tick, budget about 0.2 ms median and a few ms worst case.
Apple's 2015 figure was 40 µs per cycle. Single outliers of about 7 ms were seen (non-RT thread). Re-measure on
HongMix's time-constraint thread before trusting the tails.

**Open risks**
- **Shared service process:** one crashing plugin kills all out-of-process plugins in HongMix at once (measured).
  The UI must handle "all plugins crashed" and reload them all.
- **Hangs block the caller** (measured: 15 s, no timeout). Without step 2, a stalled plugin freezes the **video**
  tick, because audio mixing runs inside it.
- **No cancellation:** a worker stuck in `renderBlock` can't be freed. HongMix can't cleanly kill Apple's
  service; the `Service PID` only arrives in the invalidation notification (unconfirmed whether a host may or
  should `kill` it).
- **Long instantiation:** a 20 to 30 s plugin init crashed Logic 12 (forum report). Keep instantiation async with
  a UI timeout, which HongMix already does async.
- **Process naming / Rosetta behaviour** differ from Apple's doc (section 1.1); don't hard-code service names.
- Out-of-process UIs (`requestViewController`) are remote views. Apple's debugging article lists mouse-tracking
  and floating-window quirks.
- Plugin latency is not compensated. Crossfades between chains with different latency will briefly comb.
- The `-66749` behaviour, the hang behaviour and the shared process were measured on macOS 26.5 only. They are
  not documented by Apple, so they may change.

## Appendix: how the measurements were made

A throwaway Swift CLI (not in this repo) instantiated `aufx:lmtr:appl` and `aufx:ANSS:ksWV` with
`AUAudioUnit.instantiate(with:options:)` (`[]` vs `.loadOutOfProcess`), set 48 kHz stereo standard format on bus 0,
enabled both buses, set `maximumFramesToRender = 4096`, called `allocateRenderResources()`, then called the cached
`renderBlock` 2000 times with a pull block (the same pattern as `AUHostedUnit`). It timed each call with
`CACurrentMediaTime()` and slept a quarter period between calls. Crash test: `kill -9` on the `AUHostingServiceXPC*`
PID during the loop. Hang test: `kill -STOP` for 3 s and 15 s, then `kill -CONT`. Shared-process test: three
out-of-process units in one host, then `pgrep -lf AUHostingService`.
