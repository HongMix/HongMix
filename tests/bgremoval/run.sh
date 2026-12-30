#!/bin/bash
# AI background removal: what the render thread gets while settings change (BackgroundRemoval.swift; Vision really runs).
#   bash tests/bgremoval/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-bgremoval-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/bgremoval_test" \
  Sources/App/Engine/BackgroundRemoval.swift Sources/App/Engine/PersonOutline.swift tests/bgremoval/main.swift
"$OUT/bgremoval_test"
