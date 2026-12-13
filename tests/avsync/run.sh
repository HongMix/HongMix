#!/bin/bash
# A/V sync measure logic (AVSyncLogic.swift): flash / beep onsets, pairing, face-check correlation, delay suggestion.
#   bash tests/avsync/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-avsync-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/avsync_test" Sources/App/Engine/AVSyncLogic.swift tests/avsync/main.swift
"$OUT/avsync_test"
