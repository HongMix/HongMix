#!/bin/bash
# Builds and runs the standalone Scripts (vMix Web Scripting format) parser test.
#   bash tests/scripts/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-scripts-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/scripts_test" \
  Sources/App/Engine/ScriptLogic.swift tests/scripts/main.swift
"$OUT/scripts_test"
