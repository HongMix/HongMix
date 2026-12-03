#!/bin/bash
# Builds and runs the standalone control-API access rules test.
#   bash tests/apirules/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-apirules-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/apirules_test" \
  Sources/App/Engine/APIRules.swift tests/apirules/main.swift
"$OUT/apirules_test"
