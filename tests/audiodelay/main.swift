// Per-input audio delay limits (AudioDelay.swift).
import Foundation
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL:", what); fails += 1 } }
check(AudioDelay.clamped(-500, file: true) == -500, "file negative kept")
check(AudioDelay.clamped(-5000, file: true) == -1000, "file negative capped at 1 s")
check(AudioDelay.clamped(-200, file: false) == 0, "live negative becomes 0")
check(AudioDelay.clamped(6000, file: false) == 6000, "live 6 s")
check(AudioDelay.clamped(9000, file: true) == 6000, "capped at 6 s")
check(AudioDelay.clamped(250, file: false) == 250, "old positive unchanged")
check(AudioDelay.ringSeconds(forDelayMs: 0) == 2, "default ring 2 s")
check(AudioDelay.ringSeconds(forDelayMs: 400) == 2, "short delay: no growth")
check(AudioDelay.ringSeconds(forDelayMs: 6000) >= 6 + 0.12 + 0.1 + 0.1, "6 s ring fits delay + cushion + lead")
check(AudioDelay.ringSeconds(forDelayMs: -1000) >= 2, "advance fits")
check(AudioDelay.fileLeadUs(-750, file: true) == 750_000, "file lead")
check(AudioDelay.fileLeadUs(-750, file: false) == 0, "no lead for live")
check(AudioDelay.fileLeadUs(300, file: true) == 0, "no lead for positive")
if fails > 0 { print("\(fails) failure(s)"); exit(1) }
print("audiodelay: ok")
