#!/bin/bash
# Builds and runs the standalone PTZ tracking test (framing / free zone / picking, against a simulated camera).
#   bash tests/ptztrack/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-ptztrack-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/ptztrack_test" \
  Sources/App/Engine/PTZTracking.swift tests/ptztrack/main.swift
"$OUT/ptztrack_test"
