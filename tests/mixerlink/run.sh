#!/bin/bash
# Mac link, Audio Mixer: state round trip, hostile values, held faders, rate limit with a guaranteed last value, meters.
#   bash tests/mixerlink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mixerlink-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/mixerlink_test" \
  Sources/App/Engine/MixerLinkLogic.swift Sources/App/Engine/ParametricEQ.swift Sources/App/Engine/AudioDelay.swift \
  tests/mixerlink/main.swift
"$OUT/mixerlink_test"
