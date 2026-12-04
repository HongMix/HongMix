#!/bin/bash
# Builds and runs the interface resampler test (44.1/96 kHz audio interface → 48 kHz, block by block).
#   bash tests/resampler/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-resampler-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/resampler_test" \
  Sources/App/Engine/StereoResampler.swift tests/resampler/main.swift
"$OUT/resampler_test"
