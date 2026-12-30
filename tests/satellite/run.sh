#!/bin/bash
# Builds and runs the standalone satellite logic test (messages, pairing, rights, signed items).
#   bash tests/satellite/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-satellite-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/satellite_test" \
  Sources/App/Engine/ClipStudioModel.swift Sources/App/Engine/SatelliteModel.swift tests/satellite/main.swift
"$OUT/satellite_test" "$OUT"
