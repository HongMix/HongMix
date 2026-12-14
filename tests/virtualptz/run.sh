#!/bin/bash
# Builds and runs the standalone Virtual PTZ test (box geometry, follow framing, deadzone, easing, spring,
# clamping to the source edges for HD / 4K / 4:3 / 21:9 sources, people letters A–D, saved settings).
#   bash tests/virtualptz/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-virtualptz-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/virtualptz_test" \
  Sources/App/Engine/VirtualPTZMath.swift tests/virtualptz/main.swift
"$OUT/virtualptz_test"
