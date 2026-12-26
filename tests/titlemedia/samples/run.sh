#!/bin/bash
# Imports real files (public samples) the way the app does and writes pictures + a report. Does NOT start HongMix.
#   bash tests/titlemedia/samples/run.sh <outdir> <file-or-folder>...
set -e
cd "$(dirname "$0")/../../.."
OUT="$1"; shift
mkdir -p "$OUT/gen" "$OUT/home"
T=Sources/App/Engine/Titles.swift
A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
sed -n "1,$((A-1))p" $T > "$OUT/gen/TitleModel.swift"
{ sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$OUT/gen/TitleRendererPart.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/samples_test" \
  "$OUT/gen/TitleModel.swift" "$OUT/gen/TitleRendererPart.swift" \
  Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
  Sources/App/Engine/PSDReader.swift Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift Sources/App/Engine/TitleMediaImport.swift \
  Sources/App/Engine/TitleImportFormats.swift Sources/App/Engine/GTImport.swift Sources/App/Engine/GTImportMap.swift Sources/App/Engine/PDFTextStrip.swift \
  tests/gtimport/stubs.swift tests/titlemedia/MediaDummies.swift \
  tests/titlemedia/samples/main.swift > "$OUT/build.log" 2>&1 || { grep -E "error" "$OUT/build.log" | head -30; exit 1; }
CFFIXED_USER_HOME="$OUT/home" "$OUT/samples_test" "$OUT" "$@"
