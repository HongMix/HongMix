#!/bin/bash
# Builds and runs the standalone test of the encoder load estimate.
#   bash tests/encodeload/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-encodeload-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/encodeload_test" \
  Sources/App/Engine/EncodeLoad.swift tests/encodeload/main.swift
"$OUT/encodeload_test"
