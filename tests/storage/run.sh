#!/bin/bash
# Builds and runs the storage housekeeping rules test (age / size limits, replay files, sizes).
#   bash tests/storage/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-storage-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/storage_test" Sources/App/Engine/StorageRules.swift tests/storage/main.swift
"$OUT/storage_test"
