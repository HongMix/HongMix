#!/bin/bash
# Builds and runs the recording-disk speed test (verdict rules + one short real write in a temp folder).
#   bash tests/diskspeed/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-diskspeed-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/diskspeed_test" \
  Sources/App/Engine/DiskSpeed.swift tests/diskspeed/main.swift
"$OUT/diskspeed_test"
