#!/bin/bash
# Builds and runs the standalone Blackmagic Videohub protocol test, then the client against a fake 40×40 hub.
#   bash tests/videohub/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-videohub-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/videohub_test" \
  Sources/App/Engine/VideohubLogic.swift tests/videohub/main.swift
"$OUT/videohub_test"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/videohub_client_test" \
  Sources/App/Engine/TextLink.swift Sources/App/Engine/VideohubLogic.swift Sources/App/Engine/VideohubClient.swift tests/videohub/client/main.swift
PORT=$((20000 + RANDOM % 20000))
python3 -I tests/videohub/fake_hub.py $PORT > "$OUT/hub.log" 2>&1 & HUB=$!
trap 'kill $HUB 2>/dev/null' EXIT
for _ in $(seq 50); do grep -q ready "$OUT/hub.log" 2>/dev/null && break; sleep 0.1; done
"$OUT/videohub_client_test" $PORT
