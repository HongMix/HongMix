#!/bin/bash
# Test Signal logic (TestSignalLogic.swift): frames, flash/beep alignment, L/R, countdown, saved-settings tolerance.
#   bash tests/testsignal/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-testsignal-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/testsignal_test" Sources/App/Engine/TestSignalLogic.swift tests/testsignal/main.swift
"$OUT/testsignal_test"
