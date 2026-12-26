#!/bin/bash
# Standalone test for title media: PSD reader, Lottie renderer, per-field timeline, importers (PNG, PSD, AI/PDF,
# Lottie, alpha MOV, PNG sequence). Writes its own dummy files into the out dir. Does NOT start HongMix.
#   bash tests/titlemedia/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-titlemedia-test}"
mkdir -p "$OUT/gen"
T=Sources/App/Engine/Titles.swift
A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
sed -n "1,$((A-1))p" $T > "$OUT/gen/TitleModel.swift"
{ sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$OUT/gen/TitleRendererPart.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/titlemedia_test" \
  "$OUT/gen/TitleModel.swift" "$OUT/gen/TitleRendererPart.swift" \
  Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
  Sources/App/Engine/PSDReader.swift Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift Sources/App/Engine/TitleMediaImport.swift \
  Sources/App/Engine/TitleImportFormats.swift Sources/App/Engine/GTImport.swift Sources/App/Engine/GTImportMap.swift Sources/App/Engine/PDFTextStrip.swift \
  tests/gtimport/stubs.swift tests/titlemedia/PSDWriter.swift tests/titlemedia/LottieDummy.swift tests/titlemedia/MediaDummies.swift \
  tests/titlemedia/main.swift > "$OUT/build.log" 2>&1 || { grep -E "error" "$OUT/build.log" | head -30; exit 1; }
# imports copy assets into the title library: keep them out of the real one
mkdir -p "$OUT/home"
CFFIXED_USER_HOME="$OUT/home" "$OUT/titlemedia_test" "$OUT"
