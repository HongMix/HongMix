#!/bin/bash
# 3.0.2 (#142): one-time Turn On Features note rule.
#   bash tests/featureshint/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-featureshint-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/featureshint_test" Sources/App/Engine/FeaturesHint.swift tests/featureshint/main.swift
"$OUT/featureshint_test"
