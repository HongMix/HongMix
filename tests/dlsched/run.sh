#!/bin/bash
# DeckLink scheduled-playback bookkeeping and hotplug device matching (Sources/Core/mc_dl_sched.h), no hardware.
#   bash tests/dlsched/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-dlsched-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-omit-frame-pointer -ISources/Core \
  tests/dlsched/test.c -o "$OUT/dlsched_test"
"$OUT/dlsched_test"
