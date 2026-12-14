#!/bin/bash
# 2.9.5: audio own-clock block timing + input frame sync decisions (MediaBuffers.swift; no app, no hardware).
#   bash tests/audioclock/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audioclock-test}"
mkdir -p "$OUT"
cc -std=gnu11 -O2 -ISources/Core -c Sources/Core/mc_audio_ring.c -o "$OUT/mc_audio_ring.o"
# 2.9.6: MediaBuffers' UYVY ingest calls mc_uyvy_to_422bi (mc_pixel.c, which also holds the swscale helpers)
cc -std=gnu11 -O2 -ISources/Core $(pkg-config --cflags libswscale) -c Sources/Core/mc_pixel.c -o "$OUT/mc_pixel.o"
cat > "$OUT/bridge.h" <<'H'
#include "mc_core.h"
H
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -ISources/Core -import-objc-header "$OUT/bridge.h" \
  -o "$OUT/audioclock_test" \
  Sources/App/Engine/MediaBuffers.swift Sources/App/Engine/CanvasFormat.swift tests/audioclock/main.swift "$OUT/mc_audio_ring.o" \
  "$OUT/mc_pixel.o" $(pkg-config --libs libswscale libavutil)
"$OUT/audioclock_test"
