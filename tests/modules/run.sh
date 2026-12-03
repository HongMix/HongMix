#!/bin/bash
# Builds and runs the standalone module layout test.   bash tests/modules/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-modules-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/modules_test" Sources/App/Engine/ModuleLayout.swift tests/modules/main.swift
"$OUT/modules_test"
