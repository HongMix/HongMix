// Standalone check of Audio Unit slot IDs and saving (bash tests/audiounits/run.sh).
import Foundation
import AudioToolbox

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// four-char codes ↔ "type:subtype:manufacturer"
let d = AUComponentID.description("aufx:lmtr:appl")
check(d?.componentType == kAudioUnitType_Effect && d?.componentManufacturer == kAudioUnitManufacturer_Apple, "parse aufx:lmtr:appl")
check(d.map(AUComponentID.string) == "aufx:lmtr:appl", "round trip")
check(AUComponentID.description("aufx:lmtr") == nil && AUComponentID.description("aufx:toolong:appl") == nil
      && AUComponentID.description("") == nil, "bad ids refused")
check(AUComponentID.fourCC(0x00414243) == "?ABC", "unprintable byte shown as ?")

// slots: round trip with state, older saves without the optional fields
var s = AUPluginSlot(component: "aufx:lpas:appl", name: "AULowpass", manufacturer: "Apple")
s.bypass = true; s.state = Data([1, 2, 3])
let back = try! JSONDecoder().decode(AUPluginSlot.self, from: JSONEncoder().encode(s))
check(back == s, "slot round trip")
let minimal = try! JSONDecoder().decode(AUPluginSlot.self, from: #"{"component":"aufx:dely:appl"}"#.data(using: .utf8)!)
check(minimal.name == "aufx:dely:appl" && !minimal.bypass && minimal.state == nil, "minimal slot")

// watchdog: a strip's plugins get a deadline per block; too many misses → the strip is skipped (dry) until reload
var w = AUWatchdog()
for _ in 0..<200 { check(!w.record(.onTime), "on time never trips") }
check(!w.record(.late) && !w.record(.late), "two misses are tolerated")
check(w.record(.late), "third miss within the window trips")
check(w.record(.onTime), "tripped stays tripped until reset")
w.reset()
check(!w.tripped, "reset clears it")
for k in 0..<120 { _ = w.record(k % 60 == 0 ? .late : .onTime) }    // one miss a second: spread out, tolerated
check(!w.tripped, "rare misses far apart don't trip")
var hung = AUWatchdog()
_ = hung.record(.late); _ = hung.record(.busy)
check(hung.record(.busy), "a plugin still busy from an earlier block counts as a miss")
// auto retry: a CPU spike must not leave the strip dry for the rest of the show
var spike = AUWatchdog()
for _ in 0..<3 { _ = spike.record(.late, now: 100) }
check(spike.tripped && spike.trippedAt == 100, "trip remembers when")
check(!spike.retryIfCalm(now: 105), "no retry before the calm spell")
check(spike.retryIfCalm(now: 110) && !spike.tripped && spike.autoRetries == 1, "retries by itself after 10 s")
for k in 0..<3 { for _ in 0..<3 { _ = spike.record(.late, now: 120 + Double(k) * 20) }; _ = spike.retryIfCalm(now: 130 + Double(k) * 20) }
check(spike.tripped && spike.autoRetries == AUWatchdog.maxAutoRetries, "stops retrying after the maximum")
check(!spike.retryIfCalm(now: 10_000), "no more retries until reload or a quiet spell")
spike.reset()
check(!spike.tripped && spike.autoRetries == 0, "reload starts clean")
for _ in 0..<3 { _ = spike.record(.late, now: 1000) }
_ = spike.retryIfCalm(now: 1010)
_ = spike.record(.onTime, now: 1400)
check(spike.autoRetries == 0, "retries forgotten after 5 quiet minutes")
check(abs(AUWatchdog.deadline(blockSeconds: 800 / 48000.0) - 800 / 48000.0 * 0.25) < 1e-9, "deadline = a quarter of the block")
check(AUWatchdog.deadline(blockSeconds: 0.001) == 0.002, "deadline at least 2 ms")

// crossfade: interleaved stereo, `to` is written in place, from `from` at the start to `to` at the end
var a = [Float](repeating: 1, count: 200), b = [Float](repeating: 0, count: 200)
a.withUnsafeBufferPointer { ap in b.withUnsafeMutableBufferPointer { bp in AUFade.crossfade(from: ap.baseAddress!, into: bp.baseAddress!, frames: 100) } }
check(b[0] == 1 && b[1] == 1, "starts at the old signal")
check(b[198] < 0.02 && b[199] < 0.02, "ends at the new signal")
check(abs(b[100] - 0.5) < 0.02, "halfway is half")
check((0..<99).allSatisfy { b[$0 * 2] >= b[$0 * 2 + 2] }, "monotonic, no jump")

// a steady trickle of misses (2 in every 50 blocks: never 3 in one window) trips on the long window
var trickle = AUWatchdog()
var trickleTrippedAt = -1
for k in 0..<600 where trickleTrippedAt < 0 { if trickle.record(k % 25 == 0 ? .late : .onTime) { trickleTrippedAt = k } }
check(trickleTrippedAt > 0 && trickleTrippedAt < 500, "2 misses per 50 blocks trips within the long window (at \(trickleTrippedAt))")
var rare = AUWatchdog()
for k in 0..<3000 { _ = rare.record(k % 60 == 0 ? .late : .onTime) }
check(!rare.tripped, "one miss in 60 blocks (< 2 %) never trips")
var shortAfterLong = AUWatchdog()
for k in 0..<450 { _ = shortAfterLong.record(k % 60 == 0 ? .late : .onTime) }
_ = shortAfterLong.record(.late); _ = shortAfterLong.record(.late)
check(shortAfterLong.record(.late), "three in a row still trip at once")

// declick: a dry block after wet starts at the last wet sample and reaches the dry signal after 10 ms
var dryBlock = [Float](repeating: 0.2, count: 1600)
dryBlock.withUnsafeMutableBufferPointer { AUFade.declick($0.baseAddress!, frames: 800, fromL: 0.8, fromR: -0.4) }
check(abs(dryBlock[0] - 0.8) < 1e-6 && abs(dryBlock[1] + 0.4) < 1e-6, "declick starts at the last wet sample")
check(dryBlock[AUFade.declickFrames * 2] == 0.2 && dryBlock[1599] == 0.2, "after 10 ms the block is untouched dry")
check((0..<(AUFade.declickFrames - 1)).allSatisfy { dryBlock[$0 * 2] >= dryBlock[$0 * 2 + 2] }, "glides without a step")
var tiny = [Float](repeating: 0, count: 4)
tiny.withUnsafeMutableBufferPointer { AUFade.declick($0.baseAddress!, frames: 2, fromL: 1, fromR: 1) }
check(tiny[0] == 1, "short block: still starts at the wet sample")

// a plugin's NaN/Inf must never be copied back (it would stay in every bus, filter and Master after it)
func finite(_ l: [Float], _ r: [Float]) -> Bool { AUFade.allFinite(l, r, l.count) }
let clean = (0..<4096).map { Float($0) * 1e30 }      // large but finite
check(finite(clean, clean), "finite block accepted")
check(finite([], []), "empty block accepted")
for bad: Float in [.nan, .infinity, -.infinity, .signalingNaN] {
    var l = clean; l[4095] = bad
    var r = clean; r[17] = bad
    check(!finite(l, clean) && !finite(clean, r), "\(bad) in either channel refused")
}
check(finite([Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude], [0, 0]), "sum of large values doesn't count as Inf")

if failures == 0 { print("audiounits test: PASS") } else { print("audiounits test: \(failures) FAILED"); exit(1) }
