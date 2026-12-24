#!/bin/bash
# Builds and runs the standalone Replay window rules test.
#   bash tests/replayrules/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-replayrules-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/replayrules_test" \
  Sources/App/Engine/ReplayRules.swift tests/replayrules/main.swift
"$OUT/replayrules_test"
