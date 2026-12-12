#!/bin/bash
# Per-input audio delay limits (−1 s…+6 s files, 0…+6 s live; ring sizing; file early-release lead).
#   bash tests/audiodelay/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiodelay-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audiodelay_test" \
  Sources/App/Engine/AudioDelay.swift tests/audiodelay/main.swift
"$OUT/audiodelay_test"
