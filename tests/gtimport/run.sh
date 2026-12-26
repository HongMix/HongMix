#!/bin/bash
# Standalone test for the vMix GT import (parser, mapping, renderer additions, report sheet). Does NOT start HongMix.
#   bash tests/gtimport/run.sh [outdir]
# Builds synthetic .gtzip files itself (nothing third-party), checks the parser / mapping / drawing, and writes
# snapshots into <outdir>: title-*.png (imported titles), sheet-ko.png / sheet-en.png (the report sheet).
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-gtimport-test}"
mkdir -p "$OUT/gen"
T=Sources/App/Engine/Titles.swift
# the title model and the renderer are the two ends of Titles.swift (the live input class in the middle needs the whole engine)
A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
[ -n "$A" ] && [ -n "$B" ] || { echo "markers not found in $T"; exit 2; }
sed -n "1,$((A-1))p" $T > "$OUT/gen/TitleModel.swift"
{ sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$OUT/gen/TitleRendererPart.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/gtimport_test" \
  "$OUT/gen/TitleModel.swift" "$OUT/gen/TitleRendererPart.swift" \
  Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
  Sources/App/Engine/GTImport.swift Sources/App/Engine/GTImportMap.swift \
  Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift \
  Sources/App/Engine/LottieModel.swift Sources/App/Engine/LottieRenderer.swift \
  Sources/App/UI/GTImportSheet.swift Sources/App/UI/BroadcastStyle.swift Sources/App/UI/ViewState.swift \
  tests/gtimport/stubs.swift tests/gtimport/main.swift
mkdir -p "$OUT/home"; CFFIXED_USER_HOME="$OUT/home" "$OUT/gtimport_test" "$OUT" "$PWD/Resources/en.json"
