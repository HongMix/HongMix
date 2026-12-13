#!/bin/bash
# Stream connection error classes (Sources/Core/mc_stream_err.h, #124), no network.
#   bash tests/streamerr/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-streamerr-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-omit-frame-pointer -ISources/Core \
  tests/streamerr/test.c -o "$OUT/streamerr_test"
"$OUT/streamerr_test"
