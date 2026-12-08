#!/bin/bash
# Builds and runs the standalone Hongmix2Hongmix (remote studio link) logic test.
#   bash tests/remotelink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-remotelink-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/remotelink_test" \
  Sources/App/Engine/RemoteLinkLogic.swift tests/remotelink/main.swift
"$OUT/remotelink_test"
