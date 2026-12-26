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
# 3.0.2: the picture trace (mc_input.c) stays off here
printf '#include <stdint.h>\nint mc_pic_trace_flag = 0;\nvoid mc_pic_trace_write(int kind, int64_t pts_us, int64_t a, int64_t b) {}\n' > "$OUT/trace_stub.c"
cc -std=gnu11 -O2 -c "$OUT/trace_stub.c" -o "$OUT/trace_stub.o"
cat > "$OUT/bridge.h" <<'H'
#include "mc_core.h"
H
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -ISources/Core -import-objc-header "$OUT/bridge.h" \
  -o "$OUT/audioclock_test" \
  Sources/App/Engine/MediaBuffers.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/CanvasFormat.swift tests/audioclock/main.swift "$OUT/mc_audio_ring.o" \
  "$OUT/mc_pixel.o" "$OUT/trace_stub.o" $(pkg-config --libs libswscale libavutil)
"$OUT/audioclock_test"
