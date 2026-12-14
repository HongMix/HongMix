#!/bin/bash
# Builds and runs the standalone AR follow test (title placement, smoothing, prediction, lost / re-acquire).
#   bash tests/arfollow/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-arfollow-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/arfollow_test" \
  Sources/App/Engine/ARFollow.swift tests/arfollow/main.swift
"$OUT/arfollow_test"
