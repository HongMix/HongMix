#!/bin/bash
# Builds and runs the standalone output orientation test.   bash tests/orientation/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-orientation-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/orientation_test" Sources/App/Engine/OutputOrientation.swift tests/orientation/main.swift
"$OUT/orientation_test"
