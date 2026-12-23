#!/bin/bash
# Builds and runs the standalone Macro Panel test (saving, live text, lamps, rules, function list).
#   bash tests/macros/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-macros-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/macros_test" \
  Sources/App/Engine/MacroPanelModel.swift Sources/App/Engine/MacroTheme.swift tests/macros/main.swift
"$OUT/macros_test" docs/api/functions.json
