#!/bin/bash
# A clip file of the other Mac on a Replay deck: the app's own player code, small H.264, HEVC and ProRes files of other sizes and
# rates, every picture and sample checked by content. About 100 s, real time.
#   bash tests/replayextclip/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-replayextclip-test}"; mkdir -p "$OUT"; S=Sources/App/Engine
python3 -I tests/replayextclip/make.py "$PWD" tests/replayextclip "$OUT/main.swift"
cc -std=gnu11 -O2 -c -I Sources/Core $(pkg-config --cflags libavcodec) Sources/Core/mc_replay.c -o "$OUT/mc_replay.o"
cc -std=gnu11 -O2 -c -I Sources/Core tests/replaydecks/shim.c -o "$OUT/shim.o"
swiftc -O -swift-version 5 -suppress-warnings -module-cache-path "$OUT/mcache" -I Sources/Core -Xcc -ISources/Core -import-objc-header tests/replaydecks/bridge.h \
  "$OUT/main.swift" tests/replayextclip/movies.swift $S/ReplayClipFile.swift $S/ReplayLinkRules.swift $S/ReplayRules.swift "$OUT/mc_replay.o" "$OUT/shim.o" \
  $(pkg-config --libs libavcodec libswscale libavutil) -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox \
  -framework AVFoundation -o "$OUT/replayextclip_test"
"$OUT/replayextclip_test" "$OUT"
