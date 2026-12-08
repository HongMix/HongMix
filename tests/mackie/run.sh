#!/bin/bash
# Builds and runs the standalone Mackie Control (X-Touch) protocol test.
#   bash tests/mackie/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mackie-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/mackie_test" Sources/App/Engine/MackieLogic.swift tests/mackie/main.swift
"$OUT/mackie_test"
