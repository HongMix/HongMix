#!/bin/bash
# A tick held up by the GPU or the Mac: the ticks after it run back to back and must take the pictures they would have taken on time.
# The app's own code (VideoSlot, MARK "a tick that runs late") against a made-up clock.   bash tests/latetick/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-latetick-test}"; mkdir -p "$OUT"
{ echo 'import Foundation'; echo 'import CoreVideo'; echo 'typealias CVPixelBuffer = Int'; echo 'typealias CFTimeInterval = Double'
  echo 'nonisolated(unsafe) var clockNow = 0.0'; echo 'func CACurrentMediaTime() -> Double { clockNow }'
  echo 'final class VideoSlot { static nonisolated(unsafe) var renderTickAt = 0.0; static nonisolated(unsafe) var renderTickLate = 0.0; static nonisolated(unsafe) var programFPS = 60.0; static nonisolated(unsafe) var renderTickID: UInt64 = 0; let lock = NSLock(); var renderedArrival = 0.0'
  echo '  var buffer: Int?, lastTime = 0.0, followsProgramRate = false, frameSync = false, avDelay = 0.0'
  sed -n '/^    private var recent: \[(pb/,/^    \/\/ MARK: 2.9.6 (248)/p' Sources/App/Engine/MediaBuffers.swift | sed 's/^    private /    /' | sed 's/static let lateTickPick = .*/static nonisolated(unsafe) var lateTickPick = true/'
  echo '}'; } > "$OUT/from_app.swift"
[ "$(grep -c 'func noteRecentLocked\|func pickForLateTickLocked\|var lateTickPick' "$OUT/from_app.swift")" = 3 ] || { echo "FAIL the app's code was not found"; exit 1; }
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/latetick_test" "$OUT/from_app.swift" tests/latetick/main.swift
"$OUT/latetick_test"
