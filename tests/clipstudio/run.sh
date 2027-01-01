#!/bin/bash
# Builds and runs the standalone Clip Studio logic test (markers, clip ranges, file names, editor marker files).
#   bash tests/clipstudio/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-clipstudio-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/clipstudio_test" \
  Sources/App/Engine/ClipStudioModel.swift tests/clipstudio/main.swift
"$OUT/clipstudio_test" "$OUT"
