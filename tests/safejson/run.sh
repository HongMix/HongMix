#!/bin/bash
# Builds and runs the standalone test of saving a project that holds a number that is not a number.
#   bash tests/safejson/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-safejson-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/safejson_test" Sources/App/Engine/SafeJSON.swift tests/safejson/main.swift
"$OUT/safejson_test"
