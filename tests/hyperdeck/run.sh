#!/bin/bash
# Builds and runs the standalone Blackmagic HyperDeck protocol test, then the client against a fake deck (fake_deck.py).
#   bash tests/hyperdeck/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-hyperdeck-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/hyperdeck_test" \
  Sources/App/Engine/HyperDeckLogic.swift tests/hyperdeck/main.swift
"$OUT/hyperdeck_test"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/hyperdeck_client_test" \
  Sources/App/Engine/TextLink.swift Sources/App/Engine/HyperDeckLogic.swift Sources/App/Engine/HyperDeckClient.swift tests/hyperdeck/client/main.swift
PORT=$((20000 + RANDOM % 20000))
python3 -I tests/hyperdeck/fake_deck.py $PORT > "$OUT/deck.log" 2>&1 & DECK=$!
trap 'kill $DECK 2>/dev/null' EXIT
for _ in $(seq 50); do grep -q ready "$OUT/deck.log" 2>/dev/null && break; sleep 0.1; done
"$OUT/hyperdeck_client_test" $PORT
