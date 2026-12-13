# eng/core — notes for the UI session

## 1. en.json: 6 new strings (REQUIRED — build-cli.sh's i18n check fails until added)
This branch is not allowed to touch Resources/en.json. Append these at the end of Resources/en.json:

```json
  "녹화 자동 재시작을 %@번 시도했지만 실패했습니다. 디스크를 확인하세요.": "Recording auto-restart failed after %@ tries. Check the disk.",
  "녹화 오류 — %@초 후 새 파일로 다시 시작합니다 (%@/%@)": "Recording error — restarting into a new file in %@ s (%@/%@)",
  "녹화를 새 파일로 다시 시작했습니다: %@": "Recording restarted into a new file: %@",
  "DeckLink 장치 분리됨 — 다시 연결되면 자동으로 복구합니다": "DeckLink device disconnected — the output recovers automatically when it is reconnected",
  "DeckLink 장치가 다시 연결되어 출력을 복구했습니다": "DeckLink device reconnected; output recovered",
  "예약 출력: 늦음 %@ · 드롭 %@ · 반복 %@": "Scheduled: late %@ · dropped %@ · repeated %@"
```

## 2. New UserDefaults keys to expose in Settings (all Bool)

| Key | Default | What |
|---|---|---|
| `recordAutoRetry` | **ON** (`object(forKey:) as? Bool ?? true`) | A recording whose file fails (write error / disk gone) restarts into a NEW file after 2/5/10/10/10 s, max 5 tries per incident (a run of ≥60 s since the last restart starts a new incident). User stop cancels. Constant: `OutputChannel.recordAutoRetryKey`. |
| `decklinkScheduledOutput` | OFF | DeckLink output clocked by the card (ScheduleVideoFrame, 3-frame preroll, last frame repeats on underrun) instead of DisplayVideoFrameSync. Read when the output starts. Untested on hardware. Constant: `OutputChannel.deckLinkScheduledKey`. |
| `decklinkHotplugRecover` | OFF | DeckLink output whose device is unplugged waits in error and re-opens when a device with the same name arrives (index re-resolved; up to 3 tries 2 s apart per arrival). Registered at output start. Untested on hardware. Constant: `DeckLinkHotplug.key`. |

Suggested labels: "녹화 실패 시 새 파일로 자동 재시작" / "Auto-restart a failed recording into a new file";
"DeckLink 예약 재생 (카드 클럭, 실험적)" / "DeckLink scheduled playback (card clock, experimental)";
"DeckLink 재연결 시 출력 자동 복구 (실험적)" / "Recover DeckLink outputs when the device is reconnected (experimental)".

`OutputChannel.dlLost` (read-only, published via `message`/`state`) is true while a DeckLink output waits for its device.

## 3. DeckLink input hotplug (not done: Inputs.swift isn't this branch's file)
DeckLink inputs live in `Sources/App/Engine/Inputs.swift` (`DeckLinkInput`, not CaptureInputs.swift). To re-open them on
arrival, mirror the output logic. Patch sketch:

```swift
// Inputs.swift, DeckLinkInput
private var deviceName: String?
override func start() {
    guard handle == nil else { return }
    var err = [CChar](repeating: 0, count: 256)
    handle = mc_decklink_in_open(Int32(config.deckLinkIndex), makeCallbacks(), &err, Int32(err.count))
    if handle == nil { postStatus(Int32(MC_STATE_ERROR), String(cString: err)) }
    deviceName = OutputChannel.deckLinkName(at: config.deckLinkIndex)
}
/// main thread, from DeckLinkHotplug (add a second NSHashTable for inputs + a register(input:) there)
func deckLinkHotplug(arrived: Bool, name: String) {
    guard DeckLinkHotplug.enabled, name == deviceName else { return }
    if !arrived { stop(); postStatus(Int32(MC_STATE_ERROR), L("DeckLink 장치 분리됨 — 다시 연결되면 자동으로 복구합니다")); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
        guard let self, self.handle == nil else { return }
        let idx = Int(mc_decklink_find_device(name, Int32(self.config.deckLinkIndex)))
        guard idx >= 0 else { return }
        // open on idx (the device may have a new index); keep config.deckLinkIndex unless the user saves
        var err = [CChar](repeating: 0, count: 256)
        self.handle = mc_decklink_in_open(Int32(idx), self.makeCallbacks(), &err, Int32(err.count))
        if self.handle == nil { self.postStatus(Int32(MC_STATE_ERROR), String(cString: err)) }
    }
}
```
`DeckLinkHotplug` (end of Outputs.swift) currently only tracks `OutputChannel`s; add an input table + register call.

## 4. Stats (DeckLink scheduled mode)
`mc_dl_out_stats` gained `scheduled, frames_late, frames_dropped, frames_repeated, frames_skipped, schedule_resyncs`.
Outputs.swift appends "예약 출력: 늦음/드롭/반복" to the DeckLink stats line and logs to AppLog when late+dropped grows.

## 5. Tests not wired into scripts/test-all.sh (scripts/ isn't this branch's)
- `tests/dlsched/run.sh` runs automatically (test-all picks up tests/*/run.sh).
- `tests/dump_delay_test.sh` (10 s, VideoToolbox, real time) is standalone like delay_reconnect_test.sh. To run it in
  the full suite add to scripts/test-all.sh under the `QUICK = 0` branch: `run dump_delay bash tests/dump_delay_test.sh`.
