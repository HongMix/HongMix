#!/bin/bash
# Builds and runs the bus send / plugin switching test: no clicks, no old sound on a bus an input left, unchanged settings bit for bit.
#   bash tests/audiomixer/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiomixer-test}"
mkdir -p "$OUT"
# the wait before a cut, restart() and opening again, as they stand in the app
E=Sources/App/Engine
{ echo 'import Foundation'; echo 'import QuartzCore'; echo 'extension Eng {'
  sed -n '/private func whenIncomingAudioIsReady(/,/^    }/p' $E/SwitcherEngine.swift; echo '}'
  echo 'final class FileSource: Source {'
  sed -n '/^    override func restart() {/,/^    }/p; /^    override func seek(seconds/,/^    }/p; /^    func openAgain(at seconds/,/^    }/p' $E/Inputs.swift
  echo '}'; echo 'extension Eng { func hold(_ input: Source, block: Int) -> Bool { let ring = input.audio; let sends = (block: block, x: 0)'
  sed -n '/^            let hold = input.audioMixHold/,/^            }/p' $E/AudioMixer.swift; echo 'return held } }'
} | sed 's/private func whenIncoming/func whenIncoming/' > "$OUT/cut_from_app.swift"
[ "$(grep -c 'func whenIncomingAudioIsReady\|override func restart\|override func seek\|func openAgain\|let hold = ' "$OUT/cut_from_app.swift")" = 5 ] || { echo "FAIL the app's code was not found"; exit 1; }
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audiomixer_test" \
  Sources/App/Engine/AudioSends.swift Sources/App/Engine/MixEffects.swift Sources/App/Engine/AudioDSP.swift \
  Sources/App/Engine/ParametricEQ.swift Sources/App/Engine/Denoiser.swift tests/audiomixer/stubs.swift tests/audiomixer/cut.swift "$OUT/cut_from_app.swift" tests/audiomixer/main.swift
"$OUT/audiomixer_test"
