#!/bin/bash
# The demo shows (Help › Try a Demo Project) as data: inputs, overlays, MultiView, ME 2, crew, clips, old scene names, no
# outputs, and every title text fits its box in Korean and English. Writes the card pictures and titles as PNG to
# [outdir]/png for a look. Does NOT start HongMix and downloads nothing.
#   bash tests/demo/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-demo-test}"
mkdir -p "$OUT/gen" "$OUT/png"
T=Sources/App/Engine/Titles.swift
A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
sed -n "1,$((A-1))p" $T > "$OUT/gen/TitleModel.swift"
{ sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$OUT/gen/TitleRendererPart.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/demo_test" \
  "$OUT/gen/TitleModel.swift" "$OUT/gen/TitleRendererPart.swift" \
  Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
  Sources/App/Engine/PSDReader.swift Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift Sources/App/Engine/TitleMediaImport.swift \
  Sources/App/Engine/TitleImportFormats.swift Sources/App/Engine/GTImport.swift Sources/App/Engine/GTImportMap.swift Sources/App/Engine/PDFTextStrip.swift \
  Sources/App/Engine/ClockFace.swift Sources/App/Engine/ClockPainter.swift \
  Sources/App/Engine/MultiLayoutLogic.swift Sources/App/Engine/MultiView.swift Sources/App/Engine/VirtualPTZMath.swift \
  Sources/App/Engine/DemoShows.swift Sources/App/Engine/DemoCardArt.swift \
  tests/gtimport/stubs.swift tests/demo/main.swift > "$OUT/build.log" 2>&1 || { grep -E "error" "$OUT/build.log" | head -30; exit 1; }
"$OUT/demo_test" "$OUT/png"
