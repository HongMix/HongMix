#!/bin/bash
# Builds and runs the standalone output reframe test (9:16 / 1:1 crop, blur, black, MetalFX).   bash tests/reframe/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-reframe-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/reframe_test" Sources/App/Engine/OutputReframe.swift tests/reframe/main.swift
"$OUT/reframe_test"
