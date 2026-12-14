#!/bin/bash
# 2.9.6: audio underflow judge (source silent / ring starved), concealment and adaptive jitter target
# (AudioUnderflow.swift; pure, no app, no hardware).
#   bash tests/audiounderflow/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiounderflow-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/audiounderflow_test" \
  Sources/App/Engine/AudioUnderflow.swift tests/audiounderflow/main.swift
"$OUT/audiounderflow_test"
