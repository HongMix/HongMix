#!/bin/bash
# Builds and runs the standalone Clock input logic test.
#   bash tests/clock/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-clock-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/clock_test" Sources/App/Engine/ClockFace.swift tests/clock/main.swift
"$OUT/clock_test"
