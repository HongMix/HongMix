#!/bin/bash
# Builds and runs the standalone denoiser test.
#   bash tests/denoise/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-denoise-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/denoise_test" \
  Sources/App/Engine/Denoiser.swift tests/denoise/main.swift
"$OUT/denoise_test"
