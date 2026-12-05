# VDO.Ninja guest call-in for HongMix: research notes

Researched 2026-11-28. Every claim cites a primary source. Anything not confirmed in a primary source is marked **UNVERIFIED**.

## Sources and citation keys

| Key | Source (pinned revision) |
| --- | --- |
| `VN <file>:<line>` | VDO.Ninja app source, `develop` branch, commit `704aa88f` (2026-11-26): `https://github.com/steveseguin/vdo.ninja/blob/704aa88f5496c5877a414ee9d6d36f3d0e78ed2f/<file>#L<line>` |
| `GB <path>` | VDO.Ninja docs (GitBook source, `gitbook` branch, commit `0fba6995`, 2026-11-15): `https://github.com/steveseguin/vdo.ninja/blob/0fba69956fc18ad42be0b15a10e36f8e78052b60/<path>`. Published at `https://docs.vdo.ninja/<path without .md>`, though `VN llms.txt` warns that published URLs can differ from file names. |
| `SDK <path>` | VDO.Ninja SDK repo `steveseguin/ninjasdk`, commit `c0f32658` (2026-11-08): `https://github.com/steveseguin/ninjasdk/blob/c0f326583b96de8278f8ce0d60f2898af7945cd8/<path>`. Published at https://sdk.vdo.ninja (`SDK CNAME`). npm package `@vdoninja/sdk` 1.6.2 (`SDK package.json`). |
| `CN <path>` | Companion-Ninja repo (`steveseguin/Companion-Ninja`, default branch, fetched 2026-11-28), which holds the remote-API relay server |
| `HM <path>:<line>` | This repo (HongMix) |

Live pages I fetched directly: https://docs.vdo.ninja/advanced-settings/api-and-midi-parameters/api/api-reference and https://sdk.vdo.ninja/docs/guides.html. Both match the repo files above.

---

## Summary

- **Each live guest maps cleanly to one HongMix Browser input.** Give each guest a publish-only invite with a unique `&push` ID. Load a solo view link (`?room=R&view=ID&solo&cleanoutput`) into one Browser input per guest. This is the documented vMix/OBS "isolated feeds" recipe (`GB guides/large-production-rooms-with-isolated-guest-feeds.md` L10-56). HongMix's CEF input already delivers page video as IOSurface frames and page audio as 48 kHz float PCM into the mixer (`HM Sources/Core/mc_web.mm:221-233`). Autoplay without a user gesture is already enabled (`mc_web.mm:136`).
- **VDO.Ninja has no single "green room" feature.** The documented options are:
  - a lobby room plus director **transfer** (`forward`) to the live room;
  - **`&queue` / `&hold` / `&screen` / `&holdwithvideo`** to hold guests until the director activates them;
  - `&requireapproval` as an approval gate.

  All are in `GB guides/green-room-and-guest-approval-options.md` L9-16.
- **Remote control works only through a director page HongMix keeps open.** Neither the remote API nor the iframe API is a server API. Both drive an open VDO.Ninja page. The director page must run somewhere (for example a hidden CEF browser in HongMix) with `&director=ROOM&api=KEY`, and commands are relayed to it (`VN lib.js:74426-74515`, `VN lib.js:75295-75337`). Director ownership is first come, first served (`GB getting-started/rooms/transfer-rooms.md` L15). `&maindirectorpassword` exists to avoid lock-out (`GB advanced-settings/director-parameters/and-maindirectorpassword.md` L21).
- **The remote API does more than the docs say.** In source, the director-side actions include:
  - `forward` (transfer), `addScene`/`setScene`, `mic`, `video`/`camera`, `hangup`, `volume`;
  - `sendChat`, `sendDirectorChat` (overlay), `sendPinnedDirectorChat`;
  - `soloChat`/`soloChatBidirectional` (private talkback);
  - `activateQueuedGuest`, `getGuestList`, `getDetails`, and more (`VN lib.js:73841-74515`, `VN lib.js:74547-75251`).

  The page also **pushes events** (`{"update":{streamID,action,value}}`), such as `chat`, `details`, `streamAdded`, `hangup`, `newViewConnection` and `obs-state` (`VN lib.js:73663-73689`). The published API reference only documents request/response (`GB advanced-settings/api-and-midi-parameters/api/api-reference.md` L201-207).
- **There is no built-in "ready / not ready" state.** The closest built-in signals are:
  - **raise hand**: the `&hands` button on the guest link (`GB source-settings/and-hands.md`). The director's `getDetails` shows it per guest as `others["hand-raised"]` (`VN lib.js:23974-23980`).
  - **queued / not activated**: `others["remove-queue"]` (`VN lib.js:23967-23972`).
  - **incoming chat events**, which carry the sender's `streamID` (`VN lib.js:59530-59553`, `VN lib.js:59640`).

  HongMix would own the actual ready flag.
- **An event channel can stay off the public API server.** The VDO.Ninja director page can be wrapped in an `<iframe>` served by HongMix's local web server. The iframe API gives the same `action/target/value` commands plus a much richer event set over `postMessage` (`GB guides/iframe-api-documentation/iframe-api-for-directors.md` L9-37; the event list is in `VN lib.js` `pokeIframeAPI(...)` calls). With no `wss://api.vdo.ninja` hop, the wrapper can hand events to Swift through HongMix's existing document-title channel or same-origin HTTP. Feasibility in CEF is **UNVERIFIED**.
- **There is a native Swift SDK, but it only covers transport.** `ninjasdk/swift` (MPL-2.0, macOS 11+, Google WebRTC via `stasel/WebRTC`) can view VDO.Ninja streams natively and exchange data-channel messages (`SDK swift/README.md` L1-93, `SDK swift/Package.swift`). It does not implement the VDO.Ninja director UI or features: chat, scenes, queue, mute. Its signaling protocol has a `migrate` (transfer) request, but the SDK has no method for it (`SDK vdoninja-sdk.js:166-176`).
- **Licences:**
  - The VDO.Ninja app is **AGPL-3.0-only** (`VN LICENCE.md` L5).
  - The SDK core (JS + Swift) is **MPL-2.0**, file-level copyleft (`SDK LICENSING.md` L5-15).
  - HongMix is MIT (`HM LICENSE`).
  - Loading the hosted vdo.ninja page in a browser input does not mean HongMix ships AGPL code. Bundling or modifying VDO.Ninja would. Licences grant no right to the hosted signaling, TURN or API service (`VN LICENCE.md` L17).
- **The public servers are free and best-effort.** The service is "AS IS" and "AS AVAILABLE" and may be rate-limited or blocked (`GB help/privacy-and-security-details/vdo.ninja-terms-of-service.md` L61, L71-73). The web app, the handshake (signaling) server, TURN and the API relay can all be self-hosted (`VN install.md` L3, L105-116; `VN turnserver.md`; `CN server/readme.md`). Media is peer-to-peer, so each extra viewer of a guest adds load to that guest's upload (`GB getting-started/rooms/README.md` L85).

---

## How each wanted feature maps to VDO.Ninja

| Wanted feature | Mechanism | Source |
| --- | --- | --- |
| HongMix creates **room / guest / director links** | Links are plain URLs. No server-side room creation exists: a room exists once someone joins it, and the first director to join claims it. Guest: `?room=R&push=ID&label=Name` (+ `&view` with no value for publish-only). Director: `?director=R`. Co-director: `?director=R&codirector=PW`. Password `&password=` (1-49 alphanumeric characters, case sensitive), can go in the `#` fragment to keep it out of server logs. | `GB guides/large-production-rooms-with-isolated-guest-feeds.md` L10-56; `GB director-settings/codirector.md` L28-38; `GB advanced-settings/setup-parameters/and-password.md` L19-55; `GB getting-started/rooms/transfer-rooms.md` L15 |
| **Green room** where guests wait | (a) Lobby room + transfer: guest `?room=Lobby`, lobby director `?director=Lobby&rooms=Live`. (b) `&queue` on director + guest links (wait list, "higher-scale screening-room model"). (c) `&hold` (guest sees a wait message, director sees only the control box), `&holdwithvideo` (director can preview the guest), `&screen` (guest sees and hears the director). | `GB guides/green-room-and-guest-approval-options.md` L18-77; `GB general-settings/queue.md` L11-61; `GB advanced-settings/guest-queuing-parameters/and-hold-alpha.md` L15-27 |
| Move guest **green room → live** | Remote API / iframe action `forward` (alias `transfer`): `target` = slot or stream ID, `value` = destination room. Queued guests: `activateQueuedGuest` (source only, not in the docs). | `GB …/api/api-reference.md` L169; `VN lib.js:73852-73877` |
| **Moderators with webcam** | Co-director links (`&codirector=PW`) share most director tools. The director can also be a performer via `&showdirector`. Moderators can also be plain room guests. | `GB director-settings/codirector.md` L28-45; `GB getting-started/rooms/README.md` L55 |
| **Chat / messages to guests** | `sendChat` (target guest → private chat message), `sendDirectorChat` (full-screen overlay, expires), `sendPinnedDirectorChat` (overlay stays until replaced). Without a target, `sendChat` goes to everyone. Private audio talkback: `soloChat` / `soloChatBidirectional`. | `GB …/api/api-reference.md` L103, L175-180; `VN lib.js:74062-74081`; `VN lib.js:73926-73966` |
| Chat **from guests** to HongMix | Director page with `&api` emits `{"update":{"action":"chat","value":{time,msg,label,type:"recv",UUID,streamID}}}` per received chat. With the iframe API, the event is `{chat: data}` to the parent. | `VN lib.js:59530-59553`, `VN lib.js:59629-59640` |
| Per-guest **ready / not ready** | Nothing built in. Possible carriers: raise hand (`&hands`) read from `getDetails` → `others["hand-raised"]`; queue state `others["remove-queue"]`; chat keyword; custom data via the SDK or the iframe `sendData`. See [Chat & ready status](#chat--ready-status). | `GB source-settings/and-hands.md` L15-26; `VN lib.js:23955-24003` |
| Each live guest = **clean video + audio input** | One Browser input per guest loading `?room=R&view=ID&solo&cleanoutput` (+ password). `&solo` = viewer only, no publishing; the director can't apply layouts to it. | `GB advanced-settings/mixer-scene-parameters/and-solo.md` L11-16; `GB advanced-settings/design-parameters/cleanoutput.md` L15-21 |
| Guest list / state | `getGuestList` → `{"1":{streamID,label},…}`. `getDetails` → per stream: label, muted, videoMuted, scenes, activeSpeaker, tally, slot, `others` (button states incl. hand-raised, queue). | `VN lib.js:24147-24168`; `VN lib.js:23831-24010` |
| Mute / hang up guest | `mic`, `video`/`camera`, `speaker`, `display`, `hangup`, `volume`, `muteScene` with a target | `VN lib.js:73901-74087`; `GB …/api/api-reference.md` L169-182 |

---

## Remote API details

### Endpoint and transport

- WebSocket: connect to `wss://api.vdo.ninja:443`, then send `{"join": "<apiKey>"}` (`GB …/api/api-reference.md` L67-69; same default in `VN webrtc.js:898`).
- HTTP GET forms (`GB …/api/api-reference.md` L51-59). Any field can be the string `null`; double slashes break the request (per the live page):
  - `https://api.vdo.ninja/{apiKey}/{action}/{target}/{value}`
  - `https://api.vdo.ninja/{apiKey}/{action}/{value}`
  - `https://api.vdo.ninja/{apiKey}/{action}`
- The controlled page opts in with `&api=KEY` (alias `&osc`, which is not real OSC) (`GB general-settings/api.md` L13-27; `VN main.js:7153-7156`). Possession of the key grants control. It is "not an account API key or a read-only subscription" (`SDK docs/remote-control.md` L63).
- The page can point at another relay with `&apiserver=wss://…` (`VN main.js:7090-7092`).
- `&postapi=<urlencoded https URL>` makes the page POST the same `{"update":…}` events to your own HTTPS endpoint. The docs say it needs HTTPS + CORS (`GB advanced-settings/api-and-midi-parameters/and-postapi.md` L17-26; `VN lib.js:73634-73660`).
- The relay socket "will timeout every minute or so", so you must reconnect and re-join (`GB …/api/api-reference.md` L83). The API is labelled DRAFT and "may/will undergo change" (`GB …/api/api-reference.md` L87).

### What the relay is

The public relay's published source (`CN server/oscninja.js`, about 336 lines) is a dumb broadcaster:

- WebSocket clients `join` a key, and every message is forwarded to all other clients with the same key (L264-333).
- HTTP GET requests are turned into `{action,target,value,get:pid}` and wait up to 5 s for a `callback` with that `get` id (L224-262).
- The live API page says HTTP callbacks time out after 1 s (`GB …/api/api-reference.md` L201). The 5 s in the source suggests the deployed relay differs from the published one. Which one is deployed is **UNVERIFIED**.
- Upstream does not support self-hosting it: "You're on your own" (`CN server/readme.md`). The repo has no licence file (GitHub licence API returned 404), so its licence is **UNVERIFIED**.

### Request format (page side)

Incoming messages are parsed in `oscClient()` (`VN lib.js:74486-74513`) and dispatched by `processMessage()` (`VN lib.js:75295-75337`):

- With `target` (not null) → `targetGuest(target, action, value, value2)` (director actions, `VN lib.js:73841`). A numeric target below 100 is treated as a 1-based slot; otherwise it is a stream ID (`VN lib.js:73842-73848`).
- Without `target` → `Commands[action](value, value2)` (self actions, `VN lib.js:74547`).
- String `"true"`/`"false"` values are coerced to booleans (`VN lib.js:75303-75307`).
- The reply is `{"callback": {...originalRequest, result: <return value>}}`. Custom fields such as `cid`/`cib` are echoed for correlation (`VN lib.js:74507-74513`; `GB …/api/api-reference.md` L207). On error with `cib`: `{action,error:true,result:false,message,cib}` (`VN lib.js:75328-75337`).

### Actions found in source

**Director, guest-targeted** (`targetGuest`, `VN lib.js:73841-74515`):

- Queue and transfer: `activateQueuedGuest`/`removeQueue`/`removeQueuedGuest`; `forward`/`transfer` (value = room; `directMigrate`).
- Scenes: `addScene`/`setScene` (value = scene, value2 = explicit bool); `muteScene`.
- Mute and hang-up: `mic`/`audio`; `video`/`camera`; `speaker`; `display`; `hangup`.
- Talkback and groups: `soloChat`/`soloTalk`; `soloChatBidirectional`; `group`.
- Highlight and chat: `soloVideo`; `sendChat`; `sendDirectorChat`; `sendPinnedDirectorChat`.
- Audio and order: `pgm`/`channel`; `volume`; `setslot`; `mixorder`.
- Resolution: `requestResolution`, `setWidth`, `setHeight`, `setAspectRatio`, `requestAspectRatio`.
- Room timer: `startRoomTimer`, `pauseRoomTimer`, `stopRoomTimer`.
- Camera: `getCameraSettings`, `setCameraConstraint`, `setBackgroundImage`, `setVideoEffect`, `setVideoEffectAmount`, `setCameraDevice`.
- Refresh: `refreshVideo`, `refreshConnection`, `refreshAll`, `forceKeyframe`.
- PTZ and orientation: `ptzZoom`, `ptzPan`, `ptzTilt`, `ptzFocus`, `ptzAutofocus`, `mirror`, `rotate`.
- Layout: `layout`.

**Self / page-level** (`setupCommands`, `VN lib.js:74547-75251`):

- Hand, screen share and chat: `raisehand`, `togglehand`, `togglescreenshare`, `chat`.
- Local devices: `speaker`, `mic`, `camera`, `video`, `muteAllGuests` (director).
- Connection: `hangup`, `bitrate`, `reload`, `volume`, `forceKeyframe`, `panning`, `record`.
- Info and stats: `requestStats`, `getDetails`, `getStats`, `getGuestList`.
- Groups: `group`, `joinGroup`, `leaveGroup`, `viewGroup`, `joinViewGroup`, `leaveViewGroup`.
- Chat: `sendChat`, `sendChatMessage`, `showChatOverlay`.
- Room timer: `startRoomTimer`, `pauseRoomTimer`, `stopRoomTimer`.
- Tally and slides: `tallylight`, `prevSlide`, `nextSlide`.
- Camera: `zoom`, `focus`, `pan`, `tilt`, `exposure`.
- Highlight and speaker: `soloVideo`/`highlight`, `activeSpeaker`.
- Buffer and layout: `setBufferDelay`, `layout`.
- Video size: `width`, `height`, `aspectRatio`, `videoConstraint`.

The documented subset is in `GB …/api/api-reference.md` L94-182.

### Events (unsolicited)

`pokeAPI(action, data, streamID)` sends `{"update":{"streamID":…,"action":…,"value":…}}` over the API socket. If `&postapi` is set, it also POSTs the same body (`VN lib.js:73663-73689`). Messages are queued (max 20) while the socket is down (`VN lib.js:73683-73688`). On connect the page sends `details` (full `getDetailedState()`) and a tally snapshot (`VN lib.js:74466-74479`).

Event names found in source (`grep -oh 'pokeAPI("…"' *.js`):

- `details`
- `director`, `codirector`
- `directorMuted`, `directorVideoHide`
- `chat`
- `streamAdded`
- `newViewConnection`, `endViewConnection`
- `hangup`
- `muted`, `videoMuted`, `speakerMuted`
- `remoteMuted`, `remoteVideoMuted`
- `sceneMuted`, `sceneMuteStatus`, `remoteSceneMuted`, `remoteSceneMuteStatus`
- `positionChange`
- `obs-state` (tally)
- `seeding`
- `tip`

The payload of each event beyond `chat` (`VN lib.js:59538-59553`) and `details` is **UNVERIFIED** in detail. Read the call sites before relying on them.

The doc example `GB advanced-settings/api-and-midi-parameters/api/client-node-event-example.md` (L76-95) matches on `message.action === 'guest-connected'` / `'push-connection'`. Those are **iframe API** event names (`pokeIframeAPI`, `VN lib.js` `pokeIframeAPI("guest-connected"…)`), not WSS `update` names. The doc example and the source disagree. Trust the source.

The AI-generated reference mentions an SSE endpoint `https://api.vdo.ninja/sse/KEY` (`GB …/api/api-reference-ai-generated.md` L67-74). The published relay source has no SSE route (`CN server/oscninja.js`), so it is **UNVERIFIED**.

### Examples

```jsonc
// HongMix → relay (WebSocket), after {"join":"KEY"}
{"action":"getDetails","cib":"d1"}
{"action":"forward","target":"guest_ab12","value":"LiveRoom","cib":"t1"}
{"action":"sendDirectorChat","target":"guest_ab12","value":"You're on in 30 seconds","cib":"c1"}
{"action":"mic","target":"2","value":false}
// page → HongMix
{"callback":{"action":"forward","target":"guest_ab12","value":"LiveRoom","cib":"t1","result":true}}
{"update":{"streamID":"guest_ab12","action":"chat","value":{"time":1764300000000,"msg":"ready","label":"Anna","type":"recv","UUID":"…","streamID":"guest_ab12"}}}
```

```text
GET https://api.vdo.ninja/KEY/sendChat/guest_ab12/Hello      → "true" | "false" | "timeout" | "failed"
```

---

## Clean guest view URL recipe for a browser input

```text
https://vdo.ninja/?room=ROOM&view=GUESTID&solo&cleanoutput&password=PW
   [&proaudio]          higher inbound audio bitrate; guest link needs it too for stereo
   [&samplerate=48000]  playback rate; HongMix CEF already asks for 48 kHz
```

- `&view=ID&solo&room=R`: view only that stream, never publish. Layouts are not applied (`GB …/mixer-scene-parameters/and-solo.md` L11-16; `GB advanced-settings/view-parameters/view.md` L37-38).
- `&cleanoutput` (`&clean`) hides UI and pop-ups. In v26.4+ it also blocks the right-click menu; `&cleanish` keeps it (`GB …/design-parameters/cleanoutput.md` L15-21).
- Keep the push/view pair fixed. The input then reconnects to the same guest after a refresh (`GB guides/large-production-rooms-with-isolated-guest-feeds.md` L56). Don't use one push ID on two devices (L40).
- Guest invite for contribution-only: `?room=R&push=ID&label=Name&view` (bare `&view` means receive nothing). Use `&directoronly` if the guest should see and hear the directors only. Use `&broadcast` for director video plus guest audio (L10-26, L62-80).
- **Audio:**
  - Opus is always 48 kHz (`GB advanced-settings/audio-parameters/and-outboundsamplerate.md` L34-36).
  - `&samplerate` changes only playback rate, mainly a fix for clicking (`GB advanced-settings/view-parameters/and-samplerate.md` L23-27).
  - Default inbound audio bitrate is 32 kbps. `&proaudio`/`&stereo` raises it to 256 kbps and turns off AEC, denoise and AGC on the sender. For stereo it must be on both the guest and the view link (`GB advanced-settings/audio-parameters/and-proaudio.md` L24-50; `GB general-settings/stereo.md` L53-59).
  - Do not use `&noaudio` on the guest input: it disables playback (`GB advanced-settings/view-parameters/noaudio.md` L16).
- **HongMix side:**
  - The CEF input uses `autoplay-policy=no-user-gesture-required` and `disable-audio-output`. Page audio goes only through `CefAudioHandler` → mixer, stereo, 48 kHz, 480-frame buffers (`HM Sources/Core/mc_web.mm:136-144`, `mc_web.mm:221-233`).
  - JS can be injected with `mc_web_eval_js` (`mc_web.mm:441-446`).
  - A JS→Swift return path already exists through `document.title` (`OnTitleChange` → status callback, `mc_web.mm:269-271`). `BrowserInput.evalJS` uses it (`HM Sources/App/Engine/CaptureInputs.swift:753-765`), and it is exposed as API function `BrowserEvalJS` (`HM Sources/App/Engine/APIFunctions.swift:347-349`).
  - URL parameters are just part of the URL passed to `mc_web_open` / `BrowserNavigate`.
- **Load:** every viewer adds an upload stream on the guest. Pulling more than one HD feed per guest is "not advisable" (`GB getting-started/rooms/README.md` L85). So use one HongMix input per guest. A HongMix director page and preview also connect to the guest. Use a low-bitrate director preview.
- **Tally to the guest (UNVERIFIED that it works in CEF):** VDO.Ninja's on-air tally is driven by the viewer's OBS state (`window.obsstudio`) and scene visibility (`VN lib.js:4990-5040`, `VN lib.js:4110-4130`). CEF has no `obsstudio` object. Whether a solo view in HongMix lights the guest's tally, or whether HongMix could fake it, is untested. The `tallylight` API command only overrides the tally on the page it runs on (`VN lib.js:74850-74868`, `VN lib.js:4990-5015`), so it would have to run on the guest's own page.

---

## Green room / transfer

- **Lobby + transfer.**
  - Links: guest `?room=Lobby`, lobby director `?director=Lobby&rooms=Live`, live director `?director=Live` (`GB guides/green-room-and-guest-approval-options.md` L18-38).
  - Both rooms must use the same password.
  - After transfer, the destination director owns the guest.
  - If the guest refreshes or disconnects, they go back to the lobby, unless "Allow the guest to rejoin the transfer room" or "Change URL" was used (then the guest can see the room name) (same file L32-37; `GB getting-started/rooms/transfer-rooms.md` L13-37).
  - Destination `&requireapproval` → the guest waits pending. A full `&roomcap` → the transfer is rejected (`transfer-rooms.md` L21-27).
  - `&queuetransfer` makes transferred guests arrive queued. `&broadcasttransfer` makes them arrive in broadcast mode (`green-room-…` L46-48).
- **Queue / hold.** `&queue` on both director and guest links gives a wait list that "reduces the number of active connections the director has to carry". With `&queue` on the guest link only, the guest connects to the director but is held until **Activate Guest**. Since v24, base `&queue` hides the director from the guest; `&screen` restores see/hear-the-director (`GB general-settings/queue.md` L11-61).
- **API.** `forward` transfers. `activateQueuedGuest` activates (source only). Transfer also counts as activation for hold modes (`GB general-settings/queue.md` L61).
- **Design implication for HongMix.** If HongMix runs one director page per room, it must hold the director claim for both Lobby and Live. Each is a separate page or tab, since director ownership is first come, first served. A single room with `&hold`/`&holdwithvideo` plus `activateQueuedGuest` needs only one director page. In that variant the "green room" is just the held state. Whether the director can still message a held guest is **UNVERIFIED**.

---

## Chat & ready status

**Built-in "ready" signal: none.** What exists:

| Carrier | How HongMix reads it | Notes / source |
| --- | --- | --- |
| Raise hand (`&hands` on guest link) | Poll `getDetails` on the director page → `streamList[sid].others["hand-raised"]` true/false. Iframe API: event `hand` is emitted on the **guest's** page only. | The guest presses the button and the director gets a notification. "It will do nothing if the room does not have a director in it." The director can dismiss it (`GB source-settings/and-hands.md` L15-26; `VN lib.js:23955-24003`; `VN lib.js:23260-23290`) |
| Queue / held state | `others["remove-queue"]` true while waiting | `VN lib.js:23967-23972` |
| Chat keyword (e.g. guest types "ready") | `update` event `chat` with `streamID`, or iframe `{chat:…}` | Free-text, so fragile. `VN lib.js:59530-59640` |
| Director → guest message | `sendDirectorChat` / `sendPinnedDirectorChat` (overlay on the guest screen) | Good for "stand by" / "you're live" cues (`GB …/api/api-reference.md` L179-180) |
| Label | Guest's `&label` shows in `getGuestList`/`getDetails`. A label change emits iframe event `remote-label-changed`. | Overloading the label as a status is a hack (`GB general-settings/label.md`) |
| Custom data | Iframe API `sendData` / `dataReceived` between pages (`GB guides/iframe-api-documentation/generic-p2p-data-transmission-guide.md` L7-94), or SDK `sendData` / `request` (`SDK swift/README.md` L83-85) | Needs your own code on **both** ends, so the guest page would have to be a custom wrapper, not a plain vdo.ninja link |

**Practical option:** HongMix keeps the ready/not-ready state itself (operator toggles), seeded from hand-raise and queue state polled via `getDetails`. Cues go to guests with `sendPinnedDirectorChat`.

---

## SDK option vs URL + API option

| | A. URL links + director page + remote API / iframe API | B. Native Swift SDK (`ninjasdk/swift`) |
| --- | --- | --- |
| Guest side | Plain vdo.ninja links in the guest's browser (full UI, device picker, chat) | The guest still uses vdo.ninja in a browser. SDK peers interoperate with browsers running VDO.Ninja (`SDK swift/README.md` L16-17) |
| Receiving media | CEF Browser input per guest (already built) | `view(streamId)` → `RTCVideoTrack`/audio track events (`SDK swift/README.md` L58-61, L82). HongMix would need to pull frames and PCM out of WebRTC itself. Audio sink is **UNVERIFIED**. |
| Director features (transfer, queue, chat, scenes, mute) | All available through the director page | Not implemented. The protocol knows `joinroom` + `claim` and `migrate` (`SDK vdoninja-sdk.js:150-176`). Swift exposes `joinRoom(claim:)` and a `.transferred` event but no migrate call (`SDK swift/Sources/VDONinja/VDONinja.swift:330-361`, `VDONinjaCore/Events.swift:7`). Chat and director commands are VDO.Ninja-app messages the SDK doesn't speak. Data from the SDK reaches a VDO.Ninja page only as generic `pipe` data, forwarded to an embedding app (`SDK swift/README.md` L5; `SDK docs/data-messaging.md` L3). |
| Events | WSS `update` events (limited set), or the rich iframe `postMessage` set | SDK events (`listing`, `track`, `dataReceived`, …) |
| Dependencies | Public signaling + vdo.ninja web app; API relay only if using `&api` | Public signaling (or self-hosted), Google WebRTC binary (`stasel/WebRTC` ≥137) |
| Licence | Nothing linked into HongMix if using the hosted page | MPL-2.0 source files linked into the app (OK in a larger MIT/closed work if MPL file sources are made available; `SDK LICENSE` §3.3, L185-191) |
| Effort | Low (URL builder + one hidden director browser + JSON relay) | High (WebRTC media pipeline into the mixer + reimplementing director logic) |

**Hybrid worth testing:** HongMix serves a small local wrapper page (from its existing web server, `HM Sources/App/Engine/WebRemote*.swift`) that iframes `https://vdo.ninja/?director=ROOM&cleanoutput…`. The wrapper uses the iframe API for commands and events. It forwards events to Swift via same-origin HTTP to the local server, or via the title channel. This avoids `api.vdo.ninja`. **UNVERIFIED:**

- that the iframe director works inside HongMix's CEF;
- that cross-origin `postMessage` and `allow="camera;microphone;autoplay"` behave there.

`mc_web.mm` has no `CefPermissionHandler` and no media-stream switch (`mc_web.mm:134-145`), so camera/mic access for a moderator webcam *inside* CEF is likely denied by default (**UNVERIFIED**). Moderators should use a normal browser.

Alternative to keep `&api` but drop the public relay: HongMix implements the tiny relay protocol (`join` + broadcast, `CN server/oscninja.js` L264-333) on localhost and passes `&apiserver=ws://127.0.0.1:PORT`. A secure-context page reaching `ws://127.0.0.1` may hit mixed-content or Private Network Access rules in Chromium (**UNVERIFIED**). HongMix's web server currently has no WebSocket support (no WebSocket code found in `WebRemote.swift`; **UNVERIFIED** beyond that grep).

---

## Licence

- **VDO.Ninja app:**
  - `AGPL-3.0-only`, no "or later" (`VN LICENCE.md` L5).
  - If you modify it and let users interact with it over a network, AGPL §13 requires offering the source (`VN LICENCE.md` L7; `VN LICENSE` L540-543).
  - `examples/` is MIT (`VN LICENCE.md` L9).
  - No trademark rights are granted. No right to use the hosted signaling, STUN/TURN, relay or API is granted (`VN LICENCE.md` L13-17).
  - Commercial licensing only by written agreement with Steve Seguin (`VN LICENCE.md` L19).
  - Consequence for HongMix (MIT): pointing a browser input at the hosted page ships no AGPL code. Bundling or self-hosting a modified copy does. Whether an unmodified bundled copy counts as a separate "aggregate" is a legal question, **not settled here**.
- **SDK:**
  - Core JS (`vdoninja-sdk.js`), `.d.ts` and the native SDKs including `swift/` (`VDONinjaCore`, `VDONinja`) are MPL-2.0. MPL-2.0 is not marked "Incompatible With Secondary Licenses" (`SDK LICENSING.md` L5-15).
  - Node wrapper and WHIP/WHEP clients are MIT (`SDK LICENSING.md` L17-28).
  - The SDKs "contain no VDO.Ninja code" (`SDK LICENSING.md` L32).
  - WebRTC (Apple build by stasel) is BSD-3-Clause (`SDK swift/README.md` L19).
  - The same hosted-service disclaimer applies (`SDK LICENSING.md` L42).
- **Companion-Ninja relay:** no licence file found (**UNVERIFIED**). `steveseguin/websocket_server` (self-hosted signaling) is AGPL-3.0 (GitHub licence API).

---

## Practical limits

- **Public servers:**
  - The free hosted service is "AS IS" and "AS AVAILABLE", with no availability warranty. The operator may rate-limit, block or geofence (`GB help/privacy-and-security-details/vdo.ninja-terms-of-service.md` L61, L71-73).
  - Backup hosts: `rtc.ninja`, `invite.cam`, `backup.vdo.ninja` (`VN install.md` L18).
  - The SDK may only send WebRTC handshake data through the hosted signaling (`SDK swift/README.md` L107-110).
- **Self-hosting:**
  - The web app is static. Self-hosting it doesn't speed up video, because media is P2P (`VN install.md` L5-23; `VN llms.txt` L254).
  - Own handshake server: `steveseguin/websocket_server` (`VN install.md` L105-116).
  - Own TURN (coturn) guide: `VN turnserver.md`. A custom TURN can also be passed to the hosted app with `&turn=user;pass;turn:host:3478` (`VN install.md` L19).
  - Own API relay: `CN server/` ("on your own").
- **Room size:**
  - Chrome imposes a limit of about 128 peers, and decoding limits bite first. 30 people is possible with good hardware. Above 40, the docs advise another conferencing service (`GB getting-started/rooms/README.md` L25-31).
  - Use publish-only guests (`&view`) to avoid mesh load. Guest-to-guest preview is capped at 500 kbps total by default when a director or scene is connected (`GB guides/large-production-rooms-with-isolated-guest-feeds.md` L28-36).
  - `&roomcap` limits admissions (`GB general-settings/queue.md` L63-69).
- **Video bitrate:** a scene/solo viewer targets about 2500 kbps by default. Scene-1 inactive feeds idle at about 400 kbps (`GB advanced-settings/view-parameters/scene.md` L33).
- **Audio:** Opus at 48 kHz (`GB …/and-outboundsamplerate.md` L36). Inbound defaults to 32 kbps; `&proaudio` raises it to 256 kbps (`GB …/and-proaudio.md` L24, L50). HongMix CEF captures at 48 kHz stereo (`HM mc_web.mm:221-226`).
- **Meshcast:** an optional hosted server that redistributes a guest's stream to cut their upload (`GB getting-started/rooms/README.md` L69-71; `GB advanced-settings/meshcast-parameters/README.md`). This adds another third-party dependency. A self-hosted alternative is experimental (`VN llms.txt` L206).
- **Latency:** no figure found in primary docs (**UNVERIFIED**). `&buffer` exists as a viewer option (`GB advanced-settings/view-parameters/buffer.md`, not read in detail).

---

## Open questions / things the docs don't settle

1. **Director page inside CEF.** Can HongMix run the director page (or an iframe wrapper of it) headless in a CEF browser input and keep the director claim reliably? The director page also plays all guest audio, so that input must stay muted in the mixer.
2. **Mixed content and Private Network Access.** Can `https://vdo.ninja` in CEF reach a localhost WebSocket (`&apiserver=ws://127.0.0.1:…`) or POST to `http://127.0.0.1` (`&postapi`)? The docs say `&postapi` needs HTTPS + CORS.
3. **Which relay runs live.** Is the deployed `api.vdo.ninja` the same as `CN server/oscninja.js`? The HTTP timeout is 1 s in the docs vs 5 s in the source, and the SSE endpoint is claimed by the AI-generated doc only.
4. **WSS event payloads** for `streamAdded`, `hangup`, `newViewConnection`, `director`, etc. are undocumented. They need a live capture before a design depends on them.
5. **Messaging held guests.** Can the director chat with or message a guest in `&hold`/`&queue` before activation? Is `activateQueuedGuest` stable? It is source-only, not in the docs.
6. **Guest tally in HongMix.** Does a solo view in HongMix (no `window.obsstudio`) light the guest's tally? If not, can HongMix drive it (for example by injecting an `obsstudio` shim)?
7. **Moderator webcam in CEF.** A `CefPermissionHandler` / media switch would be needed (`mc_web.mm:134-145`). Or keep moderators in a normal browser.
8. **Swift SDK media pipeline.** Getting decoded frames and PCM from `stasel/WebRTC` into HongMix's mixer at 48 kHz has not been tested. Treat `RTCAudioTrack` sink access on macOS as unknown.
9. **Legal.** Licence implications of shipping an unmodified VDO.Ninja copy with HongMix (AGPL aggregate question) and of the Companion-Ninja relay (no licence file). Branding: HongMix can't present itself as VDO.Ninja (`VN LICENCE.md` L15).
10. **API drift.** The API is marked DRAFT (`GB …/api/api-reference.md` L87), and the source changes often (last commit 2026-11-26). Pin the tested version, e.g. `vdo.ninja/vNN/`. Whether versioned paths exist for every release is **UNVERIFIED**.
