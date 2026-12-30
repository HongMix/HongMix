#!/bin/bash
# Builds and runs the status light rules test.
#   bash tests/statuslight/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-statuslight-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/statuslight_test" \
  Sources/App/Engine/StatusRules.swift tests/statuslight/main.swift
"$OUT/statuslight_test"
