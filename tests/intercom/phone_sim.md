# Intercom: tests in the running app

Test build only, never the operator's running HongMix. `TestIntercom` works only when HongMix was started with `HONGMIX_INTERCOM_TEST=1` in its environment (else: "Function not found"). Nothing here touches real devices: the fakes listen on 127.0.0.1.

## 1. Rules, messages, bytes, page syntax
`bash tests/intercom/run.sh`; `bash tests/intercom/run.sh <outdir> net` also runs the parts that listen, on 127.0.0.1: page server under a flood, 20 people at once, TSL from more than 32 senders. `<outdir>/net_test slowname` (2.5 min): an address that is not public yet is kept.

## 2. Phones (headless Chrome, one tone per phone instead of a microphone)
1. Start the test build with a project that has at least 2 video inputs.
2. Pick where the handshake runs:
   - normal way: nothing to do (VDO.Ninja, needs internet);
   - without it: `python3 -I tests/intercom/lab_server.py`, then API `TestIntercom` Value=`lab:ws://127.0.0.1:8765`. The SDK file still comes from the CDN; fully offline also needs `TestIntercom` Value=`sdk:<path to vdoninja-sdk.min.js 1.6.2>`.
3. `node tests/intercom/phone_sim.mjs --phones 3 --mobile-shots <folder>`, once more with `--lang en`.

It checks: coming in, number and name, path and ping, tally, who hears whom (by tone), microphone off, calls and answers, coming back by itself, time to the first picture, pictures per second and their delay (same clock: this Mac), the end, and words cut off. With `--mobile-shots` it saves each page as a picture.

| Test | How | Must be |
|---|---|---|
| Relay only | `phone_sim.mjs --relay` (not with `lab`) | every path `relay`; the window says 중계 연결 / Relayed. If nobody connects: the public relay is not available, note the time |
| Handshake server gone | `lab_server.py`, type `down` while phones talk | talk goes on; the window says it reconnects, then is ready again |
| Hub page gone | end the hidden page's renderer process | after 15 s at most a new page, phones return by themselves |
| Load | `phone_sim.mjs --keep 600` with `--phones 2`, `4` and `10` (picture for everyone) | write down CPU of HongMix and its helpers with and without; Program and recording 0 lost |
| Many phones | `--phones 11` (needs 10 inputs) | the window warns above 10 |

`TestIntercom` Value=`state` returns everything as JSON; Value=`link:2`, `link:director`, `link:open` return links (they hold secrets: do not put them in reports).
`addressShown` in it must be `true`: the hub page may name this Mac's own address (phones in the same network need it). `?` = not known yet.
API test hooks need the header `X-HongMix-Local: 1`.

## 2a. Without the app
- `node tests/intercom/hostile_pages.mjs`: both real pages against a false HongMix, someone in between, a flood of visitors.
- **From Wi-Fi to the mobile network:** build `room.swift` (as `main.swift`, together with `IntercomLogic.swift`) into a program, then `[DELAY=80] node tests/intercom/handover.mjs <program> 20`. Two small relays (`turn.mjs`) are the two networks; SIGSTOP on one makes its packets vanish without a word. It checks the orange sign, the way back, the present tally, talk off, one phone per number. It does not cover a real modem, iOS, or an address change under a living socket.
- **Picture over a long way:** `[DELAY=600] [LOSS=0.5] [RATE=1500] node tests/intercom/picture.mjs <room program> <picture> <picture> 25 1`: real pages, one relay with that ping, loss and rate, a cut every 3 s. `SLOW=350` puts phone 1 alone on a line of 350 kbit/s: the others must keep 720p. It prints the time to the first picture, pictures per second, delay, cut → picture and gaps. The encoder is the browser's, not HongMix's.
- Temporary address: `TestIntercom` Value=`tunnel:<file>` names the helper while it is not in the app.

## 2b. Companion
`cd companion-module && npm test` (presets, feedbacks, variables, hold and release against a fake HongMix). Then with a real Companion on this Mac:

| Do | Must be |
|---|---|
| Hold a number key, release | blue `TALK` while held; the phone hears it only then |
| Hold, then quit Companion | the key in the Intercom window closes within 3 s |
| Phone calls | the number key blinks yellow `CALLING`; pressing it answers |
| Rename the person in the window | the same key goes on working and shows the new name |

## 3. ATEM (fake)
`python3 -I tests/intercom/fake_atem.py`, then in the window › Tally › ATEM: `127.0.0.1:9911`.

| Type | Must be |
|---|---|
| `pgm 2`, `pvw 3` | the matched numbers turn red and green at once |
| `me 2 1 4` with "M/E 2" chosen | only that M/E counts |
| `lose 3` | right again within a second, never a wrong tally |
| `silent` | after 5 s "ATEM 신호 없음 · 탈리 모름"; talk works; HongMix does not hang |
| `back` | connects again by itself |
| started with `--full` | "too many programs" |
| never | a line `FAIL: HongMix sent a command` |

A wrong address: nothing answers, "탈리 모름", everything else works.

## 4. TSL (fake)
Window › Tally › Receive TSL on, port 5727, one number set to TSL 1. Then `python3 -I tests/intercom/fake_tsl.py` with `--version 3`, `--version 5` and `--version 5 --tcp`. Stop the script: TCP "unknown" at once, UDP after 30 s.

## 5. What stays out of the program
Record Program while phones talk and the director's microphone is open: the recording must hold none of the tones.

## 6. The window
`SnapshotView` Value=`intercom`, `intercom:small`, `intercom:numbers`, `intercom:invite`, `intercom:tally`, `intercom:sound` (after `TestIntercom` Value=`demo:on` for a filled window), in Korean and English.

## 7. The page in every window size (no app)
`node tests/intercom/page_layout.mjs [--shots dir]` draws the page from made-up states in one headless Chrome, network blocked: 12 window sizes, director and camera, Korean and English, 1/4/8/20 people, long names, 200 % text, no picture. It fails on sideways scrolling, cut or overlapping text, targets under 44 px and keys that cannot be reached, and it tries talking while turning the window, the computer keys, broken links and names with HTML in them. `--quick` = only the behavior. `--net` adds a real connection through the public handshake server with a random room, under the page's own Content-Security-Policy.
