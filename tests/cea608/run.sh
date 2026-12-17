#!/bin/bash
# 3.0.2 (#143): CEA-608 encoder (characters, parity, roll-up 2, wrapping, timing).
#   bash tests/cea608/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-cea608-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/cea608_test" Sources/App/Engine/CEA608.swift tests/cea608/main.swift
"$OUT/cea608_test"
