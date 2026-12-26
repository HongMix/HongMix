#!/bin/bash
# Title In / Out timing (per field, whole title, OUT before / during In, IN during OUT, countdown past zero), the
# "Out with the overlay" setting, ⌘Z and live content, caption "clear"; and that the engine uses them. Does NOT start HongMix.
#   bash tests/titleinout/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-titleinout-test}"
mkdir -p "$OUT/gen"
python3 tests/titleinout/static_check.py
T=Sources/App/Engine/Titles.swift
A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
sed -n "1,$((A-1))p" $T > "$OUT/gen/TitleModel.swift"
{ sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$OUT/gen/TitleRendererPart.swift"
{ echo "enum CaptionEngine {"; sed -n '/static func dropping(/,/^    }/p' Sources/App/Engine/Captions.swift; echo "}"; } > "$OUT/gen/CaptionPart.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/titleinout_test" \
  "$OUT/gen/TitleModel.swift" "$OUT/gen/TitleRendererPart.swift" "$OUT/gen/CaptionPart.swift" \
  Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
  Sources/App/Engine/PSDReader.swift Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift Sources/App/Engine/TitleMediaImport.swift \
  Sources/App/Engine/TitleImportFormats.swift Sources/App/Engine/GTImport.swift Sources/App/Engine/GTImportMap.swift Sources/App/Engine/PDFTextStrip.swift Sources/App/Engine/CaptionFile.swift \
  Sources/App/Engine/ClockFace.swift Sources/App/Engine/ClockPainter.swift \
  tests/gtimport/stubs.swift tests/titleinout/main.swift > "$OUT/build.log" 2>&1 || { grep -E "error" "$OUT/build.log" | head -30; exit 1; }
"$OUT/titleinout_test"
