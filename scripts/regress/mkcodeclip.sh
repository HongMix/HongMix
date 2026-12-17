#!/bin/bash
# Test clip for frame-exact checks: every frame carries its number as a 24-bit black/white code across the top
# band (24 blocks, MSB first; decoded by qc302_143_delay.py / qc302_simple_delay.py at y = h/36, x = (2k+1)·w/48).
# A tone on the audio. Long enough not to loop during a test (a loop seam would break the frame arithmetic).
#   mkcodeclip.sh <out.mp4> <minutes> [fps=30] [offset=0]
# offset is added to every code (a second camera: offset 4194304 sets bit 22, so its pictures are told apart).
set -euo pipefail
OUT=$1; MIN=$2; FPS=${3:-30}; OFF=${4:-0}
BREW=${HOMEBREW_PREFIX:-/opt/homebrew}
FF=$BREW/opt/ffmpeg-full/bin/ffmpeg; [ -x "$FF" ] || FF=ffmpeg
DUR=$((MIN * 60))
"$FF" -v error -y \
  -f lavfi -i "color=c=gray:s=24x1:r=$FPS:d=$DUR,format=gray,geq=lum='255*mod(floor((N+$OFF)/pow(2\,23-X))\,2)'" \
  -f lavfi -i "sine=f=440:sample_rate=48000:d=$DUR" \
  -filter_complex "[0:v]scale=960:30:flags=neighbor,pad=960:540:0:0:color=0x404040,format=yuv420p[v]" \
  -map "[v]" -map 1:a -c:v libx264 -preset ultrafast -tune stillimage -g $((FPS * 2)) -c:a aac -b:a 96k \
  -movflags +faststart "$OUT"
