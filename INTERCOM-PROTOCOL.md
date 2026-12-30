# HongMix phone intercom: architecture and protocol (v1)

Numbers marked *expected* are estimates; the others were measured with the tests named beside them.

## 1. Architecture

```
 phone browser                         this Mac
┌───────────────┐   VDO.Ninja       ┌──────────────────────────┐  WebSocket   ┌─────────────────────────┐
│ intercom page │◄─ handshake ────► │ hub page (hidden         │  127.0.0.1   │ IntercomEngine (Swift)  │
│ (our HTML)    │                   │ Chromium, no picture)    │◄───────────► │ roster, rights, tally,  │
│               │◄═ WebRTC audio ══►│ one connection per phone │  JSON + PCM  │ calls, who hears whom   │
│               │   + data channel  │ mixes one sound per ear  │              │ Mac mic / earphones     │
└───────────────┘                   └──────────────────────────┘              └─────────────────────────┘
                                                                     ATEM (read only) ─┘ └─ TSL (receive)
```

| Part | File | Job |
|---|---|---|
| Rules | `Sources/App/Engine/IntercomLogic.swift` | seats, people, rights, talk/listen/call rules, messages. No I/O, unit-tested |
| Tally formats | `IntercomTallyLogic.swift` | ATEM and TSL bytes ↔ values. No I/O, unit-tested |
| Tally links | `IntercomTallyLinks.swift` | the ATEM and TSL sockets |
| Local server | `IntercomServer.swift` | 127.0.0.1 only: hub page, test copy of the phone page, WebSocket |
| Public address | `IntercomTunnel.swift` | a second, separate server with only the phone page, and the helper that makes the https address |
| Sound | `IntercomAudio.swift` | the director's microphone and earphones |
| Program picture | `IntercomPicture.swift` | stream packets reused, or one light encoder |
| Engine | `Intercom.swift` | ties it together, project data, API, demo crew |
| Window | `UI/IntercomWindow.swift`, `UI/IntercomSetup.swift` | Tools menu › Intercom |
| Hub page | `Resources/intercom-hub.html` | transport and mixing only, no decisions |
| Phone page | `Resources/intercom-phone.html` | one self-contained file |

**Why a hidden page on the Mac.** WebRTC (echo control, jitter buffer, Opus, NAT traversal) is already in the Chromium that HongMix carries; Remote Guests uses it the same way. No new binary is added.

**Why decisions are in Swift.** Rights and routing are checked in one place that can be unit-tested; a phone only asks.

### Where the phone page is served from
- Browsers give a microphone **only to https pages** (and `http://localhost`). The Mac has no public name or certificate, so it cannot serve phones itself.
- **Second way**, only when the fixed page below cannot be read or differs: a **temporary https address**: `IntercomTunnel.swift` starts the helper `cloudflared` ("quick tunnel", no account), and phones load the page through Cloudflare from this very Mac.
- **First way, the fixed page:** `https://hongmix.github.io/HongMix/phone/<first 16 characters of the page's SHA-256>/`, a plain copy of `Resources/intercom-phone.html` on GitHub Pages (`scripts/phone-page.sh`). It is used only when the bytes there equal the page inside the app. Everything secret is behind `#`, which browsers do not send. Every version of the page has its own folder, so folders that were published are never changed or removed. A new version's page goes online before the app.
- **What the helper can reach:** only `IntercomPageServer`, a listener of its own on 127.0.0.1 with a random port. It answers `GET /<path>` with the phone page, where `path` is 16 random characters that only invitations contain, and everything else with 404: no hub, no WebSocket, no API, no picture. Headers: the page's policy with `frame-ancestors 'none'`, no-store, no-referrer, nosniff, noindex. At most 64 connections, 8 KB per request, 5 s each. **At most 30 pages at once and 2 a second after that** (20 and one in 2.5 s for one sender, by the address Cloudflare names, an IPv6 one by its network; kept in memory only). A 404 costs no place in this queue, packed with gzip: nobody can fill the venue's upload. Whoever comes too fast gets a few words that ask again by themselves after 1.5–4.5 s; above 50 such answers a second they are empty. **Never point the helper at the hub's port.**
- **Order:** helper started → its address read from its output → a public name service is asked over https until the name exists (asking the Mac itself too early makes it, and phones on the same router, remember "does not exist") → the page is loaded once → only then link and QR are shown. Two name services (Cloudflare, Google) are asked in turn, each about once in 70 s, because they remember "does not exist" for 60 s as well. They learn the random name, nothing else. Measured: 10–65 s, in one evening over 6 minutes. **A registered address is never thrown away for being late**; after 15 min the window says so, offers another one, and the looking goes on.
- **New addresses are few:** Cloudflare refuses them for a while after several from one network ("status 429"). One helper and address stay while HongMix runs, also for a renewed link, a changed setting or a stopped intercom. At most 3 starts in 10 minutes over the whole run; after a 429 the next try comes after 5, 10, then 20 minutes, and the setup page says so. A name that is late is looked up for as long as it takes, never thrown away (one took 374 s on 2026-12-29).
- **Life:** begins when the Intercom window opens and ends with HongMix, also while the intercom is stopped, so links stay good. A small shell holds the helper on a pipe, so it also ends when HongMix crashes. If the helper ends by itself it is started again (2, 4, 8 … 300 s); the address is then another one and the setup window says so. Phones that are in are not affected: they never load the page again, not even to reconnect.
- The helper gets an empty home folder and an empty settings file (`--config`). Its path is always the one inside the app (`IntercomTunnel.program`); without it the setup window says so.
- **Own address:** whoever hosts the page themselves enters the address in the setup window (`intercomPageURL`, https only); then no helper runs.
- The invitation's secrets are after `#`, a part browsers do not send to any web server.
- Local tests: the Mac serves the same file at `http://localhost:<port>/phone.html` to browsers on this Mac only.

### Outside services
Quick tunnels take at most 200 requests at once, have no promised uptime and are meant for testing, says Cloudflare. A phone needs one request to come in and none after that.

| Service | Used for | If it is down |
|---|---|---|
| VDO.Ninja handshake server | phones and Mac find each other | people already connected go on talking; nobody new gets in, a phone that drops cannot return |
| VDO.Ninja public relay (TURN), list from `turnservers.vdo.ninja` | phones without a direct path | those phones cannot connect; phones with a direct path are not affected |
| Public STUN (Google, Cloudflare) | learning one's own public address | same network works; other networks need the relay |
| jsDelivr | the VDO.Ninja SDK file | page and hub cannot start; running ones go on |
| Cloudflare quick tunnel | loading the phone page (no promise of service) | nothing, unless the fixed page is down too; phones that are in go on and reconnect |
| GitHub Pages | loading the fixed page | links use the temporary address; with neither, nobody can open the page anew |

HongMix itself, Program, recordings and streams use none of these.

### Third-party script
`@vdoninja/sdk` 1.6.2, **MPL-2.0**, loaded from the CDN with a fixed version and an integrity hash: the same file Remote Guests already uses. Reason: VDO.Ninja does not allow direct use of its WebSocket ("Direct WebSocket API access is NOT APPROVED") and forbids other data through it. The SDK does the handshake; all of our own data goes over the peer-to-peer connection. Our code adds no other library.

## 2. Connections

1. The hub announces a data-only stream (`announce`), with a random 24-character name and password (`room`, `key` in the project).
2. The phone opens it (`view`, no media). The SDK gives an encrypted data channel.
3. Hub and phone prove themselves to each other (section 4).
4. The hub opens **our own** peer connection to that phone, signalled over the SDK channel: one audio track each way + the ordered data channel `hm`. Needed because each ear gets its own mix, and an iPhone page cannot change the volume of an audio element.
5. Lines of their own for the picture, so a slow picture cannot hold up talk: peer connections `v0`, `v1` … with one unordered data channel `hv` each. They are made together with the sound, so a newcomer sees a picture at once, and are silent while nobody looks. **One line on a short way, six when greeting → answer took over 150 ms:** a data channel may only have about ten packets on their way until the other end answers, so over a relay with 600 ms ping one line needed seconds for one full picture. Six start six times as wide.

ICE servers of 4 and 5 are those the SDK found (STUN + VDO.Ninja's TURN list).

### The fastest relay
The Mac asks every relay on VDO.Ninja's list, and those named in its SDK, for a place, twice each, and uses the quickest one plus the list's TLS one. It asks again every 30 minutes and when the Mac's network changes. No answer from any = the list as it is. The phone keeps only the TLS relay of its own list: one end with a relay is enough, and that end is the Mac. API state: `relayHost`, `relayMs`.
Measured 2026-12-30 from Seoul, phone on a real LTE modem, ping: 432 ms with the chosen relay (eastern US), 589-671 ms with the list's own (Germany).

### Direct ways through the router
On by default, off with the switch in the Intercom window (`intercomDirectOff`). The Mac asks its own router (UPnP, only the default gateway is answered to) to pass on the UDP ports of the intercom's connections. Each way has a lease of one hour, is renewed while used, and is closed with its connection, when the intercom stops and when HongMix quits. After a crash the lease ends it. Not possible: UPnP off, a second router or the provider's shared address in front. The relay is used then. API state: `direct` (`off`, `asking`, `open`, `silent`, `inside`), `directWays`, `directOpened`.
Measured the same way: ping 26-180 ms; Wi-Fi to LTE: tally back after 4.1 and 5.0 s (relay: 7.2 and 8.0 s).

### Direct or relayed
Read from the selected candidate pair every 2 s and shown on the phone and in the window with the ping:

| Value | Meaning | Shown |
|---|---|---|
| `local` | both ends are host candidates | 직접 연결 / Direct |
| `direct` | through the internet, no relay | 직접 연결 / Direct |
| `relay` | either end is a relay candidate | 중계 연결 / Relayed |

**Relay used:** VDO.Ninja's public TURN servers. They see encrypted media only (DTLS-SRTP). There is no promise of capacity. Without any relay: phones that have no direct path (many LTE networks, company Wi-Fi) stay on "연결 중 / Connecting" and say that this network needs a relay; the others work.

**Test switch, relay only (not a user setting):**
- phone: `&relay=1` in the link → `iceTransportPolicy: "relay"` on our connections and `forceTURN` in the SDK;
- app: API `TestIntercom` Value=`relay:on|off` (this Mac only) → the same in the hub, and new links carry `&relay=1`.
With either side on, no direct path is possible, so sound, tally, calls and reconnection can be checked over the relay from one network. The window must then say "중계 연결".

`TestIntercom` works only in a HongMix started with `HONGMIX_INTERCOM_TEST=1` in its environment, and only for a direct call from this Mac.

Offline test: `TestIntercom` Value=`lab:<ws address>` sends hub and links to a local handshake server and uses no STUN/TURN (`tests/intercom`).

### Reconnection
| Event | What happens |
|---|---|
| Wi-Fi ↔ LTE, phone network change | the phone starts again from step 2 at once, then after 1, 2, 4, 8, 15 s. Same device → same seat, no questions. Each try up to 0.5 s later by chance, so a crew that lost the same network does not ask the handshake server in one moment |
| no word from the Mac for 2.5 s (up to 5 s on slow lines), with no close and no error | the same. The phone shows "연결 끊김" at once, never the last tally; an open talk key comes back closed. On the Mac: microphone closed after 3 s, person marked lost after 8 s, place held 30 s, then "안 들어옴" |
| the page slept (screen locked) | the old tally is taken away until a new answer comes |
| phone screen off | page timers stop: the Mac shows "폰 화면 꺼짐" while the sound connection lives. The page asks for a wake lock so this does not happen by itself. Back on screen: checked at once |
| Mac network change | the SDK reconnects its handshake; phones notice missing pings and return |
| hub page stops | Swift restarts it after 15 s without a sign of life; phones return |
| handshake server gone | everything connected goes on |

Only the same device (its secret) gets the held place back; its old connection is dropped, so nobody is heard twice.

Measured with `tests/intercom/handover.mjs` (see there what it leaves out): real pages, real handshake server, two small relays on one Mac, one of them frozen (no real modem, no iOS). 2026-12-29:

| Ping over the relay | Rounds | Stuck | Noticed (middle) | Back with the present tally (middle / worst) | Sound (middle) |
|---|---|---|---|---|---|
| 40 ms | 5 | 0 | 2.9 s | 4.4 s / 4.5 s | 4.6 s |
| 80 ms | 20 | 0 | 2.7 s | 4.3 s / 5.6 s | 4.8 s |
| 600 ms | 5 | 0 | 4.0 s | 9.3 s / 10.6 s | 11.8 s |

Later the same day (each relay holds every packet this long; the ping is about twice that only when both ends use it):

| Held | Case | Back (messages, tally): middle / worst | Sound worst |
| --- | --- | --- | --- |
| 80 ms | 8 rounds, all cases | 4.6 s / 5.0 s | 5.4 s |
| 80 ms | 10 phones at once, 4 rounds | 4.2 s / 4.8 s | - |
| 150 ms | 6 × screen locked for 12 s | 3.4 s / 4.3 s | 5.0 s |
| 600 ms | 8 rounds, all cases | 8.8 s / 9.5 s | 12.0 s |

At 600 ms the 5 s goal is not met: finding each other, the encrypted channel and the proof need about 8 round trips.

## 3. Sound

- **The Mac mixes.** Each listener gets one sound: everyone they listen to, at their volumes, without themself (mix-minus). A phone sends and receives one stream whatever the number of people.
- Echo: phones use the browser's echo cancellation. The Mac's own microphone has none: earphones or a headset are needed, and the window says so.
- A phone's microphone track is switched off unless a talk key is on. The Mac's microphone frames are not sent unless a talk key is on.
- Program sound (off by default) is lowered to 25 % while someone speaks to that listener.
- The intercom never writes to a mixer input, bus, recording or stream: it reads the microphone through its own subscription, plays through its own output device, and only *reads* Program sound for phones that ask for it.
- Opus, mono, 48 kbit/s at most, silence is not sent (DTX).

*Expected* load: 2–4 % of one core per phone (Opus both ways + mixing), 5–10 % for the hub page. To be measured with `tests/intercom/phone_sim.md`.
*Expected* ear-to-ear delay: 100–200 ms direct, 150–350 ms relayed, plus 100–250 ms for Bluetooth earphones.

Limits: 16 phones (the window warns above 10, following VDO.Ninja's advice). Message ≤ 2 KB, 25 messages/s per phone (60 at once), one greeting and nothing else before it is let in; whoever goes 100 messages beyond that is disconnected. Names and roles 16 characters.

## 4. Security

Invitation: `<page>#r=<room>&k=<key>&s=<seat id|open|dir>&t=<secret>`. `<page>` is `https://<temporary address>/<path>`. `path` belongs to the project like room and key and is new after "모든 링크 새로 만들기"; the helper and its address stay. An own page address from the setup is used exactly as entered: HongMix adds no path and cannot change it, so renewing works through room, key and secrets only.

- `room`, `key`: 24 random characters each. Without them the stream cannot be found or opened.
- Each seat has its own secret; the "anyone" link has another one. "새로 만들기" replaces a secret: the old link is dead and whoever came in with it is disconnected (the window asks first). `room` and `key` stay the same, so someone with the old link can still knock (never hear, talk or see anything). Only "모든 링크 새로 만들기" closes that too; the window says so.
- The secret is never sent. Both sides prove it with HMAC-SHA256 over two fresh random numbers, so a recorded exchange is worthless. **Both proofs also contain the DTLS certificates of the two ends as each side sees them**: someone in between (the handshake server, too) has other certificates and fails. Descriptions the SDK did not get sealed, and its fallback channel, are ignored.
- **Director rights come only from the seat's link.** A phone cannot claim them. They stay with that session when a director takes another number. The open link gives camera rights only and cannot take a director seat.
- **Addresses:** before the proof a phone gets no address of the Mac in its own network (host candidates are left out, related addresses blanked), only public and relay ones. The sound and picture connections come after the proof and have them all, so the same network still means the direct way. Limit: a device in that very network can see where packets come from.
- **How a phone is connected is measured by the hub page**, not told by the phone.
- At most 40 connections that were asked for but never came about; the oldest is closed for a newcomer.
- Everything a phone sends is checked on the Mac: type, length, rights. Unknown or broken messages are ignored. A phone that has not proved itself within 5 s is dropped, at most 40 such at a time (the oldest leaves); without a number for 2 minutes: out. Cameras can take 14 of the 16 places, so directors always find room.
- A phone that was hung up stays out (by the random id its browser keeps) until allowed again. Another browser has another id: so the window offers to renew the link as well. A camera cannot take a name that looks like the director's.
- "모든 링크 새로 만들기" changes room, key and every secret.
- Opening a talk key through the API from another computer needs the API password.
- **Nothing on air can be controlled from a phone**: no message exists for it. Changing one's number or role while that number is on air needs a yes at the Mac or on a director's phone.
- The local server listens on 127.0.0.1 only and needs a random path. Its phone page contains no secrets.

| | Camera person | Director |
|---|---|---|
| talk / call | directors (incl. the Mac), everyone | also each single person |
| sees tally | own number | all numbers |
| Program picture | if set to everyone | if set to directors or everyone |
| answers "change number on air?" | no | yes |

### The page itself
- **Content-Security-Policy** in the page: its own script and style by hash, the SDK's one address, the handshake server and the relay list; images only from the page; nothing else. After any change to the page: `python3 -I tests/intercom/check_pages.py --csp`, else browsers refuse to run it (the check in `run.sh` fails too). The copy served to this Mac for tests may also reach a test handshake server on this Mac.
- WebRTC (sound, picture, relays) is outside what a policy can limit. A policy in the page cannot forbid framing, so inside another website the page offers no Start.
- Texts from others are only ever set as text.
- Without an invitation, or with a cut one: an explanation, no Start, nothing stored. The microphone is asked for only after Start **and** after HongMix has accepted the link.
- Kept in `localStorage` (`hm-intercom`): random device id, name, role, chosen microphone and output, picture choice, volumes per room (the room as a short number). Never the link's secrets. A browser keeps this per address, and a temporary address is new each time HongMix runs: so for the next show the phone asks for the microphone, name and sound choice again (only an own address avoids that). "Leave and forget this device" removes it, the SDK's relay list, and the invitation from the address. The browser's history may still hold the link.
- Test switches `lab` and `w` work only on `localhost`.

### Layouts
The layout follows the window, not the device; only CSS changes, so a held key survives turning the device. Widths are counted in text size: at 200 % text a window counts as half as wide. Colors are variables at the top of the style.

| Window | Director | Camera |
|---|---|---|
| width < 600 | as mockups 21/22 | as mockup 23 |
| height < 500 (and width ≥ 480) | picture left, numbers right, bar with talk to everyone | number left, talk right |
| 600–1023 | picture on top, numbers in 2 columns, bar at the bottom | number, talk, the others in 2 columns |
| ≥ 1024 | picture and own keys left, numbers right, scrolling on their own | number and talk left, the others right |
| ≥ 1440 | the same, 3 or more columns, at most 1800 px wide | the same, at most 1280 px wide |

The answer key is there only while someone calls and does not move a camera's talk key. Device names are only in the sound settings. A director without a number has no tally.

Keys (only with a mouse or trackpad): Space = talk to the chosen one while held, digits = choose a number, 0 = everyone, Esc = end all talk. A held key ends on window blur, hidden tab, a pointer taken away or let go outside the key. A key tapped to stay on stays on when the window loses focus.

## 5. Messages

JSON objects, field `t` = type. The same over the SDK channel (until `hm` is open) and `hm`. Unknown types and fields are ignored.

**Version:** `v` = 1 in `hi` and `hello`. If they differ, the page says both versions and which side to update; the Mac answers `no` with `why:"ver"`. The version is also under "About this page and privacy".

**Keys** (`to`, `k`): `dir` = the directors incl. the Mac · `all` = everyone · `mac` = the HongMix window · `s:<seat id>` = one person · `pgm` = Program sound (listening only).

### Start
| From | Message |
|---|---|
| Mac | `{"t":"hi","v":1,"n":"<mac nonce>"}` |
| phone | `{"t":"hello","v":1,"as":"<seat id>"\|"open","dev":"<device id>","n":"<phone nonce>","p":"<proof>","seat":"<seat wanted>"?,"name":"…"?}` proof = hex HMAC-SHA256(secret, `"p\|"+macNonce+"\|"+n+"\|"+dev+"\|"+bind`), bind = `<Mac certificate>\|<phone certificate>` (SHA-256, lowercase, as in `a=fingerprint`) |
| Mac | `{"t":"welcome","p":"<proof>"}` proof = HMAC(secret, `"m\|"+n+"\|"+macNonce+"\|"+bind`), then `state` |
| Mac | `{"t":"no","why":"ver"\|"link"\|"full"\|"moved"\|"idle"\|"out"\|"end"}` then closes. `idle` = no number chosen in time, `out` = hung up by the director. `moved` = the same seat was opened on another phone, `end` = the intercom was stopped |

### Mac → phone
`state` is complete every time, sent when anything in it changed. `n` grows; an older one is dropped.

```json
{"t":"state","n":41,
 "me":{"seat":"<id>","num":2,"role":"카메라 2","name":"…","dir":false,"tally":"p","wait":false},
 "seats":[{"id":"<id>","num":1,"role":"카메라 1","name":"…","dir":false,"tally":"n","on":true,"talk":false,"free":false}],
 "rows":{"dir":{"on":true,"vol":75},"all":{"on":true,"vol":75},"pgm":{"on":false,"vol":75}},
 "mic":false,"snd":false,
 "who":["김 감독"],
 "call":{"id":7,"k":"dir","name":"…","num":null,"all":false},
 "macName":"HongMix","pic":true,
 "ask":[{"id":3,"name":"…","from":"2","to":"3"}]}
```
- `tally`: `p` on air, `n` next, `i` idle, `u` unknown. Camera phones get `u` for other numbers' tally left out (`tally` missing).
- `mic` / `snd`: own microphone off / all sound off. `who`: who is speaking to this person now. `call`: the call waiting for an answer. `ask`: directors only. `pic`: the picture may be asked for. `lead`: who of `who` speaks as director (the page never decides that by a name). `call.dir`, `seats[].dir`: a director. `seats[].lost`: gone a moment ago, place held. `seats[].cam` = false: tally of an input that is no camera.

| Message | Meaning |
|---|---|
| `{"t":"called","name","num","all"}` | play the call tone, vibrate |
| `{"t":"answered","name"}` | someone answered your call |
| `{"t":"err","c":"taken"\|"dup"\|"num"\|"kept"\|"nopic"\|"slow"\|"busy"}` | seat taken · number exists · not a number 1–999 · change refused · picture not available · turned off: line too slow · turned off: Mac busy |
| `{"t":"pong","i"}` | answer to `ping`, from the hub itself |

`z` (both ways): several `sdp`/`ice` messages in one, as a JSON array packed with raw deflate and base64. Only when the phone's `hello` said `z: 1`; at most 16,000 characters packed and 100,000 unpacked.

### Phone → Mac
| Message | Meaning |
|---|---|
| `{"t":"enter"}` | past the sound test: now in the crew |
| `{"t":"me","seat"?,"num"?,"role"?,"name"?}` | take another seat, or change number / role / name of one's own |
| `{"t":"talk","to":["dir"]}` | the full set of open talk keys, empty = none. Also repeated in `ping` |
| `{"t":"row","k":"dir","on":true,"vol":75}` | listening and volume (75 = as sent) |
| `{"t":"mute","mic":false,"snd":false}` | own microphone off, all sound off |
| `{"t":"call","to":"dir"}` | ring. At most two a second |
| `{"t":"answer","id":7}` | answers a call (the phone opens its talk key itself) |
| `{"t":"decide","id":3,"ok":true}` | director: allow a change on air |
| `{"t":"pic","on":true}` | Program picture on or off. Followed at most once a second |
| `{"t":"st","mic":true,"away":false,"dev":"…"}` | microphone available, page hidden, name of the microphone |
| `{"t":"ping","i":12,"to":[…]}` | every second |
| `{"t":"bye"}` | leaves |

Used by hub and phone page only (never reaches Swift): `{"t":"sdp","pc":"m"|"v0"…"v5","d":{…}}`, `{"t":"ice","pc":…,"c":{…}}`.

### Hub ↔ HongMix (WebSocket on 127.0.0.1)
| To the hub | From the hub |
|---|---|
| `start` {stream, key, host?, relay, lab} | `state` {s: connecting, ready, offline, error} every 2 s |
| `to` {p, m} | `open` {p, f: certificates} · `gone` {p} |
| `join` {p} opens the sound connection | `from` {p, m} |
| `drop` {p} | |
| `mix` {d, g: {source: gain}} | `late` {p} old pictures skipped · `slow` {p} picture turned off, line too slow · `path` {p, v: local, direct, relay, ms} measured · `addr` {shown} may this page name the Mac's own address |
| `pic` {p, on} | `key` a viewer needs a full picture |

Binary, first byte: `1` Mac microphone, `2` Program sound (to the hub), `3` the Mac's own mix (from the hub): 16-bit mono 48 kHz little-endian. `4` picture: feed (always 0, Program), flags (1 = key), milliseconds (4 bytes, big-endian), H.264 Annex B.

## 6. Program picture

- For checking which shot is on, so **speed before quality**. H.264 packets over the data channel `hv`, decoded on the phone with WebCodecs. Phones without WebCodecs show "이 폰에서는 화면을 볼 수 없습니다"; talk is not affected.
- **Pieces:** a picture is cut into pieces of 1100 bytes, one packet each, spread over the lines. On a long way every six pieces (interleaved) get a spare one, all of them XORed: a lost packet is made up at once instead of being asked for again (15–25 % more data). Layout: key (1 byte), number of the picture (2), piece, pieces (without spare ones), ms (4), size of the picture (4), data. The phone puts them together in order, or goes on from the newest full picture.
- **Old pictures are thrown away:** when pieces have waited in the hub for more than 300 ms (1.5 s around a full picture; on long ways plus half the ping), that phone gets nothing until its lines are empty, and then a new full picture, asked for at that moment. The length of the way itself does not count as being behind. While others look too, a slow phone waits 1–4 s longer before it asks again, because a full picture costs all of them; and Auto gets smaller only when more than half of those who look are slow.
- Measured 2026-12-29 with `tests/intercom/picture.mjs` (720p, 600 kbit/s; browser's encoder, one relay on this Mac; the way itself is half the ping):

  | Ping | Lost packets | Pictures/s | Cut → picture, middle / worst | Longest gap | First picture after entering |
  |---|---|---|---|---|---|
  | 0 | 0 | 15 | 20 / 25 ms | 77 ms | 0.1 s |
  | 80 ms | 0 | 15 | 61 / 148 ms | 160 ms | 0.3 s |
  | 600 ms | 0 | 15 | 321 / 393 ms | 356 ms | 0.8 s |
  | 600 ms | 0.5 % | 15 | 672 / 1067 ms | 811 ms | 0.7 s |
- The software encoder is made to hand out each picture at once (`VTCompressionSessionCompleteFrames`). Left alone it holds back 16 pictures: 1.03 s at 15/s.
- **Shown at once:** macOS's software encoder does not say that it never reorders pictures, so decoders held 5 of them back at 720p (333 ms at 15/s). `IntercomH264` adds that line to the sequence parameters. Measured with Chrome's decoder: 345 → 4 ms.
- **Size and data go together** (`IntercomPictureRules`): 1280×720 at 600 kbit/s, 960×540 at 400, 640×360 at 250; 15 pictures/s. Auto goes down one step when more than half of the phones that look are behind twice within 15 s, and up again after 30 s without trouble (longer each time it was too early). All phones outside the network together stay under 3 Mbit/s. One encoder for all; a single slow phone gets fewer pictures instead of lowering the size for everyone. By hand: Auto/720p/540p/360p and Auto/0.25/0.4/0.6/0.9 Mbps; the setup window warns when the two do not fit.
- **No extra encoder** when an H.264 stream of Program is running at no more than the phone rate: its packets are copied just before they go out (`mc_output_tap`). Otherwise one light encoder **in software**: opening and closing a hardware encoder makes macOS share out the hardware encoders again, which can cost a recording pictures.
- Only while someone looks. Who may: directors only, everyone, or nobody.
- If skipping keeps happening (10 times in 20 s) that phone's picture turns itself off and is tried again after 30 s. Talk goes on.
- Mac busy (thermal state serious, or Program dropped pictures in the last 10 s): the picture is turned off first.

## 7. Tally

| Source | How | Unknown when |
|---|---|---|
| HongMix input | the same rule as the tile (`SwitcherEngine.tally`), 25×/s | the input was deleted |
| ATEM input | UDP 9910. Sends only the greeting and acknowledgements: **no command is ever sent**. Tally of all mix effects as the switcher reports it (`TlSr`), or one chosen M/E (`PrgI`/`PrvI`) | no packet for 5 s; then tries again after 1, 2, 4, 8, 15 s |
| TSL | receives v3.1, v4 (v3.1 part) and v5, UDP and TCP on one port | **UDP: never by silence.** Many senders speak only on a change and TSL has no sign of life, so nothing is guessed: the last color stays (`TSLWatch`). TCP: closed properly = the last words stay; cut (reset, or no answer for about 30 s) and no new connection from that host within 5 s = unknown. The setup and the intercom window say how long ago the last TSL packet came. Switch in the TSL settings, off by default: a host silent for 30 s, whatever its ports, makes its tallies unknown |
| Number only | API `IntercomTally` (Companion) or by hand | until set for the first time |

"Unknown" shows as "탈리 모름" and never as idle.

## 8. Project file

`intercom` (optional) in the project: seats, room, key, secrets. Missing = never used; old projects open unchanged and older versions ignore it. ATEM address, TSL port, sound devices, page address and window settings belong to the Mac and are in its preferences, so a shared project contains no network address.

## 9. Companion and the API

Everything goes over HongMix's own control API (functions `Intercom…` in `docs/api/functions.json`), with its password and access rules. Functions name people by number, so a renamed person keeps their button.

- **Hold to talk: time limit, renewed while held.** The Companion module sends `IntercomTalkHold` every second while the key is down and `IntercomTalkOff` at the release. HongMix closes the key 3 seconds after the last `IntercomTalkHold`. A lost release, a crashed Companion or a dead network therefore closes the microphone by itself. Chosen over "the end of the connection" because each API call is its own HTTP request (there is no connection that ends), and a cut cable can take minutes to show on an open one.
- A renewal that was still on its way at the release is followed by a second `IntercomTalkOff`. A key whose release never comes (Stream Deck unplugged while pressed) is released by the module after 5 minutes.
- `IntercomTalk` / `IntercomTalkOn` stay on until switched off. Whatever is pressed last decides: a key latched in the window during a hold stays open.
- Muting the microphone, closing the window or ending the intercom closes every key; the next renewal is then refused and the module stops sending.
- Several people can call at once: `IntercomReply` answers the newest, `IntercomReply Value=2` that number, `IntercomCallClear` clears without an answer. Pressing a talk key from Companion to someone who calls answers the call.
- State (`intercom` in `/api/state`): per number name, role, tally, connected, speaking, calling, muted, ping, talk, listen, volume; overall who the director talks to, calls waiting, people connected. It never holds links, keys, secrets, phone ids or addresses. Links leave the app only through the window and the test hook on this Mac. Opening a talk key from another computer (`IntercomTalk`, `…On`, `…Hold`, `IntercomReply`) is refused while the API has no password.
