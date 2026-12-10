#!/bin/bash
# Builds and runs the standalone mix/effects bank test.
#   bash tests/mixeffects/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mixeffects-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/mixeffects_test" \
  Sources/App/Engine/MixEffects.swift tests/mixeffects/main.swift
"$OUT/mixeffects_test"
