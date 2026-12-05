#!/bin/bash
# Builds and runs the shared-interface routing test (AudioHubRoutes: strips added, removed and re-picked while the
# I/O thread delivers; no hardware needed).
#   bash tests/audiohub/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiohub-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audiohub_test" \
  Sources/App/Engine/AudioChannels.swift Sources/App/Engine/StereoResampler.swift Sources/App/Engine/AudioHubRoutes.swift \
  tests/audiohub/main.swift
"$OUT/audiohub_test"
