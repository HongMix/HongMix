#!/bin/bash
# Builds and runs the standalone Title Desk test (what TAKE does, which card is on air, next card, export file).
#   bash tests/titledesk/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-titledesk-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/titledesk_test" \
  Sources/App/Engine/TitleDesk.swift Sources/App/Engine/ARFollow.swift tests/titledesk/main.swift
"$OUT/titledesk_test"
