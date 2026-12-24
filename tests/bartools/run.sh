#!/bin/bash
# Builds and runs the standalone bottom-bar tool button rules test.
#   bash tests/bartools/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-bartools-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/bartools_test" \
  Sources/App/Engine/BarToolsRules.swift tests/bartools/main.swift
"$OUT/bartools_test"
