#!/bin/bash
# Colour match pre-checks (Sources/App/Engine/ColorMatchChecks.swift), no cameras.
#   bash tests/colormatch/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-colormatch-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/colormatch_test" Sources/App/Engine/ColorMatchChecks.swift tests/colormatch/main.swift
"$OUT/colormatch_test"
