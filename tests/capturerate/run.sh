#!/bin/bash
# Builds and runs the standalone test of the capture mode "Automatic" takes.
#   bash tests/capturerate/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-capturerate-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/capturerate_test" \
  Sources/App/Engine/CaptureRate.swift tests/capturerate/main.swift
"$OUT/capturerate_test"
