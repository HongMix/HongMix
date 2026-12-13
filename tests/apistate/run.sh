#!/bin/bash
# State push pieces (Sources/App/Engine/APIStateDiff.swift) and the WebSocket auth rule (APIRules.webSocket).
#   bash tests/apistate/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-apistate-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/apistate_test" \
  Sources/App/Engine/APIStateDiff.swift Sources/App/Engine/APIRules.swift tests/apistate/main.swift
"$OUT/apistate_test"
