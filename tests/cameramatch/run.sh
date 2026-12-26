#!/bin/bash
# Which camera an input means, which running camera it takes over, and when a camera may be started again (CameraMatch.swift).
#   bash tests/cameramatch/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-cameramatch-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/cameramatch_test" \
  Sources/App/Engine/CameraMatch.swift tests/cameramatch/main.swift
"$OUT/cameramatch_test"
