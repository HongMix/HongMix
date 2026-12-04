#!/bin/bash
# Advanced chroma key kernels on synthetic pixels, and on a frame of a greenscreen clip when one is there
# (KEYER_CLIP, default ~/Downloads/testgreenscreen1.mov). Matte / composite PNGs land in the outdir.
#   bash tests/keyer/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-keyer-test}"
mkdir -p "$OUT"
awk '/^struct LayerParams \{/,/^\}/' Sources/App/Engine/MetalMixer.swift > "$OUT/LayerParams.swift"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/keyer_test" "$OUT/LayerParams.swift" Sources/App/Engine/ChromaKey.swift tests/keyer/main.swift
CLIP="${KEYER_CLIP:-$HOME/Downloads/testgreenscreen1.mov}"
FRAME=""
if [ -f "$CLIP" ] && command -v ffmpeg >/dev/null; then
  ffmpeg -v error -y -ss 4 -i "$CLIP" -frames:v 1 "$OUT/frame.png" && FRAME="$OUT/frame.png"
fi
"$OUT/keyer_test" Sources/Shaders/Mixer.metal "$OUT" $FRAME
