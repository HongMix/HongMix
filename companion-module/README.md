# companion-module-hongmix-switcher

Bitfocus Companion module for HongMix. **Needs Companion 5.1+** (module SDK 2). For Companion 4: tag `v0.1-companion4`. Actions call the HongMix HTTP API (`/api/?Function=…`). Feedback and variables are pushed by HongMix 2.9.5+ over `ws://…:8088/api/ws` (whole state, then only what changed; automatic reconnect, polling while it is down). Older HongMix: `GET /companion.json`, polled every 250 ms.

- Actions: switching, overlays, recording/streaming, Video Cue, MultiLayouts, Talent Cue, Changes direct live / On take, ME 2, CCU, data sources, Virtual PTZ, and "Any API function".
- Generated from HongMix's `docs/api/functions.json` (copied into `src/functions-data.js` by `npm run gen`): one action per API function (ids `api_<Name>`, typed fields; `safe: false` functions need a tick on the button), the "Input: a state field is on" feedback, and the variables read from `/api/state`.
- Version 0.6.0 (HongMix 3.0.0). Written by Otium Visuals, maintained with the HongMix project.
- Presets are rebuilt from what HongMix has right now: inputs, cues, scenes and Talent messages. Repeating buttons are templates, so placed buttons stay linked (Companion 5.1) and pick up module updates; keep preset ids stable.
- GO shows a progress bar of the cue on air (`vc_progress`), the Talent timer a ring (`talent_progress`).
- Needs a HongMix build with `/companion.json` (HongMix PR #72).

Development: put this folder (not a symlink: Companion's Node permission model only reads inside the module folder) in Companion's developer modules folder. Run `npm test` for the tests (offline: state, patches, generated actions, the WebSocket client against a local fake server). After HongMix's API changes, `npm run gen` updates `src/functions-data.js`; a test fails while it is out of step.

## Local package install (not yet verified by the HongMix project)

The module is not yet in Companion's public module list. The existing vMix module remains the confirmed way to control HongMix.

To try the HongMix-specific module, use Companion 5.1+ and Node.js 22:

```bash
npm install
npm run package
```

Import the resulting `.tgz` with Companion › Modules › Import module package. Set the HongMix Mac's IP (`127.0.0.1` on the same Mac), port `8088`, and the HTTP password if one is configured. HongMix Remote Control must be on with **Devices on the network**; **Links only** does not allow Companion.

This packaging/import procedure has not yet been verified by the HongMix project. Do not remove this warning until it has been tested with a released Companion build.
