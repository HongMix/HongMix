#!/bin/bash
# Standalone test for title media import: PSD reader, Lottie renderer, importers. Does NOT start HongMix.
#   bash tests/titlemedia/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-titlemedia-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/titlemedia_test" \
  Sources/App/Engine/PSDReader.swift \
  tests/titlemedia/PSDWriter.swift tests/titlemedia/main.swift 2>&1 | grep -E "error|warning: unused" | head -30
"$OUT/titlemedia_test" "$OUT"
