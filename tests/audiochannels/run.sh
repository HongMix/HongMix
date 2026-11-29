#!/bin/bash
# Builds and runs the standalone audio channel selection test.
#   bash tests/audiochannels/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiochannels-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audiochannels_test" \
  Sources/App/Engine/AudioChannels.swift tests/audiochannels/main.swift
"$OUT/audiochannels_test"
