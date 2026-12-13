#!/bin/bash
# Software encoder frame size guard (Sources/Core/mc_frame_fit.h).
#   bash tests/framefit/run.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-framefit-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-omit-frame-pointer -ISources/Core \
  tests/framefit/test.c -o "$OUT/framefit_test"
"$OUT/framefit_test"
