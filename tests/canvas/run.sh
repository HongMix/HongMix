#!/bin/bash
# Builds and runs the standalone canvas format test.   bash tests/canvas/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-canvas-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/canvas_test" Sources/App/Engine/CanvasFormat.swift tests/canvas/main.swift
"$OUT/canvas_test"
