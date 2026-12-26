#!/bin/bash
# NDI sound that is not 48 kHz: continuous over the block edges (deliver_ndi_audio in mc_ndi.c). Needs the NDI SDK headers; no network.
#   bash tests/ndiresample/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-ndiresample-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O1 -g -w -ISources/Core -I"${NDI_SDK:-/Library/NDI SDK for Apple}/include" -o "$OUT/ndiresample_test" \
  tests/ndiresample/main.c -Wl,-undefined,dynamic_lookup -lm
"$OUT/ndiresample_test"
