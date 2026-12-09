#!/bin/bash
# Builds and runs the parametric EQ / spectrum test (old 3-band EQ equivalence, response curve, Codable, FFT).
#   bash tests/parametriceq/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-parametriceq-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/parametriceq_test" \
  Sources/App/Engine/ParametricEQ.swift Sources/App/Engine/EQSpectrum.swift tests/parametriceq/main.swift
"$OUT/parametriceq_test"
