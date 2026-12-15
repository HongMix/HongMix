#!/bin/bash
# Standalone test for title media import: PSD reader, Lottie renderer, importers. Does NOT start HongMix.
#   bash tests/titlemedia/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-titlemedia-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/titlemedia_test" \
  Sources/App/Engine/PSDReader.swift Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  tests/titlemedia/PSDWriter.swift tests/titlemedia/LottieDummy.swift tests/titlemedia/main.swift > "$OUT/build.log" 2>&1 || { grep -E "error" "$OUT/build.log" | head -30; exit 1; }
"$OUT/titlemedia_test" "$OUT"
