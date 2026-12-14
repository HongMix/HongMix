#!/bin/bash
# AppKit tile grid columns vs a real SwiftUI LazyVGrid (offscreen, no app launched).
#   bash tests/tilecolumns/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-tilecolumns-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/tilecolumns_test" \
  Sources/App/UI/TileColumns.swift tests/tilecolumns/main.swift
"$OUT/tilecolumns_test"
