#!/bin/bash
# AI background removal: the outline leaves no rim of the old background and loses no arm. No app, no network.
#   bash tests/personoutline/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-outline-test}"; mkdir -p "$OUT"
swiftc -O -suppress-warnings -module-cache-path "$OUT/mcache" -o "$OUT/outline_test" Sources/App/Engine/PersonOutline.swift tests/personoutline/main.swift
"$OUT/outline_test"
