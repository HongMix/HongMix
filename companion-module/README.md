# companion-module-hongmix-switcher

Bitfocus Companion module for HongMix. **Needs Companion 5.1 or later** (module SDK 2). For Companion 4: tag `v0.1-companion4`. Actions call the HongMix HTTP API (`/api/?Function=…`). Feedback and variables are pushed by HongMix 2.9.5+ over `ws://…:8088/api/ws` (whole state, then only what changed; automatic reconnect, polling while it is down). Older HongMix: `GET /companion.json`, polled every 250 ms.

- Actions: switching, overlays, recording/streaming, Video Cue, MultiLayouts, Talent Cue, Changes direct live / On take, ME 2, CCU, data sources, Virtual PTZ, Replay Delay, Live Captions, and "Any API function".
- Generated from HongMix's `docs/api/functions.json` (copied into `src/functions-data.js` by `npm run gen`): one action per API function (ids `api_<Name>`, typed fields; `safe: false` functions need a tick on the button), the "Input: a state field is on" feedback, and the variables read from `/api/state`.
- Version 0.9.1 (HongMix 3.0.9): words on the ready-made keys are never broken (INTERCOM, DIRECTORS, CAPTIONS), and intercom keys show OFFLINE instead of `$NA` while HongMix has no numbers. Fixed: the keys that open Macro Panel and Intercom did nothing. New keys open Clip Studio, Telestrator and Mac Link.
- Version 0.9.0 (HongMix 3.0.8: Telestrator functions, `ClipMarker` and `VideoCueReady`; 0.8.0 added the phone intercom and recording pause). Needs Companion 5.1 or later; buttons pressed in a real Companion 5.2, not yet by hand on a Stream Deck. If Companion runs on the same Mac as HongMix 3.0.2, use this version: with an older module, files outside the allowed folders do not open, and changing the stream server clears the saved stream key.
  - New: Replay Delay for channel A, B or both (actions, feedbacks, variables, presets); alerts for lost frames, stopped recordings and encoder load; Live Captions keys; Virtual PTZ speed and smooth; the variable `last_error` says why HongMix refused a button.
  - New: Macro Panel: the action "press a key" (page and key number; press, down / up, hold) and a preset page with key 1–32. The keys themselves are made in HongMix. From another computer, turn on "Allow Pressing from Other Devices" in the panel's menu first.
  - Fixed: the ready-made Video Cue keys and *PTZ Track* did nothing in Companion 5 (an option was missing). Keys you placed before are repaired when the module updates.
  - Fixed: ON TAKE / APPLY lights up, CAPTIONS CLEAR can be pressed, the Turn On Features presets send their feature, and *ME 2: Auto* runs the effect set on ME 2 (it was always a Fade).
- Version 0.6.2 (HongMix 3.0.1). Turn On Features: actions `FeaturesWindow`, `FeatureOn` and `FeatureOpen`, the feedbacks "Feature on" (green) and "Feature in use (locked)" (orange), and the preset page "Turn On Features" (one button per feature plus the window button). There is no New Project action: HongMix has no API for it, on purpose.
- Version 0.6.1 (HongMix 3.0.1). Written by Otium Visuals, maintained with the HongMix project.
- Presets are rebuilt from what HongMix has right now: inputs, cues, scenes and Talent messages. Repeating buttons are templates, so placed buttons stay linked (Companion 5.1) and pick up module updates; keep preset ids stable.
- GO shows a progress bar of the cue on air (`vc_progress`), the Talent timer a ring (`talent_progress`).
- Needs a HongMix build with `/companion.json` (HongMix PR #72).

Development: put this folder (not a symlink: Companion's Node permission model only reads inside the module folder) in Companion's developer modules folder. Run `npm test` for the tests (offline: state, patches, generated actions, the WebSocket client against a local fake server). After HongMix's API changes, `npm run gen` updates `src/functions-data.js`; a test fails while it is out of step.

## Install

This is the module for controlling HongMix from Companion: every HongMix function is an action, and feedback and variables are pushed live.

Until it is in Companion's public module list, install the package:

1. Download `hongmix-switcher-<version>.tgz` from the HongMix release, or build it yourself (Companion 5.1+, Node.js 22):

   ```bash
   npm install
   npm run package
   ```

2. In Companion › Modules › **Import module package**, choose the `.tgz`.
3. Add a **HongMix** connection. Set:
   - the HongMix Mac's IP (`127.0.0.1` on the same Mac)
   - port `8088`
   - the HTTP password, if one is set in HongMix
4. In HongMix, turn Remote Control on with **Devices on the network**. **Links only** does not allow Companion.
