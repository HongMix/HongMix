#!/bin/bash
# Builds and runs the auto recovery rules test (live state, heartbeat, frozen check).
#   bash tests/recovery/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-recovery-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/recovery_test" Sources/App/Engine/RecoveryRules.swift tests/recovery/main.swift
"$OUT/recovery_test"
