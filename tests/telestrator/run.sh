#!/bin/bash
# Builds and runs the standalone Telestrator test (clock, messages; with a video file also the fragment files and AI frames).
#   bash tests/telestrator/run.sh [outdir] [video file]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-telestrator-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/telestrator_test" Sources/App/Engine/TelestratorModel.swift \
  Sources/App/Engine/TelestratorClip.swift Sources/App/Engine/ReplayAI.swift tests/telestrator/stubs.swift tests/telestrator/main.swift
"$OUT/telestrator_test" "$OUT" ${2:+"$2"}
