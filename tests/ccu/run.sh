#!/bin/bash
# Builds and runs the standalone CCU test (camera values, VISCA messages, the camera wall's slots).
#   bash tests/ccu/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-ccu-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/ccu_test" \
  Sources/App/Engine/CameraControl.swift Sources/App/Engine/CCUProtocols.swift Sources/App/Engine/CCUNetLink.swift tests/ccu/main.swift
"$OUT/ccu_test"
