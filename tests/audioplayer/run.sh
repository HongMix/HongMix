#!/bin/bash
# Builds and runs the standalone Audio Player play-order test.   bash tests/audioplayer/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audioplayer-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audioplayer_test" Sources/App/Engine/AudioPlayerLogic.swift tests/audioplayer/main.swift
"$OUT/audioplayer_test"
