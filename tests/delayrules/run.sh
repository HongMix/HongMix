#!/bin/bash
# Builds and runs the standalone test of what an output that shows a Delay may send.
#   bash tests/delayrules/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-delayrules-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/delayrules_test" \
  Sources/App/Engine/DelayRules.swift Sources/App/Engine/MixEffects.swift tests/delayrules/main.swift
"$OUT/delayrules_test"
