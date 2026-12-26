#!/bin/bash
# An audio device whose clock differs from the Mac's, hours of show in seconds: the app's own output callback (AudioMixer.makeOutputEngine), ring
# and resampler. No gaps, no jumps, the buffer stays where it was.
#   bash tests/outputclock/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-outputclock-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O2 -ISources/Core -c Sources/Core/mc_audio_ring.c -o "$OUT/mc_audio_ring.o"
A=Sources/App/Engine/AudioMixer.swift
{ echo 'import Foundation'
  sed -n '/^final class RealtimeAudioRing/,/^}/p' Sources/App/Engine/MediaBuffers.swift
  sed -n '/^enum AudioDeviceClock {/,/^}/p' $A
  echo 'final class OutState { var primed = false; let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 96000); let drift: OpaquePointer?'
  echo '  init(_ on: Bool) { drift = on ? mc_audio_drift_create() : nil } }'
  echo 'enum Out {'
  sed -n '/^    private static func outputCushion(/,/^    }/p' $A | sed 's/private static/static/'
  echo '  static func callback(_ ring: RealtimeAudioRing, _ state: OutState, _ n: Int) -> Int {'
  sed -n '/^            let avail = ring.available$/,/^            if !wasPrimed { ring.notePriming/p' $A
  echo '    return got } }'
} > "$OUT/from_app.swift"
[ "$(grep -c 'let avail = ring.available\|got = ring.read(\|func outputCushion\|static var follows' "$OUT/from_app.swift")" = 4 ] || { echo "FAIL the app's code was not found"; exit 1; }
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -ISources/Core -import-objc-header Sources/Core/HongMix-Bridging-Header.h -o "$OUT/outputclock_test" \
  "$OUT/from_app.swift" tests/outputclock/main.swift "$OUT/mc_audio_ring.o"
"$OUT/outputclock_test"
