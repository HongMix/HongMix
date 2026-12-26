#!/bin/bash
# The resampler of live inputs (SRT, NDI, capture): level and cleanness of tones at every clock difference, same place in the sound as the
# 4-point filter before, bit for bit at 1:1, no clicks, what it costs.
#   bash tests/livefilter/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-livefilter-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O2 -Wall -Wno-unused-function -ISources/Core tests/livefilter/main.c -lm -o "$OUT/livefilter_test"
"$OUT/livefilter_test"
