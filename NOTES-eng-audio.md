# NOTES — eng/audio (stability fixes, base d9297d7)

Patches for files this branch must not edit (SwitcherEngine.swift, Outputs.swift). None of them are applied.
None of them were compiled. Each one needs its owner to review and build it.

## 1. A17 locks for other owners

### SwitcherEngine.swift:531 `stateLock`
The render loop takes `stateLock` at least 3 times per tick (2043, 2054, 2414), and the main thread takes it in
41 places. It is an NSLock, so a main-thread holder that gets preempted can delay the render thread
(priority inversion: NSLock has no owner boost). Patch:
```swift
-    private let stateLock = NSLock()
+    private let stateLock = OSAllocatedUnfairLock()   // 2.9.5 A17: owner boost, no ObjC message (import os)
```
`lock()` and `unlock()` keep the same names, so the 41 call sites stay as they are. Check before applying:
- No path takes `stateLock` again while holding it. os_unfair_lock traps on recursion, where NSLock deadlocks.
  `withState { }` calls `body(&rs)` under the lock, so the closures passed to it must not call `withState`
  or any other `stateLock` user.
- Every `unlock()` runs on the thread that called `lock()`.
- Nothing calls `.lock()` from an `async` function. OSAllocatedUnfairLock's lock() is `noasync`, so the
  compiler would flag it.

### Outputs.swift:579 `OutputChannel.lock` (also 426 and 903)
`pushAudio` and `pushVideo` take it once per tick per output on the render thread. Apply the same one-line
change, with the same recursion check. In particular, `mc_output_close` and `mc_decklink_out_close` must not
run under the lock (it is held only around pointer reads and pushes).

### Per-frame allocations in the render loop (SwitcherEngine.swift)
- 2060–2063: `parts: [String]` with `String(format:)` runs on every tick whose time beats `renderMsMax`. That is
  at least the first tick of every second, because the max resets once a second. It allocates about 8 strings
  plus an array on the render thread.
  Patch: store the raw marks and format them only when the breakdown is read (main thread):
  ```swift
  -                var prev = t0, parts: [String] = []
  -                for (n, t) in tickMarks { parts.append(String(format: "%@ %.1f", n, (t - prev) * 1000)); prev = t }
  -                parts.append(String(format: "rest %.1f", (t1 - prev) * 1000))
  -                slowTickBreakdown = parts.joined(separator: ", ")
  +                slowTickMarks.removeAll(keepingCapacity: true)     // [(String, CFTimeInterval)], reserved 16
  +                slowTickMarks.append(contentsOf: tickMarks)        // static-string names: no allocation
  +                slowTickStart = t0; slowTickEnd = t1               // formatted where slowTickBreakdown is read
  ```
  `slowTickBreakdown` then becomes a computed property that builds the string from these three values under
  `stateLock`.
- `tickMarks.append(("state", …))`: the literals are static strings and the array keeps its capacity, so this
  is fine as it is.

## 2. B-4 `audioOwnClock`: the SwitcherEngine part (not applied)

Done in this branch: `AudioBlockClock` (MediaBuffers.swift) is a real-time thread that runs one 10 ms block
(480 frames) at a time on absolute deadlines, with catch-up capped at 4 blocks and a resync after that. It is
tested in tests/audioclock. `AudioMixer.mix(..., fromOwnClock:)` plus `setOwnClockActive(_:)` mean a call from
the render loop returns 0 and mixes nothing while the own clock is active. A double tick is therefore
impossible, and with the flag off nothing changes. Both switches read the defaults key once at launch.

### SwitcherEngine patch (sketch with exact call sites)
```swift
+    @ObservationIgnored private var audioClock: AudioBlockClock?
+    @ObservationIgnored private var clockOuts: [OutputChannel] = []      // stateLock
+    @ObservationIgnored private var clockRS: RenderState?                 // stateLock: last state the render loop saw

  private func startRenderThread() {
      ...
+     if AudioBlockClock.enabled && audioClock == nil {
+         audioClock = AudioBlockClock(blockFrames: 480) { [weak self] n in self?.audioBlock(frames: n) }
+         audioMixer.setOwnClockActive(true)
+         audioClock?.start()
+     }
  }
  private func stopRenderLoop() {
+     audioClock?.stop(); audioClock = nil; audioMixer.setOwnClockActive(false)
      ...
  }

  // renderTick, under stateLock after `let st = rs`:
+     clockRS = st; clockOuts = outs      // the audio clock reads the newest state (weights, FTB, routing)

  // renderTick "4. Audio": compute weights as before, then
+     if audioMixer.ownClockActive {
+         // only the video-paired consumers, fed from rings the clock fills (see below)
+         ReplayEngine.shared.renderHook(tick:..., audio: replayRing.read(frames), ...)
+         ISO: mc_output_push_audio(h, isoRing[id].read(frames), frames)
+         skip captions / VideoCue pump / output pushAudio (the clock does them)
+     } else { ...existing code unchanged... }

+ /// Audio clock thread (`audioOwnClock`): one block of the whole audio path, without the video render.
+ private func audioBlock(frames n: Int) {
+     stateLock.lock(); let st = clockRS; let ins = renderInputs; let outs = clockOuts; stateLock.unlock()
+     guard let st else { return }
+     let weights = Self.audioWeights(st, ins)          // the weight code from renderTick, moved into a static func
+     for p in VideoCueEngine.players { p.pumpAudio(...frames: n) }
+     let got = audioMixer.mix(inputs: ins, weights: weights, frames: n, isoIDs: ..., minus: ..., fromOwnClock: true)
+     FTB gain on the buses (st.ftb), captions.feed, then for o in outs { o.pushAudio(...) } exactly as renderTick does
+     replayRing.write(bus(0), got); isoRings[id].write(iso(id), got)     // RealtimeAudioRing (SPSC, lock-free)
+ }
```

### Open points before turning it on (why it stays off)
1. **File lip sync.** `AudioMixer.fileSyncError` compares a file's due time against `videoPickTime` and the
   frame the render picked. Under the own clock the render loop still sets `videoPickTime`, but the mix runs
   at another moment, so the reference has to become `mixNow` plus the measured render-to-output delay.
   Without that change, file audio can be early or late by up to one video frame plus one audio block (about
   27 ms at 59.94).
2. **Video Cue.** Its ring gets exactly one video tick of audio before each mix (cushion 0). Under the own
   clock it must be pumped per audio block, which the sketch does.
3. **Replay and MultiCorder ISO.** They store audio per video tick. They have to read `frames` (the
   per-tick accumulator count) from SPSC rings that the clock fills, so they never read buses the clock
   thread is writing. A ring that runs short pads silence and counts it.
4. **Weights and FTB.** These change per video tick. The clock uses the newest snapshot, so a cut is
   audible ≤ 10 ms later than now, which is inaudible. Transitions still ramp because mix() ramps gains
   within each block.
5. **AVSyncTap and the A/V sync measure.** The measuring tone path assumes video-paired audio. Keep it on the
   render path, or disable the measure while `audioOwnClock` is on.
6. **Output afifos.** DeckLink (`mc_decklink_out_audio`) writes into its own afifo with drift control, and
   NDI and the ffmpeg outputs are sample-counted, so feeding them from another thread works. Pushes come from
   the clock thread while `pushVideo` comes from the render thread, so `OutputChannel.lock` is then shared by
   both threads. That is another reason to make it an unfair lock first (section 1).

## 3. B-6 `inputFrameSync`: per-input frame queue (applied, off by default)
- MediaBuffers.swift `VideoSlot`: when the defaults key `inputFrameSync` is true at launch, each slot keeps its
  last 3 frames with their arrival times.
- `latestForRender()` uses `InputFrameSync.decide`. There are 2 pick boundaries: a frame is taken once it is
  0 old (the current behaviour) or once it is half a tick old.
- When most recent newest-frame ages fall within 20 % of a tick of the boundary in use (EMA > 0.5), it
  switches to the other boundary. That costs one repeated or skipped frame, then the pick is stable.
- It acts only on sources that are not faster than the program, are still live, and are not on-demand
  (`followsProgramRate`).
- `arrivalOfRendered` reports the frame it actually picked, so file lip sync stays correct.
- **Added latency:** none while arrivals are mid-tick, which is the case it leaves alone. Up to half a tick,
  about 0.5–1 frame, while the guard is active.
- **Holds 2 extra CVPixelBuffers per input.** A source with a small fixed pool (some capture drivers) could
  run short. That is why it is off by default and needs a soak test with DeckLink and NDI inputs before anyone
  enables it.
- `markProgramFrameUse()` statistics still count against the newest stored frame (diagnostics only).
- Enable: `defaults write <bundle id> inputFrameSync -bool true`, then restart.

## 4. Replay B-8 (applied): notes for reviewers
- `closeStore()` no longer blocks the main thread. It detaches the store under `lock` at once. On the
  `replay.close` serial queue it then:
  1. closes the player decoders,
  2. waits for AI renders and exports (epoch),
  3. waits for `encoderCloses` (logs every 10 s),
  4. checks `abandonedStores`, then closes and deletes the store.
- `storeHasAbandonedEncoder` became `abandonedStores: Set<OpaquePointer>`, one per store. A background
  close can overlap a new recording's encoder closes, and a single flag could have leaked the wrong store and
  freed the one still in use.
- A new recording uses its own folder (`session-<time>-<n>`) while `session` is still being closed or was
  leaked. Without that, `mc_replay_store_open2` would unlink the files being closed, and the old store's
  delete would remove the new files.
- `Storage.removeStaleReplay` only cleans `session` and `session-ai`. A `session-*` folder left behind by a
  crash during a background close shows in Settings › Storage (prefix match) and can be deleted there.
- Start ordering: if old encoders are still closing (`encoderCloses` not drained), `startRecording` returns
  "busy" without waiting (it used to wait 0.3 s). `restartForNewFormat` and `clearAll` retry every 0.5 s for
  up to 15 s, as `restartForNewFormat` already did. New encoders therefore never overlap the old ones, which
  matters for hardware encoder sessions.
- `finishForQuit` still waits, but bounded at 12 s (it was 10 s plus unbounded queue syncs). The files must be
  gone before exit.
- The strings "리플레이 버퍼를 지우지 못했습니다 …" (the old Clear failure) is no longer used. It can stay
  in en.json.
