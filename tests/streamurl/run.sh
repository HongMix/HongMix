#!/bin/bash
# RTMP URL normalization (Sources/Core/mc_stream_url.h, #124), no network.
#   bash tests/streamurl/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-streamurl-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-omit-frame-pointer -ISources/Core \
  tests/streamurl/test.c -o "$OUT/streamurl_test"
"$OUT/streamurl_test"
