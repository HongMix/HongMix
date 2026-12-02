# companion-module-hongmix-switcher

Bitfocus Companion module for HongMix. **Needs Companion 5.1+** (module SDK 2). For Companion 4: tag `v0.1-companion4`. Actions call the HongMix HTTP API (`/api/?Function=…`); feedback and variables come from `GET /companion.json`, polled every 250 ms.

- Actions: switching, overlays, recording/streaming, Video Cue, MultiLayouts, Talent Cue, Changes direct live / On take, and "Any API function".
- Presets are rebuilt from what HongMix has right now: inputs, cues, scenes and Talent messages. Repeating buttons are templates, so placed buttons stay linked (Companion 5.1) and pick up module updates; keep preset ids stable.
- GO shows a progress bar of the cue on air (`vc_progress`), the Talent timer a ring (`talent_progress`).
- Needs a HongMix build with `/companion.json` (HongMix PR #72).

Development: put this folder (not a symlink: Companion's Node permission model only reads inside the module folder) in Companion's developer modules folder. Run `npm test` for the state tests.
