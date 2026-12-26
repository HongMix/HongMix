#!/bin/bash
# A disk that does not answer: who is told when it does (SlowDisk), and which recording then starts (LateStart). No HongMix.
#   bash tests/slowdisk/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-slowdisk-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/slowdisk_test" \
  Sources/App/Engine/SlowDisk.swift tests/slowdisk/main.swift
"$OUT/slowdisk_test"
