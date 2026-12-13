#!/bin/bash
# Which local paths a call from another device may name (RemotePaths.swift).
#   bash tests/remotepaths/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-remotepaths-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/remotepaths_test" Sources/App/Engine/RemotePaths.swift tests/remotepaths/main.swift
"$OUT/remotepaths_test"
