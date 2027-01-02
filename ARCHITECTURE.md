# HongMix architecture

macOS live video switcher. Swift/SwiftUI app + Metal compositor + a C media core. Apple Silicon, macOS 26 SDK.
No Xcode project is needed: `scripts/build-cli.sh` builds with the Command Line Tools (`project.yml` exists for XcodeGen).

## Layers

| Layer | Where | Role |
|---|---|---|
| C core | `Sources/Core/` | Media I/O without any UI. Public API: `mc_core.h` (video 8-bit BGRA, audio 48 kHz stereo float32). |
| Swift engine | `Sources/App/Engine/` | Switching state, render loop, mixer, audio bus, outputs, control API, features. |
| UI | `Sources/App/UI/` | SwiftUI windows, sheets, panels; `HongMixApp.swift` is the entry point. |
| Shaders | `Sources/Shaders/Mixer.metal` | Compositing, transitions, keying, scopes. |
| Companion module | `companion-module/` | Bitfocus Companion plugin for the control API. |

The engine is not yet UI-free (some engine files import SwiftUI/AppKit); this is known.

### C core (`Sources/Core/`)
- `mc_input.c` inputs: FFmpeg decode of files, SRT, RTMP, RTSP, etc. (decoder thread per input, audio and video release threads, preload of the next file). VideoToolbox hardware decode can hand a `CVPixelBuffer` straight to Swift.
- `mc_output.c` outputs: encode + record / stream (SRT, RTMP, file); one output thread per output.
- `mc_srt.c`/`mc_srt.h` SRT glue; `mc_pixel.c` pixel conversion; `mc_probe.c` media probing; `mc_log.c` FFmpeg log sink.
- `mc_audio_ring.c` lock-free audio ring + clock-drift reader (the audio hand-off between threads).
- `mc_replay.c` replay store: disk writer thread, preallocated queue, replay decoders.
- `mc_ndi.c`, `mc_omt.c`, `mc_decklink.cpp`, `mc_web.mm` / `mc_web_helper.cpp` (CEF browser input): optional protocols/devices, loaded or compiled in when the SDK is present.

### Swift engine (`Sources/App/Engine/`)
- `SwitcherEngine.swift` (+ extensions in other files): the central object. Program/preview, transitions (`TransitionType`, `autoTransition`), overlays, render loop (`renderLoop`), MultiView hooks.
- Inputs: `Inputs.swift`, `InputModel.swift`, `CaptureInputs.swift` (cameras, screens), `SlideInputs.swift`, `ClockInput.swift`, `VirtualInput.swift`, `GuestCall*.swift`, `Titles.swift`, `Captions*.swift`.
- Compositing: `MetalMixer.swift`, `MultiView.swift`, `MultiLayout*.swift`, `ChromaKey.swift`, `LUT.swift`, `Upscaler.swift`, `BackgroundRemoval.swift`.
- Outputs: `Outputs.swift`, `OutputOrientation.swift`, `Replay*.swift`.
- Audio: `AudioMixer.swift` (strips, 8 bus routes, headphone monitor, one AVAudioEngine per output device), `AudioDSP.swift`, `AudioDeviceHub.swift`, `AudioChannels.swift`, `StereoResampler.swift`.
- Control: `ControlAPI.swift` (HTTP 8088 + TCP 8099, off by default), `APIFunctions.swift` (the function list, vMix-style, documented in `docs/FUNCTIONS.md`), `APIRules.swift` (access rules), `WebRemote.swift`, `MIDIControl.swift`, `Shortcuts.swift`, `Triggers.swift`, `Scheduler.swift`, `Rundown.swift`, `PTZ.swift`.
- Safety/monitoring: `Preflight.swift`, `SystemHealth.swift`, `HealthHistory.swift`, `DiskSpeed.swift`, `FocusGuard.swift`.
- `Localization.swift`: `L("한국어")` lookup in `Resources/en.json` (or `nl`, `fr`, `es`; English where one lacks a text).

### UI (`Sources/App/UI/`)
`ContentView.swift` (main window), `SwitcherPanels.swift` (panels), one file per sheet/window (`OutputsSheet`, `ReplayView`, `PTZPanel`, `MonitorView`, ...).

## Threads

- **Main**: all UI and `@Published`/observable state; user actions (switching, transitions). Must not block (UI stalls are measured).
- **Render thread** (`SwitcherEngine.renderLoop`, a `Thread` at the output frame rate): composes program/preview with Metal, runs transitions, feeds outputs. Shares state with the UI through `stateLock`. Missed deadlines are counted, not waited on.
- **Audio I/O**: per-output `AVAudioEngine` render callbacks read `RealtimeAudioRing`s; mixing happens off the main thread and writes into the rings.
- **C core threads**: per input decoder/release threads, per output thread, replay writer, NDI/OMT receive threads. They call back into Swift (`mc_video_cb`, `mc_audio_cb`, `mc_status_cb`) on their own threads.
- Others: `Network` queues for the control API, `DispatchQueue`s for background work (e.g. `HongMix.AudioOutputs`).

## Build and test

- `scripts/build-cli.sh [release|debug]` builds `build/cli/HongMix.app` (log `build/logs/cli-build.log`). Dependencies: Homebrew `ffmpeg srt pkgconf`; optional CEF (`scripts/fetch-cef.sh`), NDI/OMT (`scripts/fetch-omt.sh`), LGPL FFmpeg (`scripts/build-ffmpeg-lgpl.sh`). `scripts/make-dmg.sh` packages a release.
- `scripts/check-i18n.py`: every `L("...")` has an entry in `Resources/en.json`.
- `scripts/test-all.sh [--quick]`: everything that runs without the app or hardware: i18n, C tests (`tests/*_test.c`, ASan+UBSan), Swift logic tests (`tests/*/run.sh`, compile the pure `Sources/App/Engine/*.swift` files with a small `main.swift`), `scripts/test-core.sh` (decode/record/SRT loopback). Timing-sensitive tests are skipped when `CI=true`.
- `scripts/test-sanitizers.sh`: C core tests under ASan+UBSan and under TSan.
- Need the running app: `tests/soak`, `tests/stress`, `tests/*/app_test.py`, `scripts/smoke-test.sh`.
- CI: `.github/workflows/ci.yml` (i18n, build, tests, sanitizers); `build-dmg.yml` builds the release DMG.

## Where to put things

- New media protocol or codec work: C core, with a test in `tests/` that runs without a GUI.
- Pure logic (rules, parsing, layout math): its own Swift file with no UI imports and a `tests/<name>/run.sh`.
- New API function: `APIFunctions.swift` + `docs/FUNCTIONS.md` (+ Companion module if it needs an action).
- Settings live in `UserDefaults`; project files are versioned JSON and must stay backward compatible.
